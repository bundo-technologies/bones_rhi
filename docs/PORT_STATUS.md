# Port status: C backends to Nim

Living record of the "port bones_rhi 100% to Nim, no C backends" work.
Update it whenever a slice lands.

## Decisions this work follows

- No C backend in bones_rhi: backends are implemented in Nim. Binary data
  (SPIR-V/RSX microcode, the baked font) may stay as embedded data.
- The 2D ABI (`bindings/rhi.h`, 40-byte `RhiCmd`, `rhi_*`) does not change.
- The core layer gets its own C ABI (`bindings/rhi_core.h`) with opaque `u32`
  handles, C enums, and C functions; the Nim API (`src/rhi_core.nim`) is on top
  and is the preferred interface.
- The scene `RendererOpengl` (materials, lights, shadows, drawables) does not
  enter bones_rhi: bones_rhi is a hardware interface.

## Landed

| Slice | Files | Gate |
| --- | --- | --- |
| Shared contract types | `src/rhi_types.nim` (extracted from `bones_rhi.nim`, re-exported) | `nimble test` |
| Baked font as data | `src/font_data.nim` (generated exactly from `src/font_data.h`) | `nimble testui` |
| UI/text layer | `src/rhi_ui.nim` (port of `src/ui.c`; exports the `rhi_ui_*` C ABI) | `nimble testui`; full command-dump equivalence against the C `ui.c` (2173 lines identical) |
| Vulkan 2D backend | `src/rhi_vk_device.nim` (device/resources/frames/present), `rhi_vk_stream.nim`, `rhi_vk_present.nim`, `rhi_vk_api.nim`, `rhi_vk_shaders.nim`; `rhi_vulkan.nim` now imports them | `nimble testvk`: 9 scenes match `tests/ref_raster.nim` (max channel diff 1); `nimble testvkwindow` skips without a presentable DISPLAY |
| RSX backend | `src/rhi_rsx.nim` (port of `src/rsx/core.c`), `rhi_rsx_gcm.nim`, `rhi_rsx_shaders.nim`; `rhi_ui` supplies text | `nim check --path:src src/rhi_rsx.nim` and `make -f src/rsx/Makefile.ps3` (compile-only: no PSL1GHT runtime on the host) |
| Core C ABI | `bindings/rhi_core.h` | `gcc -fsyntax-only` |
| Core Nim API + handle tables | `src/rhi_core.nim` | compiled by `nimble testgl` |
| OpenGL core backend | `src/rhi_gl.nim` | `nimble testgl` (Xvfb, llvmpipe): buffer, texture upload/readback, shaders, pipeline, 4x MSAA target + resolve, indexed draw, readback |

The C backend files are gone: `src/vk/{device,stream,present}.c`,
`src/rsx/core.c`, `src/rsx/ui.c`, `src/rsx/rhi_rsx.h` and `src/ui.c`.
`src/vk/device.h` stays as the C interface documentation, and the generated
shader/font headers stay as the data sources the embedded Nim data came from.

## Pending

1. **Vulkan core backend** (`src/rhi_vk.nim`): fuse bones-engine's
   `rhi_vulkan.cpp` logic (headless pipelines, descriptor bindings, render
   targets, readback) with the Vulkan device/swapchain/present now in
   `rhi_vk_device.nim`, implementing the `rhi_core` contract. Gate: a host
   test like `tests/t_gl.nim` (buffer, texture, render target, pipeline, draw,
   readback) and, when a presentable display exists, present.

## Notes for the next session

- `tools/swap_demo.c` and `tools/window_test.c` were C hosts for the removed C
  backend. They are superseded by `tests/t_vk_window.nim` and are no longer
  built; port or delete them when touching that area.
- `tests/t_vk_window.nim` exercises attach/present/capture but skips on Xvfb:
  the Intel Vulkan driver refuses presentation without DRI3. Run it on a real
  display to gate the swapchain path.
- The RSX port depends on the legacy `rsx*` wrapper layer of the game's
  PSL1GHT. The local `/opt/ps3dev` headers do not declare those wrappers, so
  the Nim declarations are compile-checked only; review them against the
  toolchain used for the PS3 build.
- The GL backend loads every entry point through the host callback; nothing
  links OpenGL from the library. `tests/t_gl.nim` shows the GLX + Xvfb host
  side.
- `rhi_core.nim` keeps one process-global backend function table (like the 2D
  backends are compile-time singletons); multiple simultaneous devices are
  not supported.
- Handle tables are per resource kind; handles are index + 1, 0 is invalid,
  released slots are reused.
