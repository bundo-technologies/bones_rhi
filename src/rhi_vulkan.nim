## Vulkan backend: the implementation is in Nim.
##
## `rhi_vk_device.nim` is the device/resources/frame/present half (port of
## src/vk/device.c), `rhi_vk_stream.nim` the command-stream translation (port
## of src/vk/stream.c), `rhi_vk_present.nim` the headless present entry point
## and `rhi_ui.nim` the shared UI/text generators. The C symbols declared in
## bindings/rhi.h are exported by those modules, so the host-facing ABI is
## unchanged; the wrappers below keep the Nim API and the surface helpers.
##
## Selected with `-d:bonesRhiVulkan`. Nothing here links a C backend.

import rhi_vk_device
import rhi_vk_present
import rhi_vk_stream
import rhi_ui

export rhi_ui

proc cRhiInit(width, height: cint, hostArena: pointer,
              arenaSize: cint): cint
  {.importc: "rhi_init", cdecl.}
proc cRhiShutdown() {.importc: "rhi_shutdown", cdecl.}
proc cRhiGetResolution(width, height: ptr cint): cint
  {.importc: "rhi_get_resolution", cdecl.}
proc cRhiAddFramebuffer(id, width, height: cint): cint
  {.importc: "rhi_add_framebuffer", cdecl.}
proc cRhiFlip(id: cint) {.importc: "rhi_flip", cdecl.}
proc cRhiBeginFrame(): cint {.importc: "rhi_begin_frame", cdecl.}
proc cRhiBindFramebuffer(id: cint)
  {.importc: "rhi_bind_framebuffer", cdecl.}
proc cRhiClear(rgb: uint32) {.importc: "rhi_clear", cdecl.}
proc cRhiDraw(cmds: ptr RhiCmd, count: cint): cint
  {.importc: "rhi_draw", cdecl.}
proc cRhiPresent(id: cint): cint
  {.importc: "rhi_present", cdecl.}
proc cRhiSetPresentationHz(hz: cint): cint
  {.importc: "rhi_set_presentation_hz", cdecl.}
proc cRhiSetTextureSlot(slot, width, height: cint, rgba: pointer): cint
  {.importc: "rhi_set_texture_slot", cdecl.}
proc cRhiClearTextureSlot(slot: cint)
  {.importc: "rhi_clear_texture_slot", cdecl.}
proc cRhiStats(stats: ptr RhiStats)
  {.importc: "rhi_stats", cdecl.}
proc cRhiLastError(): cint
  {.importc: "rhi_last_error", cdecl.}

proc cBvkAttachSurface(native: ptr BvkNativeWindow, width, height: cint): cint
  {.importc: "bvk_attach_surface", cdecl.}
proc cBvkAttachVkSurface(surface: uint64, width, height: cint): cint
  {.importc: "bvk_attach_vk_surface", cdecl.}
proc cBvkDetachSurface() {.importc: "bvk_detach_surface", cdecl.}
proc cBvkInstance(): uint64 {.importc: "bvk_vk_instance", cdecl.}
proc cBvkSetInstanceExtensions(names: cstringArray, count: cint): cint
  {.importc: "bvk_set_instance_extensions", cdecl.}

proc rhiInit*(width, height: int, hostArena: pointer, arenaSize: int): bool =
  cRhiInit(cint(width), cint(height), hostArena, cint(arenaSize)) != 0

proc rhiShutdown*() =
  cRhiShutdown()

proc rhiGetResolution*(width, height: var int): bool =
  var w, h: cint
  result = cRhiGetResolution(addr w, addr h) != 0
  width = int(w)
  height = int(h)

proc rhiAddFramebuffer*(id, width, height: int): bool =
  cRhiAddFramebuffer(cint(id), cint(width), cint(height)) != 0

proc rhiFlip*(id: int) =
  cRhiFlip(cint(id))

proc rhiBeginFrame*() =
  discard cRhiBeginFrame()

proc rhiBindFramebuffer*(id: int) =
  cRhiBindFramebuffer(cint(id))

proc rhiClear*(rgb: uint32) =
  cRhiClear(rgb)

proc rhiDraw*(cmds: ptr RhiCmd, count: int): int =
  int(cRhiDraw(cmds, cint(count)))

proc rhiPresent*(id: int): bool =
  cRhiPresent(cint(id)) != 0

proc rhiSetPresentationHz*(hz: int): bool =
  cRhiSetPresentationHz(cint(hz)) != 0

proc rhiSetTextureSlot*(slot, width, height: int, rgba: pointer): bool =
  cRhiSetTextureSlot(cint(slot), cint(width), cint(height), rgba) != 0

proc rhiClearTextureSlot*(slot: int) =
  cRhiClearTextureSlot(cint(slot))

proc rhiAttachSurface*(display: pointer, window: uint,
                       width, height: int): bool =
  ## Binds an X11 window and starts presenting through it. `window` is the X11
  ## Window (xid); width/height <= 0 keep the resolution passed to rhiInit.
  ## Without a call like this the backend keeps running headless.
  var native = BvkNativeWindow(display: display, window: culong(window))
  cBvkAttachSurface(addr native, cint(width), cint(height)) != 0

proc rhiAttachVkSurface*(surface: uint64, width, height: int): bool =
  ## Attaches an already-created VkSurfaceKHR (passed as uint64, e.g. from
  ## SDL_Vulkan_CreateSurface). The backend never destroys it: the creator
  ## does, after rhiDetachSurface. The VkInstance to create it comes from
  ## rhiVkInstance.
  cBvkAttachVkSurface(surface, cint(width), cint(height)) != 0

proc rhiSetInstanceExtensions*(names: openArray[string]): bool =
  ## Declares extra Vulkan instance extensions, additive to the backend's own.
  ## Call BEFORE rhiInit: the instance is created inside it. Typical use is the
  ## list from SDL_Vulkan_GetInstanceExtensions. Names the loader does not
  ## offer are ignored with a log.
  var cnames = newSeq[cstring](names.len)
  for i in 0 ..< names.len:
    cnames[i] = names[i].cstring
  cBvkSetInstanceExtensions(
    (if cnames.len > 0: cast[cstringArray](addr cnames[0]) else: nil),
    cint(cnames.len)) != 0

proc rhiVkInstance*(): uint64 =
  ## Current VkInstance as uint64 (0 before init / after shutdown), for hosts
  ## that create their own surface.
  cBvkInstance()

proc rhiDetachSurface*() =
  ## Back to the headless offscreen path; the readback stays valid.
  cBvkDetachSurface()

proc rhiStats*(): RhiStats =
  cRhiStats(addr result)

proc rhiLastError*(): RhiError =
  cast[RhiError](cRhiLastError())
