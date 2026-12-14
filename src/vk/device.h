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

/* Ciclo de vida. arena/size vêm do rhiInit; nada de malloc por recurso.
 * O rhi_init público divide a arena (device na cabeça, BVK_DEVICE_ARENA_BYTES;
 * stream na cauda) e inicializa o stream, e o rhi_begin_frame reseta o stream
 * a cada frame: o host não precisa (nem deve) chamar bvk_stream_*. */
int  bvk_init(int width, int height, void *arena, size_t arena_size);
void bvk_shutdown(void);

/* Janela nativa para o caminho de apresentação em desktop (X11 por enquanto).
 * `display` é o Display* do Xlib, `window` o Window (xid). Sem superfície
 * anexada o backend continua headless: o frame termina na imagem offscreen e
 * bvk_read_pixels segue funcionando. */
typedef struct {
    void          *display;
    unsigned long  window;
} BvkNativeWindow;

/* Cria superfície + swapchain (FIFO; FIFO_RELAXED quando hz = 30) e passa a
 * apresentar no rhi_present. width/height <= 0 usam o tamanho do init.
 * Retorna 1 em sucesso, 0 em falha (log em stderr, backend segue headless). */
int  bvk_attach_surface(const BvkNativeWindow *native, int width, int height);

/* Anexa uma VkSurfaceKHR JÁ CRIADA pelo host (ex.: SDL_Vulkan_CreateSurface),
 * passada como uint64 para este header não incluir vulkan.h. O backend NUNCA
 * destrói essa superfície: quem a criou é quem a destrói, depois de chamar
 * bvk_detach_surface(). Uma surface X11 criada por bvk_attach_surface é do
 * backend e é destruída por ele no detach. O VkInstance para criar a surface
 * externa vem de bvk_vk_instance(). width/height <= 0 usam o init. */
int  bvk_attach_vk_surface(uint64_t surface, int width, int height);
void bvk_detach_surface(void);

/* Debug/test only: apresenta `framebufferId` e copia a imagem apresentada da
 * swapchain para dst (bytes na mesma ordem do formato da swapchain). Serve
 * para provar que o present não aplica gamma nem troca canais. Retorna 1
 * quando a captura completou. */
int  bvk_present_capture(int framebufferId, void *dst, int *outWidth,
                         int *outHeight);

/* VkFormat da swapchain como int (-1 sem superfície), para o host interpretar
 * os bytes da captura (B8G8R8A8 vs R8G8B8A8). */
int  bvk_swapchain_format(void);

/* VkInstance atual como uint64 (0 antes do init ou após o shutdown), para o
 * host criar a superfície externa. Não é uma posse transferida. */
uint64_t bvk_vk_instance(void);

/* Extensões de instância pedidas pelo host (ex.: as que
 * SDL_Vulkan_GetInstanceExtensions retorna), ADITIVAS às que o backend já
 * habilita. Chamar ANTES de bvk_init: a instância é criada dentro dele.
 * Nomes que o loader não oferece são ignorados com log em stderr.
 * VK_KHR_surface/wayland/xlib já entram sozinhas quando disponíveis. */
int  bvk_set_instance_extensions(const char *const *names, int count);

/* Contadores do caminho de apresentação, para a ferramenta de janela e para
 * diagnosticar recriações: quantas swapchains foram criadas e quantas vezes o
 * acquire/present respondeu out-of-date ou suboptimal. Zera no attach. */
typedef struct {
    int swapchain_creates;
    int out_of_date;
    int suboptimal;
    int presents;        /* presents actually queued (skipped ones excluded) */
    int swapchain_format; /* VkFormat of the swapchain, -1 without a surface */
    int refresh_us;      /* measured display frame time, 0 until sampled */
    int pace_delay_us;   /* current 30 Hz skip delay */
} BvkSurfaceStats;

void bvk_surface_stats(BvkSurfaceStats *out);

/* Slots 0..14, sem mip, clamp, nearest. Uma palavra 0xAARRGGBB por texel
 * (argb); o backend escolhe o formato conforme a endianness: PS3 (BE) ve
 * A,R,G,B e declara A8R8G8B8, o host LE ve B,G,R,A e declara B8G8R8A8_UNORM.
 * pitch = width*4. Largura/altura <= 4096. */
int  bvk_texture_slot_set(int slot, int width, int height, const void *argb);
void bvk_texture_slot_clear(int slot);

/* Um frame. clearRgb é 0x00RRGGBB. */
int  bvk_begin_frame(uint32_t clearRgb);

/* Lote já traduzido: kind do bones_rhi (1..5), slot, scissor opcional
 * (NULL = sem clip), vértices em ordem de triângulo (sem índice). */
int  bvk_draw_batch(uint32_t kind, int slot, const int scissor[4],
                    const BvkVertex *verts, int vertCount);

int  bvk_end_frame(int framebufferId);

/* Lê o último framebuffer para dst (RGBA8). Funciona com ou sem swapchain
 * anexada: a imagem offscreen continua sendo a fonte do readback. */
int  bvk_read_pixels(void *dst, int *outWidth, int *outHeight);

int  bvk_ready(void);
