#version 450
// bones_rhi fixed material: sprite / textured 2D quad (vertex stage).
//
// This is the material form of today's 2D path. The texture lives at
// set 1 binding 0 so the Scene block stays identical across materials.

layout(location = 0) in vec3 aPosition;
layout(location = 2) in vec2 aUv;
layout(location = 3) in vec4 aColor;

layout(set = 0, binding = 0) uniform Scene {
    mat4 viewProj;
    mat4 model;
    vec4 baseColor;
    vec4 lightDir;
} scene;

layout(location = 0) out vec2 vUv;
layout(location = 1) out vec4 vColor;

void main() {
    gl_Position = scene.viewProj * scene.model * vec4(aPosition, 1.0);
    vUv = aUv;
    vColor = scene.baseColor * aColor;
}
