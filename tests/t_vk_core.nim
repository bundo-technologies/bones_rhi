## Host checks for the Vulkan core backend (src/rhi_vk.nim).
##
## The Vulkan counterpart of tests/t_gl.nim: creates a core device on the
## shared Vulkan backend, then exercises a vertex/index/uniform buffer, a
## texture upload, a render target, an indexed draw through a pipeline with
## descriptor bindings (uniform buffer + sampler) and a readback.
##
## Skips with exit 0 when no Vulkan device is available.

import rhi_core
import rhi_vk
import vk_core_shaders

let device = createVulkanCoreDevice()
if uint32(device) == 0:
  echo "t_vk_core: SKIP (no Vulkan device)"
  quit(0)
doAssert backend(device) == beVulkan
doAssert maxTextureSize(device) > 0
echo "t_vk_core: device: ", deviceName(device), " (", apiVersion(device), ")"

# --- buffers ---------------------------------------------------------------
# A full-screen triangle in clip space.
var vertices = [-1.0'f32, -1.0'f32, 3.0'f32, -1.0'f32, -1.0'f32, 3.0'f32]
let vertexBuffer = createBuffer(device, BufferDesc(
  size: uint64(sizeof(vertices)), usage: buVertex), addr vertices[0])
doAssert uint32(vertexBuffer) != 0
doAssert bufferSize(vertexBuffer) == uint64(sizeof(vertices))
doAssert bufferNative(vertexBuffer) != 0

var indices = [0'u32, 1'u32, 2'u32]
let indexBuffer = createBuffer(device, BufferDesc(
  size: uint64(sizeof(indices)), usage: buIndex), addr indices[0])
doAssert uint32(indexBuffer) != 0

var tint = [1.0'f32, 0.5'f32, 0.25'f32, 1.0'f32]
let uniformBuffer = createBuffer(device, BufferDesc(
  size: uint64(sizeof(tint)), usage: buUniform), addr tint[0])
doAssert uint32(uniformBuffer) != 0
# Update is the supported way to touch a uniform buffer between submissions.
var tint2 = [1.0'f32, 0.5'f32, 0.25'f32, 1.0'f32]
updateBuffer(device, uniformBuffer, addr tint2[0], uint64(sizeof(tint2)))

# --- texture --------------------------------------------------------------
var texels = [0xFFFFFFFF'u32, 0xFFFFFFFF'u32, 0xFFFFFFFF'u32, 0xFFFFFFFF'u32]
let texture = createTexture(device, TextureDesc(
  width: 2, height: 2, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
  minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
  sampleCount: 1), addr texels[0])
doAssert uint32(texture) != 0
doAssert textureNative(texture) != 0
# Creation without data is allowed; sampling it needs a prior upload (the
# engine's documented limitation).
let bareTexture = createTexture(device, TextureDesc(
  width: 2, height: 2, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
  sampleCount: 1))
doAssert uint32(bareTexture) != 0
destroyTexture(bareTexture)

# --- shaders + pipeline ---------------------------------------------------
let vertexShader = createShader(device, ShaderDesc(
  stage: ssVertex, spirv: unsafeAddr CoreVertSpv[0],
  spirvSize: CoreVertSpv.len * sizeof(uint32), entryPoint: "main"))
doAssert uint32(vertexShader) != 0
let fragmentShader = createShader(device, ShaderDesc(
  stage: ssFragment, spirv: unsafeAddr CoreFragSpv[0],
  spirvSize: CoreFragSpv.len * sizeof(uint32), entryPoint: "main"))
doAssert uint32(fragmentShader) != 0
doAssert shaderStage(vertexShader) == ssVertex

let pipeline = createPipeline(device, PipelineDesc(
  vertexShader: vertexShader, fragmentShader: fragmentShader,
  vertexLayout: VertexLayout(stride: 8, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32Float, offset: 0)]),
  topology: tpTriangleList, cullMode: cmNone,
  frontFace: ffCounterClockwise, depthTest: false, depthWrite: false,
  depthCompare: coLess, blendMode: bmOpaque, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtUndefined,
  descriptorBindings: @[
    DescriptorBinding(binding: 0, `type`: dtUniformBuffer,
                      stages: ShaderStageFragment),
    DescriptorBinding(binding: 1, `type`: dtTexture,
                      stages: ShaderStageFragment)]))
doAssert uint32(pipeline) != 0

# --- render target + draw + readback --------------------------------------
const Size = 32
let target = createRenderTarget(device, RenderTargetDesc(
  width: Size, height: Size, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtUndefined, sampleCount: 1))
doAssert uint32(target) != 0
# Dynamic rendering has no framebuffer object: the native handle is 0.
doAssert renderTargetNative(target) == 0
doAssert resolve(target)
let color = colorTexture(target)
doAssert uint32(color) != 0

# Multisampled targets are resolved into a single-sampled texture (B1).
let msaaTarget = createRenderTarget(device, RenderTargetDesc(
  width: Size, height: Size, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtUndefined, sampleCount: 4))
doAssert uint32(msaaTarget) != 0
doAssert renderTargetDesc(msaaTarget).sampleCount == 4

let list = createCommandList(device)
doAssert uint32(list) != 0
cmdBegin(list)
cmdBeginPass(list, RenderPassDesc(
  colorTarget: color, colorLoadOp: loClear, colorStoreOp: soStore,
  depthLoadOp: loDontCare, depthStoreOp: soDontCare,
  clear: ClearValue(r: 0, g: 0, b: 0, a: 1)))
cmdBindPipeline(list, pipeline)
cmdBindVertexBuffer(list, vertexBuffer)
cmdBindIndexBuffer(list, indexBuffer)
cmdBindUniformBuffer(list, 0, uniformBuffer, 0, uint64(sizeof(tint)))
cmdBindTexture(list, 1, texture)
cmdDrawIndexed(list, 3)
cmdEndPass(list)
cmdEnd(list)
submit(device, list)

var pixels: array[Size * Size * 4, uint8]
doAssert readTexture(device, color, addr pixels[0], pixels.len)
let center = ((Size div 2) * Size + Size div 2) * 4
# White texel times the tint (1.0, 0.5, 0.25): 255, 128, 64.
doAssert abs(int(pixels[center]) - 255) <= 1, "R=" & $pixels[center]
doAssert abs(int(pixels[center + 1]) - 128) <= 1, "G=" & $pixels[center + 1]
doAssert abs(int(pixels[center + 2]) - 64) <= 1, "B=" & $pixels[center + 2]
doAssert pixels[center + 3] == 255

# The same scene into the 4x target, then resolve and read the resolve image.
let msaaColor = colorTexture(msaaTarget)
let msaaResolve = resolveTexture(msaaTarget)
doAssert uint32(msaaResolve) != 0
cmdBegin(list)
cmdBeginPass(list, RenderPassDesc(
  colorTarget: msaaColor, colorLoadOp: loClear, colorStoreOp: soStore,
  depthLoadOp: loDontCare, depthStoreOp: soDontCare,
  clear: ClearValue(r: 0, g: 0, b: 0, a: 1)))
cmdBindPipeline(list, pipeline)
cmdBindVertexBuffer(list, vertexBuffer)
cmdBindIndexBuffer(list, indexBuffer)
cmdBindUniformBuffer(list, 0, uniformBuffer, 0, uint64(sizeof(tint)))
cmdBindTexture(list, 1, texture)
cmdDrawIndexed(list, 3)
cmdEndPass(list)
cmdEnd(list)
submit(device, list)
doAssert resolve(msaaTarget)
var msaaPixels: array[Size * Size * 4, uint8]
doAssert readTexture(device, msaaResolve, addr msaaPixels[0], msaaPixels.len)
doAssert abs(int(msaaPixels[center]) - 255) <= 1
doAssert abs(int(msaaPixels[center + 1]) - 128) <= 1
doAssert abs(int(msaaPixels[center + 2]) - 64) <= 1

# Sampling a render target read back earlier: the colour texture is in an
# attachment layout, so binding it must transition it to shader-readable.
let sampledTarget = createRenderTarget(device, RenderTargetDesc(
  width: Size, height: Size, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtUndefined, sampleCount: 4))
doAssert uint32(sampledTarget) != 0
let sampledColor = colorTexture(sampledTarget)
let sampledResolve = resolveTexture(sampledTarget)
var whiteTint = [1.0'f32, 1.0, 1.0, 1.0]
let whiteUniform = createBuffer(device, BufferDesc(
  size: uint64(sizeof(whiteTint)), usage: buUniform), addr whiteTint[0])
cmdBegin(list)
cmdBeginPass(list, RenderPassDesc(
  colorTarget: sampledColor, colorLoadOp: loClear, colorStoreOp: soStore,
  depthLoadOp: loDontCare, depthStoreOp: soDontCare,
  clear: ClearValue(r: 0, g: 0, b: 0, a: 1)))
cmdBindPipeline(list, pipeline)
cmdBindVertexBuffer(list, vertexBuffer)
cmdBindIndexBuffer(list, indexBuffer)
cmdBindUniformBuffer(list, 0, whiteUniform, 0, uint64(sizeof(whiteTint)))
cmdBindTexture(list, 1, color)
cmdDrawIndexed(list, 3)
cmdEndPass(list)
cmdEnd(list)
submit(device, list)
doAssert resolve(sampledTarget)
var sampledPixels: array[Size * Size * 4, uint8]
doAssert readTexture(device, sampledResolve, addr sampledPixels[0],
                     sampledPixels.len)
doAssert abs(int(sampledPixels[center]) - 255) <= 1
doAssert abs(int(sampledPixels[center + 1]) - 128) <= 1
doAssert abs(int(sampledPixels[center + 2]) - 64) <= 1

waitIdle(device)
destroyCommandList(list)
destroyRenderTarget(target)
destroyRenderTarget(msaaTarget)
destroyRenderTarget(sampledTarget)
destroyBuffer(whiteUniform)
destroyPipeline(pipeline)
destroyShader(vertexShader)
destroyShader(fragmentShader)
destroyTexture(texture)
destroyBuffer(uniformBuffer)
destroyBuffer(indexBuffer)
destroyBuffer(vertexBuffer)
destroyDevice(device)
echo "t_vk_core: Vulkan core backend checks OK"
