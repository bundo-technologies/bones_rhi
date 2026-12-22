#ifndef RHI_CORE_H
#define RHI_CORE_H

/* bones_rhi core C ABI.
 *
 * Flat C mirror of the backend-neutral rendering contract (the same shape as
 * bones-engine's graphics/rhi/rhi.h), with no C++ types: every resource
 * crossing this ABI is an opaque uint32 handle (0 is invalid) and every enum
 * is a plain C enum with fixed values.
 *
 * The preferred interface is the Nim API in src/rhi_core.nim; this header
 * exists so C hosts (and the engine during migration) can drive the same
 * device. The 2D ABI in bindings/rhi.h is independent and unchanged.
 *
 * Implementations: src/rhi_gl.nim (OpenGL, functions loaded through a host
 * getProcAddress callback) and src/rhi_vk.nim (Vulkan). A backend exports the
 * rhi_core_*_create_device entry point declared at the bottom of the device
 * section; everything else is exported once by src/rhi_core.nim.
 *
 * Rules carried over from the engine contract:
 * - Index buffers use 32-bit indices.
 * - Resources are owned by the caller and released with the matching
 *   rhi_core_destroy_* call.
 * - Command lists are recorded and submitted on one thread.
 * - Shader descriptor bindings use explicit layout(binding = N) qualifiers
 *   matching RhiCorePipelineDesc::descriptorBindings; buffer and texture slots
 *   share one namespace (descriptor set 0).
 */

#include <stddef.h>
#include <stdint.h>

typedef uint32_t RhiDevice;
typedef uint32_t RhiBuffer;
typedef uint32_t RhiTexture;
typedef uint32_t RhiRenderTarget;
typedef uint32_t RhiShader;
typedef uint32_t RhiPipeline;
typedef uint32_t RhiCommandList;

typedef enum RhiBackend {
  RHI_BACKEND_OPENGL = 0,
  RHI_BACKEND_VULKAN = 1,
  RHI_BACKEND_RSX = 2
} RhiBackend;

/* Values follow the engine's Format order so a migration stays mechanical. */
typedef enum RhiFormat {
  RHI_FORMAT_UNDEFINED = 0,
  RHI_FORMAT_R8_UNORM = 1,
  RHI_FORMAT_R8G8B8A8_UNORM = 2,
  RHI_FORMAT_R8G8B8A8_SRGB = 3,
  RHI_FORMAT_R32_FLOAT = 4,
  RHI_FORMAT_R32G32_FLOAT = 5,
  RHI_FORMAT_R32G32B32_FLOAT = 6,
  RHI_FORMAT_R32G32B32A32_FLOAT = 7,
  RHI_FORMAT_D24_UNORM_S8_UINT = 8,
  RHI_FORMAT_D32_FLOAT = 9,
  RHI_FORMAT_R32G32B32A32_UINT = 10,
  RHI_FORMAT_B8G8R8A8_UNORM = 11,
  RHI_FORMAT_R32_UINT = 12
} RhiFormat;

typedef enum RhiBufferUsage {
  RHI_BUFFER_USAGE_VERTEX = 0,
  RHI_BUFFER_USAGE_INDEX = 1,
  RHI_BUFFER_USAGE_UNIFORM = 2
} RhiBufferUsage;

/* Bit flags; combine with |. */
typedef enum RhiTextureUsage {
  RHI_TEXTURE_USAGE_SAMPLED = 1 << 0,
  RHI_TEXTURE_USAGE_RENDER_TARGET = 1 << 1,
  RHI_TEXTURE_USAGE_DEPTH_STENCIL = 1 << 2
} RhiTextureUsage;

typedef enum RhiFilter {
  RHI_FILTER_NEAREST = 0,
  RHI_FILTER_LINEAR = 1
} RhiFilter;

typedef enum RhiWrapMode {
  RHI_WRAP_REPEAT = 0,
  RHI_WRAP_CLAMP_TO_EDGE = 1
} RhiWrapMode;

typedef enum RhiShaderStage {
  RHI_SHADER_STAGE_VERTEX = 0,
  RHI_SHADER_STAGE_FRAGMENT = 1,
  RHI_SHADER_STAGE_COMPUTE = 2
} RhiShaderStage;

/* Bit flags. */
typedef enum RhiShaderStageFlags {
  RHI_SHADER_STAGE_NONE = 0,
  RHI_SHADER_STAGE_VERTEX_BIT = 1 << 0,
  RHI_SHADER_STAGE_FRAGMENT_BIT = 1 << 1,
  RHI_SHADER_STAGE_COMPUTE_BIT = 1 << 2
} RhiShaderStageFlags;

typedef enum RhiDescriptorType {
  RHI_DESCRIPTOR_UNIFORM_BUFFER = 0,
  RHI_DESCRIPTOR_TEXTURE = 1
} RhiDescriptorType;

typedef enum RhiTopology {
  RHI_TOPOLOGY_TRIANGLE_LIST = 0,
  RHI_TOPOLOGY_LINE_LIST = 1,
  RHI_TOPOLOGY_POINT_LIST = 2
} RhiTopology;

typedef enum RhiCullMode {
  RHI_CULL_NONE = 0,
  RHI_CULL_FRONT = 1,
  RHI_CULL_BACK = 2
} RhiCullMode;

typedef enum RhiFrontFace {
  RHI_FRONT_FACE_COUNTER_CLOCKWISE = 0,
  RHI_FRONT_FACE_CLOCKWISE = 1
} RhiFrontFace;

typedef enum RhiCompareOp {
  RHI_COMPARE_NEVER = 0,
  RHI_COMPARE_LESS = 1,
  RHI_COMPARE_EQUAL = 2,
  RHI_COMPARE_LESS_EQUAL = 3,
  RHI_COMPARE_GREATER = 4,
  RHI_COMPARE_GREATER_EQUAL = 5,
  RHI_COMPARE_ALWAYS = 6
} RhiCompareOp;

typedef enum RhiBlendMode {
  RHI_BLEND_OPAQUE = 0,
  RHI_BLEND_ALPHA = 1
} RhiBlendMode;

typedef enum RhiLoadOp {
  RHI_LOAD_LOAD = 0,
  RHI_LOAD_CLEAR = 1,
  RHI_LOAD_DONT_CARE = 2
} RhiLoadOp;

typedef enum RhiStoreOp {
  RHI_STORE_STORE = 0,
  RHI_STORE_DONT_CARE = 1
} RhiStoreOp;

typedef struct RhiCoreBufferDesc {
  uint64_t size;
  RhiBufferUsage usage;
  const char *debugName;
} RhiCoreBufferDesc;

typedef struct RhiCoreTextureDesc {
  uint32_t width;
  uint32_t height;
  RhiFormat format;
  uint32_t usage; /* RhiTextureUsage bits */
  RhiFilter minFilter;
  RhiFilter magFilter;
  RhiWrapMode wrap;
  uint32_t sampleCount; /* 1, or a larger count for a multisampled target */
  const char *debugName;
} RhiCoreTextureDesc;

typedef struct RhiCoreRenderTargetDesc {
  uint32_t width;
  uint32_t height;
  RhiFormat colorFormat;
  RhiFormat depthFormat; /* RHI_FORMAT_UNDEFINED: colour only */
  uint32_t sampleCount;
  const char *debugName;
} RhiCoreRenderTargetDesc;

typedef struct RhiCoreShaderDesc {
  RhiShaderStage stage;
  const char *glslSource; /* used by the OpenGL backend */
  const void *spirv;      /* used by the Vulkan backend */
  size_t spirvSize;
  const char *entryPoint;
} RhiCoreShaderDesc;

typedef struct RhiCoreVertexAttribute {
  uint32_t location;
  RhiFormat format;
  uint32_t offset;
} RhiCoreVertexAttribute;

typedef struct RhiCoreVertexLayout {
  uint32_t stride;
  uint32_t attributeCount;
  const RhiCoreVertexAttribute *attributes;
} RhiCoreVertexLayout;

typedef struct RhiCoreDescriptorBinding {
  uint32_t binding;
  RhiDescriptorType type;
  uint32_t stages; /* RhiShaderStageFlags bits */
  uint32_t setIndex; /* descriptor set, appended for multi-set pipelines */
} RhiCoreDescriptorBinding;

typedef struct RhiCorePipelineDesc {
  RhiShader vertexShader;
  RhiShader fragmentShader;
  RhiCoreVertexLayout vertexLayout;
  RhiTopology topology;
  RhiCullMode cullMode;
  RhiFrontFace frontFace;
  int depthTest;
  int depthWrite;
  RhiCompareOp depthCompare;
  RhiBlendMode blendMode;
  RhiFormat colorFormat;
  RhiFormat depthFormat;
  uint32_t descriptorBindingCount;
  const RhiCoreDescriptorBinding *descriptorBindings;
  /* Appended to the initial ABI: rasterization samples, 0 means 1. */
  uint32_t sampleCount;
} RhiCorePipelineDesc;

typedef struct RhiCoreViewport {
  float x, y, width, height, minDepth, maxDepth;
} RhiCoreViewport;

typedef struct RhiCoreClearValue {
  float r, g, b, a, depth;
  uint32_t stencil;
} RhiCoreClearValue;

typedef struct RhiCoreRenderPassDesc {
  RhiTexture colorTarget; /* 0 renders to the default framebuffer */
  RhiTexture depthTarget;
  RhiLoadOp colorLoadOp;
  RhiStoreOp colorStoreOp;
  RhiLoadOp depthLoadOp;
  RhiStoreOp depthStoreOp;
  RhiCoreClearValue clear;
  /* Appended for MRT. colorTargetCount 0 keeps colorTarget. */
  uint32_t colorTargetCount;
  RhiTexture colorTargets[4];
} RhiCoreRenderPassDesc;

/* ---- device ---------------------------------------------------------- */

/* Each backend exports its own entry point. The loader is getProcAddress:
 * name -> function pointer, or 0. A current context must exist (OpenGL). */
typedef void *(*RhiCoreProcLoader)(void *user, const char *name);

RhiDevice rhi_core_gl_create_device(RhiCoreProcLoader loader, void *user);

/* Vulkan: shares the instance/device of the 2D Vulkan backend. */
RhiDevice rhi_core_vk_create_device(void);

/* RSX: shares the GCM context of the PS3 2D backend. */
RhiDevice rhi_core_rsx_create_device(void);

void rhi_core_destroy_device(RhiDevice device);
RhiBackend rhi_core_backend(RhiDevice device);
const char *rhi_core_device_name(RhiDevice device);
const char *rhi_core_api_version(RhiDevice device);
int rhi_core_max_texture_size(RhiDevice device);
void rhi_core_wait_idle(RhiDevice device);

/* ---- resources ------------------------------------------------------- */

RhiBuffer rhi_core_create_buffer(RhiDevice device, const RhiCoreBufferDesc *desc,
                                const void *initialData);
void rhi_core_update_buffer(RhiDevice device, RhiBuffer buffer,
                            const void *data, uint64_t size, uint64_t offset);
uint64_t rhi_core_buffer_size(RhiBuffer buffer);
/* Backend-native buffer handle (GL name, VkBuffer as uintptr, RSX offset). */
uintptr_t rhi_core_buffer_native(RhiBuffer buffer);
void rhi_core_destroy_buffer(RhiBuffer buffer);

RhiTexture rhi_core_create_texture(RhiDevice device,
                                   const RhiCoreTextureDesc *desc,
                                   const void *initialData);
void rhi_core_destroy_texture(RhiTexture texture);
uintptr_t rhi_core_texture_native(RhiTexture texture);

RhiRenderTarget rhi_core_create_render_target(
    RhiDevice device, const RhiCoreRenderTargetDesc *desc);
void rhi_core_destroy_render_target(RhiRenderTarget target);
RhiTexture rhi_core_render_target_color(RhiRenderTarget target);
RhiTexture rhi_core_render_target_depth(RhiRenderTarget target);
RhiTexture rhi_core_render_target_resolve(RhiRenderTarget target);
int rhi_core_render_target_resolve_now(RhiRenderTarget target);
uintptr_t rhi_core_render_target_native(RhiRenderTarget target);
uintptr_t rhi_core_render_target_resolve_native(RhiRenderTarget target);

RhiShader rhi_core_create_shader(RhiDevice device,
                                const RhiCoreShaderDesc *desc);
void rhi_core_destroy_shader(RhiShader shader);

RhiPipeline rhi_core_create_pipeline(RhiDevice device,
                                    const RhiCorePipelineDesc *desc);
void rhi_core_destroy_pipeline(RhiPipeline pipeline);

int rhi_core_read_texture(RhiDevice device, RhiTexture texture,
                         void *outData, size_t outSize);

/* Present a texture through the backend swapchain (0 when none is attached). */
int rhi_core_present(RhiDevice device, RhiTexture texture);

/* ---- command list ---------------------------------------------------- */

RhiCommandList rhi_core_create_command_list(RhiDevice device);
void rhi_core_destroy_command_list(RhiCommandList list);
void rhi_core_cmd_begin(RhiCommandList list);
void rhi_core_cmd_end(RhiCommandList list);
void rhi_core_cmd_begin_pass(RhiCommandList list,
                            const RhiCoreRenderPassDesc *desc);
void rhi_core_cmd_end_pass(RhiCommandList list);
void rhi_core_cmd_set_viewport(RhiCommandList list,
                              const RhiCoreViewport *viewport);
void rhi_core_cmd_set_scissor(RhiCommandList list, uint32_t x, uint32_t y,
                             uint32_t width, uint32_t height);
void rhi_core_cmd_bind_pipeline(RhiCommandList list, RhiPipeline pipeline);
void rhi_core_cmd_bind_vertex_buffer(RhiCommandList list, RhiBuffer buffer);
void rhi_core_cmd_bind_index_buffer(RhiCommandList list, RhiBuffer buffer);
void rhi_core_cmd_bind_uniform_buffer(RhiCommandList list, uint32_t slot,
                                     RhiBuffer buffer, uint64_t offset,
                                     uint64_t size);
void rhi_core_cmd_bind_texture(RhiCommandList list, uint32_t slot,
                              RhiTexture texture);
/* Set-aware variants; the calls above bind in set 0. */
void rhi_core_cmd_bind_uniform_buffer_set(RhiCommandList list,
                                         uint32_t setIndex, uint32_t slot,
                                         RhiBuffer buffer, uint64_t offset,
                                         uint64_t size);
void rhi_core_cmd_bind_texture_set(RhiCommandList list, uint32_t setIndex,
                                  uint32_t slot, RhiTexture texture);
void rhi_core_cmd_draw(RhiCommandList list, uint32_t vertexCount,
                      uint32_t firstVertex);
void rhi_core_cmd_draw_indexed(RhiCommandList list, uint32_t indexCount,
                              uint32_t firstIndex);
void rhi_core_submit(RhiDevice device, RhiCommandList list);

#endif /* RHI_CORE_H */
