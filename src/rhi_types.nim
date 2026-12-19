## Shared 2D contract types, constants and slot encoding.
##
## Extracted from bones_rhi.nim so backend modules (rhi_ui, rhi_rsx, ...) can
## import the contract without importing the API module that includes them.
## bones_rhi re-exports everything here, so existing callers are unchanged.

const
  RhiMaxCommands* = 8192
  RhiTextureSlots* = 15
  RhiSceneSlot* = 0
  RhiUiSlot* = 1
  RhiSlotShift* = 8

  RhiKindFillRect* = 1'u32
  RhiKindTexturedQuad* = 2'u32
  RhiKindBlendRect* = 3'u32
  RhiKindTexturedQuadUi* = 4'u32
  RhiKindTexturedQuadAlpha* = 5'u32
  RhiKindSetClip* = 6'u32
  RhiKindResetClip* = 7'u32

type
  RhiCmd* = object
    ## 40-byte command; the layout is shared with every backend.
    kind*: uint32
    x*, y*, w*, h*: int32
    u0*, v0*, u1*, v1*: int32
    color*: uint32

  RhiStats* = object
    ## Fixed 20-byte layout (five int32); see bindings/rhi.h.
    submitted*: int32
    drawn*: int32
    dropped*: int32
    textures*: int32
    arenaBytes*: int32

  RhiError* = enum
    reOk = 0
    reInit = 1
    reFramebuffer = 2
    rePresent = 3
    reTexture = 4
    reOverflow = 5

static:
  doAssert sizeof(RhiCmd) == 40, "RhiCmd must stay 40 bytes (C ABI)"
  doAssert sizeof(RhiStats) == 20, "RhiStats must stay 20 bytes (C ABI)"

proc rhiWithSlot*(kind: uint32, slot: int): uint32 =
  ## Encodes a texture slot in a command kind; slot -1 means "backend default".
  if slot < 0:
    kind
  else:
    kind or (uint32(slot + 1) shl RhiSlotShift)

proc rhiKind*(kind: uint32): uint32 =
  kind and 0xFF'u32

proc rhiCmdSlot*(kind: uint32): int =
  int(kind shr RhiSlotShift) - 1
