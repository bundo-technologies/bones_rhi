# Port status: C backends to Nim

Living record of the "port bones_rhi 100% to Nim, no C backends" work.
Update it whenever a slice lands.

## Decisions this work follows

- No C backend in bones_rhi: backends are implemented in Nim. Binary data
  (SPIR-V/shader blobs, the baked font) may stay as embedded data.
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
| UI/text layer | `src/rhi_ui.nim` (port of `src/ui.c`; also exports the `rhi_ui_*` C ABI) | `nimble testui`; full command-dump equivalence against `src/ui.c` was checked out of tree (2173 lines identical) |
| Core C ABI | `bindings/rhi_core.h` | `gcc -fsyntax-only` |
| Core Nim API + handle tables | `src/rhi_core.nim` | compiled by `nimble testgl` |
| OpenGL core backend | `src/rhi_gl.nim` | `nimble testgl` (Xvfb, llvmpipe): buffer, texture upload/readback, shaders, pipeline, 4x MSAA target + resolve, indexed draw, readback |

`src/ui.c` stays in the tree on purpose: the C Vulkan and RSX backends still
compile it, and the rule is to remove a C file only after its Nim equivalent
is green *and integrated*. The Nim equivalent is green; the integration waits
for those backends to be ported.

## Pending

1. **Vulkan 2D backend in Nim** (`src/vk/device.c`, `stream.c`, `present.c` ->
   Nim modules: device, stream, present, swapchain X11/external). The SPIR-V
   blobs may stay embedded data. The X11/SDL surface path, swapchain, FIFO
   pacing and present stats must keep their behaviour. Gate: `nimble testvk`
   against `tests/ref_raster.nim`, plus the X11 window test.
   `rhi_vulkan.nim` then stops binding C and `ui.c`/`stream.c` can be deleted.
2. **RSX backend in Nim** (`src/rsx/core.c` + `rhi_rsx.h` -> `rhi_rsx.nim`):
   FIFO with the two-phase rewind, cache coherence, per-kind vertex streams,
   shader blobs as data, texture slots, present. Gate: `nim check` on the host
   (no PSL1GHT here, compile-only) and RPCS3/hardware later.
3. **Vulkan core backend** (`src/rhi_vk.nim`): fuse bones-engine's
   `rhi_vulkan.cpp` (headless pipelines, descriptor bindings, readback) with
   the 2D Vulkan device/swapchain/present path.

## Notes for the next session

- The GL backend loads every entry point through the host callback; nothing
  links OpenGL from the library. `tests/t_gl.nim` shows the GLX + Xvfb host
  side.
- `rhi_core.nim` keeps one process-global function table per backend (like the
  2D backends are compile-time singletons); multiple simultaneous devices are
  not supported.
- Handle tables are per resource kind; handles are index + 1, 0 is invalid,
  released slots are reused.
- The C ABI structs in `rhi_core.nim` mirror `bindings/rhi_core.h` field for
  field; enum values in the header match the Nim enums.
