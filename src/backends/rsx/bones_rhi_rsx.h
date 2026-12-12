#ifndef BONES_RHI_RSX_H
#define BONES_RHI_RSX_H

#include <stdint.h>

/* bones_rhi RSX backend — 2D renderer for the PS3 RSX (PSL1GHT GCM).
 *
 * Fork of ps3_rsx2d, pruned to the bones_rhi contract. The backend fills
 * per-kind vertex streams from one command list and draws contiguous
 * compatible runs in submission order:
 *   - FILL_RECT     solid quads, blend off
 *   - BLEND_RECT    translucent quads, alpha from 0xAARRGGBB, constant-alpha
 *   - TEXTURED_QUAD opaque sprite quads sampling a texture slot, src-alpha
 *   - TEXTURED_QUAD_UI / _ALPHA  texel-alpha cutout sampling a slot, faded
 *                   through the constant-alpha blend register (RPCS3 ignores
 *                   fragment alpha with SRC_ALPHA on the display buffer)
 *
 * Both textured passes resolve their UVs against the slot named in the
 * command kind, and the command alpha is a per-quad fade for the two cutout
 * kinds. Submission order is significant: background to foreground.
 */

#define BONES_RHI_CMD_FILL_RECT     1u
#define BONES_RHI_CMD_TEXTURED_QUAD 2u
#define BONES_RHI_CMD_BLEND_RECT    3u
#define BONES_RHI_CMD_TEXTURED_QUAD_UI 4u
#define BONES_RHI_CMD_TEXTURED_QUAD_ALPHA 5u
#define BONES_RHI_CMD_SET_CLIP 6u
#define BONES_RHI_CMD_RESET_CLIP 7u

/* Texture slot is encoded in the high bits of kind, keeping the command ABI
 * stable. Slot zero selects the legacy default (scene=0, UI=1); helpers
 * encode any explicit slot 0..14 (the 4-bit field stores slot + 1, so slot 15
 * would alias slot 0). */
#define BONES_RHI_TEXTURE_SLOTS 15u
#define BONES_RHI_CMD_KIND_MASK 0xffu
#define BONES_RHI_CMD_TEXTURE_SLOT_SHIFT 8u
#define BONES_RHI_CMD_TEXTURE_SLOT_MASK \
  (0x0fu << BONES_RHI_CMD_TEXTURE_SLOT_SHIFT)
#define BONES_RHI_CMD_WITH_TEXTURE(kind, slot) \
  ((uint32_t)(kind) | (((uint32_t)(slot) + 1u) << BONES_RHI_CMD_TEXTURE_SLOT_SHIFT))

/* Fixed-point UV encoding: u0..v1 are integer coordinates over [0, 1] in
 * 1/65536 units, addressed at texel centres. */
#define BONES_RHI_UV_SCALE 65536

#define BONES_RHI_PRESENTATION_30HZ 30
#define BONES_RHI_PRESENTATION_60HZ 60

#define BONES_RHI_MAX_FRAMEBUFFERS 2

/* Command buffer reserved inside the host arena. */
#define BONES_RHI_CB_SIZE 0x100000u

/* Largest texture the RSX backend accepts per dimension. Anything taller or
 * wider is rejected (reTexture) instead of risking a bad allocation. */
#define BONES_RHI_TEXTURE_MAX_DIM 4096

/* 40-byte command; layout shared with RhiCmd in src/bones_rhi.nim. */
typedef struct RhiCmd {
  uint32_t kind;
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
  int32_t u0;
  int32_t v0;
  int32_t u1;
  int32_t v1;
  uint32_t color; /* 0x00RRGGBB fill, 0xAARRGGBB blend/cutout fade */
} RhiCmd;

/* Display buffer owned by the backend. */
typedef struct bones_rhi_fb {
  int width;
  int height;
  int id;
  uint32_t *ptr;
  uint32_t offset;
} bones_rhi_fb;

/* Diagnostics; layout shared with RhiStats in src/bones_rhi.nim. Nim's
 * `int` is the target word size, so on ppc64 each field is 8 bytes and the
 * struct is 40 bytes. */
typedef struct RhiStats {
  int64_t submitted;
  int64_t drawn;
  int64_t dropped;
  int64_t textures;
  int64_t arenaBytes;
} RhiStats;

/* Compile-time ABI guards. */
typedef char bones_rhi_cmd_size_must_be_40[(sizeof(RhiCmd) == 40) ? 1 : -1];
typedef char bones_rhi_stats_size_must_match_nim_int[
  (sizeof(RhiStats) == 5 * sizeof(int64_t)) ? 1 : -1];

/* Matches RhiError in src/bones_rhi.nim. */
typedef enum bones_rhi_error {
  BONES_RHI_OK = 0,
  BONES_RHI_INIT = 1,
  BONES_RHI_FRAMEBUFFER = 2,
  BONES_RHI_PRESENT = 3,
  BONES_RHI_TEXTURE = 4,
  BONES_RHI_OVERFLOW = 5
} bones_rhi_error;

/* host_addr/host_size come from the caller's own arena; the command buffer
 * (1 MiB) and the vertex streams live inside it. width/height name the target
 * resolution; when the video mode answers, that mode wins. */
int bones_rhi_init(int width, int height, void *host_addr, int host_size);
void bones_rhi_shutdown(void);

int bones_rhi_get_resolution(int *width, int *height);

/* Display buffers. Register one entry per back buffer, then alternate with
 * bones_rhi_bind_framebuffer / bones_rhi_flip. */
int bones_rhi_add_framebuffer(int id, int width, int height);
void bones_rhi_bind_framebuffer(int id);
void bones_rhi_clear(uint32_t rgb);

/* Called once at the start of each rendered frame, before any clear/draw. */
int bones_rhi_begin_frame(void);

/* Draw a command list. Returns the number of commands accepted; commands past
 * the 8192 limit are dropped (observable through stats/last_error). */
int bones_rhi_draw(const RhiCmd *cmds, int count);

void bones_rhi_flip(int id);
int bones_rhi_present(int id);
int bones_rhi_set_presentation_hz(int hz);

/* Texture slots. Slots 0 and 1 are the legacy scene/UI atlases; 2..14 are
 * general. Pitch is width * 4 and must be 64-byte aligned. */
int bones_rhi_set_texture_slot(int slot, int width, int height, const void *rgba);
void bones_rhi_clear_texture_slot(int slot);

/* UI helpers: quads plus the baked monochrome font, appended to the caller's
 * command array and always returning the new count. */
int bones_rhi_ui_fill(RhiCmd *cmds, int i, int max,
                      int x, int y, int w, int h, uint32_t rgb);
int bones_rhi_ui_blend(RhiCmd *cmds, int i, int max,
                       int x, int y, int w, int h, uint32_t argb);
int bones_rhi_ui_text(RhiCmd *cmds, int i, int max,
                      int x, int y, const char *s, int scale, uint32_t argb);
int bones_rhi_ui_text_width(const char *s, int scale);
int bones_rhi_ui_text_height(int scale);

void bones_rhi_stats(RhiStats *out);
int bones_rhi_last_error(void);

#endif /* BONES_RHI_RSX_H */
