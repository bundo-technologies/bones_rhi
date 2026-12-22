## Vulkan 1.3 backend for bones_rhi: device, resources, frame and present.
##
## Nim port of src/vk/device.c. It owns the Vulkan device, the arena
## suballocator, the 15 texture slots, the descriptor set, the five 2D
## pipelines, the offscreen framebuffers and the optional X11 swapchain. The
## command-stream translation lives in rhi_vk_stream.nim and the embedded
## SPIR-V in rhi_vk_shaders.nim.
##
## Divergences from the RSX contract (docs/RHI_CONTRACT.md §7), kept from the
## C backend:
##  - Blending is straight alpha on UNORM targets, never sRGB.
##  - Texture pitch is width*4 with no 64-byte alignment requirement.
##  - Presentation is headless until a native window is attached; the
##    offscreen framebuffer readback stays the source for tests.
##  - Constant-alpha blending is expressed as per-vertex SRC_ALPHA.
##
## The C symbol names are preserved with {.exportc.}: bindings/rhi.h consumers
## (rhi_vulkan.nim, the image and window tests) keep the same ABI.

import std/[monotimes, os]

import rhi_types
import rhi_vk_types
import rhi_vk_api
import rhi_vk_shaders
import rhi_vk_stream

const
  BvkMaxFramebuffers = 4
  BvkFramesInFlight = 2
  BvkRingBytes = 2'u32 * 1024'u32 * 1024'u32
  BvkMaxBatches = 2048
  BvkMaxDim = 4096
  BvkMaxSwapchainImages = 8
  BvkMaxInstanceExtensions = 8
  BvkInstanceExtensionNameMax = 64

  BvkReInit = 1.cint
  BvkReFramebuffer = 2.cint
  BvkRePresent = 3.cint
  BvkReTexture = 4.cint
  BvkReOverflow = 5.cint

type
  BvkBatch = object
    kind: uint32
    slot: int32
    alpha: uint32
    scissor: array[4, int32]
    hasScissor: int32
    first: uint32
    count: uint32

  BvkPush = object
    screenW, screenH: cfloat
    slot: int32
    cutout: int32

  BvkArena = object
    base: ptr uint8
    size, used: int

  BvkFramebuffer = object
    used: bool
    width, height: int
    image: VkImage
    memory: VkDeviceMemory
    view: VkImageView
    readback: VkBuffer
    readbackMemory: VkDeviceMemory
    readbackMap: pointer

  BvkTexture = object
    image: VkImage
    memory: VkDeviceMemory
    view: VkImageView
    width, height: int

  BvkNativeWindow* = object
    display*: pointer
    window*: culong

  BvkSurfaceStats* = object
    swapchain_creates*: cint
    out_of_date*: cint
    suboptimal*: cint
    presents*: cint
    swapchain_format*: cint
    refresh_us*: cint
    pace_delay_us*: cint

  BvkState = object
    ready: bool
    lastError: cint
    width, height: int

    arena: BvkArena

    instance: VkInstance
    physical: VkPhysicalDevice
    device: VkDevice
    queue: VkQueue
    queueFamily: uint32
    commandPool: VkCommandPool
    commands: array[BvkFramesInFlight, VkCommandBuffer]
    timeline: VkSemaphore
    submitted: uint64

    ring: VkBuffer
    ringMemory: VkDeviceMemory
    ringMap: ptr uint8
    ringUsed: int

    setLayout: VkDescriptorSetLayout
    descriptorPool: VkDescriptorPool
    descriptorSet: VkDescriptorSet
    pipelineLayout: VkPipelineLayout
    pipelines: array[5, VkPipeline]
    vertShader: VkShaderModule
    fragShader: VkShaderModule
    fragSolidShader: VkShaderModule
    sampler: VkSampler

    textures: array[15, BvkTexture]
    dummy: BvkTexture

    framebuffers: array[BvkMaxFramebuffers, BvkFramebuffer]
    lastFramebuffer: int
    currentFramebuffer: int
    frameActive: bool
    clearRgb: uint32

    batches: ptr BvkBatch
    batchCount: int

    extraInstanceExtensions: seq[string]

    desktopSurface: bool
    xlibSurface: bool
    swapchainSupported: bool
    surfaceAttached: bool
    surfaceOwned: bool
    captureDst: pointer
    captureWidth: ptr cint
    captureHeight: ptr cint
    captured: bool
    swapchainCanCapture: bool
    captureBuffer: VkBuffer
    captureMemory: VkDeviceMemory
    captureMap: pointer
    captureCapacity: int
    nativeDisplay: pointer
    nativeWindow: uint64
    surface: VkSurfaceKHR
    swapchain: VkSwapchainKHR
    swapchainFormat: VkFormat
    swapchainImageCount: uint32
    swapchainImages: array[BvkMaxSwapchainImages, VkImage]
    swapchainViews: array[BvkMaxSwapchainImages, VkImageView]
    swapchainWidth: uint32
    swapchainHeight: uint32
    presentCommands: array[BvkFramesInFlight, VkCommandBuffer]
    imageAvailable: array[BvkFramesInFlight, VkSemaphore]
    renderFinished: array[BvkFramesInFlight, VkSemaphore]
    presentFences: array[BvkFramesInFlight, VkFence]
    presentFrame: uint64
    presentationHz: int
    swapchainCreates: int
    surfaceOutOfDate: int
    surfaceSuboptimal: int
    lastPresentNs: uint64
    refreshNs: uint64
    paceDelayNs: uint64
    sampleNs: array[15, uint64]
    sampleCount: int
    sampleIndex: int
    presents: int

var
  g: BvkState
  gLogHook: proc(line: cstring) {.cdecl.}

# ---------------------------------------------------------------------------
# Logging and error reporting
# ---------------------------------------------------------------------------

proc bvkLog(message: string) =
  stderr.writeLine("[bvk] " & message)

proc bvkFail(error: cint, message: string): bool =
  g.lastError = error
  bvkLog(message)
  false

proc bvkResultName(code: VkResult): string =
  case code
  of 0: "VK_SUCCESS"
  of cint(-1): "VK_ERROR_OUT_OF_HOST_MEMORY"
  of cint(-2): "VK_ERROR_OUT_OF_DEVICE_MEMORY"
  of cint(-3): "VK_ERROR_INITIALIZATION_FAILED"
  of cint(-4): "VK_ERROR_DEVICE_LOST"
  of cint(-5): "VK_ERROR_MEMORY_MAP_FAILED"
  of cint(-6): "VK_ERROR_LAYER_NOT_PRESENT"
  of cint(-7): "VK_ERROR_EXTENSION_NOT_PRESENT"
  of cint(-8): "VK_ERROR_FEATURE_NOT_PRESENT"
  of cint(-9): "VK_ERROR_INCOMPATIBLE_DRIVER"
  else: "VK_ERROR"

proc bvkCheck(code: VkResult, error: cint, what: string): bool =
  if code == VK_SUCCESS:
    return true
  stderr.writeLine("[bvk] " & what & " failed: " & bvkResultName(code))
  g.lastError = error
  false

proc rewindLog(line: string) =
  if gLogHook != nil:
    gLogHook(cstring(line))

proc resolveLogHook() =
  ## The C backend declared `rhi_log_line` weak so the game could route the
  ## rewind lines into its boot log. Nim has no weak symbols, so the hook is
  ## resolved at runtime from the process symbols; without a definition the
  ## lines are simply not routed, like the weak-NULL case.
  when defined(linux):
    proc dlsym(handle: pointer, name: cstring): pointer
      {.importc, header: "<dlfcn.h>", cdecl.}
    gLogHook = cast[proc(line: cstring) {.cdecl.}](dlsym(nil, "rhi_log_line"))

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

proc offsetPtr[T](p: ptr T, offset: int): ptr T =
  cast[ptr T](cast[uint](p) + uint(offset))

proc bvkArenaAlloc(arena: ptr BvkArena, size, align: int): pointer =
  let offset = (arena.used + align - 1) and not (align - 1)
  if offset + size > arena.size:
    return nil
  arena.used = offset + size
  cast[pointer](offsetPtr(arena.base, offset))

proc bvkMemoryType(bits: uint32, wanted: uint32): uint32 =
  var properties: VkPhysicalDeviceMemoryProperties
  vkGetPhysicalDeviceMemoryProperties(g.physical, addr properties)
  for i in 0 ..< int(properties.memoryTypeCount):
    if (bits and (1'u32 shl i)) != 0 and
       (properties.memoryTypes[i].propertyFlags and wanted) == wanted:
      return uint32(i)
  uint32.high

proc bvkCreateImage(width, height: int, format: VkFormat, usage: uint32,
                    image: ptr VkImage, memory: ptr VkDeviceMemory,
                    view: ptr VkImageView): bool =
  var info: VkImageCreateInfo
  info.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO
  info.imageType = VK_IMAGE_TYPE_2D
  info.format = format
  info.extent.width = uint32(width)
  info.extent.height = uint32(height)
  info.extent.depth = 1
  info.mipLevels = 1
  info.arrayLayers = 1
  info.samples = VK_SAMPLE_COUNT_1_BIT
  info.tiling = VK_IMAGE_TILING_OPTIMAL
  info.usage = usage
  info.sharingMode = VK_SHARING_MODE_EXCLUSIVE
  info.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED
  if not bvkCheck(vkCreateImage(g.device, addr info, nil, image), BvkReTexture,
                  "vkCreateImage"):
    return false
  var requirements: VkMemoryRequirements
  vkGetImageMemoryRequirements(g.device, image[], addr requirements)
  let typ = bvkMemoryType(requirements.memoryTypeBits,
                          uint32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT))
  if typ == uint32.high:
    vkDestroyImage(g.device, image[], nil)
    return bvkFail(BvkReTexture, "no device-local memory for image")
  var alloc: VkMemoryAllocateInfo
  alloc.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
  alloc.allocationSize = requirements.size
  alloc.memoryTypeIndex = typ
  if not bvkCheck(vkAllocateMemory(g.device, addr alloc, nil, memory),
                  BvkReTexture, "vkAllocateMemory(image)"):
    vkDestroyImage(g.device, image[], nil)
    return false
  if not bvkCheck(vkBindImageMemory(g.device, image[], memory[], 0),
                  BvkReTexture, "vkBindImageMemory"):
    vkDestroyImage(g.device, image[], nil)
    vkFreeMemory(g.device, memory[], nil)
    return false
  var viewInfo: VkImageViewCreateInfo
  viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
  viewInfo.image = image[]
  viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D
  viewInfo.format = format
  viewInfo.subresourceRange.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  viewInfo.subresourceRange.levelCount = 1
  viewInfo.subresourceRange.layerCount = 1
  if not bvkCheck(vkCreateImageView(g.device, addr viewInfo, nil, view),
                  BvkReTexture, "vkCreateImageView"):
    vkDestroyImage(g.device, image[], nil)
    vkFreeMemory(g.device, memory[], nil)
    return false
  true

proc bvkCreateHostBuffer(size: uint64, buffer: ptr VkBuffer,
                         memory: ptr VkDeviceMemory,
                         mapped: ptr pointer): bool =
  var info: VkBufferCreateInfo
  info.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
  info.size = size
  info.usage = uint32(VK_BUFFER_USAGE_TRANSFER_SRC_BIT) or
               uint32(VK_BUFFER_USAGE_TRANSFER_DST_BIT) or
               uint32(VK_BUFFER_USAGE_VERTEX_BUFFER_BIT)
  info.sharingMode = VK_SHARING_MODE_EXCLUSIVE
  if not bvkCheck(vkCreateBuffer(g.device, addr info, nil, buffer), BvkReInit,
                  "vkCreateBuffer"):
    return false
  var requirements: VkMemoryRequirements
  vkGetBufferMemoryRequirements(g.device, buffer[], addr requirements)
  let typ = bvkMemoryType(requirements.memoryTypeBits,
                          uint32(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) or
                          uint32(VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
  if typ == uint32.high:
    vkDestroyBuffer(g.device, buffer[], nil)
    return bvkFail(BvkReInit, "no host-visible coherent memory")
  var alloc: VkMemoryAllocateInfo
  alloc.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
  alloc.allocationSize = requirements.size
  alloc.memoryTypeIndex = typ
  if not bvkCheck(vkAllocateMemory(g.device, addr alloc, nil, memory),
                  BvkReInit, "vkAllocateMemory(buffer)"):
    vkDestroyBuffer(g.device, buffer[], nil)
    return false
  if not bvkCheck(vkBindBufferMemory(g.device, buffer[], memory[], 0),
                  BvkReInit, "vkBindBufferMemory"):
    vkDestroyBuffer(g.device, buffer[], nil)
    vkFreeMemory(g.device, memory[], nil)
    return false
  if mapped != nil and
     not bvkCheck(vkMapMemory(g.device, memory[], 0, VK_WHOLE_SIZE, 0, mapped),
                  BvkReInit, "vkMapMemory"):
    vkDestroyBuffer(g.device, buffer[], nil)
    vkFreeMemory(g.device, memory[], nil)
    return false
  true

proc bvkShader(words: ptr uint32, count: int): VkShaderModule =
  var info: VkShaderModuleCreateInfo
  info.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO
  info.codeSize = csize_t(count * sizeof(uint32))
  info.pCode = words
  if not bvkCheck(vkCreateShaderModule(g.device, addr info, nil, addr result),
                  BvkReInit, "vkCreateShaderModule"):
    return nil

proc bvkCreatePipeline(fragModule: VkShaderModule, blendMode: int,
                       pipeline: ptr VkPipeline): bool =
  ## blendMode: 0 none, 1 straight src-alpha, 2 constant alpha.
  var stages: array[2, VkPipelineShaderStageCreateInfo]
  stages[0].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
  stages[0].stage = VK_SHADER_STAGE_VERTEX_BIT
  stages[0].module = g.vertShader
  stages[0].pName = "main"
  stages[1].sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO
  stages[1].stage = VK_SHADER_STAGE_FRAGMENT_BIT
  stages[1].module = fragModule
  stages[1].pName = "main"

  var binding: VkVertexInputBindingDescription
  binding.binding = 0
  binding.stride = uint32(sizeof(BvkVertex))
  binding.inputRate = VK_VERTEX_INPUT_RATE_VERTEX
  var attributes: array[3, VkVertexInputAttributeDescription]
  attributes[0].location = 0
  attributes[0].format = VK_FORMAT_R32G32_SINT
  attributes[0].offset = uint32(offsetOf(BvkVertex, x))
  attributes[1].location = 1
  attributes[1].format = VK_FORMAT_R32G32_SINT
  attributes[1].offset = uint32(offsetOf(BvkVertex, u))
  attributes[2].location = 2
  attributes[2].format = VK_FORMAT_R32_UINT
  attributes[2].offset = uint32(offsetOf(BvkVertex, color))
  var vertexInput: VkPipelineVertexInputStateCreateInfo
  vertexInput.sType = VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO
  vertexInput.vertexBindingDescriptionCount = 1
  vertexInput.pVertexBindingDescriptions = addr binding
  vertexInput.vertexAttributeDescriptionCount = 3
  vertexInput.pVertexAttributeDescriptions = addr attributes[0]

  var assembly: VkPipelineInputAssemblyStateCreateInfo
  assembly.sType = VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO
  assembly.topology = VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST

  var viewport: VkPipelineViewportStateCreateInfo
  viewport.sType = VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO
  viewport.viewportCount = 1
  viewport.scissorCount = 1

  var raster: VkPipelineRasterizationStateCreateInfo
  raster.sType = VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO
  raster.polygonMode = VK_POLYGON_MODE_FILL
  raster.cullMode = uint32(VK_CULL_MODE_NONE)
  raster.frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE
  raster.lineWidth = 1.0'f32

  var multisample: VkPipelineMultisampleStateCreateInfo
  multisample.sType = VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO
  multisample.rasterizationSamples = VK_SAMPLE_COUNT_1_BIT

  var blendAttachment: VkPipelineColorBlendAttachmentState
  blendAttachment.colorWriteMask = uint32(VK_COLOR_COMPONENT_R_BIT) or
                                   uint32(VK_COLOR_COMPONENT_G_BIT) or
                                   uint32(VK_COLOR_COMPONENT_B_BIT) or
                                   uint32(VK_COLOR_COMPONENT_A_BIT)
  if blendMode == 1:
    blendAttachment.blendEnable = uint32(VK_TRUE)
    blendAttachment.srcColorBlendFactor = VK_BLEND_FACTOR_SRC_ALPHA
    blendAttachment.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
    blendAttachment.colorBlendOp = VK_BLEND_OP_ADD
    blendAttachment.srcAlphaBlendFactor = VK_BLEND_FACTOR_ONE
    blendAttachment.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA
    blendAttachment.alphaBlendOp = VK_BLEND_OP_ADD
  elif blendMode == 2:
    blendAttachment.blendEnable = uint32(VK_TRUE)
    blendAttachment.srcColorBlendFactor = VK_BLEND_FACTOR_CONSTANT_ALPHA
    blendAttachment.dstColorBlendFactor = VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA
    blendAttachment.colorBlendOp = VK_BLEND_OP_ADD
    blendAttachment.srcAlphaBlendFactor = VK_BLEND_FACTOR_ZERO
    blendAttachment.dstAlphaBlendFactor = VK_BLEND_FACTOR_ONE
    blendAttachment.alphaBlendOp = VK_BLEND_OP_ADD
  var colorBlend: VkPipelineColorBlendStateCreateInfo
  colorBlend.sType = VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO
  colorBlend.attachmentCount = 1
  colorBlend.pAttachments = addr blendAttachment

  var dynamicStates = [cint(VK_DYNAMIC_STATE_VIEWPORT),
                       cint(VK_DYNAMIC_STATE_SCISSOR),
                       cint(VK_DYNAMIC_STATE_BLEND_CONSTANTS)]
  var dynamic: VkPipelineDynamicStateCreateInfo
  dynamic.sType = VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO
  dynamic.dynamicStateCount = 3
  dynamic.pDynamicStates = cast[pointer](addr dynamicStates[0])

  var rendering: VkPipelineRenderingCreateInfo
  rendering.sType = VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO
  rendering.colorAttachmentCount = 1
  var format: VkFormat = VK_FORMAT_R8G8B8A8_UNORM
  rendering.pColorAttachmentFormats = cast[pointer](addr format)

  var info: VkGraphicsPipelineCreateInfo
  info.sType = VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO
  info.pNext = addr rendering
  info.stageCount = 2
  info.pStages = addr stages[0]
  info.pVertexInputState = addr vertexInput
  info.pInputAssemblyState = addr assembly
  info.pViewportState = addr viewport
  info.pRasterizationState = addr raster
  info.pMultisampleState = addr multisample
  info.pColorBlendState = addr colorBlend
  info.pDynamicState = addr dynamic
  info.layout = g.pipelineLayout
  bvkCheck(vkCreateGraphicsPipelines(g.device, nil, 1, addr info, nil,
                                    pipeline),
           BvkReInit, "vkCreateGraphicsPipelines")

proc bvkDestroyTexture(texture: ptr BvkTexture) =
  if texture.view != nil:
    vkDestroyImageView(g.device, texture.view, nil)
  if texture.image != nil:
    vkDestroyImage(g.device, texture.image, nil)
  if texture.memory != nil:
    vkFreeMemory(g.device, texture.memory, nil)
  texture[] = BvkTexture()

proc bvkWaitTimeline(value: uint64): bool =
  if value == 0:
    return true
  var wait: VkSemaphoreWaitInfo
  wait.sType = VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO
  wait.semaphoreCount = 1
  wait.pSemaphores = addr g.timeline
  var v = value
  wait.pValues = addr v
  bvkCheck(vkWaitSemaphores(g.device, addr wait, uint64.high), BvkRePresent,
           "vkWaitSemaphores")

proc extensionName(properties: VkExtensionProperties): string =
  $cast[cstring](unsafeAddr properties.extensionName[0])

proc layerName(properties: VkLayerProperties): string =
  $cast[cstring](unsafeAddr properties.layerName[0])

proc deviceNameString(properties: VkPhysicalDeviceProperties): string =
  $cast[cstring](unsafeAddr properties.deviceName[0])

# ---------------------------------------------------------------------------
# Init / shutdown
# ---------------------------------------------------------------------------

proc bvkSetInstanceExtensions(names: ptr cstring, count: cint): bool =
  if g.ready:
    return bvkFail(BvkReInit,
                   "bvk_set_instance_extensions must be called before bvk_init")
  if names == nil or count < 0:
    return bvkFail(BvkReInit, "invalid instance extension list")
  var n = int(count)
  if n > BvkMaxInstanceExtensions:
    n = BvkMaxInstanceExtensions
  g.extraInstanceExtensions.setLen(0)
  let table = cast[ptr UncheckedArray[cstring]](names)
  for i in 0 ..< n:
    let name = table[i]
    if name == nil or name[0] == '\0':
      continue
    let s = $name
    if s.len >= BvkInstanceExtensionNameMax:
      bvkLog("instance extension name too long; ignored")
      continue
    g.extraInstanceExtensions.add s
  true

proc bvkInit(width, height: int, arena: pointer, arenaSize: int): bool =
  if g.ready:
    return true
  g = BvkState()
  g.currentFramebuffer = -1
  g.lastFramebuffer = -1
  g.presentationHz = 60
  resolveLogHook()
  if width <= 0 or height <= 0 or arena == nil or arenaSize == 0:
    return bvkFail(BvkReInit, "invalid init arguments")
  g.width = width
  g.height = height
  g.arena.base = cast[ptr uint8](arena)
  g.arena.size = arenaSize
  g.arena.used = 0
  g.batches = cast[ptr BvkBatch](bvkArenaAlloc(addr g.arena,
    BvkMaxBatches * sizeof(BvkBatch), sizeof(pointer)))
  if g.batches == nil:
    return bvkFail(BvkReInit, "arena too small for batch records")

  var instanceVersion: uint32
  if vkEnumerateInstanceVersion(addr instanceVersion) != VK_SUCCESS or
     instanceVersion < uint32(VK_API_VERSION_1_3):
    return bvkFail(BvkReInit, "Vulkan 1.3 is required")

  var app: VkApplicationInfo
  app.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO
  app.pApplicationName = "bones_rhi"
  app.applicationVersion = (0'u32 shl 22) or (1'u32 shl 12)
  app.pEngineName = "bones_rhi"
  app.engineVersion = (0'u32 shl 22) or (1'u32 shl 12)
  app.apiVersion = uint32(VK_API_VERSION_1_3)
  var instanceInfo: VkInstanceCreateInfo
  instanceInfo.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO
  instanceInfo.pApplicationInfo = addr app

  # The arrays behind ppEnabledExtensionNames must outlive vkCreateInstance,
  # so they live at function scope (see the README's lifetime note).
  var instanceExtensions: seq[cstring]
  var availableExtensions: seq[VkExtensionProperties]
  var available: uint32
  if vkEnumerateInstanceExtensionProperties(nil, addr available, nil) ==
       VK_SUCCESS and available > 0:
    availableExtensions.setLen(int(available))
    if vkEnumerateInstanceExtensionProperties(
         nil, addr available, addr availableExtensions[0]) == VK_SUCCESS:
      var hasSurface = false
      var hasWayland = false
      var hasXlib = false
      for properties in availableExtensions:
        let name = extensionName(properties)
        if name == "VK_KHR_surface": hasSurface = true
        elif name == "VK_KHR_wayland_surface": hasWayland = true
        elif name == "VK_KHR_xlib_surface": hasXlib = true
      if hasSurface:
        instanceExtensions.add "VK_KHR_surface"
        g.desktopSurface = true
        if hasXlib:
          instanceExtensions.add "VK_KHR_xlib_surface"
          g.xlibSurface = true
        if hasWayland:
          instanceExtensions.add "VK_KHR_wayland_surface"
        else:
          bvkLog("loader has no VK_KHR_wayland_surface; X11 only")
      for extra in g.extraInstanceExtensions:
        var already = false
        var offered = false
        for existing in instanceExtensions:
          if $existing == extra: already = true
        for properties in availableExtensions:
          if extensionName(properties) == extra: offered = true
        if already:
          continue
        if offered:
          instanceExtensions.add cstring(extra)
        else:
          bvkLog("ignoring unsupported instance extension " & extra)

  var validationLayer: cstring = "VK_LAYER_KHRONOS_validation"
  let validation = getEnv("BVK_VALIDATION")
  if validation.len > 0 and validation[0] != '0':
    var layerCount: uint32
    discard vkEnumerateInstanceLayerProperties(addr layerCount, nil)
    if layerCount > 0:
      var layers = newSeq[VkLayerProperties](int(layerCount))
      discard vkEnumerateInstanceLayerProperties(addr layerCount, addr layers[0])
      for layer in layers:
        if layerName(layer) == "VK_LAYER_KHRONOS_validation":
          instanceInfo.enabledLayerCount = 1
          instanceInfo.ppEnabledLayerNames = cast[pointer](addr validationLayer)
          break

  instanceInfo.enabledExtensionCount = uint32(instanceExtensions.len)
  instanceInfo.ppEnabledExtensionNames =
    (if instanceExtensions.len > 0: cast[pointer](addr instanceExtensions[0]) else: nil)
  if not bvkCheck(vkCreateInstance(addr instanceInfo, nil, addr g.instance),
                  BvkReInit, "vkCreateInstance"):
    return false

  var deviceCount: uint32
  discard vkEnumeratePhysicalDevices(g.instance, addr deviceCount, nil)
  if deviceCount == 0:
    return bvkFail(BvkReInit, "no Vulkan physical device")
  var devices = newSeq[VkPhysicalDevice](int(deviceCount))
  discard vkEnumeratePhysicalDevices(g.instance, addr deviceCount,
                                    addr devices[0])
  var chosen = -1
  var family: uint32 = 0
  var i = 0
  while i < int(deviceCount) and chosen < 0:
    var properties: VkPhysicalDeviceProperties
    vkGetPhysicalDeviceProperties(devices[i], addr properties)
    if properties.apiVersion >= uint32(VK_API_VERSION_1_3):
      var familyCount: uint32
      vkGetPhysicalDeviceQueueFamilyProperties(devices[i], addr familyCount,
                                               nil)
      var families = newSeq[VkQueueFamilyProperties](int(familyCount))
      vkGetPhysicalDeviceQueueFamilyProperties(devices[i], addr familyCount,
                                               addr families[0])
      for f in 0 ..< int(familyCount):
        if (families[f].queueFlags and uint32(VK_QUEUE_GRAPHICS_BIT)) != 0:
          family = uint32(f)
          chosen = i
          break
    inc i
  if chosen < 0:
    return bvkFail(BvkReInit, "no Vulkan 1.3 device with graphics queue")
  g.physical = devices[chosen]
  g.queueFamily = family

  var properties: VkPhysicalDeviceProperties
  vkGetPhysicalDeviceProperties(g.physical, addr properties)
  if properties.limits.maxImageDimension2D < uint32(BvkMaxDim):
    return bvkFail(BvkReInit, "device maxImageDimension2D below 4096")

  var features13: VkPhysicalDeviceVulkan13Features
  features13.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES
  var features12: VkPhysicalDeviceVulkan12Features
  features12.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES
  features12.pNext = addr features13
  var indexing: VkPhysicalDeviceDescriptorIndexingFeatures
  indexing.sType =
    VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_FEATURES
  indexing.pNext = addr features12
  var query: VkPhysicalDeviceFeatures2
  query.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2
  query.pNext = addr indexing
  vkGetPhysicalDeviceFeatures2(g.physical, addr query)
  if features13.dynamicRendering == 0 or features13.synchronization2 == 0:
    return bvkFail(BvkReInit, "device lacks dynamicRendering/synchronization2")
  if features12.timelineSemaphore == 0 or features12.descriptorIndexing == 0:
    return bvkFail(BvkReInit, "device lacks timelineSemaphore/descriptorIndexing")
  if indexing.descriptorBindingPartiallyBound == 0:
    return bvkFail(BvkReInit, "device lacks descriptorBindingPartiallyBound")
  if query.features.shaderSampledImageArrayDynamicIndexing == 0:
    return bvkFail(BvkReInit, "device lacks shaderSampledImageArrayDynamicIndexing")

  var enable13: VkPhysicalDeviceVulkan13Features
  enable13.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES
  enable13.dynamicRendering = uint32(VK_TRUE)
  enable13.synchronization2 = uint32(VK_TRUE)
  var enable12: VkPhysicalDeviceVulkan12Features
  enable12.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES
  enable12.pNext = addr enable13
  enable12.timelineSemaphore = uint32(VK_TRUE)
  enable12.descriptorIndexing = uint32(VK_TRUE)
  var enableIndexing: VkPhysicalDeviceDescriptorIndexingFeatures
  enableIndexing.sType =
    VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_FEATURES
  enableIndexing.pNext = addr enable12
  enableIndexing.descriptorBindingPartiallyBound = uint32(VK_TRUE)
  var enableFeatures: VkPhysicalDeviceFeatures
  enableFeatures.shaderSampledImageArrayDynamicIndexing = uint32(VK_TRUE)
  var deviceInfo: VkDeviceCreateInfo
  deviceInfo.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO
  deviceInfo.pNext = addr enableIndexing
  deviceInfo.pEnabledFeatures = addr enableFeatures
  var priority = 1.0'f32
  var queueInfo: VkDeviceQueueCreateInfo
  queueInfo.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO
  queueInfo.queueFamilyIndex = family
  queueInfo.queueCount = 1
  queueInfo.pQueuePriorities = addr priority
  deviceInfo.queueCreateInfoCount = 1
  deviceInfo.pQueueCreateInfos = addr queueInfo

  var deviceExtensions: array[1, cstring]
  var deviceExtensionCount: uint32 = 0
  var availableDeviceExtensions: uint32
  if vkEnumerateDeviceExtensionProperties(g.physical, nil,
       addr availableDeviceExtensions, nil) == VK_SUCCESS and
     availableDeviceExtensions > 0:
    var propertiesSeq = newSeq[VkExtensionProperties](
      int(availableDeviceExtensions))
    if vkEnumerateDeviceExtensionProperties(g.physical, nil,
         addr availableDeviceExtensions, addr propertiesSeq[0]) == VK_SUCCESS:
      for properties in propertiesSeq:
        if extensionName(properties) == "VK_KHR_swapchain":
          deviceExtensions[0] = "VK_KHR_swapchain"
          deviceExtensionCount = 1
          g.swapchainSupported = true
          break
  deviceInfo.enabledExtensionCount = deviceExtensionCount
  deviceInfo.ppEnabledExtensionNames =
    (if deviceExtensionCount > 0: cast[pointer](addr deviceExtensions[0]) else: nil)

  if not bvkCheck(vkCreateDevice(g.physical, addr deviceInfo, nil,
                                addr g.device), BvkReInit, "vkCreateDevice"):
    return false
  vkGetDeviceQueue(g.device, family, 0, addr g.queue)
  bvkLog(deviceNameString(properties))
  if properties.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU:
    bvkLog("running on a software Vulkan device")

  var poolInfo: VkCommandPoolCreateInfo
  poolInfo.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO
  poolInfo.flags = uint32(VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT)
  poolInfo.queueFamilyIndex = family
  if not bvkCheck(vkCreateCommandPool(g.device, addr poolInfo, nil,
                                     addr g.commandPool),
                  BvkReInit, "vkCreateCommandPool"):
    return false
  var allocInfo: VkCommandBufferAllocateInfo
  allocInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
  allocInfo.commandPool = g.commandPool
  allocInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
  allocInfo.commandBufferCount = BvkFramesInFlight
  if not bvkCheck(vkAllocateCommandBuffers(g.device, addr allocInfo,
                                          addr g.commands[0]),
                  BvkReInit, "vkAllocateCommandBuffers"):
    return false

  var typeInfo: VkSemaphoreTypeCreateInfo
  typeInfo.sType = VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO
  typeInfo.semaphoreType = VK_SEMAPHORE_TYPE_TIMELINE
  typeInfo.initialValue = 0
  var semaphoreInfo: VkSemaphoreCreateInfo
  semaphoreInfo.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
  semaphoreInfo.pNext = addr typeInfo
  if not bvkCheck(vkCreateSemaphore(g.device, addr semaphoreInfo, nil,
                                   addr g.timeline),
                  BvkReInit, "vkCreateSemaphore"):
    return false

  if not bvkCreateHostBuffer(uint64(BvkRingBytes), addr g.ring,
                             addr g.ringMemory, cast[ptr pointer](addr g.ringMap)):
    return false

  var samplerInfo: VkSamplerCreateInfo
  samplerInfo.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO
  samplerInfo.magFilter = VK_FILTER_NEAREST
  samplerInfo.minFilter = VK_FILTER_NEAREST
  samplerInfo.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST
  samplerInfo.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
  samplerInfo.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
  samplerInfo.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE
  samplerInfo.maxLod = 0.0'f32
  if not bvkCheck(vkCreateSampler(g.device, addr samplerInfo, nil,
                                 addr g.sampler),
                  BvkReInit, "vkCreateSampler"):
    return false

  var binding: VkDescriptorSetLayoutBinding
  binding.binding = 0
  binding.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
  binding.descriptorCount = 15
  binding.stageFlags = uint32(VK_SHADER_STAGE_FRAGMENT_BIT)
  var bindingFlags: uint32 = uint32(VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT)
  var bindingFlagsInfo: VkDescriptorSetLayoutBindingFlagsCreateInfo
  bindingFlagsInfo.sType =
    VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO
  bindingFlagsInfo.bindingCount = 1
  bindingFlagsInfo.pBindingFlags = addr bindingFlags
  var layoutInfo: VkDescriptorSetLayoutCreateInfo
  layoutInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO
  layoutInfo.pNext = addr bindingFlagsInfo
  layoutInfo.bindingCount = 1
  layoutInfo.pBindings = addr binding
  if not bvkCheck(vkCreateDescriptorSetLayout(g.device, addr layoutInfo, nil,
                                              addr g.setLayout),
                  BvkReInit, "vkCreateDescriptorSetLayout"):
    return false
  var poolSize: VkDescriptorPoolSize
  poolSize.`type` = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
  poolSize.descriptorCount = 15
  var descriptorPoolInfo: VkDescriptorPoolCreateInfo
  descriptorPoolInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO
  descriptorPoolInfo.maxSets = 1
  descriptorPoolInfo.poolSizeCount = 1
  descriptorPoolInfo.pPoolSizes = addr poolSize
  if not bvkCheck(vkCreateDescriptorPool(g.device, addr descriptorPoolInfo,
                                        nil, addr g.descriptorPool),
                  BvkReInit, "vkCreateDescriptorPool"):
    return false
  var setInfo: VkDescriptorSetAllocateInfo
  setInfo.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO
  setInfo.descriptorPool = g.descriptorPool
  setInfo.descriptorSetCount = 1
  setInfo.pSetLayouts = addr g.setLayout
  if not bvkCheck(vkAllocateDescriptorSets(g.device, addr setInfo,
                                          addr g.descriptorSet),
                  BvkReInit, "vkAllocateDescriptorSets"):
    return false

  var pushRange: VkPushConstantRange
  pushRange.stageFlags = uint32(VK_SHADER_STAGE_VERTEX_BIT) or
                         uint32(VK_SHADER_STAGE_FRAGMENT_BIT)
  pushRange.size = uint32(sizeof(BvkPush))
  var pipelineLayoutInfo: VkPipelineLayoutCreateInfo
  pipelineLayoutInfo.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO
  pipelineLayoutInfo.setLayoutCount = 1
  pipelineLayoutInfo.pSetLayouts = addr g.setLayout
  pipelineLayoutInfo.pushConstantRangeCount = 1
  pipelineLayoutInfo.pPushConstantRanges = addr pushRange
  if not bvkCheck(vkCreatePipelineLayout(g.device, addr pipelineLayoutInfo,
                                        nil, addr g.pipelineLayout),
                  BvkReInit, "vkCreatePipelineLayout"):
    return false

  g.vertShader = bvkShader(unsafeAddr BvkVertSpv[0], BvkVertSpv.len)
  g.fragShader = bvkShader(unsafeAddr BvkFragSpv[0], BvkFragSpv.len)
  g.fragSolidShader = bvkShader(unsafeAddr BvkFragSolidSpv[0],
                               BvkFragSolidSpv.len)
  if g.vertShader == nil or g.fragShader == nil or g.fragSolidShader == nil:
    return false
  if not bvkCreatePipeline(g.fragSolidShader, 0, addr g.pipelines[0]): # fill
    return false
  if not bvkCreatePipeline(g.fragShader, 1, addr g.pipelines[1]): # textured
    return false
  if not bvkCreatePipeline(g.fragSolidShader, 2, addr g.pipelines[2]): # blend
    return false
  if not bvkCreatePipeline(g.fragShader, 2, addr g.pipelines[3]): # ui cutout
    return false
  if not bvkCreatePipeline(g.fragShader, 2, addr g.pipelines[4]): # alpha
    return false

  # 1x1 transparent placeholder for cleared slots.
  if not bvkCreateImage(1, 1, VK_FORMAT_R8G8B8A8_UNORM,
                        uint32(VK_IMAGE_USAGE_SAMPLED_BIT) or
                        uint32(VK_IMAGE_USAGE_TRANSFER_DST_BIT),
                        addr g.dummy.image, addr g.dummy.memory,
                        addr g.dummy.view):
    return false
  g.dummy.width = 1
  g.dummy.height = 1
  for i in 0 ..< 15:
    var info: VkDescriptorImageInfo
    info.sampler = g.sampler
    info.imageView = g.dummy.view
    info.imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
    var write: VkWriteDescriptorSet
    write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
    write.dstSet = g.descriptorSet
    write.dstBinding = 0
    write.dstArrayElement = uint32(i)
    write.descriptorCount = 1
    write.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
    write.pImageInfo = addr info
    vkUpdateDescriptorSets(g.device, 1, addr write, 0, nil)

  g.ready = true
  true

proc bvkDetachSurface()

proc bvkShutdown() {.exportc: "bvk_shutdown", cdecl.} =
  if g.device != nil:
    discard vkDeviceWaitIdle(g.device)
    bvkDetachSurface()
    for i in 0 ..< 15:
      bvkDestroyTexture(addr g.textures[i])
    bvkDestroyTexture(addr g.dummy)
    for i in 0 ..< BvkMaxFramebuffers:
      let fb = addr g.framebuffers[i]
      if not fb.used:
        continue
      if fb.view != nil:
        vkDestroyImageView(g.device, fb.view, nil)
      if fb.image != nil:
        vkDestroyImage(g.device, fb.image, nil)
      if fb.memory != nil:
        vkFreeMemory(g.device, fb.memory, nil)
      if fb.readback != nil:
        vkDestroyBuffer(g.device, fb.readback, nil)
      if fb.readbackMemory != nil:
        vkFreeMemory(g.device, fb.readbackMemory, nil)
    for i in 0 ..< 5:
      if g.pipelines[i] != nil:
        vkDestroyPipeline(g.device, g.pipelines[i], nil)
    if g.pipelineLayout != nil:
      vkDestroyPipelineLayout(g.device, g.pipelineLayout, nil)
    if g.vertShader != nil:
      vkDestroyShaderModule(g.device, g.vertShader, nil)
    if g.fragShader != nil:
      vkDestroyShaderModule(g.device, g.fragShader, nil)
    if g.fragSolidShader != nil:
      vkDestroyShaderModule(g.device, g.fragSolidShader, nil)
    if g.sampler != nil:
      vkDestroySampler(g.device, g.sampler, nil)
    if g.descriptorPool != nil:
      vkDestroyDescriptorPool(g.device, g.descriptorPool, nil)
    if g.setLayout != nil:
      vkDestroyDescriptorSetLayout(g.device, g.setLayout, nil)
    if g.captureBuffer != nil:
      vkDestroyBuffer(g.device, g.captureBuffer, nil)
      vkFreeMemory(g.device, g.captureMemory, nil)
      g.captureBuffer = nil
      g.captureCapacity = 0
    if g.ring != nil:
      vkDestroyBuffer(g.device, g.ring, nil)
    if g.ringMemory != nil:
      vkFreeMemory(g.device, g.ringMemory, nil)
    if g.timeline != nil:
      vkDestroySemaphore(g.device, g.timeline, nil)
    if g.commandPool != nil:
      vkDestroyCommandPool(g.device, g.commandPool, nil)
    vkDestroyDevice(g.device, nil)
  if g.instance != nil:
    vkDestroyInstance(g.instance, nil)
  g = BvkState()

proc bvkIsReady(): bool =
  g.ready and (g.lastError == 0 or g.lastError == BvkReOverflow)

proc bvkOneTimeSubmit(command: VkCommandBuffer): bool =
  var fenceInfo: VkFenceCreateInfo
  fenceInfo.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO
  var fence: VkFence
  if not bvkCheck(vkCreateFence(g.device, addr fenceInfo, nil, addr fence),
                  BvkReInit, "vkCreateFence"):
    return false
  var submit: VkSubmitInfo
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO
  submit.commandBufferCount = 1
  submit.pCommandBuffers = addr command
  let ok = bvkCheck(vkQueueSubmit(g.queue, 1, addr submit, fence), BvkReInit,
                    "vkQueueSubmit(upload)") and
           bvkCheck(vkWaitForFences(g.device, 1, addr fence, uint32(VK_TRUE),
                                   uint64.high),
                    BvkReInit, "vkWaitForFences(upload)")
  vkDestroyFence(g.device, fence, nil)
  ok

# ---------------------------------------------------------------------------
# Textures
# ---------------------------------------------------------------------------

proc bvkTextureSlotSet(slot, width, height: int,
                       argb: pointer): bool =
  if not bvkIsReady():
    return false
  if slot < 0 or slot >= 15 or width <= 0 or height <= 0 or
     width > BvkMaxDim or height > BvkMaxDim or argb == nil:
    return bvkFail(BvkReTexture, "invalid texture slot arguments")
  let texture = addr g.textures[slot]
  bvkDestroyTexture(texture)
  # The caller hands over A8R8G8B8 words, the same buffer the RSX uploads;
  # on a little-endian host that is B,G,R,A, exactly B8G8R8A8_UNORM.
  if not bvkCreateImage(width, height, VK_FORMAT_B8G8R8A8_UNORM,
                        uint32(VK_IMAGE_USAGE_SAMPLED_BIT) or
                        uint32(VK_IMAGE_USAGE_TRANSFER_DST_BIT),
                        addr texture.image, addr texture.memory,
                        addr texture.view):
    return false
  texture.width = width
  texture.height = height
  g.lastError = 0

  let size = uint64(width) * uint64(height) * 4'u64
  var staging: VkBuffer
  var stagingMemory: VkDeviceMemory
  var mapped: pointer
  var bufferInfo: VkBufferCreateInfo
  bufferInfo.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO
  bufferInfo.size = size
  bufferInfo.usage = uint32(VK_BUFFER_USAGE_TRANSFER_SRC_BIT)
  if not bvkCheck(vkCreateBuffer(g.device, addr bufferInfo, nil, addr staging),
                  BvkReTexture, "vkCreateBuffer(staging)"):
    return false
  var requirements: VkMemoryRequirements
  vkGetBufferMemoryRequirements(g.device, staging, addr requirements)
  let typ = bvkMemoryType(requirements.memoryTypeBits,
                          uint32(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT) or
                          uint32(VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
  var alloc: VkMemoryAllocateInfo
  alloc.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO
  alloc.allocationSize = requirements.size
  alloc.memoryTypeIndex = typ
  if not bvkCheck(vkAllocateMemory(g.device, addr alloc, nil,
                                  addr stagingMemory),
                  BvkReTexture, "vkAllocateMemory(staging)") or
     not bvkCheck(vkBindBufferMemory(g.device, staging, stagingMemory, 0),
                  BvkReTexture, "vkBindBufferMemory(staging)") or
     not bvkCheck(vkMapMemory(g.device, stagingMemory, 0, VK_WHOLE_SIZE, 0,
                              addr mapped),
                  BvkReTexture, "vkMapMemory(staging)"):
    vkDestroyBuffer(g.device, staging, nil)
    vkFreeMemory(g.device, stagingMemory, nil)
    return false
  copyMem(mapped, argb, int(size))

  var allocInfo: VkCommandBufferAllocateInfo
  allocInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
  allocInfo.commandPool = g.commandPool
  allocInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
  allocInfo.commandBufferCount = 1
  var command: VkCommandBuffer
  if not bvkCheck(vkAllocateCommandBuffers(g.device, addr allocInfo,
                                          addr command),
                  BvkReTexture, "vkAllocateCommandBuffers(upload)"):
    vkDestroyBuffer(g.device, staging, nil)
    vkFreeMemory(g.device, stagingMemory, nil)
    return false
  var beginInfo: VkCommandBufferBeginInfo
  beginInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
  beginInfo.flags = uint32(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  discard vkBeginCommandBuffer(command, addr beginInfo)

  var barrier: VkImageMemoryBarrier
  barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
  barrier.oldLayout = VK_IMAGE_LAYOUT_UNDEFINED
  barrier.newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL
  barrier.srcQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.dstQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.image = texture.image
  barrier.subresourceRange.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  barrier.subresourceRange.levelCount = 1
  barrier.subresourceRange.layerCount = 1
  barrier.srcAccessMask = 0
  barrier.dstAccessMask = uint32(VK_ACCESS_TRANSFER_WRITE_BIT)
  vkCmdPipelineBarrier(command, uint32(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT),
                       uint32(VK_PIPELINE_STAGE_TRANSFER_BIT), 0, 0, nil, 0,
                       nil, 1, addr barrier)
  var region: VkBufferImageCopy
  region.imageSubresource.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  region.imageSubresource.layerCount = 1
  region.imageExtent.width = uint32(width)
  region.imageExtent.height = uint32(height)
  region.imageExtent.depth = 1
  vkCmdCopyBufferToImage(command, staging, texture.image,
                        VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, addr region)
  barrier.oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL
  barrier.newLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
  barrier.srcAccessMask = uint32(VK_ACCESS_TRANSFER_WRITE_BIT)
  barrier.dstAccessMask = uint32(VK_ACCESS_SHADER_READ_BIT)
  vkCmdPipelineBarrier(command, uint32(VK_PIPELINE_STAGE_TRANSFER_BIT),
                       uint32(VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT), 0, 0,
                       nil, 0, nil, 1, addr barrier)
  discard vkEndCommandBuffer(command)
  let ok = bvkOneTimeSubmit(command)
  vkFreeCommandBuffers(g.device, g.commandPool, 1, addr command)
  vkDestroyBuffer(g.device, staging, nil)
  vkFreeMemory(g.device, stagingMemory, nil)
  if not ok:
    return false

  var imageInfo: VkDescriptorImageInfo
  imageInfo.sampler = g.sampler
  imageInfo.imageView = texture.view
  imageInfo.imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
  var write: VkWriteDescriptorSet
  write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
  write.dstSet = g.descriptorSet
  write.dstBinding = 0
  write.dstArrayElement = uint32(slot)
  write.descriptorCount = 1
  write.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
  write.pImageInfo = addr imageInfo
  vkUpdateDescriptorSets(g.device, 1, addr write, 0, nil)
  true

proc bvkTextureSlotClear(slot: int) =
  if not g.ready or slot < 0 or slot >= 15:
    return
  bvkDestroyTexture(addr g.textures[slot])
  var imageInfo: VkDescriptorImageInfo
  imageInfo.sampler = g.sampler
  imageInfo.imageView = g.dummy.view
  imageInfo.imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL
  var write: VkWriteDescriptorSet
  write.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET
  write.dstSet = g.descriptorSet
  write.dstBinding = 0
  write.dstArrayElement = uint32(slot)
  write.descriptorCount = 1
  write.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER
  write.pImageInfo = addr imageInfo
  vkUpdateDescriptorSets(g.device, 1, addr write, 0, nil)

# ---------------------------------------------------------------------------
# Framebuffers and frames
# ---------------------------------------------------------------------------

proc bvkFramebuffer(id, width, height: int): bool =
  if id < 0 or id >= BvkMaxFramebuffers or width <= 0 or height <= 0 or
     width > BvkMaxDim or height > BvkMaxDim:
    return bvkFail(BvkReFramebuffer, "invalid framebuffer arguments")
  let fb = addr g.framebuffers[id]
  if fb.used and fb.width == width and fb.height == height:
    return true
  if fb.used:
    vkDestroyImageView(g.device, fb.view, nil)
    vkDestroyImage(g.device, fb.image, nil)
    vkFreeMemory(g.device, fb.memory, nil)
    vkDestroyBuffer(g.device, fb.readback, nil)
    vkFreeMemory(g.device, fb.readbackMemory, nil)
  fb[] = BvkFramebuffer()
  if not bvkCreateImage(width, height, VK_FORMAT_R8G8B8A8_UNORM,
                        uint32(VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) or
                        uint32(VK_IMAGE_USAGE_TRANSFER_SRC_BIT),
                        addr fb.image, addr fb.memory, addr fb.view):
    return false
  if not bvkCreateHostBuffer(uint64(width) * uint64(height) * 4'u64,
                             addr fb.readback, addr fb.readbackMemory,
                             addr fb.readbackMap):
    return false
  fb.used = true
  fb.width = width
  fb.height = height
  true

proc bvkBeginFrame(clearRgb: uint32): bool =
  if not bvkIsReady():
    return false
  if g.frameActive:
    return bvkFail(BvkRePresent, "frame already active")
  if g.submitted >= uint64(BvkFramesInFlight):
    if not bvkWaitTimeline(g.submitted - uint64(BvkFramesInFlight - 1)):
      return false
  let command = g.commands[int(g.submitted mod uint64(BvkFramesInFlight))]
  if not bvkCheck(vkResetCommandBuffer(command, 0), BvkRePresent,
                  "vkResetCommandBuffer"):
    return false
  var begin: VkCommandBufferBeginInfo
  begin.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
  begin.flags = uint32(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  if not bvkCheck(vkBeginCommandBuffer(command, addr begin), BvkRePresent,
                  "vkBeginCommandBuffer"):
    return false
  g.clearRgb = clearRgb
  g.ringUsed = 0
  g.batchCount = 0
  g.frameActive = true
  true

proc bvkDrawBatch(kind: uint32, slot: int, scissor: ptr int32,
                  verts: ptr BvkVertex, vertCount: int): bool =
  if not g.frameActive:
    return bvkFail(BvkRePresent, "draw outside a frame")
  if kind < 1 or kind > 5 or verts == nil or vertCount <= 0:
    return bvkFail(BvkReOverflow, "invalid batch")
  if kind >= 2 and (slot < 0 or slot >= 15):
    return bvkFail(BvkReTexture, "invalid batch slot")
  let bytes = vertCount * sizeof(BvkVertex)
  let segment = int(BvkRingBytes) div BvkFramesInFlight
  if g.ringUsed + bytes > segment or g.batchCount >= BvkMaxBatches:
    return bvkFail(BvkReOverflow, "vertex ring or batch list full")
  let base = int(g.submitted mod uint64(BvkFramesInFlight)) * segment
  copyMem(offsetPtr(g.ringMap, base + g.ringUsed), verts, bytes)
  let batches = cast[ptr UncheckedArray[BvkBatch]](g.batches)
  let batch = addr batches[g.batchCount]
  inc g.batchCount
  batch.kind = kind
  batch.slot = int32(slot)
  batch.alpha = verts[].color shr 24
  batch.first = uint32(g.ringUsed div sizeof(BvkVertex))
  batch.count = uint32(vertCount)
  batch.hasScissor = 0
  if scissor != nil:
    batch.hasScissor = 1
    copyMem(addr batch.scissor[0], scissor, sizeof(batch.scissor))
  g.ringUsed += bytes
  true

proc imageBarrier(command: VkCommandBuffer, image: VkImage, oldLayout,
                  newLayout: cint, srcAccess, dstAccess, srcStage,
                  dstStage: uint32) =
  var barrier: VkImageMemoryBarrier
  barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
  barrier.oldLayout = oldLayout
  barrier.newLayout = newLayout
  barrier.srcQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.dstQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.image = image
  barrier.subresourceRange.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  barrier.subresourceRange.levelCount = 1
  barrier.subresourceRange.layerCount = 1
  barrier.srcAccessMask = srcAccess
  barrier.dstAccessMask = dstAccess
  vkCmdPipelineBarrier(command, srcStage, dstStage, 0, 0, nil, 0, nil, 1,
                       addr barrier)

proc bvkEndFrame(framebufferId: int): bool =
  if not g.frameActive:
    return bvkFail(BvkRePresent, "no active frame")
  if framebufferId < 0 or framebufferId >= BvkMaxFramebuffers or
     not g.framebuffers[framebufferId].used:
    return bvkFail(BvkReFramebuffer, "unknown framebuffer")
  let fb = addr g.framebuffers[framebufferId]
  let command = g.commands[int(g.submitted mod uint64(BvkFramesInFlight))]

  imageBarrier(command, fb.image, VK_IMAGE_LAYOUT_UNDEFINED,
               VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL, 0,
               uint32(VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT),
               uint32(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT),
               uint32(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT))

  var color: VkRenderingAttachmentInfo
  color.sType = VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO
  color.imageView = fb.view
  color.imageLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL
  color.loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR
  color.storeOp = VK_ATTACHMENT_STORE_OP_STORE
  color.clearValue.color.float32[0] = cfloat((g.clearRgb shr 16) and 0xff) / 255.0'f32
  color.clearValue.color.float32[1] = cfloat((g.clearRgb shr 8) and 0xff) / 255.0'f32
  color.clearValue.color.float32[2] = cfloat(g.clearRgb and 0xff) / 255.0'f32
  color.clearValue.color.float32[3] = 1.0'f32
  var rendering: VkRenderingInfo
  rendering.sType = VK_STRUCTURE_TYPE_RENDERING_INFO
  rendering.renderArea.extent.width = uint32(fb.width)
  rendering.renderArea.extent.height = uint32(fb.height)
  rendering.layerCount = 1
  rendering.colorAttachmentCount = 1
  rendering.pColorAttachments = addr color
  vkCmdBeginRendering(command, addr rendering)

  var viewport: VkViewport
  viewport.width = cfloat(fb.width)
  viewport.height = cfloat(fb.height)
  viewport.minDepth = 0.0'f32
  viewport.maxDepth = 1.0'f32
  vkCmdSetViewport(command, 0, 1, addr viewport)
  var fullScissor: VkRect2D
  fullScissor.extent.width = uint32(fb.width)
  fullScissor.extent.height = uint32(fb.height)
  vkCmdSetScissor(command, 0, 1, addr fullScissor)

  let segment = int(BvkRingBytes) div BvkFramesInFlight
  let base = int(g.submitted mod uint64(BvkFramesInFlight)) * segment
  let batches = cast[ptr UncheckedArray[BvkBatch]](g.batches)
  for i in 0 ..< g.batchCount:
    let batch = addr batches[i]
    vkCmdBindPipeline(command, 0, g.pipelines[int(batch.kind) - 1])
    vkCmdBindDescriptorSets(command, 0, g.pipelineLayout, 0, 1,
                           addr g.descriptorSet, 0, nil)
    var push: BvkPush
    push.screenW = cfloat(fb.width)
    push.screenH = cfloat(fb.height)
    push.slot = batch.slot
    push.cutout = (if batch.kind == 4 or batch.kind == 5: 1 else: 0)
    vkCmdPushConstants(command, g.pipelineLayout,
                       uint32(VK_SHADER_STAGE_VERTEX_BIT) or
                       uint32(VK_SHADER_STAGE_FRAGMENT_BIT),
                       0, uint32(sizeof(push)), addr push)
    if batch.hasScissor != 0:
      var x = int(batch.scissor[0])
      if x < 0: x = 0
      var y = int(batch.scissor[1])
      if y < 0: y = 0
      var w = int(batch.scissor[2])
      var h = int(batch.scissor[3])
      if x + w > fb.width: w = fb.width - x
      if y + h > fb.height: h = fb.height - y
      if w < 0: w = 0
      if h < 0: h = 0
      var scissor: VkRect2D
      scissor.offset.x = int32(x)
      scissor.offset.y = int32(y)
      scissor.extent.width = uint32(w)
      scissor.extent.height = uint32(h)
      vkCmdSetScissor(command, 0, 1, addr scissor)
    else:
      vkCmdSetScissor(command, 0, 1, addr fullScissor)
    if batch.kind == 3 or batch.kind == 4 or batch.kind == 5:
      let constant = cfloat(batch.alpha) / 255.0'f32
      var blendConstants = [constant, constant, constant, constant]
      vkCmdSetBlendConstants(command, addr blendConstants[0])
    var offset = uint64(base) + uint64(batch.first) * uint64(sizeof(BvkVertex))
    vkCmdBindVertexBuffers(command, 0, 1, addr g.ring, addr offset)
    vkCmdDraw(command, batch.count, 1, 0, 0)
  vkCmdEndRendering(command)

  imageBarrier(command, fb.image, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
               VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
               uint32(VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT),
               uint32(VK_ACCESS_TRANSFER_READ_BIT),
               uint32(VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT),
               uint32(VK_PIPELINE_STAGE_TRANSFER_BIT))
  var copy: VkBufferImageCopy
  copy.imageSubresource.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  copy.imageSubresource.layerCount = 1
  copy.imageExtent.width = uint32(fb.width)
  copy.imageExtent.height = uint32(fb.height)
  copy.imageExtent.depth = 1
  vkCmdCopyImageToBuffer(command, fb.image,
                        VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, fb.readback, 1,
                        addr copy)
  if not bvkCheck(vkEndCommandBuffer(command), BvkRePresent,
                  "vkEndCommandBuffer"):
    return false

  let signalValue = g.submitted + 1
  var timelineInfo: VkTimelineSemaphoreSubmitInfo
  timelineInfo.sType = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO
  timelineInfo.signalSemaphoreValueCount = 1
  timelineInfo.pSignalSemaphoreValues = addr signalValue
  var submit: VkSubmitInfo
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO
  submit.pNext = addr timelineInfo
  submit.commandBufferCount = 1
  submit.pCommandBuffers = addr command
  submit.signalSemaphoreCount = 1
  submit.pSignalSemaphores = addr g.timeline
  if not bvkCheck(vkQueueSubmit(g.queue, 1, addr submit, nil), BvkRePresent,
                  "vkQueueSubmit"):
    return false
  g.submitted = signalValue
  g.lastFramebuffer = framebufferId
  g.frameActive = false
  true

proc bvkReadPixels(dst: pointer, outWidth, outHeight: ptr cint): bool =
  if dst == nil or g.lastFramebuffer < 0 or
     not g.framebuffers[g.lastFramebuffer].used:
    return false
  if not bvkWaitTimeline(g.submitted):
    return false
  let fb = addr g.framebuffers[g.lastFramebuffer]
  copyMem(dst, fb.readbackMap, int(uint64(fb.width) * uint64(fb.height) * 4'u64))
  if outWidth != nil: outWidth[] = cint(fb.width)
  if outHeight != nil: outHeight[] = cint(fb.height)
  true

# ---------------------------------------------------------------------------
# Desktop present path: X11 surface + swapchain
# ---------------------------------------------------------------------------

proc bvkPresentResourcesDestroy() =
  for i in 0 ..< BvkFramesInFlight:
    if g.imageAvailable[i] != nil:
      vkDestroySemaphore(g.device, g.imageAvailable[i], nil)
      g.imageAvailable[i] = nil
    if g.renderFinished[i] != nil:
      vkDestroySemaphore(g.device, g.renderFinished[i], nil)
      g.renderFinished[i] = nil
    if g.presentFences[i] != nil:
      vkDestroyFence(g.device, g.presentFences[i], nil)
      g.presentFences[i] = nil
  if g.presentCommands[0] != nil:
    vkFreeCommandBuffers(g.device, g.commandPool, BvkFramesInFlight,
                         addr g.presentCommands[0])
    for i in 0 ..< BvkFramesInFlight:
      g.presentCommands[i] = nil

proc bvkPresentResourcesCreate(): bool =
  var semaphoreInfo: VkSemaphoreCreateInfo
  semaphoreInfo.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
  var fenceInfo: VkFenceCreateInfo
  fenceInfo.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO
  fenceInfo.flags = uint32(VK_FENCE_CREATE_SIGNALED_BIT)
  for i in 0 ..< BvkFramesInFlight:
    if not bvkCheck(vkCreateSemaphore(g.device, addr semaphoreInfo, nil,
                                     addr g.imageAvailable[i]),
                    BvkRePresent, "vkCreateSemaphore(image available)"):
      return false
    if not bvkCheck(vkCreateSemaphore(g.device, addr semaphoreInfo, nil,
                                     addr g.renderFinished[i]),
                    BvkRePresent, "vkCreateSemaphore(render finished)"):
      return false
    if not bvkCheck(vkCreateFence(g.device, addr fenceInfo, nil,
                                 addr g.presentFences[i]),
                    BvkRePresent, "vkCreateFence(present)"):
      return false
  var allocInfo: VkCommandBufferAllocateInfo
  allocInfo.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO
  allocInfo.commandPool = g.commandPool
  allocInfo.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY
  allocInfo.commandBufferCount = BvkFramesInFlight
  bvkCheck(vkAllocateCommandBuffers(g.device, addr allocInfo,
                                   addr g.presentCommands[0]),
           BvkRePresent, "vkAllocateCommandBuffers(present)")

proc bvkSwapchainDestroy() =
  for i in 0 ..< int(g.swapchainImageCount):
    if g.swapchainViews[i] != nil:
      vkDestroyImageView(g.device, g.swapchainViews[i], nil)
      g.swapchainViews[i] = nil
  g.swapchainImageCount = 0
  if g.swapchain != nil:
    vkDestroySwapchainKHR(g.device, g.swapchain, nil)
    g.swapchain = nil

proc bvkFormatIsSrgb(format: VkFormat): bool =
  case format
  of VK_FORMAT_R8G8B8A8_SRGB, VK_FORMAT_B8G8R8A8_SRGB: true
  else: false

proc bvkSwapchainCreate(width, height: int): bool =
  var caps: VkSurfaceCapabilitiesKHR
  if not bvkCheck(vkGetPhysicalDeviceSurfaceCapabilitiesKHR(
                    g.physical, g.surface, addr caps),
                  BvkRePresent, "vkGetPhysicalDeviceSurfaceCapabilitiesKHR"):
    return false
  if (caps.supportedUsageFlags and uint32(VK_IMAGE_USAGE_TRANSFER_DST_BIT)) == 0:
    return bvkFail(BvkRePresent,
                   "surface does not support TRANSFER_DST images")

  var formatCount: uint32
  discard vkGetPhysicalDeviceSurfaceFormatsKHR(g.physical, g.surface,
                                              addr formatCount, nil)
  if formatCount == 0:
    return bvkFail(BvkRePresent, "surface has no formats")
  var formats = newSeq[VkSurfaceFormatKHR](int(formatCount))
  discard vkGetPhysicalDeviceSurfaceFormatsKHR(g.physical, g.surface,
                                              addr formatCount, addr formats[0])
  var chosen = formats[0]
  var haveChoice = false
  for format in formats:
    if not haveChoice and format.format == VK_FORMAT_B8G8R8A8_UNORM and
       format.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR:
      chosen = format
      haveChoice = true
  for format in formats:
    if not haveChoice and format.format == VK_FORMAT_R8G8B8A8_UNORM and
       format.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR:
      chosen = format
      haveChoice = true

  var presentMode = cint(VK_PRESENT_MODE_FIFO_KHR)
  var modeCount: uint32
  discard vkGetPhysicalDeviceSurfacePresentModesKHR(g.physical, g.surface,
                                                   addr modeCount, nil)
  if modeCount > 0:
    var modes = newSeq[cint](int(modeCount))
    discard vkGetPhysicalDeviceSurfacePresentModesKHR(
      g.physical, g.surface, addr modeCount, cast[pointer](addr modes[0]))
    if g.presentationHz == 30:
      for mode in modes:
        if mode == cint(VK_PRESENT_MODE_FIFO_RELAXED_KHR):
          presentMode = cint(VK_PRESENT_MODE_FIFO_RELAXED_KHR)

  var extent: VkExtent2D
  if caps.currentExtent.width != 0xFFFFFFFF'u32:
    extent = caps.currentExtent
  else:
    var w = width
    var h = height
    if w <= 0: w = g.width
    if h <= 0: h = g.height
    if uint32(w) < caps.minImageExtent.width: w = int(caps.minImageExtent.width)
    if uint32(w) > caps.maxImageExtent.width: w = int(caps.maxImageExtent.width)
    if uint32(h) < caps.minImageExtent.height: h = int(caps.minImageExtent.height)
    if uint32(h) > caps.maxImageExtent.height: h = int(caps.maxImageExtent.height)
    extent.width = uint32(w)
    extent.height = uint32(h)

  var imageCount = caps.minImageCount + 1
  if caps.maxImageCount > 0 and imageCount > caps.maxImageCount:
    imageCount = caps.maxImageCount
  if imageCount > uint32(BvkMaxSwapchainImages):
    imageCount = uint32(BvkMaxSwapchainImages)

  var composite = uint32(VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR)
  if (caps.supportedCompositeAlpha and composite) == 0:
    for option in [uint32(VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR),
                   uint32(VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR),
                   uint32(VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR)]:
      if (caps.supportedCompositeAlpha and option) != 0:
        composite = option
        break

  var info: VkSwapchainCreateInfoKHR
  info.sType = VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR
  info.surface = g.surface
  info.minImageCount = imageCount
  info.imageFormat = chosen.format
  info.imageColorSpace = chosen.colorSpace
  info.imageExtent = extent
  info.imageArrayLayers = 1
  info.imageUsage = uint32(VK_IMAGE_USAGE_TRANSFER_DST_BIT)
  g.swapchainCanCapture =
    (caps.supportedUsageFlags and uint32(VK_IMAGE_USAGE_TRANSFER_SRC_BIT)) != 0
  if g.swapchainCanCapture:
    info.imageUsage = info.imageUsage or uint32(VK_IMAGE_USAGE_TRANSFER_SRC_BIT)
  info.imageSharingMode = VK_SHARING_MODE_EXCLUSIVE
  info.preTransform = caps.currentTransform
  info.compositeAlpha = cint(composite)
  info.presentMode = presentMode
  info.clipped = uint32(VK_TRUE)
  info.oldSwapchain = g.swapchain

  var swapchain: VkSwapchainKHR
  if not bvkCheck(vkCreateSwapchainKHR(g.device, addr info, nil, addr swapchain),
                  BvkRePresent, "vkCreateSwapchainKHR"):
    return false

  var actual: uint32
  discard vkGetSwapchainImagesKHR(g.device, swapchain, addr actual, nil)
  if actual == 0 or actual > uint32(BvkMaxSwapchainImages):
    vkDestroySwapchainKHR(g.device, swapchain, nil)
    return bvkFail(BvkRePresent,
                   "swapchain image count outside the 1..8 range")
  var images: array[BvkMaxSwapchainImages, VkImage]
  var views: array[BvkMaxSwapchainImages, VkImageView]
  if not bvkCheck(vkGetSwapchainImagesKHR(g.device, swapchain, addr actual,
                                         addr images[0]),
                  BvkRePresent, "vkGetSwapchainImagesKHR"):
    vkDestroySwapchainKHR(g.device, swapchain, nil)
    return false
  for i in 0 ..< int(actual):
    var viewInfo: VkImageViewCreateInfo
    viewInfo.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO
    viewInfo.image = images[i]
    viewInfo.viewType = VK_IMAGE_VIEW_TYPE_2D
    viewInfo.format = chosen.format
    viewInfo.subresourceRange.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
    viewInfo.subresourceRange.levelCount = 1
    viewInfo.subresourceRange.layerCount = 1
    if not bvkCheck(vkCreateImageView(g.device, addr viewInfo, nil,
                                     addr views[i]),
                    BvkRePresent, "vkCreateImageView(swapchain)"):
      for j in 0 ..< i:
        vkDestroyImageView(g.device, views[j], nil)
      vkDestroySwapchainKHR(g.device, swapchain, nil)
      return false

  if g.swapchain != nil:
    discard vkDeviceWaitIdle(g.device)
  bvkSwapchainDestroy()
  g.swapchain = swapchain
  g.swapchainFormat = chosen.format
  g.swapchainWidth = extent.width
  g.swapchainHeight = extent.height
  g.swapchainImageCount = actual
  for i in 0 ..< int(actual):
    g.swapchainImages[i] = images[i]
    g.swapchainViews[i] = views[i]
  inc g.swapchainCreates
  bvkLog("swapchain " & $extent.width & "x" & $extent.height & ", " &
         $actual & " images, format " & $chosen.format & ", mode " &
         $presentMode)
  true

proc bvkSurfaceAttachFail(): bool =
  if g.surface != nil and g.surfaceOwned:
    vkDestroySurfaceKHR(g.instance, g.surface, nil)
  g.surface = nil
  g.surfaceOwned = false
  g.surfaceAttached = false
  false

proc bvkSurfaceAttachCommon(width, height: int): bool =
  var supported: uint32
  discard vkGetPhysicalDeviceSurfaceSupportKHR(g.physical, g.queueFamily,
                                              g.surface, addr supported)
  if supported != uint32(VK_TRUE):
    discard bvkFail(BvkRePresent, "graphics queue family cannot present here")
    return bvkSurfaceAttachFail()
  if not bvkPresentResourcesCreate():
    return bvkSurfaceAttachFail()
  var w = width
  var h = height
  if w <= 0: w = g.width
  if h <= 0: h = g.height
  if not bvkSwapchainCreate(w, h):
    bvkPresentResourcesDestroy()
    return bvkSurfaceAttachFail()
  if bvkFormatIsSrgb(g.swapchainFormat):
    discard bvkFail(BvkRePresent,
      "swapchain format is sRGB; the UNORM render target would be " &
      "gamma-shifted by the present blit")
    bvkPresentResourcesDestroy()
    bvkSwapchainDestroy()
    return bvkSurfaceAttachFail()
  g.surfaceAttached = true
  true

proc bvkAttachVkSurface(surface: uint64, width, height: int): bool =
  if not g.ready:
    return bvkFail(BvkReInit, "bvk_attach_vk_surface before bvk_init")
  if surface == 0:
    return bvkFail(BvkRePresent, "attach needs a VkSurfaceKHR")
  if not g.desktopSurface or not g.swapchainSupported:
    return bvkFail(BvkRePresent, "device lacks VK_KHR_surface/swapchain")
  if g.surface != nil or g.swapchain != nil:
    bvkDetachSurface()
  g.surface = cast[VkSurfaceKHR](uint(surface))
  g.surfaceOwned = false
  g.nativeDisplay = nil
  g.nativeWindow = 0
  bvkSurfaceAttachCommon(width, height)

proc bvkPresentSwapchain(framebufferId: int): bool

proc bvkPresentCapture(framebufferId: int, dst: pointer, outWidth,
                       outHeight: ptr cint): bool =
  if g.swapchain == nil or dst == nil:
    return false
  if not g.swapchainCanCapture:
    return bvkFail(BvkRePresent, "swapchain images are not TRANSFER_SRC")
  let needed = int(uint64(g.swapchainWidth) * uint64(g.swapchainHeight) * 4'u64)
  if needed > g.captureCapacity:
    if g.captureBuffer != nil:
      vkDestroyBuffer(g.device, g.captureBuffer, nil)
      vkFreeMemory(g.device, g.captureMemory, nil)
    if not bvkCreateHostBuffer(uint64(needed), addr g.captureBuffer,
                               addr g.captureMemory, addr g.captureMap):
      return false
    g.captureCapacity = needed
  g.captureDst = dst
  g.captureWidth = outWidth
  g.captureHeight = outHeight
  g.captured = false
  let ok = bvkPresentSwapchain(framebufferId)
  g.captureDst = nil
  ok and g.captured

proc bvkSwapchainFormat(): cint =
  if g.swapchain != nil: cint(g.swapchainFormat) else: -1

proc bvkVkInstance(): uint64 =
  uint64(cast[uint](g.instance))

proc bvkAttachSurface(native: ptr BvkNativeWindow, width,
                      height: int): bool =
  if not g.ready:
    return bvkFail(BvkReInit, "bvk_attach_surface before bvk_init")
  if native == nil or native.display == nil or native.window == 0:
    return bvkFail(BvkRePresent, "attach needs an X11 display and window")
  if not g.xlibSurface or not g.swapchainSupported:
    return bvkFail(BvkRePresent, "device lacks VK_KHR_surface/xlib/swapchain")
  if g.surface != nil and (g.nativeDisplay != native.display or
                        g.nativeWindow != uint64(native.window)):
    bvkDetachSurface()
  if g.surface == nil:
    var surfaceInfo: VkXlibSurfaceCreateInfoKHR
    surfaceInfo.sType = VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR
    surfaceInfo.dpy = native.display
    surfaceInfo.window = native.window
    if not bvkCheck(vkCreateXlibSurfaceKHR(g.instance, addr surfaceInfo, nil,
                                          addr g.surface),
                    BvkRePresent, "vkCreateXlibSurfaceKHR"):
      return false
    g.surfaceOwned = true
  g.nativeDisplay = native.display
  g.nativeWindow = uint64(native.window)
  bvkSurfaceAttachCommon(width, height)

proc bvkDetachSurface() =
  if not g.ready or g.device == nil:
    return
  discard vkDeviceWaitIdle(g.device)
  bvkSwapchainDestroy()
  bvkPresentResourcesDestroy()
  if g.surface != nil and g.surfaceOwned:
    vkDestroySurfaceKHR(g.instance, g.surface, nil)
  g.surface = nil
  g.surfaceOwned = false
  g.surfaceAttached = false
  g.nativeDisplay = nil
  g.nativeWindow = 0
  g.presentFrame = 0
  g.swapchainCreates = 0
  g.surfaceOutOfDate = 0
  g.surfaceSuboptimal = 0
  g.lastPresentNs = 0
  g.refreshNs = 0
  g.paceDelayNs = 0
  g.sampleCount = 0
  g.sampleIndex = 0
  g.presents = 0

proc bvkMonotonicNs(): uint64 =
  uint64(getMonoTime().ticks)

proc bvkDisplayFrameNs(): uint64 =
  if g.refreshNs != 0: g.refreshNs else: 16666666'u64

proc bvkSampleMedian(): uint64 =
  var values: array[15, uint64]
  let count = g.sampleCount
  if count == 0:
    return 0
  for i in 0 ..< count:
    values[i] = g.sampleNs[i]
  for i in 1 ..< count:
    let value = values[i]
    var j = i - 1
    while j >= 0 and values[j] > value:
      values[j + 1] = values[j]
      dec j
    values[j + 1] = value
  values[count div 2]

proc bvkPresentDue(now: uint64): bool =
  let frame = bvkDisplayFrameNs()
  if g.paceDelayNs == 0:
    g.paceDelayNs = frame * 2'u64 - frame div 10'u64
  if g.lastPresentNs == 0 or now - g.lastPresentNs >= g.paceDelayNs:
    return true
  false

proc bvkPacingUpdate(done: uint64) =
  if g.lastPresentNs == 0:
    g.lastPresentNs = done
    return
  let interval = done - g.lastPresentNs
  if g.presentationHz == 60:
    if interval > 4000000'u64 and interval < 100000000'u64:
      g.sampleNs[g.sampleIndex] = interval
      g.sampleIndex = (g.sampleIndex + 1) mod 15
      if g.sampleCount < 15:
        inc g.sampleCount
      g.refreshNs = bvkSampleMedian()
  g.lastPresentNs = done

proc bvkPresentImage(framebufferId: int, source: VkImage, sourceW,
                     sourceH: int): bool =
  ## Presents `source` (or the framebuffer image when source is nil) on the
  ## attached swapchain. The source must be in TRANSFER_SRC layout.
  if g.swapchain == nil:
    return false
  if source == nil and (framebufferId < 0 or
                        framebufferId >= BvkMaxFramebuffers or
                        not g.framebuffers[framebufferId].used):
    return false
  let srcImage = if source != nil: source else: g.framebuffers[framebufferId].image
  let srcWidth = if source != nil: sourceW else: g.framebuffers[framebufferId].width
  let srcHeight = if source != nil: sourceH else: g.framebuffers[framebufferId].height
  let slot = int(g.presentFrame mod uint64(BvkFramesInFlight))
  let now = bvkMonotonicNs()
  if bvkFormatIsSrgb(g.swapchainFormat):
    return bvkFail(BvkRePresent,
      "swapchain is sRGB and the target is UNORM: the present blit would " &
      "shift gamma")
  if g.presentationHz == 30 and not bvkPresentDue(now):
    return true

  if not bvkCheck(vkWaitForFences(g.device, 1, addr g.presentFences[slot],
                                 uint32(VK_TRUE), uint64.high),
                  BvkRePresent, "vkWaitForFences(present)"):
    return false

  var imageIndex: uint32
  var acquired = vkAcquireNextImageKHR(g.device, g.swapchain, uint64.high,
                                       g.imageAvailable[slot], nil,
                                       addr imageIndex)
  if acquired == VK_ERROR_OUT_OF_DATE_KHR or acquired == VK_SUBOPTIMAL_KHR:
    if acquired == VK_ERROR_OUT_OF_DATE_KHR:
      inc g.surfaceOutOfDate
    else:
      inc g.surfaceSuboptimal
    if not bvkSwapchainCreate(srcWidth, srcHeight):
      return false
    acquired = vkAcquireNextImageKHR(g.device, g.swapchain, uint64.high,
                                     g.imageAvailable[slot], nil,
                                     addr imageIndex)
  if acquired != VK_SUCCESS and acquired != VK_SUBOPTIMAL_KHR:
    discard bvkCheck(acquired, BvkRePresent, "vkAcquireNextImageKHR")
    return false

  let command = g.presentCommands[slot]
  discard vkResetCommandBuffer(command, 0)
  var begin: VkCommandBufferBeginInfo
  begin.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
  begin.flags = uint32(VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT)
  if not bvkCheck(vkBeginCommandBuffer(command, addr begin), BvkRePresent,
                  "vkBeginCommandBuffer(present)"):
    return false

  imageBarrier(command, g.swapchainImages[int(imageIndex)],
               VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
               0, uint32(VK_ACCESS_TRANSFER_WRITE_BIT),
               uint32(VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT),
               uint32(VK_PIPELINE_STAGE_TRANSFER_BIT))

  var blit: VkImageBlit
  blit.srcSubresource.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  blit.srcSubresource.layerCount = 1
  blit.srcOffsets[0] = VkOffset3D(x: 0, y: 0, z: 0)
  blit.srcOffsets[1] = VkOffset3D(x: int32(srcWidth), y: int32(srcHeight), z: 1)
  blit.dstSubresource.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  blit.dstSubresource.layerCount = 1
  blit.dstOffsets[0] = VkOffset3D(x: 0, y: 0, z: 0)
  blit.dstOffsets[1] = VkOffset3D(x: int32(g.swapchainWidth),
                                 y: int32(g.swapchainHeight), z: 1)
  vkCmdBlitImage(command, srcImage, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                 g.swapchainImages[int(imageIndex)],
                 VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, addr blit,
                 VK_FILTER_NEAREST)

  var oldLayout = cint(VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL)
  var newLayout = cint(VK_IMAGE_LAYOUT_PRESENT_SRC_KHR)
  var srcAccess = uint32(VK_ACCESS_TRANSFER_WRITE_BIT)
  var dstAccess = 0'u32
  var barrier: VkImageMemoryBarrier
  barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER
  barrier.srcQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.dstQueueFamilyIndex = uint32(VK_QUEUE_FAMILY_IGNORED)
  barrier.image = g.swapchainImages[int(imageIndex)]
  barrier.subresourceRange.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
  barrier.subresourceRange.levelCount = 1
  barrier.subresourceRange.layerCount = 1
  if g.captureDst != nil and g.swapchainCanCapture:
    newLayout = cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
    dstAccess = uint32(VK_ACCESS_TRANSFER_READ_BIT)
    barrier.oldLayout = oldLayout
    barrier.newLayout = newLayout
    barrier.srcAccessMask = srcAccess
    barrier.dstAccessMask = dstAccess
    vkCmdPipelineBarrier(command, uint32(VK_PIPELINE_STAGE_TRANSFER_BIT),
                         uint32(VK_PIPELINE_STAGE_TRANSFER_BIT), 0, 0, nil, 0,
                         nil, 1, addr barrier)
    var captureCopy: VkBufferImageCopy
    captureCopy.imageSubresource.aspectMask = uint32(VK_IMAGE_ASPECT_COLOR_BIT)
    captureCopy.imageSubresource.layerCount = 1
    captureCopy.imageExtent.width = g.swapchainWidth
    captureCopy.imageExtent.height = g.swapchainHeight
    captureCopy.imageExtent.depth = 1
    vkCmdCopyImageToBuffer(command, g.swapchainImages[int(imageIndex)],
                          VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                          g.captureBuffer, 1, addr captureCopy)
    oldLayout = cint(VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
    newLayout = cint(VK_IMAGE_LAYOUT_PRESENT_SRC_KHR)
    srcAccess = uint32(VK_ACCESS_TRANSFER_READ_BIT)
    dstAccess = 0
  barrier.oldLayout = oldLayout
  barrier.newLayout = newLayout
  barrier.srcAccessMask = srcAccess
  barrier.dstAccessMask = dstAccess
  vkCmdPipelineBarrier(command, uint32(VK_PIPELINE_STAGE_TRANSFER_BIT),
                       uint32(VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT), 0, 0, nil,
                       0, nil, 1, addr barrier)
  if not bvkCheck(vkEndCommandBuffer(command), BvkRePresent,
                  "vkEndCommandBuffer(present)"):
    return false

  var waitSemaphores: array[2, VkSemaphore]
  var waitValues: array[2, uint64]
  var waitStages: array[2, uint32]
  waitSemaphores[0] = g.timeline
  waitValues[0] = g.submitted
  waitStages[0] = uint32(VK_PIPELINE_STAGE_TRANSFER_BIT)
  waitSemaphores[1] = g.imageAvailable[slot]
  waitValues[1] = 0
  waitStages[1] = uint32(VK_PIPELINE_STAGE_TRANSFER_BIT)

  var timelineInfo: VkTimelineSemaphoreSubmitInfo
  timelineInfo.sType = VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO
  timelineInfo.waitSemaphoreValueCount = 2
  timelineInfo.pWaitSemaphoreValues = addr waitValues[0]
  var submit: VkSubmitInfo
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO
  submit.pNext = addr timelineInfo
  submit.waitSemaphoreCount = 2
  submit.pWaitSemaphores = addr waitSemaphores[0]
  submit.pWaitDstStageMask = addr waitStages[0]
  submit.commandBufferCount = 1
  submit.pCommandBuffers = addr command
  submit.signalSemaphoreCount = 1
  submit.pSignalSemaphores = addr g.renderFinished[slot]
  discard vkResetFences(g.device, 1, addr g.presentFences[slot])
  if not bvkCheck(vkQueueSubmit(g.queue, 1, addr submit,
                               g.presentFences[slot]),
                  BvkRePresent, "vkQueueSubmit(present)"):
    return false

  var present: VkPresentInfoKHR
  present.sType = VK_STRUCTURE_TYPE_PRESENT_INFO_KHR
  present.waitSemaphoreCount = 1
  present.pWaitSemaphores = addr g.renderFinished[slot]
  present.swapchainCount = 1
  present.pSwapchains = addr g.swapchain
  present.pImageIndices = addr imageIndex
  let presented = vkQueuePresentKHR(g.queue, addr present)
  inc g.presentFrame
  inc g.presents
  if g.captureDst != nil and g.swapchainCanCapture:
    let size = int(uint64(g.swapchainWidth) * uint64(g.swapchainHeight) * 4'u64)
    if vkWaitForFences(g.device, 1, addr g.presentFences[slot],
                       uint32(VK_TRUE), uint64.high) == VK_SUCCESS:
      copyMem(g.captureDst, g.captureMap, size)
      if g.captureWidth != nil: g.captureWidth[] = cint(g.swapchainWidth)
      if g.captureHeight != nil: g.captureHeight[] = cint(g.swapchainHeight)
      g.captured = true
  bvkPacingUpdate(bvkMonotonicNs())
  if presented == VK_ERROR_OUT_OF_DATE_KHR or presented == VK_SUBOPTIMAL_KHR:
    if presented == VK_ERROR_OUT_OF_DATE_KHR:
      inc g.surfaceOutOfDate
    else:
      inc g.surfaceSuboptimal
    return bvkSwapchainCreate(srcWidth, srcHeight)
  if presented != VK_SUCCESS:
    discard bvkCheck(presented, BvkRePresent, "vkQueuePresentKHR")
    return false
  true

proc bvkPresentSwapchain(framebufferId: int): bool =
  bvkPresentImage(framebufferId, nil, 0, 0)

proc bvkSwapchainAttached*(): bool =
  g.swapchain != nil

proc bvkPresentCoreImage*(image: VkImage, width, height: int): bool =
  ## Present an image produced outside the 2D framebuffer path (the core
  ## layer), reusing the same swapchain, pacing and capture code.
  if image == nil or width <= 0 or height <= 0:
    return false
  bvkPresentImage(-1, image, width, height)

proc bvkSurfaceStats(stats: ptr BvkSurfaceStats) =
  if stats == nil:
    return
  stats.swapchain_creates = cint(g.swapchainCreates)
  stats.out_of_date = cint(g.surfaceOutOfDate)
  stats.suboptimal = cint(g.surfaceSuboptimal)
  stats.presents = cint(g.presents)
  stats.swapchain_format = (if g.swapchain != nil: cint(g.swapchainFormat) else: -1)
  stats.refresh_us = cint(g.refreshNs div 1000'u64)
  stats.pace_delay_us = cint(g.paceDelayNs div 1000'u64)

# ---------------------------------------------------------------------------
# Accessors for the core Vulkan backend (rhi_vk.nim). The core layer shares
# this Vulkan instance/device instead of creating a second one.
# ---------------------------------------------------------------------------

proc bvkDeviceInitialized*(): bool = g.ready
proc bvkEnsureInit*(width, height: int, arena: pointer, arenaSize: int): bool =
  bvkInit(width, height, arena, arenaSize)
proc bvkDeviceHandle*(): VkDevice = g.device
proc bvkPhysicalHandle*(): VkPhysicalDevice = g.physical
proc bvkQueueHandle*(): VkQueue = g.queue
proc bvkQueueFamilyIndex*(): uint32 = g.queueFamily
proc bvkDeviceReady*(): bool = bvkIsReady()
proc bvkShutdownShared*() = bvkShutdown()

# ---------------------------------------------------------------------------
# Public 2D entry points (bindings/rhi.h)
# ---------------------------------------------------------------------------

proc rhi_init(width, height: cint, hostAddr: pointer,
              hostSize: cint): cint
  {.exportc: "rhi_init", cdecl.} =
  if not bvkInit(int(width), int(height), hostAddr, int(hostSize)):
    return 0
  # Split the caller's arena (device head, stream tail) and initialise the
  # stream, so the game only knows rhiInit.
  if hostSize <= 0 or uint32(hostSize) <= BvkDeviceArenaBytes or
     bvkStreamInit(width, height,
                   offsetPtr(cast[ptr uint8](hostAddr), int(BvkDeviceArenaBytes)),
                   csize_t(uint32(hostSize) - BvkDeviceArenaBytes)) == 0:
    bvkShutdown()
    discard bvkFail(BvkReInit,
                    "stream init failed (arena smaller than the device split?)")
    return 0
  1

proc rhi_shutdown() {.exportc: "rhi_shutdown", cdecl.} =
  bvkShutdown()

proc rhi_get_resolution(width, height: ptr cint)
  {.exportc: "rhi_get_resolution", cdecl.} =
  if not g.ready:
    return
  if width != nil: width[] = cint(g.width)
  if height != nil: height[] = cint(g.height)

proc rhi_add_framebuffer(id, width, height: cint): cint
  {.exportc: "rhi_add_framebuffer", cdecl.} =
  cint(if bvkFramebuffer(int(id), int(width), int(height)): 1 else: 0)

proc rhi_flip(id: cint) {.exportc: "rhi_flip", cdecl.} =
  if id >= 0 and id < cint(BvkMaxFramebuffers):
    g.lastFramebuffer = int(id)

proc rhi_begin_frame(): cint {.exportc: "rhi_begin_frame", cdecl.} =
  if not g.frameActive and not bvkBeginFrame(g.clearRgb):
    return 0
  bvkStreamBeginFrame()
  1

proc rhi_bind_framebuffer(id: cint)
  {.exportc: "rhi_bind_framebuffer", cdecl.} =
  g.currentFramebuffer = int(id)

proc rhi_clear(rgb: uint32) {.exportc: "rhi_clear", cdecl.} =
  g.clearRgb = rgb and 0x00FFFFFF'u32

proc rhi_present(id: cint): cint {.exportc: "rhi_present", cdecl.} =
  if g.frameActive and not bvkEndFrame(int(id)):
    return 0
  if g.swapchain != nil:
    return cint(if bvkPresentSwapchain(int(id)): 1 else: 0)
  1

proc rhi_set_presentation_hz(hz: cint): cint
  {.exportc: "rhi_set_presentation_hz", cdecl.} =
  if hz != 30 and hz != 60:
    return 0
  g.presentationHz = int(hz)
  g.paceDelayNs = 0
  g.lastPresentNs = 0
  g.sampleCount = 0
  g.sampleIndex = 0
  if g.swapchain != nil:
    discard vkDeviceWaitIdle(g.device)
    if not bvkSwapchainCreate(int(g.swapchainWidth), int(g.swapchainHeight)):
      return 0
  1

proc rhi_set_texture_slot(slot, width, height: cint, rgba: pointer): cint
  {.exportc: "rhi_set_texture_slot", cdecl.} =
  cint(if bvkTextureSlotSet(int(slot), int(width), int(height), rgba): 1 else: 0)

proc rhi_clear_texture_slot(slot: cint)
  {.exportc: "rhi_clear_texture_slot", cdecl.} =
  bvkTextureSlotClear(int(slot))

proc rhi_stats(stats: ptr RhiStats) {.exportc: "rhi_stats", cdecl.} =
  if stats == nil:
    return
  var submitted, drawn, dropped: int32
  bvkStreamCounts(addr submitted, addr drawn, addr dropped)
  stats.submitted = submitted
  stats.drawn = drawn
  stats.dropped = dropped
  var textures = 0
  for i in 0 ..< 15:
    if g.textures[i].image != nil:
      inc textures
  stats.textures = int32(textures)
  stats.arenaBytes = int32(g.arena.used)
  if dropped > 0 and g.lastError == 0:
    g.lastError = BvkReOverflow

proc rhi_last_error(): cint {.exportc: "rhi_last_error", cdecl.} =
  g.lastError

# C ABI wrappers for the bvk_* interface (device.h).

proc bvkReadyAbi(): cint {.exportc: "bvk_ready", cdecl.} =
  cint(if bvkIsReady(): 1 else: 0)

proc bvkInitAbi(width, height: cint, arena: pointer,
              arenaSize: csize_t): cint
  {.exportc: "bvk_init", cdecl.} =
  cint(if bvkInit(int(width), int(height), arena, int(arenaSize)): 1 else: 0)

proc bvkAttachSurfaceAbi(native: ptr BvkNativeWindow, width,
                        height: cint): cint
  {.exportc: "bvk_attach_surface", cdecl.} =
  cint(if bvkAttachSurface(native, int(width), int(height)): 1 else: 0)

proc bvkAttachVkSurfaceAbi(surface: uint64, width, height: cint): cint
  {.exportc: "bvk_attach_vk_surface", cdecl.} =
  cint(if bvkAttachVkSurface(surface, int(width), int(height)): 1 else: 0)

proc bvkDetachSurfaceAbi() {.exportc: "bvk_detach_surface", cdecl.} =
  bvkDetachSurface()

proc bvkVkInstanceAbi(): uint64 {.exportc: "bvk_vk_instance", cdecl.} =
  bvkVkInstance()

proc bvkSwapchainFormatAbi(): cint
  {.exportc: "bvk_swapchain_format", cdecl.} =
  bvkSwapchainFormat()

proc bvkPresentCaptureAbi(framebufferId: cint, dst: pointer, outWidth,
                         outHeight: ptr cint): cint
  {.exportc: "bvk_present_capture", cdecl.} =
  cint(if bvkPresentCapture(int(framebufferId), dst, outWidth,
                           outHeight): 1 else: 0)

proc bvkSetInstanceExtensionsAbi(names: ptr cstring,
                                 count: cint): cint
  {.exportc: "bvk_set_instance_extensions", cdecl.} =
  cint(if bvkSetInstanceExtensions(names, count): 1 else: 0)

proc bvkSurfaceStatsAbi(stats: ptr BvkSurfaceStats)
  {.exportc: "bvk_surface_stats", cdecl.} =
  bvkSurfaceStats(stats)

proc bvkTextureSlotSetAbi(slot, width, height: cint,
                          argb: pointer): cint
  {.exportc: "bvk_texture_slot_set", cdecl.} =
  cint(if bvkTextureSlotSet(int(slot), int(width), int(height), argb): 1 else: 0)

proc bvkTextureSlotClearAbi(slot: cint)
  {.exportc: "bvk_texture_slot_clear", cdecl.} =
  bvkTextureSlotClear(int(slot))

proc bvkBeginFrameAbi(clearRgb: uint32): cint
  {.exportc: "bvk_begin_frame", cdecl.} =
  cint(if bvkBeginFrame(clearRgb): 1 else: 0)

proc bvkDrawBatchAbi(kind: uint32, slot: cint, scissor: ptr cint,
                    verts: ptr BvkVertex, vertCount: cint): cint
  {.exportc: "bvk_draw_batch", cdecl.} =
  cint(if bvkDrawBatch(kind, int(slot),
                      cast[ptr int32](scissor), verts, int(vertCount)): 1
       else: 0)

proc bvkEndFrameAbi(framebufferId: cint): cint
  {.exportc: "bvk_end_frame", cdecl.} =
  cint(if bvkEndFrame(int(framebufferId)): 1 else: 0)

proc bvkReadPixelsAbi(dst: pointer, outWidth, outHeight: ptr cint): cint
  {.exportc: "bvk_read_pixels", cdecl.} =
  cint(if bvkReadPixels(dst, outWidth, outHeight): 1 else: 0)
