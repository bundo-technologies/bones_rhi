## 2D command stream over the core layer (docs/3D_PLAN.md phase 2).
##
## Translates the RhiCmd stream of bindings/rhi.h into core pipeline draws:
## one pipeline per command kind (fill, textured quad, blend rect, UI cutout,
## alpha quad), a clip command mapped to the core scissor, texture slots as
## core textures and an offscreen core render target for readback.
##
## This is an adapter, not a new ABI: the 2D contract and the bvk_* Vulkan
## path stay untouched, and the same stream can be run through both for the
## pixel comparison in tests/t_vulkan_images.nim.
##
## Blend semantics follow docs/RHI_CONTRACT.md and match tests/ref_raster.nim:
##   fill         no blend, alpha 1
##   textured     texel.rgb * tint.rgb, alpha = texel.a
##   blend rect   src-over with the command colour and alpha
##   ui / alpha   cutout (discard texel.a < 0.5), texel.rgb * tint.rgb,
##                alpha = texel.a * command alpha
## The constant-alpha RSX blend is the same equation as src-over for these
## outputs, which is why one blend state covers every kind.

import rhi_core
import rhi_types

const
  VertGlsl* = """#version 450
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aUv;
layout(location = 2) in uint aColor;
layout(binding = 0, std140) uniform Screen { vec2 size; } screen;
layout(location = 0) out vec2 vUv;
layout(location = 1) flat out uint vColor;
void main() {
  gl_Position = vec4(aPos.x / screen.size.x * 2.0 - 1.0,
                     1.0 - aPos.y / screen.size.y * 2.0, 0.0, 1.0);
  vUv = aUv;
  vColor = aColor;
}
"""

  FillFragGlsl* = """#version 450
layout(location = 1) flat in uint vColor;
layout(location = 0) out vec4 outColor;
void main() {
  outColor = vec4(float((vColor >> 16) & 0xFFu) / 255.0,
                  float((vColor >> 8) & 0xFFu) / 255.0,
                  float(vColor & 0xFFu) / 255.0, 1.0);
}
"""

  TexFragGlsl* = """#version 450
layout(binding = 1) uniform sampler2D atlas;
layout(location = 0) in vec2 vUv;
layout(location = 1) flat in uint vColor;
layout(location = 0) out vec4 outColor;
void main() {
  vec4 t = texture(atlas, vUv);
  outColor = vec4(t.rgb * vec3(float((vColor >> 16) & 0xFFu),
                              float((vColor >> 8) & 0xFFu),
                              float(vColor & 0xFFu)) / 255.0, t.a);
}
"""

  CutoutFragGlsl* = """#version 450
layout(binding = 1) uniform sampler2D atlas;
layout(location = 0) in vec2 vUv;
layout(location = 1) flat in uint vColor;
layout(location = 0) out vec4 outColor;
void main() {
  vec4 t = texture(atlas, vUv);
  if (t.a < 0.5) discard;
  outColor = vec4(t.rgb * vec3(float((vColor >> 16) & 0xFFu),
                              float((vColor >> 8) & 0xFFu),
                              float(vColor & 0xFFu)) / 255.0,
                  t.a * float(vColor >> 24) / 255.0);
}
"""

  BlendFragGlsl* = """#version 450
layout(location = 1) flat in uint vColor;
layout(location = 0) out vec4 outColor;
void main() {
  outColor = vec4(float((vColor >> 16) & 0xFFu) / 255.0,
                  float((vColor >> 8) & 0xFFu) / 255.0,
                  float(vColor & 0xFFu) / 255.0,
                  float(vColor >> 24) / 255.0);
}
"""

  # SPIR-V of the adapter shaders, compiled with
  #   glslc --target-env=vulkan1.2
  # from the GLSL consts above (data only, do not edit by hand).

  VertSpv*: array[413, uint32] = [
    0x07230203'u32, 0x00010500'u32, 0x000d000b'u32, 0x00000036'u32, 0x00000000'u32, 0x00020011'u32,
    0x00000001'u32, 0x0006000b'u32, 0x00000001'u32, 0x4c534c47'u32, 0x6474732e'u32, 0x3035342e'u32,
    0x00000000'u32, 0x0003000e'u32, 0x00000000'u32, 0x00000001'u32, 0x000c000f'u32, 0x00000000'u32,
    0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x0000000d'u32, 0x00000012'u32, 0x00000019'u32,
    0x0000002e'u32, 0x0000002f'u32, 0x00000032'u32, 0x00000034'u32, 0x00030003'u32, 0x00000002'u32,
    0x000001c2'u32, 0x000a0004'u32, 0x475f4c47'u32, 0x4c474f4f'u32, 0x70635f45'u32, 0x74735f70'u32,
    0x5f656c79'u32, 0x656e696c'u32, 0x7269645f'u32, 0x69746365'u32, 0x00006576'u32, 0x00080004'u32,
    0x475f4c47'u32, 0x4c474f4f'u32, 0x6e695f45'u32, 0x64756c63'u32, 0x69645f65'u32, 0x74636572'u32,
    0x00657669'u32, 0x00040005'u32, 0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00060005'u32,
    0x0000000b'u32, 0x505f6c67'u32, 0x65567265'u32, 0x78657472'u32, 0x00000000'u32, 0x00060006'u32,
    0x0000000b'u32, 0x00000000'u32, 0x505f6c67'u32, 0x7469736f'u32, 0x006e6f69'u32, 0x00070006'u32,
    0x0000000b'u32, 0x00000001'u32, 0x505f6c67'u32, 0x746e696f'u32, 0x657a6953'u32, 0x00000000'u32,
    0x00070006'u32, 0x0000000b'u32, 0x00000002'u32, 0x435f6c67'u32, 0x4470696c'u32, 0x61747369'u32,
    0x0065636e'u32, 0x00070006'u32, 0x0000000b'u32, 0x00000003'u32, 0x435f6c67'u32, 0x446c6c75'u32,
    0x61747369'u32, 0x0065636e'u32, 0x00030005'u32, 0x0000000d'u32, 0x00000000'u32, 0x00040005'u32,
    0x00000012'u32, 0x736f5061'u32, 0x00000000'u32, 0x00040005'u32, 0x00000017'u32, 0x65726353'u32,
    0x00006e65'u32, 0x00050006'u32, 0x00000017'u32, 0x00000000'u32, 0x657a6973'u32, 0x00000000'u32,
    0x00040005'u32, 0x00000019'u32, 0x65726373'u32, 0x00006e65'u32, 0x00030005'u32, 0x0000002e'u32,
    0x00765576'u32, 0x00030005'u32, 0x0000002f'u32, 0x00765561'u32, 0x00040005'u32, 0x00000032'u32,
    0x6c6f4376'u32, 0x0000726f'u32, 0x00040005'u32, 0x00000034'u32, 0x6c6f4361'u32, 0x0000726f'u32,
    0x00030047'u32, 0x0000000b'u32, 0x00000002'u32, 0x00050048'u32, 0x0000000b'u32, 0x00000000'u32,
    0x0000000b'u32, 0x00000000'u32, 0x00050048'u32, 0x0000000b'u32, 0x00000001'u32, 0x0000000b'u32,
    0x00000001'u32, 0x00050048'u32, 0x0000000b'u32, 0x00000002'u32, 0x0000000b'u32, 0x00000003'u32,
    0x00050048'u32, 0x0000000b'u32, 0x00000003'u32, 0x0000000b'u32, 0x00000004'u32, 0x00040047'u32,
    0x00000012'u32, 0x0000001e'u32, 0x00000000'u32, 0x00030047'u32, 0x00000017'u32, 0x00000002'u32,
    0x00050048'u32, 0x00000017'u32, 0x00000000'u32, 0x00000023'u32, 0x00000000'u32, 0x00040047'u32,
    0x00000019'u32, 0x00000021'u32, 0x00000000'u32, 0x00040047'u32, 0x00000019'u32, 0x00000022'u32,
    0x00000000'u32, 0x00040047'u32, 0x0000002e'u32, 0x0000001e'u32, 0x00000000'u32, 0x00040047'u32,
    0x0000002f'u32, 0x0000001e'u32, 0x00000001'u32, 0x00030047'u32, 0x00000032'u32, 0x0000000e'u32,
    0x00040047'u32, 0x00000032'u32, 0x0000001e'u32, 0x00000001'u32, 0x00040047'u32, 0x00000034'u32,
    0x0000001e'u32, 0x00000002'u32, 0x00020013'u32, 0x00000002'u32, 0x00030021'u32, 0x00000003'u32,
    0x00000002'u32, 0x00030016'u32, 0x00000006'u32, 0x00000020'u32, 0x00040017'u32, 0x00000007'u32,
    0x00000006'u32, 0x00000004'u32, 0x00040015'u32, 0x00000008'u32, 0x00000020'u32, 0x00000000'u32,
    0x0004002b'u32, 0x00000008'u32, 0x00000009'u32, 0x00000001'u32, 0x0004001c'u32, 0x0000000a'u32,
    0x00000006'u32, 0x00000009'u32, 0x0006001e'u32, 0x0000000b'u32, 0x00000007'u32, 0x00000006'u32,
    0x0000000a'u32, 0x0000000a'u32, 0x00040020'u32, 0x0000000c'u32, 0x00000003'u32, 0x0000000b'u32,
    0x0004003b'u32, 0x0000000c'u32, 0x0000000d'u32, 0x00000003'u32, 0x00040015'u32, 0x0000000e'u32,
    0x00000020'u32, 0x00000001'u32, 0x0004002b'u32, 0x0000000e'u32, 0x0000000f'u32, 0x00000000'u32,
    0x00040017'u32, 0x00000010'u32, 0x00000006'u32, 0x00000002'u32, 0x00040020'u32, 0x00000011'u32,
    0x00000001'u32, 0x00000010'u32, 0x0004003b'u32, 0x00000011'u32, 0x00000012'u32, 0x00000001'u32,
    0x0004002b'u32, 0x00000008'u32, 0x00000013'u32, 0x00000000'u32, 0x00040020'u32, 0x00000014'u32,
    0x00000001'u32, 0x00000006'u32, 0x0003001e'u32, 0x00000017'u32, 0x00000010'u32, 0x00040020'u32,
    0x00000018'u32, 0x00000002'u32, 0x00000017'u32, 0x0004003b'u32, 0x00000018'u32, 0x00000019'u32,
    0x00000002'u32, 0x00040020'u32, 0x0000001a'u32, 0x00000002'u32, 0x00000006'u32, 0x0004002b'u32,
    0x00000006'u32, 0x0000001e'u32, 0x40000000'u32, 0x0004002b'u32, 0x00000006'u32, 0x00000020'u32,
    0x3f800000'u32, 0x0004002b'u32, 0x00000006'u32, 0x00000029'u32, 0x00000000'u32, 0x00040020'u32,
    0x0000002b'u32, 0x00000003'u32, 0x00000007'u32, 0x00040020'u32, 0x0000002d'u32, 0x00000003'u32,
    0x00000010'u32, 0x0004003b'u32, 0x0000002d'u32, 0x0000002e'u32, 0x00000003'u32, 0x0004003b'u32,
    0x00000011'u32, 0x0000002f'u32, 0x00000001'u32, 0x00040020'u32, 0x00000031'u32, 0x00000003'u32,
    0x00000008'u32, 0x0004003b'u32, 0x00000031'u32, 0x00000032'u32, 0x00000003'u32, 0x00040020'u32,
    0x00000033'u32, 0x00000001'u32, 0x00000008'u32, 0x0004003b'u32, 0x00000033'u32, 0x00000034'u32,
    0x00000001'u32, 0x00050036'u32, 0x00000002'u32, 0x00000004'u32, 0x00000000'u32, 0x00000003'u32,
    0x000200f8'u32, 0x00000005'u32, 0x00050041'u32, 0x00000014'u32, 0x00000015'u32, 0x00000012'u32,
    0x00000013'u32, 0x0004003d'u32, 0x00000006'u32, 0x00000016'u32, 0x00000015'u32, 0x00060041'u32,
    0x0000001a'u32, 0x0000001b'u32, 0x00000019'u32, 0x0000000f'u32, 0x00000013'u32, 0x0004003d'u32,
    0x00000006'u32, 0x0000001c'u32, 0x0000001b'u32, 0x00050088'u32, 0x00000006'u32, 0x0000001d'u32,
    0x00000016'u32, 0x0000001c'u32, 0x00050085'u32, 0x00000006'u32, 0x0000001f'u32, 0x0000001d'u32,
    0x0000001e'u32, 0x00050083'u32, 0x00000006'u32, 0x00000021'u32, 0x0000001f'u32, 0x00000020'u32,
    0x00050041'u32, 0x00000014'u32, 0x00000022'u32, 0x00000012'u32, 0x00000009'u32, 0x0004003d'u32,
    0x00000006'u32, 0x00000023'u32, 0x00000022'u32, 0x00060041'u32, 0x0000001a'u32, 0x00000024'u32,
    0x00000019'u32, 0x0000000f'u32, 0x00000009'u32, 0x0004003d'u32, 0x00000006'u32, 0x00000025'u32,
    0x00000024'u32, 0x00050088'u32, 0x00000006'u32, 0x00000026'u32, 0x00000023'u32, 0x00000025'u32,
    0x00050085'u32, 0x00000006'u32, 0x00000027'u32, 0x00000026'u32, 0x0000001e'u32, 0x00050083'u32,
    0x00000006'u32, 0x00000028'u32, 0x00000027'u32, 0x00000020'u32, 0x00070050'u32, 0x00000007'u32,
    0x0000002a'u32, 0x00000021'u32, 0x00000028'u32, 0x00000029'u32, 0x00000020'u32, 0x00050041'u32,
    0x0000002b'u32, 0x0000002c'u32, 0x0000000d'u32, 0x0000000f'u32, 0x0003003e'u32, 0x0000002c'u32,
    0x0000002a'u32, 0x0004003d'u32, 0x00000010'u32, 0x00000030'u32, 0x0000002f'u32, 0x0003003e'u32,
    0x0000002e'u32, 0x00000030'u32, 0x0004003d'u32, 0x00000008'u32, 0x00000035'u32, 0x00000034'u32,
    0x0003003e'u32, 0x00000032'u32, 0x00000035'u32, 0x000100fd'u32, 0x00010038'u32,
  ]

  FillFragSpv*: array[210, uint32] = [
      0x07230203'u32, 0x00010500'u32, 0x000d000b'u32, 0x00000022'u32, 0x00000000'u32, 0x00020011'u32,
      0x00000001'u32, 0x0006000b'u32, 0x00000001'u32, 0x4c534c47'u32, 0x6474732e'u32, 0x3035342e'u32,
      0x00000000'u32, 0x0003000e'u32, 0x00000000'u32, 0x00000001'u32, 0x0007000f'u32, 0x00000004'u32,
      0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00000009'u32, 0x0000000c'u32, 0x00030010'u32,
      0x00000004'u32, 0x00000007'u32, 0x00030003'u32, 0x00000002'u32, 0x000001c2'u32, 0x000a0004'u32,
      0x475f4c47'u32, 0x4c474f4f'u32, 0x70635f45'u32, 0x74735f70'u32, 0x5f656c79'u32, 0x656e696c'u32,
      0x7269645f'u32, 0x69746365'u32, 0x00006576'u32, 0x00080004'u32, 0x475f4c47'u32, 0x4c474f4f'u32,
      0x6e695f45'u32, 0x64756c63'u32, 0x69645f65'u32, 0x74636572'u32, 0x00657669'u32, 0x00040005'u32,
      0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00050005'u32, 0x00000009'u32, 0x4374756f'u32,
      0x726f6c6f'u32, 0x00000000'u32, 0x00040005'u32, 0x0000000c'u32, 0x6c6f4376'u32, 0x0000726f'u32,
      0x00040047'u32, 0x00000009'u32, 0x0000001e'u32, 0x00000000'u32, 0x00030047'u32, 0x0000000c'u32,
      0x0000000e'u32, 0x00040047'u32, 0x0000000c'u32, 0x0000001e'u32, 0x00000001'u32, 0x00020013'u32,
      0x00000002'u32, 0x00030021'u32, 0x00000003'u32, 0x00000002'u32, 0x00030016'u32, 0x00000006'u32,
      0x00000020'u32, 0x00040017'u32, 0x00000007'u32, 0x00000006'u32, 0x00000004'u32, 0x00040020'u32,
      0x00000008'u32, 0x00000003'u32, 0x00000007'u32, 0x0004003b'u32, 0x00000008'u32, 0x00000009'u32,
      0x00000003'u32, 0x00040015'u32, 0x0000000a'u32, 0x00000020'u32, 0x00000000'u32, 0x00040020'u32,
      0x0000000b'u32, 0x00000001'u32, 0x0000000a'u32, 0x0004003b'u32, 0x0000000b'u32, 0x0000000c'u32,
      0x00000001'u32, 0x00040015'u32, 0x0000000e'u32, 0x00000020'u32, 0x00000001'u32, 0x0004002b'u32,
      0x0000000e'u32, 0x0000000f'u32, 0x00000010'u32, 0x0004002b'u32, 0x0000000a'u32, 0x00000011'u32,
      0x000000ff'u32, 0x0004002b'u32, 0x00000006'u32, 0x00000014'u32, 0x437f0000'u32, 0x0004002b'u32,
      0x0000000e'u32, 0x00000017'u32, 0x00000008'u32, 0x0004002b'u32, 0x00000006'u32, 0x00000020'u32,
      0x3f800000'u32, 0x00050036'u32, 0x00000002'u32, 0x00000004'u32, 0x00000000'u32, 0x00000003'u32,
      0x000200f8'u32, 0x00000005'u32, 0x0004003d'u32, 0x0000000a'u32, 0x0000000d'u32, 0x0000000c'u32,
      0x000500c2'u32, 0x0000000a'u32, 0x00000010'u32, 0x0000000d'u32, 0x0000000f'u32, 0x000500c7'u32,
      0x0000000a'u32, 0x00000012'u32, 0x00000010'u32, 0x00000011'u32, 0x00040070'u32, 0x00000006'u32,
      0x00000013'u32, 0x00000012'u32, 0x00050088'u32, 0x00000006'u32, 0x00000015'u32, 0x00000013'u32,
      0x00000014'u32, 0x0004003d'u32, 0x0000000a'u32, 0x00000016'u32, 0x0000000c'u32, 0x000500c2'u32,
      0x0000000a'u32, 0x00000018'u32, 0x00000016'u32, 0x00000017'u32, 0x000500c7'u32, 0x0000000a'u32,
      0x00000019'u32, 0x00000018'u32, 0x00000011'u32, 0x00040070'u32, 0x00000006'u32, 0x0000001a'u32,
      0x00000019'u32, 0x00050088'u32, 0x00000006'u32, 0x0000001b'u32, 0x0000001a'u32, 0x00000014'u32,
      0x0004003d'u32, 0x0000000a'u32, 0x0000001c'u32, 0x0000000c'u32, 0x000500c7'u32, 0x0000000a'u32,
      0x0000001d'u32, 0x0000001c'u32, 0x00000011'u32, 0x00040070'u32, 0x00000006'u32, 0x0000001e'u32,
      0x0000001d'u32, 0x00050088'u32, 0x00000006'u32, 0x0000001f'u32, 0x0000001e'u32, 0x00000014'u32,
      0x00070050'u32, 0x00000007'u32, 0x00000021'u32, 0x00000015'u32, 0x0000001b'u32, 0x0000001f'u32,
      0x00000020'u32, 0x0003003e'u32, 0x00000009'u32, 0x00000021'u32, 0x000100fd'u32, 0x00010038'u32,
    ]

  TexFragSpv*: array[341, uint32] = [
      0x07230203'u32, 0x00010500'u32, 0x000d000b'u32, 0x00000038'u32, 0x00000000'u32, 0x00020011'u32,
      0x00000001'u32, 0x0006000b'u32, 0x00000001'u32, 0x4c534c47'u32, 0x6474732e'u32, 0x3035342e'u32,
      0x00000000'u32, 0x0003000e'u32, 0x00000000'u32, 0x00000001'u32, 0x0009000f'u32, 0x00000004'u32,
      0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x0000000d'u32, 0x00000011'u32, 0x00000015'u32,
      0x0000001b'u32, 0x00030010'u32, 0x00000004'u32, 0x00000007'u32, 0x00030003'u32, 0x00000002'u32,
      0x000001c2'u32, 0x000a0004'u32, 0x475f4c47'u32, 0x4c474f4f'u32, 0x70635f45'u32, 0x74735f70'u32,
      0x5f656c79'u32, 0x656e696c'u32, 0x7269645f'u32, 0x69746365'u32, 0x00006576'u32, 0x00080004'u32,
      0x475f4c47'u32, 0x4c474f4f'u32, 0x6e695f45'u32, 0x64756c63'u32, 0x69645f65'u32, 0x74636572'u32,
      0x00657669'u32, 0x00040005'u32, 0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00030005'u32,
      0x00000009'u32, 0x00000074'u32, 0x00040005'u32, 0x0000000d'u32, 0x616c7461'u32, 0x00000073'u32,
      0x00030005'u32, 0x00000011'u32, 0x00765576'u32, 0x00050005'u32, 0x00000015'u32, 0x4374756f'u32,
      0x726f6c6f'u32, 0x00000000'u32, 0x00040005'u32, 0x0000001b'u32, 0x6c6f4376'u32, 0x0000726f'u32,
      0x00040047'u32, 0x0000000d'u32, 0x00000021'u32, 0x00000001'u32, 0x00040047'u32, 0x0000000d'u32,
      0x00000022'u32, 0x00000000'u32, 0x00040047'u32, 0x00000011'u32, 0x0000001e'u32, 0x00000000'u32,
      0x00040047'u32, 0x00000015'u32, 0x0000001e'u32, 0x00000000'u32, 0x00030047'u32, 0x0000001b'u32,
      0x0000000e'u32, 0x00040047'u32, 0x0000001b'u32, 0x0000001e'u32, 0x00000001'u32, 0x00020013'u32,
      0x00000002'u32, 0x00030021'u32, 0x00000003'u32, 0x00000002'u32, 0x00030016'u32, 0x00000006'u32,
      0x00000020'u32, 0x00040017'u32, 0x00000007'u32, 0x00000006'u32, 0x00000004'u32, 0x00040020'u32,
      0x00000008'u32, 0x00000007'u32, 0x00000007'u32, 0x00090019'u32, 0x0000000a'u32, 0x00000006'u32,
      0x00000001'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000001'u32, 0x00000000'u32,
      0x0003001b'u32, 0x0000000b'u32, 0x0000000a'u32, 0x00040020'u32, 0x0000000c'u32, 0x00000000'u32,
      0x0000000b'u32, 0x0004003b'u32, 0x0000000c'u32, 0x0000000d'u32, 0x00000000'u32, 0x00040017'u32,
      0x0000000f'u32, 0x00000006'u32, 0x00000002'u32, 0x00040020'u32, 0x00000010'u32, 0x00000001'u32,
      0x0000000f'u32, 0x0004003b'u32, 0x00000010'u32, 0x00000011'u32, 0x00000001'u32, 0x00040020'u32,
      0x00000014'u32, 0x00000003'u32, 0x00000007'u32, 0x0004003b'u32, 0x00000014'u32, 0x00000015'u32,
      0x00000003'u32, 0x00040017'u32, 0x00000016'u32, 0x00000006'u32, 0x00000003'u32, 0x00040015'u32,
      0x00000019'u32, 0x00000020'u32, 0x00000000'u32, 0x00040020'u32, 0x0000001a'u32, 0x00000001'u32,
      0x00000019'u32, 0x0004003b'u32, 0x0000001a'u32, 0x0000001b'u32, 0x00000001'u32, 0x00040015'u32,
      0x0000001d'u32, 0x00000020'u32, 0x00000001'u32, 0x0004002b'u32, 0x0000001d'u32, 0x0000001e'u32,
      0x00000010'u32, 0x0004002b'u32, 0x00000019'u32, 0x00000020'u32, 0x000000ff'u32, 0x0004002b'u32,
      0x0000001d'u32, 0x00000024'u32, 0x00000008'u32, 0x0004002b'u32, 0x00000006'u32, 0x0000002d'u32,
      0x437f0000'u32, 0x0004002b'u32, 0x00000019'u32, 0x00000030'u32, 0x00000003'u32, 0x00040020'u32,
      0x00000031'u32, 0x00000007'u32, 0x00000006'u32, 0x00050036'u32, 0x00000002'u32, 0x00000004'u32,
      0x00000000'u32, 0x00000003'u32, 0x000200f8'u32, 0x00000005'u32, 0x0004003b'u32, 0x00000008'u32,
      0x00000009'u32, 0x00000007'u32, 0x0004003d'u32, 0x0000000b'u32, 0x0000000e'u32, 0x0000000d'u32,
      0x0004003d'u32, 0x0000000f'u32, 0x00000012'u32, 0x00000011'u32, 0x00050057'u32, 0x00000007'u32,
      0x00000013'u32, 0x0000000e'u32, 0x00000012'u32, 0x0003003e'u32, 0x00000009'u32, 0x00000013'u32,
      0x0004003d'u32, 0x00000007'u32, 0x00000017'u32, 0x00000009'u32, 0x0008004f'u32, 0x00000016'u32,
      0x00000018'u32, 0x00000017'u32, 0x00000017'u32, 0x00000000'u32, 0x00000001'u32, 0x00000002'u32,
      0x0004003d'u32, 0x00000019'u32, 0x0000001c'u32, 0x0000001b'u32, 0x000500c2'u32, 0x00000019'u32,
      0x0000001f'u32, 0x0000001c'u32, 0x0000001e'u32, 0x000500c7'u32, 0x00000019'u32, 0x00000021'u32,
      0x0000001f'u32, 0x00000020'u32, 0x00040070'u32, 0x00000006'u32, 0x00000022'u32, 0x00000021'u32,
      0x0004003d'u32, 0x00000019'u32, 0x00000023'u32, 0x0000001b'u32, 0x000500c2'u32, 0x00000019'u32,
      0x00000025'u32, 0x00000023'u32, 0x00000024'u32, 0x000500c7'u32, 0x00000019'u32, 0x00000026'u32,
      0x00000025'u32, 0x00000020'u32, 0x00040070'u32, 0x00000006'u32, 0x00000027'u32, 0x00000026'u32,
      0x0004003d'u32, 0x00000019'u32, 0x00000028'u32, 0x0000001b'u32, 0x000500c7'u32, 0x00000019'u32,
      0x00000029'u32, 0x00000028'u32, 0x00000020'u32, 0x00040070'u32, 0x00000006'u32, 0x0000002a'u32,
      0x00000029'u32, 0x00060050'u32, 0x00000016'u32, 0x0000002b'u32, 0x00000022'u32, 0x00000027'u32,
      0x0000002a'u32, 0x00050085'u32, 0x00000016'u32, 0x0000002c'u32, 0x00000018'u32, 0x0000002b'u32,
      0x00060050'u32, 0x00000016'u32, 0x0000002e'u32, 0x0000002d'u32, 0x0000002d'u32, 0x0000002d'u32,
      0x00050088'u32, 0x00000016'u32, 0x0000002f'u32, 0x0000002c'u32, 0x0000002e'u32, 0x00050041'u32,
      0x00000031'u32, 0x00000032'u32, 0x00000009'u32, 0x00000030'u32, 0x0004003d'u32, 0x00000006'u32,
      0x00000033'u32, 0x00000032'u32, 0x00050051'u32, 0x00000006'u32, 0x00000034'u32, 0x0000002f'u32,
      0x00000000'u32, 0x00050051'u32, 0x00000006'u32, 0x00000035'u32, 0x0000002f'u32, 0x00000001'u32,
      0x00050051'u32, 0x00000006'u32, 0x00000036'u32, 0x0000002f'u32, 0x00000002'u32, 0x00070050'u32,
      0x00000007'u32, 0x00000037'u32, 0x00000034'u32, 0x00000035'u32, 0x00000036'u32, 0x00000033'u32,
      0x0003003e'u32, 0x00000015'u32, 0x00000037'u32, 0x000100fd'u32, 0x00010038'u32,
    ]

  CutoutFragSpv*: array[400, uint32] = [
      0x07230203'u32, 0x00010500'u32, 0x000d000b'u32, 0x00000046'u32, 0x00000000'u32, 0x00020011'u32,
      0x00000001'u32, 0x0006000b'u32, 0x00000001'u32, 0x4c534c47'u32, 0x6474732e'u32, 0x3035342e'u32,
      0x00000000'u32, 0x0003000e'u32, 0x00000000'u32, 0x00000001'u32, 0x0009000f'u32, 0x00000004'u32,
      0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x0000000d'u32, 0x00000011'u32, 0x00000020'u32,
      0x00000025'u32, 0x00030010'u32, 0x00000004'u32, 0x00000007'u32, 0x00030003'u32, 0x00000002'u32,
      0x000001c2'u32, 0x000a0004'u32, 0x475f4c47'u32, 0x4c474f4f'u32, 0x70635f45'u32, 0x74735f70'u32,
      0x5f656c79'u32, 0x656e696c'u32, 0x7269645f'u32, 0x69746365'u32, 0x00006576'u32, 0x00080004'u32,
      0x475f4c47'u32, 0x4c474f4f'u32, 0x6e695f45'u32, 0x64756c63'u32, 0x69645f65'u32, 0x74636572'u32,
      0x00657669'u32, 0x00040005'u32, 0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00030005'u32,
      0x00000009'u32, 0x00000074'u32, 0x00040005'u32, 0x0000000d'u32, 0x616c7461'u32, 0x00000073'u32,
      0x00030005'u32, 0x00000011'u32, 0x00765576'u32, 0x00050005'u32, 0x00000020'u32, 0x4374756f'u32,
      0x726f6c6f'u32, 0x00000000'u32, 0x00040005'u32, 0x00000025'u32, 0x6c6f4376'u32, 0x0000726f'u32,
      0x00040047'u32, 0x0000000d'u32, 0x00000021'u32, 0x00000001'u32, 0x00040047'u32, 0x0000000d'u32,
      0x00000022'u32, 0x00000000'u32, 0x00040047'u32, 0x00000011'u32, 0x0000001e'u32, 0x00000000'u32,
      0x00040047'u32, 0x00000020'u32, 0x0000001e'u32, 0x00000000'u32, 0x00030047'u32, 0x00000025'u32,
      0x0000000e'u32, 0x00040047'u32, 0x00000025'u32, 0x0000001e'u32, 0x00000001'u32, 0x00020013'u32,
      0x00000002'u32, 0x00030021'u32, 0x00000003'u32, 0x00000002'u32, 0x00030016'u32, 0x00000006'u32,
      0x00000020'u32, 0x00040017'u32, 0x00000007'u32, 0x00000006'u32, 0x00000004'u32, 0x00040020'u32,
      0x00000008'u32, 0x00000007'u32, 0x00000007'u32, 0x00090019'u32, 0x0000000a'u32, 0x00000006'u32,
      0x00000001'u32, 0x00000000'u32, 0x00000000'u32, 0x00000000'u32, 0x00000001'u32, 0x00000000'u32,
      0x0003001b'u32, 0x0000000b'u32, 0x0000000a'u32, 0x00040020'u32, 0x0000000c'u32, 0x00000000'u32,
      0x0000000b'u32, 0x0004003b'u32, 0x0000000c'u32, 0x0000000d'u32, 0x00000000'u32, 0x00040017'u32,
      0x0000000f'u32, 0x00000006'u32, 0x00000002'u32, 0x00040020'u32, 0x00000010'u32, 0x00000001'u32,
      0x0000000f'u32, 0x0004003b'u32, 0x00000010'u32, 0x00000011'u32, 0x00000001'u32, 0x00040015'u32,
      0x00000014'u32, 0x00000020'u32, 0x00000000'u32, 0x0004002b'u32, 0x00000014'u32, 0x00000015'u32,
      0x00000003'u32, 0x00040020'u32, 0x00000016'u32, 0x00000007'u32, 0x00000006'u32, 0x0004002b'u32,
      0x00000006'u32, 0x00000019'u32, 0x3f000000'u32, 0x00020014'u32, 0x0000001a'u32, 0x00040020'u32,
      0x0000001f'u32, 0x00000003'u32, 0x00000007'u32, 0x0004003b'u32, 0x0000001f'u32, 0x00000020'u32,
      0x00000003'u32, 0x00040017'u32, 0x00000021'u32, 0x00000006'u32, 0x00000003'u32, 0x00040020'u32,
      0x00000024'u32, 0x00000001'u32, 0x00000014'u32, 0x0004003b'u32, 0x00000024'u32, 0x00000025'u32,
      0x00000001'u32, 0x00040015'u32, 0x00000027'u32, 0x00000020'u32, 0x00000001'u32, 0x0004002b'u32,
      0x00000027'u32, 0x00000028'u32, 0x00000010'u32, 0x0004002b'u32, 0x00000014'u32, 0x0000002a'u32,
      0x000000ff'u32, 0x0004002b'u32, 0x00000027'u32, 0x0000002e'u32, 0x00000008'u32, 0x0004002b'u32,
      0x00000006'u32, 0x00000037'u32, 0x437f0000'u32, 0x0004002b'u32, 0x00000027'u32, 0x0000003d'u32,
      0x00000018'u32, 0x00050036'u32, 0x00000002'u32, 0x00000004'u32, 0x00000000'u32, 0x00000003'u32,
      0x000200f8'u32, 0x00000005'u32, 0x0004003b'u32, 0x00000008'u32, 0x00000009'u32, 0x00000007'u32,
      0x0004003d'u32, 0x0000000b'u32, 0x0000000e'u32, 0x0000000d'u32, 0x0004003d'u32, 0x0000000f'u32,
      0x00000012'u32, 0x00000011'u32, 0x00050057'u32, 0x00000007'u32, 0x00000013'u32, 0x0000000e'u32,
      0x00000012'u32, 0x0003003e'u32, 0x00000009'u32, 0x00000013'u32, 0x00050041'u32, 0x00000016'u32,
      0x00000017'u32, 0x00000009'u32, 0x00000015'u32, 0x0004003d'u32, 0x00000006'u32, 0x00000018'u32,
      0x00000017'u32, 0x000500b8'u32, 0x0000001a'u32, 0x0000001b'u32, 0x00000018'u32, 0x00000019'u32,
      0x000300f7'u32, 0x0000001d'u32, 0x00000000'u32, 0x000400fa'u32, 0x0000001b'u32, 0x0000001c'u32,
      0x0000001d'u32, 0x000200f8'u32, 0x0000001c'u32, 0x000100fc'u32, 0x000200f8'u32, 0x0000001d'u32,
      0x0004003d'u32, 0x00000007'u32, 0x00000022'u32, 0x00000009'u32, 0x0008004f'u32, 0x00000021'u32,
      0x00000023'u32, 0x00000022'u32, 0x00000022'u32, 0x00000000'u32, 0x00000001'u32, 0x00000002'u32,
      0x0004003d'u32, 0x00000014'u32, 0x00000026'u32, 0x00000025'u32, 0x000500c2'u32, 0x00000014'u32,
      0x00000029'u32, 0x00000026'u32, 0x00000028'u32, 0x000500c7'u32, 0x00000014'u32, 0x0000002b'u32,
      0x00000029'u32, 0x0000002a'u32, 0x00040070'u32, 0x00000006'u32, 0x0000002c'u32, 0x0000002b'u32,
      0x0004003d'u32, 0x00000014'u32, 0x0000002d'u32, 0x00000025'u32, 0x000500c2'u32, 0x00000014'u32,
      0x0000002f'u32, 0x0000002d'u32, 0x0000002e'u32, 0x000500c7'u32, 0x00000014'u32, 0x00000030'u32,
      0x0000002f'u32, 0x0000002a'u32, 0x00040070'u32, 0x00000006'u32, 0x00000031'u32, 0x00000030'u32,
      0x0004003d'u32, 0x00000014'u32, 0x00000032'u32, 0x00000025'u32, 0x000500c7'u32, 0x00000014'u32,
      0x00000033'u32, 0x00000032'u32, 0x0000002a'u32, 0x00040070'u32, 0x00000006'u32, 0x00000034'u32,
      0x00000033'u32, 0x00060050'u32, 0x00000021'u32, 0x00000035'u32, 0x0000002c'u32, 0x00000031'u32,
      0x00000034'u32, 0x00050085'u32, 0x00000021'u32, 0x00000036'u32, 0x00000023'u32, 0x00000035'u32,
      0x00060050'u32, 0x00000021'u32, 0x00000038'u32, 0x00000037'u32, 0x00000037'u32, 0x00000037'u32,
      0x00050088'u32, 0x00000021'u32, 0x00000039'u32, 0x00000036'u32, 0x00000038'u32, 0x00050041'u32,
      0x00000016'u32, 0x0000003a'u32, 0x00000009'u32, 0x00000015'u32, 0x0004003d'u32, 0x00000006'u32,
      0x0000003b'u32, 0x0000003a'u32, 0x0004003d'u32, 0x00000014'u32, 0x0000003c'u32, 0x00000025'u32,
      0x000500c2'u32, 0x00000014'u32, 0x0000003e'u32, 0x0000003c'u32, 0x0000003d'u32, 0x00040070'u32,
      0x00000006'u32, 0x0000003f'u32, 0x0000003e'u32, 0x00050085'u32, 0x00000006'u32, 0x00000040'u32,
      0x0000003b'u32, 0x0000003f'u32, 0x00050088'u32, 0x00000006'u32, 0x00000041'u32, 0x00000040'u32,
      0x00000037'u32, 0x00050051'u32, 0x00000006'u32, 0x00000042'u32, 0x00000039'u32, 0x00000000'u32,
      0x00050051'u32, 0x00000006'u32, 0x00000043'u32, 0x00000039'u32, 0x00000001'u32, 0x00050051'u32,
      0x00000006'u32, 0x00000044'u32, 0x00000039'u32, 0x00000002'u32, 0x00070050'u32, 0x00000007'u32,
      0x00000045'u32, 0x00000042'u32, 0x00000043'u32, 0x00000044'u32, 0x00000041'u32, 0x0003003e'u32,
      0x00000020'u32, 0x00000045'u32, 0x000100fd'u32, 0x00010038'u32,
    ]

  BlendFragSpv*: array[228, uint32] = [
      0x07230203'u32, 0x00010500'u32, 0x000d000b'u32, 0x00000026'u32, 0x00000000'u32, 0x00020011'u32,
      0x00000001'u32, 0x0006000b'u32, 0x00000001'u32, 0x4c534c47'u32, 0x6474732e'u32, 0x3035342e'u32,
      0x00000000'u32, 0x0003000e'u32, 0x00000000'u32, 0x00000001'u32, 0x0007000f'u32, 0x00000004'u32,
      0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00000009'u32, 0x0000000c'u32, 0x00030010'u32,
      0x00000004'u32, 0x00000007'u32, 0x00030003'u32, 0x00000002'u32, 0x000001c2'u32, 0x000a0004'u32,
      0x475f4c47'u32, 0x4c474f4f'u32, 0x70635f45'u32, 0x74735f70'u32, 0x5f656c79'u32, 0x656e696c'u32,
      0x7269645f'u32, 0x69746365'u32, 0x00006576'u32, 0x00080004'u32, 0x475f4c47'u32, 0x4c474f4f'u32,
      0x6e695f45'u32, 0x64756c63'u32, 0x69645f65'u32, 0x74636572'u32, 0x00657669'u32, 0x00040005'u32,
      0x00000004'u32, 0x6e69616d'u32, 0x00000000'u32, 0x00050005'u32, 0x00000009'u32, 0x4374756f'u32,
      0x726f6c6f'u32, 0x00000000'u32, 0x00040005'u32, 0x0000000c'u32, 0x6c6f4376'u32, 0x0000726f'u32,
      0x00040047'u32, 0x00000009'u32, 0x0000001e'u32, 0x00000000'u32, 0x00030047'u32, 0x0000000c'u32,
      0x0000000e'u32, 0x00040047'u32, 0x0000000c'u32, 0x0000001e'u32, 0x00000001'u32, 0x00020013'u32,
      0x00000002'u32, 0x00030021'u32, 0x00000003'u32, 0x00000002'u32, 0x00030016'u32, 0x00000006'u32,
      0x00000020'u32, 0x00040017'u32, 0x00000007'u32, 0x00000006'u32, 0x00000004'u32, 0x00040020'u32,
      0x00000008'u32, 0x00000003'u32, 0x00000007'u32, 0x0004003b'u32, 0x00000008'u32, 0x00000009'u32,
      0x00000003'u32, 0x00040015'u32, 0x0000000a'u32, 0x00000020'u32, 0x00000000'u32, 0x00040020'u32,
      0x0000000b'u32, 0x00000001'u32, 0x0000000a'u32, 0x0004003b'u32, 0x0000000b'u32, 0x0000000c'u32,
      0x00000001'u32, 0x00040015'u32, 0x0000000e'u32, 0x00000020'u32, 0x00000001'u32, 0x0004002b'u32,
      0x0000000e'u32, 0x0000000f'u32, 0x00000010'u32, 0x0004002b'u32, 0x0000000a'u32, 0x00000011'u32,
      0x000000ff'u32, 0x0004002b'u32, 0x00000006'u32, 0x00000014'u32, 0x437f0000'u32, 0x0004002b'u32,
      0x0000000e'u32, 0x00000017'u32, 0x00000008'u32, 0x0004002b'u32, 0x0000000e'u32, 0x00000021'u32,
      0x00000018'u32, 0x00050036'u32, 0x00000002'u32, 0x00000004'u32, 0x00000000'u32, 0x00000003'u32,
      0x000200f8'u32, 0x00000005'u32, 0x0004003d'u32, 0x0000000a'u32, 0x0000000d'u32, 0x0000000c'u32,
      0x000500c2'u32, 0x0000000a'u32, 0x00000010'u32, 0x0000000d'u32, 0x0000000f'u32, 0x000500c7'u32,
      0x0000000a'u32, 0x00000012'u32, 0x00000010'u32, 0x00000011'u32, 0x00040070'u32, 0x00000006'u32,
      0x00000013'u32, 0x00000012'u32, 0x00050088'u32, 0x00000006'u32, 0x00000015'u32, 0x00000013'u32,
      0x00000014'u32, 0x0004003d'u32, 0x0000000a'u32, 0x00000016'u32, 0x0000000c'u32, 0x000500c2'u32,
      0x0000000a'u32, 0x00000018'u32, 0x00000016'u32, 0x00000017'u32, 0x000500c7'u32, 0x0000000a'u32,
      0x00000019'u32, 0x00000018'u32, 0x00000011'u32, 0x00040070'u32, 0x00000006'u32, 0x0000001a'u32,
      0x00000019'u32, 0x00050088'u32, 0x00000006'u32, 0x0000001b'u32, 0x0000001a'u32, 0x00000014'u32,
      0x0004003d'u32, 0x0000000a'u32, 0x0000001c'u32, 0x0000000c'u32, 0x000500c7'u32, 0x0000000a'u32,
      0x0000001d'u32, 0x0000001c'u32, 0x00000011'u32, 0x00040070'u32, 0x00000006'u32, 0x0000001e'u32,
      0x0000001d'u32, 0x00050088'u32, 0x00000006'u32, 0x0000001f'u32, 0x0000001e'u32, 0x00000014'u32,
      0x0004003d'u32, 0x0000000a'u32, 0x00000020'u32, 0x0000000c'u32, 0x000500c2'u32, 0x0000000a'u32,
      0x00000022'u32, 0x00000020'u32, 0x00000021'u32, 0x00040070'u32, 0x00000006'u32, 0x00000023'u32,
      0x00000022'u32, 0x00050088'u32, 0x00000006'u32, 0x00000024'u32, 0x00000023'u32, 0x00000014'u32,
      0x00070050'u32, 0x00000007'u32, 0x00000025'u32, 0x00000015'u32, 0x0000001b'u32, 0x0000001f'u32,
      0x00000024'u32, 0x0003003e'u32, 0x00000009'u32, 0x00000025'u32, 0x000100fd'u32, 0x00010038'u32,
    ]

type
  Vertex = object
    x, y: float32
    u, v: float32
    color: uint32

  TwoDCore* = ref object
    device*: Device
    width*, height*: int
    pipelines: array[5, Pipeline]     # index kind - 1
    textures: array[15, Texture]
    textureReady: array[15, bool]
    dummy: Texture
    screenBuffer: Buffer
    vertexBuffer: Buffer
    vertexCapacity: int
    vertexCount: int
    target: RenderTarget
    color: Texture
    list: CommandList
    boundPipeline: Pipeline
    boundTexture: int
    clip: array[4, int32]

static:
  doAssert sizeof(Vertex) == 20

proc create2DPipeline(device: Device, fragGlsl: string,
                      fragSpv: openArray[uint32], blend: BlendMode,
                      withTexture: bool): Pipeline =
  let vertexShader = createShader(device, ShaderDesc(
    stage: ssVertex, glslSource: VertGlsl,
    spirv: cast[pointer](unsafeAddr VertSpv[0]),
    spirvSize: VertSpv.len * sizeof(uint32)))
  let fragmentShader = createShader(device, ShaderDesc(
    stage: ssFragment, glslSource: fragGlsl,
    spirv: cast[pointer](unsafeAddr fragSpv[0]),
    spirvSize: fragSpv.len * sizeof(uint32)))
  if uint32(vertexShader) == 0 or uint32(fragmentShader) == 0:
    return Pipeline(0)
  var bindings = @[DescriptorBinding(binding: 0, `type`: dtUniformBuffer,
                                     stages: ShaderStageVertex)]
  if withTexture:
    bindings.add DescriptorBinding(binding: 1, `type`: dtTexture,
                                   stages: ShaderStageFragment)
  result = createPipeline(device, PipelineDesc(
    vertexShader: vertexShader, fragmentShader: fragmentShader,
    vertexLayout: VertexLayout(stride: 20, attributes: @[
      VertexAttribute(location: 0, format: fmtR32G32Float, offset: 0),
      VertexAttribute(location: 1, format: fmtR32G32Float, offset: 8),
      VertexAttribute(location: 2, format: fmtR32UInt, offset: 16)]),
    topology: tpTriangleList, cullMode: cmNone,
    frontFace: ffCounterClockwise, depthTest: false, depthWrite: false,
    depthCompare: coAlways, blendMode: blend, colorFormat: fmtR8G8B8A8Unorm,
    depthFormat: fmtUndefined, descriptorBindings: bindings))

proc initTwoDCore*(device: Device, width, height: int): TwoDCore =
  ## Builds the per-kind pipelines, the screen UBO, the vertex ring and the
  ## offscreen colour target used for readback.
  if width <= 0 or height <= 0:
    return nil
  result = TwoDCore(device: device, width: width, height: height)
  var screen = [float32(width), float32(height)]
  result.screenBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(screen)), usage: buUniform), addr screen[0])
  result.vertexCapacity = RhiMaxCommands * 6
  result.vertexBuffer = createBuffer(device, BufferDesc(
    size: uint64(result.vertexCapacity * sizeof(Vertex)), usage: buVertex))
  result.target = createRenderTarget(device, RenderTargetDesc(
    width: uint32(width), height: uint32(height),
    colorFormat: fmtR8G8B8A8Unorm, depthFormat: fmtUndefined, sampleCount: 1))
  if uint32(result.target) == 0:
    return nil
  result.color = colorTexture(result.target)
  result.pipelines[0] = create2DPipeline(device, FillFragGlsl, FillFragSpv,
                                        bmOpaque, false)
  result.pipelines[1] = create2DPipeline(device, TexFragGlsl, TexFragSpv,
                                        bmAlphaBlend, true)
  result.pipelines[2] = create2DPipeline(device, BlendFragGlsl, BlendFragSpv,
                                        bmAlphaBlend, false)
  result.pipelines[3] = create2DPipeline(device, CutoutFragGlsl,
                                        CutoutFragSpv, bmAlphaBlend, true)
  result.pipelines[4] = create2DPipeline(device, CutoutFragGlsl,
                                        CutoutFragSpv, bmAlphaBlend, true)
  for pipeline in result.pipelines:
    if uint32(pipeline) == 0:
      return nil
  # 1x1 transparent placeholder for unbound slots.
  var transparent = 0x00000000'u32
  result.dummy = createTexture(device, TextureDesc(
    width: 1, height: 1, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
    minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
    sampleCount: 1), addr transparent)
  result.list = createCommandList(device)
  if uint32(result.list) == 0:
    return nil
  result.boundPipeline = Pipeline(0)
  result.boundTexture = -1
  result.clip = [0, 0, int32(width), int32(height)]

proc shutdownTwoDCore*(self: TwoDCore) =
  if self == nil:
    return
  for pipeline in self.pipelines:
    if uint32(pipeline) != 0:
      destroyPipeline(pipeline)
  for i in 0 ..< 15:
    if self.textureReady[i]:
      destroyTexture(self.textures[i])
  if uint32(self.dummy) != 0: destroyTexture(self.dummy)
  if uint32(self.screenBuffer) != 0: destroyBuffer(self.screenBuffer)
  if uint32(self.vertexBuffer) != 0: destroyBuffer(self.vertexBuffer)
  if uint32(self.list) != 0: destroyCommandList(self.list)
  if uint32(self.target) != 0: destroyRenderTarget(self.target)

proc setTexture*(self: TwoDCore, slot, width, height: int,
                 argb: pointer): bool =
  ## Uploads one atlas slot. The words are 0xAARRGGBB, exactly like the 2D
  ## ABI, so the BGRA core format reproduces the Vulkan 2D sampling.
  if self == nil or slot < 0 or slot >= 15 or width <= 0 or height <= 0 or
     argb == nil:
    return false
  if self.textureReady[slot]:
    destroyTexture(self.textures[slot])
    self.textures[slot] = Texture(0)
  self.textures[slot] = createTexture(self.device, TextureDesc(
    width: uint32(width), height: uint32(height), format: fmtB8G8R8A8Unorm,
    usage: uint32(tuSampled), minFilter: fNearest, magFilter: fNearest,
    wrap: wmClampToEdge, sampleCount: 1), argb)
  self.textureReady[slot] = uint32(self.textures[slot]) != 0
  self.textureReady[slot]

proc beginFrame*(self: TwoDCore, clearRgb: uint32) =
  if self == nil:
    return
  self.vertexCount = 0
  self.boundPipeline = Pipeline(0)
  self.boundTexture = -1
  self.clip = [0, 0, int32(self.width), int32(self.height)]
  cmdBegin(self.list)
  cmdBeginPass(self.list, RenderPassDesc(
    colorTarget: self.color, colorLoadOp: loClear, colorStoreOp: soStore,
    depthLoadOp: loDontCare, depthStoreOp: soDontCare,
    clear: ClearValue(r: float32((clearRgb shr 16) and 0xFF) / 255.0,
                      g: float32((clearRgb shr 8) and 0xFF) / 255.0,
                      b: float32(clearRgb and 0xFF) / 255.0, a: 1.0)))
  cmdSetScissor(self.list, 0, 0, uint32(self.width), uint32(self.height))
  cmdBindVertexBuffer(self.list, self.vertexBuffer)
  cmdBindUniformBuffer(self.list, 0, self.screenBuffer, 0, 8)

proc setClip(self: TwoDCore, x, y, w, h: int32) =
  var cx = max(x, 0)
  var cy = max(y, 0)
  let right = min(x +% w, int32(self.width))
  let bottom = min(y +% h, int32(self.height))
  let cw = max(right - cx, 0)
  let ch = max(bottom - cy, 0)
  self.clip = [cx, cy, cw, ch]
  cmdSetScissor(self.list, uint32(cx), uint32(cy), uint32(cw), uint32(ch))

proc resetClip(self: TwoDCore) =
  self.clip = [0, 0, int32(self.width), int32(self.height)]
  cmdSetScissor(self.list, 0, 0, uint32(self.width), uint32(self.height))

proc appendQuad(self: TwoDCore, c: RhiCmd, kind: uint32, slot: int) =
  if c.w <= 0 or c.h <= 0:
    return
  if self.clip[2] <= 0 or self.clip[3] <= 0 or
     c.x +% c.w <= self.clip[0] or c.x >= self.clip[0] +% self.clip[2] or
     c.y +% c.h <= self.clip[1] or c.y >= self.clip[1] +% self.clip[3]:
    return
  if self.vertexCount + 6 > self.vertexCapacity:
    return
  var color = c.color
  if kind == 1 or kind == 2:
    color = 0xFF000000'u32 or (c.color and 0x00FFFFFF'u32)
  var u0, v0, u1, v1: float32
  if kind == 2 or kind == 4 or kind == 5:
    u0 = float32(c.u0) / 65536.0'f32
    v0 = float32(c.v0) / 65536.0'f32
    u1 = float32(c.u1) / 65536.0'f32
    v1 = float32(c.v1) / 65536.0'f32
  let x0 = float32(c.x)
  let y0 = float32(c.y)
  let x1 = float32(c.x +% c.w)
  let y1 = float32(c.y +% c.h)
  var verts: array[6, Vertex]
  verts[0] = Vertex(x: x0, y: y0, u: u0, v: v0, color: color)
  verts[1] = Vertex(x: x1, y: y0, u: u1, v: v0, color: color)
  verts[2] = Vertex(x: x1, y: y1, u: u1, v: v1, color: color)
  verts[3] = Vertex(x: x0, y: y0, u: u0, v: v0, color: color)
  verts[4] = Vertex(x: x1, y: y1, u: u1, v: v1, color: color)
  verts[5] = Vertex(x: x0, y: y1, u: u0, v: v1, color: color)
  updateBuffer(self.device, self.vertexBuffer, addr verts[0],
               uint64(sizeof(verts)), uint64(self.vertexCount * sizeof(Vertex)))

  let pipeline = self.pipelines[int(kind) - 1]
  if uint32(self.boundPipeline) != uint32(pipeline):
    cmdBindPipeline(self.list, pipeline)
    self.boundPipeline = pipeline
  if kind == 2 or kind == 4 or kind == 5:
    if self.boundTexture != slot:
      let texture = if slot >= 0 and slot < 15 and self.textureReady[slot]:
                      self.textures[slot] else: self.dummy
      cmdBindTexture(self.list, 1, texture)
      self.boundTexture = slot
  cmdDraw(self.list, 6, uint32(self.vertexCount))
  self.vertexCount += 6

proc draw*(self: TwoDCore, cmds: ptr RhiCmd, count: int): int =
  ## Translates up to RhiMaxCommands commands; returns how many were accepted
  ## (the same truncation rule as the 2D backends).
  if self == nil or cmds == nil or count <= 0:
    return 0
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  let effective = min(count, RhiMaxCommands)
  for i in 0 ..< effective:
    let c = table[i]
    let kind = c.kind and 0xFF'u32
    let slotCode = (c.kind shr 8) and 0x0F'u32
    let slot = if slotCode != 0: int(slotCode) - 1
               elif kind == 4: 1 else: 0
    case kind
    of 1, 2, 3, 4, 5:
      self.appendQuad(c, kind, slot)
    of 6:
      self.setClip(c.x, c.y, c.w, c.h)
    of 7:
      self.resetClip()
    else:
      discard
  effective

proc endFrame*(self: TwoDCore): seq[uint8] =
  ## Ends the pass, submits and returns the RGBA8 readback of the target.
  if self == nil:
    return
  cmdEndPass(self.list)
  cmdEnd(self.list)
  submit(self.device, self.list)
  result = newSeq[uint8](self.width * self.height * 4)
  if not readTexture(self.device, self.color, addr result[0], result.len):
    result.setLen(0)
