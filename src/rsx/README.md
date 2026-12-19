# RSX backend

The PS3 RSX backend of bones_rhi, ported to Nim from the `ps3_rsx2d` fork.
Owner: UX A.

## Source layout

```
src/rhi_rsx.nim          the backend: init, FIFO rewind, draw, present,
                         textures, stats
src/rhi_rsx_gcm.nim      PSL1GHT GCM/RSX foreign declarations
src/rhi_rsx_shaders.nim  embedded vertex/fragment microcode (data)
src/rsx/shaders/         the .vcg/.fcg shader sources
src/rsx/*_vpo.h, *_fpo.h generated microcode the embedded data came from
src/rsx/font.h           compatibility aliases for ../font_data.h
src/rsx/Makefile.ps3      compile-only gate (`nim check`)
```

The UI command generators and the baked font are backend-neutral:
`src/rhi_ui.nim` and `src/font_data.nim`. `rhi_rsx.nim` imports and re-exports
them, so the RSX build has the same `uiFill`/`uiBlend`/`uiText` API as before.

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

The C symbols are exported by the Nim implementation with `{.exportc.}`;
`RhiCmd` stays 40 bytes and `RhiStats` five int32 (20 bytes).

## Behaviour kept from ps3_rsx2d

- Per-kind vertex streams and contiguous run batching.
- Slot encoding `(slot + 1) << 8`; missing slot is a no-op.
- Manual FIFO wrap (JUMP + label + wait), two-phase publish/wait protocol.
- Cache coherence around every PPU buffer.
- Linear A8R8G8B8 textures, nearest, clamp, pitch = width * 4.
- Pitch validation (width multiple of 16), 4096 px texture ceiling, stats and
  `rhi_last_error`.

## Divergence

- `rhi_log_line` was a weak C symbol the game could define. Nim has no weak
  symbols, so it is a settable hook: `setRhiLogLine(proc)` in `rhi_rsx.nim`.
  Without a hook the lines go to stderr.

## Gate

There is no PSL1GHT runtime on the development host, so the gate here is
compile-only:

```
nim check --path:src src/rhi_rsx.nim
make -f src/rsx/Makefile.ps3
```

On hardware/RPCS3 the gate is the original one: Farm/Town/FarmHouse boot, title
screen, HUD, menus, 60 FPS, no `present slow` and no dropped commands.
