## 3D scene gate: a lit, textured, depth-tested, 4x MSAA cube rendered by the
## OpenGL core backend (GLX under Xvfb) and by the Vulkan core backend
## (headless), both compared against the software oracle in ref_raster3d.
##
## The two backends run the same GLSL program: GL compiles the source, Vulkan
## consumes the SPIR-V compiled from it (tests/scene3d_shaders.nim).
##
## Skips with exit 0 when there is no DISPLAY (the GL half needs one) or no
## Vulkan device.

import std/[math, os, strutils]

import rhi_core
import rhi_gl
import rhi_vk
import rhi_scene
import rhi_shader_materials
import ref_raster3d
import scene3d_shaders

{.passL: "-lX11 -lGL".}

# ---------------------------------------------------------------------------
# Minimal X11/GLX host (same shape as tests/t_gl.nim)
# ---------------------------------------------------------------------------

type
  Display {.importc: "Display", header: "<X11/Xlib.h>",
            incompleteStruct.} = object

proc XOpenDisplay(name: cstring): ptr Display
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XDefaultScreen(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XCloseDisplay(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}

proc glXChooseFBConfig(dpy: ptr Display, screen: cint,
                       attribList: ptr cint, count: ptr cint): pointer
  {.importc, header: "<GL/glx.h>", cdecl.}
proc glXCreateNewContext(dpy: ptr Display, config: pointer, renderType: cint,
                         shareList: pointer, direct: cint): pointer
  {.importc, header: "<GL/glx.h>", cdecl.}
proc glXCreatePbuffer(dpy: ptr Display, config: pointer,
                      attribList: ptr cint): culong
  {.importc, header: "<GL/glx.h>", cdecl.}
proc glXDestroyPbuffer(dpy: ptr Display, pbuffer: culong)
  {.importc, header: "<GL/glx.h>", cdecl.}
proc glXMakeCurrent(dpy: ptr Display, drawable: culong, ctx: pointer): cint
  {.importc, header: "<GL/glx.h>", cdecl.}
proc glXDestroyContext(dpy: ptr Display, ctx: pointer)
  {.importc, header: "<GL/glx.h>", cdecl.}
proc glXGetProcAddressARB(name: cstring): pointer
  {.importc, header: "<GL/glx.h>", cdecl.}

const
  GLX_DRAWABLE_TYPE = 0x8010.cint
  GLX_RENDER_TYPE = 0x8011.cint
  GLX_PBUFFER_BIT = 4.cint
  GLX_RGBA_BIT = 1.cint
  GLX_RGBA_TYPE = 0x8014.cint
  GLX_PBUFFER_WIDTH = 0x8041.cint
  GLX_PBUFFER_HEIGHT = 0x8040.cint
  None = 0.cint

proc glLoader(user: pointer, name: cstring): pointer {.cdecl.} =
  glXGetProcAddressARB(name)

# ---------------------------------------------------------------------------
# Scene
# ---------------------------------------------------------------------------

const
  Width = 160
  Height = 120
  TexSize = 8

  BlitVertexGlsl = """#version 450
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec2 aUv;
layout(location = 0) out vec2 vUv;
void main() { vUv = aUv; gl_Position = vec4(aPos, 0.0, 1.0); }
"""

  BlitFragmentGlsl = """#version 450
layout(binding = 0) uniform sampler2D sourceTexture;
layout(location = 0) in vec2 vUv;
layout(location = 0) out vec4 outColor;
void main() { outColor = texture(sourceTexture, vUv); }
"""

  VertexGlsl = """#version 450
layout(location = 0) in vec3 aPos;
layout(location = 1) in vec3 aNormal;
layout(location = 2) in vec2 aUv;
layout(binding = 0, std140) uniform Frame {
  mat4 mvp;
  mat4 model;
  vec4 lightDir;
  vec4 lightColor;
} frame;
layout(location = 0) out vec3 vNormal;
layout(location = 1) out vec2 vUv;
void main() {
  vNormal = mat3(frame.model) * aNormal;
  vUv = aUv;
  gl_Position = frame.mvp * vec4(aPos, 1.0);
}
"""

  FragmentGlsl = """#version 450
layout(binding = 0, std140) uniform Frame {
  mat4 mvp;
  mat4 model;
  vec4 lightDir;
  vec4 lightColor;
} frame;
layout(binding = 1) uniform sampler2D albedo;
layout(location = 0) in vec3 vNormal;
layout(location = 1) in vec2 vUv;
layout(location = 0) out vec4 outColor;
void main() {
  vec3 n = normalize(vNormal);
  float ndl = max(dot(n, normalize(frame.lightDir.xyz)), 0.0);
  vec3 albedoRgb = texture(albedo, vUv).rgb;
  vec3 lit = albedoRgb * (vec3(0.2) + frame.lightColor.rgb * ndl);
  outColor = vec4(lit, 1.0);
}
"""

let clearColor = [14'u8, 14'u8, 28'u8, 255'u8]
let clearFloat = [14.0'f32 / 255.0'f32, 14.0'f32 / 255.0'f32,
                  28.0'f32 / 255.0'f32, 1.0'f32]

proc buildTexture(): seq[uint8] =
  result = newSeq[uint8](TexSize * TexSize * 4)
  for y in 0 ..< TexSize:
    for x in 0 ..< TexSize:
      let i = (y * TexSize + x) * 4
      let checker = ((x div 2) + (y div 2)) mod 2 == 0
      result[i] = if checker: 200'u8 else: 240'u8
      result[i + 1] = if checker: 80'u8 else: 200'u8
      result[i + 2] = if checker: 40'u8 else: 120'u8
      result[i + 3] = 255

proc flipRows(pixels: var seq[uint8], width, height: int) =
  ## Both backends are read back bottom-up relative to the oracle's top-left
  ## convention (see ref_raster3d), so both are flipped identically.
  for y in 0 ..< height div 2:
    let other = height - 1 - y
    for x in 0 ..< width * 4:
      swap(pixels[y * width * 4 + x], pixels[other * width * 4 + x])

proc toRefImage(pixels: seq[uint8]): RefImage =
  RefImage(width: Width, height: Height, pixels: pixels)

proc sceneFrame(): FrameUniforms =
  let model = rotationY(0.6'f32) * rotationX(0.25'f32)
  let camera = Camera(eye: [0.0'f32, 0.0'f32, 3.0'f32],
                      center: [0.0'f32, 0.0'f32, 0.0'f32],
                      up: [0.0'f32, 1.0'f32, 0.0'f32],
                      fovY: 60.0'f32 * PI / 180.0'f32,
                      nearPlane: 0.1'f32, farPlane: 100.0'f32)
  let mvp = camera.viewProjection(float32(Width) / float32(Height)) * model
  let light = normalize([0.4'f32, 0.8'f32, 0.6'f32])
  FrameUniforms(mvp: mvp, model: model,
                lightDir: [light[0], light[1], light[2], 0.0'f32],
                lightColor: [1.0'f32, 1.0'f32, 1.0'f32, 0.0'f32])

proc renderScene(device: Device, useSpirv: bool, wireframe = false): seq[uint8] =
  let (vertices, indices) = cubeMesh()
  var mesh = createMesh(device, vertices, indices)
  doAssert uint32(mesh.vertexBuffer) != 0

  let textureData = buildTexture()
  let texture = createTexture(device, TextureDesc(
    width: TexSize, height: TexSize, format: fmtR8G8B8A8Unorm,
    usage: uint32(tuSampled), minFilter: fNearest, magFilter: fNearest,
    wrap: wmClampToEdge, sampleCount: 1), unsafeAddr textureData[0])
  doAssert uint32(texture) != 0

  let frame = sceneFrame()
  let uniforms = createBuffer(device, BufferDesc(
    size: uint64(sizeof(FrameUniforms)), usage: buUniform), unsafeAddr frame)

  let vertexShader = createShader(device, ShaderDesc(
    stage: ssVertex,
    glslSource: (if useSpirv: "" else: VertexGlsl),
    spirv: (if useSpirv: unsafeAddr SceneVertSpv[0] else: nil),
    spirvSize: (if useSpirv: SceneVertSpv.len * sizeof(uint32) else: 0),
    entryPoint: "main"))
  let fragmentShader = createShader(device, ShaderDesc(
    stage: ssFragment,
    glslSource: (if useSpirv: "" else: FragmentGlsl),
    spirv: (if useSpirv: unsafeAddr SceneFragSpv[0] else: nil),
    spirvSize: (if useSpirv: SceneFragSpv.len * sizeof(uint32) else: 0),
    entryPoint: "main"))
  doAssert uint32(vertexShader) != 0
  doAssert uint32(fragmentShader) != 0

  let pipeline = createPipeline(device, PipelineDesc(
    vertexShader: vertexShader, fragmentShader: fragmentShader,
    vertexLayout: pos3Normal3Uv2Layout(),
    topology: tpTriangleList, cullMode: cmNone,
    frontFace: ffCounterClockwise, depthTest: true, depthWrite: true,
    depthCompare: coLess, blendMode: bmOpaque, colorFormat: fmtR8G8B8A8Unorm,
    depthFormat: fmtD24UnormS8UInt, sampleCount: 4, wireframe: wireframe,
    descriptorBindings: @[
      DescriptorBinding(binding: 0, `type`: dtUniformBuffer,
                        stages: ShaderStageVertex or ShaderStageFragment),
      DescriptorBinding(binding: 1, `type`: dtTexture,
                        stages: ShaderStageFragment)]))
  doAssert uint32(pipeline) != 0

  let target = createRenderTarget(device, RenderTargetDesc(
    width: Width, height: Height, colorFormat: fmtR8G8B8A8Unorm,
    depthFormat: fmtD24UnormS8UInt, sampleCount: 4))
  doAssert uint32(target) != 0
  let color = colorTexture(target)
  let depth = depthTexture(target)
  let resolved = resolveTexture(target)
  doAssert uint32(color) != 0 and uint32(depth) != 0 and
    uint32(resolved) != 0

  let list = createCommandList(device)
  cmdBegin(list)
  cmdBeginPass(list, colorDepthPass(color, depth, clearFloat))
  cmdBindPipeline(list, pipeline)
  cmdBindVertexBuffer(list, mesh.vertexBuffer)
  cmdBindIndexBuffer(list, mesh.indexBuffer)
  cmdBindUniformBuffer(list, 0, uniforms, 0, uint64(sizeof(FrameUniforms)))
  cmdBindTexture(list, 1, texture)
  cmdDrawIndexed(list, mesh.indexCount)
  cmdEndPass(list)
  cmdEnd(list)
  submit(device, list)
  doAssert resolve(target)

  result = newSeq[uint8](Width * Height * 4)
  doAssert readTexture(device, resolved, addr result[0], result.len)
  flipRows(result, Width, Height)

  waitIdle(device)
  destroyCommandList(list)
  destroyRenderTarget(target)
  destroyPipeline(pipeline)
  destroyShader(vertexShader)
  destroyShader(fragmentShader)
  destroyTexture(texture)
  destroyBuffer(uniforms)
  destroyMesh(mesh)

const
  MrtVertexGlsl = """#version 450
layout(location = 0) in vec3 aPos;
void main() { gl_Position = vec4(aPos, 1.0); }
"""
  MrtFragmentGlsl = """#version 450
layout(location = 0) out vec4 o0;
layout(location = 1) out vec4 o1;
layout(location = 2) out vec4 o2;
void main() {
  o0 = vec4(1.0, 0.0, 0.0, 1.0);
  o1 = vec4(0.0, 1.0, 0.0, 1.0);
  o2 = vec4(0.0, 0.0, 1.0, 1.0);
}
"""

proc mrtCheck(device: Device, useSpirv: bool) =
  ## Three colour attachments + depth, each read back independently.
  const Size = 16
  var colors: array[3, Texture]
  for i in 0 ..< 3:
    colors[i] = createTexture(device, TextureDesc(
      width: Size, height: Size, format: fmtR8G8B8A8Unorm,
      usage: uint32(tuRenderTarget) or uint32(tuSampled),
      minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
      sampleCount: 1))
    doAssert uint32(colors[i]) != 0
  let depth = createTexture(device, TextureDesc(
    width: Size, height: Size, format: fmtD24UnormS8UInt,
    usage: uint32(tuDepthStencil), sampleCount: 1))
  doAssert uint32(depth) != 0

  let vertexShader = createShader(device, ShaderDesc(
    stage: ssVertex, glslSource: (if useSpirv: "" else: MrtVertexGlsl),
    spirv: (if useSpirv: unsafeAddr MrtVertSpv[0] else: nil),
    spirvSize: (if useSpirv: MrtVertSpv.len * sizeof(uint32) else: 0)))
  let fragmentShader = createShader(device, ShaderDesc(
    stage: ssFragment, glslSource: (if useSpirv: "" else: MrtFragmentGlsl),
    spirv: (if useSpirv: unsafeAddr MrtFragSpv[0] else: nil),
    spirvSize: (if useSpirv: MrtFragSpv.len * sizeof(uint32) else: 0)))
  doAssert uint32(vertexShader) != 0 and uint32(fragmentShader) != 0

  var pipelineDesc = PipelineDesc(
    vertexShader: vertexShader, fragmentShader: fragmentShader,
    vertexLayout: pos3Layout(), topology: tpTriangleList, cullMode: cmNone,
    frontFace: ffCounterClockwise, depthTest: true, depthWrite: true,
    depthCompare: coLess, blendMode: bmOpaque, depthFormat: fmtD24UnormS8UInt,
    sampleCount: 1)
  pipelineDesc.colorFormats = [fmtR8G8B8A8Unorm, fmtR8G8B8A8Unorm,
                               fmtR8G8B8A8Unorm, fmtUndefined]
  pipelineDesc.colorFormatCount = 3
  let pipeline = createPipeline(device, pipelineDesc)
  doAssert uint32(pipeline) != 0

  var vertices = [-1.0'f32, -1.0'f32, 0.0'f32,
                  3.0'f32, -1.0'f32, 0.0'f32,
                  -1.0'f32, 3.0'f32, 0.0'f32]
  let vertexBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(vertices)), usage: buVertex), addr vertices[0])

  var pass = RenderPassDesc(
    depthTarget: depth, colorLoadOp: loClear, colorStoreOp: soStore,
    depthLoadOp: loClear, depthStoreOp: soStore,
    clear: ClearValue(r: 0, g: 0, b: 0, a: 1, depth: 1))
  pass.colorTargets = [colors[0], colors[1], colors[2], Texture(0)]
  pass.colorTargetCount = 3

  let list = createCommandList(device)
  cmdBegin(list)
  cmdBeginPass(list, pass)
  cmdBindPipeline(list, pipeline)
  cmdBindVertexBuffer(list, vertexBuffer)
  cmdDraw(list, 3)
  cmdEndPass(list)
  cmdEnd(list)
  submit(device, list)

  const expected = [(255, 0, 0), (0, 255, 0), (0, 0, 255)]
  for i in 0 ..< 3:
    var pixels: array[Size * Size * 4, uint8]
    doAssert readTexture(device, colors[i], addr pixels[0], pixels.len)
    let center = ((Size div 2) * Size + Size div 2) * 4
    doAssert abs(int(pixels[center]) - expected[i][0]) <= 1
    doAssert abs(int(pixels[center + 1]) - expected[i][1]) <= 1
    doAssert abs(int(pixels[center + 2]) - expected[i][2]) <= 1

  destroyCommandList(list)
  destroyBuffer(vertexBuffer)
  destroyPipeline(pipeline)
  destroyShader(vertexShader)
  destroyShader(fragmentShader)
  destroyTexture(depth)
  for i in 0 ..< 3:
    destroyTexture(colors[i])

proc paintedCount(pixels: openArray[uint8]): int =
  var i = 0
  while i + 3 < pixels.len:
    if pixels[i] != clearColor[0] or pixels[i + 1] != clearColor[1] or
       pixels[i + 2] != clearColor[2]:
      inc result
    i += 4

const
  MaterialSize = 64
  MaterialClear = [0'u8, 0, 0, 255]

proc checkPixel(pixels: openArray[uint8], index: int, expected: array[3, int],
                what: string) =
  for c in 0 .. 2:
    doAssert abs(int(pixels[index + c]) - expected[c]) <= 2,
      what & ": channel " & $c & " expected " & $expected[c] & " got " &
      $pixels[index + c]

proc glslForGl(source: string): string =
  ## The material GLSL is Vulkan-flavoured (`layout(set = N, binding = M)`);
  ## OpenGL only knows `binding`, which is enough for one-set pipelines.
  source.replace("set = 0, ", "").replace("set = 1, ", "")

proc materialImage(device: Device, useSpirv: bool, material: MaterialShader,
                   layout: VertexLayout, vertices: openArray[float32],
                   indices: openArray[uint32], baseColor: array[4, float32],
                   bones: pointer = nil, bonesSize: uint64 = 0,
                   size = MaterialSize): seq[uint8] =
  ## Renders one indexed mesh with a fixed material into a 4x MSAA RGBA8 +
  ## depth target, resolves it and returns the readback.
  var program = materialProgram(material)
  let vertexBuffer = createBuffer(device, BufferDesc(
    size: uint64(vertices.len * sizeof(float32)), usage: buVertex),
    unsafeAddr vertices[0])
  doAssert uint32(vertexBuffer) != 0
  let indexBuffer = createBuffer(device, BufferDesc(
    size: uint64(indices.len * sizeof(uint32)), usage: buIndex),
    unsafeAddr indices[0])
  let camera = Camera(eye: [0.0'f32, 0.0'f32, 3.0'f32],
                      center: [0.0'f32, 0.0'f32, 0.0'f32],
                      up: [0.0'f32, 1.0'f32, 0.0'f32],
                      fovY: 60.0'f32 * PI / 180.0'f32,
                      nearPlane: 0.1'f32, farPlane: 100.0'f32)
  var scene = MaterialSceneUniforms(
    viewProj: camera.viewProjection(1.0'f32), model: identity(),
    baseColor: baseColor, lightDir: [0.4'f32, 0.8, 0.6, 0.2])
  let sceneBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(scene)), usage: buUniform), addr scene)
  var boneBuffer: Buffer
  if bones != nil:
    boneBuffer = createBuffer(device, BufferDesc(
      size: bonesSize, usage: buUniform), bones)

  let vertexShader = createShader(device, ShaderDesc(
    stage: ssVertex,
    glslSource: (if useSpirv: "" else: glslForGl(program.vertex.glsl)),
    spirv: (if useSpirv: cast[pointer](unsafeAddr program.vertex.spirv[0])
            else: nil),
    spirvSize: (if useSpirv: program.vertex.spirv.len * sizeof(uint32)
                else: 0)))
  let fragmentShader = createShader(device, ShaderDesc(
    stage: ssFragment,
    glslSource: (if useSpirv: "" else: glslForGl(program.fragment.glsl)),
    spirv: (if useSpirv: cast[pointer](unsafeAddr program.fragment.spirv[0])
            else: nil),
    spirvSize: (if useSpirv: program.fragment.spirv.len * sizeof(uint32)
                else: 0)))
  doAssert uint32(vertexShader) != 0 and uint32(fragmentShader) != 0

  var bindings = @[DescriptorBinding(binding: 0, `type`: dtUniformBuffer,
    stages: ShaderStageVertex or ShaderStageFragment)]
  if bones != nil:
    bindings.add DescriptorBinding(binding: 1, `type`: dtUniformBuffer,
                                   stages: ShaderStageVertex)
  let pipeline = createPipeline(device, PipelineDesc(
    vertexShader: vertexShader, fragmentShader: fragmentShader,
    vertexLayout: layout, topology: tpTriangleList, cullMode: cmNone,
    frontFace: ffCounterClockwise, depthTest: true, depthWrite: true,
    depthCompare: coLess, blendMode: bmOpaque, colorFormat: fmtR8G8B8A8Unorm,
    depthFormat: fmtD24UnormS8UInt, sampleCount: 4,
    descriptorBindings: bindings))
  doAssert uint32(pipeline) != 0

  let target = createRenderTarget(device, RenderTargetDesc(
    width: uint32(size), height: uint32(size),
    colorFormat: fmtR8G8B8A8Unorm, depthFormat: fmtD24UnormS8UInt,
    sampleCount: 4))
  doAssert uint32(target) != 0
  let color = colorTexture(target)
  let depth = depthTexture(target)
  let resolved = resolveTexture(target)

  let list = createCommandList(device)
  cmdBegin(list)
  cmdBeginPass(list, colorDepthPass(color, depth,
                                   [0.0'f32, 0.0, 0.0, 1.0]))
  cmdBindPipeline(list, pipeline)
  cmdBindVertexBuffer(list, vertexBuffer)
  cmdBindIndexBuffer(list, indexBuffer)
  cmdBindUniformBuffer(list, 0, sceneBuffer, 0, uint64(sizeof(scene)))
  if bones != nil:
    cmdBindUniformBuffer(list, 1, boneBuffer, 0, bonesSize)
  cmdDrawIndexed(list, uint32(indices.len))
  cmdEndPass(list)
  cmdEnd(list)
  submit(device, list)
  doAssert resolve(target)

  result = newSeq[uint8](size * size * 4)
  doAssert readTexture(device, resolved, addr result[0], result.len)
  waitIdle(device)
  destroyCommandList(list)
  destroyRenderTarget(target)
  destroyPipeline(pipeline)
  destroyShader(vertexShader)
  destroyShader(fragmentShader)
  destroyBuffer(sceneBuffer)
  if bones != nil:
    destroyBuffer(boneBuffer)
  destroyBuffer(indexBuffer)
  destroyBuffer(vertexBuffer)

proc spriteCheck(device: Device, useSpirv: bool) =
  ## The sprite material samples its texture from set 1 while the Scene block
  ## stays in set 0: the multi-set descriptor path.
  var program = materialProgram(msSprite)
  var quad = [
    -1.0'f32, -1.0'f32, 0.0'f32, 0.0'f32, 0.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32,
    1.0'f32, -1.0'f32, 0.0'f32, 1.0'f32, 0.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32,
    1.0'f32, 1.0'f32, 0.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32,
    -1.0'f32, 1.0'f32, 0.0'f32, 0.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32, 1.0'f32]
  let indices = [0'u32, 1, 2, 0, 2, 3]
  let layout = VertexLayout(stride: 36, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0),
    VertexAttribute(location: 2, format: fmtR32G32Float, offset: 12),
    VertexAttribute(location: 3, format: fmtR32G32B32A32Float, offset: 20)])

  let vertexBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(quad)), usage: buVertex), addr quad[0])
  let indexBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(indices)), usage: buIndex), addr indices[0])

  # A uniform 2x2 texture: nearest sampling ties are then harmless.
  var texels: array[16, uint8]
  for i in 0 ..< 4:
    texels[i * 4 + 0] = 100
    texels[i * 4 + 1] = 150
    texels[i * 4 + 2] = 200
    texels[i * 4 + 3] = 255
  let texture = createTexture(device, TextureDesc(
    width: 2, height: 2, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
    minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
    sampleCount: 1), addr texels[0])

  let camera = Camera(eye: [0.0'f32, 0.0'f32, 3.0'f32],
                      center: [0.0'f32, 0.0'f32, 0.0'f32],
                      up: [0.0'f32, 1.0'f32, 0.0'f32],
                      fovY: 60.0'f32 * PI / 180.0'f32,
                      nearPlane: 0.1'f32, farPlane: 100.0'f32)
  var scene = MaterialSceneUniforms(
    viewProj: camera.viewProjection(1.0'f32), model: identity(),
    baseColor: [0.5'f32, 1.0, 0.8, 1.0], lightDir: [0.4'f32, 0.8, 0.6, 0.2])
  let sceneBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(scene)), usage: buUniform), addr scene)

  let vertexShader = createShader(device, ShaderDesc(
    stage: ssVertex,
    glslSource: (if useSpirv: "" else: glslForGl(program.vertex.glsl)),
    spirv: (if useSpirv: cast[pointer](unsafeAddr program.vertex.spirv[0]) else: nil),
    spirvSize: (if useSpirv: program.vertex.spirv.len * sizeof(uint32) else: 0)))
  let fragmentShader = createShader(device, ShaderDesc(
    stage: ssFragment,
    glslSource: (if useSpirv: "" else: glslForGl(program.fragment.glsl)),
    spirv: (if useSpirv: cast[pointer](unsafeAddr program.fragment.spirv[0]) else: nil),
    spirvSize: (if useSpirv: program.fragment.spirv.len * sizeof(uint32) else: 0)))
  doAssert uint32(vertexShader) != 0 and uint32(fragmentShader) != 0

  let pipeline = createPipeline(device, PipelineDesc(
    vertexShader: vertexShader, fragmentShader: fragmentShader,
    vertexLayout: layout, topology: tpTriangleList, cullMode: cmNone,
    frontFace: ffCounterClockwise, depthTest: true, depthWrite: true,
    depthCompare: coLess, blendMode: bmOpaque, colorFormat: fmtR8G8B8A8Unorm,
    depthFormat: fmtD24UnormS8UInt, sampleCount: 4, descriptorSetCount: 2,
    descriptorBindings: @[
      DescriptorBinding(binding: 0, `type`: dtUniformBuffer,
                        stages: ShaderStageVertex or ShaderStageFragment,
                        setIndex: 0),
      DescriptorBinding(binding: 0, `type`: dtTexture,
                        stages: ShaderStageFragment, setIndex: 1)]))
  doAssert uint32(pipeline) != 0

  let target = createRenderTarget(device, RenderTargetDesc(
    width: MaterialSize, height: MaterialSize,
    colorFormat: fmtR8G8B8A8Unorm, depthFormat: fmtD24UnormS8UInt,
    sampleCount: 4))
  let color = colorTexture(target)
  let depth = depthTexture(target)
  let resolved = resolveTexture(target)
  let list = createCommandList(device)
  cmdBegin(list)
  cmdBeginPass(list, colorDepthPass(color, depth, [0.0'f32, 0.0, 0.0, 1.0]))
  cmdBindPipeline(list, pipeline)
  cmdBindVertexBuffer(list, vertexBuffer)
  cmdBindIndexBuffer(list, indexBuffer)
  cmdBindUniformBufferSet(list, 0, 0, sceneBuffer, 0, uint64(sizeof(scene)))
  cmdBindTextureSet(list, 1, 0, texture)
  cmdDrawIndexed(list, 6)
  cmdEndPass(list)
  cmdEnd(list)
  submit(device, list)
  doAssert resolve(target)
  var pixels: array[MaterialSize * MaterialSize * 4, uint8]
  doAssert readTexture(device, resolved, addr pixels[0], pixels.len)
  let center = ((MaterialSize div 2) * MaterialSize + MaterialSize div 2) * 4
  # texel (100,150,200) * baseColor (0.5,1.0,0.8).
  checkPixel(pixels, center, [50, 150, 160], "sprite")
  waitIdle(device)
  destroyCommandList(list)
  destroyRenderTarget(target)
  destroyPipeline(pipeline)
  destroyShader(vertexShader)
  destroyShader(fragmentShader)
  destroyBuffer(sceneBuffer)
  destroyTexture(texture)
  destroyBuffer(indexBuffer)
  destroyBuffer(vertexBuffer)

proc paintedMaxX(pixels: openArray[uint8], size = MaterialSize): int =
  for y in 0 ..< size:
    for x in 0 ..< size:
      let i = (y * size + x) * 4
      if pixels[i] != 0 or pixels[i + 1] != 0 or pixels[i + 2] != 0:
        result = max(result, x)

proc materialChecks(device: Device, useSpirv: bool) =
  let (_, cubeIndices) = cubeMesh()
  let vertexColor = [0.5'f32, 1.0, 0.5, 1.0]
  let cube = cubePos3Normal3Color4(vertexColor)
  let baseColor = [0.8'f32, 0.6, 0.4, 1.0]
  let center = ((MaterialSize div 2) * MaterialSize + MaterialSize div 2) * 4

  # unlit: baseColor * vertexColor.
  let unlit = materialImage(device, useSpirv, msUnlit, pos3Color4Layout(),
                            cube, cubeIndices, baseColor)
  checkPixel(unlit, center, [102, 153, 51], "unlit")

  # lambert: baseColor * (ambient + (1 - ambient) * N.L), N = +z at centre.
  let lambert = materialImage(device, useSpirv, msLambert,
                              pos3Normal3Color4Layout(), cube, cubeIndices,
                              baseColor)
  checkPixel(lambert, center, [132, 99, 66], "lambert")

  # lambert + vertex color.
  let lambertVc = materialImage(device, useSpirv, msLambertVertexColor,
                                pos3Normal3Color4Layout(), cube, cubeIndices,
                                baseColor)
  checkPixel(lambertVc, center, [66, 99, 33], "lambert + vertex color")

  # Same material at another resolution: the flat face colour is resolution
  # independent, which catches viewport/readback size bugs.
  const Other = 96
  let lambertOther = materialImage(device, useSpirv, msLambert,
                                   pos3Normal3Color4Layout(), cube,
                                   cubeIndices, baseColor, size = Other)
  let centerOther = ((Other div 2) * Other + Other div 2) * 4
  checkPixel(lambertOther, centerOther, [132, 99, 66], "lambert at 96")

proc skinnedCheck(device: Device, useSpirv: bool) =
  ## A quad whose right half follows bone 1. Moving that bone must extend the
  ## painted silhouette to the right; the left half (bone 0) stays put.
  var quad = newSeq[float32](4 * 18)
  let xs = [-0.5'f32, 0.5, 0.5, -0.5]
  let ys = [-0.5'f32, -0.5, 0.5, 0.5]
  for i in 0 ..< 4:
    let base = i * 18
    quad[base] = xs[i]; quad[base + 1] = ys[i]; quad[base + 2] = 0.0
    quad[base + 3] = 0.0; quad[base + 4] = 0.0; quad[base + 5] = 1.0
    quad[base + 6] = 1.0; quad[base + 7] = 1.0; quad[base + 8] = 1.0
    quad[base + 9] = 1.0
    let bone = if xs[i] < 0: 0'u32 else: 1'u32
    quad[base + 10] = cast[float32](bone)
    quad[base + 11] = 0.0
    quad[base + 12] = 0.0
    quad[base + 13] = 0.0
    quad[base + 14] = 1.0
    quad[base + 15] = 0.0
    quad[base + 16] = 0.0
    quad[base + 17] = 0.0
  let indices = [0'u32, 1, 2, 0, 2, 3]
  let white = [1.0'f32, 1.0, 1.0, 1.0]

  var rest = newSeq[Mat4](32)
  for i in 0 ..< 32: rest[i] = identity()
  var posed = rest
  posed[1] = translation(0.4'f32, 0.0'f32, 0.0'f32)

  let paletteSize = uint64(rest.len * sizeof(Mat4))
  let restImage = materialImage(device, useSpirv, msSkinned, skinnedLayout(),
                                quad, indices, white,
                                addr rest[0], paletteSize)
  let posedImage = materialImage(device, useSpirv, msSkinned, skinnedLayout(),
                                 quad, indices, white,
                                 addr posed[0], paletteSize)
  let restRight = paintedMaxX(restImage)
  let posedRight = paintedMaxX(posedImage)
  doAssert restRight > 0 and posedRight > restRight + 2,
    "skinned bone did not move the mesh: rest " & $restRight & " posed " &
    $posedRight

# ---------------------------------------------------------------------------
# Run both backends
# ---------------------------------------------------------------------------

let display = XOpenDisplay(nil)
if display == nil:
  echo "t_scene3d: SKIP (no DISPLAY)"
  quit(0)

let screen = XDefaultScreen(display)
var configAttribs = [GLX_DRAWABLE_TYPE, GLX_PBUFFER_BIT,
                     GLX_RENDER_TYPE, GLX_RGBA_BIT,
                     GLX_PBUFFER_WIDTH, 64, GLX_PBUFFER_HEIGHT, 64, None]
var configCount: cint
let configs = cast[ptr UncheckedArray[pointer]](
  glXChooseFBConfig(display, screen, addr configAttribs[0], addr configCount))
doAssert configs != nil and configCount > 0, "no GLX fbconfig"
let config = configs[0]
var pbufferAttribs = [GLX_PBUFFER_WIDTH, 64, GLX_PBUFFER_HEIGHT, 64, None]
let pbuffer = glXCreatePbuffer(display, config, addr pbufferAttribs[0])
doAssert pbuffer != 0
let context = glXCreateNewContext(display, config, GLX_RGBA_TYPE, nil, 1)
doAssert context != nil, "no GLX context"
doAssert glXMakeCurrent(display, pbuffer, context) != 0

let glDevice = createOpenGLDevice(glLoader)
doAssert uint32(glDevice) != 0, "GL device creation failed"
let vkDevice = createVulkanCoreDevice()
if uint32(vkDevice) == 0:
  echo "t_scene3d: SKIP (no Vulkan device)"
  destroyDevice(glDevice)
  discard glXMakeCurrent(display, 0, nil)
  glXDestroyContext(display, context)
  glXDestroyPbuffer(display, pbuffer)
  discard XCloseDisplay(display)
  quit(0)

echo "t_scene3d: GL: ", deviceName(glDevice)
echo "t_scene3d: VK: ", deviceName(vkDevice)

let (cubeVertices, cubeIndices) = cubeMesh()
let frame = sceneFrame()
var oracle = rasterize3d(
  cubeVertices, cubeIndices, frame.mvp, frame.model,
  [frame.lightDir[0], frame.lightDir[1], frame.lightDir[2]],
  [frame.lightColor[0], frame.lightColor[1], frame.lightColor[2]],
  buildTexture(), TexSize, TexSize, Width, Height, clearColor)
oracle.dilateEdges(2)

let glPixels = renderScene(glDevice, useSpirv = false)
let glImage = toRefImage(glPixels)
doAssert geometryMatches(oracle, glImage, clearColor, 1),
  "OpenGL geometry differs from the 3D oracle"
let glDiff = interiorMaxDiff(oracle, glImage, clearColor, 8, oracle.edges)
echo "t_scene3d: OpenGL interior diff ", glDiff

# Wireframe is a GL pipeline state; the Vulkan backend has no line polygon
# mode enabled, so the check runs on GL only.
block wireframeCheck:
  let filled = paintedCount(renderScene(glDevice, useSpirv = false))
  let wire = paintedCount(renderScene(glDevice, useSpirv = false,
                                      wireframe = true))
  doAssert wire > 0, "wireframe painted nothing"
  doAssert wire < filled div 2,
    "wireframe painted " & $wire & " vs filled " & $filled
  echo "t_scene3d: wireframe ", wire, " px vs filled ", filled


let vkPixels = renderScene(vkDevice, useSpirv = true)
let vkImage = toRefImage(vkPixels)
doAssert geometryMatches(oracle, vkImage, clearColor, 1),
  "Vulkan geometry differs from the 3D oracle"
let vkDiff = interiorMaxDiff(oracle, vkImage, clearColor, 8, oracle.edges)
echo "t_scene3d: Vulkan interior diff ", vkDiff
doAssert glDiff == 0, "OpenGL interior colour differs: " & $glDiff
doAssert vkDiff == 0, "Vulkan interior colour differs: " & $vkDiff
echo "t_scene3d: OpenGL and Vulkan match the 3D oracle"

# Cross-backend: the two GPUs may differ at edges, never in the interior.
doAssert interiorMaxDiff(glImage, vkImage, clearColor, 8, oracle.edges) == 0,
  "OpenGL and Vulkan disagree in the interior"
echo "t_scene3d: OpenGL and Vulkan agree"

mrtCheck(glDevice, useSpirv = false)
mrtCheck(vkDevice, useSpirv = true)
echo "t_scene3d: MRT (3 colour targets + depth) readback OK"

materialChecks(glDevice, useSpirv = false)
materialChecks(vkDevice, useSpirv = true)
skinnedCheck(vkDevice, useSpirv = true)
skinnedCheck(glDevice, useSpirv = false)
echo "t_scene3d: material library (unlit/lambert/lambert+vc/skinned) OK"

spriteCheck(glDevice, useSpirv = false)
spriteCheck(vkDevice, useSpirv = true)
echo "t_scene3d: sprite material with set 1 texture OK"

# Regression: a depth-less pass whose pipeline disables the depth mask left
# glDepthMask(FALSE), so the next pass's depth clear was silently skipped and
# stale depth rejected every draw. The pass below samples a texture (a post
# process) into a single-sample target, then an MSAA pass must still match the
# oracle. Vulkan clears through the render-pass loadOp, so it is expected to be
# immune; the same sequence guards it anyway.
proc depthMaskRegression(device: Device, useSpirv: bool) =
  discard renderScene(device, useSpirv)
  let plainTarget = createRenderTarget(device, RenderTargetDesc(
    width: 32, height: 32, colorFormat: fmtR8G8B8A8Unorm,
    depthFormat: fmtUndefined, sampleCount: 1))
  doAssert uint32(plainTarget) != 0
  let plainColor = colorTexture(plainTarget)
  let blitVertex = createShader(device, ShaderDesc(stage: ssVertex,
    glslSource: (if useSpirv: "" else: BlitVertexGlsl),
    spirv: (if useSpirv: unsafeAddr BlitVertSpv[0] else: nil),
    spirvSize: (if useSpirv: BlitVertSpv.len * sizeof(uint32) else: 0)))
  let blitFragment = createShader(device, ShaderDesc(stage: ssFragment,
    glslSource: (if useSpirv: "" else: BlitFragmentGlsl),
    spirv: (if useSpirv: unsafeAddr BlitFragSpv[0] else: nil),
    spirvSize: (if useSpirv: BlitFragSpv.len * sizeof(uint32) else: 0)))
  doAssert uint32(blitVertex) != 0 and uint32(blitFragment) != 0
  let blitPipeline = createPipeline(device, PipelineDesc(
    vertexShader: blitVertex, fragmentShader: blitFragment,
    vertexLayout: VertexLayout(stride: 16, attributes: @[
      VertexAttribute(location: 0, format: fmtR32G32Float, offset: 0),
      VertexAttribute(location: 1, format: fmtR32G32Float, offset: 8)]),
    topology: tpTriangleList, cullMode: cmNone,
    frontFace: ffCounterClockwise, depthTest: false, depthWrite: false,
    depthCompare: coAlways, blendMode: bmOpaque,
    colorFormat: fmtR8G8B8A8Unorm, depthFormat: fmtUndefined,
    descriptorBindings: @[
      DescriptorBinding(binding: 0, `type`: dtTexture,
                        stages: ShaderStageFragment)]))
  doAssert uint32(blitPipeline) != 0
  var quad = [-1.0'f32, -1.0, 0.0, 0.0, 1.0, -1.0, 1.0, 0.0,
              1.0, 1.0, 1.0, 1.0,
              -1.0, -1.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0,
              -1.0, 1.0, 0.0, 1.0]
  let quadBuffer = createBuffer(device, BufferDesc(
    size: uint64(sizeof(quad)), usage: buVertex), addr quad[0])
  var white = [255'u8, 255, 255, 255, 255, 255, 255, 255,
               255, 255, 255, 255, 255, 255, 255, 255]
  let probeTexture = createTexture(device, TextureDesc(
    width: 2, height: 2, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
    minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
    sampleCount: 1), addr white[0])
  let probeList = createCommandList(device)
  cmdBegin(probeList)
  cmdBeginPass(probeList, RenderPassDesc(
    colorTarget: plainColor, colorLoadOp: loClear, colorStoreOp: soStore,
    depthLoadOp: loDontCare, depthStoreOp: soDontCare,
    clear: ClearValue(r: 0, g: 0, b: 0, a: 1)))
  cmdBindPipeline(probeList, blitPipeline)
  cmdBindVertexBuffer(probeList, quadBuffer)
  cmdBindTexture(probeList, 0, probeTexture)
  cmdDraw(probeList, 6)
  cmdEndPass(probeList)
  cmdEnd(probeList)

  let afterImage = toRefImage(renderScene(device, useSpirv))
  doAssert geometryMatches(oracle, afterImage, clearColor, 1),
    "MSAA geometry lost after a depth-less pass"
  doAssert interiorMaxDiff(oracle, afterImage, clearColor, 8,
                           oracle.edges) == 0,
    "MSAA colours lost after a depth-less pass"

depthMaskRegression(glDevice, useSpirv = false)
depthMaskRegression(vkDevice, useSpirv = true)
echo "t_scene3d: depth-mask regression (textured pass without depth -> MSAA) OK"

destroyDevice(vkDevice)
destroyDevice(glDevice)
discard glXMakeCurrent(display, 0, nil)
glXDestroyContext(display, context)
glXDestroyPbuffer(display, pbuffer)
discard XCloseDisplay(display)
echo "t_scene3d: 3D scene checks OK"
