# RSX backend (C)

Fork of the PS3 `ps3_rsx2d` renderer, pruned to what the game uses and exposed
as the bones_rhi RSX backend. Owner: UX A.

## Source layout

```
src/backends/rsx/
  bones_rhi_rsx.c       core: init, frame, draw, present, textures, stats
  bones_rhi_rsx_ui.c    text and solid UI helpers (baked font)
  bones_rhi_rsx.h       internal header
  shaders/              the .fcg shaders copied from ps3_rsx2d
```

## C ABI to implement (declared in src/bones_rhi/backends/rsx_impl.nim)

```
int  bones_rhi_init(int width, int height, void *arena, int arena_size);
void bones_rhi_shutdown(void);
int  bones_rhi_get_resolution(int *w, int *h);
int  bones_rhi_add_framebuffer(int id, int w, int h);
void bones_rhi_flip(int id);
void bones_rhi_begin_frame(void);
void bones_rhi_bind_framebuffer(int id);
void bones_rhi_clear(uint32_t rgb);
int  bones_rhi_draw(const RhiCmd *cmds, int count);
int  bones_rhi_present(int id);
int  bones_rhi_set_presentation_hz(int hz);
int  bones_rhi_set_texture_slot(int slot, int w, int h, const void *rgba);
void bones_rhi_clear_texture_slot(int slot);
int  bones_rhi_ui_fill(RhiCmd *cmds, int index, int max, int x, int y,
                       int w, int h, uint32_t rgb);
int  bones_rhi_ui_blend(RhiCmd *cmds, int index, int max, int x, int y,
                        int w, int h, uint32_t argb);
int  bones_rhi_ui_text(RhiCmd *cmds, int index, int max, int x, int y,
                       const char *text, int scale, uint32_t argb);
int  bones_rhi_ui_text_width(const char *text, int scale);
int  bones_rhi_ui_text_height(int scale);
void bones_rhi_stats(RhiStats *out);
int  bones_rhi_last_error(void);
```

`RhiCmd` is 40 bytes and must match `src/bones_rhi.nim` exactly.
`RhiStats` is five `int` fields (submitted, drawn, dropped, textures,
arenaBytes).

## What to keep from ps3_rsx2d

- Command streams and run batching, slot encoding, clip handling.
- Texture upload (`rsxMemalign(64)`, linear A8R8G8B8, nearest, clamp).
- The manual FIFO wrap (JUMP + label + wait); do not regress it.
- Cache coherence around every PPU buffer.
- Flip/present and vblank scheduling.

## What to drop

- `sample/`, `overlay/`, `vsh/`, `victim/`, `payload/`, `prx/`, `tools/`, `nim/`
  and the external QuickMenu dependency.
- Unused APIs (`wait_flip` public, `set_flip_mode`, `ui_icon`,
  `ui_scale_for_height`, direct `set_texture`/`set_ui_texture`).

## Additions required by the contract

- `bones_rhi_stats` (submitted/drawn/dropped/textures/arenaBytes).
- `bones_rhi_last_error` with `reOverflow` when commands are dropped.
- Pitch validation on texture upload (reject/pad widths whose pitch is not
  64-byte aligned).

## Gate

RPCS3: Farm/Town/FarmHouse boot, title screen, HUD, menus, 60 FPS, and the
boot log must show no `present slow` or dropped commands.

## Building the backend

`make -f Makefile.ps3` compiles both translation units with the PPU gcc and
`-Wall -Wextra -Werror`; `make -f Makefile.ps3 symbols` prints the exported
`bones_rhi_*` entry points (the 21 in the ABI above). `PS3DEV` defaults to
`../../sources/ps3dev` and can be overridden.

## ABI notes

- `RhiStats` mirrors Nim's five `int` fields; on ppc64 that is 8 bytes each,
  so `sizeof(RhiStats) == 40`. The header asserts it at compile time.
- Texture upload rejects widths whose `width * 4` pitch is not 64-byte
  aligned (`width % 16 != 0`) and any width or height above 4096 (the current
  NPC atlas is 128x4864, so it must be split before upload). Both failures
  report `reTexture`; the dimension rejection also logs once to stderr.
- `bones_rhi_draw` returns the number of commands accepted; commands past the
  8192 limit are dropped and reported through `dropped`/`reOverflow`.
