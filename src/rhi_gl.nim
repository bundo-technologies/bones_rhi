## OpenGL backend for the core layer (ported from bones-engine's
## graphics/rhi/rhi_opengl.cpp).
##
## No GL function is linked: the host hands a getProcAddress callback to
## `createOpenGLDevice` and every entry point is loaded through it, so the
## library itself has no OpenGL dependency. The host must have made a GL
## context current before the call.
##
## This is a single-device backend, like the 2D backends in this repository:
## the loaded function table is process-global.

import rhi_core

type
  GlLoader* = proc(user: pointer, name: cstring): pointer {.cdecl.}

const
  GL_ARRAY_BUFFER = 0x8892'u32
  GL_ELEMENT_ARRAY_BUFFER = 0x8893'u32
  GL_UNIFORM_BUFFER = 0x8A11'u32
  GL_STATIC_DRAW = 0x88E4'u32
  GL_DYNAMIC_DRAW = 0x88E8'u32
  GL_TEXTURE_2D = 0x0DE1'u32
  GL_TEXTURE_2D_MULTISAMPLE = 0x9100'u32
  GL_R8 = 0x8229'u32
  GL_RGBA8 = 0x8058'u32
  GL_SRGB8_ALPHA8 = 0x8C43'u32
  GL_R32F = 0x822E'u32
  GL_DEPTH24_STENCIL8 = 0x88F0'u32
  GL_DEPTH_COMPONENT32F = 0x8CAC'u32
  GL_RED = 0x1903'u32
  GL_RGBA = 0x1908'u32
  GL_BGRA = 0x80E1'u32
  GL_SCISSOR_TEST = 0x0C11'u32
  GL_DEPTH_STENCIL = 0x84F9'u32
  GL_DEPTH_COMPONENT = 0x1902'u32
  GL_UNSIGNED_BYTE = 0x1401'u32
  GL_UNSIGNED_INT = 0x1405'u32
  GL_RGBA32UI = 0x8D70'u32
  GL_R32UI = 0x8236'u32
  GL_RED_INTEGER = 0x8D94'u32
  GL_RGBA_INTEGER = 0x8D99'u32
  GL_FLOAT = 0x1406'u32
  GL_UNSIGNED_INT_24_8 = 0x84FA'u32
  GL_TEXTURE_MIN_FILTER = 0x2801'u32
  GL_TEXTURE_MAG_FILTER = 0x2800'u32
  GL_TEXTURE_WRAP_S = 0x2802'u32
  GL_TEXTURE_WRAP_T = 0x2803'u32
  GL_NEAREST = 0x2600'u32
  GL_LINEAR = 0x2601'u32
  GL_REPEAT = 0x2901'u32
  GL_CLAMP_TO_EDGE = 0x812F'u32
  GL_FRAMEBUFFER = 0x8D40'u32
  GL_READ_FRAMEBUFFER = 0x8CA8'u32
  GL_DRAW_FRAMEBUFFER = 0x8CA9'u32
  GL_READ_FRAMEBUFFER_BINDING = 0x8CAA'u32
  GL_DRAW_FRAMEBUFFER_BINDING = 0x8CA6'u32
  GL_COLOR_ATTACHMENT0 = 0x8CE0'u32
  GL_COLOR_ATTACHMENT1 = 0x8CE1'u32
  GL_COLOR_ATTACHMENT2 = 0x8CE2'u32
  GL_COLOR_ATTACHMENT3 = 0x8CE3'u32
  GL_FRONT_AND_BACK = 0x0408'u32
  GL_LINE = 0x1B01'u32
  GL_FILL = 0x1B02'u32
  GL_DEPTH_STENCIL_ATTACHMENT = 0x821A'u32
  GL_DEPTH_ATTACHMENT = 0x8D00'u32
  GL_FRAMEBUFFER_COMPLETE = 0x8CD5'u32
  GL_COLOR_BUFFER_BIT = 0x4000'u32
  GL_DEPTH_BUFFER_BIT = 0x0100'u32
  GL_STENCIL_BUFFER_BIT = 0x0400'u32
  GL_VERTEX_SHADER = 0x8B31'u32
  GL_FRAGMENT_SHADER = 0x8B30'u32
  GL_COMPUTE_SHADER = 0x91B9'u32
  GL_COMPILE_STATUS = 0x8B81'u32
  GL_LINK_STATUS = 0x8B82'u32
  GL_TRIANGLES = 0x0004'u32
  GL_LINES = 0x0001'u32
  GL_POINTS = 0x0000'u32
  GL_DEPTH_TEST = 0x0B71'u32
  GL_CULL_FACE = 0x0B44'u32
  GL_BLEND = 0x0BE2'u32
  GL_FRONT = 0x0404'u32
  GL_BACK = 0x0405'u32
  GL_CW = 0x0900'u32
  GL_CCW = 0x0901'u32
  GL_SRC_ALPHA = 0x0302'u32
  GL_ONE_MINUS_SRC_ALPHA = 0x0303'u32
  GL_NEVER = 0x0200'u32
  GL_LESS = 0x0201'u32
  GL_EQUAL = 0x0202'u32
  GL_LEQUAL = 0x0203'u32
  GL_GREATER = 0x0204'u32
  GL_GEQUAL = 0x0205'u32
  GL_ALWAYS = 0x0207'u32
  GL_TEXTURE0 = 0x84C0'u32
  GL_MAX_SAMPLES = 0x8D57'u32
  GL_MAX_TEXTURE_SIZE = 0x0D33'u32
  GL_RENDERER = 0x1F01'u32
  GL_VERSION = 0x1F02'u32
  GL_PACK_ALIGNMENT = 0x0D05'u32

type
  GlApi = object
    getString: proc(name: uint32): cstring {.cdecl.}
    getIntegerv: proc(pname: uint32, data: ptr int32) {.cdecl.}
    genBuffers: proc(n: int32, buffers: ptr uint32) {.cdecl.}
    bindBuffer: proc(target: uint32, buffer: uint32) {.cdecl.}
    bufferData: proc(target: uint32, size: int, data: pointer, usage: uint32) {.cdecl.}
    bufferSubData: proc(target: uint32, offset: int, size: int, data: pointer) {.cdecl.}
    deleteBuffers: proc(n: int32, buffers: ptr uint32) {.cdecl.}
    genTextures: proc(n: int32, textures: ptr uint32) {.cdecl.}
    bindTexture: proc(target: uint32, texture: uint32) {.cdecl.}
    texImage2D: proc(target: uint32, level: int32, internalFormat: int32,
                    width: int32, height: int32, border: int32, format: uint32,
                    typ: uint32, pixels: pointer) {.cdecl.}
    texImage2DMultisample: proc(target: uint32, samples: int32,
                               internalFormat: int32, width: int32,
                               height: int32,
                               fixedsamplelocations: uint8) {.cdecl.}
    texParameteri: proc(target: uint32, pname: uint32, param: int32) {.cdecl.}
    deleteTextures: proc(n: int32, textures: ptr uint32) {.cdecl.}
    genFramebuffers: proc(n: int32, framebuffers: ptr uint32) {.cdecl.}
    bindFramebuffer: proc(target: uint32, framebuffer: uint32) {.cdecl.}
    drawBuffers: proc(n: int32, buffers: ptr uint32) {.cdecl.}
    polygonMode: proc(face: uint32, mode: uint32) {.cdecl.}
    framebufferTexture2D: proc(target: uint32, attachment: uint32,
                              textarget: uint32, texture: uint32,
                              level: int32) {.cdecl.}
    checkFramebufferStatus: proc(target: uint32): uint32 {.cdecl.}
    deleteFramebuffers: proc(n: int32, framebuffers: ptr uint32) {.cdecl.}
    blitFramebuffer: proc(srcX0, srcY0, srcX1, srcY1, dstX0, dstY0, dstX1,
                         dstY1: int32, mask: uint32, filter: uint32) {.cdecl.}
    createShader: proc(typ: uint32): uint32 {.cdecl.}
    shaderSource: proc(shader: uint32, count: int32, string: ptr cstring,
                       length: ptr int32) {.cdecl.}
    compileShader: proc(shader: uint32) {.cdecl.}
    getShaderiv: proc(shader: uint32, pname: uint32, params: ptr int32) {.cdecl.}
    deleteShader: proc(shader: uint32) {.cdecl.}
    createProgram: proc(): uint32 {.cdecl.}
    attachShader: proc(program: uint32, shader: uint32) {.cdecl.}
    linkProgram: proc(program: uint32) {.cdecl.}
    getProgramiv: proc(program: uint32, pname: uint32, params: ptr int32) {.cdecl.}
    deleteProgram: proc(program: uint32) {.cdecl.}
    useProgram: proc(program: uint32) {.cdecl.}
    genVertexArrays: proc(n: int32, arrays: ptr uint32) {.cdecl.}
    bindVertexArray: proc(array: uint32) {.cdecl.}
    deleteVertexArrays: proc(n: int32, arrays: ptr uint32) {.cdecl.}
    enableVertexAttribArray: proc(index: uint32) {.cdecl.}
    disableVertexAttribArray: proc(index: uint32) {.cdecl.}
    vertexAttribIPointer: proc(index: uint32, size: int32, typ: uint32, stride: int32, pointer: pointer) {.cdecl.}
    scissor: proc(x, y, width, height: int32) {.cdecl.}
    vertexAttribPointer: proc(index: uint32, size: int32, typ: uint32,
                              normalized: uint8, stride: int32,
                              pointer: pointer) {.cdecl.}
    viewport: proc(x, y, width, height: int32) {.cdecl.}
    depthRange: proc(nearVal, farVal: float64) {.cdecl.}
    depthFunc: proc(cmp: uint32) {.cdecl.}
    depthMask: proc(flag: uint8) {.cdecl.}
    colorMask: proc(red, green, blue, alpha: uint8) {.cdecl.}
    enable: proc(cap: uint32) {.cdecl.}
    disable: proc(cap: uint32) {.cdecl.}
    cullFace: proc(mode: uint32) {.cdecl.}
    frontFace: proc(mode: uint32) {.cdecl.}
    blendFunc: proc(sfactor: uint32, dfactor: uint32) {.cdecl.}
    clear: proc(mask: uint32) {.cdecl.}
    clearColor: proc(red, green, blue, alpha: float32) {.cdecl.}
    clearDepth: proc(depth: float64) {.cdecl.}
    clearStencil: proc(s: int32) {.cdecl.}
    drawArrays: proc(mode: uint32, first: int32, count: int32) {.cdecl.}
    drawElements: proc(mode: uint32, count: int32, typ: uint32,
                       indices: pointer) {.cdecl.}
    finish: proc() {.cdecl.}
    readPixels: proc(x, y, width, height: int32, format: uint32, typ: uint32,
                     pixels: pointer) {.cdecl.}
    pixelStorei: proc(pname: uint32, param: int32) {.cdecl.}
    activeTexture: proc(texture: uint32) {.cdecl.}
    bindBufferRange: proc(target: uint32, index: uint32, buffer: uint32,
                          offset: int, size: int) {.cdecl.}
    bindBufferBase: proc(target: uint32, index: uint32, buffer: uint32) {.cdecl.}

var gGl: GlApi
## Counts persistent GL objects (buffers, textures, framebuffers, shaders,
## programs, VAOs) so the release regression can assert a balanced lifecycle.
var gLiveObjects = 0

proc glLiveObjectCount*(): int = gLiveObjects

proc loaderMissing(name: string) =
  stderr.writeLine("[bones_rhi/gl] missing GL entry point: " & name)

proc loadGl(loader: GlLoader, user: pointer): bool =
  template lp(field: untyped, glName: string) =
    gGl.field = cast[typeof(gGl.field)](loader(user, cstring(glName)))
    if gGl.field == nil:
      loaderMissing(glName)
      result = false
  result = true
  lp(getString, "glGetString")
  lp(getIntegerv, "glGetIntegerv")
  lp(genBuffers, "glGenBuffers")
  lp(bindBuffer, "glBindBuffer")
  lp(bufferData, "glBufferData")
  lp(bufferSubData, "glBufferSubData")
  lp(deleteBuffers, "glDeleteBuffers")
  lp(genTextures, "glGenTextures")
  lp(bindTexture, "glBindTexture")
  lp(texImage2D, "glTexImage2D")
  lp(texImage2DMultisample, "glTexImage2DMultisample")
  lp(texParameteri, "glTexParameteri")
  lp(deleteTextures, "glDeleteTextures")
  lp(genFramebuffers, "glGenFramebuffers")
  lp(bindFramebuffer, "glBindFramebuffer")
  lp(drawBuffers, "glDrawBuffers")
  lp(polygonMode, "glPolygonMode")
  lp(framebufferTexture2D, "glFramebufferTexture2D")
  lp(checkFramebufferStatus, "glCheckFramebufferStatus")
  lp(deleteFramebuffers, "glDeleteFramebuffers")
  lp(blitFramebuffer, "glBlitFramebuffer")
  lp(createShader, "glCreateShader")
  lp(shaderSource, "glShaderSource")
  lp(compileShader, "glCompileShader")
  lp(getShaderiv, "glGetShaderiv")
  lp(deleteShader, "glDeleteShader")
  lp(createProgram, "glCreateProgram")
  lp(attachShader, "glAttachShader")
  lp(linkProgram, "glLinkProgram")
  lp(getProgramiv, "glGetProgramiv")
  lp(deleteProgram, "glDeleteProgram")
  lp(useProgram, "glUseProgram")
  lp(genVertexArrays, "glGenVertexArrays")
  lp(bindVertexArray, "glBindVertexArray")
  lp(deleteVertexArrays, "glDeleteVertexArrays")
  lp(enableVertexAttribArray, "glEnableVertexAttribArray")
  lp(disableVertexAttribArray, "glDisableVertexAttribArray")
  lp(vertexAttribIPointer, "glVertexAttribIPointer")
  lp(scissor, "glScissor")
  lp(vertexAttribPointer, "glVertexAttribPointer")
  lp(viewport, "glViewport")
  lp(depthRange, "glDepthRange")
  lp(depthFunc, "glDepthFunc")
  lp(depthMask, "glDepthMask")
  lp(colorMask, "glColorMask")
  lp(enable, "glEnable")
  lp(disable, "glDisable")
  lp(cullFace, "glCullFace")
  lp(frontFace, "glFrontFace")
  lp(blendFunc, "glBlendFunc")
  lp(clear, "glClear")
  lp(clearColor, "glClearColor")
  lp(clearDepth, "glClearDepth")
  lp(clearStencil, "glClearStencil")
  lp(drawArrays, "glDrawArrays")
  lp(drawElements, "glDrawElements")
  lp(finish, "glFinish")
  lp(readPixels, "glReadPixels")
  lp(pixelStorei, "glPixelStorei")
  lp(activeTexture, "glActiveTexture")
  lp(bindBufferRange, "glBindBufferRange")
  lp(bindBufferBase, "glBindBufferBase")

# ---------------------------------------------------------------------------
# GL resources
# ---------------------------------------------------------------------------

type
  GlDevice = ref object of CoreDevice

  GlBuffer = ref object of CoreBuffer
    id: uint32
    target: uint32
    usage: BufferUsage

  GlTexture = ref object of CoreTexture
    id: uint32
    samples: int

  GlRenderTarget = ref object of CoreRenderTarget
    color, depth, resolve: GlTexture
    framebuffer, resolveFramebuffer: uint32

  GlShader = ref object of CoreShader
    id: uint32

  GlPipeline = ref object of CorePipeline
    program: uint32
    desc: PipelineDesc

  GlCommandList = ref object of CoreCommandList
    vao: uint32
    passHeight: int
    passFramebuffer: uint32
    pipeline: GlPipeline
    vertexBuffer: GlBuffer
    inPass: bool

proc glTextureFormat(format: Format, internalFormat, dataFormat,
                     dataType: var uint32): bool =
  case format
  of fmtR8Unorm:
    internalFormat = GL_R8; dataFormat = GL_RED; dataType = GL_UNSIGNED_BYTE
    true
  of fmtR8G8B8A8Unorm:
    internalFormat = GL_RGBA8; dataFormat = GL_RGBA; dataType = GL_UNSIGNED_BYTE
    true
  of fmtR8G8B8A8Srgb:
    internalFormat = GL_SRGB8_ALPHA8; dataFormat = GL_RGBA
    dataType = GL_UNSIGNED_BYTE
    true
  of fmtB8G8R8A8Unorm:
    internalFormat = GL_RGBA8; dataFormat = GL_BGRA; dataType = GL_UNSIGNED_BYTE
    true
  of fmtR32UInt:
    internalFormat = GL_R32UI; dataFormat = GL_RED_INTEGER
    dataType = GL_UNSIGNED_INT
    true
  of fmtR32Float:
    internalFormat = GL_R32F; dataFormat = GL_RED; dataType = GL_FLOAT
    true
  of fmtD24UnormS8UInt:
    internalFormat = GL_DEPTH24_STENCIL8; dataFormat = GL_DEPTH_STENCIL
    dataType = GL_UNSIGNED_INT_24_8
    true
  of fmtD32Float:
    internalFormat = GL_DEPTH_COMPONENT32F; dataFormat = GL_DEPTH_COMPONENT
    dataType = GL_FLOAT
    true
  else:
    false

proc attributeFormat(format: Format, components: var int32, typ: var uint32,
                     normalized: var uint8): bool =
  normalized = 0
  typ = GL_FLOAT
  case format
  of fmtR32Float: components = 1; true
  of fmtR32G32Float: components = 2; true
  of fmtR32G32B32Float: components = 3; true
  of fmtR32G32B32A32Float: components = 4; true
  of fmtR32G32B32A32UInt:
    components = 4; typ = GL_UNSIGNED_INT; true
  of fmtR32UInt:
    components = 1; typ = GL_UNSIGNED_INT; true
  else: false

proc clampSampleCount(requested: uint32): uint32 =
  ## Largest power of two not above the driver limit (8 max), 1 minimum.
  if requested <= 1: return 1
  var maxSamples: int32
  gGl.getIntegerv(GL_MAX_SAMPLES, addr maxSamples)
  var supported = 1'u32
  let limit = max(1'i32, maxSamples)
  while supported < 8 and supported * 2 <= uint32(limit):
    supported *= 2
  min(requested, supported)

proc toGlTopology(topology: Topology): uint32 =
  case topology
  of tpLineList: GL_LINES
  of tpPointList: GL_POINTS
  else: GL_TRIANGLES

proc toGlCompare(op: CompareOp): uint32 =
  case op
  of coNever: GL_NEVER
  of coEqual: GL_EQUAL
  of coLessEqual: GL_LEQUAL
  of coGreater: GL_GREATER
  of coGreaterEqual: GL_GEQUAL
  of coAlways: GL_ALWAYS
  else: GL_LESS

proc toGlStage(stage: ShaderStage): uint32 =
  case stage
  of ssVertex: GL_VERTEX_SHADER
  of ssFragment: GL_FRAGMENT_SHADER
  of ssCompute: GL_COMPUTE_SHADER

proc destroyGlTexture(t: GlTexture) =
  if t != nil and t.id != 0:
    var id = t.id
    gGl.deleteTextures(1, addr id)
    t.id = 0
    dec gLiveObjects

method releaseBuffer*(b: GlBuffer) =
  if b != nil and b.id != 0:
    var id = b.id
    gGl.deleteBuffers(1, addr id)
    b.id = 0
    dec gLiveObjects

method releaseTexture*(t: GlTexture) =
  destroyGlTexture(t)

method releaseShader*(s: GlShader) =
  if s != nil and s.id != 0:
    gGl.deleteShader(s.id)
    s.id = 0
    dec gLiveObjects

method releasePipeline*(p: GlPipeline) =
  if p != nil and p.program != 0:
    gGl.deleteProgram(p.program)
    p.program = 0
    dec gLiveObjects

method releaseRenderTarget*(t: GlRenderTarget) =
  if t == nil:
    return
  if t.framebuffer != 0:
    gGl.deleteFramebuffers(1, addr t.framebuffer)
    t.framebuffer = 0
    dec gLiveObjects
  if t.resolveFramebuffer != 0:
    gGl.deleteFramebuffers(1, addr t.resolveFramebuffer)
    t.resolveFramebuffer = 0
    dec gLiveObjects

method releaseCommandList*(cl: GlCommandList) =
  if cl == nil:
    return
  if cl.vao != 0:
    gGl.deleteVertexArrays(1, addr cl.vao)
    cl.vao = 0
    dec gLiveObjects
  if cl.passFramebuffer != 0:
    gGl.deleteFramebuffers(1, addr cl.passFramebuffer)
    cl.passFramebuffer = 0
    dec gLiveObjects

# ---------------------------------------------------------------------------
# Device
# ---------------------------------------------------------------------------

method backendName*(d: GlDevice): string =
  let renderer = gGl.getString(GL_RENDERER)
  if renderer != nil: "OpenGL: " & $renderer else: "OpenGL"

method apiVersionStr*(d: GlDevice): string =
  let version = gGl.getString(GL_VERSION)
  if version != nil: $version else: ""

method maxTexSize*(d: GlDevice): int =
  var value: int32
  gGl.getIntegerv(GL_MAX_TEXTURE_SIZE, addr value)
  int(value)

method waitIdle*(d: GlDevice) =
  gGl.finish()

method createBuffer*(d: GlDevice, desc: BufferDesc,
                     initialData: pointer): CoreBuffer =
  if desc.size == 0: return nil
  var id: uint32
  gGl.genBuffers(1, addr id)
  if id == 0: return nil
  inc gLiveObjects
  let target = case desc.usage
    of buIndex: GL_ELEMENT_ARRAY_BUFFER
    of buUniform: GL_UNIFORM_BUFFER
    else: GL_ARRAY_BUFFER
  gGl.bindBuffer(target, id)
  gGl.bufferData(target, int(desc.size), initialData,
                 if desc.usage == buUniform: GL_DYNAMIC_DRAW else: GL_STATIC_DRAW)
  gGl.bindBuffer(target, 0)
  GlBuffer(size: desc.size, id: id, target: target, usage: desc.usage)

method updateBuffer*(d: GlDevice, b: CoreBuffer, data: pointer,
                     size, offset: uint64) =
  let buffer = GlBuffer(b)
  if buffer == nil or buffer.id == 0 or data == nil or size == 0 or
     offset + size > buffer.size:
    return
  gGl.bindBuffer(buffer.target, buffer.id)
  gGl.bufferSubData(buffer.target, int(offset), int(size), data)
  gGl.bindBuffer(buffer.target, 0)

method createTexture*(d: GlDevice, desc: TextureDesc,
                      initialData: pointer): CoreTexture =
  var internalFormat, dataFormat, dataType: uint32
  if desc.width == 0 or desc.height == 0 or
     not glTextureFormat(desc.format, internalFormat, dataFormat, dataType):
    return nil
  let samples = clampSampleCount(desc.sampleCount)
  if samples > 1 and initialData != nil:
    return nil
  var id: uint32
  gGl.genTextures(1, addr id)
  if id == 0: return nil
  inc gLiveObjects
  let target = if samples > 1: GL_TEXTURE_2D_MULTISAMPLE else: GL_TEXTURE_2D
  gGl.bindTexture(target, id)
  if samples > 1:
    gGl.texImage2DMultisample(target, int32(samples), int32(internalFormat),
                             int32(desc.width), int32(desc.height), 1)
  else:
    gGl.texImage2D(target, 0, int32(internalFormat), int32(desc.width),
                  int32(desc.height), 0, dataFormat, dataType, initialData)
    gGl.texParameteri(target, GL_TEXTURE_MIN_FILTER,
                      if desc.minFilter == fNearest: int32(GL_NEAREST)
                      else: int32(GL_LINEAR))
    gGl.texParameteri(target, GL_TEXTURE_MAG_FILTER,
                      if desc.magFilter == fNearest: int32(GL_NEAREST)
                      else: int32(GL_LINEAR))
    let wrap = if desc.wrap == wmRepeat: int32(GL_REPEAT)
               else: int32(GL_CLAMP_TO_EDGE)
    gGl.texParameteri(target, GL_TEXTURE_WRAP_S, wrap)
    gGl.texParameteri(target, GL_TEXTURE_WRAP_T, wrap)
  gGl.bindTexture(target, 0)
  var d2 = desc
  d2.sampleCount = samples
  result = GlTexture(id: id, samples: int(samples))
  result.desc = d2

method createRenderTarget*(d: GlDevice,
                           desc: RenderTargetDesc): CoreRenderTarget =
  if desc.width == 0 or desc.height == 0: return nil
  let samples = clampSampleCount(desc.sampleCount)

  var colorDesc = TextureDesc(
    width: desc.width, height: desc.height, format: desc.colorFormat,
    usage: uint32(tuRenderTarget) or uint32(tuSampled),
    sampleCount: samples, debugName: desc.debugName)
  let color = GlTexture(d.createTexture(colorDesc, nil))
  if color == nil: return nil

  var depth: GlTexture
  if desc.depthFormat != fmtUndefined:
    var depthDesc = TextureDesc(
      width: desc.width, height: desc.height, format: desc.depthFormat,
      usage: uint32(tuDepthStencil), sampleCount: samples,
      debugName: desc.debugName)
    depth = GlTexture(d.createTexture(depthDesc, nil))
    if depth == nil: return nil

  var resolve: GlTexture
  if samples > 1:
    var resolveDesc = colorDesc
    resolveDesc.sampleCount = 1
    resolve = GlTexture(d.createTexture(resolveDesc, nil))
    if resolve == nil: return nil

  let attachmentTarget = if samples > 1: GL_TEXTURE_2D_MULTISAMPLE
                         else: GL_TEXTURE_2D
  var framebuffer: uint32
  gGl.genFramebuffers(1, addr framebuffer)
  if framebuffer == 0: return nil
  inc gLiveObjects
  gGl.bindFramebuffer(GL_FRAMEBUFFER, framebuffer)
  gGl.framebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                          attachmentTarget, color.id, 0)
  if depth != nil:
    let attachment = if desc.depthFormat == fmtD24UnormS8UInt:
                       GL_DEPTH_STENCIL_ATTACHMENT else: GL_DEPTH_ATTACHMENT
    gGl.framebufferTexture2D(GL_FRAMEBUFFER, attachment, attachmentTarget,
                            depth.id, 0)
  if gGl.checkFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE:
    gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
    return nil

  var resolveFramebuffer: uint32
  if resolve != nil:
    gGl.genFramebuffers(1, addr resolveFramebuffer)
    if resolveFramebuffer == 0:
      gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
      return nil
    inc gLiveObjects
    gGl.bindFramebuffer(GL_FRAMEBUFFER, resolveFramebuffer)
    gGl.framebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                            GL_TEXTURE_2D, resolve.id, 0)
    if gGl.checkFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE:
      gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
      return nil
  gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
  var d2 = desc
  d2.sampleCount = samples
  result = GlRenderTarget(color: color, depth: depth, resolve: resolve,
                          framebuffer: framebuffer,
                          resolveFramebuffer: resolveFramebuffer)
  result.desc = d2

method createShader*(d: GlDevice, desc: ShaderDesc): CoreShader =
  if desc.glslSource.len == 0 or
     (desc.stage != ssVertex and desc.stage != ssFragment):
    return nil
  let stage = toGlStage(desc.stage)
  let id = gGl.createShader(stage)
  if id == 0: return nil
  inc gLiveObjects
  var source = cstring(desc.glslSource)
  gGl.shaderSource(id, 1, addr source, nil)
  gGl.compileShader(id)
  var compiled: int32
  gGl.getShaderiv(id, GL_COMPILE_STATUS, addr compiled)
  if compiled == 0:
    gGl.deleteShader(id)
    return nil
  GlShader(id: id, stage: desc.stage)

method createPipeline*(d: GlDevice, desc: PipelineDesc): CorePipeline =
  let vertex = GlShader(shaderObject(desc.vertexShader))
  let fragment = GlShader(shaderObject(desc.fragmentShader))
  if vertex == nil or fragment == nil or vertex.id == 0 or fragment.id == 0:
    return nil
  let program = gGl.createProgram()
  if program == 0: return nil
  inc gLiveObjects
  gGl.attachShader(program, vertex.id)
  gGl.attachShader(program, fragment.id)
  gGl.linkProgram(program)
  var linked: int32
  gGl.getProgramiv(program, GL_LINK_STATUS, addr linked)
  if linked == 0:
    gGl.deleteProgram(program)
    return nil
  GlPipeline(program: program, desc: desc)

method createCommandList*(d: GlDevice): CoreCommandList =
  GlCommandList()

method submit*(d: GlDevice, cl: CoreCommandList) =
  discard

method readTexture*(d: GlDevice, t: CoreTexture, outData: pointer,
                    outSize: int): bool =
  let texture = GlTexture(t)
  if texture == nil or texture.id == 0 or outData == nil:
    return false
  let desc = texture.desc
  if desc.format != fmtR8G8B8A8Unorm or texture.samples > 1:
    return false
  if outSize < int(desc.width) * int(desc.height) * 4:
    return false
  var framebuffer: uint32
  gGl.genFramebuffers(1, addr framebuffer)
  gGl.bindFramebuffer(GL_FRAMEBUFFER, framebuffer)
  gGl.framebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                          texture.id, 0)
  if gGl.checkFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE:
    gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
    gGl.deleteFramebuffers(1, addr framebuffer)
    return false
  gGl.pixelStorei(GL_PACK_ALIGNMENT, 1)
  gGl.readPixels(0, 0, int32(desc.width), int32(desc.height), GL_RGBA,
                 GL_UNSIGNED_BYTE, outData)
  gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
  gGl.deleteFramebuffers(1, addr framebuffer)
  true

# ---------------------------------------------------------------------------
# Resource accessors
# ---------------------------------------------------------------------------

method bufferSize*(b: GlBuffer): uint64 = b.size
method bufferNative*(b: GlBuffer): uint = uint(b.id)
method textureDesc*(t: GlTexture): TextureDesc = t.desc
method textureNative*(t: GlTexture): uint = uint(t.id)
method rtDesc*(t: GlRenderTarget): RenderTargetDesc = t.desc
method rtColor*(t: GlRenderTarget): CoreTexture = t.color
method rtDepth*(t: GlRenderTarget): CoreTexture = t.depth
method rtResolve*(t: GlRenderTarget): CoreTexture = t.resolve
method rtNative*(t: GlRenderTarget): uint = uint(t.framebuffer)
method rtResolveNative*(t: GlRenderTarget): uint =
  uint(if t.resolveFramebuffer != 0: t.resolveFramebuffer else: t.framebuffer)

method rtResolveNow*(t: GlRenderTarget): bool =
  if t.desc.sampleCount <= 1: return true
  if t.framebuffer == 0 or t.resolveFramebuffer == 0: return false
  var previousRead, previousDraw: int32
  gGl.getIntegerv(GL_READ_FRAMEBUFFER_BINDING, addr previousRead)
  gGl.getIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, addr previousDraw)
  gGl.bindFramebuffer(GL_READ_FRAMEBUFFER, t.framebuffer)
  gGl.bindFramebuffer(GL_DRAW_FRAMEBUFFER, t.resolveFramebuffer)
  gGl.blitFramebuffer(0, 0, int32(t.desc.width), int32(t.desc.height),
                     0, 0, int32(t.desc.width), int32(t.desc.height),
                     GL_COLOR_BUFFER_BIT, GL_NEAREST)
  gGl.bindFramebuffer(GL_READ_FRAMEBUFFER, uint32(previousRead))
  gGl.bindFramebuffer(GL_DRAW_FRAMEBUFFER, uint32(previousDraw))
  true

method shaderStage*(s: GlShader): ShaderStage = s.stage

# ---------------------------------------------------------------------------
# Command list
# ---------------------------------------------------------------------------

method cmdBegin*(cl: GlCommandList) =
  if cl.vao == 0:
    gGl.genVertexArrays(1, addr cl.vao)
    inc gLiveObjects
  gGl.bindVertexArray(cl.vao)

method cmdEnd*(cl: GlCommandList) =
  gGl.bindVertexArray(0)

proc setViewport(cl: GlCommandList, vp: Viewport) =
  gGl.viewport(int32(vp.x), int32(vp.y), int32(vp.width), int32(vp.height))
  gGl.depthRange(float64(vp.minDepth), float64(vp.maxDepth))

method cmdBeginPass*(cl: GlCommandList, desc: RenderPassDesc) =
  cl.inPass = false
  let targets = colorTargetList(desc)
  if targets.len > 0:
    let color = GlTexture(textureObject(targets[0]))
    if color == nil or color.id == 0:
      gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
      return
    if cl.passFramebuffer == 0:
      gGl.genFramebuffers(1, addr cl.passFramebuffer)
      inc gLiveObjects
    gGl.bindFramebuffer(GL_FRAMEBUFFER, cl.passFramebuffer)
    var drawBuffers: array[4, uint32]
    for i, target in targets:
      let attachment = GlTexture(textureObject(target))
      if attachment == nil or attachment.id == 0:
        gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
        return
      let targetType = if attachment.samples > 1: GL_TEXTURE_2D_MULTISAMPLE
                       else: GL_TEXTURE_2D
      gGl.framebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0 + uint32(i),
                              targetType, attachment.id, 0)
      drawBuffers[i] = GL_COLOR_ATTACHMENT0 + uint32(i)
    # Detach stale attachments from a previous, wider pass.
    for i in targets.len ..< 4:
      gGl.framebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0 + uint32(i),
                              GL_TEXTURE_2D, 0, 0)
    gGl.drawBuffers(int32(targets.len), addr drawBuffers[0])
    if uint32(desc.depthTarget) != 0:
      let depth = GlTexture(textureObject(desc.depthTarget))
      if depth != nil and depth.id != 0:
        let attachment = if depth.desc.format == fmtD24UnormS8UInt:
                           GL_DEPTH_STENCIL_ATTACHMENT else: GL_DEPTH_ATTACHMENT
        let depthTargetType = if depth.samples > 1: GL_TEXTURE_2D_MULTISAMPLE
                              else: GL_TEXTURE_2D
        gGl.framebufferTexture2D(GL_FRAMEBUFFER, attachment, depthTargetType,
                                depth.id, 0)
    if gGl.checkFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE:
      gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
      return
    var vp: Viewport
    vp.width = float32(color.desc.width)
    vp.height = float32(color.desc.height)
    vp.maxDepth = 1
    cl.passHeight = int(color.desc.height)
    gGl.disable(GL_SCISSOR_TEST)
    setViewport(cl, vp)
  else:
    gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)

  var clearMask: uint32 = 0
  # glClear honours the colour and depth write masks. A previous pass may have
  # left them off (a depth-less post pass with depthWrite = false, for
  # instance), which would silently skip the clear and leave stale depth for
  # the next draws. Force them on for the clear; cmdBindPipeline restores the
  # pipeline's own state before any draw.
  if desc.colorLoadOp == loClear:
    gGl.colorMask(1, 1, 1, 1)
  if desc.depthLoadOp == loClear:
    gGl.depthMask(1)
  if desc.colorLoadOp == loClear:
    gGl.clearColor(desc.clear.r, desc.clear.g, desc.clear.b, desc.clear.a)
    clearMask = clearMask or GL_COLOR_BUFFER_BIT
  if desc.depthLoadOp == loClear:
    gGl.clearDepth(float64(desc.clear.depth))
    gGl.clearStencil(int32(desc.clear.stencil))
    clearMask = clearMask or GL_DEPTH_BUFFER_BIT or GL_STENCIL_BUFFER_BIT
  if clearMask != 0:
    gGl.clear(clearMask)
  cl.inPass = true

method cmdEndPass*(cl: GlCommandList) =
  gGl.bindFramebuffer(GL_FRAMEBUFFER, 0)
  cl.inPass = false

method cmdSetViewport*(cl: GlCommandList, vp: Viewport) =
  setViewport(cl, vp)

method cmdSetScissor*(cl: GlCommandList, x, y, width, height: int32) =
  # Core scissor is top-left origin; GL's is bottom-left.
  gGl.enable(GL_SCISSOR_TEST)
  gGl.scissor(x, int32(cl.passHeight) - y - height, width, height)

proc applyVertexLayout(cl: GlCommandList) =
  if cl.pipeline == nil or cl.vertexBuffer == nil: return
  gGl.bindVertexArray(cl.vao)
  for location in 0'u32 ..< 16'u32:
    gGl.disableVertexAttribArray(location)
  for attribute in cl.pipeline.desc.vertexLayout.attributes:
    var components: int32
    var typ: uint32
    var normalized: uint8
    if not attributeFormat(attribute.format, components, typ, normalized):
      continue
    gGl.enableVertexAttribArray(attribute.location)
    let stride = int32(cl.pipeline.desc.vertexLayout.stride)
    let offset = cast[pointer](uint(attribute.offset))
    if attribute.format in {fmtR32G32B32A32UInt, fmtR32UInt}:
      # Integer shader inputs (uvec4) need the integer pointer variant.
      gGl.vertexAttribIPointer(attribute.location, components, typ, stride,
                               offset)
    else:
      gGl.vertexAttribPointer(attribute.location, components, typ, normalized,
                              stride, offset)

method cmdBindPipeline*(cl: GlCommandList, p: CorePipeline) =
  let pipeline = GlPipeline(p)
  if pipeline == nil: return
  cl.pipeline = pipeline
  let desc = pipeline.desc
  gGl.useProgram(pipeline.program)
  if desc.depthTest: gGl.enable(GL_DEPTH_TEST) else: gGl.disable(GL_DEPTH_TEST)
  gGl.depthMask(if desc.depthWrite: 1'u8 else: 0'u8)
  gGl.depthFunc(toGlCompare(desc.depthCompare))
  if desc.cullMode == cmNone:
    gGl.disable(GL_CULL_FACE)
  else:
    gGl.enable(GL_CULL_FACE)
    gGl.cullFace(if desc.cullMode == cmFront: GL_FRONT else: GL_BACK)
  gGl.frontFace(if desc.frontFace == ffClockwise: GL_CW else: GL_CCW)
  if desc.blendMode == bmAlphaBlend:
    gGl.enable(GL_BLEND)
    gGl.blendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
  else:
    gGl.disable(GL_BLEND)
  gGl.polygonMode(GL_FRONT_AND_BACK, if desc.wireframe: GL_LINE else: GL_FILL)
  applyVertexLayout(cl)

method cmdBindVertexBuffer*(cl: GlCommandList, b: CoreBuffer) =
  let buffer = GlBuffer(b)
  if buffer == nil or buffer.usage != buVertex: return
  cl.vertexBuffer = buffer
  gGl.bindVertexArray(cl.vao)
  gGl.bindBuffer(GL_ARRAY_BUFFER, buffer.id)
  applyVertexLayout(cl)

method cmdBindIndexBuffer*(cl: GlCommandList, b: CoreBuffer) =
  let buffer = GlBuffer(b)
  if buffer == nil or buffer.usage != buIndex: return
  gGl.bindVertexArray(cl.vao)
  gGl.bindBuffer(GL_ELEMENT_ARRAY_BUFFER, buffer.id)

method cmdBindUniformBuffer*(cl: GlCommandList, slot: uint32, b: CoreBuffer,
                             offset, size: uint64) =
  let buffer = GlBuffer(b)
  if buffer == nil: return
  if size > 0:
    gGl.bindBufferRange(GL_UNIFORM_BUFFER, slot, buffer.id, int(offset),
                        int(size))
  else:
    gGl.bindBufferBase(GL_UNIFORM_BUFFER, slot, buffer.id)

method cmdBindTexture*(cl: GlCommandList, slot: uint32, t: CoreTexture) =
  let texture = GlTexture(t)
  if texture == nil: return
  gGl.activeTexture(GL_TEXTURE0 + slot)
  gGl.bindTexture(GL_TEXTURE_2D, texture.id)

method cmdDraw*(cl: GlCommandList, vertexCount, firstVertex: uint32) =
  if not cl.inPass or cl.pipeline == nil: return
  gGl.drawArrays(toGlTopology(cl.pipeline.desc.topology), int32(firstVertex),
                 int32(vertexCount))

method cmdDrawIndexed*(cl: GlCommandList, indexCount, firstIndex: uint32) =
  if not cl.inPass or cl.pipeline == nil: return
  gGl.drawElements(toGlTopology(cl.pipeline.desc.topology), int32(indexCount),
                   GL_UNSIGNED_INT,
                   cast[pointer](uint(firstIndex) * uint(sizeof(uint32))))

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

proc createOpenGLDevice*(loader: GlLoader, user: pointer = nil): Device =
  ## Creates a device on the current GL context. Returns Device(0) when an
  ## entry point is missing. Only one GL device per process is supported.
  if loader == nil or not loadGl(loader, user):
    return Device(0)
  let device = GlDevice(backend: beOpenGL, maxTextureSize: 0)
  registerDevice(device)

proc rhi_core_gl_create_device(loader: pointer, user: pointer): uint32
  {.exportc: "rhi_core_gl_create_device", cdecl.} =
  uint32(createOpenGLDevice(cast[GlLoader](loader), user))
