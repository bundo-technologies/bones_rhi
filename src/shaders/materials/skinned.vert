#version 450
// bones_rhi fixed material: skinned lambert (vertex stage).
//
// Four influences per vertex. The bone palette is a scene UBO; BoneCount is
// a library choice and must be checked against the tier-0 uniform budget
// (TODO with the core pipeline phase, see docs/SHADERS.md). Vertex attribute
// locations follow the material library convention.

const int BoneCount = 32;

layout(location = 0) in vec3 aPosition;
layout(location = 1) in vec3 aNormal;
layout(location = 3) in vec4 aColor;
layout(location = 4) in uvec4 aBoneIndices;
layout(location = 5) in vec4 aBoneWeights;

layout(set = 0, binding = 0) uniform Scene {
    mat4 viewProj;
    mat4 model;
    vec4 baseColor;
    vec4 lightDir;
} scene;

layout(set = 0, binding = 1) uniform Bones {
    mat4 bone[BoneCount];
} bones;

layout(location = 0) out vec3 vNormal;
layout(location = 1) out vec4 vColor;

void main() {
    vec4 position = vec4(0.0);
    vec3 normal = vec3(0.0);
    float total = 0.0;
    for (int i = 0; i < 4; ++i) {
        float weight = aBoneWeights[i];
        mat4 transform = bones.bone[aBoneIndices[i]];
        position += weight * transform * vec4(aPosition, 1.0);
        normal += weight * mat3(transform) * aNormal;
        total += weight;
    }
    // Weights are expected to be normalized by the caller; dividing by the
    // sum keeps a malformed influence set from collapsing to zero.
    if (total > 0.0) {
        position /= total;
        normal /= total;
    }
    gl_Position = scene.viewProj * scene.model * position;
    vNormal = normal;
    vColor = scene.baseColor * aColor;
}
