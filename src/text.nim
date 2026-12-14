## SpriteFont text layout for bones_rhi.
##
## Pure geometry: a font is an atlas description plus per-glyph metrics, and
## rhiTextFont appends one textured quad per glyph. No file IO and no JSON
## dependency live here; the game parses its font data and fills RhiFont.
##
## The layout mirrors XNA's SpriteFont.Draw: each glyph is emitted at
## (pen + xOffset, pen + yOffset) cropped to its atlas rect, then the pen
## advances by xAdvance. '\n' returns the pen to the starting column and moves
## it down one lineHeight.
##
## UI scale: `uiNum`/`uiDen` (default 1/1) map the 720p text geometry onto the
## screen with the same border snap as the rest of the UI (the game's ui_scale
## documents the rule): every destination EDGE is rounded, never a size, so
## adjacent glyphs keep sharing edges. Source rects and UVs never scale.
## At 150% vanilla scales the whole UI target with LinearClamp (Options.cs:534,
## Game1.cs:2523-2526, :14409-14416), so its text is also irregular/blurred;
## our snap stays nearest-sampled and therefore sharper, with uneven stems.
## That is a FILTER difference, not a size difference: the glyph footprint is
## the same 1.5x, only the interpolation differs.
##
## Deliberately not applied yet, and why:
##  - pair kerning: SpriteFont has no kerning pairs; RhiGlyph.kerning carries
##    the left bearing, which is already part of xAdvance (left + width +
##    right + spacing) and must not be added a second time.
##  - the per-font `spacing` field: it is already folded into xAdvance when the
##    font JSON is generated, so reading it again would double-count.

import std/unicode

import bones_rhi

const
  ## Fixed-point UV scale, matching RHI_UV_SCALE in bindings/rhi.h.
  UvScale = 65536

type
  RhiGlyph* = object
    ## One character of the font.
    codepoint*: int32
    x*, y*, w*, h*: int32       ## source rect in the atlas
    xOffset*, yOffset*: int32   ## pen offsets (SpriteFont CharacterData)
    kerning*: int32            ## pair-kerning adjustment, reserved
    xAdvance*: int32           ## pen advance after this glyph

  RhiFont* = object
    ## Atlas identity plus the metrics rhiTextFont needs.
    atlasSlot*: int            ## texture slot holding the glyph atlas
    atlasWidth*, atlasHeight*: int
    atlasY*: int               ## vertical offset of this font's block in the atlas
    lineHeight*: int           ## distance between line tops
    ascent*: int               ## line top to baseline
    glyphs*: seq[RhiGlyph]      ## sorted by codepoint; y is relative to atlasY

proc rhiGlyphIndex*(font: RhiFont, codepoint: int32): int =
  ## Binary search for a codepoint; -1 when the font has no such glyph.
  var lo = 0
  var hi = font.glyphs.len - 1
  while lo <= hi:
    let mid = (lo + hi) div 2
    let cp = font.glyphs[mid].codepoint
    if cp == codepoint:
      return mid
    elif cp < codepoint:
      lo = mid + 1
    else:
      hi = mid - 1
  -1

proc snapEdge*(v, num, den: int): int =
  ## One 720p coordinate in screen pixels: half-up, floor for negatives
  ## (the rule documented in the game's ui_scale). Identity at num == den.
  if num == den:
    return v
  let n = v * num + den div 2
  if n >= 0: n div den else: -((-n + den - 1) div den)

proc rhiTextFont*(cmds: ptr RhiCmd, index, maxCommands: int,
                  font: RhiFont, x, y: int32, text: string,
                  scale: int, tint: uint32,
                  uiNum = 1, uiDen = 1): int =
  ## Lay out `text` and append one textured quad per glyph, returning the new
  ## command count. Missing glyphs are skipped without advancing, the pen is
  ## bounded by maxCommands, and non-positive scales or an unusable atlas
  ## leave the buffer untouched.
  ##
  ## `x`/`y` are 720p coordinates like everything else the UI scale touches:
  ## with uiNum/uiDen > 1 the glyph edges are snapped after the origin is
  ## added. A caller that already snapped its origin would snap it twice, so
  ## pass raw 720p positions here.
  result = index
  if cmds.isNil or maxCommands <= 0 or scale <= 0 or uiNum <= 0 or uiDen <= 0 or
     font.atlasWidth <= 0 or font.atlasHeight <= 0 or font.glyphs.len == 0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  let lineStep = int32(max(1, font.lineHeight))
  let originX = int(x)
  let originY = int(y)
  var penX = 0'i32
  var penY = 0'i32
  for rune in text.runes:
    if rune == Rune(10):          # '\n'
      penX = 0
      penY += lineStep
      continue
    let glyphIndex = font.rhiGlyphIndex(int32(rune))
    if glyphIndex < 0:
      continue
    if result >= maxCommands:
      break
    let glyph = font.glyphs[glyphIndex]
    # Snap EDGES, never sizes: two glyphs that shared an edge still do.
    let left720 = originX + (int(penX) + int(glyph.xOffset)) * scale
    let top720 = originY + (int(penY) + int(glyph.yOffset)) * scale
    let right720 = originX + (int(penX) + int(glyph.xOffset) + int(glyph.w)) * scale
    let bottom720 = originY + (int(penY) + int(glyph.yOffset) + int(glyph.h)) * scale
    let left = snapEdge(left720, uiNum, uiDen)
    let top = snapEdge(top720, uiNum, uiDen)
    let right = snapEdge(right720, uiNum, uiDen)
    let bottom = snapEdge(bottom720, uiNum, uiDen)
    let w = right - left
    let h = bottom - top
    penX += glyph.xAdvance
    if w <= 0 or h <= 0:
      # A glyph thinner than a screen pixel at this scale: invisible, but it
      # still occupies its advance.
      continue
    table[result] = RhiCmd(
      kind: rhiWithSlot(RhiKindTexturedQuadAlpha, font.atlasSlot),
      x: int32(left),
      y: int32(top),
      w: int32(w),
      h: int32(h),
      u0: int32(((2 * glyph.x + 1) * UvScale) div (2 * font.atlasWidth)),
      v0: int32(((2 * (font.atlasY + glyph.y) + 1) * UvScale) div
                (2 * font.atlasHeight)),
      u1: int32(((2 * (glyph.x + glyph.w) - 1) * UvScale) div
                (2 * font.atlasWidth)),
      v1: int32(((2 * (font.atlasY + glyph.y + glyph.h) - 1) * UvScale) div
                (2 * font.atlasHeight)),
      color: tint)
    inc result

proc rhiTextWidth*(font: RhiFont, text: string, scale: int,
                   uiNum = 1, uiDen = 1): int =
  ## Width of the longest line after layout, matching rhiTextFont's pen and
  ## its edge snap. Overhang from xOffset + glyph width is not counted
  ## (SpriteFont.MeasureString advances by xAdvance only).
  if scale <= 0 or uiNum <= 0 or uiDen <= 0 or font.glyphs.len == 0:
    return 0
  var penX = 0
  var longest = 0
  for rune in text.runes:
    if rune == Rune(10):          # '\n'
      longest = max(longest, snapEdge(penX * scale, uiNum, uiDen))
      penX = 0
      continue
    let glyphIndex = font.rhiGlyphIndex(int32(rune))
    if glyphIndex < 0:
      continue
    penX += int(font.glyphs[glyphIndex].xAdvance)
  max(longest, snapEdge(penX * scale, uiNum, uiDen))
