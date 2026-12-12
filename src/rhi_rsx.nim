## RSX backend: thin bindings for the C implementation in
## `src/backends/rsx/`. Every wrapper is a direct C call.

proc rhi_init(width, height: cint, hostArena: pointer,
                    arenaSize: cint): cint
  {.importc: "rhi_init", cdecl.}
proc rhi_shutdown() {.importc: "rhi_shutdown", cdecl.}
proc rhi_get_resolution(width, height: ptr cint): cint
  {.importc: "rhi_get_resolution", cdecl.}
proc rhi_add_framebuffer(id, width, height: cint): cint
  {.importc: "rhi_add_framebuffer", cdecl.}
proc rhi_flip(id: cint) {.importc: "rhi_flip", cdecl.}
proc rhi_begin_frame() {.importc: "rhi_begin_frame", cdecl.}
proc rhi_bind_framebuffer(id: cint)
  {.importc: "rhi_bind_framebuffer", cdecl.}
proc rhi_clear(rgb: uint32) {.importc: "rhi_clear", cdecl.}
proc rhi_draw(cmds: ptr RhiCmd, count: cint): cint
  {.importc: "rhi_draw", cdecl.}
proc rhi_present(id: cint): cint
  {.importc: "rhi_present", cdecl.}
proc rhi_set_presentation_hz(hz: cint): cint
  {.importc: "rhi_set_presentation_hz", cdecl.}
proc rhi_set_texture_slot(slot, width, height: cint, rgba: pointer): cint
  {.importc: "rhi_set_texture_slot", cdecl.}
proc rhi_clear_texture_slot(slot: cint)
  {.importc: "rhi_clear_texture_slot", cdecl.}
proc rhi_ui_fill(cmds: ptr RhiCmd, index, maxCommands: cint,
                       x, y, w, h: cint, rgb: uint32): cint
  {.importc: "rhi_ui_fill", cdecl.}
proc rhi_ui_blend(cmds: ptr RhiCmd, index, maxCommands: cint,
                        x, y, w, h: cint, argb: uint32): cint
  {.importc: "rhi_ui_blend", cdecl.}
proc rhi_ui_text(cmds: ptr RhiCmd, index, maxCommands: cint,
                       x, y: cint, text: cstring, scale: cint,
                       argb: uint32): cint
  {.importc: "rhi_ui_text", cdecl.}
proc rhi_ui_text_width(text: cstring, scale: cint): cint
  {.importc: "rhi_ui_text_width", cdecl.}
proc rhi_ui_text_height(scale: cint): cint
  {.importc: "rhi_ui_text_height", cdecl.}
proc rhi_stats(stats: ptr RhiStats)
  {.importc: "rhi_stats", cdecl.}
proc rhi_last_error(): cint
  {.importc: "rhi_last_error", cdecl.}

proc rhiInit*(width, height: int, hostArena: pointer, arenaSize: int): bool =
  rhi_init(cint(width), cint(height), hostArena, cint(arenaSize)) != 0

proc rhiShutdown*() =
  rhi_shutdown()

proc rhiGetResolution*(width, height: var int): bool =
  var w, h: cint
  result = rhi_get_resolution(addr w, addr h) != 0
  width = int(w)
  height = int(h)

proc rhiAddFramebuffer*(id, width, height: int): bool =
  rhi_add_framebuffer(cint(id), cint(width), cint(height)) != 0

proc rhiFlip*(id: int) =
  rhi_flip(cint(id))

proc rhiBeginFrame*() =
  rhi_begin_frame()

proc rhiBindFramebuffer*(id: int) =
  rhi_bind_framebuffer(cint(id))

proc rhiClear*(rgb: uint32) =
  rhi_clear(rgb)

proc rhiDraw*(cmds: ptr RhiCmd, count: int): int =
  int(rhi_draw(cmds, cint(count)))

proc rhiPresent*(id: int): bool =
  rhi_present(cint(id)) != 0

proc rhiSetPresentationHz*(hz: int): bool =
  rhi_set_presentation_hz(cint(hz)) != 0

proc rhiSetTextureSlot*(slot, width, height: int, rgba: pointer): bool =
  rhi_set_texture_slot(cint(slot), cint(width), cint(height), rgba) != 0

proc rhiClearTextureSlot*(slot: int) =
  rhi_clear_texture_slot(cint(slot))

proc rhiStats*(): RhiStats =
  rhi_stats(addr result)

proc rhiLastError*(): RhiError =
  cast[RhiError](rhi_last_error())

proc uiFill*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
             rgb: uint32): int =
  int(rhi_ui_fill(cmds, cint(index), cint(maxCommands),
                        cint(x), cint(y), cint(w), cint(h), rgb))

proc uiBlend*(cmds: ptr RhiCmd, index, maxCommands: int, x, y, w, h: int32,
              argb: uint32): int =
  int(rhi_ui_blend(cmds, cint(index), cint(maxCommands),
                         cint(x), cint(y), cint(w), cint(h), argb))

proc uiText*(cmds: ptr RhiCmd, index, maxCommands: int, x, y: int32,
             text: cstring, scale: int, argb: uint32): int =
  int(rhi_ui_text(cmds, cint(index), cint(maxCommands),
                        cint(x), cint(y), text, cint(scale), argb))

proc uiTextWidth*(text: cstring, scale: int): int =
  int(rhi_ui_text_width(text, cint(scale)))

proc uiTextHeight*(scale: int): int =
  int(rhi_ui_text_height(cint(scale)))
