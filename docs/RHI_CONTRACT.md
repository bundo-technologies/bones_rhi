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

The reference consumer's slot-assignment policy (measured residency, overlay
pool, 4096 px ceiling) is normative in §8.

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
- Texture upload is one 0xAARRGGBB word per texel (`argb`); the backend picks
  its texture format from the host endianness. On the big-endian PS3 the word
  is A,R,G,B in memory and the backend declares A8R8G8B8; on a little-endian
  host it is B,G,R,A and the Vulkan backend declares B8G8R8A8_UNORM.
- UV are fixed point 1/65536 and address texel centres
  (`(2i + 1) * size / (2 * width)`).
- Texture pitch is `width * 4`; backends must reject or pad widths whose pitch
  is not 64-byte aligned (the PS3 RSX requirement).
- No depth test, no MSAA, no post-processing.

## 4. Text

Text is geometry; the command stream never carries strings. Two paths share it:

- Backend text: `uiText` expands the baked 1-bit font into solid quads (15x14
  cell, integer scale, per-glyph advance). `uiTextWidth` / `uiTextHeight` must
  match what `uiText` emits.
- SpriteFont layout: `rhiTextFont` (src/text.nim) lays out an `RhiFont` the
  caller supplies: atlas slot and size, the font block's vertical offset in
  the atlas, line height, ascent, and per glyph a source rect (relative to the
  block), pen offsets, kerning (reserved) and xAdvance. It emits one
  `rhiTexturedQuadAlpha` per glyph with texel-centre UVs, advances the pen by
  xAdvance, and starts a new line at the same column on '\n'. Glyphs missing
  from the font are skipped without advancing; pair kerning is not applied yet.

bones_rhi stays free of IO and JSON: parsing SpriteFont data into `RhiFont`
is the caller's job.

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
- `dropped` counts capacity rejections only (the `rhiDraw` truncation above and
  a backend vertex ring running out). Commands culled by geometry or by the
  clip were processed, so they count as `drawn`, never as `dropped`.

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

## 8. Texture-slot policy (reference consumer)

Normative for how the Stardew Valley PS3 port assigns atlases to the 15 slots.
Backends only need §1–§7; this section exists so the next implementer does not
discover the ceiling while adding a feature.

Measurements below are from the 2026-12-14 staging
(`build/ps3/run/assets/textures`, `SDVTEX1` header, `w*h*4`) and the port's
`render/slots.nim`, `render/scene.nim`, `src/ps3_main.nim`,
`platform/ps3/main.c`, plus this document's own constants.

### 8.1 Slots are the limit, not VRAM

Framebuffers (`MAX_BUFFERS = 2`, RGBA8, plus Z16 at
`bones_rhi/src/rsx/core.c:660-661,759`):

| Mode | Bytes | MiB |
| --- | ---: | ---: |
| 1080p | `2*1920*1080*4 + 1920*1080*2` = 20,736,000 | **19.78** |
| 720p | `2*1280*720*4 + 1280*720*2` = 9,216,000 | **8.79** |

Worst world scene (Town, 17.42 MiB resident, plus a 0.09 MiB shop portrait) in
1080p:

```
19.78 (framebuffers) + 17.42 (Town) + 0.09 (portrait) = 37.29 MiB
```

That is **14.6 % of the 256 MB of RSX GDDR3**. The 16 MiB host arena is command
buffer (1 MiB) plus vertex streams, not atlas storage: atlases go straight from
the caller's RGBA to RSX memory. The heap copies are transient (released after
upload). **VRAM and the arena are not the expansion limit; the 15 slots and the
4096 px per-axis ceiling are.**

### 8.2 Measured residency per screen

Slots bound simultaneously, current save (seasonal sheets have equal
dimensions in all four seasons):

| Screen | Slots | Total |
| --- | --- | ---: |
| Splash | 14 | 0.21 MiB |
| Title | 9, 11, 12, 13 | 10.23 MiB |
| Farm | 0–11 | 13.42 MiB |
| FarmHouse | 0,1,2,3,4,6,7,8,9,10,11 | 15.97 MiB |
| Bus Stop | 0,1,2,3,4,7,8,9,11 | 16.08 MiB |
| SeedShop | 0,1,2,3,8,9,11 | 11.71 MiB |
| SeedShop + shop | + portrait on 13 | 11.80 MiB |
| Town | 0,1,2,3,4,5,6,7,8,9,11 | 17.42 MiB |

Largest single atlases: Cursors 6.23 MiB, Furniture 2.91, NPC 2.50, seasonal
Town sheet 2.25, Town interior 2.12, Clouds 1.96, outdoors 1.93.

### 8.3 Rules

- **R1 — Map sheets use an explicit table, not `mapSlotStart + i`.**
  Each sheet of a map gets its slot from a per-location table. Contiguity was
  a convenience, never a requirement: `drawTileLayer` already indexes
  `view.mapSlots[tile.sheet]`. This is what lets an 8-sheet festival map keep
  slots 7 (NPC) and 8 (item icons).
- **R2 — Slots 12/13/14 are an overlay pool outside title and splash.**
  Exactly one owner per slot at a time: title clouds/buttons, splash logo,
  shop portrait, fishing bobbers, festival extras. Leaving a screen clears
  its overlay entries; a slot must never inherit stale art.
- **R3 — No texture above 4096 px on either axis** (`RHI_TEXTURE_MAX_DIM`,
  `bindings/rhi.h:42`). The NPC sheet (`Characters_NPCs_atlas`, 256x2560) was
  already split for this reason (`render/texture.nim:26-28`); new categories
  get their own atlas or a split, never a taller shared sheet.
- **R4 — Slot 7 is the world-role slot**, chosen by location context:
  furniture (farm indoor), buildings (farm outdoor), NPC (non-farm outdoor),
  monsters (mine). No scene needs two roles at once.
- **R5 — Release a slot with `rhiClearTextureSlot` when its atlas is done.**
  `rhi_set_texture_slot` keeps per-slot capacity, so an unbound slot holds its
  largest-ever texture until overwritten (`core.c:1356-1390`).

### 8.4 Assignment per expansion

| Spec | New atlases | Slot(s) under this policy | Cost | Overlay free after |
| --- | --- | --- | --- | --- |
| Fishing | `TileSheets/bobbers` | 13 | ~0.08 MB [E] | 12, 14 |
| Locations | `Mines/mine`, `DesertTiles`, `DesertTiles_Extended`, `monsterGraveTiles` (x4) | map sheets 1..5 (FarmCave 1-2, Forest 1-5, Backwoods 1-5, Desert 1-3); NPC stays 7 | ~4.6 MB transient for Forest/Backwoods, ~0.3 MB Desert/FarmCave | 12, 13, 14 |
| Mines (MVP) | `Mines/mine` (one per floor) | 1 | ~0.3 MB | 12, 13, 14 |
| Mines (monsters, phase 2) | monster atlas (~17 textures) | 7 | 2-4 MB [E] until measured | 12, 13, 14 |
| Animals | packed `Animals/*` + `Maps/coopTiles` | animals 7, coopTiles 1-2 (interior has no NPC/furniture) | measure in assetdump | 12, 13, 14 |
| Festivals (winter25) | `Maps/Festivals`, `Maps/characterSheet` + 6 existing seasonal sheets | map sheets 1,2,3,4,5,6,12,14; NPC 7; objects 8; cursors 9; font 11; player 0 | ~7 MB existing + 2 new sheets | 10, 13 |

All five fit. The tightest is Festivals: 13 of 15 slots, two free. The
festival's `Maps/Town-Christmas` has 8 tile sheets, which is why R1 and R2 are
both needed there; the earlier proposal (NPC on 13, no item icons) also fits
but costs the HUD. Under the recommended table the HUD works and slot 13 stays
free for a festival portrait or shop.

### 8.5 Exclusivity

| Slot | Owners (one at a time) |
| --- | --- |
| 1 | crop (farm-like) / first map sheet (non-farm) |
| 7 | furniture / buildings / NPC / monsters |
| 12 | title clouds / overlay pool |
| 13 | title buttons / overlay pool (shop portrait, bobbers) |
| 14 | splash logo / overlay pool |

Title and splash never draw together with the world, so 12/13/14 are genuinely
free in every world scene.

### 8.6 Pending device measurement

- Vertex-stream use in the 16 MiB arena at the 8192-command ceiling.
- RSX driver memory overhead (the 64-byte pitch rule is already in §3).
- Heap peak with the real save plus every loaded map on the PS3 toolchain.
- Whether the deployed mode is 1080p (only then do the 19.78 MiB apply).
