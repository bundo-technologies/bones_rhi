/* Window/present test for the bones_rhi Vulkan backend.
 *
 * Isolates the swapchain from the game: opens a plain X11 window, attaches a
 * surface, then runs 300 frames through the real submission path
 * (bvk_begin_frame -> bvk_stream_submit -> rhi_present), measuring present
 * intervals and swapchain recreation. It also audits the state that used to
 * leak between frames: a full-screen fill right after a clipped frame must
 * paint every pixel, which fails if a stale scissor survives.
 *
 * Build/run through nimble:  nimble windowtest   (build + run)
 *                            nimble windowtestbuild
 * Headless machines (no DISPLAY) print SKIP and exit 0.
 */

#include <X11/Xlib.h>
#include <X11/Xutil.h>

/* Also exercise the external-surface path: the test creates its own
 * VkSurfaceKHR (what an SDL3 host does) and hands it to the backend. */
#ifndef VK_USE_PLATFORM_XLIB_KHR
#define VK_USE_PLATFORM_XLIB_KHR 1
#endif
#include <vulkan/vulkan.h>

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "device.h"
#include "rhi.h"

/* Command-stream translation (src/vk/stream.c, UX lane; no public header). */
int  bvk_stream_init(int width, int height, void *arena, size_t arena_size);
void bvk_stream_begin_frame(void);
int  bvk_stream_submit(const RhiCmd *cmds, int count);
void bvk_stream_counts(int32_t *submitted, int32_t *drawn, int32_t *dropped);

/* Defaults; `window_test [width height]` overrides them so the 1080p lane can
 * be reproduced (the swapchain extent follows the window). */
static int g_width = 1280;
static int g_height = 720;
#define WIDTH g_width
#define HEIGHT g_height
#define FRAMES 300
#define CHECK_EVERY 60
#define RESIZE_FRAME 150

static double now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static int compare_double(const void *a, const void *b)
{
    double x = *(const double *)a;
    double y = *(const double *)b;
    return (x > y) - (x < y);
}

static void fill_rect(RhiCmd *cmd, int x, int y, int w, int h, uint32_t rgb)
{
    memset(cmd, 0, sizeof(*cmd));
    cmd->kind = RHI_CMD_FILL_RECT;
    cmd->x = x;
    cmd->y = y;
    cmd->w = w;
    cmd->h = h;
    cmd->color = rgb & 0x00FFFFFFu;
}

static void textured_rect(RhiCmd *cmd, int slot, int x, int y, int w, int h,
                          int texW, int texH, uint32_t tint)
{
    memset(cmd, 0, sizeof(*cmd));
    cmd->kind = RHI_CMD_WITH_TEXTURE(RHI_CMD_TEXTURED_QUAD, slot);
    cmd->x = x;
    cmd->y = y;
    cmd->w = w;
    cmd->h = h;
    /* Whole atlas, texel-centre UVs like the game's sprites. */
    cmd->u0 = (int32_t)(65536 / (2 * texW));
    cmd->v0 = (int32_t)(65536 / (2 * texH));
    cmd->u1 = (int32_t)(((2 * texW - 1) * 65536) / (2 * texW));
    cmd->v1 = (int32_t)(((2 * texH - 1) * 65536) / (2 * texH));
    cmd->color = tint;
}

static void clip_rect(RhiCmd *cmd, int x, int y, int w, int h)
{
    memset(cmd, 0, sizeof(*cmd));
    cmd->kind = RHI_CMD_SET_CLIP;
    cmd->x = x;
    cmd->y = y;
    cmd->w = w;
    cmd->h = h;
}

static void reset_clip(RhiCmd *cmd)
{
    memset(cmd, 0, sizeof(*cmd));
    cmd->kind = RHI_CMD_RESET_CLIP;
}

int main(int argc, char **argv)
{
    Display *display;
    if (argc >= 3) {
        g_width = atoi(argv[1]);
        g_height = atoi(argv[2]);
        if (g_width <= 0 || g_height <= 0) {
            printf("window_test: FAIL bad size %s %s\n", argv[1], argv[2]);
            return 1;
        }
    }
    display = XOpenDisplay(NULL);
    if (display == NULL) {
        printf("window_test: SKIP (no X11 display; DISPLAY unset?)\n");
        return 0;
    }
    int screen = DefaultScreen(display);
    Window window = XCreateSimpleWindow(display, RootWindow(display, screen),
                                        0, 0, WIDTH, HEIGHT, 0,
                                        BlackPixel(display, screen),
                                        BlackPixel(display, screen));
    XStoreName(display, window, "bones_rhi window test");
    XMapWindow(display, window);
    XFlush(display);

    const size_t arenaSize = 16u * 1024u * 1024u;
    unsigned char *arena = calloc(1, arenaSize);
    if (arena == NULL) {
        printf("window_test: FAIL arena\n");
        return 1;
    }
    /* Host-declared instance extensions are additive and deduplicated: these
     * two are already enabled by the backend itself. */
    {
        const char *extra[] = { "VK_KHR_surface", "VK_KHR_wayland_surface" };
        if (!bvk_set_instance_extensions(extra, 2)) {
            printf("window_test: FAIL set_instance_extensions\n");
            return 1;
        }
    }
    if (!bvk_init(WIDTH, HEIGHT, arena, arenaSize)) {
        printf("window_test: SKIP (Vulkan device not ready)\n");
        return 0;
    }
    BvkNativeWindow native = { (void *)display, (unsigned long)window };
    if (!bvk_attach_surface(&native, WIDTH, HEIGHT)) {
        printf("window_test: FAIL attach\n");
        bvk_shutdown();
        return 1;
    }
    if (!bvk_stream_init(WIDTH, HEIGHT, arena + BVK_DEVICE_ARENA_BYTES,
                         arenaSize - BVK_DEVICE_ARENA_BYTES)) {
        printf("window_test: FAIL stream init\n");
        return 1;
    }
    if (!rhi_add_framebuffer(0, WIDTH, HEIGHT)) {
        printf("window_test: FAIL framebuffer\n");
        return 1;
    }

    /* 32x32 atlas: a magenta/cyan checker so sampling and tint are visible. */
    uint32_t atlas[32 * 32];
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 32; x++)
            atlas[y * 32 + x] = ((x / 8 + y / 8) & 1)
                ? 0xFFFF00FFu : 0xFF00FFFFu;
    if (!rhi_set_texture_slot(0, 32, 32, atlas)) {
        printf("window_test: FAIL texture slot\n");
        return 1;
    }

    unsigned char *readback = malloc((size_t)WIDTH * HEIGHT * 4u);
    if (readback == NULL) {
        printf("window_test: FAIL readback buffer\n");
        return 1;
    }

    double intervals[FRAMES];
    int failures = 0;
    int scissor_checks = 0;
    int scissor_mismatches = 0;
    int resize_frame = RESIZE_FRAME;

    double lastPresent = now_ms();
    for (int frame = 0; frame < FRAMES; frame++) {
        while (XPending(display) > 0) {
            XEvent event;
            XNextEvent(display, &event);
        }
        if (frame == resize_frame) {
            XResizeWindow(display, window, 960, 540);
            XFlush(display);
            resize_frame = -1;
        }

        /* Probe frame: after a clipped frame, a plain full-screen fill must
         * cover the screen. If the batch scissor leaked, (8,8) stays clear. */
        int probe = frame > 0 && (frame % CHECK_EVERY) == 1;
        int clipped = probe ? 0 : ((frame % CHECK_EVERY) == 0);

        RhiCmd cmds[4];
        int count = 0;
        uint32_t background = 0x00203040u;
        if (clipped) {
            clip_rect(&cmds[count++], 200, 120, 400, 300);
            fill_rect(&cmds[count++], 0, 0, WIDTH, HEIGHT, 0x00603010u);
            reset_clip(&cmds[count++]);
        } else if (probe) {
            fill_rect(&cmds[count++], 0, 0, WIDTH, HEIGHT,
                      background + (uint32_t)frame);
        } else {
            fill_rect(&cmds[count++], 0, 0, WIDTH, HEIGHT, background);
            int quadX = (frame * 7) % (WIDTH - 64);
            int quadY = HEIGHT / 2 + (int)(sin(frame * 0.05) * 120.0);
            textured_rect(&cmds[count++], 0, quadX, quadY, 64, 64, 32, 32,
                          0xFFFFFFFFu);
        }

        bvk_begin_frame(0x000000u);
        bvk_stream_begin_frame();
        bvk_stream_submit(cmds, count);
        int ok = rhi_present(0);
        if (!ok)
            failures++;

        if (probe) {
            scissor_checks++;
            int outW = 0, outH = 0;
            if (bvk_read_pixels(readback, &outW, &outH)) {
                size_t offset = ((size_t)8 * (size_t)outW + 8u) * 4u;
                unsigned char r = readback[offset];
                unsigned char g = readback[offset + 1];
                unsigned char b = readback[offset + 2];
                uint32_t want = (background + (uint32_t)frame) & 0x00FFFFFFu;
                if ((uint32_t)r != ((want >> 16) & 0xFF) ||
                    (uint32_t)g != ((want >> 8) & 0xFF) ||
                    (uint32_t)b != (want & 0xFF))
                    scissor_mismatches++;
            } else {
                scissor_mismatches++;
            }
        }

        double presentAt = now_ms();
        intervals[frame] = presentAt - lastPresent;
        lastPresent = presentAt;

        if (frame > 0 && frame % 60 == 0) {
            RhiStats stats;
            memset(&stats, 0, sizeof(stats));
            rhi_stats(&stats);
            printf("window_test: frame %d submitted=%d drawn=%d dropped=%d "
                   "textures=%d err=%d\n",
                   frame, stats.submitted, stats.drawn, stats.dropped,
                   stats.textures, rhi_last_error());
        }
    }

    /* --- present fidelity: the presented image must equal the offscreen one,
     * with no gamma shift and no channel swap beyond the swapchain's byte
     * order. A saturated fill makes any of those visible. --- */
    int present_ok = 0;
    {
        BvkSurfaceStats formats;
        memset(&formats, 0, sizeof(formats));
        bvk_surface_stats(&formats);
        int surface_format = formats.swapchain_format;
        RhiCmd cmds[1];
        fill_rect(&cmds[0], 0, 0, WIDTH, HEIGHT, 0x00336699u);
        bvk_begin_frame(0x000000u);
        bvk_stream_begin_frame();
        bvk_stream_submit(cmds, 1);
        if (bvk_end_frame(0)) {
            unsigned char *swap = malloc((size_t)WIDTH * HEIGHT * 4u);
            unsigned char *offscreen = malloc((size_t)WIDTH * HEIGHT * 4u);
            int swapW = 0, swapH = 0, offW = 0, offH = 0;
            if (swap != NULL && offscreen != NULL &&
                bvk_present_capture(0, swap, &swapW, &swapH) &&
                bvk_read_pixels(offscreen, &offW, &offH)) {
                size_t at = ((size_t)(HEIGHT / 2) * WIDTH + WIDTH / 2) * 4u;
                /* Offscreen is RGBA8; the swapchain follows its own format:
                 * B8G8R8A8 stores B,G,R,A; R8G8B8A8 and A8B8G8R8_PACK32 store
                 * R,G,B,A. */
                int bgra = (surface_format == 44 || surface_format == 50);
                unsigned char r = bgra ? swap[at + 2] : swap[at];
                unsigned char g = swap[at + 1];
                unsigned char b = bgra ? swap[at] : swap[at + 2];
                int dr = abs((int)r - (int)offscreen[at]);
                int dg = abs((int)g - (int)offscreen[at + 1]);
                int db = abs((int)b - (int)offscreen[at + 2]);
                present_ok = dr <= 1 && dg <= 1 && db <= 1;
                printf("window_test: present fidelity %s: offscreen "
                       "(%u,%u,%u) swapchain %s (%u,%u,%u) format %d\n",
                       present_ok ? "ok" : "FAIL",
                       offscreen[at], offscreen[at + 1], offscreen[at + 2],
                       bgra ? "BGR" : "RGB", swap[at], swap[at + 1],
                       swap[at + 2], surface_format);
            } else {
                printf("window_test: present fidelity SKIP (capture "
                       "unavailable)\n");
                present_ok = 1;   /* not a failure on surfaces without it */
            }
            free(swap);
            free(offscreen);
        }
    }

    /* --- 30 Hz pacing: must present roughly every second display frame --- */
    double median60 = 0.0;
    {
        double copy[FRAMES];
        memcpy(copy, intervals + 1, sizeof(copy) - sizeof(double));
        qsort(copy, FRAMES - 1, sizeof(double), compare_double);
        median60 = copy[(FRAMES - 1) / 2];
    }
    if (!rhi_set_presentation_hz(30)) {
        printf("window_test: FAIL could not switch to 30 Hz\n");
        failures++;
    }
    const int targetPresents = 120;
    double intervals30[512];
    int presents30 = 0;
    int frames30 = 0;
    BvkSurfaceStats watch;
    memset(&watch, 0, sizeof(watch));
    bvk_surface_stats(&watch);
    double lastPresent30 = now_ms();
    while (presents30 < targetPresents && frames30 < 4000) {
        frames30++;
        while (XPending(display) > 0) {
            XEvent event;
            XNextEvent(display, &event);
        }
        RhiCmd cmds[2];
        int count = 0;
        fill_rect(&cmds[count++], 0, 0, WIDTH, HEIGHT, 0x00402020u);
        int quadX = (frames30 * 5) % (WIDTH - 64);
        textured_rect(&cmds[count++], 0, quadX, HEIGHT / 3, 64, 64, 32, 32,
                      0xFFFFFFFFu);
        bvk_begin_frame(0x000000u);
        bvk_stream_begin_frame();
        bvk_stream_submit(cmds, count);
        if (!rhi_present(0))
            failures++;
        BvkSurfaceStats after;
        memset(&after, 0, sizeof(after));
        bvk_surface_stats(&after);
        if (after.presents != watch.presents) {
            double at = now_ms();
            if (presents30 < 512)
                intervals30[presents30] = at - lastPresent30;
            presents30++;
            lastPresent30 = at;
            watch = after;
        }
    }
    double median30 = 0.0;
    if (presents30 > 2) {
        /* Drop the first interval: it includes the mode switch. */
        int measured = presents30 - 1;
        if (measured > 512 - 1)
            measured = 512 - 1;
        double copy[512];
        memcpy(copy, intervals30 + 1, sizeof(double) * (size_t)measured);
        qsort(copy, (size_t)measured, sizeof(double), compare_double);
        median30 = copy[measured / 2];
    }
    printf("window_test: 30 Hz phase %d presents in %d frames, median %.2f ms "
           "(60 Hz median %.2f ms, ratio %.2f); refresh %d us, skip delay %d us\n",
           presents30, frames30, median30, median60,
           median60 > 0.0 ? median30 / median60 : 0.0,
           watch.refresh_us, watch.pace_delay_us);
    rhi_set_presentation_hz(60);

    double sorted[FRAMES];
    /* Frame 0 has no previous present to measure against. */
    memcpy(sorted, intervals + 1, sizeof(sorted) - sizeof(double));
    qsort(sorted, FRAMES - 1, sizeof(double), compare_double);
    double median = sorted[(FRAMES - 1) / 2];
    BvkSurfaceStats surface;
    memset(&surface, 0, sizeof(surface));
    bvk_surface_stats(&surface);
    RhiStats stats;
    memset(&stats, 0, sizeof(stats));
    rhi_stats(&stats);

    printf("window_test: %d frames, present failures=%d\n", FRAMES, failures);
    printf("window_test: interval min %.2f ms, median %.2f ms, max %.2f ms "
           "(median %.1f Hz)\n",
           sorted[0], median, sorted[FRAMES - 2], 1000.0 / median);
    printf("window_test: swapchain creates=%d out-of-date=%d suboptimal=%d\n",
           surface.swapchain_creates, surface.out_of_date, surface.suboptimal);
    printf("window_test: scissor checks=%d mismatches=%d\n",
           scissor_checks, scissor_mismatches);
    printf("window_test: stats submitted=%d drawn=%d dropped=%d textures=%d "
           "arena=%d err=%d\n",
           stats.submitted, stats.drawn, stats.dropped, stats.textures,
           stats.arenaBytes, rhi_last_error());

    int pacing_ok = median60 > 0.0 && median30 >= median60 * 1.6 &&
                    median30 <= median60 * 3.0;
    printf("window_test: pacing %s\n", pacing_ok ? "ok" : "FAIL");
    /* --- external surface: the host owns the VkSurfaceKHR --------------- */
    int external_ok = 0;
    int external_presents = 0;
    bvk_detach_surface();
    {
        VkInstance instance = (VkInstance)(uintptr_t)bvk_vk_instance();
        VkSurfaceKHR external = VK_NULL_HANDLE;
        VkXlibSurfaceCreateInfoKHR info = {0};
        info.sType = VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR;
        info.dpy = display;
        info.window = window;
        if (instance != VK_NULL_HANDLE &&
            vkCreateXlibSurfaceKHR(instance, &info, NULL, &external) == VK_SUCCESS) {
            BvkSurfaceStats before;
            BvkSurfaceStats after;
            memset(&before, 0, sizeof(before));
            bvk_surface_stats(&before);
            if (bvk_attach_vk_surface((uint64_t)(uintptr_t)external,
                                      WIDTH, HEIGHT)) {
                for (int frame = 0; frame < 60; frame++) {
                    RhiCmd cmds[1];
                    fill_rect(&cmds[0], 0, 0, WIDTH, HEIGHT,
                              0x00602040u + (uint32_t)frame);
                    bvk_begin_frame(0x000000u);
                    bvk_stream_begin_frame();
                    bvk_stream_submit(cmds, 1);
                    if (!rhi_present(0))
                        failures++;
                }
                memset(&after, 0, sizeof(after));
                bvk_surface_stats(&after);
                external_presents = after.presents - before.presents;
                external_ok = external_presents >= 60;
            }
            /* The backend must not own it: detach, then destroy it here. */
            bvk_detach_surface();
            vkDestroySurfaceKHR(instance, external, NULL);
        }
    }
    printf("window_test: external surface: attaches=%s presents=%d\n",
           external_ok ? "ok" : "FAIL", external_presents);

    int ok = failures == 0 && scissor_mismatches == 0 &&
             surface.swapchain_creates >= 2 && pacing_ok && external_ok &&
             present_ok;
    printf("window_test: %s\n", ok ? "ok" : "FAIL");
    bvk_detach_surface();
    bvk_shutdown();
    XDestroyWindow(display, window);
    XCloseDisplay(display);
    free(readback);
    free(arena);
    return ok ? 0 : 1;
}
