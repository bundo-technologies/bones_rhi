#ifndef RHI_RSX_INTERNAL_H
#define RHI_RSX_INTERNAL_H

#include <stdint.h>

#include "../../bindings/rhi.h"

/* RSX backend internals. The public contract lives in bindings/rhi.h; this
 * header only adds what the PS3 implementation needs. */

#define RHI_RSX_MAX_FRAMEBUFFERS 2

/* Command buffer reserved inside the caller's host arena. */
#define RHI_RSX_CB_SIZE 0x100000u

/* Display buffer owned by the backend. */
typedef struct rhi_fb {
  int width;
  int height;
  int id;
  uint32_t *ptr;
  uint32_t offset;
} rhi_fb;

/* Compile-time ABI guards. */
typedef char rhi_cmd_size_must_be_40[(sizeof(RhiCmd) == 40) ? 1 : -1];
typedef char rhi_stats_size_must_be_20[(sizeof(RhiStats) == 20) ? 1 : -1];

#endif /* RHI_RSX_INTERNAL_H */
