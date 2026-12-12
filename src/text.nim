## SpriteFont text layout for bones_rhi.
##
## Pure geometry: a font is an atlas description plus per-glyph metrics, and
## rhiTextFont appends one textured quad per glyph. No file IO and no JSON
## dependency live here; the game parses its font data and fills RhiFont.
##
## The layout mirrors XNA's SpriteFont.Draw: each glyph is emitted at
## (pen + xOffset, pen + yOffset) cropped to its atlas rect, then the pen
## advances by xAdvance. '\n' returns the pen to the starting column and moves
## it down one lineHeight. Pair kerning is not applied in this phase.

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

proc rhiTextFont*(cmds: ptr RhiCmd, index, maxCommands: int,
                  font: RhiFont, x, y: int32, text: string,
                  scale: int, tint: uint32): int =
  ## Lay out `text` and append one textured quad per glyph, returning the new
  ## command count. Missing glyphs are skipped without advancing, the pen is
  ## bounded by maxCommands, and non-positive scales or an unusable atlas
  ## leave the buffer untouched.
  result = index
  if cmds.isNil or maxCommands <= 0 or scale <= 0 or
     font.atlasWidth <= 0 or font.atlasHeight <= 0 or font.glyphs.len == 0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  let lineStep = int32(max(1, font.lineHeight) * scale)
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
    table[result] = RhiCmd(
      kind: rhiWithSlot(RhiKindTexturedQuadAlpha, font.atlasSlot),
      x: x + penX + int32(glyph.xOffset * scale),
      y: y + penY + int32(glyph.yOffset * scale),
      w: int32(glyph.w * scale),
      h: int32(glyph.h * scale),
      u0: int32(((2 * glyph.x + 1) * UvScale) div (2 * font.atlasWidth)),
      v0: int32(((2 * (font.atlasY + glyph.y) + 1) * UvScale) div
                (2 * font.atlasHeight)),
      u1: int32(((2 * (glyph.x + glyph.w) - 1) * UvScale) div
                (2 * font.atlasWidth)),
      v1: int32(((2 * (font.atlasY + glyph.y + glyph.h) - 1) * UvScale) div
                (2 * font.atlasHeight)),
      color: tint)
    inc result
    penX += int32(glyph.xAdvance * scale)

proc rhiTextWidth*(font: RhiFont, text: string, scale: int): int =
  ## Width of the longest line after layout, matching rhiTextFont's pen.
  ## Overhang from xOffset + glyph width is not counted (SpriteFont.MeasureString
  ## advances by xAdvance only).
  if scale <= 0 or font.glyphs.len == 0:
    return 0
  var penX = 0
  var longest = 0
  for rune in text.runes:
    if rune == Rune(10):          # '\n'
      longest = max(longest, penX)
      penX = 0
      continue
    let glyphIndex = font.rhiGlyphIndex(int32(rune))
    if glyphIndex < 0:
      continue
    penX += int(font.glyphs[glyphIndex].xAdvance) * scale
  max(longest, penX)
