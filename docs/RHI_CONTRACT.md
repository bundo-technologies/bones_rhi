# bones_rhi contract

Normative description of the renderer interface. The PS3 port of Stardew
Valley is the reference consumer; every backend must reproduce this behaviour
so the game looks the same everywhere.

## 1. Resources (fixed, all backends)

| Resource | Value |
| --- | --- |
| Commands per frame | 8192 |
| Texture slots | 15 (0..14) |
| Slot encoding | `kind or ((slot + 1) shl 8)`; slot 15 aliases slot 0 |
| Scene slot | 0 (default when a command carries no slot) |
| UI slot | 1 (reserved for the UI texture the RSX backend keeps separate) |
| Framebuffers | 2 (PS3: 1280x720x4 each) |
| Host arena (PS3) | 16 MiB (command buffer 1 MiB + vertex streams) |
| Presentation | 60 Hz default, 30 Hz accepted |

The command struct is 40 bytes and the stats struct is five int32 (20 bytes);
both are little/big-endian neutral (int32/uint32 only) and are checked by the
backends at compile time:

```nim
type RhiCmd = object
  kind: uint32
  x, y, w, h: int32
  u0, v0, u1, v1: int32
  color: uint32
```

## 2. Command kinds

| Kind | Value | Blend | Notes |
| --- | ---: | --- | --- |
| `rhiFillRect` | 1 | off | `color` is 0x00RRGGBB; alpha ignored |
| `rhiTexturedQuad` | 2 | src-alpha | `color` is a multiplicative RGB tint |
| `rhiBlendRect` | 3 | constant alpha | `color` is 0xAARRGGBB |
| `rhiTexturedQuadUi` | 4 | constant alpha + per-texel cutout | discards texels with alpha < 0.5 |
| `rhiTexturedQuadAlpha` | 5 | same as UI, scene atlas | |
| `rhiSetClip` | 6 | state | x,y,w,h = scissor in pixels |
| `rhiResetClip` | 7 | state | |

Ordering is paint order: no depth buffer, no sorting. Backends may batch only
contiguous runs with identical kind, slot, clip and alpha.

## 3. Sampling and coordinates

- Integer pixel coordinates, top-left origin, y grows down.
- Texture format is A8R8G8B8 linear, no mipmaps, nearest filtering, clamp.
- UV are fixed point 1/65536 and address texel centres
  (`(2i + 1) * size / (2 * width)`).
- Texture pitch is `width * 4`; backends must reject or pad widths whose pitch
  is not 64-byte aligned (the PS3 RSX requirement).
- No depth test, no MSAA, no post-processing.

## 4. Text

Text is expanded into solid quads by the backend; the command stream carries
only geometry.

- PS3 today: baked 1-bit font, 15x14 cell, integer scale, per-glyph advance.
- Planned: extracted SpriteFont atlas and metrics, shared across backends.

`uiTextWidth` / `uiTextHeight` must match what `uiText` emits.

## 5. Frame protocol

```
rhiInit(w, h, arena, size)
rhiAddFramebuffer(id, w, h)      # once per buffer
rhiFlip(lastBuffer)              # initial flip before the game loop
loop:
  rhiBeginFrame()
  rhiBindFramebuffer(current)
  n = rhiDraw(cmds, count)
  rhiClear(rgb)
  rhiPresent(current)
rhiShutdown()
```

- `rhiPresent` waits for the scheduled vblank and the flip status.
- 30 Hz presents every second vblank; the simulation stays at 60 Hz.
- `rhiDraw` returns the number of commands accepted; excess commands are
  dropped (the stream is truncated, never wrapped).

## 6. Diagnostics

- `rhiStats()` reports submitted/drawn/dropped commands, texture count and
  arena bytes.
- `rhiLastError()` reports the last failure (`reInit`, `reFramebuffer`,
  `rePresent`, `reTexture`, `reOverflow`).
- Dropping commands must be observable through `dropped`/`reOverflow` even
  though rendering continues.

## 7. Backend-specific concerns

These stay behind the interface:

- GCM/RSX setup, FIFO management (including the manual wrap/label rewind),
  cache coherence (`dcbst`/`eieio`/`isync`), RSX memory alignment.
- Flip/vblank scheduling and depth surface creation.
- The separate UI texture behind slot 1.

Backends may diverge only where the platform cannot match the PS3 exactly
(sRGB blending, real vsync, NPOT/pitch freedom), and the divergence must be
documented next to the backend.
