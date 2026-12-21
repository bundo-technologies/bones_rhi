#version 450
// bones_rhi fixed material: lambert (fragment stage).
//
// lightDir.xyz points towards the light, lightDir.w is the ambient term.

layout(set = 0, binding = 0) uniform Scene {
    mat4 viewProj;
    mat4 model;
    vec4 baseColor;
    vec4 lightDir;
} scene;

layout(location = 0) in vec3 vNormal;
layout(location = 1) in vec4 vColor;

layout(location = 0) out vec4 outColor;

void main() {
    vec3 normal = normalize(vNormal);
    float ndl = max(dot(normal, normalize(scene.lightDir.xyz)), 0.0);
    vec3 lit = vColor.rgb * (scene.lightDir.w + (1.0 - scene.lightDir.w) * ndl);
    outColor = vec4(lit, vColor.a);
}
