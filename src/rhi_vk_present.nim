## Presentation for the Vulkan 2D backend: finish the frame and read the
## framebuffer back to host memory.
##
## Nim port of src/vk/present.c. The headless path is the default for tests;
## bvk_end_frame itself presents on the swapchain when a surface is attached
## (see the device module), so this entry point stays the same.
##
## The C symbol name is preserved for bindings/rhi.h consumers.

proc bvkEndFrame(framebufferId: cint): cint
  {.importc: "bvk_end_frame", cdecl.}
proc bvkReadPixels(dst: pointer, outWidth, outHeight: ptr cint): cint
  {.importc: "bvk_read_pixels", cdecl.}

proc bvkPresentHeadless*(framebufferId: cint, dst: pointer, outWidth,
                         outHeight: ptr cint): cint
  {.exportc: "bvk_present_headless", cdecl.} =
  if dst == nil or outWidth == nil or outHeight == nil:
    return 0
  # Convention shared with the device: 1 = success, 0 = failure.
  if bvkEndFrame(framebufferId) == 0:
    return 0
  bvkReadPixels(dst, outWidth, outHeight)
