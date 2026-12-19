## Command-stream translation for the Vulkan 2D backend: RhiCmd -> BvkVertex.
##
## Nim port of src/vk/stream.c. Contract (docs/RHI_CONTRACT.md §2): quads may
## only be batched in contiguous runs with identical kind, texture slot, clip
## and alpha. Each quad becomes two triangles (six vertices) with integer
## positions, the command's 16.16 UVs and its tint/alpha in BvkVertex.color.
## Vertices come from one persistent ring in the caller's arena that is reset
## every frame: no allocation per frame.
##
## The C symbol names are preserved with {.exportc.}, so bindings/rhi.h
## consumers (rhi_vulkan.nim, the image tests) keep calling the same ABI.

import rhi_types
import rhi_vk_types

type
  BvkBatchSink* = proc(kind: uint32, slot: cint, scissor: ptr cint,
                      verts: ptr BvkVertex, vertCount: cint): cint
    {.cdecl.}

  BvkStream = object
    width, height: int
    verts: ptr BvkVertex
    vertCount, vertCapacity: int
    submitted, drawn, dropped: int32
    clipX, clipY, clipW, clipH: int
    batchKind: uint32
    batchSlot: int
    batchAlpha: int
    batchClip: array[4, cint]
    batchHasClip: bool
    batchStart: int
    batchLen: int
    batches: int

proc bvkDrawBatch(kind: uint32, slot: cint, scissor: ptr cint,
                  verts: ptr BvkVertex, vertCount: cint): cint
  {.importc: "bvk_draw_batch", cdecl.}

var
  gStream: BvkStream
  gReady: bool
  gSink: BvkBatchSink

proc clipIsFull(s: BvkStream): bool =
  s.clipX == 0 and s.clipY == 0 and s.clipW == s.width and s.clipH == s.height

proc flushBatch() =
  if gStream.batchLen <= 0:
    return
  let verts = cast[ptr UncheckedArray[BvkVertex]](gStream.verts)
  discard gSink(gStream.batchKind, cint(gStream.batchSlot),
                (if gStream.batchHasClip: addr gStream.batchClip[0] else: nil),
                addr verts[gStream.batchStart], cint(gStream.batchLen))
  inc gStream.batches
  gStream.batchLen = 0

proc prepareBatch(kind: uint32, slot, alpha: int) =
  let clip = [cint(gStream.clipX), cint(gStream.clipY),
              cint(gStream.clipW), cint(gStream.clipH)]
  if gStream.batchLen > 0 and
     (gStream.batchKind != kind or gStream.batchSlot != slot or
      gStream.batchAlpha != alpha or gStream.batchClip != clip):
    flushBatch()
  if gStream.batchLen == 0:
    gStream.batchKind = kind
    gStream.batchSlot = slot
    gStream.batchAlpha = alpha
    gStream.batchClip = clip
    gStream.batchHasClip = not clipIsFull(gStream)
    gStream.batchStart = gStream.vertCount

proc pushVertex(x, y, u, v: int32, color: uint32) =
  let verts = cast[ptr UncheckedArray[BvkVertex]](gStream.verts)
  let dst = addr verts[gStream.vertCount]
  inc gStream.vertCount
  dst.x = x
  dst.y = y
  dst.u = u
  dst.v = v
  dst.color = color

proc emitQuad(c: RhiCmd, kind: uint32, slot: int, color: uint32) =
  if c.w <= 0 or c.h <= 0:
    # Culled, not dropped: processed but not painted.
    inc gStream.drawn
    return
  let x0 = c.x
  let y0 = c.y
  let x1 = c.x +% c.w
  let y1 = c.y +% c.h

  if gStream.clipW <= 0 or gStream.clipH <= 0 or
     x1 <= gStream.clipX or x0 >= gStream.clipX +% gStream.clipW or
     y1 <= gStream.clipY or y0 >= gStream.clipY +% gStream.clipH:
    inc gStream.drawn
    return
  if gStream.vertCount + 6 > gStream.vertCapacity:
    inc gStream.dropped
    return

  prepareBatch(kind, slot, int(color shr 24))

  var u0, v0, u1, v1: int32
  if kind == BvkKindFillRect or kind == BvkKindBlendRect:
    u0 = 0; v0 = 0; u1 = 0; v1 = 0 # solid: UV unused
  else:
    u0 = c.u0; v0 = c.v0; u1 = c.u1; v1 = c.v1

  # Two triangles, counter-clockwise in a y-down space.
  pushVertex(x0, y0, u0, v0, color)
  pushVertex(x1, y0, u1, v0, color)
  pushVertex(x1, y1, u1, v1, color)
  pushVertex(x0, y0, u0, v0, color)
  pushVertex(x1, y1, u1, v1, color)
  pushVertex(x0, y1, u0, v1, color)

  gStream.batchLen += 6
  inc gStream.drawn

proc bvkStreamInit*(width, height: cint, arena: pointer,
                    arenaSize: csize_t): cint
  {.exportc: "bvk_stream_init", cdecl.} =
  if width <= 0 or height <= 0 or arena == nil:
    return 0
  gStream = BvkStream()
  gSink = bvkDrawBatch

  var base = cast[uint](arena)
  base = (base + 15) and not 15'u
  let skipped = base - cast[uint](arena)
  # Unsigned subtraction on purpose: matches the C stream.c exactly, including
  # the degenerate case where the arena is smaller than the alignment skip.
  let remaining = uint(arenaSize) - skipped
  var capacity = int(remaining div uint(sizeof(BvkVertex)))
  if capacity > BvkVertCapacity:
    capacity = BvkVertCapacity
  if capacity < 6:
    return 0

  gStream.width = int(width)
  gStream.height = int(height)
  gStream.verts = cast[ptr BvkVertex](base)
  gStream.vertCapacity = capacity
  gStream.clipW = int(width)
  gStream.clipH = int(height)
  gReady = true
  1

proc bvkStreamBeginFrame*() {.exportc: "bvk_stream_begin_frame", cdecl.} =
  if not gReady:
    return
  gStream.vertCount = 0
  gStream.batchLen = 0
  gStream.batchStart = 0
  gStream.batches = 0
  gStream.submitted = 0
  gStream.drawn = 0
  gStream.dropped = 0
  gStream.clipX = 0
  gStream.clipY = 0
  gStream.clipW = gStream.width
  gStream.clipH = gStream.height

proc bvkStreamSubmit*(cmds: ptr RhiCmd, count: cint): cint
  {.exportc: "bvk_stream_submit", cdecl.} =
  if not gReady or cmds == nil or count <= 0:
    return 0
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  for i in 0 ..< int(count):
    let c = table[i]
    let kind = c.kind and 0xFF'u32
    let slotCode = (c.kind shr 8) and 0x0F'u32
    # Unencoded slot means the scene atlas (0), except for the UI kind.
    let slot = if slotCode != 0: int(slotCode) - 1
               elif kind == BvkKindTexturedQuadUi: 1
               else: 0
    inc gStream.submitted
    case kind
    of BvkKindFillRect, BvkKindTexturedQuad:
      # Fill ignores alpha; a textured quad takes alpha from the texel.
      emitQuad(c, kind, slot, 0xFF000000'u32 or (c.color and 0x00FFFFFF'u32))
    of BvkKindBlendRect, BvkKindTexturedQuadUi, BvkKindTexturedQuadAlpha:
      # Constant command alpha is part of the batch key.
      emitQuad(c, kind, slot, c.color)
    of BvkKindSetClip:
      var x = c.x
      var y = c.y
      var w = c.w
      var h = c.h
      if x < 0:
        w = w +% x
        x = 0
      if y < 0:
        h = h +% y
        y = 0
      if x +% w > int32(gStream.width):
        w = int32(gStream.width) -% x
      if y +% h > int32(gStream.height):
        h = int32(gStream.height) -% y
      if w < 0: w = 0
      if h < 0: h = 0
      gStream.clipX = int(x)
      gStream.clipY = int(y)
      gStream.clipW = int(w)
      gStream.clipH = int(h)
      inc gStream.drawn
    of BvkKindResetClip:
      gStream.clipX = 0
      gStream.clipY = 0
      gStream.clipW = gStream.width
      gStream.clipH = gStream.height
      inc gStream.drawn
    else:
      # Unknown kind: processed and ignored, never painted.
      inc gStream.drawn
  flushBatch()
  cint(gStream.batches)

proc bvkRhiDraw(cmds: ptr RhiCmd, count: cint): cint
  {.exportc: "rhi_draw", cdecl.} =
  if not gReady or cmds == nil or count <= 0:
    return 0
  # The clip is per draw call: a scissor never leaks into the next call.
  gStream.clipX = 0
  gStream.clipY = 0
  gStream.clipW = gStream.width
  gStream.clipH = gStream.height

  var effective = count
  # Excess commands are dropped and counted, never wrapped.
  if effective > cint(BvkMaxCommands):
    let excess = int32(effective) - int32(BvkMaxCommands)
    gStream.submitted += excess
    gStream.dropped += excess
    effective = cint(BvkMaxCommands)
  discard bvkStreamSubmit(cmds, effective)
  effective

proc bvkStreamSetSink*(sink: pointer)
  {.exportc: "bvk_stream_set_sink", cdecl.} =
  ## Test hook: NULL restores the real bvk_draw_batch. The game never calls it.
  gSink = if sink == nil: bvkDrawBatch else: cast[BvkBatchSink](sink)

proc bvkStreamCounts*(submitted, drawn, dropped: ptr int32)
  {.exportc: "bvk_stream_counts", cdecl.} =
  if submitted != nil: submitted[] = gStream.submitted
  if drawn != nil: drawn[] = gStream.drawn
  if dropped != nil: dropped[] = gStream.dropped
