# RSX x Vulkan divergences (tier 0)

Companion to the B3 parity audit. The same core API (`bindings/rhi_core.h`,
`src/rhi_core.nim`) is implemented by:

- **RSX**: `src/rhi_rsx.nim` (+ `rhi_rsx_gcm.nim`, `rhi_rsx_shaders.nim`) on the
  PS3 GCM context shared with the 2D backend.
- **Vulkan**: `src/rhi_vk.nim` (+ `rhi_vk_device.nim`, `rhi_vk_api.nim`) on the
  Vulkan device shared with the 2D backend.

## Tier-0 parity checklist

| Feature | RSX core | Vulkan core | Verdict |
| --- | --- | --- | --- |
| Depth attachment, test/write/compare | yes, D24 (`Z24S8`) only | yes, D24 and D32 | Vulkan superset |
| Blend | opaque, straight src-alpha | opaque, straight src-alpha | parity |
| Viewport / scissor | yes | yes (`cmdSetViewport` + `cmdSetScissor`) | parity |
| Up to 4 colour targets | yes, surface MRT1/2/3 | yes, MRT tested with 3 targets + depth | parity |
| Render to texture | surface to texture + cache invalidate | image layout transitions (tested sampling a target) | parity, Vulkan tested on host |
| Uniform blocks | set-0 buffers -> VP constants | descriptor sets 0..3, UBO + sampler | same API, different mechanism |
| Pipelines | VP/FP + fixed state | SPIR-V + fixed state | parity |
| Indexed mesh | `rsxDrawIndexArray` (32-bit) | `vkCmdDrawIndexed` (32-bit) | parity |
| Fixed materials | Cg sources in `src/rsx/shaders_materials/`, not cooked | B0 GLSL/SPIR-V, unlit/sprite/lambert/lambert+vc/skinned tested | interface parity, RSX uncooked |
| Present | flip/vblank through the 2D path | swapchain/present through the 2D path | parity; Vulkan present skips on Xvfb |

## Accepted divergences

These follow from the hardware and are part of the contract's §7 allowance:

- **MSAA**: the Vulkan core supports multisampled targets with resolve; the RSX
  core path does not (no resolve pipeline yet). A camera that requests MSAA must
  run with `sampleCount = 1` on RSX. Vulkan is the superset.
- **Depth format**: RSX accepts only `D24_UNorm_S8UInt` (Z24S8). D32 is rejected
  with a log. Vulkan accepts both.
- **Texture pitch**: RSX requires `width % 16 == 0` (64-byte pitch). Vulkan has
  no such rule. Content authored for Vulkan may need padding to run on RSX.
- **Descriptor sets**: Vulkan has real sets (`setIndex`); RSX collapses them -
  set-0 uniform buffers become vertex-program constants in bind order and
  texture bindings become texture units. A shader must not rely on the same
  binding number meaning different resources in different sets on RSX.
- **Fragment-stage uniforms**: the local PSL1GHT exposes no fragment-program
  constants entry point; they live inside the compiled FP microcode. Vulkan
  binds them through descriptor sets.
- **Shader toolchain**: RSX consumes VP/FP containers produced by the Cg cook;
  Vulkan consumes SPIR-V. The material *interface* (attribute locations,
  Scene block layout) is shared, the shader sources are per backend.
- **Present**: RSX presents by flipping display buffers at vblank; Vulkan uses
  the FIFO swapchain with the backend's 30/60 Hz pacing.
- **Precision**: RSX fixed-point/fixed-function stages versus IEEE float
  Vulkan. Colour differences of a few units are expected; the 3D oracle gate
  uses a per-channel tolerance, never a geometry tolerance beyond 1 px.

## Limitations to resolve later

- **RSX Cg cook**: `src/rsx/cook_materials.nim` needs `cgc` from the PS3 SDK,
  with profiles supplied by the caller (no defaults are assumed). Until then
  the RSX materials are sources only and no microcode is fabricated.
- **RSX legacy wrapper layer**: `rhi_rsx_gcm.nim` declares the `rsx*` helpers
  the original ps3_rsx2d used; the local `/opt/ps3dev` headers do not declare
  all of them, so the signatures are compile-checked only.
- **In-scene render-to-texture on OpenGL**: a round-trip probe inside
  `t_scene3d` (sample the resolved target in a second pass) left subsequent
  MSAA passes empty on GL after a pass without depth. The probe was removed to
  keep the suite green; the GL RTT state interaction still needs a fix. Vulkan
  render-target sampling is covered by `t_vk_core`.
- **Wireframe**: GL only (polygon mode); Vulkan would need the
  `fillModeNonSolid` feature enabled, RSX has no polygon-mode state in this
  path.
- **Sprite material on RSX**: it needs descriptor set 1; on RSX the texture is
  just unit 0, so it works, but the RSX Cg cook is still pending.

## Hardware gate

On PS3/RPCS3, with cooked microcode in `build/rsx_materials`:

```
nim c -r --path:src tests/t_scene3d_rsx.nim
```

It renders the same cube as `tests/t_scene3d.nim` through the RSX core and
compares with `tests/ref_raster3d.nim`: geometry must match within one pixel
(rasterization rules) and interior colours within the oracle tolerance
(8 per channel). Without microcode the test skips and prints this gate.

The Vulkan present path needs a real display (`nimble testvkwindow`); Xvfb has
no DRI3 with the local driver and the test skips there.
