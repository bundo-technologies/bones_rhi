#version 450
// bones_rhi fixed material: unlit (fragment stage).

layout(location = 0) in vec4 vColor;

layout(location = 0) out vec4 outColor;

void main() {
    outColor = vColor;
}
