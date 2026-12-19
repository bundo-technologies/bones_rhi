## bones_rhi UI layer: primitives and baked-font text as RhiCmd commands.
##
## Ported from the shared src/ui.c. The functions are pure command generators:
## they touch no GPU state, so they compile and run on the host as well as on
## the PS3 PPU. The baked font lives in font_data.nim as embedded data.
##
## Text is expanded into one RHI_CMD_BLEND_RECT per vertical run of lit pixels,
## so the command stream still carries only quads and the backend needs no
## font atlas. The C ABI entry points from bindings/rhi.h (rhi_ui_*) are
## exported at the bottom, so a C consumer keeps linking against the same
## symbols.

import rhi_types
import font_data

proc glyphIndex(c: uint8): int =
  if int(c) < RhiFontFirst or int(c) > RhiFontLast:
    int('?') - RhiFontFirst
  else:
    int(c) - RhiFontFirst

proc glyphFor(c: uint8): array[RhiFontCellW, uint16] =
  RhiFontGlyphs[glyphIndex(c)]

proc glyphAdv(c: uint8): uint8 =
  RhiFontAdvance[glyphIndex(c)]

proc uiFill*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
             rgb: uint32): int =
  ## Append one solid fill quad. Zero or negative sizes are rejected.
  if index >= maxCommands or w <= 0 or h <= 0:
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  table[index] = RhiCmd(kind: RhiKindFillRect, x: x, y: y, w: w, h: h, color: rgb)
  index + 1

proc uiBlend*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
              argb: uint32): int =
  ## Append one constant-alpha blend quad. Zero or negative sizes are rejected.
  if index >= maxCommands or w <= 0 or h <= 0:
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  table[index] = RhiCmd(kind: RhiKindBlendRect, x: x, y: y, w: w, h: h,
                        color: argb)
  index + 1

proc uiTextWidth*(text: cstring, scale: int): int =
  ## Sum of the face's true advances, scaled; the string's layout width.
  var n = 0
  let s = max(1, scale)
  if text != nil:
    var i = 0
    while text[i] != '\0':
      n += int(glyphAdv(cast[uint8](text[i])))
      inc i
  n * s

proc uiTextHeight*(scale: int): int =
  max(1, scale) * RhiFontCellH

proc uiText*(cmds: ptr RhiCmd, index, maxCommands: int, x, y: int32,
             text: cstring, scale: int, argb: uint32): int =
  ## Expand `text` into blend quads using the baked font. Each column of a
  ## glyph becomes one quad per vertical run of lit pixels.
  var pen = x
  let s = max(1, scale)
  var i = index
  if i >= maxCommands:
    return i
  if text != nil:
    var n = 0
    while text[n] != '\0':
      let g = glyphFor(cast[uint8](text[n]))
      for c in 0 ..< RhiFontCellW:
        let bits = g[c]
        var r = 0
        while r < RhiFontCellH:
          if (bits and (1'u16 shl r)) == 0:
            inc r
            continue
          let start = r
          while r < RhiFontCellH and (bits and (1'u16 shl r)) != 0:
            inc r
          i = uiBlend(cmds, i, maxCommands, pen + int32(c * s),
                      y + int32(start * s), int32(s), int32((r - start) * s),
                      argb)
          if i >= maxCommands:
            return i
      pen += int32(int(glyphAdv(cast[uint8](text[n]))) * s)
      inc n
  i

# ---------------------------------------------------------------------------
# C ABI (bindings/rhi.h). cint parameters match the C `int` declarations.
# ---------------------------------------------------------------------------

proc rhiUiFill*(cmds: ptr RhiCmd, index, maxCommands: cint, x, y, w, h: cint,
               rgb: uint32): cint {.exportc: "rhi_ui_fill", cdecl.} =
  cint(uiFill(cmds, int(index), int(maxCommands), int32(x), int32(y),
              int32(w), int32(h), rgb))

proc rhiUiBlend*(cmds: ptr RhiCmd, index, maxCommands: cint, x, y, w, h: cint,
                argb: uint32): cint {.exportc: "rhi_ui_blend", cdecl.} =
  cint(uiBlend(cmds, int(index), int(maxCommands), int32(x), int32(y),
               int32(w), int32(h), argb))

proc rhiUiText*(cmds: ptr RhiCmd, index, maxCommands: cint, x, y: cint,
               text: cstring, scale: cint,
               argb: uint32): cint {.exportc: "rhi_ui_text", cdecl.} =
  cint(uiText(cmds, int(index), int(maxCommands), int32(x), int32(y), text,
              int(scale), argb))

proc rhiUiTextWidth*(text: cstring, scale: cint): cint
  {.exportc: "rhi_ui_text_width", cdecl.} =
  cint(uiTextWidth(text, int(scale)))

proc rhiUiTextHeight*(scale: cint): cint
  {.exportc: "rhi_ui_text_height", cdecl.} =
  cint(uiTextHeight(int(scale)))
