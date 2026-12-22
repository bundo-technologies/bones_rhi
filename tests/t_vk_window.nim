## Host checks for the Vulkan 2D present path (X11 surface + swapchain).
##
## Nim replacement for tools/window_test.c's present half: opens an X11
## window, attaches it to the Vulkan backend, draws through the real command
## stream for several frames (60 Hz and 30 Hz), captures the presented image
## and detaches again. Skips with exit 0 when there is no DISPLAY or no
## Vulkan surface support.

import std/os

import rhi_types
import rhi_core
import rhi_vk
import rhi_vk_stream
import rhi_vk_device
import rhi_vk_present

{.passL: "-lX11".}

type
  Display {.importc: "Display", header: "<X11/Xlib.h>",
            incompleteStruct.} = object

proc XOpenDisplay(name: cstring): ptr Display
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XDefaultScreen(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XRootWindow(d: ptr Display, screen: cint): culong
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XCreateSimpleWindow(d: ptr Display, parent: culong, x, y: cint,
                         width, height, borderWidth: cuint,
                         border: culong, background: culong): culong
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XMapWindow(d: ptr Display, w: culong): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XFlush(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XDestroyWindow(d: ptr Display, w: culong): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}
proc XCloseDisplay(d: ptr Display): cint
  {.importc, header: "<X11/Xlib.h>", cdecl.}

# C ABI of the Nim backend (bindings/rhi.h + src/vk/device.h).
type
  BvkVertex {.bycopy.} = object
    x, y, u, v: int32
    color: uint32
  BvkNativeWindow {.bycopy.} = object
    display: pointer
    window: culong
  BvkSurfaceStats {.bycopy.} = object
    swapchainCreates, outOfDate, suboptimal, presents, swapchainFormat,
      refreshUs, paceDelayUs: cint

proc bvkInit(width, height: cint, arena: pointer, arenaSize: csize_t): cint
  {.importc: "bvk_init", cdecl.}
proc bvkShutdown() {.importc: "bvk_shutdown", cdecl.}
proc bvkAttachSurface(native: ptr BvkNativeWindow, width, height: cint): cint
  {.importc: "bvk_attach_surface", cdecl.}
proc bvkDetachSurface() {.importc: "bvk_detach_surface", cdecl.}
proc bvkBeginFrame(clearRgb: uint32): cint
  {.importc: "bvk_begin_frame", cdecl.}
proc bvkEndFrame(framebufferId: cint): cint
  {.importc: "bvk_end_frame", cdecl.}
proc bvkDrawBatch(kind: uint32, slot: cint, scissor: ptr cint,
                  verts: ptr BvkVertex, vertCount: cint): cint
  {.importc: "bvk_draw_batch", cdecl.}
proc bvkTextureSlotSet(slot, width, height: cint, argb: pointer): cint
  {.importc: "bvk_texture_slot_set", cdecl.}
proc bvkAddFramebuffer(id, width, height: cint): cint
  {.importc: "rhi_add_framebuffer", cdecl.}
proc bvkPresent(id: cint): cint {.importc: "rhi_present", cdecl.}
proc bvkPresentationHz(hz: cint): cint
  {.importc: "rhi_set_presentation_hz", cdecl.}
proc bvkSurfaceStats(stats: ptr BvkSurfaceStats)
  {.importc: "bvk_surface_stats", cdecl.}
proc bvkPresentCapture(framebufferId: cint, dst: pointer, outWidth,
                       outHeight: ptr cint): cint
  {.importc: "bvk_present_capture", cdecl.}
proc bvkRhiDraw(cmds: ptr RhiCmd, count: cint): cint
  {.importc: "rhi_draw", cdecl.}

let display = XOpenDisplay(nil)
if display == nil:
  echo "t_vk_window: SKIP (no DISPLAY)"
  quit(0)
let screen = XDefaultScreen(display)
let root = XRootWindow(display, screen)
let window = XCreateSimpleWindow(display, root, 0, 0, 160, 120, 0, 0, 0)
doAssert window != 0
discard XMapWindow(display, window)
discard XFlush(display)

const
  Width = 160
  Height = 120
  ArenaSize = 32 * 1024 * 1024

let arena = alloc0(ArenaSize)
doAssert bvkInit(cint(Width), cint(Height), arena,
                 csize_t(ArenaSize div 2)) == 1
doAssert bvkStreamInit(cint(Width), cint(Height),
                       cast[pointer](cast[uint](arena) + uint(ArenaSize div 2)),
                       csize_t(ArenaSize div 2)) == 1

var native = BvkNativeWindow(display: display, window: window)
if bvkAttachSurface(addr native, 0, 0) == 0:
  echo "t_vk_window: SKIP (no Vulkan X11 surface support)"
  bvkShutdown()
  discard XDestroyWindow(display, window)
  discard XCloseDisplay(display)
  quit(0)

doAssert bvkAddFramebuffer(0, cint(Width), cint(Height)) == 1

# A 2x2 white atlas and a short command stream: one fill, one textured quad.
var texels = [0xFFFFFFFF'u32, 0xFFFFFFFF'u32, 0xFFFFFFFF'u32, 0xFFFFFFFF'u32]
doAssert bvkTextureSlotSet(0, 2, 2, addr texels[0]) == 1

var commands: array[8, RhiCmd]
commands[0] = RhiCmd(kind: RhiKindFillRect, x: 0, y: 0, w: Width, h: Height,
                     color: 0x00203040'u32)
commands[1] = RhiCmd(kind: rhiWithSlot(RhiKindTexturedQuad, 0), x: 8, y: 8,
                     w: 64, h: 48, u0: 0, v0: 0, u1: 65536, v1: 65536,
                     color: 0xFFFFFFFF'u32)

proc runFrame(clear: uint32) =
  doAssert bvkBeginFrame(clear) == 1
  bvkStreamBeginFrame()
  doAssert bvkRhiDraw(addr commands[0], cint(commands.len)) == commands.len
  doAssert bvkEndFrame(0) == 1
  doAssert bvkPresent(0) == 1

# 60 Hz frames: the swapchain is created on attach and paced on vblank.
for i in 0 ..< 6:
  runFrame(0x00101010'u32)

var stats: BvkSurfaceStats
bvkSurfaceStats(addr stats)
doAssert stats.swapchainCreates >= 1
doAssert stats.presents >= 1
echo "t_vk_window: swapchain format ", stats.swapchainFormat,
     ", presents ", stats.presents, ", refresh ", stats.refreshUs, "us"

# Capture what the window shows: the fill was 0x203040 in the top-left frame.
var captured: array[Width * Height * 4, uint8]
var outW, outH: cint
if bvkPresentCapture(0, addr captured[0], addr outW, addr outH) == 1:
  doAssert int(outW) == Width and int(outH) == Height
  # The top-left pixel is the fill colour (R=0x20, G=0x30, B=0x40) unless the
  # swapchain stores BGRA, in which case the bytes are swapped.
  echo "t_vk_window: captured top-left ", captured[0], " ", captured[1], " ",
       captured[2], " ", captured[3], " format ", stats.swapchainFormat
  doAssert not (captured[0] == 0 and captured[1] == 0 and captured[2] == 0),
    "captured image is black"
else:
  echo "t_vk_window: capture not supported on this surface"

# 30 Hz mode still presents (every second display frame) and returns.
doAssert bvkPresentationHz(30) == 1
for i in 0 ..< 6:
  runFrame(0x00000000'u32)
doAssert bvkPresentationHz(60) == 1

bvkSurfaceStats(addr stats)
doAssert stats.presents >= 12
echo "t_vk_window: presents after 30/60 Hz switch ", stats.presents

# The core layer presents through the same swapchain/device.
block corePresent:
  let coreDevice = createVulkanCoreDevice()
  doAssert uint32(coreDevice) != 0
  var coreTexels = [0xFFFFFFFF'u32, 0xFFFFFFFF'u32,
                    0xFFFFFFFF'u32, 0xFFFFFFFF'u32]
  let coreTexture = createTexture(coreDevice, TextureDesc(
    width: 2, height: 2, format: fmtR8G8B8A8Unorm, usage: uint32(tuSampled),
    minFilter: fNearest, magFilter: fNearest, wrap: wmClampToEdge,
    sampleCount: 1), addr coreTexels[0])
  doAssert uint32(coreTexture) != 0
  doAssert present(coreDevice, coreTexture)
  destroyTexture(coreTexture)
  destroyDevice(coreDevice)
  echo "t_vk_window: core present OK"

bvkDetachSurface()
bvkShutdown()
dealloc(arena)
discard XDestroyWindow(display, window)
discard XCloseDisplay(display)
echo "t_vk_window: Vulkan 2D present checks OK"
