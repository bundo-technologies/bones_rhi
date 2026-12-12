## Software reference rasterizer for the bones_rhi 2D command stream.
##
## This is the oracle used to check a real backend: it implements
## docs/RHI_CONTRACT.md §2-§3 literally and never touches Vulkan or any GPU.
##
## - Integer pixel coordinates, top-left origin, y grows down.
## - Nearest sampling at texel centres: a destination pixel centre maps to
##   u = u0 + (u1 - u0) * (px + 0.5) / w and the texel is floor(u / 65536 * texW).
## - Fill writes the RGB opaquely (command alpha ignored).
## - Textured quads blend src-alpha with the tint multiplied into RGB.
## - Blend rects use the constant command alpha.
## - UI/alpha quads discard texels with alpha < 0.5 and blend with the constant
##   command alpha.
## - rhiSetClip/rhiResetClip drive a scissor that also clips fill rects.
## - Paint order is submission order; there is no depth or sorting.
##
## Divergence policy: comparing a backend against this oracle allows a 1-per-
## channel colour tolerance (GPU blend rounding), never a geometry difference.

import bones_rhi

type
  Texture* = object
    ## A8R8G8B8 atlas exactly as uploaded: words are 0xAARRGGBB
    ## (pitch = width * 4, same buffer the RSX backend hands over).
    width*, height*: int
    pixels*: seq[uint32]

  Framebuffer* = object
    width*, height*: int
    pixels*: seq[uint32]

proc initTexture*(width, height: int, pixels: seq[uint32]): Texture =
  doAssert width > 0 and height > 0
  doAssert pixels.len == width * height
  Texture(width: width, height: height, pixels: pixels)

proc initFramebuffer*(width, height: int, fill = 0xFF000000'u32): Framebuffer =
  doAssert width > 0 and height > 0
  var pixels = newSeq[uint32](width * height)
  for i in 0 ..< pixels.len: pixels[i] = fill
  Framebuffer(width: width, height: height, pixels: pixels)

proc pixel*(fb: Framebuffer, x, y: int): uint32 =
  fb.pixels[y * fb.width + x]

proc `[]`*(fb: Framebuffer, x, y: int): uint32 = fb.pixel(x, y)

proc `[]=`*(fb: var Framebuffer, x, y: int, value: uint32) =
  fb.pixels[y * fb.width + x] = value

proc channel(color: uint32, shift: int): int =
  int((color shr shift) and 0xFF'u32)

proc pack(a, r, g, b: int): uint32 =
  (uint32(clamp(a, 0, 255)) shl 24) or (uint32(clamp(r, 0, 255)) shl 16) or
    (uint32(clamp(g, 0, 255)) shl 8) or uint32(clamp(b, 0, 255))

proc blendSrcOver(dst, src: uint32): uint32 =
  ## Straight-alpha source-over with the 8-bit (x*255) convention.
  let sa = channel(src, 24)
  if sa == 255: return src
  if sa == 0: return dst
  let inv = 255 - sa
  pack(255,
       (channel(src, 16) * sa + channel(dst, 16) * inv) div 255,
       (channel(src, 8) * sa + channel(dst, 8) * inv) div 255,
       (channel(src, 0) * sa + channel(dst, 0) * inv) div 255)

proc blendConstant(dst, rgb: uint32, alpha: int): uint32 =
  ## Constant-alpha blend: dst * (1-a) + rgb * a.
  if alpha <= 0: return dst
  if alpha >= 255: return 0xFF000000'u32 or (rgb and 0x00FFFFFF'u32)
  let inv = 255 - alpha
  pack(255,
       (channel(rgb, 16) * alpha + channel(dst, 16) * inv) div 255,
       (channel(rgb, 8) * alpha + channel(dst, 8) * inv) div 255,
       (channel(rgb, 0) * alpha + channel(dst, 0) * inv) div 255)

proc mulRgb(texel, tint: uint32): uint32 =
  ## Multiplicative RGB tint that keeps the texel alpha.
  pack(channel(texel, 24),
       channel(texel, 16) * channel(tint, 16) div 255,
       channel(texel, 8) * channel(tint, 8) div 255,
       channel(texel, 0) * channel(tint, 0) div 255)

proc argbToRgba*(color: uint32): uint32 =
  ## 0xAARRGGBB logical colour -> RGBA8 memory word (bytes R,G,B,A).
  (color and 0xFF00FF00'u32) or ((color and 0xFF'u32) shl 16) or
    ((color shr 16) and 0xFF'u32)

proc rgbaToArgb*(word: uint32): uint32 =
  ## RGBA8 readback word -> 0xAARRGGBB (framebuffer bytes R,G,B,A on a
  ## little-endian host). The same repack as argbToRgba.
  argbToRgba(word)

proc sampleNearest*(tex: Texture, u, v: int32): uint32 =
  ## Stored 0xAARRGGBB texel under a 16.16 UV, clamped to the texture edges.
  if tex.width <= 0 or tex.height <= 0: return 0
  let tx = clamp(int((int64(u) * int64(tex.width)) div 65536), 0, tex.width - 1)
  let ty = clamp(int((int64(v) * int64(tex.height)) div 65536), 0, tex.height - 1)
  tex.pixels[ty * tex.width + tx]

proc sampleNearestF*(tex: Texture, u, v: float64): uint32 =
  ## Nearest sample for an interpolated (fractional) 16.16 UV.
  ##
  ## The backends convert u/65536 to float and let the rasterizer interpolate,
  ## so snapping the interpolated value to int32 before the texel divide is
  ## wrong: whenever the true coordinate sits within one fixed-point unit of a
  ## texel boundary, truncation samples the previous texel while the GPU samples
  ## the next one. `sampleNearest` above is kept for callers that only hold an
  ## integer UV.
  ##
  ## An exact boundary (u * width / 65536 integral) is an implementation-defined
  ## NEAREST tie; this oracle resolves it to the upper texel. Tests must not
  ## depend on tie pixels.
  if tex.width <= 0 or tex.height <= 0: return 0
  let tx = clamp(int(u * float64(tex.width) / 65536.0), 0, tex.width - 1)
  let ty = clamp(int(v * float64(tex.height) / 65536.0), 0, tex.height - 1)
  tex.pixels[ty * tex.width + tx]

proc rasterize*(cmds: openArray[RhiCmd], textures: openArray[Texture],
                width, height: int,
                clear = 0xFF000000'u32): Framebuffer =
  ## Runs the command stream through the contract into a fresh framebuffer.
  result = initFramebuffer(width, height, clear)
  var clipX = 0
  var clipY = 0
  var clipW = width
  var clipH = height

  template forPixels(c: RhiCmd, body: untyped) =
    let x0 = max(c.x, int32(clipX))
    let y0 = max(c.y, int32(clipY))
    let x1 = min(c.x + c.w, int32(clipX + clipW))
    let y1 = min(c.y + c.h, int32(clipY + clipH))
    for py {.inject.} in int(y0) ..< int(y1):
      for px {.inject.} in int(x0) ..< int(x1):
        body

  for c in cmds:
    let kind = rhiKind(c.kind)
    let slot = rhiCmdSlot(c.kind)
    case kind
    of RhiKindFillRect:
      let rgb = c.color and 0x00FFFFFF'u32
      forPixels(c):
        result[px, py] = 0xFF000000'u32 or rgb
    of RhiKindTexturedQuad:
      if slot < 0 or slot >= textures.len: continue
      let tex = textures[slot]
      forPixels(c):
        let t = (float64(px - c.x) + 0.5) / float64(c.w)
        let s = (float64(py - c.y) + 0.5) / float64(c.h)
        let u = float64(c.u0) + float64(c.u1 - c.u0) * t
        let v = float64(c.v0) + float64(c.v1 - c.v0) * s
        let texel = mulRgb(tex.sampleNearestF(u, v), c.color)
        result[px, py] = blendSrcOver(result[px, py], texel)
    of RhiKindBlendRect:
      let alpha = channel(c.color, 24)
      forPixels(c):
        result[px, py] = blendConstant(result[px, py], c.color, alpha)
    of RhiKindTexturedQuadUi, RhiKindTexturedQuadAlpha:
      if slot < 0 or slot >= textures.len: continue
      let tex = textures[slot]
      forPixels(c):
        let t = (float64(px - c.x) + 0.5) / float64(c.w)
        let s = (float64(py - c.y) + 0.5) / float64(c.h)
        let u = float64(c.u0) + float64(c.u1 - c.u0) * t
        let v = float64(c.v0) + float64(c.v1 - c.v0) * s
        let texel = tex.sampleNearestF(u, v)
        if channel(texel, 24) < 128: continue # cutout
        # RSX texui.fcg: oColor = texel * color (RGBA), then src-alpha blend.
        let src = pack(channel(texel, 24) * channel(c.color, 24) div 255,
                       channel(texel, 16) * channel(c.color, 16) div 255,
                       channel(texel, 8) * channel(c.color, 8) div 255,
                       channel(texel, 0) * channel(c.color, 0) div 255)
        result[px, py] = blendSrcOver(result[px, py], src)
    of RhiKindSetClip:
      var x = int(c.x)
      var y = int(c.y)
      var w = int(c.w)
      var h = int(c.h)
      if x < 0:
        w += x
        x = 0
      if y < 0:
        h += y
        y = 0
      if x + w > width: w = width - x
      if y + h > height: h = height - y
      clipX = x
      clipY = y
      clipW = max(0, w)
      clipH = max(0, h)
    of RhiKindResetClip:
      clipX = 0
      clipY = 0
      clipW = width
      clipH = height
    else:
      discard

proc maxChannelDiff*(a, b: Framebuffer): int =
  ## Largest per-channel difference; also fails on a size mismatch.
  if a.width != b.width or a.height != b.height: return 255
  for i in 0 ..< a.pixels.len:
    for shift in [0, 8, 16, 24]:
      result = max(result, abs(channel(a.pixels[i], shift) -
                               channel(b.pixels[i], shift)))

proc differingPixels*(a, b: Framebuffer, tolerance = 1): int =
  ## Number of pixels whose channels differ by more than `tolerance`.
  if a.width != b.width or a.height != b.height: return a.pixels.len
  for i in 0 ..< a.pixels.len:
    var bad = false
    for shift in [0, 8, 16, 24]:
      if abs(channel(a.pixels[i], shift) - channel(b.pixels[i], shift)) >
          tolerance:
        bad = true
    if bad: inc result

proc geometryMatches*(a, b: Framebuffer, background: uint32): bool =
  ## Exact geometry: a pixel painted in one image must be painted in the other.
  ## "Painted" means different from the known clear colour.
  if a.width != b.width or a.height != b.height: return false
  for i in 0 ..< a.pixels.len:
    let pa = a.pixels[i] != background
    let pb = b.pixels[i] != background
    if pa != pb: return false
  true
