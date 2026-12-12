## Headless checks for bones_rhi: ABI layout, slot encoding, command budget
## and text metrics. Run with `nimble test`.

import bones_rhi
import bones_rhi/text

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

echo "bones_rhi: foundation checks OK"
