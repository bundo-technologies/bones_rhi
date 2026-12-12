# bones_rhi — plan for the 3D core

Status: **planned, not implemented.** This document records the decisions the
current 2D work must not contradict. Nothing here changes the shipped
contract (`docs/RHI_CONTRACT.md`) until a phase lands.

## 1. Principle: the RSX is the floor, not the ceiling

bones_rhi started as a 2D command stream modelled on the PS3 RSX. Keeping that
as the *minimum* feature set is what lets one API serve both targets:

| Tier | Means | Where |
| --- | --- | --- |
| **0 (floor)** | draw with a pipeline, 2D textures, depth, blend, viewport/scissor, up to 4 render targets, render-to-texture, uniform blocks | RSX **and** Vulkan |
| **1 (optional)** | compute, texture arrays, native instancing, geometry/tessellation, wide bindless | Vulkan only, reported by `rhiCaps()` |

A 3D game that wants the PS3 uses tier 0 only. Tier 1 is a desktop bonus and
must never be a hard dependency of an API call.

The RSX (2006) has no compute, no geometry or tessellation stage, no texture
arrays, no hardware instancing, four render targets and tight shader limits.
Any API designed against Vulkan first would be unusable on the console, so the
order matters: **RSX first, Vulkan second**.

## 2. What the current stream is missing

The 2D stream is an immediate-mode display list with fixed state: quads, 15
texture slots, fixed-point UV, a few blend modes. 3D needs structures, not
more kinds:

| Need | Consequence |
| --- | --- |
| Persistent vertex/index buffers | geometry is uploaded once, not rebuilt per frame |
| Pipelines (shader + vertex layout + state) | material and layout vary per draw |
| Camera and uniform blocks | MVP, lighting, material parameters |
| Depth buffer and passes | early-z, multi-pass (shadow, main, post) |
| Render targets and MRT | shadows, post-processing, small G-buffer |
| Resource handles | a texture or mesh outlives the frame |

## 3. Shape: one stream, more opcodes

The command stream stays the single submission model — it is how the RSX
works and it preserves "one buffer per frame, no allocation".

- 2D kinds remain **exactly** as they are (`rhiFillRect`, `rhiTexturedQuad`,
  `rhiBlendRect`, `rhiTexturedQuadUi`, `rhiTexturedQuadAlpha`, `rhiSetClip`,
  `rhiResetClip`) and become sugar over primitives.
- New opcodes (names provisional):

  ```
  rhiKindCreateBuffer      (handle, size, usage)
  rhiKindCreateTexture     (handle, w, h, format)
  rhiKindUpload            (handle, offset, data)
  rhiKindSetPipeline       (handle)
  rhiKindSetUniforms       (block handle or inline)
  rhiKindBeginPass         (target handle, clear flag)
  rhiKindEndPass
  rhiKindDrawIndexed       (buffer handles, first, count, baseVertex)
  rhiKindSetDepth          (test, write, compare)
  rhiKindSetViewport       (x, y, w, h)
  ```

- Every resource crossing the ABI is a **`u32` handle**, never a pointer. The
  backend resolves handles into `VkBuffer`/`VkImage` or RSX memory.
- One ring buffer, one `dropped` counter, one `RhiStats`, one paint order.
  HUD over a 3D scene is the normal case and must stay a single stream.

The 40-byte `RhiCmd` is 2D-specific; 3D opcodes need a wider record (or an
opcode plus a side buffer for arguments). That decision belongs to the phase
that implements the core, and the 2D record must not be widened before then.

## 4. Materials instead of a shader language

There is no single toolchain that emits both Cg (RSX) and SPIR-V (Vulkan), and
writing one is a project of its own. The core ships a **fixed material library**,
each implemented twice:

`unlit`, `sprite` (today's path), `lambert`, `lambert + vertex color`, `skinned`.

A game selects a material and supplies uniforms; it does not author shaders.
Custom shaders are tier 1.

## 5. Resource and memory rules

- Fixed caps declared up front (`rhiCaps`): max buffers, textures, render
  targets, uniform block size, and a per-frame upload budget.
- The caller passes the host arena, as today; the Vulkan backend suballocates
  from its own blocks inside that arena instead of calling the OS per resource.
- No allocation per draw. Uploads go through a staging ring sized at init.
- The PS3 heap ceiling (128 MiB) stays the budget everyone plans against.

## 6. Phases and gates

1. **Vulkan 2D backend.** Proves the contract crosses platforms. Gate: the
   existing golden command streams (title 91, HUD 39, GameMenu 167, dropped 0)
   are unchanged, and an offscreen Vulkan frame matches a reference
   rasterization of the same stream.
2. **Extract the core under the 2D stream.** Resources, pipelines, passes,
   with the 2D layer reimplemented on top. Gate: the same goldens, plus a
   pixel diff of zero for the reference scenes.
3. **3D opcodes on the RSX.** Depth, camera, mesh, RTT. Gate: a real 3D scene
   runs on hardware inside the 8192-command budget, with the material library.
4. **3D opcodes on Vulkan.** Same API, modern features underneath, `rhiCaps`
   reporting the tier. Gate: the same scene matches the RSX output within the
   documented divergences.

Doing 4 before 3 is the classic mistake: an API the primary target cannot
implement, discovered late.

## 7. Non-goals

- 3D on the PS3 beyond tier 0 (no deferred G-buffer, no cascaded shadows, no
  heavy post-processing).
- PBR, IBL, GPU culling, compute-driven pipelines.
- A general shader compiler or a material node graph.
- Changing the shipped 2D contract; 2D stays valid as tier 0 forever.

## 8. Open questions

- Handle width: 16 bits (65k resources, compact commands) or 32 (simpler).
- Whether `beginPass` carries the target or the render target is bound like a
  framebuffer (`rhiBindFramebuffer`), reusing today's model.
- Whether uniform blocks are named/handles or a fixed per-material layout
  (the latter keeps the RSX path cheap).
- Where the 3D core lives if it grows beyond bones_rhi: a `bones_scene` above
  it, sharing the device, rather than turning bones_rhi into an engine.

## 9. Rules the 2D work must respect now

Two constraints, so the current work does not paint us into a corner:

1. **Texture identity stays abstract.** The public call is
   `rhiSetTextureSlot(slot, w, h, rgba)`; "slot" is an encoding of a texture
   identity, not an API concept. A future handle table replaces the encoding
   without changing call sites.
2. **Every state change is expressible as an opcode.** No backend behaviour may
   depend on the order of Nim-side calls that are not themselves commands —
   that is what makes the core sliceable later.
