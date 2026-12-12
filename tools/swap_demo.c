/* Minimal X11 present demo for the bones_rhi Vulkan backend.
 *
 * What it measures: the swapchain itself, with no game code in the way. It
 * opens a 1280x720 X11 window, attaches a surface, draws one full-screen fill
 * per frame and presents 120 times, printing the present-interval mean and the
 * worst frame. Halfway through the window is resized to 960x540 so the
 * out-of-date swapchain recreation runs; afterwards it switches to 30 Hz
 * (FIFO_RELAXED when the driver offers it) and back to 60 Hz.
 *
 * Build/run on a host with a display (no console, no RPCS3):
 *   nimble swaptest
 * or by hand:
 *   gcc -std=gnu11 -O2 -Isrc/vk tools/swap_demo.c src/vk/device.c \
 *       -lX11 -lvulkan -lm -o build/tests/swap_demo
 *   build/tests/swap_demo
 *
 * Without DISPLAY it prints a skip line and exits 0. Note that FIFO paces on
 * the display refresh: on a 100+ Hz compositor the mean interval is ~10 ms,
 * not 16.7 ms, and that is correct behaviour.
 */

#include <X11/Xlib.h>
#include <X11/Xutil.h>

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "device.h"

/* rhi_* entry points owned by device.c (bindings/rhi.h is not on this path). */
int  rhi_add_framebuffer(int id, int width, int height);
int  rhi_present(int id);
void rhi_stats(void *stats);
int  rhi_last_error(void);
int  rhi_set_presentation_hz(int hz);

#define FRAMES 120
#define WIDTH 1280
#define HEIGHT 720

static double now_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static void fill_quad(BvkVertex quad[6], int w, int h, uint32_t rgb)
{
    BvkVertex v = {0, 0, 0, 0, rgb | 0xFF000000u};
    quad[0] = v; quad[1] = v; quad[2] = v;
    quad[3] = v; quad[4] = v; quad[5] = v;
    quad[1].x = w;
    quad[2].x = w; quad[2].y = h;
    quad[4].x = w; quad[4].y = h;
    quad[5].y = h;
}

int main(void)
{
    Display *display = XOpenDisplay(NULL);
    if (display == NULL) {
        printf("swap_demo: no X11 display (DISPLAY unset?)\n");
        return 0;
    }
    int screen = DefaultScreen(display);
    Window window = XCreateSimpleWindow(display, RootWindow(display, screen),
                                        0, 0, WIDTH, HEIGHT, 0,
                                        BlackPixel(display, screen),
                                        BlackPixel(display, screen));
    XStoreName(display, window, "bones_rhi swapchain demo");
    XMapWindow(display, window);
    XFlush(display);

    size_t arenaSize = 8u * 1024u * 1024u;
    void *arena = calloc(1, arenaSize);
    if (arena == NULL) {
        printf("swap_demo: no arena\n");
        return 1;
    }
    if (!bvk_init(WIDTH, HEIGHT, arena, arenaSize)) {
        printf("swap_demo: SKIP (Vulkan device not ready)\n");
        return 0;
    }
    BvkNativeWindow native = { (void *)display, (unsigned long)window };
    if (!bvk_attach_surface(&native, WIDTH, HEIGHT)) {
        printf("swap_demo: FAIL attach\n");
        bvk_shutdown();
        return 1;
    }
    if (!bvk_ready()) {
        printf("swap_demo: FAIL device not ready after attach\n");
        bvk_shutdown();
        return 1;
    }
    if (!rhi_add_framebuffer(0, WIDTH, HEIGHT)) {
        printf("swap_demo: FAIL framebuffer\n");
        bvk_detach_surface();
        bvk_shutdown();
        return 1;
    }

    double intervals[FRAMES];
    int failures = 0;
    int resized = 0;
    double start = now_ms();
    for (int frame = 0; frame < FRAMES; frame++) {
        if (frame == FRAMES / 2 && !resized) {
            /* Different size on purpose: the swapchain rebuilds from the
             * surface caps and the blit scales the framebuffer into it. */
            XResizeWindow(display, window, 960, 540);
            XFlush(display);
            resized = 1;
        }
        while (XPending(display) > 0) {
            XEvent event;
            XNextEvent(display, &event);
        }
        uint32_t rgb = (uint32_t)((frame * 3) & 0xFF) << 16 |
                       (uint32_t)((frame * 5) & 0xFF) << 8 |
                       (uint32_t)((frame * 7) & 0xFF);
        BvkVertex quad[6];
        fill_quad(quad, WIDTH, HEIGHT, rgb);
        if (!bvk_begin_frame(0x000000u) ||
            !bvk_draw_batch(1, 0, NULL, quad, 6) ||
            !rhi_present(0))
            failures++;
        double at = now_ms();
        intervals[frame] = at - start;
        start = at;
    }
    double end = now_ms();
    double wall = 0.0;
    for (int i = 1; i < FRAMES; i++)
        wall += intervals[i];

    double total = 0.0;
    double worst = 0.0;
    for (int i = 1; i < FRAMES; i++) {
        total += intervals[i];
        if (intervals[i] > worst)
            worst = intervals[i];
    }
    printf("swap_demo: %d presents, failures=%d\n", FRAMES, failures);
    printf("swap_demo: mean interval %.2f ms (%.1f fps), worst %.2f ms\n",
           total / (FRAMES - 1), 1000.0 / (total / (FRAMES - 1)), worst);
    printf("swap_demo: total wall %.2f ms, resized=%d\n", wall, resized);

    /* 30 Hz lane: switching the rate rebuilds the swapchain (FIFO_RELAXED
     * when the driver advertises it, else FIFO). */
    if (rhi_set_presentation_hz(30)) {
        /* 30 Hz skips presents inside the backend, so time the presents that
         * actually happen (bvk_surface_stats.presents), not the loop. */
        BvkSurfaceStats watch;
        memset(&watch, 0, sizeof(watch));
        bvk_surface_stats(&watch);
        int presents30 = 0;
        int frames30 = 0;
        int failures30 = 0;
        double last30 = now_ms();
        double sum30 = 0.0;
        double worst30 = 0.0;
        while (presents30 < 30 && frames30 < 4000) {
            frames30++;
            BvkVertex quad[6];
            fill_quad(quad, WIDTH, HEIGHT, 0x00335577u);
            if (!bvk_begin_frame(0x000000u) ||
                !bvk_draw_batch(1, 0, NULL, quad, 6) ||
                !rhi_present(0))
                failures30++;
            BvkSurfaceStats after;
            memset(&after, 0, sizeof(after));
            bvk_surface_stats(&after);
            if (after.presents != watch.presents) {
                double at = now_ms();
                if (presents30 > 0) {
                    double dt = at - last30;
                    sum30 += dt;
                    if (dt > worst30)
                        worst30 = dt;
                }
                presents30++;
                last30 = at;
                watch = after;
            }
        }
        printf("swap_demo: 30 Hz lane %d presents in %d frames, failures=%d, "
               "mean %.2f ms, worst %.2f ms (display %.2f ms, skip %.2f ms)\n",
               presents30, frames30, failures30,
               presents30 > 1 ? sum30 / (presents30 - 1) : 0.0, worst30,
               watch.refresh_us / 1000.0, watch.pace_delay_us / 1000.0);
        rhi_set_presentation_hz(60);
    }

    int32_t stats[5] = {0};
    rhi_stats(stats);
    /* This demo drives bvk_draw_batch directly, so the stream's command
     * counters stay zero; nimble windowtest exercises the stream path. */
    printf("swap_demo: stats (device only, no stream): submitted=%d drawn=%d "
           "dropped=%d textures=%d arena=%d err=%d\n",
           stats[0], stats[1], stats[2], stats[3], stats[4], rhi_last_error());

    bvk_detach_surface();
    bvk_shutdown();
    XDestroyWindow(display, window);
    XCloseDisplay(display);
    free(arena);
    return failures == 0 ? 0 : 1;
}
