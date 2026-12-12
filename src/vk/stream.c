/* src/vk/stream.c
 *
 * Command-stream translation for the Vulkan backend: RhiCmd -> BvkVertex.
 *
 * Owned by the UX lane. src/vk/device.c/.h and src/rhi_vulkan.nim belong to
 * the UI lane; this file never edits them.
 *
 * Contract (docs/RHI_CONTRACT.md §2): quads may only be batched in contiguous
 * runs with identical kind, texture slot, clip and alpha. Each quad becomes
 * two triangles (six vertices) with integer positions, the command's 16.16 UVs
 * and its tint/alpha in BvkVertex.color. Vertices come from one persistent
 * ring that is reset at the start of every frame: no allocation per frame.
 *
 * The clip is the scissor state from rhiSetClip/rhiResetClip, clamped to the
 * output resolution and handed to bvk_draw_batch for each batch (NULL when it
 * covers the whole screen). Empty quads and quads entirely outside the clip
 * are culled: they count as drawn (the command was processed, the backend
 * decided not to paint), never as dropped.
 *
 * rhi_draw() is the public entry point. Like the RSX backend it treats the
 * clip as per draw call (the clip starts full every call), truncates a stream
 * longer than RHI_MAX_COMMANDS instead of wrapping it, and returns the number
 * of commands accepted. bvk_stream_submit() is the same translation without
 * the per-call clip reset, which the host tests use to audit batching.
 *
 * The UI command generators (rhi_ui_fill/blend/text) live in src/ui.c, shared
 * with the RSX build; text is expanded into blend quads, so this backend needs
 * no font atlas.
 *
 * Statistics follow RhiStats: submitted counts every command; drawn counts
 * every command the stream processed (including culled quads and clip state
 * changes); dropped is capacity only, i.e. the ring running out of vertices or
 * the RHI_MAX_COMMANDS truncation in rhi_draw. So drawn + dropped == submitted.
 *
 * Arena protocol (decided with the device lane): the device reserves the HEAD
 * of the host arena with its documented BVK_DEVICE_ARENA_BYTES constant, and
 * bvk_init slices the tail for the stream:
 *   bvk_stream_init(w, h, (char *)arena + BVK_DEVICE_ARENA_BYTES,
 *                   size - BVK_DEVICE_ARENA_BYTES);
 * The stream never invents its own split of the arena.
 */

#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "../../bindings/rhi.h"

#include "device.h"   /* BvkVertex and bvk_draw_batch: one definition, UI B's */

/* u/v need the full 32-bit 16.16 range, so the record is 20 bytes. Guard the
 * layout here so a silent change on the device side fails the build. */
typedef char bvk_vertex_is_20_bytes[(sizeof(BvkVertex) == 20) ? 1 : -1];

#define BVK_VERT_CAPACITY (RHI_MAX_COMMANDS * 6)

typedef struct {
    int width, height;

    BvkVertex *verts;
    int vertCount, vertCapacity;

    int32_t submitted, drawn, dropped;

    int clipX, clipY, clipW, clipH;

    uint32_t batchKind;
    int batchSlot;
    int batchAlpha;
    int batchClip[4];
    int batchHasClip;
    int batchStart;
    int batchLen;
    int batches;
} BvkStream;

static BvkStream g_stream;
static int g_streamReady;

/* Test hook: the host suite captures translated vertices without a GPU.
 * NULL restores the real bvk_draw_batch; the game never calls this. */
typedef int (*BvkBatchSink)(uint32_t kind, int slot, const int scissor[4],
                            const BvkVertex *verts, int vertCount);
static BvkBatchSink g_batchSink;

static int clip_is_full(const BvkStream *s) {
    return s->clipX == 0 && s->clipY == 0 &&
           s->clipW == s->width && s->clipH == s->height;
}

static void flush_batch(void) {
    if (g_stream.batchLen <= 0)
        return;
    g_batchSink(g_stream.batchKind, g_stream.batchSlot,
                g_stream.batchHasClip ? g_stream.batchClip : NULL,
                g_stream.verts + g_stream.batchStart, g_stream.batchLen);
    g_stream.batches++;
    g_stream.batchLen = 0;
}

static void prepare_batch(uint32_t kind, int slot, int alpha) {
    const int clip[4] = { g_stream.clipX, g_stream.clipY,
                          g_stream.clipW, g_stream.clipH };
    if (g_stream.batchLen > 0 &&
        (g_stream.batchKind != kind || g_stream.batchSlot != slot ||
         g_stream.batchAlpha != alpha ||
         memcmp(g_stream.batchClip, clip, sizeof(clip)) != 0)) {
        flush_batch();
    }
    if (g_stream.batchLen == 0) {
        g_stream.batchKind = kind;
        g_stream.batchSlot = slot;
        g_stream.batchAlpha = alpha;
        memcpy(g_stream.batchClip, clip, sizeof(clip));
        g_stream.batchHasClip = !clip_is_full(&g_stream);
        g_stream.batchStart = g_stream.vertCount;
    }
}

static void push_vertex(int32_t x, int32_t y, int32_t u, int32_t v,
                        uint32_t color) {
    BvkVertex *out = &g_stream.verts[g_stream.vertCount++];
    out->x = x;
    out->y = y;
    out->u = u;
    out->v = v;
    out->color = color;
}

static void emit_quad(const RhiCmd *c, uint32_t kind, int slot,
                      uint32_t color) {
    int32_t x0, y0, x1, y1;
    int32_t u0, v0, u1, v1;

    if (c->w <= 0 || c->h <= 0) {
        /* Culled, not dropped: the command was processed and the backend
         * chose not to paint it, matching the RSX/null accounting. */
        g_stream.drawn++;
        return;
    }
    x0 = c->x;
    y0 = c->y;
    x1 = c->x + c->w;
    y1 = c->y + c->h;

    /* Fully outside the scissor (or an empty one): nothing to draw. */
    if (g_stream.clipW <= 0 || g_stream.clipH <= 0 ||
        x1 <= g_stream.clipX || x0 >= g_stream.clipX + g_stream.clipW ||
        y1 <= g_stream.clipY || y0 >= g_stream.clipY + g_stream.clipH) {
        g_stream.drawn++;
        return;
    }
    if (g_stream.vertCount + 6 > g_stream.vertCapacity) {
        g_stream.dropped++;
        return;
    }

    prepare_batch(kind, slot, (int)(color >> 24));

    if (kind == RHI_CMD_FILL_RECT || kind == RHI_CMD_BLEND_RECT) {
        u0 = v0 = u1 = v1 = 0; /* solid: UV is unused */
    } else {
        u0 = c->u0;
        v0 = c->v0;
        u1 = c->u1;
        v1 = c->v1;
    }

    /* Two triangles, counter-clockwise in a y-down space, matching
     * (top-left, top-right, bottom-right) + (top-left, bottom-right,
     * bottom-left). */
    push_vertex(x0, y0, u0, v0, color);
    push_vertex(x1, y0, u1, v0, color);
    push_vertex(x1, y1, u1, v1, color);
    push_vertex(x0, y0, u0, v0, color);
    push_vertex(x1, y1, u1, v1, color);
    push_vertex(x0, y1, u0, v1, color);

    g_stream.batchLen += 6;
    g_stream.drawn++;
}

int bvk_stream_init(int width, int height, void *arena, size_t arena_size) {
    uintptr_t base;
    int capacity;

    if (width <= 0 || height <= 0 || arena == NULL)
        return 0;
    memset(&g_stream, 0, sizeof(g_stream));
    g_batchSink = bvk_draw_batch;

    base = (uintptr_t)arena;
    base = (base + 15u) & ~(uintptr_t)15u;
    arena_size -= (size_t)(base - (uintptr_t)arena);
    capacity = (int)(arena_size / sizeof(BvkVertex));
    if (capacity > BVK_VERT_CAPACITY)
        capacity = BVK_VERT_CAPACITY;
    if (capacity < 6)
        return 0;

    g_stream.width = width;
    g_stream.height = height;
    g_stream.verts = (BvkVertex *)base;
    g_stream.vertCapacity = capacity;
    g_stream.clipW = width;
    g_stream.clipH = height;
    g_streamReady = 1;
    return 1;
}

void bvk_stream_begin_frame(void) {
    if (!g_streamReady)
        return;
    g_stream.vertCount = 0;
    g_stream.batchLen = 0;
    g_stream.batchStart = 0;
    g_stream.batches = 0;
    g_stream.submitted = 0;
    g_stream.drawn = 0;
    g_stream.dropped = 0;
    g_stream.clipX = 0;
    g_stream.clipY = 0;
    g_stream.clipW = g_stream.width;
    g_stream.clipH = g_stream.height;
}

int bvk_stream_submit(const RhiCmd *cmds, int count) {
    int i;

    if (!g_streamReady || cmds == NULL || count <= 0)
        return 0;

    for (i = 0; i < count; i++) {
        const RhiCmd *c = &cmds[i];
        uint32_t kind = c->kind & RHI_CMD_KIND_MASK;
        uint32_t slot_code = (c->kind & RHI_CMD_TEXTURE_SLOT_MASK) >>
                             RHI_CMD_TEXTURE_SLOT_SHIFT;
        /* Same default as the RSX backend: an unencoded slot means the scene
         * atlas (0), except for the UI kind, whose separate atlas is slot 1. */
        int slot = slot_code ? (int)slot_code - 1 :
                   (kind == RHI_CMD_TEXTURED_QUAD_UI ? 1 : 0);

        g_stream.submitted++;
        switch (kind) {
        case RHI_CMD_FILL_RECT:
            emit_quad(c, kind, slot,
                      0xFF000000u | (c->color & 0x00FFFFFFu));
            break;
        case RHI_CMD_TEXTURED_QUAD:
            /* Alpha comes from the texel; the byte stays opaque in the tint. */
            emit_quad(c, kind, slot,
                      0xFF000000u | (c->color & 0x00FFFFFFu));
            break;
        case RHI_CMD_BLEND_RECT:
        case RHI_CMD_TEXTURED_QUAD_UI:
        case RHI_CMD_TEXTURED_QUAD_ALPHA:
            /* Constant command alpha is part of the batch key. */
            emit_quad(c, kind, slot, c->color);
            break;
        case RHI_CMD_SET_CLIP: {
            int x = c->x, y = c->y, w = c->w, h = c->h;
            if (x < 0) { w += x; x = 0; }
            if (y < 0) { h += y; y = 0; }
            if (x + w > g_stream.width) w = g_stream.width - x;
            if (y + h > g_stream.height) h = g_stream.height - y;
            if (w < 0) w = 0;
            if (h < 0) h = 0;
            g_stream.clipX = x;
            g_stream.clipY = y;
            g_stream.clipW = w;
            g_stream.clipH = h;
            g_stream.drawn++;
            break;
        }
        case RHI_CMD_RESET_CLIP:
            g_stream.clipX = 0;
            g_stream.clipY = 0;
            g_stream.clipW = g_stream.width;
            g_stream.clipH = g_stream.height;
            g_stream.drawn++;
            break;
        default:
            /* Unknown kind: the contract says the stream never carries one.
             * It is processed and ignored (drawn), never painted; dropped is
             * reserved for capacity, like the RSX and null backends. */
            g_stream.drawn++;
            break;
        }
    }
    flush_batch();
    return g_stream.batches;
}

int rhi_draw(const RhiCmd *cmds, int count) {
    int accepted;

    if (!g_streamReady || cmds == NULL || count <= 0)
        return 0;

    /* The clip is per draw call, exactly like the RSX backend: a scissor left
     * by one call never leaks into the next one. */
    g_stream.clipX = 0;
    g_stream.clipY = 0;
    g_stream.clipW = g_stream.width;
    g_stream.clipH = g_stream.height;

    /* Per docs/RHI_CONTRACT.md section 5, excess commands are dropped and
     * counted, never wrapped; the return value is what was accepted. */
    if (count > RHI_MAX_COMMANDS) {
        g_stream.submitted += count - RHI_MAX_COMMANDS;
        g_stream.dropped += count - RHI_MAX_COMMANDS;
        count = RHI_MAX_COMMANDS;
    }
    accepted = count;
    bvk_stream_submit(cmds, count);
    return accepted;
}

void bvk_stream_set_sink(void *sink) {
    g_batchSink = sink ? (BvkBatchSink)sink : bvk_draw_batch;
}

void bvk_stream_counts(int32_t *submitted, int32_t *drawn, int32_t *dropped) {
    if (submitted) *submitted = g_stream.submitted;
    if (drawn) *drawn = g_stream.drawn;
    if (dropped) *dropped = g_stream.dropped;
}
