## Headless checks for bones_rhi: ABI layout, slot encoding, command budget
## and text metrics. Run with `nimble test`.

import bones_rhi
import text

static:
  doAssert sizeof(RhiCmd) == 40
  doAssert RhiMaxCommands == 8192
  doAssert RhiTextureSlots == 15

# Slot encoding: slot 0 -> 1 << 8, slot 14 -> 15 << 8, kind kept in low byte.
doAssert rhiWithSlot(RhiKindTexturedQuad, 0) == (RhiKindTexturedQuad or 0x100'u32)
doAssert rhiWithSlot(RhiKindTexturedQuad, 14) == (RhiKindTexturedQuad or 0xF00'u32)
doAssert rhiWithSlot(RhiKindTexturedQuad, -1) == RhiKindTexturedQuad
doAssert rhiKind(rhiWithSlot(RhiKindTexturedQuadAlpha, 7)) ==
  RhiKindTexturedQuadAlpha
doAssert rhiCmdSlot(rhiWithSlot(RhiKindTexturedQuadUi, 9)) == 9
doAssert rhiCmdSlot(RhiKindTexturedQuad) == -1

# Headless backend: init, texture slots, stats, overflow.
doAssert rhiInit(1280, 720, nil, 0)
var w, h: int
doAssert rhiGetResolution(w, h)
doAssert w == 1280 and h == 720

doAssert rhiSetTextureSlot(3, 16, 16, cast[pointer](1))
doAssert rhiStats().textures == 1
rhiClearTextureSlot(3)
doAssert rhiStats().textures == 0
doAssert not rhiSetTextureSlot(99, 16, 16, cast[pointer](1))
doAssert rhiLastError() == reTexture

var cmds: array[RhiMaxCommands, RhiCmd]
cmds[0] = RhiCmd(kind: RhiKindFillRect, x: 1, y: 2, w: 3, h: 4, color: 0xFF)
doAssert rhiDraw(addr cmds[0], 1) == 1
doAssert rhiStats().drawn == 1
doAssert rhiStats().submitted == 1
doAssert rhiRecordedCommands()[0].x == 1

# Filling the budget and one extra command is observable, not silent.
doAssert rhiDraw(addr cmds[0], RhiMaxCommands - 1) == RhiMaxCommands - 1
doAssert rhiDraw(addr cmds[0], 1) == 0
doAssert rhiStats().dropped == 1
doAssert rhiLastError() == reOverflow

# Text metrics are stable and scale linearly.
doAssert uiTextWidth("AB", 1) == 16
doAssert uiTextWidth("AB", 2) == 32
doAssert uiTextHeight(2) == 28

var textCmds: array[8, RhiCmd]
let count = uiText(addr textCmds[0], 0, textCmds.len, 0, 0, "AB", 1,
                   0xFFFFFFFF'u32)
doAssert count == 2
doAssert textCmds[0].kind == RhiKindBlendRect
doAssert textCmds[0].w == 8 and textCmds[0].h == 14

# SpriteFont layout: one quad per glyph, pen + offsets, newline, bounds.
let font = RhiFont(
  atlasSlot: 11, atlasWidth: 64, atlasHeight: 64, atlasY: 10,
  lineHeight: 12, ascent: 10,
  glyphs: @[
    RhiGlyph(codepoint: 65, x: 0, y: 0, w: 8, h: 10,
             xOffset: 1, yOffset: 2, xAdvance: 9),
    RhiGlyph(codepoint: 66, x: 8, y: 0, w: 8, h: 10,
             xOffset: 0, yOffset: 2, xAdvance: 8)])

doAssert font.rhiGlyphIndex(65) == 0
doAssert font.rhiGlyphIndex(66) == 1
doAssert font.rhiGlyphIndex(67) == -1

var fontCmds: array[8, RhiCmd]
let fontCount = rhiTextFont(addr fontCmds[0], 0, fontCmds.len, font,
                           100, 200, "AB", 1, 0xFFFFFFFF'u32)
doAssert fontCount == 2
doAssert rhiKind(fontCmds[0].kind) == RhiKindTexturedQuadAlpha
doAssert rhiCmdSlot(fontCmds[0].kind) == 11
# A: pen 0 + xOffset 1, yOffset 2. B: pen advanced by A.xAdvance 9.
doAssert (fontCmds[0].x, fontCmds[0].y) == (101'i32, 202'i32)
doAssert (fontCmds[0].w, fontCmds[0].h) == (8'i32, 10'i32)
doAssert (fontCmds[1].x, fontCmds[1].y) == (109'i32, 202'i32)
# Texel-centre UVs of the A cell in a 64x64 atlas, shifted by atlasY 10.
doAssert fontCmds[0].u0 == int32((1 * 65536) div 128)
doAssert fontCmds[0].u1 == int32((15 * 65536) div 128)
doAssert fontCmds[0].v0 == int32((21 * 65536) div 128)
doAssert fontCmds[0].v1 == int32((39 * 65536) div 128)

# Missing glyphs are skipped without advancing; newline drops a line.
let lineCount = rhiTextFont(addr fontCmds[0], 0, fontCmds.len, font,
                            0, 0, "A\nB", 1, 0xFFFFFFFF'u32)
doAssert lineCount == 2
doAssert fontCmds[0].y == 2
doAssert fontCmds[1].y == 2 + 12
doAssert fontCmds[1].x == 0
let skipped = rhiTextFont(addr fontCmds[0], 0, fontCmds.len, font,
                          0, 0, "AZB", 1, 0xFFFFFFFF'u32)
doAssert skipped == 2
doAssert fontCmds[1].x == 9

# Scale multiplies offsets, sizes and advance.
discard rhiTextFont(addr fontCmds[0], 0, fontCmds.len, font,
                    0, 0, "AB", 2, 0xFFFFFFFF'u32)
doAssert (fontCmds[0].x, fontCmds[0].y) == (2'i32, 4'i32)
doAssert (fontCmds[0].w, fontCmds[0].h) == (16'i32, 20'i32)
doAssert fontCmds[1].x == 18

# Measurement follows the same pen.
doAssert font.rhiTextWidth("AB", 1) == 17
doAssert font.rhiTextWidth("A\nB", 1) == 9
doAssert font.rhiTextWidth("AZB", 1) == 17
doAssert font.rhiTextWidth("AB", 2) == 34
doAssert font.rhiTextWidth("AB", 0) == 0

# The command budget bounds the output.
doAssert rhiTextFont(addr fontCmds[0], 0, 1, font, 0, 0, "AB", 1,
                     0xFFFFFFFF'u32) == 1
doAssert rhiTextFont(addr fontCmds[0], 0, fontCmds.len,
                     RhiFont(), 0, 0, "AB", 1, 0xFFFFFFFF'u32) == 0

echo "bones_rhi: foundation checks OK"
