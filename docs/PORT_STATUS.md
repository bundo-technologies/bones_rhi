# Port status: C backends to Nim

Final record of the "port bones_rhi 100% to Nim, no C backends" work.

## Decisions this work follows

- No C backend in bones_rhi: backends are implemented in Nim. Binary data
  (SPIR-V/RSX microcode, the baked font) may stay as embedded data.
- The 2D ABI (`bindings/rhi.h`, 40-byte `RhiCmd`, `rhi_*`) does not change.
- The core layer gets its own C ABI (`bindings/rhi_core.h`) with opaque `u32`
  handles, C enums and C functions; the Nim API (`src/rhi_core.nim`) is on top
  and is the preferred interface.
- The scene `RendererOpengl` (materials, lights, shadows, drawables) does not
  enter bones_rhi: bones_rhi is a hardware interface.

## What is Nim

| Layer | Files | Gate |
| --- | --- | --- |
| Shared contract | `src/rhi_types.nim` (re-exported by `bones_rhi.nim`) | `nimble test` |
| UI/text | `src/rhi_ui.nim` (exports the `rhi_ui_*` C ABI) | `nimble testui`; full command-dump equivalence with the old C `ui.c` |
| Null 2D backend | `src/rhi_null.nim` | `nimble test` |
| Vulkan 2D backend | `src/rhi_vulkan.nim`, `rhi_vk_device.nim`, `rhi_vk_stream.nim`, `rhi_vk_present.nim`, `rhi_vk_api.nim` | `nimble testvk`: 9 scenes match `tests/ref_raster.nim` (max channel diff 1) |
| RSX backend | `src/rhi_rsx.nim`, `rhi_rsx_gcm.nim` | `nim check --path:src src/rhi_rsx.nim`; `make -f src/rsx/Makefile.ps3` (compile-only) |
| Core contract | `src/rhi_core.nim` + `bindings/rhi_core.h` | `nimble testgl`, `nimble testvkc`; `gcc -fsyntax-only` on the header |
| OpenGL core backend | `src/rhi_gl.nim` | `nimble testgl` (Xvfb/llvmpipe): buffer, texture, 4x MSAA target + resolve, indexed draw, readback |
| Vulkan core backend | `src/rhi_vk.nim` (shares the 2D Vulkan device) | `nimble testvkc`: buffer, texture, render target, pipeline with UBO + sampler descriptors, indexed draw, readback |

The C backend sources are gone: `src/vk/{device,stream,present}.c`,
`src/rsx/core.c`, `src/rsx/ui.c`, `src/rsx/rhi_rsx.h`, `src/rsx/font.h`,
`src/ui.c`, and the C host tools `tools/{swap_demo,window_test}.c`.

## What is embedded data

- `src/font_data.nim` - the baked UI font, generated from `src/font_data.h`
  (kept as provenance; it is the output of `tools/gen_font.py`).
- `src/rhi_rsx_shaders.nim` - RSX vertex/fragment microcode, extracted from
  `src/rsx/{color,tex,texui}_{vpo,fpo}.h` (kept as provenance; generated from
  the `.vcg`/`.fcg` sources by `tools/gen_shaders.py`).
- `src/rhi_vk_shaders.nim` - SPIR-V of the Vulkan 2D shaders, extracted from
  the old `src/vk/device.c`; the GLSL sources are in `src/vk/shaders/`.
- `tests/vk_core_shaders.nim` - SPIR-V for the Vulkan core test, compiled from
  the GLSL quoted in the file with `glslc --target-env=vulkan1.2`.

`src/vk/device.h` stays as the C interface reference of the Vulkan 2D
backend (the `bvk_*` ABI now exported by the Nim modules). `bindings/rhi.h`
and `bindings/rhi_core.h` are the two public C ABIs.

## Only validatable on real hardware / a real display

- **RSX**: no PSL1GHT runtime on the host, so the port is compile-checked only.
  The legacy `rsx*` wrapper layer it calls is not declared in the local
  `/opt/ps3dev` headers; review against the toolchain used for the PS3 build.
  Hardware/RPCS3 gate: Farm/Town/FarmHouse boot, title, HUD, menus, 60 FPS, no
  `present slow`, no dropped commands.
- **Vulkan present/swapchain**: `nimble testvkwindow` skips on Xvfb because the
  Intel Vulkan driver refuses presentation without DRI3. Run it on a real
  display to gate attach/present/capture.
- **OpenGL/MSAA**: tested against llvmpipe under Xvfb; a real GL driver is a
  useful second data point.
- **Vulkan core**: keeps the engine's limitations (no MSAA resolve, RGBA8
  upload/readback only, one descriptor set per draw). The swapchain present of
  the core layer is the 2D present path, gated above.

## Notes

- The GL backend loads every entry point through the host callback; nothing
  links OpenGL from the library. `tests/t_gl.nim` shows the GLX + Xvfb host
  side.
- One process-global backend function table per backend (the project's
  singleton design); multiple simultaneous devices are not supported.
- Handle tables in `rhi_core.nim` are per resource kind: handle = index + 1,
  0 is invalid, released slots are reused.
