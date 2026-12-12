## Headless backend: records the command stream so tests can assert command
## order and contents without a GPU. Used with `-d:bonesRhiNull`.

var
  nullStats: RhiStats
  nullCmds: seq[RhiCmd]
  nullError: RhiError
  nullWidth, nullHeight: int
  nullFramebuffers: array[4, bool]
  nullTextures: array[RhiTextureSlots, bool]

proc rhiInit*(width, height: int, hostArena: pointer, arenaSize: int): bool =
  nullStats = RhiStats()
  nullCmds.setLen(0)
  nullError = reOk
  nullWidth = width
  nullHeight = height
  for i in 0 ..< nullFramebuffers.len:
    nullFramebuffers[i] = false
  for i in 0 ..< nullTextures.len:
    nullTextures[i] = false
  true

proc rhiShutdown*() =
  discard

proc rhiGetResolution*(width, height: var int): bool =
  width = nullWidth
  height = nullHeight
  width > 0 and height > 0

proc rhiAddFramebuffer*(id, width, height: int): bool =
  if id < 0 or id >= nullFramebuffers.len:
    nullError = reFramebuffer
    return false
  nullFramebuffers[id] = true
  true

proc rhiFlip*(id: int) =
  discard

proc rhiBeginFrame*() =
  discard

proc rhiBindFramebuffer*(id: int) =
  discard

proc rhiClear*(rgb: uint32) =
  discard

proc rhiDraw*(cmds: ptr RhiCmd, count: int): int =
  if count <= 0 or cmds.isNil:
    return 0
  nullStats.submitted += int32(count)
  let room = RhiMaxCommands - nullCmds.len
  let taken = min(count, room)
  if taken < count:
    nullStats.dropped += int32(count - taken)
    nullError = reOverflow
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  for i in 0 ..< taken:
    nullCmds.add table[i]
  nullStats.drawn += int32(taken)
  taken

proc rhiPresent*(id: int): bool =
  true

proc rhiSetPresentationHz*(hz: int): bool =
  hz == 30 or hz == 60

proc rhiSetTextureSlot*(slot, width, height: int, rgba: pointer): bool =
  if slot < 0 or slot >= RhiTextureSlots or width <= 0 or height <= 0 or rgba.isNil:
    nullError = reTexture
    return false
  if not nullTextures[slot]:
    nullStats.textures += 1
  nullTextures[slot] = true
  true

proc rhiClearTextureSlot*(slot: int) =
  if slot >= 0 and slot < RhiTextureSlots and nullTextures[slot]:
    nullTextures[slot] = false
    nullStats.textures -= 1

proc rhiStats*(): RhiStats =
  nullStats

proc rhiLastError*(): RhiError =
  nullError

proc rhiRecordedCommands*(): seq[RhiCmd] =
  ## Test helper: the commands accepted since the last init.
  result = nullCmds

proc rhiResetRecorded*() =
  nullCmds.setLen(0)

# Text is geometry. The headless backend only needs a stable metric so views
# and tests agree on layout; the real glyph shapes come from the PS3 backend.
const
  NullGlyphWidth = 8
  NullGlyphHeight = 14

proc uiFill*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
             rgb: uint32): int =
  if index >= maxCommands:
    nullError = reOverflow
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  table[index] = RhiCmd(kind: RhiKindFillRect, x: x, y: y, w: w, h: h,
                        color: rgb and 0x00FFFFFF'u32)
  index + 1

proc uiBlend*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
              argb: uint32): int =
  if index >= maxCommands:
    nullError = reOverflow
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  table[index] = RhiCmd(kind: RhiKindBlendRect, x: x, y: y, w: w, h: h,
                        color: argb)
  index + 1

proc uiText*(cmds: ptr RhiCmd, index, maxCommands: int, x, y: int32,
             text: cstring, scale: int, argb: uint32): int =
  if text.isNil or scale <= 0:
    return index
  let table = cast[ptr UncheckedArray[RhiCmd]](cmds)
  var cx = x
  var idx = index
  var i = 0
  while text[i] != '\0':
    if idx >= maxCommands:
      nullError = reOverflow
      return idx
    table[idx] = RhiCmd(kind: RhiKindBlendRect, x: cx,
                        y: y, w: int32(NullGlyphWidth * scale),
                        h: int32(NullGlyphHeight * scale), color: argb)
    inc idx
    cx += int32(NullGlyphWidth * scale)
    inc i
  idx

proc uiTextWidth*(text: cstring, scale: int): int =
  if text.isNil:
    return 0
  var count = 0
  var i = 0
  while text[i] != '\0':
    inc count
    inc i
  count * NullGlyphWidth * max(1, scale)

proc uiTextHeight*(scale: int): int =
  NullGlyphHeight * max(1, scale)
