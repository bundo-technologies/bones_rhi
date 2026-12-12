#version 450
// Textured fragment stage: nearest-sampled atlas, per-kind cutout, tint.
// The atlas slots are a partially bound array (descriptor indexing).
//
// Matches the reference rasterizer: the tint multiplies RGB only and the
// texel alpha survives, so the textured pipeline's straight-alpha blend uses
// the texel's own coverage. The UI/alpha kinds take their blend alpha from
// the command through the blend-constant register (set by device.c).

layout(push_constant) uniform Push {
    float screenW;
    float screenH;
    int slot;
    int cutout;
} pc;

layout(set = 0, binding = 0) uniform sampler2D atlas[15];

layout(location = 0) in vec2 vUv;
layout(location = 1) in vec4 vColor;

layout(location = 0) out vec4 outColor;

void main() {
    vec4 texel = texture(atlas[pc.slot], vUv);
    if (pc.cutout != 0 && texel.a < 0.5) {
        discard;
    }
    outColor = vec4(texel.rgb * vColor.rgb, texel.a);
}
