#include <malloc.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/systime.h>
#include <sysutil/video.h>
#include <rsx/gcm_sys.h>
#include <rsx/mm.h>
#include <rsx/rsx.h>

#include "rhi_rsx.h"
#include "color_vpo.h"
#include "color_fpo.h"
#include "tex_vpo.h"
#include "tex_fpo.h"
#include "texui_fpo.h"

/* One owner: bindings/rhi.h (included through rhi_rsx.h). */
#define RHI_MAX_CMDS RHI_MAX_COMMANDS
#define RHI_MAX_VERTS (RHI_MAX_CMDS * 4)
#define RHI_FILL_FLOATS 7
#define RHI_MAX_BLEND_QUADS RHI_MAX_CMDS
#define RHI_MAX_TEX_QUADS RHI_MAX_CMDS
#define RHI_TEX_FLOATS 9

#define GCM_LABEL_INDEX 255

static gcmContextData *g_ctx;
static u32 g_res_width;
static u32 g_res_height;
static void *g_io_base;
static u32 g_cb_size;

static int g_presentation_hz = RHI_PRESENTATION_60HZ;
static int g_present_interval = 1;
static u64 g_next_present_vblank;
static u32 g_flip_mode = GCM_FLIP_VSYNC;

/* Contract diagnostics. submitted/drawn/dropped are per frame (reset in
 * begin_frame); textures and arenaBytes are live values. last_error is sticky
 * and reports the most recent failure. */
static RhiStats g_stats;
static int g_last_error = RHI_OK;
static u32 g_arena_bytes;

static u32 g_depth_offset;
static u32 g_depth_buffer_size;
static void *g_depth_buffer;

static void sync_range(void *ptr, u32 size)
{
  u8 *p = (u8 *)ptr;
  u8 *end = p + size;

  while (p < end) {
    __asm__ __volatile__("dcbst 0,%0" : : "r" (p) : "memory");
    p += 32;
  }
  __asm__ __volatile__("eieio\n\tisync" : : : "memory");
}

/* The stock PPC64 PSL1GHT lane exposes GCM's public context wrapper with
 * 32-bit PRX pointers.  Keep that context local to this renderer rather than
 * routing it through rsxInit's global gGcmContext wrapper: every submission
 * below already uses g_ctx explicitly.  The legacy staged SDK retains its
 * proven rsxInit path. */
static int rsx2d_init_context(void *host_addr, u32 host_size)
{
  g_io_base = host_addr;
  g_cb_size = RHI_RSX_CB_SIZE;
#if defined(__powerpc64__)
  if (gcmInitDefaultFifoMode(GCM_DEFAULT_FIFO_MODE_CONDITIONAL) != 0)
    return 0;
  if (gcmInitBody(&g_ctx, RHI_RSX_CB_SIZE, host_size, host_addr) != 0 ||
      g_ctx == NULL)
    return 0;
  /* Own the whole command buffer as one fragment. begin_frame() cycles it
   * before the end is reached, so the firmware fragment callback (whose wrap
   * target is invalid on PPC64) is never invoked. */
  g_ctx->end = (u32 *)((u8 *)host_addr + RHI_RSX_CB_SIZE - 4);
  return rsxHeapInit() != 0;
#else
  if (rsxInit(&g_ctx, RHI_RSX_CB_SIZE, host_size, host_addr) != 0 ||
      g_ctx == NULL)
    return 0;
  return 1;
#endif
}

static void wait_finish(gcmContextData *context, u32 label_value)
{
  rsxSetWriteBackendLabel(context, GCM_LABEL_INDEX, label_value);
  rsxFlushBuffer(context);
  while (*(vu32 *)gcmGetLabelAddress(GCM_LABEL_INDEX) != label_value) {
    usleep(30);
  }
}

static void wait_rsx_idle(gcmContextData *context)
{
  u32 label_value = 1;
  rsxSetWriteBackendLabel(context, GCM_LABEL_INDEX, label_value);
  rsxSetWaitLabel(context, GCM_LABEL_INDEX, label_value);
  wait_finish(context, label_value + 1);
}

/* The firmware's libgcm_sys owns the command-buffer callback. On PPC64 its
 * fragment chain wraps to an offset that the RSX cannot follow, so the FIFO
 * runs off the end of the buffer on the first full lap. Avoid handing the
 * buffer back to that callback: when the current lap approaches the end of
 * the buffer, wrap the FIFO with the two-phase protocol from ps3tc
 * (ps3tc_fifo_wrap_protocol.h). Normal frames keep writing linearly, so the
 * wrap costs two waits per lap instead of one per frame.
 *
 * The wrap used to publish PUT = begin right after the JUMP. If the RSX had
 * already run past begin (through the head NOPs), PUT < GET made the circular
 * FIFO re-read the retired lap, whose flip WAIT can never complete, and the
 * RSX froze with GET stuck. The two-phase order avoids that: publish only up
 * to the JUMP, wait GET at the tail, then release the JUMP and wait GET at
 * begin, which is unambiguous because GET was at the tail when PUT moved.
 *
 * Instrumentation (hardware freeze): every wait used to spin forever, and the
 * console freeze looked exactly like that from outside (a frame that never
 * finishes, constant heap, no present). Each wait now gives up after
 * RHI_REWIND_TIMEOUT_US and reports through rhi_log_line, a weak hook the game
 * can define to route the line into sdv-boot.log; without the symbol the
 * backend still links and the counters stay readable through rhi_rsx_debug.
 * A timeout aborts the frame (return 0) instead of overwriting commands the
 * RSX has not consumed; the host skips the frame and keeps ticking. */
#define RHI_FIFO_LABEL_OFFSET 0x1000u
#define RHI_FIFO_HEAD_WORDS 16384u
#define RHI_FIFO_RESERVE (256u * 1024u)
#define RHI_FIFO_START_OFFSET \
  (RHI_FIFO_LABEL_OFFSET + 4u * 4u + RHI_FIFO_HEAD_WORDS * 4u)

static u32 g_rewind_label;

#define RHI_REWIND_TIMEOUT_US (100u * 1000u)

/* Weak: the game provides the definition (sdv_log -> sdv-boot.log). */
__attribute__((weak)) void rhi_log_line(const char *line);

static RhiRsxRewindDebug g_rewind;

void rhi_rsx_debug(RhiRsxRewindDebug *out)
{
  if (out != NULL)
    *out = g_rewind;
}

u32 rhi_rsx_rewind_laps(void)
{
  return g_rewind.laps;
}

u32 rhi_rsx_rewind_timeouts(void)
{
  return g_rewind.timeouts;
}

static void rewind_log(const char *line)
{
  if (rhi_log_line != NULL)
    rhi_log_line(line);
}

/* One line with everything needed to tell the waits apart. label/seen are
 * only printed on a timeout: the protocol waits on GET, and on a normal lap
 * the backend label may legitimately lag by one (it is written by the RSX
 * when it consumes the head), so showing it next to a success would send a
 * reader chasing a label bug that is not a success condition. */
static void rewind_report(const char *stage, u32 tail, u32 begin_off, u32 get,
                          u32 put, u32 label, u32 label_seen, u32 wait_us,
                          int timed_out)
{
  char line[224];
  char label_detail[48] = "";
  const char *detail = "";
  if (timed_out) {
    snprintf(label_detail, sizeof(label_detail), "label=%u seen=%u ",
             label, label_seen);
    detail = label_detail;
  }
  snprintf(line, sizeof(line),
           "[rsx] rewind %s%s lap=%u tail=0x%x begin=0x%x get=0x%x put=0x%x "
           "%swait=%uus",
           stage, timed_out ? " TIMEOUT" : "",
           g_rewind.laps + 1u, tail, begin_off, get, put, detail, wait_us);
  rewind_log(line);
}

/* Spin until *observed == want. Returns 1 when it arrives, 0 after the
 * timeout; the elapsed time is always written to *elapsed_us. */
static int wait_fifo_value(volatile u32 *observed, u32 want, s64 *elapsed_us)
{
  s64 start = sysGetSystemTime();
  while (*observed != want) {
    if (sysGetSystemTime() - start >= (s64)RHI_REWIND_TIMEOUT_US) {
      *elapsed_us = sysGetSystemTime() - start;
      return 0;
    }
    usleep(30);
  }
  *elapsed_us = sysGetSystemTime() - start;
  return 1;
}

int rhi_begin_frame(void)
{
  gcmControlRegister *ctrl;
  volatile u32 *label_addr;
  u32 *tail;
  u32 off = 0;
  u32 tail_off = 0;
  u32 begin_off = 0;
  u32 label;
  s64 lap_start_time;
  s64 elapsed_us = 0;

  if (g_ctx == NULL || g_io_base == NULL)
    return 0;
  if (g_cb_size < 0x2000)
    return 0;
  g_stats.submitted = 0;
  g_stats.drawn = 0;
  g_stats.dropped = 0;

  /* Keep writing linearly while the frame still fits comfortably. The full
   * buffer end is installed as the context end in rsx2d_init_context(), so
   * the firmware callback is never reached in this path. */
  gcmAddressToOffset(g_ctx->current, &off);
  if (off + RHI_FIFO_RESERVE < g_cb_size)
    return 1;

  ctrl = gcmGetControlRegister();
  label_addr = (volatile u32 *)gcmGetLabelAddress(GCM_LABEL_INDEX);
  lap_start_time = sysGetSystemTime();

  /* Offsets are explicit: the JUMP target and the GET/PUT waits all speak IO
   * offsets, and a conversion failure means the addresses are not in IO space
   * (returning an offset of 0 would point the JUMP at the FIFO base). */
  tail = g_ctx->current;
  if (gcmAddressToOffset(tail, &tail_off) != 0 ||
      gcmAddressToOffset((u32 *)((u8 *)g_io_base + RHI_FIFO_LABEL_OFFSET),
                         &begin_off) != 0) {
    rewind_log("[rsx] rewind offset conversion failed");
    g_last_error = RHI_PRESENT;
    return 0;
  }

  /* Phase 0: everything from the previous lap must be consumed before the
   * head slot is rewritten or the buffer start reused. A timeout aborts the
   * frame instead of overwriting commands the RSX has not read yet. */
  {
    s64 wait_start = sysGetSystemTime();
    while (ctrl->get != ctrl->put) {
      if (sysGetSystemTime() - wait_start >=
          (s64)RHI_REWIND_TIMEOUT_US) {
        u32 wait_us = (u32)(sysGetSystemTime() - wait_start);
        g_rewind.timeouts++;
        g_rewind.aborted_frames++;
        g_rewind.last_tail = tail_off;
        g_rewind.last_begin_off = begin_off;
        g_rewind.last_get = ctrl->get;
        g_rewind.last_put = ctrl->put;
        g_rewind.last_label = 0;
        g_rewind.last_label_seen = *label_addr;
        g_rewind.last_wait_us = wait_us;
        rewind_report("drain", tail_off, begin_off, ctrl->get, ctrl->put,
                      0, *label_addr, wait_us, 1);
        g_last_error = RHI_PRESENT;
        return 0;
      }
      usleep(30);
    }
  }

  /* Head at the jump target: the acknowledgement label plus NOPs that keep
   * the RSX busy while the caller writes the first commands of the new frame.
   * The slot was consumed in the previous lap, so rewriting it is safe. */
  g_ctx->current = (u32 *)((u8 *)g_io_base + RHI_FIFO_LABEL_OFFSET);
  label = ++g_rewind_label;
  rsxSetWriteBackendLabel(g_ctx, GCM_LABEL_INDEX, label);
  rsxSetNopCommand(g_ctx, RHI_FIFO_HEAD_WORDS);
  g_ctx->current = tail;

  /* Phase 1 (ps3tc FIFO wrap protocol): write the JUMP at the tail and
   * publish the lap up to, NOT including, the JUMP. Waiting for GET at the
   * tail proves the GPU fetched everything before it. Publishing the jump
   * target first (the old code) let the GPU run past the target and re-read
   * the retired lap, whose flip wait can never complete. */
  rsxSetJumpCommand(g_ctx, begin_off);
  __asm__ __volatile__("sync" ::: "memory");
  ctrl->put = tail_off;
  __asm__ __volatile__("sync" ::: "memory");
  if (!wait_fifo_value(&ctrl->get, tail_off, &elapsed_us)) {
    g_rewind.timeouts++;
    g_rewind.aborted_frames++;
    g_rewind.last_tail = tail_off;
    g_rewind.last_begin_off = begin_off;
    g_rewind.last_get = ctrl->get;
    g_rewind.last_put = ctrl->put;
    g_rewind.last_label = label;
    g_rewind.last_label_seen = *label_addr;
    g_rewind.last_wait_us = (u32)elapsed_us;
    rewind_report("jump-publish", tail_off, begin_off, ctrl->get, ctrl->put,
                  label, *label_addr, (u32)elapsed_us, 1);
    g_last_error = RHI_PRESENT;
    return 0;
  }

  /* Phase 2: release the JUMP. The GPU follows it, lands at begin and parks
   * there (GET == PUT == begin). Waiting here is unambiguous because GET was
   * at the tail, not at begin, when PUT moved. */
  ctrl->put = begin_off;
  __asm__ __volatile__("sync" ::: "memory");
  if (!wait_fifo_value(&ctrl->get, begin_off, &elapsed_us)) {
    g_rewind.timeouts++;
    g_rewind.aborted_frames++;
    g_rewind.last_tail = tail_off;
    g_rewind.last_begin_off = begin_off;
    g_rewind.last_get = ctrl->get;
    g_rewind.last_put = ctrl->put;
    g_rewind.last_label = label;
    g_rewind.last_label_seen = *label_addr;
    g_rewind.last_wait_us = (u32)elapsed_us;
    rewind_report("jump-follow", tail_off, begin_off, ctrl->get, ctrl->put,
                  label, *label_addr, (u32)elapsed_us, 1);
    g_last_error = RHI_PRESENT;
    return 0;
  }

  g_ctx->begin = (u32 *)((u8 *)g_io_base + RHI_FIFO_LABEL_OFFSET);
  g_ctx->current = (u32 *)((u8 *)g_io_base + RHI_FIFO_START_OFFSET);
  g_ctx->end = (u32 *)((u8 *)g_io_base + g_cb_size - 4);
  gcmAddressToOffset(g_ctx->current, &off);
  ctrl->put = off;
  __asm__ __volatile__("sync" ::: "memory");

  /* Normal lap: one line with the same fields as a timeout, for comparison. */
  g_rewind.laps++;
  g_rewind.last_tail = tail_off;
  g_rewind.last_begin_off = begin_off;
  g_rewind.last_get = ctrl->get;
  g_rewind.last_put = ctrl->put;
  g_rewind.last_label = label;
  g_rewind.last_label_seen = *label_addr;
  g_rewind.last_wait_us = (u32)(sysGetSystemTime() - lap_start_time);
  rewind_report("done", tail_off, begin_off, ctrl->get, ctrl->put, label,
                *label_addr, g_rewind.last_wait_us, 0);
  return 1;
}

/* ------------------------------------------------------------------ */
/* Pipeline: two fixed function programs (solid color, textured quad). */
/* ------------------------------------------------------------------ */

static rsxVertexProgram *g_rect_vp;
static rsxFragmentProgram *g_rect_fp;
static void *g_rect_vp_ucode;
static u32 g_rect_fp_offset;

#define RHI_RECT_VPO_WORDS ((160u + 3u) / 4u)
#define RHI_RECT_FPO_WORDS ((80u + 3u) / 4u)
static u32 g_rect_vp_blob[RHI_RECT_VPO_WORDS];
static u32 g_rect_fp_blob[RHI_RECT_FPO_WORDS];

static rsxProgramAttrib *g_attr_pos;
static rsxProgramAttrib *g_attr_color;

static void *g_fill_verts;
static void *g_blend_verts;

static rsxVertexProgram *g_tex_vp;
static rsxFragmentProgram *g_tex_fp;
static void *g_tex_vp_ucode;
static u32 g_tex_fp_offset;

/* UI fragment program: identical to g_tex_fp plus a texel-alpha cutout. */
static rsxFragmentProgram *g_texui_fp;
static u32 g_texui_fp_offset;

#define RHI_TEX_VPO_WORDS ((192u + 3u) / 4u)
#define RHI_TEX_FPO_WORDS ((128u + 3u) / 4u)
#define RHI_TEXUI_FPO_WORDS ((176u + 3u) / 4u)
static u32 g_tex_vp_blob[RHI_TEX_VPO_WORDS];
static u32 g_tex_fp_blob[RHI_TEX_FPO_WORDS];
static u32 g_texui_fp_blob[RHI_TEXUI_FPO_WORDS];

/* Ucode copies the RSX must own for the lifetime of the context. */
static void *g_rect_fp_ucode_mem;
static void *g_tex_fp_ucode_mem;
static void *g_texui_fp_ucode_mem;

static rsxProgramAttrib *g_tex_attr_pos;
static rsxProgramAttrib *g_tex_attr_color;
static rsxProgramAttrib *g_tex_attr_uv;
static rsxProgramAttrib *g_tex_unit;

static void *g_tex_verts;
static void *g_ui_verts;

/* Sprite texture (single RGBA atlas backing the TEXTURED_QUAD pass). */
static void *g_tex_mem;
static u32 g_tex_offset;
static u32 g_tex_cap;
static int g_tex_w;
static int g_tex_h;

/* UI texture (second RGBA atlas backing the TEXTURED_QUAD_UI pass). Kept
 * separate from the sprite one so each pass resolves its own UVs against its
 * own pixels; the pass reloads the same texture unit 0 between draws. */
static void *g_ui_mem;
static u32 g_ui_offset;
static u32 g_ui_cap;
static int g_ui_w;
static int g_ui_h;

typedef struct rhi_texture_slot {
  void *mem;
  u32 offset;
  u32 cap;
  int w;
  int h;
} rhi_texture_slot;

static rhi_texture_slot g_extra_tex[RHI_TEXTURE_SLOTS - 2u];

static int texture_slot_get(int slot, void **mem, u32 *offset, int *w, int *h)
{
  rhi_texture_slot *t;
  if (slot == 0) { *mem = g_tex_mem; *offset = g_tex_offset; *w = g_tex_w; *h = g_tex_h; return g_tex_mem != NULL; }
  if (slot == 1) { *mem = g_ui_mem; *offset = g_ui_offset; *w = g_ui_w; *h = g_ui_h; return g_ui_mem != NULL; }
  if (slot < 2 || slot >= (int)RHI_TEXTURE_SLOTS) return 0;
  t = &g_extra_tex[slot - 2]; *mem = t->mem; *offset = t->offset; *w = t->w; *h = t->h;
  return t->mem != NULL;
}

static int pipeline_init(void)
{
  void *fp_ucode = NULL;
  u32 fpsize = 0;
  u32 vpsize = 0;
  void *buf = NULL;

  memset(g_rect_vp_blob, 0, sizeof(g_rect_vp_blob));
  memset(g_rect_fp_blob, 0, sizeof(g_rect_fp_blob));
  memcpy(g_rect_vp_blob, rhi_color_vpo, rhi_color_vpo_size);
  memcpy(g_rect_fp_blob, rhi_color_fpo, rhi_color_fpo_size);

  g_rect_vp = (rsxVertexProgram *)g_rect_vp_blob;
  g_rect_fp = (rsxFragmentProgram *)g_rect_fp_blob;

  rsxVertexProgramGetUCode(g_rect_vp, &g_rect_vp_ucode, &vpsize);
  rsxFragmentProgramGetUCode(g_rect_fp, &fp_ucode, &fpsize);

  buf = rsxMemalign(64, fpsize);
  if (buf == NULL)
    return 0;
  memcpy(buf, fp_ucode, fpsize);
  if (rsxAddressToOffset(buf, &g_rect_fp_offset) != 0) {
    rsxFree(buf);
    return 0;
  }
  g_rect_fp_ucode_mem = buf;

  g_attr_pos = rsxVertexProgramGetAttrib(g_rect_vp, "position");
  g_attr_color = rsxVertexProgramGetAttrib(g_rect_vp, "color");
  if (g_attr_pos == NULL || g_attr_color == NULL) {
    rsxFree(buf);
    return 0;
  }

  g_fill_verts = rsxMemalign(64, RHI_MAX_VERTS * RHI_FILL_FLOATS * sizeof(float));
  if (g_fill_verts == NULL) {
    rsxFree(buf);
    return 0;
  }

  memset(g_tex_vp_blob, 0, sizeof(g_tex_vp_blob));
  memset(g_tex_fp_blob, 0, sizeof(g_tex_fp_blob));
  memcpy(g_tex_vp_blob, rhi_tex_vpo, rhi_tex_vpo_size);
  memcpy(g_tex_fp_blob, rhi_tex_fpo, rhi_tex_fpo_size);

  g_tex_vp = (rsxVertexProgram *)g_tex_vp_blob;
  g_tex_fp = (rsxFragmentProgram *)g_tex_fp_blob;

  rsxVertexProgramGetUCode(g_tex_vp, &g_tex_vp_ucode, &vpsize);
  rsxFragmentProgramGetUCode(g_tex_fp, &fp_ucode, &fpsize);

  buf = rsxMemalign(64, fpsize);
  if (buf == NULL) {
    rsxFree(g_fill_verts);
    g_fill_verts = NULL;
    return 0;
  }
  memcpy(buf, fp_ucode, fpsize);
  if (rsxAddressToOffset(buf, &g_tex_fp_offset) != 0) {
    rsxFree(buf);
    rsxFree(g_fill_verts);
    g_fill_verts = NULL;
    return 0;
  }
  g_tex_fp_ucode_mem = buf;

  g_tex_attr_pos = rsxVertexProgramGetAttrib(g_tex_vp, "position");
  g_tex_attr_color = rsxVertexProgramGetAttrib(g_tex_vp, "color");
  g_tex_attr_uv = rsxVertexProgramGetAttrib(g_tex_vp, "texcoord");
  g_tex_unit = rsxFragmentProgramGetAttrib(g_tex_fp, "texture");
  if (g_tex_attr_pos == NULL || g_tex_attr_color == NULL || g_tex_attr_uv == NULL ||
      g_tex_unit == NULL) {
    rsxFree(buf);
    rsxFree(g_fill_verts);
    g_fill_verts = NULL;
    return 0;
  }

  g_tex_verts = rsxMemalign(64, RHI_MAX_TEX_QUADS * 4 * RHI_TEX_FLOATS * sizeof(float));
  if (g_tex_verts == NULL) {
    rsxFree(buf);
    rsxFree(g_fill_verts);
    g_fill_verts = NULL;
    return 0;
  }

  /* Second fragment program: same inputs and sampler as g_tex_fp, but it
   * discards transparent texels. Both stay resident because one frame draws
   * the sprite pass and the UI pass with a different program. */
  memset(g_texui_fp_blob, 0, sizeof(g_texui_fp_blob));
  memcpy(g_texui_fp_blob, rhi_texui_fpo, rhi_texui_fpo_size);
  g_texui_fp = (rsxFragmentProgram *)g_texui_fp_blob;

  rsxFragmentProgramGetUCode(g_texui_fp, &fp_ucode, &fpsize);

  buf = rsxMemalign(64, fpsize);
  if (buf == NULL) {
    rsxFree(g_tex_verts);
    g_tex_verts = NULL;
    return 0;
  }
  memcpy(buf, fp_ucode, fpsize);
  if (rsxAddressToOffset(buf, &g_texui_fp_offset) != 0) {
    rsxFree(buf);
    rsxFree(g_tex_verts);
    g_tex_verts = NULL;
    return 0;
  }
  g_texui_fp_ucode_mem = buf;

  g_ui_verts = rsxMemalign(64, RHI_MAX_TEX_QUADS * 4 * RHI_TEX_FLOATS * sizeof(float));
  if (g_ui_verts == NULL) {
    rsxFree(g_tex_verts);
    g_tex_verts = NULL;
    rsxFree(buf);
    rsxFree(g_fill_verts);
    g_fill_verts = NULL;
    return 0;
  }

  g_blend_verts = rsxMemalign(64, RHI_MAX_BLEND_QUADS * 4 * RHI_FILL_FLOATS * sizeof(float));
  if (g_blend_verts == NULL) {
    rsxFree(g_tex_verts);
    g_tex_verts = NULL;
    rsxFree(buf);
    rsxFree(g_fill_verts);
    g_fill_verts = NULL;
    return 0;
  }

  return 1;
}

static void pipeline_free(void)
{
  int i;
  for (i = 0; i < (int)(RHI_TEXTURE_SLOTS - 2u); i++) {
    if (g_extra_tex[i].mem) rsxFree(g_extra_tex[i].mem);
    memset(&g_extra_tex[i], 0, sizeof(g_extra_tex[i]));
  }
  if (g_blend_verts)
    rsxFree(g_blend_verts);
  if (g_texui_fp_ucode_mem)
    rsxFree(g_texui_fp_ucode_mem);
  if (g_ui_verts)
    rsxFree(g_ui_verts);
  if (g_tex_verts)
    rsxFree(g_tex_verts);
  if (g_tex_fp_ucode_mem)
    rsxFree(g_tex_fp_ucode_mem);
  if (g_rect_fp_ucode_mem)
    rsxFree(g_rect_fp_ucode_mem);
  if (g_fill_verts)
    rsxFree(g_fill_verts);
  g_blend_verts = NULL;
  g_ui_verts = NULL;
  g_tex_verts = NULL;
  g_fill_verts = NULL;
  g_texui_fp_ucode_mem = NULL;
  g_tex_fp_ucode_mem = NULL;
  g_rect_fp_ucode_mem = NULL;
}

/* ------------------------------------------------------------------ */
/* Public API                                                          */
/* ------------------------------------------------------------------ */

static int init_backend(int width, int height, void *host_addr, int host_size)
{
  videoState state;
  videoConfiguration config;
  videoResolution resolution;
  u32 depth_size;

  if (host_addr == NULL || host_size <= 0)
    return 0;
  g_arena_bytes = (u32)host_size;

  if (!rsx2d_init_context(host_addr, (u32)host_size))
    return 0;

  if (videoGetState(0, 0, &state) != 0 || state.state != 0) {
    rsxFinish(g_ctx, 0);
    g_ctx = NULL;
    return 0;
  }
  if (videoGetResolution(state.displayMode.resolution, &resolution) != 0) {
    rsxFinish(g_ctx, 0);
    g_ctx = NULL;
    return 0;
  }

  g_res_width = resolution.width;
  g_res_height = resolution.height;
  /* The caller's target wins when it names a positive size; the video mode
   * still supplies the display configuration below. */
  if (width > 0 && height > 0) {
    g_res_width = (u32)width;
    g_res_height = (u32)height;
  }

  memset(&config, 0, sizeof(config));
  config.resolution = state.displayMode.resolution;
  config.format = VIDEO_BUFFER_FORMAT_XRGB;
  config.pitch = resolution.width * sizeof(u32);
  config.aspect = state.displayMode.aspect;

  wait_rsx_idle(g_ctx);
  if (videoConfigure(0, &config, NULL, 0) != 0) {
    rsxFinish(g_ctx, 0);
    g_ctx = NULL;
    return 0;
  }
  g_presentation_hz = RHI_PRESENTATION_60HZ;
  g_present_interval = 1;
  g_next_present_vblank = 0;
  g_flip_mode = GCM_FLIP_VSYNC;
  gcmSetFlipMode(g_flip_mode);

  /* Z16 depth: 2 bytes per texel, exact-size allocation. */
  depth_size = (u32)resolution.width * (u32)resolution.height * 2u;
  g_depth_buffer = rsxMemalign(64, depth_size);
  if (g_depth_buffer == NULL) {
    rsxFinish(g_ctx, 0);
    g_ctx = NULL;
    return 0;
  }
  if (rsxAddressToOffset(g_depth_buffer, &g_depth_offset) != 0) {
    rsxFree(g_depth_buffer);
    g_depth_buffer = NULL;
    rsxFinish(g_ctx, 0);
    g_ctx = NULL;
    return 0;
  }
  g_depth_buffer_size = depth_size;

  if (!pipeline_init()) {
    rsxFree(g_depth_buffer);
    g_depth_buffer = NULL;
    rsxFinish(g_ctx, 0);
    g_ctx = NULL;
    return 0;
  }

  gcmResetFlipStatus();
  return 1;
}

int rhi_init(int width, int height, void *host_addr, int host_size)
{
  if (!init_backend(width, height, host_addr, host_size)) {
    g_last_error = RHI_INIT;
    return 0;
  }
  return 1;
}

static void clear_texture_backend(void);

void rhi_shutdown(void)
{
  if (g_ctx == NULL)
    return;
  pipeline_free();
  clear_texture_backend();
  if (g_depth_buffer) {
    rsxFree(g_depth_buffer);
    g_depth_buffer = NULL;
  }
  rsxFinish(g_ctx, 1);
  g_ctx = NULL;
}

int rhi_get_resolution(int *width, int *height)
{
  if (width)
    *width = (int)g_res_width;
  if (height)
    *height = (int)g_res_height;
  return g_res_width > 0 && g_res_height > 0;
}

static rhi_fb g_framebuffers[RHI_RSX_MAX_FRAMEBUFFERS];

static rhi_fb *framebuffer_find(int id)
{
  int i;
  for (i = 0; i < RHI_RSX_MAX_FRAMEBUFFERS; i++) {
    if (g_framebuffers[i].ptr != NULL && g_framebuffers[i].id == id)
      return &g_framebuffers[i];
  }
  return NULL;
}

void rhi_bind_framebuffer(int id)
{
  rhi_fb *buffer = framebuffer_find(id);
  gcmSurface sf;

  if (buffer == NULL)
    return;

  memset(&sf, 0, sizeof(sf));
  sf.colorFormat = GCM_SURFACE_X8R8G8B8;
  sf.colorTarget = GCM_SURFACE_TARGET_0;
  sf.colorLocation[0] = GCM_LOCATION_RSX;
  sf.colorOffset[0] = buffer->offset;
  sf.colorPitch[0] = (u32)sizeof(u32) * (u32)buffer->width;

  sf.colorLocation[1] = GCM_LOCATION_RSX;
  sf.colorLocation[2] = GCM_LOCATION_RSX;
  sf.colorLocation[3] = GCM_LOCATION_RSX;
  sf.colorOffset[1] = 0;
  sf.colorOffset[2] = 0;
  sf.colorOffset[3] = 0;
  sf.colorPitch[1] = 64;
  sf.colorPitch[2] = 64;
  sf.colorPitch[3] = 64;

  sf.depthFormat = GCM_SURFACE_ZETA_Z16;
  sf.depthLocation = GCM_LOCATION_RSX;
  sf.depthOffset = g_depth_offset;
  sf.depthPitch = (u32)sizeof(u16) * (u32)buffer->width;

  sf.type = GCM_SURFACE_TYPE_LINEAR;
  sf.antiAlias = GCM_SURFACE_CENTER_1;

  sf.width = (u16)buffer->width;
  sf.height = (u16)buffer->height;
  sf.x = 0;
  sf.y = 0;

  rsxSetSurface(g_ctx, &sf);
}

void rhi_clear(uint32_t rgb)
{
  uint32_t bg = 0xff000000 | (rgb & 0x00ffffff);
  rsxSetClearColor(g_ctx, bg);
  rsxSetClearDepthStencil(g_ctx, 0xffffffff);
  rsxClearSurface(g_ctx, GCM_CLEAR_R | GCM_CLEAR_G | GCM_CLEAR_B |
                            GCM_CLEAR_A | GCM_CLEAR_S | GCM_CLEAR_Z);
}

/* Wait for the previous flip to latch. Same policy as the rewind waits
 * (100 ms, reported through rhi_log_line), but here the exit is "log and
 * follow the normal path": if the flip really never completed, gcmSetFlip
 * reports the failure downstream (rhi_present returns 0) instead of hanging
 * here, and the next frame repeats the timeout line with the real status. */
static void wait_flip(void)
{
  s64 wait_start = sysGetSystemTime();
  while (gcmGetFlipStatus() != 0) {
    if (sysGetSystemTime() - wait_start >= (s64)RHI_REWIND_TIMEOUT_US) {
      u32 wait_us = (u32)(sysGetSystemTime() - wait_start);
      char line[96];
      g_rewind.flip_timeouts++;
      g_rewind.last_flip_status = gcmGetFlipStatus();
      g_rewind.last_flip_wait_us = wait_us;
      snprintf(line, sizeof(line), "[rsx] flip TIMEOUT status=%u wait=%uus",
               g_rewind.last_flip_status, wait_us);
      rewind_log(line);
      break;
    }
    usleep(200);
  }
  gcmResetFlipStatus();
}

static int flip_buffer(int id)
{
  if (gcmSetFlip(g_ctx, id) != 0)
    return 0;

  rsxFlushBuffer(g_ctx);
  gcmSetWaitFlip(g_ctx);
  return 1;
}

void rhi_flip(int id)
{
  (void)flip_buffer(id);
}

int rhi_set_presentation_hz(int hz)
{
  if (hz != RHI_PRESENTATION_30HZ &&
      hz != RHI_PRESENTATION_60HZ)
    return 0;

  g_presentation_hz = hz;
  g_present_interval = (hz == RHI_PRESENTATION_30HZ) ? 2 : 1;
  /* Present the next frame immediately, then keep the new cadence. */
  g_next_present_vblank = 0;
  return 1;
}

int rhi_present(int id)
{
  u64 now;
  u64 next;

  if (g_present_interval < 1)
    g_present_interval = 1;

  now = gcmGetVBlankCount();
  if (g_next_present_vblank == 0)
    g_next_present_vblank = now;

  /* Wait for the next scheduled vblank. If the caller fell behind (a long
   * frame or a debugger pause), present immediately and resynchronize rather
   * than building a backlog. */
  now = gcmGetVBlankCount();
  if (now < g_next_present_vblank) {
    while (now < g_next_present_vblank) {
      usleep(200);
      now = gcmGetVBlankCount();
    }
  } else if (now > g_next_present_vblank) {
    g_next_present_vblank = now;
  }

  wait_flip();
  if (!flip_buffer(id)) {
    g_last_error = RHI_PRESENT;
    return 0;
  }

  next = gcmGetVBlankCount() + (u64)g_present_interval;
  g_next_present_vblank = next;
  return 1;
}

static int add_framebuffer_backend(int id, int width, int height)
{
  rhi_fb *buffer = NULL;
  int pitch, size, i;

  if (width <= 0 || height <= 0 || id < 0)
    return 0;
  for (i = 0; i < RHI_RSX_MAX_FRAMEBUFFERS; i++) {
    if (g_framebuffers[i].ptr != NULL && g_framebuffers[i].id == id) {
      buffer = &g_framebuffers[i];
      break;
    }
    if (g_framebuffers[i].ptr == NULL && buffer == NULL)
      buffer = &g_framebuffers[i];
  }
  if (buffer == NULL)
    return 0;
  if (buffer->ptr != NULL) {
    rsxFree(buffer->ptr);
    buffer->ptr = NULL;
  }
  pitch = (int)sizeof(u32) * width;
  size = pitch * height;

  buffer->ptr = (uint32_t *)rsxMemalign(64, size);
  if (buffer->ptr == NULL)
    return 0;

  if (rsxAddressToOffset(buffer->ptr, &buffer->offset) != 0) {
    rsxFree(buffer->ptr);
    buffer->ptr = NULL;
    return 0;
  }

  if (gcmSetDisplayBuffer(id, buffer->offset, pitch, width, height) != 0) {
    rsxFree(buffer->ptr);
    buffer->ptr = NULL;
    return 0;
  }

  buffer->width = width;
  buffer->height = height;
  buffer->id = id;
  return 1;
}

int rhi_add_framebuffer(int id, int width, int height)
{
  if (!add_framebuffer_backend(id, width, height)) {
    g_last_error = RHI_FRAMEBUFFER;
    return 0;
  }
  return 1;
}

/* ------------------------------------------------------------------ */
/* Geometry emission (NDC, top-left origin).                           */
/* ------------------------------------------------------------------ */

static void emit_fill(float *v, int x, int y, int w, int h, uint32_t color)
{
  float l = (float)x / (float)g_res_width * 2.0f - 1.0f;
  float r = (float)(x + w) / (float)g_res_width * 2.0f - 1.0f;
  float t = 1.0f - (float)y / (float)g_res_height * 2.0f;
  float b = 1.0f - (float)(y + h) / (float)g_res_height * 2.0f;
  float fr = (float)((color >> 16) & 0xff) / 255.0f;
  float fg = (float)((color >> 8) & 0xff) / 255.0f;
  float fb = (float)(color & 0xff) / 255.0f;
  float fa = (float)((color >> 24) & 0xff) / 255.0f;

  v[0] = l;  v[1] = t; v[2] = 0.0f; v[3] = fr; v[4] = fg; v[5] = fb; v[6] = fa; /* TL */
  v[7] = r;  v[8] = t; v[9] = 0.0f; v[10] = fr; v[11] = fg; v[12] = fb; v[13] = fa; /* TR */
  v[14] = r; v[15] = b; v[16] = 0.0f; v[17] = fr; v[18] = fg; v[19] = fb; v[20] = fa; /* BR */
  v[21] = l; v[22] = b; v[23] = 0.0f; v[24] = fr; v[25] = fg; v[26] = fb; v[27] = fa; /* BL */
}

/* use_alpha 0 keeps the sprite-pass behaviour: the quad is always fully
 * opaque, whatever the alpha byte in the command colour, so existing
 * TEXTURED_QUAD callers that pass a bare RGB colour are unaffected.  With
 * use_alpha 1 the alpha byte of the command colour also reaches the vertex;
 * the UI pass does not blend from it (see the discard/constant-alpha note in
 * AGENTS.md) but it keeps the emitted quad self-describing. */
static void emit_texquad(float *v, const RhiCmd *c, int use_alpha)
{
  int x = c->x;
  int y = c->y;
  int w = c->w;
  int h = c->h;
  float l = (float)x / (float)g_res_width * 2.0f - 1.0f;
  float r = (float)(x + w) / (float)g_res_width * 2.0f - 1.0f;
  float t = 1.0f - (float)y / (float)g_res_height * 2.0f;
  float b = 1.0f - (float)(y + h) / (float)g_res_height * 2.0f;
  float fr = (float)((c->color >> 16) & 0xff) / 255.0f;
  float fg = (float)((c->color >> 8) & 0xff) / 255.0f;
  float fb = (float)(c->color & 0xff) / 255.0f;
  float fa = use_alpha ? (float)((c->color >> 24) & 0xff) / 255.0f : 1.0f;
  float u0 = (float)c->u0 / (float)RHI_UV_SCALE;
  float v0 = (float)c->v0 / (float)RHI_UV_SCALE;
  float u1 = (float)c->u1 / (float)RHI_UV_SCALE;
  float v1 = (float)c->v1 / (float)RHI_UV_SCALE;

  v[0] = l; v[1] = t; v[2] = 0.0f; v[3] = fr; v[4] = fg; v[5] = fb; v[6] = fa; v[7] = u0; v[8] = v0;
  v[9] = r; v[10] = t; v[11] = 0.0f; v[12] = fr; v[13] = fg; v[14] = fb; v[15] = fa; v[16] = u1; v[17] = v0;
  v[18] = r; v[19] = b; v[20] = 0.0f; v[21] = fr; v[22] = fg; v[23] = fb; v[24] = fa; v[25] = u1; v[26] = v1;
  v[27] = l; v[28] = b; v[29] = 0.0f; v[30] = fr; v[31] = fg; v[32] = fb; v[33] = fa; v[34] = u0; v[35] = v1;
}

/* Load one of the two atlases into the shared texture unit and bind the
 * fragment program for the pass. Blend state is left to the caller: the
 * sprite pass and the UI pass do not blend the same way. */
static void tex_pass_begin(void *mem, u32 offset, int tw, int th,
                           rsxFragmentProgram *fp, u32 fp_offset)
{
  gcmTexture tex;
  (void)mem;

  memset(&tex, 0, sizeof(tex));
  tex.format = GCM_TEXTURE_FORMAT_A8R8G8B8 | GCM_TEXTURE_FORMAT_LIN;
  tex.mipmap = 1;
  tex.dimension = GCM_TEXTURE_DIMS_2D;
  tex.cubemap = GCM_FALSE;
  tex.remap = (GCM_TEXTURE_REMAP_TYPE_REMAP << GCM_TEXTURE_REMAP_TYPE_B_SHIFT) |
              (GCM_TEXTURE_REMAP_TYPE_REMAP << GCM_TEXTURE_REMAP_TYPE_G_SHIFT) |
              (GCM_TEXTURE_REMAP_TYPE_REMAP << GCM_TEXTURE_REMAP_TYPE_R_SHIFT) |
              (GCM_TEXTURE_REMAP_TYPE_REMAP << GCM_TEXTURE_REMAP_TYPE_A_SHIFT) |
              (GCM_TEXTURE_REMAP_COLOR_B << GCM_TEXTURE_REMAP_COLOR_B_SHIFT) |
              (GCM_TEXTURE_REMAP_COLOR_G << GCM_TEXTURE_REMAP_COLOR_G_SHIFT) |
              (GCM_TEXTURE_REMAP_COLOR_R << GCM_TEXTURE_REMAP_COLOR_R_SHIFT) |
              (GCM_TEXTURE_REMAP_COLOR_A << GCM_TEXTURE_REMAP_COLOR_A_SHIFT);
  tex.width = (u16)tw;
  tex.height = (u16)th;
  tex.depth = 1;
  tex.pitch = (u32)tw * 4u;
  tex.location = GCM_LOCATION_RSX;
  tex.offset = offset;
  rsxLoadTexture(g_ctx, g_tex_unit->index, &tex);

  rsxTextureControl(g_ctx, g_tex_unit->index, GCM_TRUE, 0 << 8, 12 << 8,
                    GCM_TEXTURE_MAX_ANISO_1);
  /* The renderer is for pixel-art sprites at integer scales. Point sampling
   * keeps every source texel exact; linear sampling blended neighbouring
   * atlas cells at tile edges and produced a visible grid across the map. */
  rsxTextureFilter(g_ctx, g_tex_unit->index, 0,
                   GCM_TEXTURE_NEAREST, GCM_TEXTURE_NEAREST, GCM_TEXTURE_CONVOLUTION_QUINCUNX);
  rsxTextureWrapMode(g_ctx, g_tex_unit->index,
                     GCM_TEXTURE_CLAMP_TO_EDGE, GCM_TEXTURE_CLAMP_TO_EDGE,
                     GCM_TEXTURE_CLAMP_TO_EDGE, 0, GCM_TEXTURE_ZFUNC_LESS, 0);
  rsxSetBlendFunc(g_ctx, GCM_SRC_ALPHA, GCM_ONE_MINUS_SRC_ALPHA, GCM_SRC_ALPHA,
                  GCM_ONE_MINUS_SRC_ALPHA);
  rsxSetBlendEquation(g_ctx, GCM_FUNC_ADD, GCM_FUNC_ADD);
  rsxSetBlendEnable(g_ctx, GCM_TRUE);

  rsxLoadVertexProgram(g_ctx, g_tex_vp, g_tex_vp_ucode);
  rsxLoadFragmentProgramLocation(g_ctx, fp, fp_offset, GCM_LOCATION_RSX);

  rsxInvalidateTextureCache(g_ctx, GCM_INVALIDATE_TEXTURE);
}

/* Bind one of the textured passes' vertex arrays and issue the draw for
 * quads [first_quad, first_quad + quads). */
static void tex_pass_draw(void *verts, int first_quad, int quads)
{
  u32 v_offset;

  verts = (float *)verts + first_quad * 4 * RHI_TEX_FLOATS;
  sync_range(verts, (u32)quads * 4u * RHI_TEX_FLOATS * sizeof(float));
  rsxAddressToOffset(verts, &v_offset);
  rsxBindVertexArrayAttrib(g_ctx, g_tex_attr_pos->index, 0, v_offset,
                           RHI_TEX_FLOATS * sizeof(float), 3, GCM_VERTEX_DATA_TYPE_F32,
                           GCM_LOCATION_RSX);
  rsxBindVertexArrayAttrib(g_ctx, g_tex_attr_color->index, 0,
                           v_offset + 3 * sizeof(float), RHI_TEX_FLOATS * sizeof(float),
                           4, GCM_VERTEX_DATA_TYPE_F32, GCM_LOCATION_RSX);
  rsxBindVertexArrayAttrib(g_ctx, g_tex_attr_uv->index, 0,
                           v_offset + 7 * sizeof(float), RHI_TEX_FLOATS * sizeof(float),
                           2, GCM_VERTEX_DATA_TYPE_F32, GCM_LOCATION_RSX);

  rsxDrawVertexArray(g_ctx, GCM_TYPE_QUADS, 0, quads * 4);
  rsxInvalidateVertexCache(g_ctx);
}

typedef struct rhi_draw_run {
  u16 first;
  u16 count;
  u8 kind;
  u8 alpha;
  u8 texture_slot;
  u16 clip_x, clip_y, clip_w, clip_h;
} rhi_draw_run;

/* Singleton renderer: frame submission is not re-entrant, so keeping the
 * run table out of the PPU stack preserves the small default thread stack. */
static rhi_draw_run g_draw_runs[RHI_MAX_CMDS];

static void rect_pass_draw(void *verts, int first_quad, int quads)
{
  u32 v_offset;
  float *first;

  if (quads <= 0)
    return;
  first = (float *)verts + first_quad * 4 * RHI_FILL_FLOATS;
  sync_range(first, (u32)quads * 4u * RHI_FILL_FLOATS * sizeof(float));
  rsxLoadVertexProgram(g_ctx, g_rect_vp, g_rect_vp_ucode);
  rsxLoadFragmentProgramLocation(g_ctx, g_rect_fp, g_rect_fp_offset, GCM_LOCATION_RSX);
  rsxAddressToOffset(first, &v_offset);
  rsxBindVertexArrayAttrib(g_ctx, g_attr_pos->index, 0, v_offset,
                           RHI_FILL_FLOATS * sizeof(float), 3,
                           GCM_VERTEX_DATA_TYPE_F32, GCM_LOCATION_RSX);
  rsxBindVertexArrayAttrib(g_ctx, g_attr_color->index, 0,
                           v_offset + 3 * sizeof(float),
                           RHI_FILL_FLOATS * sizeof(float), 4,
                           GCM_VERTEX_DATA_TYPE_F32, GCM_LOCATION_RSX);
  rsxDrawVertexArray(g_ctx, GCM_TYPE_QUADS, 0, quads * 4);
  rsxInvalidateVertexCache(g_ctx);
}

int rhi_draw(const RhiCmd *commands, int count)
{
  int i, runs_n = 0, fill_count = 0, blend_count = 0, tex_count = 0, ui_count = 0;
  int clip_x = 0, clip_y = 0, clip_w = (int)g_res_width, clip_h = (int)g_res_height;
  u16 x = 0, y = 0, w = (u16)g_res_width, h = (u16)g_res_height;
  f32 min = 0.0f, max = 1.0f, scale[4], offset[4];

  if (commands == NULL || count <= 0)
    return 0;
  g_stats.submitted += count;
  if (count > RHI_MAX_CMDS) {
    g_stats.dropped += count - RHI_MAX_CMDS;
    g_last_error = RHI_OVERFLOW;
    count = RHI_MAX_CMDS;
  }
  g_stats.drawn += count;

  /* Emit each kind into its RSX-local vertex stream, but record contiguous
   * compatible runs in submission order. This preserves caller ordering for
   * y-sorted entities and interleaved scene/UI composition without giving up
   * the inexpensive one-draw batch for an ordinary run of like commands. */
  for (i = 0; i < count; i++) {
    const RhiCmd *c = &commands[i];
    u32 kind = c->kind & RHI_CMD_KIND_MASK;
    u32 slot_code = (c->kind & RHI_CMD_TEXTURE_SLOT_MASK) >> RHI_CMD_TEXTURE_SLOT_SHIFT;
    u8 texture_slot = (u8)(slot_code ? slot_code - 1u :
                            (kind == RHI_CMD_TEXTURED_QUAD_UI ? 1u : 0u));
    int slot = -1;
    u8 alpha = (u8)(c->color >> 24);

    if (kind == RHI_CMD_RESET_CLIP) {
      clip_x = 0; clip_y = 0; clip_w = (int)g_res_width; clip_h = (int)g_res_height;
      continue;
    }
    if (kind == RHI_CMD_SET_CLIP) {
      int right, bottom;
      clip_x = c->x < 0 ? 0 : c->x; clip_y = c->y < 0 ? 0 : c->y;
      right = c->x + c->w; bottom = c->y + c->h;
      if (right > (int)g_res_width) right = (int)g_res_width;
      if (bottom > (int)g_res_height) bottom = (int)g_res_height;
      clip_w = right > clip_x ? right - clip_x : 0;
      clip_h = bottom > clip_y ? bottom - clip_y : 0;
      continue;
    }
    if (kind == RHI_CMD_FILL_RECT && fill_count < RHI_MAX_CMDS) {
      emit_fill((float *)g_fill_verts + fill_count * 4 * RHI_FILL_FLOATS,
                c->x, c->y, c->w, c->h, c->color);
      slot = fill_count++;
    } else if (kind == RHI_CMD_BLEND_RECT && blend_count < RHI_MAX_BLEND_QUADS) {
      emit_fill((float *)g_blend_verts + blend_count * 4 * RHI_FILL_FLOATS,
                c->x, c->y, c->w, c->h, c->color);
      slot = blend_count++;
    } else if ((kind == RHI_CMD_TEXTURED_QUAD ||
                kind == RHI_CMD_TEXTURED_QUAD_ALPHA) &&
               tex_count < RHI_MAX_TEX_QUADS) {
      emit_texquad((float *)g_tex_verts + tex_count * 4 * RHI_TEX_FLOATS, c,
                   kind == RHI_CMD_TEXTURED_QUAD_ALPHA);
      slot = tex_count++;
    } else if (kind == RHI_CMD_TEXTURED_QUAD_UI && ui_count < RHI_MAX_TEX_QUADS) {
      emit_texquad((float *)g_ui_verts + ui_count * 4 * RHI_TEX_FLOATS, c, 1);
      slot = ui_count++;
    }
    if (slot < 0)
      continue;

    if (runs_n > 0 && g_draw_runs[runs_n - 1].kind == kind &&
        g_draw_runs[runs_n - 1].texture_slot == texture_slot &&
        g_draw_runs[runs_n - 1].clip_x == (u16)clip_x && g_draw_runs[runs_n - 1].clip_y == (u16)clip_y &&
        g_draw_runs[runs_n - 1].clip_w == (u16)clip_w && g_draw_runs[runs_n - 1].clip_h == (u16)clip_h &&
        ((kind != RHI_CMD_BLEND_RECT &&
          kind != RHI_CMD_TEXTURED_QUAD_UI &&
          kind != RHI_CMD_TEXTURED_QUAD_ALPHA) ||
         g_draw_runs[runs_n - 1].alpha == alpha)) {
      g_draw_runs[runs_n - 1].count++;
    } else {
      g_draw_runs[runs_n].first = (u16)slot;
      g_draw_runs[runs_n].count = 1;
      g_draw_runs[runs_n].kind = (u8)kind;
      g_draw_runs[runs_n].alpha = alpha;
      g_draw_runs[runs_n].texture_slot = texture_slot;
      g_draw_runs[runs_n].clip_x = (u16)clip_x; g_draw_runs[runs_n].clip_y = (u16)clip_y;
      g_draw_runs[runs_n].clip_w = (u16)clip_w; g_draw_runs[runs_n].clip_h = (u16)clip_h;
      runs_n++;
    }
  }

  rsxSetColorMask(g_ctx, GCM_COLOR_MASK_B | GCM_COLOR_MASK_G |
                          GCM_COLOR_MASK_R | GCM_COLOR_MASK_A);
  scale[0] = w * 0.5f; scale[1] = h * -0.5f; scale[2] = (max - min) * 0.5f; scale[3] = 0.0f;
  offset[0] = x + w * 0.5f; offset[1] = y + h * 0.5f; offset[2] = (max + min) * 0.5f; offset[3] = 0.0f;
  rsxSetViewport(g_ctx, x, y, w, h, min, max, scale, offset);
  rsxSetScissor(g_ctx, x, y, w, h);
  rsxSetDepthTestEnable(g_ctx, GCM_FALSE);
  rsxSetDepthWriteEnable(g_ctx, 0);
  rsxSetLogicOpEnable(g_ctx, GCM_FALSE);
  rsxSetShadeModel(g_ctx, GCM_SHADE_MODEL_SMOOTH);
  rsxSetFrontFace(g_ctx, GCM_FRONTFACE_CCW);
  rsxSetZMinMaxControl(g_ctx, GCM_FALSE, GCM_TRUE, GCM_FALSE);
  for (i = 0; i < 8; i++) rsxSetViewportClip(g_ctx, i, w, h);

  for (i = 0; i < runs_n; i++) {
    const rhi_draw_run *run = &g_draw_runs[i];
    u32 ca = (u32)run->alpha << 24;
    void *texture_mem = NULL;
    u32 texture_offset = 0;
    int texture_w = 0, texture_h = 0;
    if (run->clip_w == 0 || run->clip_h == 0) continue;
    rsxSetScissor(g_ctx, run->clip_x, run->clip_y, run->clip_w, run->clip_h);
    switch (run->kind) {
    case RHI_CMD_FILL_RECT:
      rsxSetBlendEnable(g_ctx, GCM_FALSE);
      rect_pass_draw(g_fill_verts, run->first, run->count);
      break;
    case RHI_CMD_BLEND_RECT:
      if (ca == 0u) break;
      rsxSetBlendColor(g_ctx, ca, ca);
      rsxSetBlendFunc(g_ctx, GCM_CONSTANT_ALPHA, GCM_ONE_MINUS_CONSTANT_ALPHA,
                      GCM_CONSTANT_ALPHA, GCM_ONE_MINUS_CONSTANT_ALPHA);
      rsxSetBlendEquation(g_ctx, GCM_FUNC_ADD, GCM_FUNC_ADD);
      rsxSetBlendEnable(g_ctx, GCM_TRUE);
      rect_pass_draw(g_blend_verts, run->first, run->count);
      break;
    case RHI_CMD_TEXTURED_QUAD:
      if (!texture_slot_get(run->texture_slot, &texture_mem, &texture_offset, &texture_w, &texture_h) || texture_w <= 0 || texture_h <= 0) break;
      tex_pass_begin(texture_mem, texture_offset, texture_w, texture_h, g_tex_fp, g_tex_fp_offset);
      tex_pass_draw(g_tex_verts, run->first, run->count);
      break;
    case RHI_CMD_TEXTURED_QUAD_ALPHA:
      if (ca == 0u || !texture_slot_get(run->texture_slot, &texture_mem, &texture_offset, &texture_w, &texture_h) || texture_w <= 0 || texture_h <= 0) break;
      /* RPCS3 ignores ordinary fragment SRC_ALPHA on the display buffer.
       * texui provides a stable texel-alpha cutout; the command alpha fades
       * that cutout through the constant-alpha blend register. */
      tex_pass_begin(texture_mem, texture_offset, texture_w, texture_h,
                     g_texui_fp, g_texui_fp_offset);
      rsxSetBlendColor(g_ctx, ca, ca);
      rsxSetBlendFunc(g_ctx, GCM_CONSTANT_ALPHA, GCM_ONE_MINUS_CONSTANT_ALPHA,
                      GCM_CONSTANT_ALPHA, GCM_ONE_MINUS_CONSTANT_ALPHA);
      rsxSetBlendEquation(g_ctx, GCM_FUNC_ADD, GCM_FUNC_ADD);
      rsxSetBlendEnable(g_ctx, GCM_TRUE);
      tex_pass_draw(g_tex_verts, run->first, run->count);
      break;
    case RHI_CMD_TEXTURED_QUAD_UI:
      if (ca == 0u || !texture_slot_get(run->texture_slot, &texture_mem, &texture_offset, &texture_w, &texture_h) || texture_w <= 0 || texture_h <= 0) break;
      tex_pass_begin(texture_mem, texture_offset, texture_w, texture_h, g_texui_fp, g_texui_fp_offset);
      rsxSetBlendColor(g_ctx, ca, ca);
      rsxSetBlendFunc(g_ctx, GCM_CONSTANT_ALPHA, GCM_ONE_MINUS_CONSTANT_ALPHA,
                      GCM_CONSTANT_ALPHA, GCM_ONE_MINUS_CONSTANT_ALPHA);
      rsxSetBlendEquation(g_ctx, GCM_FUNC_ADD, GCM_FUNC_ADD);
      rsxSetBlendEnable(g_ctx, GCM_TRUE);
      tex_pass_draw(g_ui_verts, run->first, run->count);
      break;
    }
  }
  rsxSetBlendEnable(g_ctx, GCM_FALSE);
  rsxSetDepthTestEnable(g_ctx, GCM_TRUE);
  rsxSetDepthWriteEnable(g_ctx, 1);
  return count;
}

static int set_texture_backend(int width, int height, const void *rgba)
{
  u32 size;

  if (rgba == NULL || width <= 0 || height <= 0 || (width % 16) != 0 ||
      width > RHI_TEXTURE_MAX_DIM || height > RHI_TEXTURE_MAX_DIM)
    return 0;
  size = (u32)width * (u32)height * 4u;

  if (g_tex_mem == NULL || size > g_tex_cap) {
    void *mem;
    mem = rsxMemalign(64, size);
    if (mem == NULL)
      return 0;
    if (g_tex_mem != NULL)
      rsxFree(g_tex_mem);
    g_tex_mem = mem;
    g_tex_cap = size;
    if (rsxAddressToOffset(g_tex_mem, &g_tex_offset) != 0) {
      rsxFree(g_tex_mem);
      g_tex_mem = NULL;
      g_tex_cap = 0;
      return 0;
    }
  }

  memcpy(g_tex_mem, rgba, size);
  /* Flush the PPU-written pixels once, here. The draw path used to repeat
   * this full-atlas cache walk for every run, which made heavily fragmented
   * scenes spend most of a frame re-flushing the same textures. */
  sync_range(g_tex_mem, size);
  g_tex_w = width;
  g_tex_h = height;
  return 1;
}

static void clear_texture_backend(void)
{
  if (g_tex_mem) {
    rsxFree(g_tex_mem);
    g_tex_mem = NULL;
  }
  g_tex_offset = 0;
  g_tex_cap = 0;
  g_tex_w = 0;
  g_tex_h = 0;
}

static int set_ui_texture_backend(int width, int height, const void *rgba)
{
  u32 size;

  if (rgba == NULL || width <= 0 || height <= 0 || (width % 16) != 0 ||
      width > RHI_TEXTURE_MAX_DIM || height > RHI_TEXTURE_MAX_DIM)
    return 0;
  size = (u32)width * (u32)height * 4u;

  if (g_ui_mem == NULL || size > g_ui_cap) {
    void *mem;
    mem = rsxMemalign(64, size);
    if (mem == NULL)
      return 0;
    if (g_ui_mem != NULL)
      rsxFree(g_ui_mem);
    g_ui_mem = mem;
    g_ui_cap = size;
    if (rsxAddressToOffset(g_ui_mem, &g_ui_offset) != 0) {
      rsxFree(g_ui_mem);
      g_ui_mem = NULL;
      g_ui_cap = 0;
      return 0;
    }
  }

  memcpy(g_ui_mem, rgba, size);
  sync_range(g_ui_mem, size);
  g_ui_w = width;
  g_ui_h = height;
  return 1;
}

static void rhi_clear_ui_texture(void)
{
  if (g_ui_mem) {
    rsxFree(g_ui_mem);
    g_ui_mem = NULL;
  }
  g_ui_offset = 0;
  g_ui_cap = 0;
  g_ui_w = 0;
  g_ui_h = 0;
}

/* Rejections are never silent: the caller sees 0, rhi_last_error reports
 * RHI_TEXTURE and the reason reaches the boot log through rhi_log_line (the
 * hook the game defines). Without the hook it falls back to stderr. */
static void texture_reject(int slot, const char *reason)
{
  char line[160];
  snprintf(line, sizeof(line), "texture slot %d rejected: %s", slot, reason);
  if (rhi_log_line != NULL)
    rhi_log_line(line);
  else
    fprintf(stderr, "[bones_rhi] %s\n", line);
  g_last_error = RHI_TEXTURE;
}

int rhi_set_texture_slot(int slot, int width, int height, const void *rgba)
{
  rhi_texture_slot *t;
  u32 size;
  char reason[64];
  if (rgba == NULL) {
    texture_reject(slot, "no data");
    return 0;
  }
  if (width <= 0 || height <= 0) {
    snprintf(reason, sizeof(reason), "empty size %dx%d", width, height);
    texture_reject(slot, reason);
    return 0;
  }
  if (slot < 0 || slot >= (int)RHI_TEXTURE_SLOTS) {
    snprintf(reason, sizeof(reason), "slot outside 0..%d",
             (int)RHI_TEXTURE_SLOTS - 1);
    texture_reject(slot, reason);
    return 0;
  }
  /* PS3 pitch rule: width * 4 bytes must be 64-byte aligned. Rejecting here
   * keeps a bad upload from sampling garbage later. */
  if ((width % 16) != 0) {
    snprintf(reason, sizeof(reason), "width %d%%16 != 0", width);
    texture_reject(slot, reason);
    return 0;
  }
  if (width > RHI_TEXTURE_MAX_DIM || height > RHI_TEXTURE_MAX_DIM) {
    snprintf(reason, sizeof(reason), "dimension %dx%d > %d",
             width, height, RHI_TEXTURE_MAX_DIM);
    texture_reject(slot, reason);
    return 0;
  }
  if (slot == 0) {
    if (set_texture_backend(width, height, rgba))
      return 1;
    g_last_error = RHI_TEXTURE;
    return 0;
  }
  if (slot == 1) {
    if (set_ui_texture_backend(width, height, rgba))
      return 1;
    g_last_error = RHI_TEXTURE;
    return 0;
  }
  t = &g_extra_tex[slot - 2]; size = (u32)width * (u32)height * 4u;
  if (t->mem == NULL || size > t->cap) {
    void *mem = rsxMemalign(64, size);
    if (mem == NULL) return 0;
    if (t->mem) rsxFree(t->mem);
    t->mem = mem; t->cap = size;
    if (rsxAddressToOffset(t->mem, &t->offset) != 0) { rsxFree(t->mem); memset(t, 0, sizeof(*t)); return 0; }
  }
  memcpy(t->mem, rgba, size); sync_range(t->mem, size); t->w = width; t->h = height; return 1;
}

void rhi_clear_texture_slot(int slot)
{
  rhi_texture_slot *t;
  if (slot == 0) { clear_texture_backend(); return; }
  if (slot == 1) { rhi_clear_ui_texture(); return; }
  if (slot < 2 || slot >= (int)RHI_TEXTURE_SLOTS) return;
  t = &g_extra_tex[slot - 2]; if (t->mem) rsxFree(t->mem); memset(t, 0, sizeof(*t));
}

/* ------------------------------------------------------------------ */
/* Diagnostics                                                         */
/* ------------------------------------------------------------------ */

static int live_texture_count(void)
{
  int i, n = 0;
  if (g_tex_mem != NULL)
    n++;
  if (g_ui_mem != NULL)
    n++;
  for (i = 0; i < (int)(RHI_TEXTURE_SLOTS - 2u); i++) {
    if (g_extra_tex[i].mem != NULL)
      n++;
  }
  return n;
}

void rhi_stats(RhiStats *out)
{
  if (out == NULL)
    return;
  out->submitted = (int32_t)g_stats.submitted;
  out->drawn = (int32_t)g_stats.drawn;
  out->dropped = (int32_t)g_stats.dropped;
  out->textures = (int32_t)live_texture_count();
  out->arenaBytes = (int32_t)g_arena_bytes;
}

int rhi_last_error(void)
{
  return g_last_error;
}
