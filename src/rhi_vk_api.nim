## Minimal Vulkan 1.3 C bindings for the bones_rhi Vulkan backend.
##
## Only the types, structs and entry points the backend uses are declared.
## Structs are imported from <vulkan/vulkan.h> and may declare a subset of
## their fields: Nim emits field accesses and sizeof through the real C type,
## so the layout is always the header's. Constants are generated from the
## same header (see the comment on the constants block).
##
## This is a foreign-function interface, not a backend: all the logic lives in
## rhi_vk_device.nim.

{.passC: "-DVK_USE_PLATFORM_XLIB_KHR".}
{.passL: "-lvulkan".}

type
  VkResult* = cint
  VkFormat* = cint
  VkFlags* = uint32

  # Every handle is a pointer to an opaque tag, exactly as the loader defines
  # them on a 64-bit host (VK_USE_64_BIT_PTR_DEFINES == 1, non-dispatchable
  # handles included). Using the real pointer types keeps the generated C
  # calls free of int-to-pointer conversions.
  VkInstance_T* {.importc: "struct VkInstance_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkPhysicalDevice_T* {.importc: "struct VkPhysicalDevice_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkDevice_T* {.importc: "struct VkDevice_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkQueue_T* {.importc: "struct VkQueue_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkCommandBuffer_T* {.importc: "struct VkCommandBuffer_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkSemaphore_T* {.importc: "struct VkSemaphore_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkFence_T* {.importc: "struct VkFence_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkBuffer_T* {.importc: "struct VkBuffer_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkDeviceMemory_T* {.importc: "struct VkDeviceMemory_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkImage_T* {.importc: "struct VkImage_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkImageView_T* {.importc: "struct VkImageView_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkShaderModule_T* {.importc: "struct VkShaderModule_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkPipeline_T* {.importc: "struct VkPipeline_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkPipelineLayout_T* {.importc: "struct VkPipelineLayout_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkDescriptorSetLayout_T* {.importc: "struct VkDescriptorSetLayout_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkDescriptorPool_T* {.importc: "struct VkDescriptorPool_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkDescriptorSet_T* {.importc: "struct VkDescriptorSet_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkSampler_T* {.importc: "struct VkSampler_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkCommandPool_T* {.importc: "struct VkCommandPool_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object
  VkSurfaceKHR_T* {.importc: "struct VkSurfaceKHR_T", header: "<vulkan/vulkan.h>",
    incompleteStruct.} = object
  VkSwapchainKHR_T* {.importc: "struct VkSwapchainKHR_T",
    header: "<vulkan/vulkan.h>", incompleteStruct.} = object

  VkInstance* = ptr VkInstance_T
  VkPhysicalDevice* = ptr VkPhysicalDevice_T
  VkDevice* = ptr VkDevice_T
  VkQueue* = ptr VkQueue_T
  VkCommandBuffer* = ptr VkCommandBuffer_T
  VkSemaphore* = ptr VkSemaphore_T
  VkFence* = ptr VkFence_T
  VkBuffer* = ptr VkBuffer_T
  VkDeviceMemory* = ptr VkDeviceMemory_T
  VkImage* = ptr VkImage_T
  VkImageView* = ptr VkImageView_T
  VkShaderModule* = ptr VkShaderModule_T
  VkPipeline* = ptr VkPipeline_T
  VkPipelineLayout* = ptr VkPipelineLayout_T
  VkDescriptorSetLayout* = ptr VkDescriptorSetLayout_T
  VkDescriptorPool* = ptr VkDescriptorPool_T
  VkDescriptorSet* = ptr VkDescriptorSet_T
  VkSampler* = ptr VkSampler_T
  VkCommandPool* = ptr VkCommandPool_T
  VkSurfaceKHR* = ptr VkSurfaceKHR_T
  VkSwapchainKHR* = ptr VkSwapchainKHR_T

  VkApplicationInfo* {.importc: "VkApplicationInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    pApplicationName*: cstring
    applicationVersion*: uint32
    pEngineName*: cstring
    engineVersion*: uint32
    apiVersion*: uint32

  VkInstanceCreateInfo* {.importc: "VkInstanceCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    pApplicationInfo*: ptr VkApplicationInfo
    enabledLayerCount*: uint32
    ppEnabledLayerNames*: pointer
    enabledExtensionCount*: uint32
    ppEnabledExtensionNames*: pointer

  VkExtensionProperties* {.importc: "VkExtensionProperties",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    extensionName*: array[256, char]
    specVersion*: uint32

  VkLayerProperties* {.importc: "VkLayerProperties",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    layerName*: array[256, char]
    specVersion*: uint32
    implementationVersion*: uint32
    description*: array[256, char]

  VkExtent2D* {.importc: "VkExtent2D", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    width*: uint32
    height*: uint32

  VkExtent3D* {.importc: "VkExtent3D", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    width*: uint32
    height*: uint32
    depth*: uint32

  VkOffset2D* {.importc: "VkOffset2D", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    x*: int32
    y*: int32

  VkOffset3D* {.importc: "VkOffset3D", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    x*: int32
    y*: int32
    z*: int32

  VkRect2D* {.importc: "VkRect2D", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    offset*: VkOffset2D
    extent*: VkExtent2D

  VkPhysicalDeviceLimits* {.importc: "VkPhysicalDeviceLimits",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    maxImageDimension2D*: uint32

  VkPhysicalDeviceProperties* {.importc: "VkPhysicalDeviceProperties",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    apiVersion*: uint32
    driverVersion*: uint32
    vendorID*: uint32
    deviceID*: uint32
    deviceType*: cint
    deviceName*: array[256, char]
    pipelineCacheUUID*: array[16, uint8]
    limits*: VkPhysicalDeviceLimits

  VkQueueFamilyProperties* {.importc: "VkQueueFamilyProperties",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    queueFlags*: uint32
    queueCount*: uint32
    timestampValidBits*: uint32
    minImageTransferGranularity*: VkExtent3D

  VkPhysicalDeviceFeatures* {.importc: "VkPhysicalDeviceFeatures",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    robustBufferAccess*: uint32
    fullDrawIndexUint32*: uint32
    imageCubeArray*: uint32
    independentBlend*: uint32
    geometryShader*: uint32
    tessellationShader*: uint32
    sampleRateShading*: uint32
    dualSrcBlend*: uint32
    logicOp*: uint32
    multiDrawIndirect*: uint32
    drawIndirectFirstInstance*: uint32
    depthClamp*: uint32
    depthBiasClamp*: uint32
    fillModeNonSolid*: uint32
    depthBounds*: uint32
    wideLines*: uint32
    largePoints*: uint32
    alphaToOne*: uint32
    multiViewport*: uint32
    samplerAnisotropy*: uint32
    textureCompressionETC2*: uint32
    textureCompressionASTC_LDR*: uint32
    textureCompressionBC*: uint32
    occlusionQueryPrecise*: uint32
    pipelineStatisticsQuery*: uint32
    vertexPipelineStoresAndAtomics*: uint32
    fragmentStoresAndAtomics*: uint32
    shaderTessellationAndGeometryPointSize*: uint32
    shaderImageGatherExtended*: uint32
    shaderStorageImageExtendedFormats*: uint32
    shaderStorageImageMultisample*: uint32
    shaderStorageImageReadWithoutFormat*: uint32
    shaderStorageImageWriteWithoutFormat*: uint32
    shaderUniformBufferArrayDynamicIndexing*: uint32
    shaderSampledImageArrayDynamicIndexing*: uint32
    shaderStorageBufferArrayDynamicIndexing*: uint32
    shaderStorageImageArrayDynamicIndexing*: uint32
    shaderClipDistance*: uint32
    shaderCullDistance*: uint32
    shaderFloat64*: uint32
    shaderInt64*: uint32
    shaderInt16*: uint32
    shaderResourceResidency*: uint32
    shaderResourceMinLod*: uint32
    sparseBinding*: uint32
    sparseResidencyBuffer*: uint32
    sparseResidencyImage2D*: uint32
    sparseResidencyImage3D*: uint32
    sparseResidency2Samples*: uint32
    sparseResidency4Samples*: uint32
    sparseResidency8Samples*: uint32
    sparseResidency16Samples*: uint32
    sparseResidencyAliased*: uint32
    variableMultisampleRate*: uint32
    inheritedQueries*: uint32

  VkPhysicalDeviceFeatures2* {.importc: "VkPhysicalDeviceFeatures2",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    features*: VkPhysicalDeviceFeatures

  VkPhysicalDeviceVulkan13Features* {.importc: "VkPhysicalDeviceVulkan13Features",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    robustImageAccess*: uint32
    inlineUniformBlock*: uint32
    descriptorBindingInlineUniformBlockUpdateAfterBind*: uint32
    pipelineCreationCacheControl*: uint32
    privateData*: uint32
    shaderDemoteToHelperInvocation*: uint32
    shaderTerminateInvocation*: uint32
    subgroupSizeControl*: uint32
    computeFullSubgroups*: uint32
    synchronization2*: uint32
    textureCompressionASTC_HDR*: uint32
    shaderZeroInitializeWorkgroupMemory*: uint32
    dynamicRendering*: uint32
    shaderIntegerDotProduct*: uint32
    maintenance4*: uint32

  VkPhysicalDeviceVulkan12Features* {.importc: "VkPhysicalDeviceVulkan12Features",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    sampledImageDescriptorArrayNonUniformIndexing*: uint32
    timelineSemaphore*: uint32
    descriptorIndexing*: uint32

  VkPhysicalDeviceDescriptorIndexingFeatures* {.importc: "VkPhysicalDeviceDescriptorIndexingFeatures",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    shaderInputAttachmentArrayDynamicIndexing*: uint32
    shaderUniformTexelBufferArrayDynamicIndexing*: uint32
    shaderStorageTexelBufferArrayDynamicIndexing*: uint32
    shaderUniformBufferArrayNonUniformIndexing*: uint32
    shaderSampledImageArrayNonUniformIndexing*: uint32
    shaderStorageBufferArrayNonUniformIndexing*: uint32
    shaderStorageImageArrayNonUniformIndexing*: uint32
    shaderInputAttachmentArrayNonUniformIndexing*: uint32
    shaderUniformTexelBufferArrayNonUniformIndexing*: uint32
    shaderStorageTexelBufferArrayNonUniformIndexing*: uint32
    descriptorBindingUniformBufferUpdateAfterBind*: uint32
    descriptorBindingSampledImageUpdateAfterBind*: uint32
    descriptorBindingStorageImageUpdateAfterBind*: uint32
    descriptorBindingStorageBufferUpdateAfterBind*: uint32
    descriptorBindingUniformTexelBufferUpdateAfterBind*: uint32
    descriptorBindingStorageTexelBufferUpdateAfterBind*: uint32
    descriptorBindingUpdateUnusedWhilePending*: uint32
    descriptorBindingPartiallyBound*: uint32
    descriptorBindingVariableDescriptorCount*: uint32
    runtimeDescriptorArray*: uint32

  VkDeviceQueueCreateInfo* {.importc: "VkDeviceQueueCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    queueFamilyIndex*: uint32
    queueCount*: uint32
    pQueuePriorities*: ptr cfloat

  VkDeviceCreateInfo* {.importc: "VkDeviceCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    queueCreateInfoCount*: uint32
    pQueueCreateInfos*: ptr VkDeviceQueueCreateInfo
    enabledLayerCount*: uint32
    ppEnabledLayerNames*: pointer
    enabledExtensionCount*: uint32
    ppEnabledExtensionNames*: pointer
    pEnabledFeatures*: ptr VkPhysicalDeviceFeatures

  VkCommandPoolCreateInfo* {.importc: "VkCommandPoolCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    queueFamilyIndex*: uint32

  VkCommandBufferAllocateInfo* {.importc: "VkCommandBufferAllocateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    commandPool*: VkCommandPool
    level*: cint
    commandBufferCount*: uint32

  VkCommandBufferBeginInfo* {.importc: "VkCommandBufferBeginInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    pInheritanceInfo*: pointer

  VkSemaphoreTypeCreateInfo* {.importc: "VkSemaphoreTypeCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    semaphoreType*: cint
    initialValue*: uint64

  VkSemaphoreCreateInfo* {.importc: "VkSemaphoreCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32

  VkSemaphoreWaitInfo* {.importc: "VkSemaphoreWaitInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    semaphoreCount*: uint32
    pSemaphores*: ptr VkSemaphore
    pValues*: ptr uint64

  VkFenceCreateInfo* {.importc: "VkFenceCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32

  VkSamplerCreateInfo* {.importc: "VkSamplerCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    magFilter*: cint
    minFilter*: cint
    mipmapMode*: cint
    addressModeU*: cint
    addressModeV*: cint
    addressModeW*: cint
    mipLodBias*: cfloat
    anisotropyEnable*: uint32
    maxAnisotropy*: cfloat
    compareEnable*: uint32
    compareOp*: cint
    minLod*: cfloat
    maxLod*: cfloat
    borderColor*: cint
    unnormalizedCoordinates*: uint32

  VkDescriptorSetLayoutBinding* {.importc: "VkDescriptorSetLayoutBinding",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    binding*: uint32
    descriptorType*: cint
    descriptorCount*: uint32
    stageFlags*: uint32
    pImmutableSamplers*: ptr VkSampler

  VkDescriptorSetLayoutBindingFlagsCreateInfo* {.importc: "VkDescriptorSetLayoutBindingFlagsCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    bindingCount*: uint32
    pBindingFlags*: ptr uint32

  VkDescriptorSetLayoutCreateInfo* {.importc: "VkDescriptorSetLayoutCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    bindingCount*: uint32
    pBindings*: ptr VkDescriptorSetLayoutBinding

  VkDescriptorPoolSize* {.importc: "VkDescriptorPoolSize",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    `type`*: cint
    descriptorCount*: uint32

  VkDescriptorPoolCreateInfo* {.importc: "VkDescriptorPoolCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    maxSets*: uint32
    poolSizeCount*: uint32
    pPoolSizes*: ptr VkDescriptorPoolSize

  VkDescriptorSetAllocateInfo* {.importc: "VkDescriptorSetAllocateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    descriptorPool*: VkDescriptorPool
    descriptorSetCount*: uint32
    pSetLayouts*: ptr VkDescriptorSetLayout

  VkDescriptorImageInfo* {.importc: "VkDescriptorImageInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sampler*: VkSampler
    imageView*: VkImageView
    imageLayout*: cint

  VkWriteDescriptorSet* {.importc: "VkWriteDescriptorSet",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    dstSet*: VkDescriptorSet
    dstBinding*: uint32
    dstArrayElement*: uint32
    descriptorCount*: uint32
    descriptorType*: cint
    pImageInfo*: ptr VkDescriptorImageInfo
    pBufferInfo*: pointer
    pTexelBufferView*: pointer

  VkDescriptorBufferInfo* {.importc: "VkDescriptorBufferInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    buffer*: VkBuffer
    offset*: uint64
    range*: uint64

  VkPipelineDepthStencilStateCreateInfo* {.importc: "VkPipelineDepthStencilStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    depthTestEnable*: uint32
    depthWriteEnable*: uint32
    depthCompareOp*: cint
    depthBoundsTestEnable*: uint32
    stencilTestEnable*: uint32

  VkPushConstantRange* {.importc: "VkPushConstantRange",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    stageFlags*: uint32
    offset*: uint32
    size*: uint32

  VkPipelineLayoutCreateInfo* {.importc: "VkPipelineLayoutCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    setLayoutCount*: uint32
    pSetLayouts*: ptr VkDescriptorSetLayout
    pushConstantRangeCount*: uint32
    pPushConstantRanges*: ptr VkPushConstantRange

  VkShaderModuleCreateInfo* {.importc: "VkShaderModuleCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    codeSize*: csize_t
    pCode*: ptr uint32

  VkPipelineShaderStageCreateInfo* {.importc: "VkPipelineShaderStageCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    stage*: cint
    module*: VkShaderModule
    pName*: cstring
    pSpecializationInfo*: pointer

  VkVertexInputBindingDescription* {.importc: "VkVertexInputBindingDescription",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    binding*: uint32
    stride*: uint32
    inputRate*: cint

  VkVertexInputAttributeDescription* {.importc: "VkVertexInputAttributeDescription",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    location*: uint32
    binding*: uint32
    format*: cint
    offset*: uint32

  VkPipelineVertexInputStateCreateInfo* {.importc: "VkPipelineVertexInputStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    vertexBindingDescriptionCount*: uint32
    pVertexBindingDescriptions*: ptr VkVertexInputBindingDescription
    vertexAttributeDescriptionCount*: uint32
    pVertexAttributeDescriptions*: ptr VkVertexInputAttributeDescription

  VkPipelineInputAssemblyStateCreateInfo* {.importc: "VkPipelineInputAssemblyStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    topology*: cint
    primitiveRestartEnable*: uint32

  VkPipelineViewportStateCreateInfo* {.importc: "VkPipelineViewportStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    viewportCount*: uint32
    pViewports*: ptr pointer
    scissorCount*: uint32
    pScissors*: ptr pointer

  VkPipelineRasterizationStateCreateInfo* {.importc: "VkPipelineRasterizationStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    depthClampEnable*: uint32
    rasterizerDiscardEnable*: uint32
    polygonMode*: cint
    cullMode*: uint32
    frontFace*: cint
    depthBiasEnable*: uint32
    depthBiasConstantFactor*: cfloat
    depthBiasClamp*: cfloat
    depthBiasSlopeFactor*: cfloat
    lineWidth*: cfloat

  VkPipelineMultisampleStateCreateInfo* {.importc: "VkPipelineMultisampleStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    rasterizationSamples*: cint
    sampleShadingEnable*: uint32
    minSampleShading*: cfloat
    pSampleMask*: ptr uint32
    alphaToCoverageEnable*: uint32
    alphaToOneEnable*: uint32

  VkPipelineColorBlendAttachmentState* {.importc: "VkPipelineColorBlendAttachmentState",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    blendEnable*: uint32
    srcColorBlendFactor*: cint
    dstColorBlendFactor*: cint
    colorBlendOp*: cint
    srcAlphaBlendFactor*: cint
    dstAlphaBlendFactor*: cint
    alphaBlendOp*: cint
    colorWriteMask*: uint32

  VkPipelineColorBlendStateCreateInfo* {.importc: "VkPipelineColorBlendStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    logicOpEnable*: uint32
    logicOp*: cint
    attachmentCount*: uint32
    pAttachments*: ptr VkPipelineColorBlendAttachmentState
    blendConstants*: array[4, cfloat]

  VkPipelineDynamicStateCreateInfo* {.importc: "VkPipelineDynamicStateCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    dynamicStateCount*: uint32
    pDynamicStates*: pointer

  VkPipelineRenderingCreateInfo* {.importc: "VkPipelineRenderingCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    viewMask*: uint32
    colorAttachmentCount*: uint32
    pColorAttachmentFormats*: pointer
    depthAttachmentFormat*: VkFormat
    stencilAttachmentFormat*: VkFormat

  VkGraphicsPipelineCreateInfo* {.importc: "VkGraphicsPipelineCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    stageCount*: uint32
    pStages*: ptr VkPipelineShaderStageCreateInfo
    pVertexInputState*: ptr VkPipelineVertexInputStateCreateInfo
    pInputAssemblyState*: ptr VkPipelineInputAssemblyStateCreateInfo
    pTessellationState*: pointer
    pViewportState*: ptr VkPipelineViewportStateCreateInfo
    pRasterizationState*: ptr VkPipelineRasterizationStateCreateInfo
    pMultisampleState*: ptr VkPipelineMultisampleStateCreateInfo
    pDepthStencilState*: pointer
    pColorBlendState*: ptr VkPipelineColorBlendStateCreateInfo
    pDynamicState*: ptr VkPipelineDynamicStateCreateInfo
    layout*: VkPipelineLayout
    renderPass*: pointer
    subpass*: uint32
    basePipelineHandle*: VkPipeline
    basePipelineIndex*: int32

  VkMemoryType* {.importc: "VkMemoryType", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    propertyFlags*: uint32
    heapIndex*: uint32

  VkPhysicalDeviceMemoryProperties* {.importc: "VkPhysicalDeviceMemoryProperties",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    memoryTypeCount*: uint32
    memoryTypes*: array[32, VkMemoryType]
    memoryHeapCount*: uint32

  VkMemoryRequirements* {.importc: "VkMemoryRequirements",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    size*: uint64
    alignment*: uint64
    memoryTypeBits*: uint32

  VkMemoryAllocateInfo* {.importc: "VkMemoryAllocateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    allocationSize*: uint64
    memoryTypeIndex*: uint32

  VkBufferCreateInfo* {.importc: "VkBufferCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    size*: uint64
    usage*: uint32
    sharingMode*: cint
    queueFamilyIndexCount*: uint32
    pQueueFamilyIndices*: ptr uint32

  VkImageSubresourceRange* {.importc: "VkImageSubresourceRange",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    aspectMask*: uint32
    baseMipLevel*: uint32
    levelCount*: uint32
    baseArrayLayer*: uint32
    layerCount*: uint32

  VkImageSubresourceLayers* {.importc: "VkImageSubresourceLayers",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    aspectMask*: uint32
    mipLevel*: uint32
    baseArrayLayer*: uint32
    layerCount*: uint32

  VkImageCreateInfo* {.importc: "VkImageCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    imageType*: cint
    format*: VkFormat
    extent*: VkExtent3D
    mipLevels*: uint32
    arrayLayers*: uint32
    samples*: cint
    tiling*: cint
    usage*: uint32
    sharingMode*: cint
    queueFamilyIndexCount*: uint32
    pQueueFamilyIndices*: ptr uint32
    initialLayout*: cint

  VkImageViewCreateInfo* {.importc: "VkImageViewCreateInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    image*: VkImage
    viewType*: cint
    format*: VkFormat
    components*: array[4, cint]
    subresourceRange*: VkImageSubresourceRange

  VkImageMemoryBarrier* {.importc: "VkImageMemoryBarrier",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    srcAccessMask*: uint32
    dstAccessMask*: uint32
    oldLayout*: cint
    newLayout*: cint
    srcQueueFamilyIndex*: uint32
    dstQueueFamilyIndex*: uint32
    image*: VkImage
    subresourceRange*: VkImageSubresourceRange

  VkBufferImageCopy* {.importc: "VkBufferImageCopy",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    bufferOffset*: uint64
    bufferRowLength*: uint32
    bufferImageHeight*: uint32
    imageSubresource*: VkImageSubresourceLayers
    imageOffset*: VkOffset3D
    imageExtent*: VkExtent3D

  VkImageBlit* {.importc: "VkImageBlit", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    srcSubresource*: VkImageSubresourceLayers
    srcOffsets*: array[2, VkOffset3D]
    dstSubresource*: VkImageSubresourceLayers
    dstOffsets*: array[2, VkOffset3D]

  VkImageResolve* {.importc: "VkImageResolve", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    srcSubresource*: VkImageSubresourceLayers
    srcOffset*: VkOffset3D
    dstSubresource*: VkImageSubresourceLayers
    dstOffset*: VkOffset3D
    extent*: VkExtent3D

  VkClearColorValue* {.importc: "VkClearColorValue",
    header: "<vulkan/vulkan.h>", union.} = object
    float32*: array[4, cfloat]
    int32*: array[4, int32]
    uint32*: array[4, uint32]

  VkClearDepthStencilValue* {.importc: "VkClearDepthStencilValue",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    depth*: cfloat
    stencil*: uint32

  VkClearValue* {.importc: "VkClearValue", header: "<vulkan/vulkan.h>",
    union.} = object
    color*: VkClearColorValue
    depthStencil*: VkClearDepthStencilValue

  VkRenderingAttachmentInfo* {.importc: "VkRenderingAttachmentInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    imageView*: VkImageView
    imageLayout*: cint
    resolveMode*: cint
    resolveImageView*: VkImageView
    resolveImageLayout*: cint
    loadOp*: cint
    storeOp*: cint
    clearValue*: VkClearValue

  VkRenderingInfo* {.importc: "VkRenderingInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    renderArea*: VkRect2D
    layerCount*: uint32
    viewMask*: uint32
    colorAttachmentCount*: uint32
    pColorAttachments*: ptr VkRenderingAttachmentInfo
    pDepthAttachment*: pointer
    pStencilAttachment*: pointer

  VkViewport* {.importc: "VkViewport", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    x*: cfloat
    y*: cfloat
    width*: cfloat
    height*: cfloat
    minDepth*: cfloat
    maxDepth*: cfloat

  VkTimelineSemaphoreSubmitInfo* {.importc: "VkTimelineSemaphoreSubmitInfo",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    waitSemaphoreValueCount*: uint32
    pWaitSemaphoreValues*: ptr uint64
    signalSemaphoreValueCount*: uint32
    pSignalSemaphoreValues*: ptr uint64

  VkSubmitInfo* {.importc: "VkSubmitInfo", header: "<vulkan/vulkan.h>",
    bycopy.} = object
    sType*: cint
    pNext*: pointer
    waitSemaphoreCount*: uint32
    pWaitSemaphores*: ptr VkSemaphore
    pWaitDstStageMask*: ptr uint32
    commandBufferCount*: uint32
    pCommandBuffers*: ptr VkCommandBuffer
    signalSemaphoreCount*: uint32
    pSignalSemaphores*: ptr VkSemaphore

  VkSurfaceCapabilitiesKHR* {.importc: "VkSurfaceCapabilitiesKHR",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    minImageCount*: uint32
    maxImageCount*: uint32
    currentExtent*: VkExtent2D
    minImageExtent*: VkExtent2D
    maxImageExtent*: VkExtent2D
    maxImageArrayLayers*: uint32
    supportedTransforms*: uint32
    currentTransform*: cint
    supportedCompositeAlpha*: uint32
    supportedUsageFlags*: uint32

  VkSurfaceFormatKHR* {.importc: "VkSurfaceFormatKHR",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    format*: VkFormat
    colorSpace*: cint

  VkSwapchainCreateInfoKHR* {.importc: "VkSwapchainCreateInfoKHR",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    surface*: VkSurfaceKHR
    minImageCount*: uint32
    imageFormat*: VkFormat
    imageColorSpace*: cint
    imageExtent*: VkExtent2D
    imageArrayLayers*: uint32
    imageUsage*: uint32
    imageSharingMode*: cint
    queueFamilyIndexCount*: uint32
    pQueueFamilyIndices*: ptr uint32
    preTransform*: cint
    compositeAlpha*: cint
    presentMode*: cint
    clipped*: uint32
    oldSwapchain*: VkSwapchainKHR

  VkPresentInfoKHR* {.importc: "VkPresentInfoKHR",
    header: "<vulkan/vulkan.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    waitSemaphoreCount*: uint32
    pWaitSemaphores*: ptr VkSemaphore
    swapchainCount*: uint32
    pSwapchains*: ptr VkSwapchainKHR
    pImageIndices*: ptr uint32
    pResults*: ptr VkResult

  VkXlibSurfaceCreateInfoKHR* {.importc: "VkXlibSurfaceCreateInfoKHR",
    header: "<vulkan/vulkan_xlib.h>", bycopy.} = object
    sType*: cint
    pNext*: pointer
    flags*: uint32
    dpy*: pointer
    window*: culong

# ---------------------------------------------------------------------------
# Constants. Generated from /usr/include/vulkan/vulkan_core.h so the values
# are the loader's, never retyped by hand.
# ---------------------------------------------------------------------------

const
  VK_STRUCTURE_TYPE_APPLICATION_INFO* = 0
  VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO* = 1
  VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO* = 2
  VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO* = 3
  VK_STRUCTURE_TYPE_SUBMIT_INFO* = 4
  VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO* = 5
  VK_STRUCTURE_TYPE_FENCE_CREATE_INFO* = 8
  VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO* = 9
  VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO* = 0xc
  VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO* = 0xe
  VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO* = 0xf
  VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO* = 0x1a
  VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO* = 0x10
  VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO* = 0x12
  VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO* = 0x13
  VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO* = 0x14
  VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO* = 0x16
  VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO* = 0x17
  VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO* = 0x18
  VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO* = 0x1a
  VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO* = 0x1b
  VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO* = 0x1c
  VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO* = 0x27
  VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO* = 0x28
  VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO* = 0x2a
  VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO* = 0x3b9df29a
  VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO* = 0x3b9df29b
  VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES* = 0x33
  VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES* = 0x35
  VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_INDEXING_FEATURES* = 0x3b9d3ee9
  VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2* = 0x3b9bb078
  VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO* = 0x3b9b75e2
  VK_STRUCTURE_TYPE_RENDERING_INFO* = 0x3b9b75e0
  VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO* = 0x3b9b75e1
  VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR* = 0x3b9acde8
  VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR* = 0x3b9ad9a0
  VK_STRUCTURE_TYPE_PRESENT_INFO_KHR* = 0x3b9acde9
  VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO* = 0x20
  VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_BINDING_FLAGS_CREATE_INFO* = 0x3b9d3ee8
  VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO* = 0x21
  VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO* = 0x22
  VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO* = 0x1e
  VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO* = 0x3b9df29c
  VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER* = 0x2d
  VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET* = 0x23
  VK_SUCCESS* = 0
  VK_SUBOPTIMAL_KHR* = 0x3b9acdeb
  VK_ERROR_OUT_OF_DATE_KHR* = cint(-1000001004)
  VK_API_VERSION_1_3* = 0x403000
  VK_QUEUE_GRAPHICS_BIT* = 1
  VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT* = 1
  VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT* = 2
  VK_MEMORY_PROPERTY_HOST_COHERENT_BIT* = 4
  VK_BUFFER_USAGE_TRANSFER_SRC_BIT* = 1
  VK_BUFFER_USAGE_TRANSFER_DST_BIT* = 2
  VK_BUFFER_USAGE_VERTEX_BUFFER_BIT* = 0x80
  VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT* = 0x10
  VK_BUFFER_USAGE_INDEX_BUFFER_BIT* = 0x40
  VK_IMAGE_USAGE_TRANSFER_SRC_BIT* = 1
  VK_IMAGE_USAGE_TRANSFER_DST_BIT* = 2
  VK_IMAGE_USAGE_SAMPLED_BIT* = 4
  VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT* = 0x10
  VK_IMAGE_TYPE_2D* = 1
  VK_FORMAT_R8G8B8A8_UNORM* = 0x25
  VK_FORMAT_R8G8B8A8_SRGB* = 0x2b
  VK_FORMAT_B8G8R8A8_UNORM* = 0x2c
  VK_FORMAT_B8G8R8A8_SRGB* = 0x32
  VK_FORMAT_R32G32_SINT* = 0x66
  VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT* = 0x20
  VK_IMAGE_ASPECT_DEPTH_BIT* = 2
  VK_IMAGE_ASPECT_STENCIL_BIT* = 4
  VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL* = 0x3b9e7768
  VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER* = 6
  VK_INDEX_TYPE_UINT32* = 1
  VK_ACCESS_MEMORY_WRITE_BIT* = 0x10000
  VK_ACCESS_COLOR_ATTACHMENT_READ_BIT* = 0x80
  VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_READ_BIT* = 0x200
  VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT* = 0x400
  VK_PIPELINE_STAGE_ALL_COMMANDS_BIT* = 0x10000
  VK_SHADER_STAGE_ALL_GRAPHICS* = 0x1f
  VK_SHADER_STAGE_COMPUTE_BIT* = 0x20
  VK_COMPARE_OP_NEVER* = 0
  VK_COMPARE_OP_EQUAL* = 2
  VK_COMPARE_OP_LESS_OR_EQUAL* = 3
  VK_COMPARE_OP_GREATER* = 4
  VK_COMPARE_OP_GREATER_OR_EQUAL* = 6
  VK_COMPARE_OP_ALWAYS* = 7
  VK_PRIMITIVE_TOPOLOGY_LINE_LIST* = 1
  VK_PRIMITIVE_TOPOLOGY_POINT_LIST* = 0
  VK_CULL_MODE_FRONT_BIT* = 1
  VK_CULL_MODE_BACK_BIT* = 2
  VK_FRONT_FACE_CLOCKWISE* = 1
  VK_SAMPLER_ADDRESS_MODE_REPEAT* = 0
  VK_BORDER_COLOR_INT_OPAQUE_BLACK* = 3
  VK_SAMPLER_MIPMAP_MODE_LINEAR* = 1
  VK_FORMAT_R8_UNORM* = 9
  VK_FORMAT_R32_SFLOAT* = 0x64
  VK_FORMAT_D24_UNORM_S8_UINT* = 0x81
  VK_FORMAT_D32_SFLOAT* = 0x7e
  VK_FORMAT_R32G32_SFLOAT* = 0x67
  VK_FORMAT_R32G32B32_SFLOAT* = 0x6a
  VK_FORMAT_R32G32B32A32_SFLOAT* = 0x6d
  VK_STRUCTURE_TYPE_PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO* = 0x19
  VK_FORMAT_R32_UINT* = 0x62
  VK_FORMAT_R32G32B32A32_UINT* = 0x6b
  VK_SAMPLE_COUNT_1_BIT* = 1
  VK_IMAGE_TILING_OPTIMAL* = 0
  VK_SHARING_MODE_EXCLUSIVE* = 0
  VK_IMAGE_LAYOUT_UNDEFINED* = 0
  VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL* = 7
  VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL* = 5
  VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL* = 2
  VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL* = 6
  VK_IMAGE_LAYOUT_PRESENT_SRC_KHR* = 0x3b9acdea
  VK_IMAGE_VIEW_TYPE_2D* = 1
  VK_IMAGE_ASPECT_COLOR_BIT* = 1
  VK_ACCESS_TRANSFER_WRITE_BIT* = 0x1000
  VK_ACCESS_SHADER_READ_BIT* = 0x20
  VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT* = 0x100
  VK_ACCESS_TRANSFER_READ_BIT* = 0x800
  VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT* = 1
  VK_PIPELINE_STAGE_TRANSFER_BIT* = 0x1000
  VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT* = 0x80
  VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT* = 0x400
  VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT* = 0x2000
  VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT* = 2
  VK_COMMAND_BUFFER_LEVEL_PRIMARY* = 0
  VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT* = 1
  VK_SEMAPHORE_TYPE_TIMELINE* = 1
  VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER* = 1
  VK_SHADER_STAGE_VERTEX_BIT* = 1
  VK_SHADER_STAGE_FRAGMENT_BIT* = 0x10
  VK_DESCRIPTOR_BINDING_PARTIALLY_BOUND_BIT* = 4
  VK_FILTER_NEAREST* = 0
  VK_FILTER_LINEAR* = 1
  VK_PIPELINE_BIND_POINT_GRAPHICS* = 0
  VK_FORMAT_UNDEFINED* = 0
  VK_ATTACHMENT_LOAD_OP_LOAD* = 0
  VK_COMPARE_OP_LESS* = 1
  VK_SAMPLER_MIPMAP_MODE_NEAREST* = 0
  VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE* = 2
  VK_POLYGON_MODE_FILL* = 0
  VK_CULL_MODE_NONE* = 0
  VK_FRONT_FACE_COUNTER_CLOCKWISE* = 0
  VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST* = 3
  VK_BLEND_FACTOR_SRC_ALPHA* = 6
  VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA* = 7
  VK_BLEND_FACTOR_CONSTANT_ALPHA* = 0xc
  VK_BLEND_FACTOR_ONE_MINUS_CONSTANT_ALPHA* = 0xd
  VK_BLEND_FACTOR_ZERO* = 0
  VK_BLEND_FACTOR_ONE* = 1
  VK_BLEND_OP_ADD* = 0
  VK_COLOR_COMPONENT_R_BIT* = 1
  VK_COLOR_COMPONENT_G_BIT* = 2
  VK_COLOR_COMPONENT_B_BIT* = 4
  VK_COLOR_COMPONENT_A_BIT* = 8
  VK_DYNAMIC_STATE_VIEWPORT* = 0
  VK_DYNAMIC_STATE_SCISSOR* = 1
  VK_DYNAMIC_STATE_BLEND_CONSTANTS* = 4
  VK_VERTEX_INPUT_RATE_VERTEX* = 0
  VK_ATTACHMENT_LOAD_OP_CLEAR* = 1
  VK_ATTACHMENT_STORE_OP_STORE* = 0
  VK_ATTACHMENT_LOAD_OP_DONT_CARE* = 2
  VK_ATTACHMENT_STORE_OP_DONT_CARE* = 1
  VK_PRESENT_MODE_FIFO_KHR* = 2
  VK_PRESENT_MODE_FIFO_RELAXED_KHR* = 3
  VK_COLOR_SPACE_SRGB_NONLINEAR_KHR* = 0
  VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR* = 1
  VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR* = 2
  VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR* = 4
  VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR* = 8
  VK_QUEUE_FAMILY_IGNORED* = 0xffffffff
  VK_WHOLE_SIZE* = 0xFFFFFFFFFFFFFFFF'u64
  VK_TRUE* = 1
  VK_FALSE* = 0
  VK_FENCE_CREATE_SIGNALED_BIT* = 1
  VK_PHYSICAL_DEVICE_TYPE_CPU* = 4

# ---------------------------------------------------------------------------
# Entry points.
# ---------------------------------------------------------------------------

proc vkEnumerateInstanceVersion*(version: ptr uint32): VkResult
  {.importc: "vkEnumerateInstanceVersion", header: "<vulkan/vulkan.h>", cdecl.}
proc vkEnumerateInstanceExtensionProperties*(
  layerName: cstring, count: ptr uint32, properties: ptr VkExtensionProperties): VkResult
  {.importc: "vkEnumerateInstanceExtensionProperties",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkEnumerateInstanceLayerProperties*(
  count: ptr uint32, properties: ptr VkLayerProperties): VkResult
  {.importc: "vkEnumerateInstanceLayerProperties",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateInstance*(info: ptr VkInstanceCreateInfo, allocator: pointer,
                      instance: ptr VkInstance): VkResult
  {.importc: "vkCreateInstance", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyInstance*(instance: VkInstance, allocator: pointer)
  {.importc: "vkDestroyInstance", header: "<vulkan/vulkan.h>", cdecl.}
proc vkEnumeratePhysicalDevices*(instance: VkInstance, count: ptr uint32,
                               devices: ptr VkPhysicalDevice): VkResult
  {.importc: "vkEnumeratePhysicalDevices", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceProperties*(physical: VkPhysicalDevice,
                                   properties: ptr VkPhysicalDeviceProperties)
  {.importc: "vkGetPhysicalDeviceProperties", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceQueueFamilyProperties*(
  physical: VkPhysicalDevice, count: ptr uint32,
  properties: ptr VkQueueFamilyProperties)
  {.importc: "vkGetPhysicalDeviceQueueFamilyProperties",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceFeatures2*(physical: VkPhysicalDevice,
                                 features: ptr VkPhysicalDeviceFeatures2)
  {.importc: "vkGetPhysicalDeviceFeatures2", header: "<vulkan/vulkan.h>", cdecl.}
proc vkEnumerateDeviceExtensionProperties*(physical: VkPhysicalDevice,
  layerName: cstring, count: ptr uint32,
  properties: ptr VkExtensionProperties): VkResult
  {.importc: "vkEnumerateDeviceExtensionProperties",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateDevice*(physical: VkPhysicalDevice, info: ptr VkDeviceCreateInfo,
                    allocator: pointer, device: ptr VkDevice): VkResult
  {.importc: "vkCreateDevice", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyDevice*(device: VkDevice, allocator: pointer)
  {.importc: "vkDestroyDevice", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetDeviceQueue*(device: VkDevice, family: uint32, index: uint32,
                      queue: ptr VkQueue)
  {.importc: "vkGetDeviceQueue", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDeviceWaitIdle*(device: VkDevice): VkResult
  {.importc: "vkDeviceWaitIdle", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateCommandPool*(device: VkDevice, info: ptr VkCommandPoolCreateInfo,
                         allocator: pointer, pool: ptr VkCommandPool): VkResult
  {.importc: "vkCreateCommandPool", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyCommandPool*(device: VkDevice, pool: VkCommandPool,
                          allocator: pointer)
  {.importc: "vkDestroyCommandPool", header: "<vulkan/vulkan.h>", cdecl.}
proc vkAllocateCommandBuffers*(device: VkDevice,
                             info: ptr VkCommandBufferAllocateInfo,
                             buffers: ptr VkCommandBuffer): VkResult
  {.importc: "vkAllocateCommandBuffers", header: "<vulkan/vulkan.h>", cdecl.}
proc vkFreeCommandBuffers*(device: VkDevice, pool: VkCommandPool,
                         count: uint32, buffers: ptr VkCommandBuffer)
  {.importc: "vkFreeCommandBuffers", header: "<vulkan/vulkan.h>", cdecl.}
proc vkResetCommandBuffer*(command: VkCommandBuffer, flags: uint32): VkResult
  {.importc: "vkResetCommandBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkBeginCommandBuffer*(command: VkCommandBuffer,
                         info: ptr VkCommandBufferBeginInfo): VkResult
  {.importc: "vkBeginCommandBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkEndCommandBuffer*(command: VkCommandBuffer): VkResult
  {.importc: "vkEndCommandBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateSemaphore*(device: VkDevice, info: ptr VkSemaphoreCreateInfo,
                       allocator: pointer, semaphore: ptr VkSemaphore): VkResult
  {.importc: "vkCreateSemaphore", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroySemaphore*(device: VkDevice, semaphore: VkSemaphore,
                        allocator: pointer)
  {.importc: "vkDestroySemaphore", header: "<vulkan/vulkan.h>", cdecl.}
proc vkWaitSemaphores*(device: VkDevice, info: ptr VkSemaphoreWaitInfo,
                      timeout: uint64): VkResult
  {.importc: "vkWaitSemaphores", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceMemoryProperties*(
  physical: VkPhysicalDevice, properties: ptr VkPhysicalDeviceMemoryProperties)
  {.importc: "vkGetPhysicalDeviceMemoryProperties",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateImage*(device: VkDevice, info: ptr VkImageCreateInfo,
                   allocator: pointer, image: ptr VkImage): VkResult
  {.importc: "vkCreateImage", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyImage*(device: VkDevice, image: VkImage, allocator: pointer)
  {.importc: "vkDestroyImage", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetImageMemoryRequirements*(device: VkDevice, image: VkImage,
                                 req: ptr VkMemoryRequirements)
  {.importc: "vkGetImageMemoryRequirements", header: "<vulkan/vulkan.h>", cdecl.}
proc vkAllocateMemory*(device: VkDevice, info: ptr VkMemoryAllocateInfo,
                      allocator: pointer, memory: ptr VkDeviceMemory): VkResult
  {.importc: "vkAllocateMemory", header: "<vulkan/vulkan.h>", cdecl.}
proc vkFreeMemory*(device: VkDevice, memory: VkDeviceMemory, allocator: pointer)
  {.importc: "vkFreeMemory", header: "<vulkan/vulkan.h>", cdecl.}
proc vkBindImageMemory*(device: VkDevice, image: VkImage, memory: VkDeviceMemory,
                      offset: uint64): VkResult
  {.importc: "vkBindImageMemory", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateImageView*(device: VkDevice, info: ptr VkImageViewCreateInfo,
                       allocator: pointer, view: ptr VkImageView): VkResult
  {.importc: "vkCreateImageView", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyImageView*(device: VkDevice, view: VkImageView, allocator: pointer)
  {.importc: "vkDestroyImageView", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateBuffer*(device: VkDevice, info: ptr VkBufferCreateInfo,
                    allocator: pointer, buffer: ptr VkBuffer): VkResult
  {.importc: "vkCreateBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyBuffer*(device: VkDevice, buffer: VkBuffer, allocator: pointer)
  {.importc: "vkDestroyBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetBufferMemoryRequirements*(device: VkDevice, buffer: VkBuffer,
                                  req: ptr VkMemoryRequirements)
  {.importc: "vkGetBufferMemoryRequirements", header: "<vulkan/vulkan.h>", cdecl.}
proc vkBindBufferMemory*(device: VkDevice, buffer: VkBuffer,
                        memory: VkDeviceMemory, offset: uint64): VkResult
  {.importc: "vkBindBufferMemory", header: "<vulkan/vulkan.h>", cdecl.}
proc vkMapMemory*(device: VkDevice, memory: VkDeviceMemory, offset,
                 size: uint64, flags: uint32, data: ptr pointer): VkResult
  {.importc: "vkMapMemory", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateShaderModule*(device: VkDevice, info: ptr VkShaderModuleCreateInfo,
                          allocator: pointer,
                          module: ptr VkShaderModule): VkResult
  {.importc: "vkCreateShaderModule", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyShaderModule*(device: VkDevice, module: VkShaderModule,
                           allocator: pointer)
  {.importc: "vkDestroyShaderModule", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateGraphicsPipelines*(device: VkDevice, cache: pointer,
                              count: uint32, infos: ptr VkGraphicsPipelineCreateInfo,
                              allocator: pointer,
                              pipelines: ptr VkPipeline): VkResult
  {.importc: "vkCreateGraphicsPipelines", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyPipeline*(device: VkDevice, pipeline: VkPipeline,
                       allocator: pointer)
  {.importc: "vkDestroyPipeline", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateSampler*(device: VkDevice, info: ptr VkSamplerCreateInfo,
                     allocator: pointer, sampler: ptr VkSampler): VkResult
  {.importc: "vkCreateSampler", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroySampler*(device: VkDevice, sampler: VkSampler, allocator: pointer)
  {.importc: "vkDestroySampler", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateDescriptorSetLayout*(device: VkDevice,
                                info: ptr VkDescriptorSetLayoutCreateInfo,
                                allocator: pointer,
                                layout: ptr VkDescriptorSetLayout): VkResult
  {.importc: "vkCreateDescriptorSetLayout", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyDescriptorSetLayout*(device: VkDevice,
                                  layout: VkDescriptorSetLayout,
                                  allocator: pointer)
  {.importc: "vkDestroyDescriptorSetLayout", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateDescriptorPool*(device: VkDevice,
                            info: ptr VkDescriptorPoolCreateInfo,
                            allocator: pointer,
                            pool: ptr VkDescriptorPool): VkResult
  {.importc: "vkCreateDescriptorPool", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyDescriptorPool*(device: VkDevice, pool: VkDescriptorPool,
                             allocator: pointer)
  {.importc: "vkDestroyDescriptorPool", header: "<vulkan/vulkan.h>", cdecl.}
proc vkAllocateDescriptorSets*(device: VkDevice,
                              info: ptr VkDescriptorSetAllocateInfo,
                              sets: ptr VkDescriptorSet): VkResult
  {.importc: "vkAllocateDescriptorSets", header: "<vulkan/vulkan.h>", cdecl.}
proc vkUpdateDescriptorSets*(device: VkDevice, writeCount: uint32,
                            writes: ptr VkWriteDescriptorSet,
                            copyCount: uint32, copies: pointer)
  {.importc: "vkUpdateDescriptorSets", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreatePipelineLayout*(device: VkDevice,
                            info: ptr VkPipelineLayoutCreateInfo,
                            allocator: pointer,
                            layout: ptr VkPipelineLayout): VkResult
  {.importc: "vkCreatePipelineLayout", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyPipelineLayout*(device: VkDevice, layout: VkPipelineLayout,
                             allocator: pointer)
  {.importc: "vkDestroyPipelineLayout", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateFence*(device: VkDevice, info: ptr VkFenceCreateInfo,
                   allocator: pointer, fence: ptr VkFence): VkResult
  {.importc: "vkCreateFence", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroyFence*(device: VkDevice, fence: VkFence, allocator: pointer)
  {.importc: "vkDestroyFence", header: "<vulkan/vulkan.h>", cdecl.}
proc vkWaitForFences*(device: VkDevice, count: uint32, fences: ptr VkFence,
                     waitAll: uint32, timeout: uint64): VkResult
  {.importc: "vkWaitForFences", header: "<vulkan/vulkan.h>", cdecl.}
proc vkResetFences*(device: VkDevice, count: uint32, fences: ptr VkFence): VkResult
  {.importc: "vkResetFences", header: "<vulkan/vulkan.h>", cdecl.}
proc vkQueueSubmit*(queue: VkQueue, count: uint32, submits: ptr VkSubmitInfo,
                   fence: VkFence): VkResult
  {.importc: "vkQueueSubmit", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateSwapchainKHR*(device: VkDevice,
                         info: ptr VkSwapchainCreateInfoKHR,
                         allocator: pointer,
                         swapchain: ptr VkSwapchainKHR): VkResult
  {.importc: "vkCreateSwapchainKHR", header: "<vulkan/vulkan.h>", cdecl.}
proc vkDestroySwapchainKHR*(device: VkDevice, swapchain: VkSwapchainKHR,
                           allocator: pointer)
  {.importc: "vkDestroySwapchainKHR", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetSwapchainImagesKHR*(device: VkDevice, swapchain: VkSwapchainKHR,
                            count: ptr uint32, images: ptr VkImage): VkResult
  {.importc: "vkGetSwapchainImagesKHR", header: "<vulkan/vulkan.h>", cdecl.}
proc vkAcquireNextImageKHR*(device: VkDevice, swapchain: VkSwapchainKHR,
                          timeout: uint64, semaphore: VkSemaphore,
                          fence: VkFence, index: ptr uint32): VkResult
  {.importc: "vkAcquireNextImageKHR", header: "<vulkan/vulkan.h>", cdecl.}
proc vkQueuePresentKHR*(queue: VkQueue,
                       present: ptr VkPresentInfoKHR): VkResult
  {.importc: "vkQueuePresentKHR", header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceSurfaceCapabilitiesKHR*(
  physical: VkPhysicalDevice, surface: VkSurfaceKHR,
  caps: ptr VkSurfaceCapabilitiesKHR): VkResult
  {.importc: "vkGetPhysicalDeviceSurfaceCapabilitiesKHR",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceSurfaceFormatsKHR*(
  physical: VkPhysicalDevice, surface: VkSurfaceKHR, count: ptr uint32,
  formats: ptr VkSurfaceFormatKHR): VkResult
  {.importc: "vkGetPhysicalDeviceSurfaceFormatsKHR",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceSurfacePresentModesKHR*(
  physical: VkPhysicalDevice, surface: VkSurfaceKHR, count: ptr uint32,
  modes: pointer): VkResult
  {.importc: "vkGetPhysicalDeviceSurfacePresentModesKHR",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkGetPhysicalDeviceSurfaceSupportKHR*(
  physical: VkPhysicalDevice, family: uint32, surface: VkSurfaceKHR,
  supported: ptr uint32): VkResult
  {.importc: "vkGetPhysicalDeviceSurfaceSupportKHR",
   header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdPipelineBarrier*(command: VkCommandBuffer,
                         srcStage, dstStage: uint32, dependencyFlags: uint32,
                         memoryBarrierCount: uint32, memoryBarriers: pointer,
                         bufferMemoryBarrierCount: uint32,
                         bufferMemoryBarriers: pointer,
                         imageMemoryBarrierCount: uint32,
                         imageMemoryBarriers: ptr VkImageMemoryBarrier)
  {.importc: "vkCmdPipelineBarrier", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdCopyBufferToImage*(command: VkCommandBuffer, buffer: VkBuffer,
                           image: VkImage, layout: cint, regionCount: uint32,
                           regions: ptr VkBufferImageCopy)
  {.importc: "vkCmdCopyBufferToImage", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdCopyImageToBuffer*(command: VkCommandBuffer, image: VkImage,
                           layout: cint, buffer: VkBuffer, regionCount: uint32,
                           regions: ptr VkBufferImageCopy)
  {.importc: "vkCmdCopyImageToBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdBeginRendering*(command: VkCommandBuffer, info: ptr VkRenderingInfo)
  {.importc: "vkCmdBeginRendering", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdEndRendering*(command: VkCommandBuffer)
  {.importc: "vkCmdEndRendering", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdSetViewport*(command: VkCommandBuffer, first: uint32, count: uint32,
                     viewports: ptr VkViewport)
  {.importc: "vkCmdSetViewport", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdSetScissor*(command: VkCommandBuffer, first: uint32, count: uint32,
                     scissors: ptr VkRect2D)
  {.importc: "vkCmdSetScissor", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdBindPipeline*(command: VkCommandBuffer, bindPoint: cint,
                       pipeline: VkPipeline)
  {.importc: "vkCmdBindPipeline", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdBindDescriptorSets*(command: VkCommandBuffer, bindPoint: cint,
                             layout: VkPipelineLayout, firstSet: uint32,
                             setCount: uint32, sets: ptr VkDescriptorSet,
                             dynamicOffsetCount: uint32,
                             dynamicOffsets: ptr uint32)
  {.importc: "vkCmdBindDescriptorSets", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdPushConstants*(command: VkCommandBuffer, layout: VkPipelineLayout,
                        stages: uint32, offset: uint32, size: uint32,
                        values: pointer)
  {.importc: "vkCmdPushConstants", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdBindVertexBuffers*(command: VkCommandBuffer, first: uint32,
                           count: uint32, buffers: ptr VkBuffer,
                           offsets: ptr uint64)
  {.importc: "vkCmdBindVertexBuffers", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdDraw*(command: VkCommandBuffer, vertexCount: uint32,
               instanceCount: uint32, firstVertex: uint32,
               firstInstance: uint32)
  {.importc: "vkCmdDraw", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdResolveImage*(command: VkCommandBuffer, src: VkImage,
                        srcLayout: cint, dst: VkImage, dstLayout: cint,
                        regionCount: uint32, regions: ptr VkImageResolve)
  {.importc: "vkCmdResolveImage", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdBlitImage*(command: VkCommandBuffer, src: VkImage, srcLayout: cint,
                    dst: VkImage, dstLayout: cint, regionCount: uint32,
                    regions: ptr VkImageBlit, filter: cint)
  {.importc: "vkCmdBlitImage", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCreateXlibSurfaceKHR*(instance: VkInstance,
                           info: ptr VkXlibSurfaceCreateInfoKHR,
                           allocator: pointer,
                           surface: ptr VkSurfaceKHR): VkResult
  {.importc: "vkCreateXlibSurfaceKHR", header: "<vulkan/vulkan_xlib.h>", cdecl.}
proc vkDestroySurfaceKHR*(instance: VkInstance, surface: VkSurfaceKHR,
                         allocator: pointer)
  {.importc: "vkDestroySurfaceKHR", header: "<vulkan/vulkan.h>", cdecl.}
proc vkUnmapMemory*(device: VkDevice, memory: VkDeviceMemory)
  {.importc: "vkUnmapMemory", header: "<vulkan/vulkan.h>", cdecl.}
proc vkResetCommandPool*(device: VkDevice, pool: VkCommandPool,
                         flags: uint32): VkResult
  {.importc: "vkResetCommandPool", header: "<vulkan/vulkan.h>", cdecl.}
proc vkResetDescriptorPool*(device: VkDevice, pool: VkDescriptorPool,
                            flags: uint32): VkResult
  {.importc: "vkResetDescriptorPool", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdBindIndexBuffer*(command: VkCommandBuffer, buffer: VkBuffer,
                           offset: uint64, indexType: cint)
  {.importc: "vkCmdBindIndexBuffer", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdDrawIndexed*(command: VkCommandBuffer, indexCount: uint32,
                       instanceCount: uint32, firstIndex: uint32,
                       vertexOffset: int32, firstInstance: uint32)
  {.importc: "vkCmdDrawIndexed", header: "<vulkan/vulkan.h>", cdecl.}
proc vkCmdSetBlendConstants*(command: VkCommandBuffer,
                            blendConstants: ptr cfloat)
  {.importc: "vkCmdSetBlendConstants", header: "<vulkan/vulkan.h>", cdecl.}
