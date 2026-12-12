#version 450
// bones_rhi Vulkan backend, vertex stage.
// Positions are integer pixels (top-left origin), UVs are fixed point 16.16
// and the tint is 0xAARRGGBB, matching RhiCmd.

layout(push_constant) uniform Push {
    float screenW;
    float screenH;
    int slot;
    int cutout;
} pc;

layout(location = 0) in ivec2 inPos;
layout(location = 1) in ivec2 inUv;
layout(location = 2) in uint inColor;

layout(location = 0) out vec2 vUv;
layout(location = 1) out vec4 vColor;

void main() {
    // Vulkan's viewport maps NDC y = -1 to the top of the framebuffer
    // (unlike OpenGL), so the top-left pixel origin is y = -1 directly.
    gl_Position = vec4(float(inPos.x) / pc.screenW * 2.0 - 1.0,
                       float(inPos.y) / pc.screenH * 2.0 - 1.0,
                       0.0, 1.0);
    vUv = vec2(inUv) / 65536.0;
    vColor = vec4(float((inColor >> 16) & 0xffu),
                  float((inColor >> 8) & 0xffu),
                  float(inColor & 0xffu),
                  float((inColor >> 24) & 0xffu)) / 255.0;
}
