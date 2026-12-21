#version 450
// bones_rhi fixed material: lambert (vertex stage).
//
// Normals go to the fragment stage in world space. mat3(model) assumes a
// uniform scale; a non-uniform model needs a normal matrix (TODO with the
// core pipeline phase, see docs/SHADERS.md).

layout(location = 0) in vec3 aPosition;
layout(location = 1) in vec3 aNormal;

layout(set = 0, binding = 0) uniform Scene {
    mat4 viewProj;
    mat4 model;
    vec4 baseColor;
    vec4 lightDir;
} scene;

layout(location = 0) out vec3 vNormal;
layout(location = 1) out vec4 vColor;

void main() {
    gl_Position = scene.viewProj * scene.model * vec4(aPosition, 1.0);
    vNormal = mat3(scene.model) * aNormal;
    vColor = scene.baseColor;
}
