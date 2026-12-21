#version 450
// bones_rhi fixed material: unlit (vertex stage).
//
// Common material interface (see docs/SHADERS.md):
//   set 0 binding 0  Scene  viewProj, model, baseColor, lightDir
// Vertex attribute locations are shared by the material library.

layout(location = 0) in vec3 aPosition;
layout(location = 3) in vec4 aColor;

layout(set = 0, binding = 0) uniform Scene {
    mat4 viewProj;
    mat4 model;
    vec4 baseColor;
    vec4 lightDir;
} scene;

layout(location = 0) out vec4 vColor;

void main() {
    gl_Position = scene.viewProj * scene.model * vec4(aPosition, 1.0);
    vColor = scene.baseColor * aColor;
}
