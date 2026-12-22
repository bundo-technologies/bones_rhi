## Vulkan core backend.
##
## Port of bones-engine's graphics/rhi/rhi_vulkan.cpp onto the bones_rhi core
## contract (rhi_core.nim / bindings/rhi_core.h). The Vulkan instance/device is
## shared with the 2D Vulkan backend in rhi_vk_device.nim: if a 2D device is
## already initialised this backend wraps it, otherwise it initialises one
## (with its own arena) and owns it until the core device is destroyed.
##
## The engine's documented limits are kept: RGBA8 upload/readback, one
## descriptor set per draw (up to 1024 draws per command list), synchronous
## single-threaded submission, no multisampled resolve (create it with
## sampleCount 1), and sampled textures must carry initial data.
##
## Divergences: this backend can also present through the 2D swapchain (the
## device's present path stays available), and it shares the instance instead
## of creating a second one.

import rhi_core
import rhi_vk_api
import rhi_vk_device

const
  CoreArenaSize = 16 * 1024 * 1024
  CoreMaxCommands = 1024

proc offsetPtr[T](p: ptr T, offset: int): ptr T =
  cast[ptr T](cast[uint](p) + uint(offset))

proc logVulkan(message: string, code: VkResult = 0) =
  stderr.writeLine("[Vulkan] " & message & " (VkResult " & $code & ")")

proc findMemoryType(typeBits: uint32, properties: uint32): uint32 =
  var memoryProperties: VkPhysicalDeviceMemoryProperties
  vkGetPhysicalDeviceMemoryProperties(bvkPhysicalHandle(),
                                      addr memoryProperties)
  for i in 0 ..< int(memoryProperties.memoryTypeCount):
    if (typeBits and (1'u32 shl i)) != 0 and
       (memoryProperties.memoryTypes[i].propertyFlags and properties) ==
         properties:
      return uint32(i)
  uint32.high

proc createHostBuffer(size: uint64, usage: uint32, buffer: ptr VkBuffer,
                      memory: ptr VkDeviceMemory,
                      mapped: ptr pointer): bool =
  var info: VkBufferCreateInfo
  info.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
  info.size = size
  info.usage = usage
  info.sharingMode = VK_SHARING_MODE_EXCLUSIVE
  if vkCreateBuffer(bvkDeviceHandle(), addr info, nil, buffer) != VK_SUCCESS:
    logVulkan("vkCreateBuffer failed")
    return false
  var requirements: VkMemoryRequirements
  vkGetBufferMemoryRequirements(bvkDeviceHandle(), buffer[], addr requirements)
  let memoryType = findMemoryType(requirements.memoryTypeBits,
    uint32(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) or
    uint32(VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
  if memoryType == uint32.high:
    vkDestroyBuffer(bvkDeviceHandle(), buffer[], nil)
    buffer[] = nil
    return false
  var allocateInfo: VkMemoryAllocateInfo
  allocateInfo.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
  allocateInfo.allocationSize = requirements.size
  allocateInfo.memoryTypeIndex = memoryType
  if vkAllocateMemory(bvkDeviceHandle(), addr allocateInfo, nil,
                      memory) != VK_SUCCESS:
    logVulkan("vkAllocateMemory failed")
    vkDestroyBuffer(bvkDeviceHandle(), buffer[], nil)
    buffer[] = nil
    return false
  if vkBindBufferMemory(bvkDeviceHandle(), buffer[], memory[], 0) != VK_SUCCESS:
    logVulkan("vkBindBufferMemory failed")
    vkDestroyBuffer(bvkDeviceHandle(), buffer[], nil)
    vkFreeMemory(bvkDeviceHandle(), memory[], nil)
    buffer[] = nil
    memory[] = nil
    return false
  if mapped != nil:
    if vkMapMemory(bvkDeviceHandle(), memory[], 0, size, 0, mapped) !=
         VK_SUCCESS:
      logVulkan("vkMapMemory failed")
      mapped[] = nil
  true

proc transitionImage(command: VkCommandBuffer, image: VkImage, aspect: uint32,
                     oldLayout, newLayout: cint, srcAccess,
                     dstAccess: uint32) =
  var barrier: VkImageMemoryBarrier
  barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
  barrier.oldLayout = oldLayout
  barrier.newLayout = newLayout
  barrier.srcQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.dstQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.image = image
  barrier.subresourceRange.aspectMask = aspect
  barrier.subresourceRange.baseMipLevel = 0
  barrier.subresourceRange.levelCount = 1
  barrier.subresourceRange.baseArrayLayer = 0
  barrier.subresourceRange.layerCount = 1
  barrier.srcAccessMask = srcAccess
  barrier.dstAccessMask = dstAccess
  vkCmdPipelineBarrier(command, uint32(VK_PIPELINE_STAGE_ALL_COMMANDS_BIT),
                       uint32(VK_PIPELINE_STAGE_ALL_COMMANDS_BIT), 0, 0, nil,
                       0, nil, 1, addr barrier)

proc toVkShaderStageFlags(stages: uint32): uint32 =
  if (stages and ShaderStageVertex) != 0: result = result or uint32(VK_SHADER_STAGE_VERTEX_BIT)
  if (stages and ShaderStageFragment) != 0: result = result or uint32(VK_SHADER_STAGE_FRAGMENT_BIT)
  if (stages and ShaderStageCompute) != 0: result = result or uint32(VK_SHADER_STAGE_COMPUTE_BIT)
  if result == 0: result = uint32(VK_SHADER_STAGE_ALL_GRAPHICS)

proc getBufferUsage(usage: BufferUsage): uint32 =
  case usage
  of buIndex:
    uint32(VK_BUFFER_USAGE_INDEX_BUFFER_BIT) or uint32(VK_BUFFER_USAGE_TRANSFER_DST_BIT)
  of buUniform:
    uint32(VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT)
  else:
    uint32(VK_BUFFER_USAGE_VERTEX_BUFFER_BIT) or uint32(VK_BUFFER_USAGE_TRANSFER_DST_BIT)

proc getTextureFormat(format: Format, outFormat: var VkFormat,
                      outAspect: var uint32): bool =
  case format
  of fmtR8Unorm:
    outFormat = VkFormat(VK_FORMAT_R8_UNORM)
    outAspect = uint32(VK_IMAGE_ASPECT_COLOR_BIT); true
  of fmtR8G8B8A8Unorm:
    outFormat = VkFormat(VK_FORMAT_R8G8B8A8_UNORM)
    outAspect = uint32(VK_IMAGE_ASPECT_COLOR_BIT); true
  of fmtR8G8B8A8Srgb:
    outFormat = VkFormat(VK_FORMAT_R8G8B8A8_SRGB)
    outAspect = uint32(VK_IMAGE_ASPECT_COLOR_BIT); true
  of fmtB8G8R8A8Unorm:
    outFormat = VkFormat(VK_FORMAT_B8G8R8A8_UNORM)
    outAspect = uint32(VK_IMAGE_ASPECT_COLOR_BIT); true
  of fmtR32Float:
    outFormat = VkFormat(VK_FORMAT_R32_SFLOAT)
    outAspect = uint32(VK_IMAGE_ASPECT_COLOR_BIT); true
  of fmtD24UnormS8UInt:
    outFormat = VkFormat(VK_FORMAT_D24_UNORM_S8_UINT)
    outAspect = uint32(VK_IMAGE_ASPECT_DEPTH_BIT) or
                uint32(VK_IMAGE_ASPECT_STENCIL_BIT); true
  of fmtD32Float:
    outFormat = VkFormat(VK_FORMAT_D32_SFLOAT)
    outAspect = uint32(VK_IMAGE_ASPECT_DEPTH_BIT); true
  else:
    false

proc getVertexFormat(format: Format, outFormat: var VkFormat): bool =
  case format
  of fmtR32Float:
    outFormat = VkFormat(VK_FORMAT_R32_SFLOAT); true
  of fmtR32G32Float:
    outFormat = VkFormat(VK_FORMAT_R32G32_SFLOAT); true
  of fmtR32G32B32Float:
    outFormat = VkFormat(VK_FORMAT_R32G32B32_SFLOAT); true
  of fmtR32G32B32A32Float:
    outFormat = VkFormat(VK_FORMAT_R32G32B32A32_SFLOAT); true
  of fmtR32G32B32A32UInt:
    outFormat = VkFormat(VK_FORMAT_R32G32B32A32_UINT); true
  of fmtR32UInt:
    outFormat = VkFormat(VK_FORMAT_R32_UINT); true
  else:
    false

type
  ImmediateRecord = proc(cmd: VkCommandBuffer) {.closure.}

  VkCoreDevice = ref object of CoreDevice
    ownsDevice: bool
    arena: pointer
    uploadPool: VkCommandPool
    uploadCommandBuffer: VkCommandBuffer

  VkCoreBuffer = ref object of CoreBuffer
    buffer: VkBuffer
    memory: VkDeviceMemory
    mapped: pointer
    usage: BufferUsage

  VkCoreTexture = ref object of CoreTexture
    image: VkImage
    memory: VkDeviceMemory
    view: VkImageView
    sampler: VkSampler
    aspect: uint32
    layout: cint
    samples: uint32

  VkCoreRenderTarget = ref object of CoreRenderTarget
    device: VkCoreDevice
    color: CoreTexture
    depth: CoreTexture
    resolve: CoreTexture

  VkCoreShader = ref object of CoreShader
    module: VkShaderModule
    entryPoint: string

  VkCorePipeline = ref object of CorePipeline
    pipeline: VkPipeline
    layout: VkPipelineLayout
    setLayouts: array[4, VkDescriptorSetLayout]
    setCount: int
    desc: PipelineDesc

  UniformBinding = object
    setIndex: uint32
    slot: uint32
    buffer: VkBuffer
    offset: uint64
    size: uint64

  TextureBinding = object
    setIndex: uint32
    slot: uint32
    texture: VkCoreTexture

  VkCoreCommandList = ref object of CoreCommandList
    pool: VkCommandPool
    commandBuffer: VkCommandBuffer
    descriptorPool: VkDescriptorPool
    pipeline: VkCorePipeline
    vertexBuffer: VkBuffer
    indexBuffer: VkBuffer
    viewport: Viewport
    recording: bool
    inPass: bool
    ready: bool
    uniformBindings: seq[UniformBinding]
    textureBindings: seq[TextureBinding]
    passColor: VkCoreTexture
    passDepth: VkCoreTexture
    passColors: array[4, VkCoreTexture]
    passColorCount: int

# ---------------------------------------------------------------------------
# Device
# ---------------------------------------------------------------------------

proc apiVersionString(version: uint32): string =
  "Vulkan " & $((version shr 22) and 0x7f) & "." &
  $((version shr 12) and 0x3ff) & "." & $(version and 0xfff)

proc immediateSubmit(d: VkCoreDevice, record: ImmediateRecord): bool =
  if d.uploadCommandBuffer == nil:
    return false
  if vkResetCommandBuffer(d.uploadCommandBuffer, 0) != VK_SUCCESS:
    return false
  var beginInfo: VkCommandBufferBeginInfo
  beginInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
  beginInfo.flags = uint32(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  if vkBeginCommandBuffer(d.uploadCommandBuffer, addr beginInfo) != VK_SUCCESS:
    return false
  record(d.uploadCommandBuffer)
  if vkEndCommandBuffer(d.uploadCommandBuffer) != VK_SUCCESS:
    return false
  var fenceInfo: VkFenceCreateInfo
  fenceInfo.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO
  var fence: VkFence
  if vkCreateFence(bvkDeviceHandle(), addr fenceInfo, nil, addr fence) !=
       VK_SUCCESS:
    return false
  var submit: VkSubmitInfo
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO
  submit.commandBufferCount = 1
  submit.pCommandBuffers = addr d.uploadCommandBuffer
  var code = vkQueueSubmit(bvkQueueHandle(), 1, addr submit, fence)
  if code == VK_SUCCESS:
    code = vkWaitForFences(bvkDeviceHandle(), 1, addr fence,
                          uint32(VK_TRUE), uint64.high)
  vkDestroyFence(bvkDeviceHandle(), fence, nil)
  code == VK_SUCCESS

proc createVulkanCoreDevice*(): Device =
  ## Creates a core device on the shared Vulkan backend, initialising the 2D
  ## device first when nothing did it yet.
  var owns = false
  var arena: pointer
  if not bvkDeviceInitialized():
    arena = alloc0(CoreArenaSize)
    if arena == nil:
      return Device(0)
    if not bvkEnsureInit(64, 64, arena, CoreArenaSize):
      dealloc arena
      return Device(0)
    owns = true

  var properties: VkPhysicalDeviceProperties
  vkGetPhysicalDeviceProperties(bvkPhysicalHandle(), addr properties)
  let d = VkCoreDevice(
    backend: beVulkan,
    deviceName: $cast[cstring](addr properties.deviceName[0]),
    apiVersion: apiVersionString(properties.apiVersion),
    maxTextureSize: int(properties.limits.maxImageDimension2D),
    ownsDevice: owns, arena: arena)

  var poolInfo: VkCommandPoolCreateInfo
  poolInfo.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
  poolInfo.flags = uint32(VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT)
  poolInfo.queueFamilyIndex = bvkQueueFamilyIndex()
  if vkCreateCommandPool(bvkDeviceHandle(), addr poolInfo, nil,
                         addr d.uploadPool) != VK_SUCCESS:
    logVulkan("vkCreateCommandPool failed")
    return Device(0)
  var allocateInfo: VkCommandBufferAllocateInfo
  allocateInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
  allocateInfo.commandPool = d.uploadPool
  allocateInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
  allocateInfo.commandBufferCount = 1
  if vkAllocateCommandBuffers(bvkDeviceHandle(), addr allocateInfo,
                             addr d.uploadCommandBuffer) != VK_SUCCESS:
    logVulkan("vkAllocateCommandBuffers failed")
    return Device(0)
  registerDevice(d)

proc rhi_core_vk_create_device(): uint32
  {.exportc: "rhi_core_vk_create_device", cdecl.} =
  uint32(createVulkanCoreDevice())

method backendName*(d: VkCoreDevice): string = d.deviceName
method apiVersionStr*(d: VkCoreDevice): string = d.apiVersion
method maxTexSize*(d: VkCoreDevice): int = d.maxTextureSize

method waitIdle*(d: VkCoreDevice) =
  discard vkDeviceWaitIdle(bvkDeviceHandle())

method releaseDevice*(d: VkCoreDevice) =
  discard vkDeviceWaitIdle(bvkDeviceHandle())
  if d.uploadPool != nil:
    vkDestroyCommandPool(bvkDeviceHandle(), d.uploadPool, nil)
    d.uploadPool = nil
  if d.ownsDevice:
    bvkShutdownShared()
    if d.arena != nil:
      dealloc(d.arena)
      d.arena = nil
    d.ownsDevice = false

# ---------------------------------------------------------------------------
# Buffers
# ---------------------------------------------------------------------------

method createBuffer*(d: VkCoreDevice, desc: BufferDesc,
                     initialData: pointer): CoreBuffer =
  if desc.size == 0: return nil
  var buffer: VkBuffer
  var memory: VkDeviceMemory
  var mapped: pointer
  if not createHostBuffer(desc.size, getBufferUsage(desc.usage), addr buffer,
                          addr memory, addr mapped):
    return nil
  if initialData != nil and mapped == nil:
    vkDestroyBuffer(bvkDeviceHandle(), buffer, nil)
    vkFreeMemory(bvkDeviceHandle(), memory, nil)
    return nil
  if initialData != nil:
    copyMem(mapped, initialData, int(desc.size))
  VkCoreBuffer(size: desc.size, buffer: buffer, memory: memory,
               mapped: mapped, usage: desc.usage)

method updateBuffer*(d: VkCoreDevice, b: CoreBuffer, data: pointer,
                     size, offset: uint64) =
  let buffer = VkCoreBuffer(b)
  if buffer == nil or buffer.mapped == nil or data == nil or size == 0 or
     offset + size > buffer.size:
    return
  copyMem(offsetPtr(cast[ptr uint8](buffer.mapped), int(offset)), data, int(size))

method releaseBuffer*(b: VkCoreBuffer) =
  if b == nil:
    return
  if b.mapped != nil:
    vkUnmapMemory(bvkDeviceHandle(), b.memory)
    b.mapped = nil
  if b.buffer != nil:
    vkDestroyBuffer(bvkDeviceHandle(), b.buffer, nil)
    b.buffer = nil
  if b.memory != nil:
    vkFreeMemory(bvkDeviceHandle(), b.memory, nil)
    b.memory = nil

proc destroyTexture(t: VkCoreTexture)

method releaseTexture*(t: VkCoreTexture) =
  destroyTexture(t)

method releaseShader*(s: VkCoreShader) =
  if s != nil and s.module != nil:
    vkDestroyShaderModule(bvkDeviceHandle(), s.module, nil)
    s.module = nil

method releasePipeline*(p: VkCorePipeline) =
  if p == nil:
    return
  if p.pipeline != nil:
    vkDestroyPipeline(bvkDeviceHandle(), p.pipeline, nil)
    p.pipeline = nil
  if p.layout != nil:
    vkDestroyPipelineLayout(bvkDeviceHandle(), p.layout, nil)
    p.layout = nil
  for i in 0 ..< p.setCount:
    if p.setLayouts[i] != nil:
      vkDestroyDescriptorSetLayout(bvkDeviceHandle(), p.setLayouts[i], nil)
      p.setLayouts[i] = nil

method releaseCommandList*(cl: VkCoreCommandList) =
  if cl == nil:
    return
  if cl.descriptorPool != nil:
    vkDestroyDescriptorPool(bvkDeviceHandle(), cl.descriptorPool, nil)
    cl.descriptorPool = nil
  if cl.pool != nil:
    vkDestroyCommandPool(bvkDeviceHandle(), cl.pool, nil)
    cl.pool = nil

method bufferSize*(b: VkCoreBuffer): uint64 = b.size
method bufferNative*(b: VkCoreBuffer): uint = cast[uint](b.buffer)

# ---------------------------------------------------------------------------
# Textures
# ---------------------------------------------------------------------------

proc destroyTexture(t: VkCoreTexture) =
  if t == nil: return
  if t.sampler != nil: vkDestroySampler(bvkDeviceHandle(), t.sampler, nil)
  if t.view != nil: vkDestroyImageView(bvkDeviceHandle(), t.view, nil)
  if t.image != nil: vkDestroyImage(bvkDeviceHandle(), t.image, nil)
  if t.memory != nil: vkFreeMemory(bvkDeviceHandle(), t.memory, nil)
  t.sampler = nil; t.view = nil; t.image = nil; t.memory = nil

proc uploadTexture(d: VkCoreDevice, texture: VkCoreTexture,
                   data: pointer): bool =
  let desc = texture.desc
  # Four-byte colour formats share the same staging copy; BGRA is what the
  # 2D ABI's 0xAARRGGBB words mean on a little-endian host.
  if desc.format notin {fmtR8G8B8A8Unorm, fmtB8G8R8A8Unorm} or data == nil:
    return false
  let size = uint64(desc.width) * uint64(desc.height) * 4'u64
  var staging: VkBuffer
  var stagingMemory: VkDeviceMemory
  var mapped: pointer
  if not createHostBuffer(size, uint32(VK_BUFFER_USAGE_TRANSFER_SRC_BIT),
                          addr staging, addr stagingMemory, addr mapped):
    return false
  if mapped == nil:
    vkDestroyBuffer(bvkDeviceHandle(), staging, nil)
    vkFreeMemory(bvkDeviceHandle(), stagingMemory, nil)
    return false
  copyMem(mapped, data, int(size))
  vkUnmapMemory(bvkDeviceHandle(), stagingMemory)

  let uploaded = immediateSubmit(d, proc(cmd: VkCommandBuffer) =
    transitionImage(cmd, texture.image, texture.aspect, texture.layout,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL),
                    uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                    uint32(VK_ACCESS_TRANSFER_WRITE_BIT))
    var region: VkBufferImageCopy
    region.imageSubresource.aspectMask = texture.aspect
    region.imageSubresource.layerCount = 1
    region.imageExtent.width = desc.width
    region.imageExtent.height = desc.height
    region.imageExtent.depth = 1
    vkCmdCopyBufferToImage(cmd, staging, texture.image,
                          cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL), 1,
                          addr region)
    transitionImage(cmd, texture.image, texture.aspect,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL),
                    cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL),
                    uint32(VK_ACCESS_TRANSFER_WRITE_BIT),
                    uint32(VK_ACCESS_SHADER_READ_BIT)))
  texture.layout = cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
  vkDestroyBuffer(bvkDeviceHandle(), staging, nil)
  vkFreeMemory(bvkDeviceHandle(), stagingMemory, nil)
  uploaded

method createTexture*(d: VkCoreDevice, desc: TextureDesc,
                      initialData: pointer): CoreTexture =
  if desc.sampleCount == 0 or
     (desc.sampleCount > 1 and
      (desc.sampleCount and (desc.sampleCount - 1)) != 0):
    return nil
  if desc.sampleCount > 1 and initialData != nil:
    logVulkan("multisampled textures cannot be uploaded")
    return nil
  var format: VkFormat
  var aspect: uint32
  if desc.width == 0 or desc.height == 0 or
     not getTextureFormat(desc.format, format, aspect):
    return nil

  var usage = uint32(VK_IMAGE_USAGE_TRANSFER_SRC_BIT) or
              uint32(VK_IMAGE_USAGE_TRANSFER_DST_BIT)
  if hasTextureUsage(desc.usage, tuSampled):
    usage = usage or uint32(VK_IMAGE_USAGE_SAMPLED_BIT)
  if hasTextureUsage(desc.usage, tuRenderTarget):
    usage = usage or uint32(VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT)
  if hasTextureUsage(desc.usage, tuDepthStencil):
    usage = usage or uint32(VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT)

  var imageInfo: VkImageCreateInfo
  imageInfo.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
  imageInfo.imageType = VK_IMAGE_TYPE_2D
  imageInfo.format = format
  imageInfo.extent.width = desc.width
  imageInfo.extent.height = desc.height
  imageInfo.extent.depth = 1
  imageInfo.mipLevels = 1
  imageInfo.arrayLayers = 1
  imageInfo.samples = cint(desc.sampleCount)
  imageInfo.tiling = VK_IMAGE_TILING_OPTIMAL
  imageInfo.usage = usage
  imageInfo.sharingMode = VK_SHARING_MODE_EXCLUSIVE
  imageInfo.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED
  var image: VkImage
  if vkCreateImage(bvkDeviceHandle(), addr imageInfo, nil, addr image) !=
       VK_SUCCESS:
    logVulkan("vkCreateImage failed")
    return nil
  var requirements: VkMemoryRequirements
  vkGetImageMemoryRequirements(bvkDeviceHandle(), image, addr requirements)
  let memoryType = findMemoryType(requirements.memoryTypeBits,
                                  uint32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT))
  if memoryType == uint32.high:
    vkDestroyImage(bvkDeviceHandle(), image, nil)
    return nil
  var allocateInfo: VkMemoryAllocateInfo
  allocateInfo.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
  allocateInfo.allocationSize = requirements.size
  allocateInfo.memoryTypeIndex = memoryType
  var memory: VkDeviceMemory
  if vkAllocateMemory(bvkDeviceHandle(), addr allocateInfo, nil,
                      addr memory) != VK_SUCCESS:
    logVulkan("vkAllocateMemory failed")
    vkDestroyImage(bvkDeviceHandle(), image, nil)
    return nil
  if vkBindImageMemory(bvkDeviceHandle(), image, memory, 0) != VK_SUCCESS:
    logVulkan("vkBindImageMemory failed")
    vkDestroyImage(bvkDeviceHandle(), image, nil)
    vkFreeMemory(bvkDeviceHandle(), memory, nil)
    return nil

  var viewInfo: VkImageViewCreateInfo
  viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
  viewInfo.image = image
  viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D
  viewInfo.format = format
  viewInfo.subresourceRange.aspectMask = aspect
  viewInfo.subresourceRange.levelCount = 1
  viewInfo.subresourceRange.layerCount = 1
  var view: VkImageView
  if vkCreateImageView(bvkDeviceHandle(), addr viewInfo, nil, addr view) !=
       VK_SUCCESS:
    logVulkan("vkCreateImageView failed")
    vkDestroyImage(bvkDeviceHandle(), image, nil)
    vkFreeMemory(bvkDeviceHandle(), memory, nil)
    return nil

  var sampler: VkSampler
  if desc.sampleCount <= 1:
    var samplerInfo: VkSamplerCreateInfo
    samplerInfo.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO
    samplerInfo.magFilter =
      if desc.magFilter == fNearest: cint(VK_FILTER_NEAREST) else: cint(VK_FILTER_LINEAR)
    samplerInfo.minFilter =
      if desc.minFilter == fNearest: cint(VK_FILTER_NEAREST) else: cint(VK_FILTER_LINEAR)
    samplerInfo.addressModeU =
      if desc.wrap == wmRepeat: cint(VK_SAMPLER_ADDRESS_MODE_REPEAT)
      else: cint(VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE)
    samplerInfo.addressModeV = samplerInfo.addressModeU
    samplerInfo.addressModeW = samplerInfo.addressModeU
    samplerInfo.anisotropyEnable = uint32(VK_FALSE)
    samplerInfo.maxAnisotropy = 1.0'f32
    samplerInfo.borderColor = cint(VK_BORDER_COLOR_INT_OPAQUE_BLACK)
    samplerInfo.unnormalizedCoordinates = uint32(VK_FALSE)
    samplerInfo.compareEnable = uint32(VK_FALSE)
    samplerInfo.compareOp = cint(VK_COMPARE_OP_ALWAYS)
    samplerInfo.mipmapMode = cint(VK_SAMPLER_MIPMAP_MODE_LINEAR)
    samplerInfo.maxLod = 0.0'f32
    if vkCreateSampler(bvkDeviceHandle(), addr samplerInfo, nil,
                       addr sampler) != VK_SUCCESS:
      logVulkan("vkCreateSampler failed")
      vkDestroyImageView(bvkDeviceHandle(), view, nil)
      vkDestroyImage(bvkDeviceHandle(), image, nil)
      vkFreeMemory(bvkDeviceHandle(), memory, nil)
      return nil

  result = VkCoreTexture(image: image, memory: memory, view: view,
                         sampler: sampler, aspect: aspect,
                         layout: cint(VK_IMAGE_LAYOUT_UNDEFINED),
                         samples: desc.sampleCount)
  result.desc = desc
  if initialData != nil and not uploadTexture(d, VkCoreTexture(result),
                                             initialData):
    destroyTexture(VkCoreTexture(result))
    return nil

method textureDesc*(t: VkCoreTexture): TextureDesc = t.desc
method textureNative*(t: VkCoreTexture): uint = cast[uint](t.image)

# ---------------------------------------------------------------------------
# Render targets
# ---------------------------------------------------------------------------

method createRenderTarget*(d: VkCoreDevice,
                           desc: RenderTargetDesc): CoreRenderTarget =
  if desc.width == 0 or desc.height == 0 or desc.sampleCount == 0 or
     (desc.sampleCount > 1 and
      (desc.sampleCount and (desc.sampleCount - 1)) != 0):
    return nil
  var colorDesc = TextureDesc(
    width: desc.width, height: desc.height, format: desc.colorFormat,
    usage: uint32(tuRenderTarget) or uint32(tuSampled),
    sampleCount: desc.sampleCount, debugName: desc.debugName)
  let color = d.createTexture(colorDesc, nil)
  if color == nil: return nil
  var depth: CoreTexture
  if desc.depthFormat != fmtUndefined:
    var depthDesc = TextureDesc(
      width: desc.width, height: desc.height, format: desc.depthFormat,
      usage: uint32(tuDepthStencil), sampleCount: desc.sampleCount,
      debugName: desc.debugName)
    depth = d.createTexture(depthDesc, nil)
    if depth == nil: return nil
  var resolve: CoreTexture
  if desc.sampleCount > 1:
    var resolveDesc = colorDesc
    resolveDesc.sampleCount = 1
    resolve = d.createTexture(resolveDesc, nil)
    if resolve == nil: return nil
  result = VkCoreRenderTarget(device: d, color: color, depth: depth,
                             resolve: resolve)
  result.desc = desc

method rtDesc*(t: VkCoreRenderTarget): RenderTargetDesc = t.desc
method rtColor*(t: VkCoreRenderTarget): CoreTexture = t.color
method rtDepth*(t: VkCoreRenderTarget): CoreTexture = t.depth
method rtResolve*(t: VkCoreRenderTarget): CoreTexture = t.resolve
method rtResolveNow*(t: VkCoreRenderTarget): bool =
  ## Resolves the multisampled colour attachment into the single-sampled one.
  if t.desc.sampleCount <= 1:
    return true
  let color = VkCoreTexture(t.color)
  let resolveTexture = VkCoreTexture(t.resolve)
  if color == nil or resolveTexture == nil:
    return false
  let d = t.device
  if d == nil:
    return false
  result = immediateSubmit(d, proc(cmd: VkCommandBuffer) =
    transitionImage(cmd, color.image, color.aspect, color.layout,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
                    uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                    uint32(VK_ACCESS_TRANSFER_READ_BIT))
    transitionImage(cmd, resolveTexture.image, resolveTexture.aspect,
                    resolveTexture.layout,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL),
                    uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                    uint32(VK_ACCESS_TRANSFER_WRITE_BIT))
    var region: VkImageResolve
    region.srcSubresource.aspectMask = color.aspect
    region.srcSubresource.layerCount = 1
    region.dstSubresource.aspectMask = resolveTexture.aspect
    region.dstSubresource.layerCount = 1
    region.extent.width = t.desc.width
    region.extent.height = t.desc.height
    region.extent.depth = 1
    vkCmdResolveImage(cmd, color.image, cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
                      resolveTexture.image,
                      cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL), 1,
                      addr region)
    transitionImage(cmd, resolveTexture.image, resolveTexture.aspect,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL),
                    cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL),
                    uint32(VK_ACCESS_TRANSFER_WRITE_BIT),
                    uint32(VK_ACCESS_SHADER_READ_BIT)))
  color.layout = cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
  resolveTexture.layout = cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)

# ---------------------------------------------------------------------------
# Shaders and pipelines
# ---------------------------------------------------------------------------

method createShader*(d: VkCoreDevice, desc: ShaderDesc): CoreShader =
  if desc.spirv == nil or desc.spirvSize == 0 or desc.spirvSize mod 4 != 0:
    return nil
  if desc.stage != ssVertex and desc.stage != ssFragment:
    return nil
  var moduleInfo: VkShaderModuleCreateInfo
  moduleInfo.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO
  moduleInfo.codeSize = csize_t(desc.spirvSize)
  moduleInfo.pCode = cast[ptr uint32](desc.spirv)
  var module: VkShaderModule
  if vkCreateShaderModule(bvkDeviceHandle(), addr moduleInfo, nil,
                          addr module) != VK_SUCCESS:
    logVulkan("vkCreateShaderModule failed")
    return nil
  let entry = if desc.entryPoint.len > 0: desc.entryPoint else: "main"
  result = VkCoreShader(module: module, entryPoint: entry)
  result.stage = desc.stage

method shaderStage*(s: VkCoreShader): ShaderStage = s.stage

method createPipeline*(d: VkCoreDevice, desc: PipelineDesc): CorePipeline =
  let vertex = VkCoreShader(shaderObject(desc.vertexShader))
  let fragment = VkCoreShader(shaderObject(desc.fragmentShader))
  if vertex == nil or fragment == nil or vertex.module == nil or
     fragment.module == nil:
    return nil

  let colorFormats = colorFormatList(desc)
  var colorFormatArray: array[4, VkFormat]
  var colorFormatCount = 1
  if colorFormats.len > 0:
    colorFormatCount = colorFormats.len
    for i, format in colorFormats:
      var aspect: uint32
      if not getTextureFormat(format, colorFormatArray[i], aspect):
        return nil
  else:
    colorFormatArray[0] = VkFormat(VK_FORMAT_R8G8B8A8_UNORM)
  var depthFormat = VkFormat(VK_FORMAT_UNDEFINED)
  if desc.depthFormat != fmtUndefined:
    var depthAspect: uint32
    if not getTextureFormat(desc.depthFormat, depthFormat, depthAspect):
      return nil

  var setLayouts: array[4, VkDescriptorSetLayout]
  var setCount = 0
  for binding in desc.descriptorBindings:
    setCount = max(setCount, int(binding.setIndex) + 1)
  if desc.descriptorSetCount > 0:
    setCount = max(setCount, int(desc.descriptorSetCount))
  if setCount > 4:
    return nil
  for setIndex in 0 ..< setCount:
    var layoutBindings: seq[VkDescriptorSetLayoutBinding]
    for binding in desc.descriptorBindings:
      if int(binding.setIndex) != setIndex:
        continue
      var layoutBinding: VkDescriptorSetLayoutBinding
      layoutBinding.binding = binding.binding
      layoutBinding.descriptorType =
        if binding.`type` == dtTexture: cint(VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
        else: cint(VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER)
      layoutBinding.descriptorCount = 1
      layoutBinding.stageFlags = toVkShaderStageFlags(binding.stages)
      layoutBindings.add layoutBinding
    var setLayoutInfo: VkDescriptorSetLayoutCreateInfo
    setLayoutInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO
    setLayoutInfo.bindingCount = uint32(layoutBindings.len)
    if layoutBindings.len > 0:
      setLayoutInfo.pBindings = addr layoutBindings[0]
    if vkCreateDescriptorSetLayout(bvkDeviceHandle(), addr setLayoutInfo, nil,
                                   addr setLayouts[setIndex]) != VK_SUCCESS:
      logVulkan("vkCreateDescriptorSetLayout failed")
      return nil

  var layoutInfo: VkPipelineLayoutCreateInfo
  layoutInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO
  if setCount > 0:
    layoutInfo.setLayoutCount = uint32(setCount)
    layoutInfo.pSetLayouts = addr setLayouts[0]
  var layout: VkPipelineLayout
  if vkCreatePipelineLayout(bvkDeviceHandle(), addr layoutInfo, nil,
                            addr layout) != VK_SUCCESS:
    logVulkan("vkCreatePipelineLayout failed")
    return nil

  var stages: array[2, VkPipelineShaderStageCreateInfo]
  stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
  stages[0].stage = cint(VK_SHADER_STAGE_VERTEX_BIT)
  stages[0].module = vertex.module
  stages[0].pName = cstring(vertex.entryPoint)
  stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
  stages[1].stage = cint(VK_SHADER_STAGE_FRAGMENT_BIT)
  stages[1].module = fragment.module
  stages[1].pName = cstring(fragment.entryPoint)

  var binding: VkVertexInputBindingDescription
  binding.binding = 0
  binding.stride = desc.vertexLayout.stride
  binding.inputRate = cint(VK_VERTEX_INPUT_RATE_VERTEX)

  var attributes = newSeq[VkVertexInputAttributeDescription](
    desc.vertexLayout.attributes.len)
  for i, attribute in desc.vertexLayout.attributes:
    var format: VkFormat
    if not getVertexFormat(attribute.format, format):
      return nil
    attributes[i].location = attribute.location
    attributes[i].binding = 0
    attributes[i].format = format
    attributes[i].offset = attribute.offset

  var vertexInput: VkPipelineVertexInputStateCreateInfo
  vertexInput.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO
  vertexInput.vertexBindingDescriptionCount =
    if desc.vertexLayout.stride > 0: 1'u32 else: 0'u32
  vertexInput.pVertexBindingDescriptions =
    if desc.vertexLayout.stride > 0: addr binding else: nil
  vertexInput.vertexAttributeDescriptionCount = uint32(attributes.len)
  vertexInput.pVertexAttributeDescriptions =
    if attributes.len > 0: addr attributes[0] else: nil

  var topology = cint(VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST)
  case desc.topology
  of tpLineList: topology = cint(VK_PRIMITIVE_TOPOLOGY_LINE_LIST)
  of tpPointList: topology = cint(VK_PRIMITIVE_TOPOLOGY_POINT_LIST)
  else: discard
  var inputAssembly: VkPipelineInputAssemblyStateCreateInfo
  inputAssembly.sType =
    VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO
  inputAssembly.topology = topology
  inputAssembly.primitiveRestartEnable = uint32(VK_FALSE)

  var viewportState: VkPipelineViewportStateCreateInfo
  viewportState.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO
  viewportState.viewportCount = 1
  viewportState.scissorCount = 1

  var rasterization: VkPipelineRasterizationStateCreateInfo
  rasterization.sType =
    VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO
  rasterization.polygonMode = VK_POLYGON_MODE_FILL
  rasterization.cullMode =
    if desc.cullMode == cmFront: uint32(VK_CULL_MODE_FRONT_BIT)
    elif desc.cullMode == cmBack: uint32(VK_CULL_MODE_BACK_BIT)
    else: uint32(VK_CULL_MODE_NONE)
  rasterization.frontFace =
    if desc.frontFace == ffClockwise: cint(VK_FRONT_FACE_CLOCKWISE)
    else: cint(VK_FRONT_FACE_COUNTER_CLOCKWISE)
  rasterization.depthBiasEnable = uint32(VK_FALSE)
  rasterization.lineWidth = 1.0'f32

  var multisample: VkPipelineMultisampleStateCreateInfo
  multisample.sType =
    VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO
  multisample.rasterizationSamples =
    cint(if desc.sampleCount > 1: desc.sampleCount else: 1)
  multisample.sampleShadingEnable = uint32(VK_FALSE)
  multisample.minSampleShading = 1.0'f32

  var depthStencil: VkPipelineDepthStencilStateCreateInfo
  depthStencil.sType =
    VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO
  depthStencil.depthTestEnable =
    if desc.depthTest: uint32(VK_TRUE) else: uint32(VK_FALSE)
  depthStencil.depthWriteEnable =
    if desc.depthWrite: uint32(VK_TRUE) else: uint32(VK_FALSE)
  depthStencil.depthCompareOp =
    case desc.depthCompare
    of coNever: cint(VK_COMPARE_OP_NEVER)
    of coEqual: cint(VK_COMPARE_OP_EQUAL)
    of coLessEqual: cint(VK_COMPARE_OP_LESS_OR_EQUAL)
    of coGreater: cint(VK_COMPARE_OP_GREATER)
    of coGreaterEqual: cint(VK_COMPARE_OP_GREATER_OR_EQUAL)
    of coAlways: cint(VK_COMPARE_OP_ALWAYS)
    else: cint(VK_COMPARE_OP_LESS)
  depthStencil.depthBoundsTestEnable = uint32(VK_FALSE)
  depthStencil.stencilTestEnable = uint32(VK_FALSE)

  var blendAttachments: array[4, VkPipelineColorBlendAttachmentState]
  for i in 0 ..< colorFormatCount:
    blendAttachments[i].blendEnable =
      if desc.blendMode == bmAlphaBlend: uint32(VK_TRUE) else: uint32(VK_FALSE)
    blendAttachments[i].srcColorBlendFactor = cint(VK_BLEND_FACTOR_SRC_ALPHA)
    blendAttachments[i].dstColorBlendFactor = cint(VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA)
    blendAttachments[i].colorBlendOp = cint(VK_BLEND_OP_ADD)
    blendAttachments[i].srcAlphaBlendFactor = cint(VK_BLEND_FACTOR_ONE)
    blendAttachments[i].dstAlphaBlendFactor = cint(VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA)
    blendAttachments[i].alphaBlendOp = cint(VK_BLEND_OP_ADD)
    blendAttachments[i].colorWriteMask = uint32(VK_COLOR_COMPONENT_R_BIT) or
      uint32(VK_COLOR_COMPONENT_G_BIT) or uint32(VK_COLOR_COMPONENT_B_BIT) or
      uint32(VK_COLOR_COMPONENT_A_BIT)
  var colorBlend: VkPipelineColorBlendStateCreateInfo
  colorBlend.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO
  colorBlend.logicOpEnable = uint32(VK_FALSE)
  colorBlend.attachmentCount = uint32(colorFormatCount)
  colorBlend.pAttachments = addr blendAttachments[0]

  var dynamicStates = [cint(VK_DYNAMIC_STATE_VIEWPORT), cint(VK_DYNAMIC_STATE_SCISSOR)]
  var dynamicState: VkPipelineDynamicStateCreateInfo
  dynamicState.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO
  dynamicState.dynamicStateCount = 2
  dynamicState.pDynamicStates = cast[pointer](addr dynamicStates[0])

  var renderingInfo: VkPipelineRenderingCreateInfo
  renderingInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO
  renderingInfo.colorAttachmentCount = uint32(colorFormatCount)
  renderingInfo.pColorAttachmentFormats = cast[pointer](addr colorFormatArray[0])
  renderingInfo.depthAttachmentFormat = depthFormat

  var pipelineInfo: VkGraphicsPipelineCreateInfo
  pipelineInfo.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO
  pipelineInfo.pNext = addr renderingInfo
  pipelineInfo.stageCount = 2
  pipelineInfo.pStages = addr stages[0]
  pipelineInfo.pVertexInputState = addr vertexInput
  pipelineInfo.pInputAssemblyState = addr inputAssembly
  pipelineInfo.pViewportState = addr viewportState
  pipelineInfo.pRasterizationState = addr rasterization
  pipelineInfo.pMultisampleState = addr multisample
  pipelineInfo.pDepthStencilState = addr depthStencil
  pipelineInfo.pColorBlendState = addr colorBlend
  pipelineInfo.pDynamicState = addr dynamicState
  pipelineInfo.layout = layout
  var pipeline: VkPipeline
  if vkCreateGraphicsPipelines(bvkDeviceHandle(), nil, 1, addr pipelineInfo,
                              nil, addr pipeline) != VK_SUCCESS:
    logVulkan("vkCreateGraphicsPipelines failed")
    return nil
  result = VkCorePipeline(pipeline: pipeline, layout: layout,
                          setLayouts: setLayouts, setCount: setCount,
                          desc: desc)

# ---------------------------------------------------------------------------
# Command lists
# ---------------------------------------------------------------------------

method createCommandList*(d: VkCoreDevice): CoreCommandList =
  let list = VkCoreCommandList()
  list.device = d
  var poolInfo: VkCommandPoolCreateInfo
  poolInfo.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
  poolInfo.flags = uint32(VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT)
  poolInfo.queueFamilyIndex = bvkQueueFamilyIndex()
  if vkCreateCommandPool(bvkDeviceHandle(), addr poolInfo, nil,
                         addr list.pool) != VK_SUCCESS:
    return nil
  var allocateInfo: VkCommandBufferAllocateInfo
  allocateInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
  allocateInfo.commandPool = list.pool
  allocateInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
  allocateInfo.commandBufferCount = 1
  if vkAllocateCommandBuffers(bvkDeviceHandle(), addr allocateInfo,
                             addr list.commandBuffer) != VK_SUCCESS:
    return nil
  var poolSizes: array[2, VkDescriptorPoolSize]
  poolSizes[0].`type` = cint(VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER)
  poolSizes[0].descriptorCount = uint32(CoreMaxCommands)
  poolSizes[1].`type` = cint(VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
  poolSizes[1].descriptorCount = uint32(CoreMaxCommands)
  var descriptorPoolInfo: VkDescriptorPoolCreateInfo
  descriptorPoolInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO
  descriptorPoolInfo.maxSets = uint32(CoreMaxCommands)
  descriptorPoolInfo.poolSizeCount = 2
  descriptorPoolInfo.pPoolSizes = addr poolSizes[0]
  if vkCreateDescriptorPool(bvkDeviceHandle(), addr descriptorPoolInfo, nil,
                            addr list.descriptorPool) != VK_SUCCESS:
    return nil
  list

method cmdBegin*(cl: VkCoreCommandList) =
  discard vkResetCommandPool(bvkDeviceHandle(), cl.pool, 0)
  if cl.descriptorPool != nil:
    discard vkResetDescriptorPool(bvkDeviceHandle(), cl.descriptorPool, 0)
  cl.uniformBindings.setLen(0)
  cl.textureBindings.setLen(0)
  cl.pipeline = nil
  cl.vertexBuffer = nil
  cl.indexBuffer = nil
  cl.passColor = nil
  cl.passDepth = nil
  for i in 0 ..< 4:
    cl.passColors[i] = nil
  cl.passColorCount = 0
  cl.inPass = false
  cl.ready = false
  var beginInfo: VkCommandBufferBeginInfo
  beginInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
  beginInfo.flags = uint32(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  cl.recording = vkBeginCommandBuffer(cl.commandBuffer, addr beginInfo) ==
    VK_SUCCESS

method cmdEnd*(cl: VkCoreCommandList) =
  if not cl.recording: return
  let code = vkEndCommandBuffer(cl.commandBuffer)
  cl.recording = false
  cl.ready = code == VK_SUCCESS

method cmdBeginPass*(cl: VkCoreCommandList, desc: RenderPassDesc) =
  if not cl.recording: return
  let targets = colorTargetList(desc)
  if targets.len == 0:
    logVulkan("The Vulkan backend needs an explicit color target")
    return
  var colorAttachments: array[4, VkRenderingAttachmentInfo]
  var firstColor: VkCoreTexture
  for i, target in targets:
    let color = VkCoreTexture(textureObject(target))
    if color == nil: return
    if i == 0: firstColor = color
    transitionImage(cl.commandBuffer, color.image, color.aspect, color.layout,
                    cint(VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL),
                    uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                    uint32(VK_ACCESS_COLOR_ATTACHMENT_READ_BIT) or
                    uint32(VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT))
    color.layout = cint(VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)
    colorAttachments[i].sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO
    colorAttachments[i].imageView = color.view
    colorAttachments[i].imageLayout = cint(VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)
    colorAttachments[i].loadOp =
      if desc.colorLoadOp == loLoad: cint(VK_ATTACHMENT_LOAD_OP_LOAD)
      elif desc.colorLoadOp == loDontCare: cint(VK_ATTACHMENT_LOAD_OP_DONT_CARE)
      else: cint(VK_ATTACHMENT_LOAD_OP_CLEAR)
    colorAttachments[i].storeOp =
      if desc.colorStoreOp == soStore: cint(VK_ATTACHMENT_STORE_OP_STORE)
      else: cint(VK_ATTACHMENT_STORE_OP_DONT_CARE)
    colorAttachments[i].clearValue.color.float32[0] = desc.clear.r
    colorAttachments[i].clearValue.color.float32[1] = desc.clear.g
    colorAttachments[i].clearValue.color.float32[2] = desc.clear.b
    colorAttachments[i].clearValue.color.float32[3] = desc.clear.a
    cl.passColors[i] = color
  cl.passColorCount = targets.len

  var depthAttachment: VkRenderingAttachmentInfo
  var hasDepth = false
  var depthObject: CoreTexture
  if uint32(desc.depthTarget) != 0:
    let depth = VkCoreTexture(textureObject(desc.depthTarget))
    depthObject = depth
    if depth != nil:
      transitionImage(cl.commandBuffer, depth.image, depth.aspect,
                      depth.layout,
                      cint(VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL),
                      uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                      uint32(VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT) or
                      uint32(VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT))
      depth.layout = cint(VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL)
      depthAttachment.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO
      depthAttachment.imageView = depth.view
      depthAttachment.imageLayout = cint(VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL)
      depthAttachment.loadOp =
        if desc.depthLoadOp == loLoad: cint(VK_ATTACHMENT_LOAD_OP_LOAD)
        elif desc.depthLoadOp == loDontCare: cint(VK_ATTACHMENT_LOAD_OP_DONT_CARE)
        else: cint(VK_ATTACHMENT_LOAD_OP_CLEAR)
      depthAttachment.storeOp =
        if desc.depthStoreOp == soStore: cint(VK_ATTACHMENT_STORE_OP_STORE)
        else: cint(VK_ATTACHMENT_STORE_OP_DONT_CARE)
      depthAttachment.clearValue.depthStencil.depth = desc.clear.depth
      depthAttachment.clearValue.depthStencil.stencil = desc.clear.stencil
      hasDepth = true

  var renderingInfo: VkRenderingInfo
  renderingInfo.sType = VK_STRUCTURE_TYPE_RENDERING_INFO
  renderingInfo.renderArea.extent.width = firstColor.desc.width
  renderingInfo.renderArea.extent.height = firstColor.desc.height
  renderingInfo.layerCount = 1
  renderingInfo.colorAttachmentCount = uint32(targets.len)
  renderingInfo.pColorAttachments = addr colorAttachments[0]
  if hasDepth:
    renderingInfo.pDepthAttachment = addr depthAttachment
  vkCmdBeginRendering(cl.commandBuffer, addr renderingInfo)
  cl.passColor = firstColor
  cl.passDepth = if hasDepth: VkCoreTexture(depthObject) else: nil
  cl.inPass = true
  var viewport: Viewport
  viewport.width = float32(firstColor.desc.width)
  viewport.height = float32(firstColor.desc.height)
  viewport.maxDepth = 1
  cl.cmdSetViewport(viewport)

method cmdEndPass*(cl: VkCoreCommandList) =
  if not cl.recording or not cl.inPass: return
  vkCmdEndRendering(cl.commandBuffer)
  cl.passColor = nil
  cl.passDepth = nil
  for i in 0 ..< 4:
    cl.passColors[i] = nil
  cl.passColorCount = 0
  cl.inPass = false

method cmdSetScissor*(cl: VkCoreCommandList, x, y, width, height: int32) =
  if not cl.recording: return
  var scissor: VkRect2D
  scissor.offset.x = x
  scissor.offset.y = y
  scissor.extent.width = uint32(max(0, width))
  scissor.extent.height = uint32(max(0, height))
  vkCmdSetScissor(cl.commandBuffer, 0, 1, addr scissor)

method cmdSetViewport*(cl: VkCoreCommandList, viewport: Viewport) =
  cl.viewport = viewport
  if not cl.recording: return
  var vkViewport: VkViewport
  vkViewport.x = viewport.x
  vkViewport.y = viewport.y
  vkViewport.width = viewport.width
  vkViewport.height = viewport.height
  vkViewport.minDepth = viewport.minDepth
  vkViewport.maxDepth = viewport.maxDepth
  vkCmdSetViewport(cl.commandBuffer, 0, 1, addr vkViewport)
  var scissor: VkRect2D
  scissor.offset.x = int32(viewport.x)
  scissor.offset.y = int32(viewport.y)
  scissor.extent.width = uint32(viewport.width)
  scissor.extent.height = uint32(viewport.height)
  vkCmdSetScissor(cl.commandBuffer, 0, 1, addr scissor)

method cmdBindPipeline*(cl: VkCoreCommandList, p: CorePipeline) =
  cl.pipeline = VkCorePipeline(p)

method cmdBindVertexBuffer*(cl: VkCoreCommandList, b: CoreBuffer) =
  let buffer = VkCoreBuffer(b)
  if buffer == nil or buffer.usage != buVertex: return
  cl.vertexBuffer = buffer.buffer

method cmdBindIndexBuffer*(cl: VkCoreCommandList, b: CoreBuffer) =
  let buffer = VkCoreBuffer(b)
  if buffer == nil or buffer.usage != buIndex: return
  cl.indexBuffer = buffer.buffer

method cmdBindUniformBufferSet*(cl: VkCoreCommandList, setIndex, slot: uint32,
                                b: CoreBuffer, offset, size: uint64) =
  let buffer = VkCoreBuffer(b)
  if buffer == nil or buffer.usage != buUniform: return
  for i in 0 ..< cl.uniformBindings.len:
    if cl.uniformBindings[i].setIndex == setIndex and
       cl.uniformBindings[i].slot == slot:
      cl.uniformBindings[i].buffer = buffer.buffer
      cl.uniformBindings[i].offset = offset
      cl.uniformBindings[i].size = size
      return
  cl.uniformBindings.add UniformBinding(setIndex: setIndex, slot: slot,
                                       buffer: buffer.buffer, offset: offset,
                                       size: size)

method cmdBindUniformBuffer*(cl: VkCoreCommandList, slot: uint32,
                             b: CoreBuffer, offset, size: uint64) =
  cl.cmdBindUniformBufferSet(0, slot, b, offset, size)

method cmdBindTextureSet*(cl: VkCoreCommandList, setIndex, slot: uint32,
                          t: CoreTexture) =
  let texture = VkCoreTexture(t)
  if texture == nil: return
  for i in 0 ..< cl.textureBindings.len:
    if cl.textureBindings[i].setIndex == setIndex and
       cl.textureBindings[i].slot == slot:
      cl.textureBindings[i].texture = texture
      return
  cl.textureBindings.add TextureBinding(setIndex: setIndex, slot: slot,
                                       texture: texture)

method cmdBindTexture*(cl: VkCoreCommandList, slot: uint32, t: CoreTexture) =
  cl.cmdBindTextureSet(0, slot, t)

proc bindDescriptors(cl: VkCoreCommandList): bool =
  if cl.pipeline == nil: return false
  let bindings = cl.pipeline.desc.descriptorBindings
  if bindings.len == 0: return true
  if cl.descriptorPool == nil: return false
  let setCount = cl.pipeline.setCount
  if setCount == 0 or setCount > 4: return false
  var descriptorSets: array[4, VkDescriptorSet]
  for setIndex in 0 ..< setCount:
    let setLayout = cl.pipeline.setLayouts[setIndex]
    if setLayout == nil: return false
    var allocateInfo: VkDescriptorSetAllocateInfo
    allocateInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO
    allocateInfo.descriptorPool = cl.descriptorPool
    allocateInfo.descriptorSetCount = 1
    allocateInfo.pSetLayouts = addr setLayout
    if vkAllocateDescriptorSets(bvkDeviceHandle(), addr allocateInfo,
                               addr descriptorSets[setIndex]) != VK_SUCCESS:
      logVulkan("vkAllocateDescriptorSets failed")
      return false
    for binding in bindings:
      if int(binding.setIndex) != setIndex:
        continue
      if binding.`type` == dtUniformBuffer:
        var uniform: ptr UniformBinding
        for i in 0 ..< cl.uniformBindings.len:
          if cl.uniformBindings[i].setIndex == binding.setIndex and
             cl.uniformBindings[i].slot == binding.binding:
            uniform = addr cl.uniformBindings[i]
            break
        if uniform == nil: return false
        var bufferInfo: VkDescriptorBufferInfo
        bufferInfo.buffer = uniform.buffer
        bufferInfo.offset = uniform.offset
        bufferInfo.range = if uniform.size > 0: uniform.size else: VK_WHOLE_SIZE
        var write: VkWriteDescriptorSet
        write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
        write.dstSet = descriptorSets[setIndex]
        write.dstBinding = binding.binding
        write.descriptorCount = 1
        write.descriptorType = cint(VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER)
        write.pBufferInfo = addr bufferInfo
        vkUpdateDescriptorSets(bvkDeviceHandle(), 1, addr write, 0, nil)
      else:
        var textureBinding: ptr TextureBinding
        for i in 0 ..< cl.textureBindings.len:
          if cl.textureBindings[i].setIndex == binding.setIndex and
             cl.textureBindings[i].slot == binding.binding:
            textureBinding = addr cl.textureBindings[i]
            break
        if textureBinding == nil or textureBinding.texture == nil:
          return false
        let bound = textureBinding.texture
        if bound.layout != cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL):
          # A render target or depth texture sampled by a later pass.
          var isAttachment = bound == cl.passDepth
          for i in 0 ..< cl.passColorCount:
            if bound == cl.passColors[i]:
              isAttachment = true
          if isAttachment:
            logVulkan("Cannot sample the pass's own attachment")
            return false
          transitionImage(cl.commandBuffer, bound.image, bound.aspect,
                          bound.layout,
                          cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL),
                          uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                          uint32(VK_ACCESS_SHADER_READ_BIT))
          bound.layout = cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
        var imageInfo: VkDescriptorImageInfo
        imageInfo.sampler = textureBinding.texture.sampler
        imageInfo.imageView = textureBinding.texture.view
        imageInfo.imageLayout = cint(VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL)
        var write: VkWriteDescriptorSet
        write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
        write.dstSet = descriptorSets[setIndex]
        write.dstBinding = binding.binding
        write.descriptorCount = 1
        write.descriptorType = cint(VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER)
        write.pImageInfo = addr imageInfo
        vkUpdateDescriptorSets(bvkDeviceHandle(), 1, addr write, 0, nil)
  vkCmdBindDescriptorSets(cl.commandBuffer, cint(VK_PIPELINE_BIND_POINT_GRAPHICS),
                          cl.pipeline.layout, 0, uint32(setCount),
                          addr descriptorSets[0], 0, nil)
  true

method cmdDraw*(cl: VkCoreCommandList, vertexCount, firstVertex: uint32) =
  if not cl.recording or not cl.inPass or cl.pipeline == nil or
     cl.vertexBuffer == nil:
    return
  vkCmdBindPipeline(cl.commandBuffer, cint(VK_PIPELINE_BIND_POINT_GRAPHICS),
                    cl.pipeline.pipeline)
  var offset = 0'u64
  vkCmdBindVertexBuffers(cl.commandBuffer, 0, 1, addr cl.vertexBuffer,
                         addr offset)
  if not bindDescriptors(cl): return
  vkCmdDraw(cl.commandBuffer, vertexCount, 1, firstVertex, 0)

method cmdDrawIndexed*(cl: VkCoreCommandList, indexCount,
                       firstIndex: uint32) =
  if not cl.recording or not cl.inPass or cl.pipeline == nil or
     cl.vertexBuffer == nil or cl.indexBuffer == nil:
    return
  vkCmdBindPipeline(cl.commandBuffer, cint(VK_PIPELINE_BIND_POINT_GRAPHICS),
                    cl.pipeline.pipeline)
  var offset = 0'u64
  vkCmdBindVertexBuffers(cl.commandBuffer, 0, 1, addr cl.vertexBuffer,
                         addr offset)
  vkCmdBindIndexBuffer(cl.commandBuffer, cl.indexBuffer, 0,
                       cint(VK_INDEX_TYPE_UINT32))
  if not bindDescriptors(cl): return
  vkCmdDrawIndexed(cl.commandBuffer, indexCount, 1, firstIndex, 0, 0)

method submit*(d: VkCoreDevice, cl: CoreCommandList) =
  let list = VkCoreCommandList(cl)
  if list == nil or not list.ready: return
  var fenceInfo: VkFenceCreateInfo
  fenceInfo.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO
  var fence: VkFence
  if vkCreateFence(bvkDeviceHandle(), addr fenceInfo, nil, addr fence) !=
       VK_SUCCESS:
    logVulkan("vkCreateFence failed")
    return
  var submitInfo: VkSubmitInfo
  submitInfo.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO
  submitInfo.commandBufferCount = 1
  submitInfo.pCommandBuffers = addr list.commandBuffer
  var code = vkQueueSubmit(bvkQueueHandle(), 1, addr submitInfo, fence)
  if code == VK_SUCCESS:
    code = vkWaitForFences(bvkDeviceHandle(), 1, addr fence, uint32(VK_TRUE),
                          uint64.high)
  if code != VK_SUCCESS:
    logVulkan("vkQueueSubmit failed", code)
  vkDestroyFence(bvkDeviceHandle(), fence, nil)

# ---------------------------------------------------------------------------
# Readback
# ---------------------------------------------------------------------------

method present*(d: VkCoreDevice, t: CoreTexture): bool =
  ## Presents a core texture on the 2D swapchain (shared device). The texture
  ## is transitioned to TRANSFER_SRC and blitted by the existing present path.
  let texture = VkCoreTexture(t)
  if texture == nil or not bvkSwapchainAttached():
    return false
  if not immediateSubmit(d, proc(cmd: VkCommandBuffer) =
      transitionImage(cmd, texture.image, texture.aspect, texture.layout,
                      cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
                      uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                      uint32(VK_ACCESS_TRANSFER_READ_BIT))):
    return false
  texture.layout = cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
  bvkPresentCoreImage(texture.image, int(texture.desc.width),
                      int(texture.desc.height))

method readTexture*(d: VkCoreDevice, t: CoreTexture, outData: pointer,
                    outSize: int): bool =
  let texture = VkCoreTexture(t)
  if texture == nil or texture.desc.format != fmtR8G8B8A8Unorm or
     texture.samples > 1 or outData == nil:
    return false
  let bytes = int(texture.desc.width) * int(texture.desc.height) * 4
  if outSize < bytes:
    return false
  var readbackBuffer: VkBuffer
  var readbackMemory: VkDeviceMemory
  var mapped: pointer
  if not createHostBuffer(uint64(bytes), uint32(VK_BUFFER_USAGE_TRANSFER_DST_BIT),
                          addr readbackBuffer, addr readbackMemory,
                          addr mapped):
    return false
  if mapped == nil:
    vkDestroyBuffer(bvkDeviceHandle(), readbackBuffer, nil)
    vkFreeMemory(bvkDeviceHandle(), readbackMemory, nil)
    return false
  let copied = immediateSubmit(d, proc(cmd: VkCommandBuffer) =
    transitionImage(cmd, texture.image, texture.aspect, texture.layout,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
                    uint32(VK_ACCESS_MEMORY_WRITE_BIT),
                    uint32(VK_ACCESS_TRANSFER_READ_BIT))
    var region: VkBufferImageCopy
    region.imageSubresource.aspectMask = texture.aspect
    region.imageSubresource.layerCount = 1
    region.imageExtent.width = texture.desc.width
    region.imageExtent.height = texture.desc.height
    region.imageExtent.depth = 1
    vkCmdCopyImageToBuffer(cmd, texture.image,
                          cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
                          readbackBuffer, 1, addr region)
    transitionImage(cmd, texture.image, texture.aspect,
                    cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL),
                    cint(VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL),
                    uint32(VK_ACCESS_TRANSFER_READ_BIT),
                    uint32(VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT)))
  texture.layout = cint(VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)
  if copied and mapped != nil:
    copyMem(outData, mapped, bytes)
  if mapped != nil:
    vkUnmapMemory(bvkDeviceHandle(), readbackMemory)
  vkDestroyBuffer(bvkDeviceHandle(), readbackBuffer, nil)
  vkFreeMemory(bvkDeviceHandle(), readbackMemory, nil)
  copied
