/* src/vk/present.c
 *
 * Presentation for the Vulkan backend. Phase 1 is headless only: finish the
 * frame and read the framebuffer back to host memory, which is what the image
 * tests compare against the software oracle.
 *
 * Phase 2 (swapchain, window surface, vblank pacing) plugs in here without
 * changing this entry point: the headless path stays the default for tests,
 * and a presentation path would add a surface/swapchain branch in front of
 * bvk_end_frame. Nothing below blocks that gate on a display.
 *
 * Owned by the UX lane; device.c/.h belong to the UI lane.
 */

#include <stdint.h>
#include <stddef.h>

#if defined(__has_include)
#  if __has_include("device.h")
#    include "device.h"
#    define BVK_HAVE_DEVICE_H 1
#  endif
#endif

#ifndef BVK_HAVE_DEVICE_H
/* device.h is not in the tree yet (UI lane owns it); agreed interface only. */
int  bvk_end_frame(int framebufferId);
int  bvk_read_pixels(void *dst, int *outWidth, int *outHeight);
#endif

int bvk_present_headless(int framebufferId, void *dst,
                         int *outWidth, int *outHeight) {
    int rc;

    if (dst == NULL || outWidth == NULL || outHeight == NULL)
        return 0;

    /* Convention shared with device.c: 1 = success, 0 = failure. */
    rc = bvk_end_frame(framebufferId);
    if (rc == 0)
        return 0;

    return bvk_read_pixels(dst, outWidth, outHeight);
}
