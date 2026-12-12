#version 450
// Solid fragment stage: fill, constant-alpha blend and UI rectangles.
//
// The alpha channel is written opaque: the reference rasterizer keeps the
// destination alpha (which starts opaque) for fills and constant-alpha
// blends, while the colour blend factors come from the pipeline state.

layout(location = 1) in vec4 vColor;
layout(location = 0) out vec4 outColor;

void main() {
    outColor = vec4(vColor.rgb, 1.0);
}
