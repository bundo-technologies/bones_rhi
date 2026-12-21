## 3D scene gate: a lit, textured, depth-tested, 4x MSAA cube rendered by the
## OpenGL core backend (GLX under Xvfb) and by the Vulkan core backend
## (headless), both compared against the software oracle in ref_raster3d.
##
## The two backends run the same GLSL program: GL compiles the source, Vulkan
## consumes the SPIR-V compiled from it (tests/scene3d_shaders.nim).
##
## Skips with exit 0 when there is no DISPLAY (the GL half needs one) or no
## Vulkan device.

import std/[math, os]

import rhi_core
import rhi_gl
import rhi_vk
import rhi_scene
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

proc renderScene(device: Device, useSpirv: bool): seq[uint8] =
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
    depthFormat: fmtD24UnormS8UInt, sampleCount: 4,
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

destroyDevice(vkDevice)
destroyDevice(glDevice)
discard glXMakeCurrent(display, 0, nil)
glXDestroyContext(display, context)
glXDestroyPbuffer(display, pbuffer)
discard XCloseDisplay(display)
echo "t_scene3d: 3D scene checks OK"
