## RSX backend: thin bindings for the C implementation in
## `src/backends/rsx/`. Every wrapper is a direct C call.

proc bones_rhi_init(width, height: cint, hostArena: pointer,
                    arenaSize: cint): cint
  {.importc: "bones_rhi_init", cdecl.}
proc bones_rhi_shutdown() {.importc: "bones_rhi_shutdown", cdecl.}
proc bones_rhi_get_resolution(width, height: ptr cint): cint
  {.importc: "bones_rhi_get_resolution", cdecl.}
proc bones_rhi_add_framebuffer(id, width, height: cint): cint
  {.importc: "bones_rhi_add_framebuffer", cdecl.}
proc bones_rhi_flip(id: cint) {.importc: "bones_rhi_flip", cdecl.}
proc bones_rhi_begin_frame() {.importc: "bones_rhi_begin_frame", cdecl.}
proc bones_rhi_bind_framebuffer(id: cint)
  {.importc: "bones_rhi_bind_framebuffer", cdecl.}
proc bones_rhi_clear(rgb: uint32) {.importc: "bones_rhi_clear", cdecl.}
proc bones_rhi_draw(cmds: ptr RhiCmd, count: cint): cint
  {.importc: "bones_rhi_draw", cdecl.}
proc bones_rhi_present(id: cint): cint
  {.importc: "bones_rhi_present", cdecl.}
proc bones_rhi_set_presentation_hz(hz: cint): cint
  {.importc: "bones_rhi_set_presentation_hz", cdecl.}
proc bones_rhi_set_texture_slot(slot, width, height: cint, rgba: pointer): cint
  {.importc: "bones_rhi_set_texture_slot", cdecl.}
proc bones_rhi_clear_texture_slot(slot: cint)
  {.importc: "bones_rhi_clear_texture_slot", cdecl.}
proc bones_rhi_ui_fill(cmds: ptr RhiCmd, index, maxCommands: cint,
                       x, y, w, h: cint, rgb: uint32): cint
  {.importc: "bones_rhi_ui_fill", cdecl.}
proc bones_rhi_ui_blend(cmds: ptr RhiCmd, index, maxCommands: cint,
                        x, y, w, h: cint, argb: uint32): cint
  {.importc: "bones_rhi_ui_blend", cdecl.}
proc bones_rhi_ui_text(cmds: ptr RhiCmd, index, maxCommands: cint,
                       x, y: cint, text: cstring, scale: cint,
                       argb: uint32): cint
  {.importc: "bones_rhi_ui_text", cdecl.}
proc bones_rhi_ui_text_width(text: cstring, scale: cint): cint
  {.importc: "bones_rhi_ui_text_width", cdecl.}
proc bones_rhi_ui_text_height(scale: cint): cint
  {.importc: "bones_rhi_ui_text_height", cdecl.}
proc bones_rhi_stats(stats: ptr RhiStats)
  {.importc: "bones_rhi_stats", cdecl.}
proc bones_rhi_last_error(): cint
  {.importc: "bones_rhi_last_error", cdecl.}

proc rhiInit*(width, height: int, hostArena: pointer, arenaSize: int): bool =
  bones_rhi_init(cint(width), cint(height), hostArena, cint(arenaSize)) != 0

proc rhiShutdown*() =
  bones_rhi_shutdown()

proc rhiGetResolution*(width, height: var int): bool =
  var w, h: cint
  result = bones_rhi_get_resolution(addr w, addr h) != 0
  width = int(w)
  height = int(h)

proc rhiAddFramebuffer*(id, width, height: int): bool =
  bones_rhi_add_framebuffer(cint(id), cint(width), cint(height)) != 0

proc rhiFlip*(id: int) =
  bones_rhi_flip(cint(id))

proc rhiBeginFrame*() =
  bones_rhi_begin_frame()

proc rhiBindFramebuffer*(id: int) =
  bones_rhi_bind_framebuffer(cint(id))

proc rhiClear*(rgb: uint32) =
  bones_rhi_clear(rgb)

proc rhiDraw*(cmds: ptr RhiCmd, count: int): int =
  int(bones_rhi_draw(cmds, cint(count)))

proc rhiPresent*(id: int): bool =
  bones_rhi_present(cint(id)) != 0

proc rhiSetPresentationHz*(hz: int): bool =
  bones_rhi_set_presentation_hz(cint(hz)) != 0

proc rhiSetTextureSlot*(slot, width, height: int, rgba: pointer): bool =
  bones_rhi_set_texture_slot(cint(slot), cint(width), cint(height), rgba) != 0

proc rhiClearTextureSlot*(slot: int) =
  bones_rhi_clear_texture_slot(cint(slot))

proc rhiStats*(): RhiStats =
  bones_rhi_stats(addr result)

proc rhiLastError*(): RhiError =
  cast[RhiError](bones_rhi_last_error())

proc uiFill*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
             rgb: uint32): int =
  int(bones_rhi_ui_fill(cmds, cint(index), cint(maxCommands),
                        cint(x), cint(y), cint(w), cint(h), rgb))

proc uiBlend*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
              argb: uint32): int =
  int(bones_rhi_ui_blend(cmds, cint(index), cint(maxCommands),
                         cint(x), cint(y), cint(w), cint(h), argb))

proc uiText*(cmds: ptr RhiCmd, index, maxCommands: int, x, y: int32,
             text: cstring, scale: int, argb: uint32): int =
  int(bones_rhi_ui_text(cmds, cint(index), cint(maxCommands),
                        cint(x), cint(y), text, cint(scale), argb))

proc uiTextWidth*(text: cstring, scale: int): int =
  int(bones_rhi_ui_text_width(text, cint(scale)))

proc uiTextHeight*(scale: int): int =
  int(bones_rhi_ui_text_height(cint(scale)))
