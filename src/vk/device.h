/* src/vk/device.h — owned by UI B */
#pragma once
#include <stdint.h>
#include <stddef.h>

typedef struct {
    int32_t  x, y;      /* posição em pixels, origem topo-esquerda */
    int32_t  u, v;      /* UV em ponto fixo 16.16 (RHI_UV_SCALE = 65536) */
    uint32_t color;     /* tint 0xAARRGGBB */
} BvkVertex;

/* 5 campos de 4 bytes: 20 bytes, sem padding (u/v são 16.16 e precisam dos
 * 32 bits). O comentário antigo dizia 16; este assert é o contrato. */
_Static_assert(sizeof(BvkVertex) == 20, "BvkVertex must stay 20 bytes");

/* Divisão da arena combinada com a lane do stream: o device fica com a
 * cabeça (bookkeeping) e o stream com a cauda (anel de vértices). */
#define BVK_DEVICE_ARENA_BYTES (4u * 1024u * 1024u)

/* Ciclo de vida. arena/size vêm do rhiInit; nada de malloc por recurso. */
int  bvk_init(int width, int height, void *arena, size_t arena_size);
void bvk_shutdown(void);

/* Slots 0..14, RGBA8 (A8R8G8B8 linear), sem mip, clamp, nearest.
 * pitch = width*4. Largura/altura <= 4096. */
int  bvk_texture_slot_set(int slot, int width, int height, const void *rgba);
void bvk_texture_slot_clear(int slot);

/* Um frame. clearRgb é 0x00RRGGBB. */
int  bvk_begin_frame(uint32_t clearRgb);

/* Lote já traduzido: kind do bones_rhi (1..5), slot, scissor opcional
 * (NULL = sem clip), vértices em ordem de triângulo (sem índice). */
int  bvk_draw_batch(uint32_t kind, int slot, const int scissor[4],
                    const BvkVertex *verts, int vertCount);

int  bvk_end_frame(int framebufferId);

/* Fase 1 (headless): lê o framebuffer para dst (RGBA8). */
int  bvk_read_pixels(void *dst, int *outWidth, int *outHeight);

int  bvk_ready(void);
