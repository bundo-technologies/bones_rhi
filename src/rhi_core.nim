## bones_rhi core layer: backend-neutral rendering contract with opaque
## handles.
##
## Ported from bones-engine's graphics/rhi (rhi.h, C++ virtual interfaces).
## The C++ classes become Nim ref objects with method dispatch, and the public
## ABI in bindings/rhi_core.h is a flat C surface of uint32 handles and C
## enums. Handles index per-type tables; 0 is invalid.
##
## This module owns the contract, the handle tables and the C ABI wrappers.
## A backend (rhi_gl.nim, rhi_vk.nim) subclasses CoreDevice and overrides the
## methods. Nothing here depends on a graphics API.
##
## The 2D ABI in bindings/rhi.h is a separate contract and is not touched.

type
  Backend* = enum
    beOpenGL = 0
    beVulkan = 1
    beRsx = 2

  ## Values follow the engine's Format order so a migration stays mechanical.
  Format* = enum
    fmtUndefined = 0
    fmtR8Unorm = 1
    fmtR8G8B8A8Unorm = 2
    fmtR8G8B8A8Srgb = 3
    fmtR32Float = 4
    fmtR32G32Float = 5
    fmtR32G32B32Float = 6
    fmtR32G32B32A32Float = 7
    fmtD24UnormS8UInt = 8
    fmtD32Float = 9
    fmtR32G32B32A32UInt = 10   ## integer vertex attribute (bone indices)
    fmtB8G8R8A8Unorm = 11      ## 0xAARRGGBB words as stored on little-endian
    fmtR32UInt = 12           ## integer vertex attribute (packed colour)

  BufferUsage* = enum
    buVertex = 0
    buIndex = 1
    buUniform = 2

  TextureUsage* = enum
    ## Bit flags; combine with `or` through `uint32`.
    tuSampled = 1
    tuRenderTarget = 2
    tuDepthStencil = 4

  Filter* = enum
    fNearest = 0
    fLinear = 1

  WrapMode* = enum
    wmRepeat = 0
    wmClampToEdge = 1

  ShaderStage* = enum
    ssVertex = 0
    ssFragment = 1
    ssCompute = 2

  DescriptorType* = enum
    dtUniformBuffer = 0
    dtTexture = 1

  Topology* = enum
    tpTriangleList = 0
    tpLineList = 1
    tpPointList = 2

  CullMode* = enum
    cmNone = 0
    cmFront = 1
    cmBack = 2

  FrontFace* = enum
    ffCounterClockwise = 0
    ffClockwise = 1

  CompareOp* = enum
    coNever = 0
    coLess = 1
    coEqual = 2
    coLessEqual = 3
    coGreater = 4
    coGreaterEqual = 5
    coAlways = 6

  BlendMode* = enum
    bmOpaque = 0
    bmAlphaBlend = 1

  LoadOp* = enum
    loLoad = 0
    loClear = 1
    loDontCare = 2

  StoreOp* = enum
    soStore = 0
    soDontCare = 1

const
  ShaderStageNone* = 0'u32
  ShaderStageVertex* = 1'u32
  ShaderStageFragment* = 2'u32
  ShaderStageCompute* = 4'u32

proc `or`*(a, b: TextureUsage): uint32 =
  uint32(a) or uint32(b)

proc hasTextureUsage*(value: uint32, flag: TextureUsage): bool =
  (value and uint32(flag)) != 0

type
  Device* = distinct uint32
  Buffer* = distinct uint32
  Texture* = distinct uint32
  RenderTarget* = distinct uint32
  Shader* = distinct uint32
  Pipeline* = distinct uint32
  CommandList* = distinct uint32

  BufferDesc* = object
    size*: uint64
    usage*: BufferUsage
    debugName*: string

  TextureDesc* = object
    width*, height*: uint32
    format*: Format
    usage*: uint32              ## TextureUsage bits
    minFilter*, magFilter*: Filter
    wrap*: WrapMode
    sampleCount*: uint32
    debugName*: string

  RenderTargetDesc* = object
    width*, height*: uint32
    colorFormat*: Format
    depthFormat*: Format        ## fmtUndefined creates a colour-only target
    sampleCount*: uint32
    debugName*: string

  ShaderDesc* = object
    stage*: ShaderStage
    glslSource*: string         ## used by the OpenGL backend
    spirv*: pointer             ## used by the Vulkan backend
    spirvSize*: int
    entryPoint*: string

  VertexAttribute* = object
    location*: uint32
    format*: Format
    offset*: uint32

  VertexLayout* = object
    stride*: uint32
    attributes*: seq[VertexAttribute]

  DescriptorBinding* = object
    binding*: uint32
    `type`*: DescriptorType
    stages*: uint32
    setIndex*: uint32       ## descriptor set (0 by default)

  PipelineDesc* = object
    vertexShader*, fragmentShader*: Shader
    vertexLayout*: VertexLayout
    topology*: Topology
    cullMode*: CullMode
    frontFace*: FrontFace
    depthTest*, depthWrite*: bool
    depthCompare*: CompareOp
    blendMode*: BlendMode
    colorFormat*: Format
    depthFormat*: Format
    sampleCount*: uint32       ## pipeline rasterization samples (0 = 1)
    descriptorBindings*: seq[DescriptorBinding]
    colorFormats*: array[4, Format] ## MRT formats (colorFormatCount > 0)
    colorFormatCount*: uint32
    wireframe*: bool           ## polygon mode LINE where the backend can
    descriptorSetCount*: uint32 ## explicit set count (0 = max setIndex + 1)

  Viewport* = object
    x*, y*, width*, height*: float32
    minDepth*, maxDepth*: float32

  ClearValue* = object
    r*, g*, b*, a*, depth*: float32
    stencil*: uint32

  RenderPassDesc* = object
    colorTarget*: Texture     ## Texture(0) renders to the default framebuffer
    depthTarget*: Texture
    colorLoadOp*: LoadOp
    colorStoreOp*: StoreOp
    depthLoadOp*: LoadOp
    depthStoreOp*: StoreOp
    clear*: ClearValue
    colorTargets*: array[4, Texture] ## MRT targets (colorTargetCount > 0)
    colorTargetCount*: uint32

proc colorTargetList*(desc: RenderPassDesc): seq[Texture] =
  ## The pass's colour attachments: the MRT array when a count is set, the
  ## legacy single target otherwise.
  if desc.colorTargetCount > 0:
    for i in 0 ..< min(int(desc.colorTargetCount), 4):
      result.add desc.colorTargets[i]
  elif uint32(desc.colorTarget) != 0:
    result.add desc.colorTarget

proc colorFormatList*(desc: PipelineDesc): seq[Format] =
  ## The pipeline's colour attachment formats, same rule as the targets.
  if desc.colorFormatCount > 0:
    for i in 0 ..< min(int(desc.colorFormatCount), 4):
      result.add desc.colorFormats[i]
  elif desc.colorFormat != fmtUndefined:
    result.add desc.colorFormat

# ---------------------------------------------------------------------------
# Backend object model. A backend subclasses CoreDevice (and the resource
# types when it needs extra state) and overrides the methods.
# ---------------------------------------------------------------------------

type
  CoreDevice* = ref object of RootObj
    backend*: Backend
    deviceName*: string
    apiVersion*: string
    maxTextureSize*: int

  CoreBuffer* = ref object of RootObj
    size*: uint64

  CoreTexture* = ref object of RootObj
    desc*: TextureDesc

  CoreRenderTarget* = ref object of RootObj
    desc*: RenderTargetDesc
    # Registered handles for the owned attachments, so repeated queries do not
    # grow the texture table.
    colorHandle*, depthHandle*, resolveHandle*: Texture

  CoreShader* = ref object of RootObj
    stage*: ShaderStage

  CorePipeline* = ref object of RootObj

  CoreCommandList* = ref object of RootObj
    device*: CoreDevice

method backendName*(d: CoreDevice): string {.base.} = ""
method apiVersionStr*(d: CoreDevice): string {.base.} = ""
method maxTexSize*(d: CoreDevice): int {.base.} = 0
method waitIdle*(d: CoreDevice) {.base.} = discard
method releaseDevice*(d: CoreDevice) {.base.} = discard
# Backends free their native objects here; destroy* calls them before dropping
# the handle.
method releaseBuffer*(b: CoreBuffer) {.base.} = discard
method releaseTexture*(t: CoreTexture) {.base.} = discard
method releaseRenderTarget*(t: CoreRenderTarget) {.base.} = discard
method releaseShader*(s: CoreShader) {.base.} = discard
method releasePipeline*(p: CorePipeline) {.base.} = discard
method releaseCommandList*(c: CoreCommandList) {.base.} = discard

method createBuffer*(d: CoreDevice, desc: BufferDesc,
                     initialData: pointer): CoreBuffer {.base.} = nil
method updateBuffer*(d: CoreDevice, b: CoreBuffer, data: pointer,
                     size, offset: uint64) {.base.} = discard
method createTexture*(d: CoreDevice, desc: TextureDesc,
                      initialData: pointer): CoreTexture {.base.} = nil
method createRenderTarget*(d: CoreDevice,
                           desc: RenderTargetDesc): CoreRenderTarget {.base.} = nil
method createShader*(d: CoreDevice, desc: ShaderDesc): CoreShader {.base.} = nil
method createPipeline*(d: CoreDevice, desc: PipelineDesc): CorePipeline {.base.} = nil
method createCommandList*(d: CoreDevice): CoreCommandList {.base.} = nil
method submit*(d: CoreDevice, cl: CoreCommandList) {.base.} = discard
method readTexture*(d: CoreDevice, t: CoreTexture, outData: pointer,
                    outSize: int): bool {.base.} = false
method present*(d: CoreDevice, t: CoreTexture): bool {.base.} = false

method bufferSize*(b: CoreBuffer): uint64 {.base.} = 0
method bufferNative*(b: CoreBuffer): uint {.base.} = 0
method textureDesc*(t: CoreTexture): TextureDesc {.base.} = TextureDesc()
method textureNative*(t: CoreTexture): uint {.base.} = 0
method rtDesc*(t: CoreRenderTarget): RenderTargetDesc {.base.} = RenderTargetDesc()
method rtColor*(t: CoreRenderTarget): CoreTexture {.base.} = nil
method rtDepth*(t: CoreRenderTarget): CoreTexture {.base.} = nil
method rtResolve*(t: CoreRenderTarget): CoreTexture {.base.} = nil
method rtResolveNow*(t: CoreRenderTarget): bool {.base.} = true
method rtNative*(t: CoreRenderTarget): uint {.base.} = 0
method rtResolveNative*(t: CoreRenderTarget): uint {.base.} = 0
method shaderStage*(s: CoreShader): ShaderStage {.base.} = ssVertex

method cmdBegin*(cl: CoreCommandList) {.base.} = discard
method cmdEnd*(cl: CoreCommandList) {.base.} = discard
method cmdBeginPass*(cl: CoreCommandList, desc: RenderPassDesc) {.base.} = discard
method cmdEndPass*(cl: CoreCommandList) {.base.} = discard
method cmdSetScissor*(cl: CoreCommandList, x, y, width, height: int32)
  {.base.} = discard
method cmdSetViewport*(cl: CoreCommandList, vp: Viewport) {.base.} = discard
method cmdBindPipeline*(cl: CoreCommandList, p: CorePipeline) {.base.} = discard
method cmdBindVertexBuffer*(cl: CoreCommandList, b: CoreBuffer) {.base.} = discard
method cmdBindIndexBuffer*(cl: CoreCommandList, b: CoreBuffer) {.base.} = discard
method cmdBindUniformBuffer*(cl: CoreCommandList, slot: uint32, b: CoreBuffer,
                             offset, size: uint64) {.base.} = discard
method cmdBindTexture*(cl: CoreCommandList, slot: uint32,
                       t: CoreTexture) {.base.} = discard
method cmdBindUniformBufferSet*(cl: CoreCommandList, setIndex: uint32,
                                slot: uint32, b: CoreBuffer, offset,
                                size: uint64) {.base.} =
  cl.cmdBindUniformBuffer(slot, b, offset, size)
method cmdBindTextureSet*(cl: CoreCommandList, setIndex: uint32,
                          slot: uint32, t: CoreTexture) {.base.} =
  cl.cmdBindTexture(slot, t)
method cmdDraw*(cl: CoreCommandList, vertexCount, firstVertex: uint32) {.base.} = discard
method cmdDrawIndexed*(cl: CoreCommandList, indexCount, firstIndex: uint32) {.base.} = discard

# ---------------------------------------------------------------------------
# Handle tables. One table per kind; handle = index + 1.
# ---------------------------------------------------------------------------

const MaxHandles = 4096

var
  deviceTable: seq[CoreDevice]
  bufferTable: seq[CoreBuffer]
  textureTable: seq[CoreTexture]
  renderTargetTable: seq[CoreRenderTarget]
  shaderTable: seq[CoreShader]
  pipelineTable: seq[CorePipeline]
  commandListTable: seq[CoreCommandList]

proc register*[T](table: var seq[T], value: T): uint32 =
  if value == nil:
    return 0
  for i in 0 ..< table.len:
    if table[i] == nil:
      table[i] = value
      return uint32(i + 1)
  if table.len >= MaxHandles:
    return 0
  table.add value
  uint32(table.len)

proc lookup*[T](table: seq[T], handle: uint32): T =
  if handle == 0 or int(handle) > table.len:
    return nil
  table[int(handle) - 1]

proc release*[T](table: var seq[T], handle: uint32) =
  if handle != 0 and int(handle) <= table.len:
    table[int(handle) - 1] = nil

proc registerDevice*(d: CoreDevice): Device =
  ## Backends call this from their create-device entry point.
  Device(register(deviceTable, d))

proc deviceOf(h: Device): CoreDevice = lookup(deviceTable, uint32(h))
proc bufferOf(h: Buffer): CoreBuffer = lookup(bufferTable, uint32(h))
proc textureOf(h: Texture): CoreTexture = lookup(textureTable, uint32(h))
proc rtOf(h: RenderTarget): CoreRenderTarget = lookup(renderTargetTable, uint32(h))
proc shaderOf(h: Shader): CoreShader = lookup(shaderTable, uint32(h))
proc pipelineOf(h: Pipeline): CorePipeline = lookup(pipelineTable, uint32(h))
proc cmdOf(h: CommandList): CoreCommandList = lookup(commandListTable, uint32(h))

proc shaderObject*(s: Shader): CoreShader = shaderOf(s)
proc textureObject*(t: Texture): CoreTexture = textureOf(t)
proc bufferObject*(b: Buffer): CoreBuffer = bufferOf(b)
proc pipelineObject*(p: Pipeline): CorePipeline = pipelineOf(p)
proc renderTargetObject*(t: RenderTarget): CoreRenderTarget = rtOf(t)
proc commandListObject*(c: CommandList): CoreCommandList = cmdOf(c)

# ---------------------------------------------------------------------------
# Nim API (the preferred interface).
# ---------------------------------------------------------------------------

proc destroyDevice*(d: Device) =
  let dev = deviceOf(d)
  if dev != nil:
    dev.waitIdle()
    dev.releaseDevice()
  release(deviceTable, uint32(d))

proc backend*(d: Device): Backend =
  let dev = deviceOf(d)
  if dev == nil: beOpenGL else: dev.backend

proc deviceName*(d: Device): string =
  let dev = deviceOf(d)
  if dev == nil: "" else: dev.backendName()

proc apiVersion*(d: Device): string =
  let dev = deviceOf(d)
  if dev == nil: "" else: dev.apiVersionStr()

proc maxTextureSize*(d: Device): int =
  let dev = deviceOf(d)
  if dev == nil: 0 else: dev.maxTexSize()

proc waitIdle*(d: Device) =
  let dev = deviceOf(d)
  if dev != nil: dev.waitIdle()

proc createBuffer*(d: Device, desc: BufferDesc,
                   initialData: pointer = nil): Buffer =
  let dev = deviceOf(d)
  if dev == nil: return Buffer(0)
  Buffer(register(bufferTable, dev.createBuffer(desc, initialData)))

proc updateBuffer*(d: Device, b: Buffer, data: pointer, size: uint64,
                   offset: uint64 = 0) =
  let dev = deviceOf(d)
  let obj = bufferOf(b)
  if dev != nil and obj != nil:
    dev.updateBuffer(obj, data, size, offset)

proc bufferSize*(b: Buffer): uint64 =
  let obj = bufferOf(b)
  if obj == nil: 0 else: obj.bufferSize()

proc bufferNative*(b: Buffer): uint =
  let obj = bufferOf(b)
  if obj == nil: 0 else: obj.bufferNative()

proc destroyBuffer*(b: Buffer) =
  let obj = bufferOf(b)
  if obj != nil:
    obj.releaseBuffer()
  release(bufferTable, uint32(b))

proc createTexture*(d: Device, desc: TextureDesc,
                    initialData: pointer = nil): Texture =
  let dev = deviceOf(d)
  if dev == nil: return Texture(0)
  Texture(register(textureTable, dev.createTexture(desc, initialData)))

proc textureDesc*(t: Texture): TextureDesc =
  let obj = textureOf(t)
  if obj == nil: TextureDesc() else: obj.textureDesc()

proc textureNative*(t: Texture): uint =
  let obj = textureOf(t)
  if obj == nil: 0 else: obj.textureNative()

proc destroyTexture*(t: Texture) =
  let obj = textureOf(t)
  if obj != nil:
    obj.releaseTexture()
  release(textureTable, uint32(t))

proc createRenderTarget*(d: Device, desc: RenderTargetDesc): RenderTarget =
  let dev = deviceOf(d)
  if dev == nil: return RenderTarget(0)
  RenderTarget(register(renderTargetTable, dev.createRenderTarget(desc)))

proc renderTargetDesc*(t: RenderTarget): RenderTargetDesc =
  let obj = rtOf(t)
  if obj == nil: RenderTargetDesc() else: obj.rtDesc()

proc colorTexture*(t: RenderTarget): Texture =
  let obj = rtOf(t)
  if obj == nil: return Texture(0)
  if uint32(obj.colorHandle) == 0:
    obj.colorHandle = Texture(register(textureTable, obj.rtColor()))
  obj.colorHandle

proc depthTexture*(t: RenderTarget): Texture =
  let obj = rtOf(t)
  if obj == nil: return Texture(0)
  if uint32(obj.depthHandle) == 0:
    obj.depthHandle = Texture(register(textureTable, obj.rtDepth()))
  obj.depthHandle

proc resolveTexture*(t: RenderTarget): Texture =
  let obj = rtOf(t)
  if obj == nil: return Texture(0)
  if uint32(obj.resolveHandle) == 0:
    obj.resolveHandle = Texture(register(textureTable, obj.rtResolve()))
  obj.resolveHandle

proc resolve*(t: RenderTarget): bool =
  let obj = rtOf(t)
  if obj == nil: false else: obj.rtResolveNow()

proc renderTargetNative*(t: RenderTarget): uint =
  let obj = rtOf(t)
  if obj == nil: 0 else: obj.rtNative()

proc renderTargetResolveNative*(t: RenderTarget): uint =
  let obj = rtOf(t)
  if obj == nil: 0 else: obj.rtResolveNative()

proc destroyRenderTarget*(t: RenderTarget) =
  ## The target owns its attachments: the handles returned by colorTexture,
  ## depthTexture and resolveTexture must not be destroyed separately.
  let obj = rtOf(t)
  if obj != nil:
    for handle in [obj.colorHandle, obj.depthHandle, obj.resolveHandle]:
      if uint32(handle) != 0:
        let tex = textureOf(handle)
        if tex != nil:
          tex.releaseTexture()
        release(textureTable, uint32(handle))
    obj.colorHandle = Texture(0)
    obj.depthHandle = Texture(0)
    obj.resolveHandle = Texture(0)
    obj.releaseRenderTarget()
  release(renderTargetTable, uint32(t))

proc createShader*(d: Device, desc: ShaderDesc): Shader =
  let dev = deviceOf(d)
  if dev == nil: return Shader(0)
  Shader(register(shaderTable, dev.createShader(desc)))

proc shaderStage*(s: Shader): ShaderStage =
  let obj = shaderOf(s)
  if obj == nil: ssVertex else: obj.shaderStage()

proc destroyShader*(s: Shader) =
  let obj = shaderOf(s)
  if obj != nil:
    obj.releaseShader()
  release(shaderTable, uint32(s))

proc createPipeline*(d: Device, desc: PipelineDesc): Pipeline =
  let dev = deviceOf(d)
  if dev == nil: return Pipeline(0)
  Pipeline(register(pipelineTable, dev.createPipeline(desc)))

proc destroyPipeline*(p: Pipeline) =
  let obj = pipelineOf(p)
  if obj != nil:
    obj.releasePipeline()
  release(pipelineTable, uint32(p))

proc readTexture*(d: Device, t: Texture, outData: pointer,
                  outSize: int): bool =
  let dev = deviceOf(d)
  let obj = textureOf(t)
  if dev == nil or obj == nil: false
  else: dev.readTexture(obj, outData, outSize)

proc present*(d: Device, t: Texture): bool =
  ## Presents a texture through the backend's swapchain, when one is attached.
  let dev = deviceOf(d)
  let tex = textureOf(t)
  if dev == nil or tex == nil: false
  else: dev.present(tex)

proc createCommandList*(d: Device): CommandList =
  let dev = deviceOf(d)
  if dev == nil: return CommandList(0)
  CommandList(register(commandListTable, dev.createCommandList()))

proc destroyCommandList*(cl: CommandList) =
  let obj = cmdOf(cl)
  if obj != nil:
    obj.releaseCommandList()
  release(commandListTable, uint32(cl))

proc cmdBegin*(cl: CommandList) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdBegin()

proc cmdEnd*(cl: CommandList) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdEnd()

proc cmdBeginPass*(cl: CommandList, desc: RenderPassDesc) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdBeginPass(desc)

proc cmdEndPass*(cl: CommandList) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdEndPass()

proc cmdSetViewport*(cl: CommandList, vp: Viewport) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdSetViewport(vp)

proc cmdSetScissor*(cl: CommandList, x, y, width, height: uint32) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdSetScissor(int32(x), int32(y), int32(width),
                                   int32(height))

proc cmdBindPipeline*(cl: CommandList, p: Pipeline) =
  let obj = cmdOf(cl)
  let pipe = pipelineOf(p)
  if obj != nil and pipe != nil: obj.cmdBindPipeline(pipe)

proc cmdBindVertexBuffer*(cl: CommandList, b: Buffer) =
  let obj = cmdOf(cl)
  let buf = bufferOf(b)
  if obj != nil and buf != nil: obj.cmdBindVertexBuffer(buf)

proc cmdBindIndexBuffer*(cl: CommandList, b: Buffer) =
  let obj = cmdOf(cl)
  let buf = bufferOf(b)
  if obj != nil and buf != nil: obj.cmdBindIndexBuffer(buf)

proc cmdBindUniformBuffer*(cl: CommandList, slot: uint32, b: Buffer,
                           offset: uint64 = 0, size: uint64 = 0) =
  let obj = cmdOf(cl)
  let buf = bufferOf(b)
  if obj != nil and buf != nil: obj.cmdBindUniformBuffer(slot, buf, offset, size)

proc cmdBindTexture*(cl: CommandList, slot: uint32, t: Texture) =
  let obj = cmdOf(cl)
  let tex = textureOf(t)
  if obj != nil and tex != nil: obj.cmdBindTexture(slot, tex)

proc cmdBindUniformBufferSet*(cl: CommandList, setIndex, slot: uint32,
                              b: Buffer, offset: uint64 = 0,
                              size: uint64 = 0) =
  let obj = cmdOf(cl)
  let buf = bufferOf(b)
  if obj != nil and buf != nil:
    obj.cmdBindUniformBufferSet(setIndex, slot, buf, offset, size)

proc cmdBindTextureSet*(cl: CommandList, setIndex, slot: uint32, t: Texture) =
  let obj = cmdOf(cl)
  let tex = textureOf(t)
  if obj != nil and tex != nil: obj.cmdBindTextureSet(setIndex, slot, tex)

proc cmdDraw*(cl: CommandList, vertexCount: uint32, firstVertex: uint32 = 0) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdDraw(vertexCount, firstVertex)

proc cmdDrawIndexed*(cl: CommandList, indexCount: uint32,
                     firstIndex: uint32 = 0) =
  let obj = cmdOf(cl)
  if obj != nil: obj.cmdDrawIndexed(indexCount, firstIndex)

proc submit*(d: Device, cl: CommandList) =
  let dev = deviceOf(d)
  let obj = cmdOf(cl)
  if dev != nil and obj != nil: dev.submit(obj)

# ---------------------------------------------------------------------------
# C ABI (bindings/rhi_core.h). Structs are flat mirrors; enums cross as int.
# ---------------------------------------------------------------------------

type
  RhiCoreBufferDesc* {.bycopy.} = object
    size*: uint64
    usage*: cint
    debugName*: cstring

  RhiCoreTextureDesc* {.bycopy.} = object
    width*, height*: uint32
    format*: cint
    usage*: uint32
    minFilter*, magFilter*: cint
    wrap*: cint
    sampleCount*: uint32
    debugName*: cstring

  RhiCoreRenderTargetDesc* {.bycopy.} = object
    width*, height*: uint32
    colorFormat*: cint
    depthFormat*: cint
    sampleCount*: uint32
    debugName*: cstring

  RhiCoreShaderDesc* {.bycopy.} = object
    stage*: cint
    glslSource*: cstring
    spirv*: pointer
    spirvSize*: csize_t
    entryPoint*: cstring

  RhiCoreVertexAttribute* {.bycopy.} = object
    location*: uint32
    format*: cint
    offset*: uint32

  RhiCoreVertexLayout* {.bycopy.} = object
    stride*: uint32
    attributeCount*: uint32
    attributes*: ptr RhiCoreVertexAttribute

  RhiCoreDescriptorBinding* {.bycopy.} = object
    binding*: uint32
    `type`*: cint
    stages*: uint32
    setIndex*: uint32

  RhiCorePipelineDesc* {.bycopy.} = object
    vertexShader*, fragmentShader*: uint32
    vertexLayout*: RhiCoreVertexLayout
    topology*: cint
    cullMode*: cint
    frontFace*: cint
    depthTest*, depthWrite*: cint
    depthCompare*: cint
    blendMode*: cint
    colorFormat*, depthFormat*: cint
    descriptorBindingCount*: uint32
    descriptorBindings*: ptr RhiCoreDescriptorBinding
    sampleCount*: uint32
    colorFormatCount*: uint32
    colorFormats*: array[4, cint]
    wireframe*: cint
    descriptorSetCount*: uint32

  RhiCoreViewport* {.bycopy.} = object
    x*, y*, width*, height*, minDepth*, maxDepth*: float32

  RhiCoreClearValue* {.bycopy.} = object
    r*, g*, b*, a*, depth*: float32
    stencil*: uint32

  RhiCoreRenderPassDesc* {.bycopy.} = object
    colorTarget*, depthTarget*: uint32
    colorLoadOp*, colorStoreOp*, depthLoadOp*, depthStoreOp*: cint
    clear*: RhiCoreClearValue
    colorTargetCount*: uint32
    colorTargets*: array[4, uint32]

proc name(s: cstring): string =
  if s != nil: $s else: ""

proc toFormat(v: cint): Format =
  if v >= 0 and v <= cint(ord(high(Format))): Format(v) else: fmtUndefined

proc toBufferUsage(v: cint): BufferUsage =
  if v >= 0 and v <= cint(ord(high(BufferUsage))): BufferUsage(v) else: buVertex

proc toFilter(v: cint): Filter =
  if v == 1: fLinear else: fNearest

proc toWrap(v: cint): WrapMode =
  if v == 1: wmClampToEdge else: wmRepeat

proc toStage(v: cint): ShaderStage =
  if v >= 0 and v <= cint(ord(high(ShaderStage))): ShaderStage(v) else: ssVertex

proc toDescriptorType(v: cint): DescriptorType =
  if v == 1: dtTexture else: dtUniformBuffer

proc toTopology(v: cint): Topology =
  if v >= 0 and v <= cint(ord(high(Topology))): Topology(v) else: tpTriangleList

proc toCull(v: cint): CullMode =
  if v >= 0 and v <= cint(ord(high(CullMode))): CullMode(v) else: cmNone

proc toFrontFace(v: cint): FrontFace =
  if v == 1: ffClockwise else: ffCounterClockwise

proc toCompare(v: cint): CompareOp =
  if v >= 0 and v <= cint(ord(high(CompareOp))): CompareOp(v) else: coLess

proc toBlend(v: cint): BlendMode =
  if v == 1: bmAlphaBlend else: bmOpaque

proc toLoadOp(v: cint): LoadOp =
  if v >= 0 and v <= cint(ord(high(LoadOp))): LoadOp(v) else: loDontCare

proc toStoreOp(v: cint): StoreOp =
  if v == 1: soDontCare else: soStore

proc toBufferDesc(s: RhiCoreBufferDesc): BufferDesc =
  BufferDesc(size: s.size, usage: toBufferUsage(s.usage),
             debugName: name(s.debugName))

proc toTextureDesc(s: RhiCoreTextureDesc): TextureDesc =
  TextureDesc(width: s.width, height: s.height, format: toFormat(s.format),
              usage: s.usage, minFilter: toFilter(s.minFilter),
              magFilter: toFilter(s.magFilter), wrap: toWrap(s.wrap),
              sampleCount: s.sampleCount, debugName: name(s.debugName))

proc toRenderTargetDesc(s: RhiCoreRenderTargetDesc): RenderTargetDesc =
  RenderTargetDesc(width: s.width, height: s.height,
                   colorFormat: toFormat(s.colorFormat),
                   depthFormat: toFormat(s.depthFormat),
                   sampleCount: s.sampleCount, debugName: name(s.debugName))

proc toShaderDesc(s: RhiCoreShaderDesc): ShaderDesc =
  ShaderDesc(stage: toStage(s.stage), glslSource: name(s.glslSource),
             spirv: s.spirv, spirvSize: int(s.spirvSize),
             entryPoint: name(s.entryPoint))

proc toPipelineDesc(s: RhiCorePipelineDesc): PipelineDesc =
  result.vertexShader = Shader(s.vertexShader)
  result.fragmentShader = Shader(s.fragmentShader)
  result.vertexLayout.stride = s.vertexLayout.stride
  if s.vertexLayout.attributes != nil:
    let attrs = cast[ptr UncheckedArray[RhiCoreVertexAttribute]](
      s.vertexLayout.attributes)
    for i in 0 ..< int(s.vertexLayout.attributeCount):
      let a = attrs[i]
      result.vertexLayout.attributes.add VertexAttribute(
        location: a.location, format: toFormat(a.format), offset: a.offset)
  result.topology = toTopology(s.topology)
  result.cullMode = toCull(s.cullMode)
  result.frontFace = toFrontFace(s.frontFace)
  result.depthTest = s.depthTest != 0
  result.depthWrite = s.depthWrite != 0
  result.depthCompare = toCompare(s.depthCompare)
  result.blendMode = toBlend(s.blendMode)
  result.colorFormat = toFormat(s.colorFormat)
  result.depthFormat = toFormat(s.depthFormat)
  result.sampleCount = s.sampleCount
  result.colorFormatCount = s.colorFormatCount
  for i in 0 ..< 4:
    result.colorFormats[i] = toFormat(s.colorFormats[i])
  result.wireframe = s.wireframe != 0
  result.descriptorSetCount = s.descriptorSetCount
  if s.descriptorBindings != nil:
    let bindings = cast[ptr UncheckedArray[RhiCoreDescriptorBinding]](
      s.descriptorBindings)
    for i in 0 ..< int(s.descriptorBindingCount):
      let b = bindings[i]
      result.descriptorBindings.add DescriptorBinding(
        binding: b.binding, `type`: toDescriptorType(b.`type`),
        stages: b.stages, setIndex: b.setIndex)

proc toViewport(s: RhiCoreViewport): Viewport =
  Viewport(x: s.x, y: s.y, width: s.width, height: s.height,
           minDepth: s.minDepth, maxDepth: s.maxDepth)

proc toRenderPassDesc(s: RhiCoreRenderPassDesc): RenderPassDesc =
  result = RenderPassDesc(colorTarget: Texture(s.colorTarget),
                 depthTarget: Texture(s.depthTarget),
                 colorLoadOp: toLoadOp(s.colorLoadOp),
                 colorStoreOp: toStoreOp(s.colorStoreOp),
                 depthLoadOp: toLoadOp(s.depthLoadOp),
                 depthStoreOp: toStoreOp(s.depthStoreOp),
                 clear: ClearValue(
                   r: s.clear.r, g: s.clear.g, b: s.clear.b, a: s.clear.a,
                   depth: s.clear.depth, stencil: s.clear.stencil))
  result.colorTargetCount = s.colorTargetCount
  for i in 0 ..< 4:
    result.colorTargets[i] = Texture(s.colorTargets[i])

# The exported names match bindings/rhi_core.h exactly.

proc rhi_core_destroy_device(device: uint32)
  {.exportc: "rhi_core_destroy_device", cdecl.} =
  destroyDevice(Device(device))

proc rhi_core_backend(device: uint32): cint
  {.exportc: "rhi_core_backend", cdecl.} =
  cint(ord(backend(Device(device))))

proc rhi_core_device_name(device: uint32): cstring
  {.exportc: "rhi_core_device_name", cdecl.} =
  let dev = deviceOf(Device(device))
  if dev == nil: nil else: cstring(dev.backendName())

proc rhi_core_api_version(device: uint32): cstring
  {.exportc: "rhi_core_api_version", cdecl.} =
  let dev = deviceOf(Device(device))
  if dev == nil: nil else: cstring(dev.apiVersionStr())

proc rhi_core_max_texture_size(device: uint32): cint
  {.exportc: "rhi_core_max_texture_size", cdecl.} =
  cint(maxTextureSize(Device(device)))

proc rhi_core_wait_idle(device: uint32)
  {.exportc: "rhi_core_wait_idle", cdecl.} =
  waitIdle(Device(device))

proc rhi_core_create_buffer(device: uint32, desc: ptr RhiCoreBufferDesc,
                            initialData: pointer): uint32
  {.exportc: "rhi_core_create_buffer", cdecl.} =
  if desc == nil: return 0
  uint32(createBuffer(Device(device), toBufferDesc(desc[]), initialData))

proc rhi_core_update_buffer(device: uint32, buffer: uint32, data: pointer,
                            size, offset: uint64)
  {.exportc: "rhi_core_update_buffer", cdecl.} =
  updateBuffer(Device(device), Buffer(buffer), data, size, offset)

proc rhi_core_buffer_native(buffer: uint32): uint
  {.exportc: "rhi_core_buffer_native", cdecl.} =
  bufferNative(Buffer(buffer))

proc rhi_core_buffer_size(buffer: uint32): uint64
  {.exportc: "rhi_core_buffer_size", cdecl.} =
  bufferSize(Buffer(buffer))

proc rhi_core_destroy_buffer(buffer: uint32)
  {.exportc: "rhi_core_destroy_buffer", cdecl.} =
  destroyBuffer(Buffer(buffer))

proc rhi_core_create_texture(device: uint32, desc: ptr RhiCoreTextureDesc,
                             initialData: pointer): uint32
  {.exportc: "rhi_core_create_texture", cdecl.} =
  if desc == nil: return 0
  uint32(createTexture(Device(device), toTextureDesc(desc[]), initialData))

proc rhi_core_destroy_texture(texture: uint32)
  {.exportc: "rhi_core_destroy_texture", cdecl.} =
  destroyTexture(Texture(texture))

proc rhi_core_texture_native(texture: uint32): uint
  {.exportc: "rhi_core_texture_native", cdecl.} =
  textureNative(Texture(texture))

proc rhi_core_create_render_target(device: uint32,
                                   desc: ptr RhiCoreRenderTargetDesc): uint32
  {.exportc: "rhi_core_create_render_target", cdecl.} =
  if desc == nil: return 0
  uint32(createRenderTarget(Device(device), toRenderTargetDesc(desc[])))

proc rhi_core_destroy_render_target(target: uint32)
  {.exportc: "rhi_core_destroy_render_target", cdecl.} =
  destroyRenderTarget(RenderTarget(target))

proc rhi_core_render_target_color(target: uint32): uint32
  {.exportc: "rhi_core_render_target_color", cdecl.} =
  uint32(colorTexture(RenderTarget(target)))

proc rhi_core_render_target_depth(target: uint32): uint32
  {.exportc: "rhi_core_render_target_depth", cdecl.} =
  uint32(depthTexture(RenderTarget(target)))

proc rhi_core_render_target_resolve(target: uint32): uint32
  {.exportc: "rhi_core_render_target_resolve", cdecl.} =
  uint32(resolveTexture(RenderTarget(target)))

proc rhi_core_render_target_resolve_now(target: uint32): cint
  {.exportc: "rhi_core_render_target_resolve_now", cdecl.} =
  # The header names this rhi_core_render_target_resolve; the Nim proc keeps
  # the distinction from the resolve-texture getter in its Nim name only.
  cint(if resolve(RenderTarget(target)): 1 else: 0)

proc rhi_core_render_target_native(target: uint32): uint
  {.exportc: "rhi_core_render_target_native", cdecl.} =
  renderTargetNative(RenderTarget(target))

proc rhi_core_render_target_resolve_native(target: uint32): uint
  {.exportc: "rhi_core_render_target_resolve_native", cdecl.} =
  renderTargetResolveNative(RenderTarget(target))

proc rhi_core_create_shader(device: uint32, desc: ptr RhiCoreShaderDesc): uint32
  {.exportc: "rhi_core_create_shader", cdecl.} =
  if desc == nil: return 0
  uint32(createShader(Device(device), toShaderDesc(desc[])))

proc rhi_core_destroy_shader(shader: uint32)
  {.exportc: "rhi_core_destroy_shader", cdecl.} =
  destroyShader(Shader(shader))

proc rhi_core_create_pipeline(device: uint32,
                              desc: ptr RhiCorePipelineDesc): uint32
  {.exportc: "rhi_core_create_pipeline", cdecl.} =
  if desc == nil: return 0
  uint32(createPipeline(Device(device), toPipelineDesc(desc[])))

proc rhi_core_destroy_pipeline(pipeline: uint32)
  {.exportc: "rhi_core_destroy_pipeline", cdecl.} =
  destroyPipeline(Pipeline(pipeline))

proc rhi_core_read_texture(device: uint32, texture: uint32, outData: pointer,
                           outSize: csize_t): cint
  {.exportc: "rhi_core_read_texture", cdecl.} =
  cint(if readTexture(Device(device), Texture(texture), outData,
                      int(outSize)): 1 else: 0)

proc rhi_core_present(device: uint32, texture: uint32): cint
  {.exportc: "rhi_core_present", cdecl.} =
  cint(if present(Device(device), Texture(texture)): 1 else: 0)

proc rhi_core_create_command_list(device: uint32): uint32
  {.exportc: "rhi_core_create_command_list", cdecl.} =
  uint32(createCommandList(Device(device)))

proc rhi_core_destroy_command_list(list: uint32)
  {.exportc: "rhi_core_destroy_command_list", cdecl.} =
  destroyCommandList(CommandList(list))

proc rhi_core_cmd_begin(list: uint32)
  {.exportc: "rhi_core_cmd_begin", cdecl.} =
  cmdBegin(CommandList(list))

proc rhi_core_cmd_end(list: uint32)
  {.exportc: "rhi_core_cmd_end", cdecl.} =
  cmdEnd(CommandList(list))

proc rhi_core_cmd_begin_pass(list: uint32, desc: ptr RhiCoreRenderPassDesc)
  {.exportc: "rhi_core_cmd_begin_pass", cdecl.} =
  if desc != nil: cmdBeginPass(CommandList(list), toRenderPassDesc(desc[]))

proc rhi_core_cmd_end_pass(list: uint32)
  {.exportc: "rhi_core_cmd_end_pass", cdecl.} =
  cmdEndPass(CommandList(list))

proc rhi_core_cmd_set_scissor(list, x, y, width, height: uint32)
  {.exportc: "rhi_core_cmd_set_scissor", cdecl.} =
  cmdSetScissor(CommandList(list), x, y, width, height)

proc rhi_core_cmd_set_viewport(list: uint32, viewport: ptr RhiCoreViewport)
  {.exportc: "rhi_core_cmd_set_viewport", cdecl.} =
  if viewport != nil: cmdSetViewport(CommandList(list), toViewport(viewport[]))

proc rhi_core_cmd_bind_pipeline(list: uint32, pipeline: uint32)
  {.exportc: "rhi_core_cmd_bind_pipeline", cdecl.} =
  cmdBindPipeline(CommandList(list), Pipeline(pipeline))

proc rhi_core_cmd_bind_vertex_buffer(list: uint32, buffer: uint32)
  {.exportc: "rhi_core_cmd_bind_vertex_buffer", cdecl.} =
  cmdBindVertexBuffer(CommandList(list), Buffer(buffer))

proc rhi_core_cmd_bind_index_buffer(list: uint32, buffer: uint32)
  {.exportc: "rhi_core_cmd_bind_index_buffer", cdecl.} =
  cmdBindIndexBuffer(CommandList(list), Buffer(buffer))

proc rhi_core_cmd_bind_uniform_buffer(list: uint32, slot: uint32,
                                     buffer: uint32, offset, size: uint64)
  {.exportc: "rhi_core_cmd_bind_uniform_buffer", cdecl.} =
  cmdBindUniformBuffer(CommandList(list), slot, Buffer(buffer), offset, size)

proc rhi_core_cmd_bind_texture(list: uint32, slot: uint32, texture: uint32)
  {.exportc: "rhi_core_cmd_bind_texture", cdecl.} =
  cmdBindTexture(CommandList(list), slot, Texture(texture))

proc rhi_core_cmd_bind_uniform_buffer_set(list, setIndex, slot, buffer: uint32,
                                        offset, size: uint64)
  {.exportc: "rhi_core_cmd_bind_uniform_buffer_set", cdecl.} =
  cmdBindUniformBufferSet(CommandList(list), setIndex, slot, Buffer(buffer),
                          offset, size)

proc rhi_core_cmd_bind_texture_set(list, setIndex, slot, texture: uint32)
  {.exportc: "rhi_core_cmd_bind_texture_set", cdecl.} =
  cmdBindTextureSet(CommandList(list), setIndex, slot, Texture(texture))

proc rhi_core_cmd_draw(list: uint32, vertexCount: uint32, firstVertex: uint32)
  {.exportc: "rhi_core_cmd_draw", cdecl.} =
  cmdDraw(CommandList(list), vertexCount, firstVertex)

proc rhi_core_cmd_draw_indexed(list: uint32, indexCount: uint32,
                              firstIndex: uint32)
  {.exportc: "rhi_core_cmd_draw_indexed", cdecl.} =
  cmdDrawIndexed(CommandList(list), indexCount, firstIndex)

proc rhi_core_submit(device: uint32, list: uint32)
  {.exportc: "rhi_core_submit", cdecl.} =
  submit(Device(device), CommandList(list))
