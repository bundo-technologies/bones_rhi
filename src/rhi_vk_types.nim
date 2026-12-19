## Shared types of the Vulkan 2D backend (src/vk/device.h + stream.c).
##
## Layouts are ABI: the command stream writes BvkVertex records that the
## device uploads as vertex buffers, so the 20-byte layout is asserted here.

type
  BvkVertex* = object
    ## pos in pixels, top-left origin; UV in 16.16 fixed point; tint 0xAARRGGBB.
    x*, y*: int32
    u*, v*: int32
    color*: uint32

static:
  doAssert sizeof(BvkVertex) == 20, "BvkVertex must stay 20 bytes"

const
  ## The device reserves this head of the host arena; stream.c gets the tail.
  BvkDeviceArenaBytes* = 4'u32 * 1024'u32 * 1024'u32

  BvkMaxCommands* = 8192
  BvkVertCapacity* = BvkMaxCommands * 6

  ## Fixed 2D kinds carried by RhiCmd.kind (low byte).
  BvkKindFillRect* = 1'u32
  BvkKindTexturedQuad* = 2'u32
  BvkKindBlendRect* = 3'u32
  BvkKindTexturedQuadUi* = 4'u32
  BvkKindTexturedQuadAlpha* = 5'u32
  BvkKindSetClip* = 6'u32
  BvkKindResetClip* = 7'u32
