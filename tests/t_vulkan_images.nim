## Image checks for the Vulkan backend, with no GPU required for the first half.
##
## Oracle: tests/ref_raster.nim, a literal implementation of
## docs/RHI_CONTRACT.md §2-§3. The scenes below are built from plain RhiCmd
## streams, so they never depend on the game repository.
##
## Divergence policy when a Vulkan device is present: geometry must match
## EXACTLY (the set of painted pixels is identical) and colour is compared with
## a tolerance of 1 per channel, because the GPU blend rounds differently from
## the oracle's integer divide.
##
## Coverage: a fill-only sky gradient, four textured atlas quads (one tinted),
## a constant-alpha quad, a cutout quad, a scissor clipping a quad, SpriteFont
## text through rhiTextFont with a synthetic font, the shared UI layer
## generators (fill + blend + baked-font text) driven through rhi_draw, a 2x2
## texel-format probe and a partial-alpha probe.
##
## Texture words: the contract (docs/RHI_CONTRACT.md §3) says one 0xAARRGGBB
## word per texel, independent of the host. The backend hands the words to
## Vulkan untouched, so the bytes in memory depend on the host endianness:
##   big-endian (PS3):   AA RR GG BB  -> declare A8R8G8B8
##   little-endian (x86): BB GG RR AA -> declare B8G8R8A8_UNORM
## Both views name the same logical word, so a 0xFFFF0000 texel is red on
## either host. A backend that picks the wrong VkFormat swaps R and B (or A
## and R) and the texel-format probe below fails naming the corner and both
## colours. The framebuffer readback is RGBA8 bytes on every host, so the
## comparison repacks it back to 0xAARRGGBB (rgbaToArgb).
##
## Runs as `nimble testvk`. When src/vk/device.c is not in the tree yet (the UI
## lane owns it) the Vulkan half is skipped with a message; the oracle and the
## stream translation are still checked.
##
## Readback convention: bvk_read_pixels returns RGBA8 bytes (device.h), while
## the oracle stores 0xAARRGGBB words, so the comparison repacks the bytes
## before diffing. That is a byte-order conversion, not a colour change.

import std/[os, strutils]

import bones_rhi
import text
import ref_raster

import rhi_vk_stream
import rhi_ui
import rhi_2d_core
import rhi_core except Texture

const
  RepoRoot = parentDir(parentDir(currentSourcePath()))
  DeviceSrc = RepoRoot / "src" / "rhi_vk_device.nim"
  ## Checked at compile time: the Vulkan device backend is a Nim module now
  ## (it used to be src/vk/device.c).
  HasDevice = staticExec("test -f '" & DeviceSrc & "' && echo 1 || echo 0")
    .strip == "1"

type
  BvkVertex = object
    ## Mirrors the agreed C struct exactly (same field order and widths); the
    ## C side owns the typedef, this is only the Nim view for the ABI calls.
    x, y, u, v: int32
    color: uint32

  Batch = object
    kind: uint32
    slot: int
    hasClip: bool
    clip: array[4, int32]
    verts: seq[BvkVertex]

  Scene = object
    name: string
    width, height: int
    clear: uint32
    textures: seq[Texture]
    cmds: seq[RhiCmd]

static:
  # x, y, u, v, color are five 4-byte fields: 20 bytes. The "16 bytes" note
  # in the first interface draft was a documentation error; coordination
  # confirmed 20 is correct (u/v need the full 16.16 range).
  doAssert sizeof(BvkVertex) == 20, "BvkVertex layout changed"

proc bvkStreamInit(width, height: cint, arena: pointer,
                   arenaSize: csize_t): cint
  {.importc: "bvk_stream_init".}
proc bvkStreamBeginFrame() {.importc: "bvk_stream_begin_frame".}
proc bvkStreamSubmit(cmds: ptr RhiCmd, count: cint): cint
  {.importc: "bvk_stream_submit".}
proc bvkStreamCounts(submitted, drawn, dropped: ptr int32)
  {.importc: "bvk_stream_counts".}

proc rhiDraw(cmds: ptr RhiCmd, count: cint): cint {.importc: "rhi_draw".}
proc rhiUiFill(cmds: ptr RhiCmd, index, maxCommands: cint,
               x, y, w, h: cint, rgb: uint32): cint
  {.importc: "rhi_ui_fill".}
proc rhiUiBlend(cmds: ptr RhiCmd, index, maxCommands: cint,
                x, y, w, h: cint, argb: uint32): cint
  {.importc: "rhi_ui_blend".}
proc rhiUiText(cmds: ptr RhiCmd, index, maxCommands: cint,
               x, y: cint, s: cstring, scale: cint, argb: uint32): cint
  {.importc: "rhi_ui_text".}
proc rhiUiTextWidth(s: cstring, scale: cint): cint
  {.importc: "rhi_ui_text_width".}
proc rhiUiTextHeight(scale: cint): cint
  {.importc: "rhi_ui_text_height".}

var captured: seq[Batch]

proc captureBatch(kind: uint32, slot: cint, scissor: ptr cint,
                  verts: ptr BvkVertex, vertCount: cint): cint
                  {.cdecl, exportc: "capture_batch".} =
  ## Recording sink installed through bvk_stream_set_sink, so the vertex audit
  ## works with or without a Vulkan device in the binary.
  var b = Batch(kind: kind, slot: int(slot))
  if scissor != nil:
    b.hasClip = true
    let clip = cast[ptr UncheckedArray[cint]](scissor)
    for i in 0 ..< 4: b.clip[i] = clip[i]
  let table = cast[ptr UncheckedArray[BvkVertex]](verts)
  for i in 0 ..< int(vertCount):
    b.verts.add table[i]
  captured.add b
  0

when not HasDevice:
  ## The device backend is absent: the stream still needs a bvk_draw_batch
  ## symbol to link against.
  proc bvkDrawBatch(kind: uint32, slot: cint, scissor: ptr cint,
                    verts: ptr BvkVertex, vertCount: cint): cint
                    {.exportc: "bvk_draw_batch".} =
    captureBatch(kind, slot, scissor, verts, vertCount)

proc bvkStreamSetSink(sink: pointer) {.importc: "bvk_stream_set_sink".}

# --- helpers ---------------------------------------------------------------

proc texelCentreUv(x, y, w, h, texW, texH: int):
    tuple[u0, v0, u1, v1: int32] =
  ## Same mapping the game uses for atlas sprites: both ends at texel centres.
  (u0: int32(((2 * x + 1) * 65536) div (2 * texW)),
   v0: int32(((2 * y + 1) * 65536) div (2 * texH)),
   u1: int32(((2 * (x + w) - 1) * 65536) div (2 * texW)),
   v1: int32(((2 * (y + h) - 1) * 65536) div (2 * texH)))

proc quad(kind: uint32, slot: int, x, y, w, h: int,
          uv: tuple[u0, v0, u1, v1: int32], color: uint32): RhiCmd =
  RhiCmd(kind: rhiWithSlot(kind, slot), x: int32(x), y: int32(y),
         w: int32(w), h: int32(h), u0: uv.u0, v0: uv.v0, u1: uv.u1,
         v1: uv.v1, color: color)

proc solidQuad(kind: uint32, x, y, w, h: int, color: uint32): RhiCmd =
  RhiCmd(kind: kind, x: int32(x), y: int32(y), w: int32(w),
         h: int32(h), color: color)

proc syntheticAtlas(): Texture =
  ## 16x16, four 8x8 cells: solid blue, red/green checker, grey ramp whose left
  ## half is transparent (cutout), half-transparent white.
  var px = newSeq[uint32](16 * 16)
  for y in 0 ..< 16:
    for x in 0 ..< 16:
      let cx = x div 8
      let cy = y div 8
      px[y * 16 + x] =
        if cy == 0 and cx == 0: 0xFF0000FF'u32
        elif cy == 0: (if (x + y) mod 2 == 0: 0xFFFF0000'u32 else: 0xFF00FF00'u32)
        elif cx == 0: (if x mod 8 < 4: 0x00000000'u32
                      else: 0xFF808080'u32 or (uint32(y * 8) shl 16))
        else: 0x80FFFFFF'u32
  initTexture(16, 16, px)

proc texelFormatAtlas(): Texture =
  ## 2x2, one 0xAARRGGBB word per corner, the four values from the format
  ## probe: red, green, blue, white. Row 0 is y = 0 (top).
  initTexture(2, 2, @[
    0xFFFF0000'u32, 0xFF00FF00'u32,   # (0,0) red     (1,0) green
    0xFF0000FF'u32, 0xFFFFFFFF'u32])  # (0,1) blue    (1,1) white

proc syntheticFont(): RhiFont =
  RhiFont(atlasSlot: 0, atlasWidth: 16, atlasHeight: 16, atlasY: 0,
          lineHeight: 10, ascent: 8,
          glyphs: @[
            RhiGlyph(codepoint: 65, x: 0, y: 0, w: 6, h: 8,
                     xOffset: 1, yOffset: 0, xAdvance: 7),
            RhiGlyph(codepoint: 66, x: 8, y: 0, w: 6, h: 8,
                     xOffset: 0, yOffset: 0, xAdvance: 6)])

# Thin typed wrappers over src/ui.c so the scenes read like the C API callers.

proc uiFill(cmds: var seq[RhiCmd], n, x, y, w, h: int, rgb: uint32): int =
  int(rhiUiFill(addr cmds[0], cint(n), cint(cmds.len),
                cint(x), cint(y), cint(w), cint(h), rgb))

proc uiBlend(cmds: var seq[RhiCmd], n, x, y, w, h: int, argb: uint32): int =
  int(rhiUiBlend(addr cmds[0], cint(n), cint(cmds.len),
                 cint(x), cint(y), cint(w), cint(h), argb))

proc uiText(cmds: var seq[RhiCmd], n, x, y: int, s: string,
            scale: int, argb: uint32): int =
  int(rhiUiText(addr cmds[0], cint(n), cint(cmds.len),
                cint(x), cint(y), s.cstring, cint(scale), argb))

proc uiTextWidth(s: string, scale: int): int =
  int(rhiUiTextWidth(s.cstring, cint(scale)))

proc uiTextHeight(scale: int): int =
  int(rhiUiTextHeight(cint(scale)))

proc buildUiScene(): Scene =
  ## The shared src/ui.c generators through the public draw call: one fill,
  ## one half-transparent blend rect and baked-font text. The baked font is
  ## expanded into blend quads, so this scene needs no texture slot.
  var cmds = newSeq[RhiCmd](256)
  var n = 0
  n = uiFill(cmds, n, 0, 0, 64, 64, 0x00102030'u32)
  n = uiBlend(cmds, n, 4, 4, 24, 12, 0x80FF8000'u32)
  n = uiText(cmds, n, 8, 24, "Ag", 2, 0xFFFFFFFF'u32)
  doAssert n > 0 and n <= cmds.len
  Scene(name: "ui primitives", width: 64, height: 64,
        clear: 0xFF000000'u32, textures: @[], cmds: cmds[0 ..< n])

proc buildScenes(): seq[Scene] =
  let atlas = syntheticAtlas()

  var sky: seq[RhiCmd]
  for band in 0 ..< 8:
    let t = float(band) / 7.0
    let r = int(80 + 120 * t)
    let g = int(140 + 90 * t)
    let b = int(220 + 35 * t)
    sky.add solidQuad(RhiKindFillRect, 0, band * 8, 64, 8,
                      uint32(r shl 16 or g shl 8 or b))
  result.add Scene(name: "sky fills", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[], cmds: sky)

  var quads: seq[RhiCmd]
  for i in 0 ..< 4:
    let x = 4 + (i mod 2) * 12
    let y = 4 + (i div 2) * 12
    let sx = (i mod 2) * 8
    let sy = (i div 2) * 8
    quads.add quad(RhiKindTexturedQuad, 0, x, y, 8, 8,
                   texelCentreUv(sx, sy, 8, 8, 16, 16),
                   if i == 1: 0x80808080'u32 else: 0xFFFFFFFF'u32)
  result.add Scene(name: "atlas quads", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[atlas], cmds: quads)

  var alpha: seq[RhiCmd]
  alpha.add solidQuad(RhiKindFillRect, 0, 0, 64, 64, 0x00FFFFFF'u32)
  alpha.add quad(RhiKindTexturedQuadAlpha, 0, 8, 8, 16, 16,
                 texelCentreUv(8, 8, 8, 8, 16, 16), 0x80FFFFFF'u32)
  result.add Scene(name: "constant alpha", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[atlas], cmds: alpha)

  var cutout: seq[RhiCmd]
  cutout.add solidQuad(RhiKindFillRect, 0, 0, 64, 64, 0x00204060'u32)
  cutout.add quad(RhiKindTexturedQuadUi, 0, 8, 8, 16, 16,
                  texelCentreUv(0, 8, 8, 8, 16, 16), 0xFFFFFFFF'u32)
  result.add Scene(name: "cutout", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[atlas], cmds: cutout)

  var clip: seq[RhiCmd]
  clip.add solidQuad(RhiKindSetClip, 10, 10, 20, 20, 0)
  clip.add quad(RhiKindTexturedQuad, 0, 0, 0, 40, 40,
                texelCentreUv(8, 0, 8, 8, 16, 16), 0xFFFFFFFF'u32)
  clip.add solidQuad(RhiKindResetClip, 0, 0, 0, 0, 0)
  clip.add solidQuad(RhiKindFillRect, 50, 50, 10, 10, 0x00FF00FF'u32)
  result.add Scene(name: "clip", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[atlas], cmds: clip)

  var textCmds: array[16, RhiCmd]
  let font = syntheticFont()
  let textCount = rhiTextFont(addr textCmds[0], 0, textCmds.len, font,
                              8, 8, "AB", 1, 0xFFFFFFFF'u32)
  result.add Scene(name: "spritefont text", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[atlas],
                   cmds: @(textCmds[0 ..< textCount]))

  # Texel-format probe: a 32x32 quad over the full 2x2 atlas, so each texel
  # covers 16x16 destination pixels (nearest sampling puts the boundary at
  # pixel 16). The four corner centres are asserted exactly below.
  var texelFormat: seq[RhiCmd]
  texelFormat.add quad(RhiKindTexturedQuad, 0, 0, 0, 32, 32,
                       (u0: 0'i32, v0: 0'i32, u1: 65536'i32, v1: 65536'i32),
                       0xFFFFFFFF'u32)
  result.add Scene(name: "texel format", width: 64, height: 64,
                   clear: 0xFF000000'u32, textures: @[texelFormatAtlas()],
                   cmds: texelFormat)

  # Partial alpha: a single 0x80FF0000 texel (A=0x80, R=0xFF) over black.
  # Straight src-alpha over black gives R = 255*128/255 = 128 and G = B = 0:
  # any alpha leaking into a colour channel (or a wrong channel order) shows
  # up as non-zero G/B or a wrong R.
  var texelAlpha: seq[RhiCmd]
  texelAlpha.add solidQuad(RhiKindFillRect, 0, 0, 64, 64, 0x00000000'u32)
  texelAlpha.add quad(RhiKindTexturedQuad, 0, 0, 0, 16, 16,
                      (u0: 0'i32, v0: 0'i32, u1: 65536'i32, v1: 65536'i32),
                      0xFFFFFFFF'u32)
  result.add Scene(name: "texel alpha", width: 64, height: 64,
                   clear: 0xFF000000'u32,
                   textures: @[initTexture(1, 1, @[0x80FF0000'u32])],
                   cmds: texelAlpha)

  result.add buildUiScene()

# --- 1. the oracle itself --------------------------------------------------

block oracleChecks:
  let atlas = syntheticAtlas()
  # Fill ignores the alpha byte and paints opaque RGB.
  let fill = rasterize([solidQuad(RhiKindFillRect, 2, 2, 4, 4, 0x0070A0B0'u32)],
                       [], 8, 8)
  doAssert fill[2, 2] == 0xFF70A0B0'u32
  doAssert fill[1, 2] == 0xFF000000'u32
  # Clip restricts, reset restores.
  let clipped = rasterize([
      solidQuad(RhiKindSetClip, 2, 2, 2, 2, 0),
      solidQuad(RhiKindFillRect, 0, 0, 8, 8, 0x00FF0000'u32),
      solidQuad(RhiKindResetClip, 0, 0, 0, 0, 0),
      solidQuad(RhiKindFillRect, 6, 6, 2, 2, 0x0000FF00'u32)], [], 8, 8)
  doAssert clipped[2, 2] == 0xFFFF0000'u32
  doAssert clipped[0, 0] == 0xFF000000'u32
  doAssert clipped[6, 6] == 0xFF00FF00'u32
  # Constant alpha 128 over white: (src + dst) / 2, rounded down.
  let blended = rasterize([
      solidQuad(RhiKindFillRect, 0, 0, 4, 4, 0x00FFFFFF'u32),
      solidQuad(RhiKindBlendRect, 0, 0, 4, 4, 0x80000000'u32)], [], 4, 4)
  doAssert blended[0, 0] == 0xFF7F7F7F'u32
  # Nearest sampling at texel centres lands on the exact cell.
  let textured = rasterize([
      quad(RhiKindTexturedQuad, 0, 0, 0, 16, 16,
           texelCentreUv(0, 0, 8, 8, 16, 16), 0xFFFFFFFF'u32)], [atlas], 16, 16)
  doAssert textured[4, 4] == 0xFF0000FF'u32
  # Cutout discards texels below alpha 0.5.
  let cut = rasterize([
      solidQuad(RhiKindFillRect, 0, 0, 16, 16, 0x00000000'u32),
      quad(RhiKindTexturedQuadUi, 0, 0, 0, 16, 16,
           texelCentreUv(0, 8, 8, 8, 16, 16), 0xFFFFFFFF'u32)], [atlas], 16, 16)
  doAssert cut[0, 8] == 0xFF000000'u32      # transparent half discarded
  doAssert cut[12, 8] != 0xFF000000'u32     # opaque half painted
  echo "t_vulkan_images: oracle checks OK"

# --- 2. stream translation (no GPU) ---------------------------------------

block streamChecks:
  var arena: array[8192 * 6, BvkVertex]
  doAssert bvkStreamInit(64, 64, addr arena[0], csize_t(sizeof(arena))) == 1
  captured.setLen(0)
  bvkStreamSetSink(cast[pointer](captureBatch))
  bvkStreamBeginFrame()

  var cmds = @[
    # Two fills: same kind, slot, clip and alpha -> one batch.
    solidQuad(RhiKindFillRect, 0, 0, 4, 4, 0x00112233'u32),
    solidQuad(RhiKindFillRect, 4, 0, 4, 4, 0x00445566'u32),
    # Clip then fill: new batch carrying the scissor.
    solidQuad(RhiKindSetClip, 8, 8, 16, 16, 0),
    solidQuad(RhiKindFillRect, 8, 8, 4, 4, 0x00778899'u32),
    solidQuad(RhiKindResetClip, 0, 0, 0, 0, 0),
    # This textured quad is inside the clip after reset.
    quad(RhiKindTexturedQuad, 3, 20, 20, 4, 4,
         texelCentreUv(0, 0, 8, 8, 16, 16), 0x80A0B0C0'u32),
    # Constant alpha participates in the key.
    solidQuad(RhiKindBlendRect, 0, 30, 4, 4, 0x80000000'u32),
    solidQuad(RhiKindBlendRect, 4, 30, 4, 4, 0x40000000'u32),
    # Culled commands (empty, and fully outside the clip) are processed and
    # count as drawn; dropped is capacity only.
    solidQuad(RhiKindFillRect, 0, 0, 0, 4, 0x00FFFFFF'u32),
    solidQuad(RhiKindFillRect, 70, 70, 8, 8, 0x00FFFFFF'u32),
  ]
  let batches = bvkStreamSubmit(addr cmds[0], cint(cmds.len))
  var submitted, drawn, dropped: int32
  bvkStreamCounts(addr submitted, addr drawn, addr dropped)
  doAssert submitted == 10
  doAssert drawn + dropped == submitted
  doAssert drawn == 10 and dropped == 0
  doAssert batches == 5
  doAssert captured.len == 5
  # 2 fills merged into one batch of 12 vertices.
  doAssert captured[0].kind == RhiKindFillRect
  doAssert captured[0].verts.len == 12
  doAssert not captured[0].hasClip
  doAssert (captured[0].verts[0].x, captured[0].verts[0].y) == (0'i32, 0'i32)
  doAssert (captured[0].verts[1].x, captured[0].verts[1].y) == (4'i32, 0'i32)
  doAssert (captured[0].verts[2].x, captured[0].verts[2].y) == (4'i32, 4'i32)
  # Second fill keeps its own colour.
  doAssert captured[0].verts[6].color == 0xFF445566'u32
  # Clip batch: scissor clamped and forwarded.
  doAssert captured[1].hasClip
  doAssert captured[1].clip == [8'i32, 8, 16, 16]
  # Textured: UVs pass through, tint alpha forced opaque.
  doAssert captured[2].slot == 3
  doAssert captured[2].verts[0].u == texelCentreUv(0, 0, 8, 8, 16, 16).u0
  doAssert captured[2].verts[0].color == 0xFFA0B0C0'u32
  # Two blend batches, split by alpha.
  doAssert captured[3].verts[0].color == 0x80000000'u32
  doAssert captured[4].verts[0].color == 0x40000000'u32
  bvkStreamSetSink(nil)
  echo "t_vulkan_images: stream translation OK"

# --- 2b. sky-fill vertex audit --------------------------------------------

block skyVertexAudit:
  ## The sky scene is 8 fills of 64x8 whose 0xAARRGGBB colours carry alpha 0.
  ## The stream must forward exact integer positions, zero UVs and force the
  ## alpha to 255 (fill ignores command alpha, contract §2).
  var arena: array[8192 * 6, BvkVertex]
  doAssert bvkStreamInit(64, 64, addr arena[0], csize_t(sizeof(arena))) == 1
  captured.setLen(0)
  bvkStreamSetSink(cast[pointer](captureBatch))
  bvkStreamBeginFrame()
  let sky = buildScenes()[0]
  discard bvkStreamSubmit(addr sky.cmds[0], cint(sky.cmds.len))
  bvkStreamSetSink(nil)
  # One batch: the 8 fills share kind, slot, clip and effective alpha.
  doAssert captured.len == 1
  doAssert captured[0].kind == RhiKindFillRect
  doAssert captured[0].verts.len == 48
  for band in 0 ..< 8:
    let base = band * 6
    let y0 = int32(band * 8)
    let y1 = y0 + 8
    let expected = 0xFF000000'u32 or (sky.cmds[band].color and 0x00FFFFFF'u32)
    doAssert (captured[0].verts[base].x, captured[0].verts[base].y) ==
      (0'i32, y0)
    doAssert (captured[0].verts[base + 1].x, captured[0].verts[base + 1].y) ==
      (64'i32, y0)
    doAssert (captured[0].verts[base + 2].x, captured[0].verts[base + 2].y) ==
      (64'i32, y1)
    doAssert (captured[0].verts[base + 3].x, captured[0].verts[base + 3].y) ==
      (0'i32, y0)
    doAssert (captured[0].verts[base + 4].x, captured[0].verts[base + 4].y) ==
      (64'i32, y1)
    doAssert (captured[0].verts[base + 5].x, captured[0].verts[base + 5].y) ==
      (0'i32, y1)
    for i in 0 ..< 6:
      doAssert captured[0].verts[base + i].color == expected
      doAssert (captured[0].verts[base + i].color shr 24) == 0xFF'u32
      doAssert captured[0].verts[base + i].u == 0
      doAssert captured[0].verts[base + i].v == 0
  # Band 0 is the value the Vulkan comparison reported at pixel (0,0).
  doAssert captured[0].verts[0].color == 0xFF508CDC'u32
  echo "t_vulkan_images: sky fill vertices exact, alpha 255"

# --- 2c. shared UI generators (src/ui.c) ----------------------------------

block uiGenerators:
  var cmds = newSeq[RhiCmd](512)
  var n = 0
  n = uiFill(cmds, n, 1, 2, 3, 4, 0x00ABCDEF'u32)
  doAssert n == 1 and cmds[0].kind == RhiKindFillRect
  doAssert (cmds[0].x, cmds[0].y, cmds[0].w, cmds[0].h) ==
    (1'i32, 2'i32, 3'i32, 4'i32)
  doAssert cmds[0].color == 0x00ABCDEF'u32
  doAssert uiFill(cmds, n, 0, 0, 0, 4, 0) == n      # zero width rejected
  doAssert uiFill(cmds, n, 0, 0, 4, 0, 0) == n      # zero height rejected
  n = uiBlend(cmds, n, 5, 6, 7, 8, 0x80336699'u32)
  doAssert n == 2 and cmds[1].kind == RhiKindBlendRect
  doAssert cmds[1].color == 0x80336699'u32

  # Text is geometry: blend quads only, bounded by the reported box.
  let scale = 2
  let width = uiTextWidth("Ag", scale)
  let height = uiTextHeight(scale)
  doAssert width > 0 and height > 0
  doAssert uiTextHeight(scale) == scale * uiTextHeight(1)
  doAssert uiTextWidth("", scale) == 0
  doAssert uiTextHeight(0) == uiTextHeight(1)       # scale clamps to 1

  let first = uiText(cmds, n, 10, 20, "Ag", scale, 0xFFFFFFFF'u32)
  doAssert first > n
  let textCount = first - n
  for i in n ..< first:
    doAssert cmds[i].kind == RhiKindBlendRect
    doAssert cmds[i].x >= 10 and cmds[i].y >= 20
    doAssert cmds[i].y + cmds[i].h <= 20 + height
    doAssert cmds[i].color == 0xFFFFFFFF'u32
  # The same string one reported width to the right is the same quads shifted,
  # so uiTextWidth really is the pen advance the emitter used.
  let second = uiText(cmds, first, 10 + width, 20, "Ag", scale,
                      0xFFFFFFFF'u32)
  doAssert second - first == textCount
  for k in 0 ..< textCount:
    doAssert cmds[first + k].x == cmds[n + k].x + width
    doAssert cmds[first + k].y == cmds[n + k].y
    doAssert cmds[first + k].w == cmds[n + k].w
    doAssert cmds[first + k].h == cmds[n + k].h
  echo "t_vulkan_images: ui generators OK"

# --- 2d. rhi_draw contract -------------------------------------------------

block drawContract:
  const MaxCommands = 8192   ## mirrors RHI_MAX_COMMANDS in bindings/rhi.h
  var arena: array[8192 * 6, BvkVertex]
  doAssert bvkStreamInit(64, 64, addr arena[0], csize_t(sizeof(arena))) == 1
  captured.setLen(0)
  bvkStreamSetSink(cast[pointer](captureBatch))
  var submitted, drawn, dropped: int32

  # The clip applies to the batches that follow it; reset restores the full
  # screen. Batches split on the clip change.
  bvkStreamBeginFrame()
  var cmds = @[
    solidQuad(RhiKindFillRect, 0, 0, 8, 8, 0x00112233'u32),
    solidQuad(RhiKindSetClip, 4, 4, 8, 8, 0),
    solidQuad(RhiKindFillRect, 4, 4, 8, 8, 0x00445566'u32),
    solidQuad(RhiKindResetClip, 0, 0, 0, 0, 0),
    solidQuad(RhiKindFillRect, 8, 8, 4, 4, 0x00667788'u32)]
  doAssert rhiDraw(addr cmds[0], cint(cmds.len)) == cmds.len
  doAssert captured.len == 3
  doAssert not captured[0].hasClip
  doAssert captured[1].hasClip
  doAssert captured[1].clip == [4'i32, 4, 8, 8]
  doAssert not captured[2].hasClip

  # The scissor is clamped to the output resolution.
  bvkStreamBeginFrame()
  captured.setLen(0)
  var clamped = @[
    solidQuad(RhiKindSetClip, 60, 60, 20, 20, 0),
    solidQuad(RhiKindFillRect, 0, 0, 64, 64, 0x00FFFFFF'u32)]
  doAssert rhiDraw(addr clamped[0], cint(clamped.len)) == clamped.len
  doAssert captured.len == 1 and captured[0].hasClip
  doAssert captured[0].clip == [60'i32, 60, 4, 4]

  # Culled commands (empty quad, quad fully outside the clip) are processed and
  # count as drawn; dropped is capacity only.
  bvkStreamBeginFrame()
  captured.setLen(0)
  var culled = @[
    solidQuad(RhiKindFillRect, 0, 0, 0, 4, 0x00FFFFFF'u32),
    solidQuad(RhiKindSetClip, 8, 8, 4, 4, 0),
    solidQuad(RhiKindFillRect, 40, 40, 4, 4, 0x00FFFFFF'u32),
    solidQuad(RhiKindResetClip, 0, 0, 0, 0, 0)]
  doAssert rhiDraw(addr culled[0], cint(culled.len)) == culled.len
  doAssert captured.len == 0
  bvkStreamCounts(addr submitted, addr drawn, addr dropped)
  doAssert submitted == 4 and drawn == 4 and dropped == 0

  # Capacity: a ring that holds exactly two quads accepts two of three
  # commands and reports the third as dropped.
  var small: array[12, BvkVertex]
  doAssert bvkStreamInit(64, 64, addr small[0], csize_t(sizeof(small))) == 1
  bvkStreamSetSink(cast[pointer](captureBatch))
  bvkStreamBeginFrame()
  captured.setLen(0)
  var three = @[
    solidQuad(RhiKindFillRect, 0, 0, 2, 2, 0x00FF0000'u32),
    solidQuad(RhiKindFillRect, 2, 0, 2, 2, 0x0000FF00'u32),
    solidQuad(RhiKindFillRect, 4, 0, 2, 2, 0x000000FF'u32)]
  doAssert rhiDraw(addr three[0], cint(three.len)) == three.len
  doAssert captured.len == 1 and captured[0].verts.len == 12
  bvkStreamCounts(addr submitted, addr drawn, addr dropped)
  doAssert submitted == 3 and drawn == 2 and dropped == 1

  # Excess commands past RHI_MAX_COMMANDS are dropped, counted and never
  # wrapped.
  doAssert bvkStreamInit(64, 64, addr arena[0], csize_t(sizeof(arena))) == 1
  bvkStreamSetSink(cast[pointer](captureBatch))
  bvkStreamBeginFrame()
  captured.setLen(0)
  var many = newSeq[RhiCmd](MaxCommands + 7)
  for i in 0 ..< many.len:
    many[i] = solidQuad(RhiKindFillRect, 0, 0, 1, 1, 0x00FFFFFF'u32)
  doAssert rhiDraw(addr many[0], cint(many.len)) == MaxCommands
  bvkStreamCounts(addr submitted, addr drawn, addr dropped)
  doAssert submitted == many.len
  doAssert dropped == 7
  doAssert drawn == MaxCommands
  bvkStreamSetSink(nil)
  echo "t_vulkan_images: rhi_draw contract OK"

# --- 3. scenes against the oracle -----------------------------------------

block sceneChecks:
  let scenes = buildScenes()
  doAssert scenes.len == 9
  for scene in scenes:
    let image = rasterize(scene.cmds, scene.textures, scene.width,
                          scene.height, scene.clear)
    # Every scene must actually paint something.
    var painted = 0
    for p in image.pixels:
      if p != scene.clear: inc painted
    doAssert painted > 0, scene.name & " painted nothing"
  echo "t_vulkan_images: " & $scenes.len & " scenes built and rasterized"

# --- 4. Vulkan comparison (skipped without the device backend) ------------

when HasDevice:
  import rhi_vk_device
  import rhi_vk_present
  import rhi_vk
  {.passL: "-lvulkan".}

  proc bvkInit(width, height: cint, arena: pointer,
               arenaSize: csize_t): cint {.importc: "bvk_init".}
  proc bvkShutdown() {.importc: "bvk_shutdown".}
  proc bvkTextureSlotSet(slot, width, height: cint,
                         rgba: pointer): cint
    {.importc: "bvk_texture_slot_set".}
  proc bvkBeginFrame(clearRgb: uint32): cint {.importc: "bvk_begin_frame".}
  proc rhiAddFramebuffer(id, width, height: cint): cint
    {.importc: "rhi_add_framebuffer".}
  proc bvkReady(): cint {.importc: "bvk_ready".}
  proc bvkPresentHeadless(framebufferId: cint, dst: pointer,
                          outWidth, outHeight: ptr cint): cint
    {.importc: "bvk_present_headless".}

  const
    Width = 64
    Height = 64
    ArenaSize = 32 * 1024 * 1024

  let arena = alloc0(ArenaSize)
  let initialized = bvkInit(cint(Width), cint(Height), arena,
                            csize_t(ArenaSize div 2)) == 1
  if not initialized or bvkReady() == 0:
    echo "t_vulkan_images: SKIP (Vulkan device not ready)"
    if initialized:
      bvkShutdown()
  else:
    # The stream ring takes the tail of the arena, the device the head.
    doAssert bvkStreamInit(cint(Width), cint(Height),
                           cast[pointer](cast[uint](arena) +
                                         uint(ArenaSize div 2)),
                           csize_t(ArenaSize div 2)) == 1
    # The core adapter shares the Vulkan device initialised above.
    let adapterDevice = createVulkanCoreDevice()
    doAssert uint32(adapterDevice) != 0
    var worst = 0
    var worstScene = ""
    var diverged: seq[string]
    let scenes = buildScenes()
    for scene in scenes:
      var expected = rasterize(scene.cmds, scene.textures, scene.width,
                               scene.height, scene.clear)
      var textureSlot = 0
      for tex in scene.textures:
        doAssert bvkTextureSlotSet(cint(textureSlot), cint(tex.width),
                                   cint(tex.height),
                                   addr tex.pixels[0]) == 1
        inc textureSlot
      doAssert rhiAddFramebuffer(0, cint(scene.width), cint(scene.height)) == 1
      doAssert bvkBeginFrame(scene.clear and 0x00FFFFFF'u32) == 1
      bvkStreamBeginFrame()
      doAssert rhiDraw(addr scene.cmds[0], cint(scene.cmds.len)) ==
        scene.cmds.len
      var actual = initFramebuffer(scene.width, scene.height)
      var outW, outH: cint
      doAssert bvkPresentHeadless(0, addr actual.pixels[0],
                                  addr outW, addr outH) == 1
      doAssert int(outW) == scene.width and int(outH) == scene.height
      # The same stream through the core adapter, compared byte for byte with
      # the bvk_* path before the oracle repack below.
      block adapterCompare:
        let twoD = initTwoDCore(adapterDevice, scene.width, scene.height)
        doAssert twoD != nil
        for i, tex in scene.textures:
          doAssert twoD.setTexture(i, tex.width, tex.height, addr tex.pixels[0])
        twoD.beginFrame(scene.clear and 0x00FFFFFF'u32)
        doAssert twoD.draw(addr scene.cmds[0], scene.cmds.len) == scene.cmds.len
        let adapted = twoD.endFrame()
        doAssert adapted.len == actual.pixels.len * 4
        let raw = cast[ptr UncheckedArray[uint8]](addr actual.pixels[0])
        var adapterDiff = 0
        var adapterBad = 0
        for i in 0 ..< adapted.len:
          let diff = abs(int(raw[i]) - int(adapted[i]))
          adapterDiff = max(adapterDiff, diff)
          if diff > 1: inc adapterBad
        echo scene.name, ": adapter max channel diff ", adapterDiff,
             ", bytes > 1: ", adapterBad
        doAssert adapterDiff <= 1, scene.name & ": adapter differs by " &
          $adapterDiff
        shutdownTwoDCore(twoD)
      # RGBA8 bytes from the device -> 0xAARRGGBB words for the oracle.
      for i in 0 ..< actual.pixels.len:
        let q = actual.pixels[i]
        actual.pixels[i] = rgbaToArgb(q)
      # The contract defines RGB output; destination alpha is a backend
      # detail (the oracle and hardware composite it differently), so mask it.
      for i in 0 ..< actual.pixels.len:
        actual.pixels[i] = actual.pixels[i] and 0x00FFFFFF'u32
        expected.pixels[i] = expected.pixels[i] and 0x00FFFFFF'u32
      # The format probes assert exact corners: a swapped channel fails here
      # naming the corner and both colours, not just a max-diff number.
      if scene.name == "texel format":
        let corners = [(8, 8, 0x00FF0000'u32, "red"),
                       (24, 8, 0x0000FF00'u32, "green"),
                       (8, 24, 0x000000FF'u32, "blue"),
                       (24, 24, 0x00FFFFFF'u32, "white")]
        for (x, y, want, name) in corners:
          let got = actual[x, y]
          doAssert got == want, name & " corner (" & $x & ", " & $y &
            "): expected 0x" & toHex(want, 8) & ", got 0x" & toHex(got, 8)
      if scene.name == "texel alpha":
        # A 0x80FF0000 texel over black: R = 128, G = B = 0. G/B non-zero
        # means the alpha byte (or a swapped channel) leaked into RGB.
        let got = actual[8, 8]
        doAssert (got and 0x0000FFFF'u32) == 0,
          "alpha leaked into G/B at (8, 8): got 0x" & toHex(got, 8)
        let r = int((got shr 16) and 0xFF'u32)
        doAssert abs(r - 128) <= 1,
          "expected R around 128 at (8, 8), got 0x" & toHex(got, 8)
      let geo = geometryMatches(expected, actual, scene.clear and 0x00FFFFFF'u32)
      let diff = maxChannelDiff(expected, actual)
      echo scene.name, ": geometry ", (if geo: "match" else: "DIFF"),
           ", max channel diff ", diff
      # One example pixel so a divergence is actionable without a debugger.
      for i in 0 ..< expected.pixels.len:
        if expected.pixels[i] != actual.pixels[i]:
          echo "  first diff at (", i mod expected.width, ", ",
               i div expected.width, "): expected 0x",
               toHex(expected.pixels[i], 8), ", got 0x",
               toHex(actual.pixels[i], 8)
          break
      if not geo or diff > 1:
        diverged.add scene.name
      if diff > worst:
        worst = diff
        worstScene = scene.name
    destroyDevice(adapterDevice)
    bvkShutdown()
    doAssert diverged.len == 0,
      "scenes diverged from the oracle: " & diverged.join(", ") &
      " (max channel diff " & $worst & " at " & worstScene & ")"
    echo "t_vulkan_images: " & $scenes.len & " scenes match, max channel diff " &
      $worst & (if worstScene.len > 0: " (" & worstScene & ")" else: "")
else:
  echo "t_vulkan_images: SKIP Vulkan comparison (src/rhi_vk_device.nim not in the tree)"
