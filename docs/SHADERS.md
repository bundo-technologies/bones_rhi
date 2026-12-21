# Shaders

Status: **B0 (shader abstraction + cook)**, part of the 3D plan
(`docs/3D_PLAN.md` sections 3, 4 and 6). The RSX Cg implementation of the
material library is B2 and is not in this phase.

## The abstraction

A shader program carries one source per backend (`src/rhi_shader.nim`):

| Backend | Source | Field |
| --- | --- | --- |
| OpenGL | GLSL | `ShaderSource.glsl` |
| Vulkan | SPIR-V words | `ShaderSource.spirv` |
| RSX | Cg compiled to VP/FP microcode | `ShaderSource.cg` |

`ShaderProgram` is plain Nim data (`name`, `vertex`, `fragment`) with no
engine material-format dependency. It reuses `ShaderStage` from
`src/rhi_core.nim`. **The core C ABI (`bindings/rhi_core.h`) is unchanged**:
this is a Nim-side abstraction, and nothing crosses the C ABI through it.
Compute is tier 1 (Vulkan only) and is rejected by the setters with a clear
`CookError`; the material library is vertex/fragment only.

## Fixed material library

`docs/3D_PLAN.md` section 4 defines the materials. Their GLSL lives in
`src/shaders/materials/` and is cooked into `src/rhi_shader_materials.nim`
(embedded GLSL + SPIR-V):

| Material | Sources | Enum |
| --- | --- | --- |
| unlit | `unlit.vert`, `unlit.frag` | `msUnlit` |
| sprite | `sprite.vert`, `sprite.frag` | `msSprite` |
| lambert | `lambert.vert`, `lambert.frag` | `msLambert` |
| lambert + vertex color | `lambert_vcolor.vert`, `lambert_vcolor.frag` | `msLambertVertexColor` |
| skinned | `skinned.vert`, `skinned.frag` | `msSkinned` |

`materialProgram(material)` returns the `ShaderProgram` and
`materialName(material)` the display name.

Shared conventions:

- Vertex attributes: `0` position, `1` normal, `2` uv, `3` color,
  `4` bone indices, `5` bone weights.
- `set 0 binding 0` is the `Scene` uniform block: `viewProj`, `model`,
  `baseColor`, `lightDir` (`xyz` towards the light, `w` ambient).
- `set 1 binding 0` is the sprite texture.
- `set 0 binding 1` is the skinned bone palette (`Bones`, 32 `mat4`).

The 32-bone palette and `mat3(model)` for normals are **library choices to
verify**, not RSX limits: the exact tier-0 uniform budget and a normal matrix
are TODO with the core pipeline phase.

## Cooking

The cook is a desktop tool (`tools/cook_shaders.nim`):

```
# One or more standalone files (stage from the extension).
nim c -r --path:src tools/cook_shaders.nim --out:build/shaders a.vert b.frag

# Regenerate the embedded material module after editing src/shaders/materials.
nim c -r --path:src tools/cook_shaders.nim --materials
nim c -r --path:src tools/cook_shaders.nim --materials --check   # CI: stale?

# Also attempt the optional RSX fallback (reports when unavailable).
nim c -r --path:src tools/cook_shaders.nim --materials --rsx
```

The nimble equivalents are `nimble cookshaders` and `nimble testshader`.
Run from the repository root so the default paths resolve.

GLSL is always compiled with `--target-env=vulkan1.2` (SPIR-V 1.5), as the
README requires: Vulkan 1.3 devices accept it and SPIR-V 1.6 crashes this
machine's RADV in `vkCreateGraphicsPipelines`. `glslc` is preferred and
`glslangValidator` is the detected fallback; without either the cook exits
with a clear message instead of silently skipping.

## RSX fallback (optional, warned)

When no Cg source exists, the cook can try:

```
GLSL -> SPIR-V -> HLSL (spirv-cross) -> Cg (cgc) -> VP/FP container
```

Rules:

- Existing Cg is **never** replaced; the fallback only fills an empty stage.
- `spirv-cross` and `cgc` are searched on `PATH`. When missing, the report
  says the fallback is unavailable and leaves Cg empty.
- The cgc profile is **not baked in**: `CookToolchain.vertexProfile` and
  `fragmentProfile` must be supplied from the PS3 SDK. Without them the
  fallback is skipped with a note.
- RSX instruction limits are **not invented**. `RsxLimits` defaults to
  `0`, meaning unknown/unchecked; a positive value enables the check. The
  3D plan only says the RSX has "tight shader limits" - the real numbers
  must be confirmed in the SDK.
- The VP/FP container layout is the one of the committed microcode in
  `src/rsx/*_vpo.h` / `*_fpo.h`: magic `VP`/`FP`, ucode offset as a
  big-endian `u32` at byte 20, 16-byte instructions. `cgc` output is
  validated against it and rejected with a clear error otherwise.

## Cg placeholders

The RSX Cg for the material library is **B2's work**. In this phase every
`ShaderProgram` from `materialProgram` has an empty `cg` field; nothing
pretends a Cg shader exists. When B2 adds them, the cook must keep them
(the fallback never overwrites Cg) and `docs/SHADERS.md` should list which
materials are implemented.

## Tests

`tests/t_shader.nim` (task `testshader`):

- SPIR-V magic, word count, instruction walk and well-formedness.
- Every material has GLSL and SPIR-V for both stages, SPIR-V 1.5, and an
  empty Cg placeholder; the embedded GLSL matches the files on disk.
- GLSL is recompiled with the detected toolchain when available.
- RSX container parsing is checked against the real embedded microcode
  (counts 3/1/4/2/5 for `RhiColorVpo/Fpo`, `RhiTexVpo/Fpo`, `RhiTexuiFpo`),
  not against a made-up layout.
- Cg preservation, the clear missing-glslc error, compute rejection and the
  "no invented limits" defaults.
