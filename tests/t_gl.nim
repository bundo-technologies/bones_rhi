## Host checks for the OpenGL core backend (src/rhi_gl.nim).
##
## Creates a real GLX context inside whatever X server is running (use
## `xvfb-run -a` on a headless machine), loads GL through glXGetProcAddress
## exactly like a host would, and exercises the contract: buffers, a texture
## upload, an MSAA render target with resolve, an indexed draw and readback.
##
## Skipped with exit 0 when there is no DISPLAY.

import std/os

import rhi_core
import rhi_gl

{.passL: "-lX11 -lGL".}

type
  Display {.importc: "Display", header: "<X11/Xlib.h>",
            incompleteStruct.} = object
  XVisualInfo {.importc: "XVisualInfo", header: "<X11/Xlib.h>",
               bycopy.} = object
    visual: pointer
    visualid: culong
    screen: cint
    depth: cint
    clazz: cint
    redMask, greenMask, blueMask: culong
    colormapSize: cint
    bitsPerRgb: cint

proc XOpenDisplay(name: cstring): ptr Display
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XDefaultScreen(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XRootWindow(d: ptr Display, screen: cint): culong
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XCreateWindow(d: ptr Display, parent: culong, x, y: cint, width,
                   height: cuint, borderWidth: cuint, depth: cint,
                   clazz: cuint, visual: pointer, valuemask: culong,
                   attributes: pointer): culong
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XMapWindow(d: ptr Display, w: culong): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XFlush(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XDestroyWindow(d: ptr Display, w: culong): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XCloseDisplay(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}

proc glXChooseFBConfig(dpy: ptr Display, screen: cint,
                       attribList: ptr cint,
                       count: ptr cint): pointer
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
  GLX_RGBA = 4.cint
  GLX_DOUBLEBUFFER = 5.cint
  GLX_RED_SIZE = 8.cint
  GLX_GREEN_SIZE = 9.cint
  GLX_BLUE_SIZE = 10.cint
  GLX_DEPTH_SIZE = 12.cint
  GLX_DRAWABLE_TYPE = 0x8010.cint
  GLX_RENDER_TYPE = 0x8011.cint
  GLX_PBUFFER_BIT = 4.cint
  GLX_RGBA_BIT = 1.cint
  GLX_RGBA_TYPE = 0x8014.cint
  GLX_PBUFFER_WIDTH = 0x8041.cint
  GLX_PBUFFER_HEIGHT = 0x8040.cint
  None = 0.cint

proc loader(user: pointer, name: cstring): pointer {.cdecl.} =
  glXGetProcAddressARB(name)

# Core GL entry points for the release regression (the library does not link
# GL; the test does).
proc glIsBuffer(buffer: uint32): uint8 {.importc, cdecl.}
proc glIsTexture(texture: uint32): uint8 {.importc, cdecl.}

let display = XOpenDisplay(nil)
if display == nil:
  echo "t_gl: SKIP (no DISPLAY)"
  quit(0)

let screen = XDefaultScreen(display)
var configAttribs = [GLX_DRAWABLE_TYPE, GLX_PBUFFER_BIT,
                     GLX_RENDER_TYPE, GLX_RGBA_BIT,
                     GLX_RED_SIZE, 8, GLX_GREEN_SIZE, 8, GLX_BLUE_SIZE, 8,
                     GLX_DEPTH_SIZE, 24, None]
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

let device = createOpenGLDevice(loader)
doAssert uint32(device) != 0, "GL device creation failed"
doAssert backend(device) == beOpenGL
doAssert maxTextureSize(device) > 0
echo "t_gl: device: ", deviceName(device), " (", apiVersion(device), ")"

# --- buffers ---------------------------------------------------------------
type Vertex = object
  pos: array[2, float32]
  color: array[3, float32]

var vertices = [
  Vertex(pos: [-1.0'f32, -1.0'f32], color: [1.0'f32, 0.0'f32, 0.0'f32]),
  Vertex(pos: [3.0'f32, -1.0'f32], color: [0.0'f32, 1.0'f32, 0.0'f32]),
  Vertex(pos: [-1.0'f32, 3.0'f32], color: [0.0'f32, 0.0'f32, 1.0'f32])]
var indices = [0'u32, 1, 2]

let vertexBuffer = createBuffer(device, BufferDesc(
  size: uint64(sizeof(vertices)), usage: buVertex), addr vertices[0])
doAssert uint32(vertexBuffer) != 0
doAssert bufferSize(vertexBuffer) == uint64(sizeof(vertices))
let indexBuffer = createBuffer(device, BufferDesc(
  size: uint64(sizeof(indices)), usage: buIndex), addr indices[0])
doAssert uint32(indexBuffer) != 0

var updated = Vertex(pos: [0.0'f32, 0.0'f32], color: [1.0'f32, 1.0'f32, 0.0'f32])
updateBuffer(device, vertexBuffer, addr updated, uint64(sizeof(updated)), 0)

# --- texture upload + readback --------------------------------------------
var texels = [0xFF0000FF'u32, 0xFF00FF00'u32, 0xFFFF0000'u32, 0xFFFFFFFF'u32]
let texture = createTexture(device, TextureDesc(
  width: 2, height: 2, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
  minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
  sampleCount: 1), addr texels[0])
doAssert uint32(texture) != 0
var readbackTex: array[16, uint8]
doAssert readTexture(device, texture, addr readbackTex[0], readbackTex.len)
# 0xFF0000FF is A=FF R=00 G=00 B=FF -> RGBA bytes FF are B,G,R,A = FF 00 00 FF.
doAssert (readbackTex[0], readbackTex[1], readbackTex[2], readbackTex[3]) ==
  (0xFF'u8, 0x00'u8, 0x00'u8, 0xFF'u8)

# --- shaders + pipeline ---------------------------------------------------
let vertexShader = createShader(device, ShaderDesc(
  stage: ssVertex,
  glslSource: """#version 330 core
layout(location = 0) in vec2 aPos;
layout(location = 1) in vec3 aColor;
out vec3 vColor;
void main() { vColor = aColor; gl_Position = vec4(aPos, 0.0, 1.0); }
"""))
doAssert uint32(vertexShader) != 0
let fragmentShader = createShader(device, ShaderDesc(
  stage: ssFragment,
  glslSource: """#version 330 core
in vec3 vColor;
out vec4 outColor;
void main() { outColor = vec4(1.0, 0.5, 0.25, 1.0); }
"""))
doAssert uint32(fragmentShader) != 0

let pipeline = createPipeline(device, PipelineDesc(
  vertexShader: vertexShader, fragmentShader: fragmentShader,
  vertexLayout: VertexLayout(stride: uint32(sizeof(Vertex)), attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32Float,
                    offset: uint32(offsetOf(Vertex, pos))),
    VertexAttribute(location: 1, format: fmtR32G32B32Float,
                    offset: uint32(offsetOf(Vertex, color)))]),
  topology: tpTriangleList, cullMode: cmNone,
  frontFace: ffCounterClockwise, depthTest: false, depthWrite: false,
  depthCompare: coLess, blendMode: bmOpaque, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtUndefined))
doAssert uint32(pipeline) != 0

# --- MSAA render target, resolve, indexed draw, readback -------------------
const Size = 16
let target = createRenderTarget(device, RenderTargetDesc(
  width: Size, height: Size, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtUndefined, sampleCount: 4))
doAssert uint32(target) != 0
doAssert renderTargetDesc(target).sampleCount == 4
let colorHandle = colorTexture(target)
let resolveHandle = resolveTexture(target)
doAssert uint32(resolveHandle) != 0

let list = createCommandList(device)
doAssert uint32(list) != 0
cmdBegin(list)
cmdBeginPass(list, RenderPassDesc(
  colorTarget: colorHandle, colorLoadOp: loClear, colorStoreOp: soStore,
  depthLoadOp: loDontCare, depthStoreOp: soDontCare,
  clear: ClearValue(r: 0, g: 0, b: 0, a: 1)))
cmdBindPipeline(list, pipeline)
cmdBindVertexBuffer(list, vertexBuffer)
cmdBindIndexBuffer(list, indexBuffer)
cmdDrawIndexed(list, 3)
cmdEndPass(list)
cmdEnd(list)
submit(device, list)
doAssert resolve(target)

var pixels: array[Size * Size * 4, uint8]
doAssert readTexture(device, resolveHandle, addr pixels[0], pixels.len)
let center = ((Size div 2) * Size + Size div 2) * 4
# The fragment shader writes (1.0, 0.5, 0.25): 255, 128, 64.
doAssert abs(int(pixels[center]) - 255) <= 1, "R=" & $pixels[center]
doAssert abs(int(pixels[center + 1]) - 128) <= 1, "G=" & $pixels[center + 1]
doAssert abs(int(pixels[center + 2]) - 64) <= 1, "B=" & $pixels[center + 2]
doAssert pixels[center + 3] == 255
# A corner is outside the full-screen triangle: still the clear colour.
doAssert (pixels[0], pixels[1], pixels[2]) == (0'u8, 0'u8, 0'u8)

# Single-sampled target: Resolve is a no-op and returns true.
let plain = createRenderTarget(device, RenderTargetDesc(
  width: 4, height: 4, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtD24UnormS8UInt, sampleCount: 1))
doAssert uint32(plain) != 0
doAssert renderTargetDesc(plain).sampleCount == 1
doAssert resolve(plain)
doAssert uint32(depthTexture(plain)) != 0

# --- resource release: N create/destroy cycles must be balanced -------------
block resourceRelease:
  let liveBefore = glLiveObjectCount()
  for i in 0 ..< 8:
    let b = createBuffer(device, BufferDesc(size: 64, usage: buVertex))
    doAssert uint32(b) != 0
    let nativeBuffer = bufferNative(b)
    doAssert nativeBuffer != 0
    doAssert glIsBuffer(uint32(nativeBuffer)) != 0
    destroyBuffer(b)
    doAssert glIsBuffer(uint32(nativeBuffer)) == 0

    let tex = createTexture(device, TextureDesc(
      width: 4, height: 4, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
      sampleCount: 1))
    doAssert uint32(tex) != 0
    let nativeTexture = textureNative(tex)
    doAssert glIsTexture(uint32(nativeTexture)) != 0
    destroyTexture(tex)
    doAssert glIsTexture(uint32(nativeTexture)) == 0

    let rt = createRenderTarget(device, RenderTargetDesc(
      width: 8, height: 8, colorFormat: fmtR8G8B8A8Unorm,
      depthFormat: fmtD24UnormS8UInt, sampleCount: 1))
    doAssert uint32(rt) != 0
    let color = colorTexture(rt)
    let depth = depthTexture(rt)
    doAssert uint32(color) != 0 and uint32(depth) != 0
    # Repeated queries reuse the registered handle instead of growing the
    # texture table.
    doAssert uint32(colorTexture(rt)) == uint32(color)
    doAssert uint32(depthTexture(rt)) == uint32(depth)
    let nativeColor = textureNative(color)
    doAssert glIsTexture(uint32(nativeColor)) != 0
    destroyRenderTarget(rt)
    doAssert glIsTexture(uint32(nativeColor)) == 0
  doAssert glLiveObjectCount() == liveBefore,
    "GL objects leaked: " & $liveBefore & " before, " &
    $glLiveObjectCount() & " after"

waitIdle(device)
destroyCommandList(list)
destroyRenderTarget(target)
destroyRenderTarget(plain)
destroyPipeline(pipeline)
destroyShader(vertexShader)
destroyShader(fragmentShader)
destroyTexture(texture)
destroyBuffer(vertexBuffer)
destroyBuffer(indexBuffer)
destroyDevice(device)

discard glXMakeCurrent(display, 0, nil)
glXDestroyContext(display, context)
glXDestroyPbuffer(display, pbuffer)
discard XCloseDisplay(display)
echo "t_gl: OpenGL core backend checks OK"
