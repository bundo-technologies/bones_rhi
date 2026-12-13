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

/* FIFO rewind diagnostics (core.c). The counters are cheap to read and are
 * NOT part of RhiStats (whose 5 x int32 layout is ABI). rhi_log_line, declared
 * weak by the backend, lets the game route rewind lines into its boot log. */
typedef struct rhi_rsx_rewind_debug {
  uint32_t laps;           /* completed rewinds */
  uint32_t timeouts;       /* waits that exceeded the 100 ms timeout */
  uint32_t aborted_frames; /* begin_frame calls that returned 0 on timeout */
  uint32_t last_lap_start; /* legacy: same value as last_begin_off */
  uint32_t last_get;
  uint32_t last_put;
  uint32_t last_label;      /* backend label written with the head */
  uint32_t last_label_seen; /* observed label; best effort, NOT a success test */
  uint32_t last_wait_us;    /* time spent in the waits of that lap */
  uint32_t flip_timeouts;   /* wait_flip() waits past the timeout */
  uint32_t last_flip_status; /* gcmGetFlipStatus() at the last timeout */
  uint32_t last_flip_wait_us; /* how long that wait ran */
  uint32_t last_tail;       /* IO offset of the JUMP the rewind wrote */
  uint32_t last_begin_off;  /* IO offset of the jump target */
} RhiRsxRewindDebug;

void rhi_rsx_debug(RhiRsxRewindDebug *out);
uint32_t rhi_rsx_rewind_laps(void);
uint32_t rhi_rsx_rewind_timeouts(void);

/* Compile-time ABI guards. */
typedef char rhi_cmd_size_must_be_40[(sizeof(RhiCmd) == 40) ? 1 : -1];
typedef char rhi_stats_size_must_be_20[(sizeof(RhiStats) == 20) ? 1 : -1];

#endif /* RHI_RSX_INTERNAL_H */
