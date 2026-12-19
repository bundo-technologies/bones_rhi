## Checks for the Nim port of the shared UI layer (src/rhi_ui.nim).
##
## The port was validated command-by-command against the C src/ui.c: for every
## ASCII glyph, several strings and scales -1..3, the 2173-line command dump is
## identical. This suite keeps the invariants that must not regress, without
## depending on the C file (which stays in the tree while the C backends that
## compile it are still around).

import bones_rhi
import rhi_ui

var cmds: array[512, RhiCmd]

block primitives:
  var n = 0
  n = rhi_ui.uiFill(addr cmds[0], n, cmds.len, 1, 2, 3, 4, 0x00ABCDEF'u32)
  doAssert n == 1
  doAssert cmds[0].kind == RhiKindFillRect
  doAssert (cmds[0].x, cmds[0].y, cmds[0].w, cmds[0].h) ==
    (1'i32, 2'i32, 3'i32, 4'i32)
  doAssert cmds[0].color == 0x00ABCDEF'u32
  doAssert (cmds[0].u0, cmds[0].v0, cmds[0].u1, cmds[0].v1) ==
    (0'i32, 0'i32, 0'i32, 0'i32)
  # Zero or negative extents are rejected, the index is untouched.
  doAssert rhi_ui.uiFill(addr cmds[0], n, cmds.len, 0, 0, 0, 4, 0) == n
  doAssert rhi_ui.uiFill(addr cmds[0], n, cmds.len, 0, 0, 4, 0, 0) == n
  n = rhi_ui.uiBlend(addr cmds[0], n, cmds.len, 5, 6, 7, 8, 0x80336699'u32)
  doAssert n == 2 and cmds[1].kind == RhiKindBlendRect
  doAssert cmds[1].color == 0x80336699'u32
  # A full buffer is a no-op.
  doAssert rhi_ui.uiBlend(addr cmds[0], cmds.len, cmds.len, 0, 0, 1, 1, 0) ==
    cmds.len

block metrics:
  # The baked face's true advances: 'A' 9, 'B' 9, space 4, '?' 8.
  doAssert rhi_ui.uiTextWidth("AB".cstring, 1) == 18
  doAssert rhi_ui.uiTextWidth("AB".cstring, 2) == 36
  doAssert rhi_ui.uiTextWidth("".cstring, 2) == 0
  doAssert rhi_ui.uiTextWidth(cstring(nil), 2) == 0
  doAssert rhi_ui.uiTextWidth("A B".cstring, 1) == 22
  # Scale clamps to 1 for 0 and negatives.
  doAssert rhi_ui.uiTextWidth("AB".cstring, 0) == 18
  doAssert rhi_ui.uiTextWidth("AB".cstring, -3) == 18
  doAssert rhi_ui.uiTextHeight(0) == 14
  doAssert rhi_ui.uiTextHeight(2) == 28

block textGeometry:
  let n = rhi_ui.uiText(addr cmds[0], 0, cmds.len, 10, 20, "Ag".cstring, 2,
                       0xFFFFFFFF'u32)
  doAssert n > 0
  for i in 0 ..< n:
    doAssert cmds[i].kind == RhiKindBlendRect
    doAssert cmds[i].x >= 10 and cmds[i].y >= 20
    doAssert cmds[i].y + cmds[i].h <= 20 + rhi_ui.uiTextHeight(2)
    doAssert cmds[i].color == 0xFFFFFFFF'u32
  # The same string shifted by the reported width is the same quads shifted.
  let m = rhi_ui.uiText(addr cmds[0], n, cmds.len,
                       int32(10 + rhi_ui.uiTextWidth("Ag".cstring, 2)),
                       20, "Ag".cstring, 2, 0xFFFFFFFF'u32)
  doAssert m - n == n
  for k in 0 ..< n:
    doAssert cmds[n + k].x == cmds[k].x + rhi_ui.uiTextWidth("Ag".cstring, 2)
    doAssert cmds[n + k].y == cmds[k].y
    doAssert cmds[n + k].w == cmds[k].w
    doAssert cmds[n + k].h == cmds[k].h
  # Bounded output stops exactly at maxCommands.
  doAssert rhi_ui.uiText(addr cmds[0], 0, 3, 0, 0, "Hello".cstring, 1,
                        0xFFFFFFFF'u32) == 3
  # Non-positive scale is clamped, not skipped.
  doAssert rhi_ui.uiText(addr cmds[0], 0, cmds.len, 0, 0, "A".cstring, 0,
                        0xFFFFFFFF'u32) > 0

block cAbi:
  # The exported C entry points keep the bindings/rhi.h behaviour.
  var buffer: array[16, RhiCmd]
  doAssert rhiUiFill(addr buffer[0], 0, 16, 2, 3, 4, 5, 0x00123456'u32) == 1
  doAssert buffer[0].kind == RhiKindFillRect
  doAssert rhiUiBlend(addr buffer[0], 1, 16, 0, 0, 2, 3, 0x80000000'u32) == 2
  doAssert rhiUiTextWidth("AB".cstring, 1) == 18
  doAssert rhiUiTextHeight(1) == 14
  doAssert rhiUiText(addr buffer[0], 0, 2, 0, 0, "AB".cstring, 1,
                     0xFFFFFFFF'u32) == 2

echo "bones_rhi: UI layer checks OK"
