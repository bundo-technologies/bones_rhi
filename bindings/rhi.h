#ifndef RHI_H
#define RHI_H

/* bones_rhi public C ABI.
 *
 * The canonical API is defined in Nim (src/bones_rhi.nim). This header is the
 * shared contract for the C backends and for other consumers: it fixes the
 * 40-byte command layout, the 20-byte stats struct, the command kinds, the
 * slot encoding and the entry-point names.
 */

#include <stdint.h>

/* Fixed command budget; backends drop (and report) anything past this. */
#define RHI_MAX_COMMANDS 8192

/* Texture slots: 0..14, stored as slot + 1 in the command kind. */
#define RHI_TEXTURE_SLOTS 15u
#define RHI_CMD_KIND_MASK 0xffu
#define RHI_CMD_TEXTURE_SLOT_SHIFT 8u
#define RHI_CMD_TEXTURE_SLOT_MASK \
  (0x0fu << RHI_CMD_TEXTURE_SLOT_SHIFT)
#define RHI_CMD_WITH_TEXTURE(kind, slot) \
  ((uint32_t)(kind) | (((uint32_t)(slot) + 1u) << RHI_CMD_TEXTURE_SLOT_SHIFT))

/* Command kinds. Order is semantic: submission order is paint order. */
#define RHI_CMD_FILL_RECT     1u
#define RHI_CMD_TEXTURED_QUAD 2u
#define RHI_CMD_BLEND_RECT    3u
#define RHI_CMD_TEXTURED_QUAD_UI    4u
#define RHI_CMD_TEXTURED_QUAD_ALPHA 5u
#define RHI_CMD_SET_CLIP  6u
#define RHI_CMD_RESET_CLIP 7u

/* Fixed-point UV: 1/65536, addressed at texel centres. */
#define RHI_UV_SCALE 65536

#define RHI_PRESENTATION_30HZ 30
#define RHI_PRESENTATION_60HZ 60

/* Largest texture a backend may accept on either axis. */
#define RHI_TEXTURE_MAX_DIM 4096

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

/* Diagnostics; layout matches RhiStats in src/bones_rhi.nim (five int32). */
typedef struct RhiStats {
  int32_t submitted;
  int32_t drawn;
  int32_t dropped;
  int32_t textures;
  int32_t arenaBytes;
} RhiStats;

/* Matches RhiError in src/bones_rhi.nim. */
typedef enum rhi_error {
  RHI_OK = 0,
  RHI_INIT = 1,
  RHI_FRAMEBUFFER = 2,
  RHI_PRESENT = 3,
  RHI_TEXTURE = 4,
  RHI_OVERFLOW = 5
} rhi_error;

/* host_addr/host_size come from the caller's arena; the command buffer and
 * vertex streams live inside it. width/height name the requested resolution;
 * the video mode wins when it answers. */
int rhi_init(int width, int height, void *host_addr, int host_size);
void rhi_shutdown(void);
int rhi_get_resolution(int *width, int *height);

/* Display buffers: add one per back buffer, then alternate bind/flip. */
int rhi_add_framebuffer(int id, int width, int height);
void rhi_bind_framebuffer(int id);
void rhi_clear(uint32_t rgb);

/* Once per rendered frame, before clear/draw. */
int rhi_begin_frame(void);
int rhi_draw(const RhiCmd *cmds, int count);
void rhi_flip(int id);
int rhi_present(int id);
int rhi_set_presentation_hz(int hz);

/* Texture upload. Pitch is width * 4 and must be 64-byte aligned. */
/* One 0xAARRGGBB word per texel (argb); the backend picks its texture format
 * from the host endianness. Pitch is width * 4. */
int rhi_set_texture_slot(int slot, int width, int height, const void *argb);
void rhi_clear_texture_slot(int slot);

/* UI helpers: append quads (and baked-font text) to the caller's array. */
int rhi_ui_fill(RhiCmd *cmds, int i, int max,
                int x, int y, int w, int h, uint32_t rgb);
int rhi_ui_blend(RhiCmd *cmds, int i, int max,
                 int x, int y, int w, int h, uint32_t argb);
int rhi_ui_text(RhiCmd *cmds, int i, int max,
                int x, int y, const char *s, int scale, uint32_t argb);
int rhi_ui_text_width(const char *s, int scale);
int rhi_ui_text_height(int scale);

void rhi_stats(RhiStats *out);
int rhi_last_error(void);

#endif /* RHI_H */
