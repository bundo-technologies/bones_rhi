# bones_rhi

A small, deterministic 2D render hardware interface for pixel-art games.
It grew out of the Stardew Valley PS3 port renderer (`ps3_rsx2d`) and keeps
that project's resource contract: a fixed command budget, fixed texture slots
and no per-frame allocation.

The public API is defined in Nim (`src/bones_rhi.nim`); backends implement it
in Nim (RSX first, Vulkan later, plus a headless backend for tests). The
C-to-Nim port is in progress: the shared UI layer and the OpenGL core backend
are already Nim, and `docs/PORT_STATUS.md` tracks the rest.

## Design rules

- **PS3 budget is the contract**: 8192 commands per frame, 15 texture slots,
  integer coordinates, nearest sampling, no mipmaps. Every backend honours it.
- **Ordered command stream**: fill, blend, textured quad, textured quad with
  alpha, UI-cutout quad, clip push/pop. Submission order is paint order.
- **Compile-time backend**: `-d:bonesRhiNull` selects the headless backend,
  `-d:bonesRhiVulkan` the Vulkan 1.3 desktop backend; otherwise the RSX backend
  is used. No runtime dispatch, no hidden allocation.
- **Text is geometry**: the backend expands its baked font into quads, and
  the shared SpriteFont path (`src/text.nim`) lays out caller-supplied glyph
  metrics into textured quads. No strings reach a backend.

## Layout

```
src/bones_rhi.nim   public API and compile-time backend selection
src/rhi_types.nim   shared 2D contract types (re-exported by bones_rhi)
src/rhi_ui.nim      shared UI/text generators (exports the rhi_ui_* C ABI)
src/font_data.nim   baked UI font as embedded data
src/rhi_null.nim    headless backend (included by -d:bonesRhiNull)
src/rhi_rsx.nim     PS3 RSX backend (included by default)
src/rhi_rsx_gcm.nim     PSL1GHT GCM/RSX foreign declarations
src/rhi_rsx_shaders.nim embedded RSX shader microcode
src/rhi_vulkan.nim  Vulkan 2D backend API (included by -d:bonesRhiVulkan)
src/rhi_vk_device.nim  Vulkan device, resources, frames, present
src/rhi_vk_stream.nim  Vulkan command-stream translation
src/rhi_vk_present.nim Vulkan headless present
src/rhi_vk_api.nim     Vulkan foreign declarations
src/rhi_vk_shaders.nim embedded SPIR-V
src/text.nim        text layout for the shared SpriteFont path
src/rhi_core.nim    core layer: handles, Nim API and the rhi_core_* C ABI
src/rhi_gl.nim      OpenGL core backend (functions from a host callback)
src/rhi_vk.nim      Vulkan core backend (shares the 2D Vulkan device)
src/rsx/            RSX shader sources/provenance data, compile-only Makefile
src/vk/             Vulkan shader sources and the C interface reference
bindings/rhi.h      public 2D C ABI shared by the backends
bindings/rhi_core.h public core C ABI (u32 handles, C enums)
tests/              ABI, headless and backend behaviour checks
docs/RHI_CONTRACT.md  the normative contract
docs/PORT_STATUS.md   what is ported to Nim and what is pending
```

## Build

```
nimble test                 # headless 2D backend (host)
nimble testui               # UI/text layer checks
nimble testgl               # OpenGL core backend checks (Xvfb)
nimble testvk               # Vulkan 2D image tests against the ref raster
nimble testvkwindow         # Vulkan X11 present checks (skips without a
                            # presentable DISPLAY; Xvfb has no DRI3 here)
nimble testvkc              # Vulkan core backend checks (buffer, texture,
                            # render target, pipeline, draw, readback)
nim c -d:bonesRhiNull ...   # explicit headless selection
```

## Documents

- `docs/RHI_CONTRACT.md` — normative behaviour, binding on every backend.
- `docs/PORT_STATUS.md` — state of the C-to-Nim port: what landed, gates, and
  what is still pending.
- `docs/3D_PLAN.md` — the planned 3D core: RSX as the floor, resource handles,
  new opcodes, the material library, phases and non-goals. Planned only; the
  shipped 2D contract is unaffected.

The RSX backend is cross-compiled with the PSL1GHT toolchain as part of the
game build.

## Vulkan backend

`src/vk/device.c` is the device/resources half (Vulkan 1.3 core, 15 RGBA8
slots, one pipeline per command kind, an embedded-SPIR-V shader pair);
`rhi_init` splits the caller's arena (device head, stream tail) and initialises
the command stream, and `rhi_begin_frame` resets that stream every frame, so a
host only ever calls the public `rhi_*` API;
`src/vk/stream.c` translates the command stream and `present.c` wraps the
headless present. The backend is headless by default: a frame renders into the
offscreen framebuffer and the host reads it back. To show it on screen the host
attaches an X11 window with `bvk_attach_surface` (see `src/vk/device.h`, or
`rhiAttachSurface` in `src/rhi_vulkan.nim`); `rhi_present` then blits the
framebuffer into a FIFO swapchain, rebuilding it on resize.

The surface can also be created outside the backend, e.g. by SDL3:
`bvk_attach_vk_surface(surface, width, height)` takes a `VkSurfaceKHR` as a
`uint64_t` (the instance comes from `bvk_vk_instance()`), so the backend never
learns which window system is in use. The instance enables
`VK_KHR_wayland_surface` as well as `VK_KHR_xlib_surface` whenever the loader
offers them, and a host can add its own instance extensions before init with
`bvk_set_instance_extensions(names, count)` (`rhiSetInstanceExtensions` in
Nim) - for example the list from `SDL_Vulkan_GetInstanceExtensions`. **Ownership: an external surface is
destroyed by whoever created it**, after `bvk_detach_surface()`; only the X11
surface created by `bvk_attach_surface` belongs to the backend.

**Do not regenerate the shaders with `--target-env vulkan1.3`.** That emits
SPIR-V 1.6, and this machine's RADV crashes inside `vkCreateGraphicsPipelines`
on it. `make -C src/vk/shaders embed` uses `vulkan1.2` (SPIR-V 1.5), which every
Vulkan 1.3 device accepts.

`rhiSetPresentationHz(30)` selects `FIFO_RELAXED` when the driver offers it and
paces the presents itself: relaxed FIFO only avoids stalls, it does **not**
halve the rate, so the backend measures the display frame time from the 60 Hz
cadence (median of recent present intervals) and skips presents until almost
two frames have elapsed. 30 Hz therefore means every second vblank on a 60 Hz
panel and on a 100+ Hz compositor alike. If the host starts directly in 30 Hz
before any 60 Hz frame, the estimate falls back to 1/60 s. FIFO (60 Hz) is the
default.

Windowed tests, no game code involved:

```
nimble swaptest     # minimal 120-present demo: resize + 30/60 Hz modes
nimble windowtest   # 300 frames through the real stream path, with scissor audit
```

Both print a skip line and exit 0 without `DISPLAY`.

Lifetime rule that bit us once (release-only crash): a `const char *names[]`
passed to `ppEnabledLayerNames` / `ppEnabledExtensionNames` must live in the
scope that calls `vkCreateInstance`/`vkCreateDevice`. Declaring the array in an
inner block and calling the function after the block ends leaves a dangling
pointer; it survives `-O0` and segfaults inside the loader at `-O2`. Keep those
arrays at function scope.
