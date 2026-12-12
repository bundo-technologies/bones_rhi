# RSX backend (C)

Fork of the PS3 `ps3_rsx2d` renderer, pruned to what the game uses and exposed
as the bones_rhi RSX backend. Owner: UX A.

## Source layout

```
src/rsx/
  core.c        init, frame, draw, present, textures, stats
  ui.c          thin include of the shared ../ui.c (text and solid UI helpers)
  rhi_rsx.h     internal header (display buffers, ABI guards)
  font.h        compatibility aliases for ../font_data.h (baked bitmap font)
  tex_*.h       shader blobs
  shaders/      the .fcg shader sources
  Makefile.ps3  standalone PPU build check (`make -f src/rsx/Makefile.ps3`)
```

The UI command generators and the baked font are backend-neutral and live in
`src/ui.c` and `src/font_data.h`, shared with the Vulkan backend; `src/rsx/ui.c`
stays as the translation unit the PS3 build compiles.

The public C ABI lives in `bindings/rhi.h`; this backend implements it.

## Entry points (bindings/rhi.h)

```
rhi_init / rhi_shutdown / rhi_get_resolution
rhi_add_framebuffer / rhi_bind_framebuffer / rhi_clear
rhi_begin_frame / rhi_draw / rhi_flip / rhi_present
rhi_set_presentation_hz
rhi_set_texture_slot / rhi_clear_texture_slot
rhi_ui_fill / rhi_ui_blend / rhi_ui_text / rhi_ui_text_width / rhi_ui_text_height
rhi_stats / rhi_last_error
```

`RhiCmd` is 40 bytes, `RhiStats` is five int32 (20 bytes), both checked at
compile time.

## Behaviour kept from ps3_rsx2d

- Per-kind vertex streams and contiguous run batching.
- Slot encoding `(slot + 1) << 8`; missing slot is a no-op.
- Manual FIFO wrap (JUMP + label + wait); do not regress it.
- Cache coherence around every PPU buffer.
- Linear A8R8G8B8 textures, nearest, clamp, pitch = width * 4.

## Additions

- `rhi_stats`: submitted/drawn/dropped/textures/arenaBytes.
- `rhi_last_error`: `RHI_OVERFLOW` when commands are dropped, `RHI_TEXTURE` on
  bad dimensions/pitch.
- Pitch validation: width must be a multiple of 16 (64-byte pitch).
- Texture limit: width and height must be <= 4096 (`RHI_TEXTURE_MAX_DIM`).
  The old NPC atlas (128x4864) is rejected instead of corrupting RSX memory;
  the game splits it into two sheets.

## Gate

RPCS3: Farm/Town/FarmHouse boot, title screen, HUD, menus, 60 FPS, and the
boot log must show no `present slow` or dropped commands. On hardware, the
stats line tells whether any frame overflowed.
