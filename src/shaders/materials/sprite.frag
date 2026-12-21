#version 450
// bones_rhi fixed material: sprite / textured 2D quad (fragment stage).

layout(set = 1, binding = 0) uniform sampler2D spriteTexture;

layout(location = 0) in vec2 vUv;
layout(location = 1) in vec4 vColor;

layout(location = 0) out vec4 outColor;

void main() {
    outColor = texture(spriteTexture, vUv) * vColor;
}
