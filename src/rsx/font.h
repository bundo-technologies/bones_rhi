#ifndef RHI_RSX_FONT_H
#define RHI_RSX_FONT_H

/* Compatibility shim: the baked font moved to src/font_data.h so the Vulkan
 * backend can share it. The old symbol names are kept as aliases for any
 * consumer that still includes this header. */
#include "../font_data.h"

#define rsx2d_font     rhi_font_glyphs
#define rsx2d_font_adv rhi_font_advance

#endif /* RHI_RSX_FONT_H */
