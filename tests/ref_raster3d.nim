## Software reference rasterizer for the 3D core scene.
##
## The 3D counterpart of tests/ref_raster.nim: it implements the same pipeline
## the GL/Vulkan test draws with, literally, and never touches a GPU:
##   - transform by the same column-major MVP,
##   - perspective divide, viewport to a top-left-origin image,
##   - z-buffer, no backface culling (the test pipeline culls none),
##   - perspective-correct interpolation of normal and UV,
##   - nearest texture sampling (floor(u * width), clamped),
##   - Lambert: albedo * (ambient + lightColor * max(dot(n, l), 0)).
##
## Pixel centres are at (x + 0.5, y + 0.5). The image is top-left origin with
## y down, matching a readback that was flipped to top-down (both backends are
## flipped before comparison, see tests/t_scene3d.nim).

import std/math

import rhi_scene

type
  RefImage* = object
    width*, height*: int
    pixels*: seq[uint8]     # RGBA
    depths*: seq[float32]
    edges*: seq[bool]      # dilated triangle-boundary mask

  Vertex = object
    pos: Vec3
    normal: Vec3
    uv: array[2, float32]

const Ambient = 0.2'f32

proc initRefImage(width, height: int, clear: array[4, uint8]): RefImage =
  result.width = width
  result.height = height
  result.pixels = newSeq[uint8](width * height * 4)
  result.depths = newSeq[float32](width * height)
  result.edges = newSeq[bool](width * height)
  for i in 0 ..< width * height:
    for c in 0 ..< 4:
      result.pixels[i * 4 + c] = clear[c]
    result.depths[i] = 1.0'f32

proc pixel*(image: RefImage, x, y: int): array[4, uint8] =
  for c in 0 ..< 4:
    result[c] = image.pixels[(y * image.width + x) * 4 + c]

proc isClear*(image: RefImage, x, y: int, clear: array[4, uint8]): bool =
  image.pixel(x, y) == clear

proc fetch(vertices: openArray[float32], index: uint32): Vertex =
  let base = int(index) * 8
  result.pos = [vertices[base], vertices[base + 1], vertices[base + 2]]
  result.normal = [vertices[base + 3], vertices[base + 4], vertices[base + 5]]
  result.uv = [vertices[base + 6], vertices[base + 7]]

proc edge(ax, ay, bx, by, px, py: float32): float32 =
  (px - ax) * (by - ay) - (py - ay) * (bx - ax)

proc rasterize3d*(vertices: openArray[float32], indices: openArray[uint32],
                  mvp, model: Mat4, lightDir, lightColor: Vec3,
                  texture: openArray[uint8], texWidth, texHeight: int,
                  width, height: int, clear: array[4, uint8]): RefImage =
  result = initRefImage(width, height, clear)
  let light = normalize(lightDir)

  var i = 0
  while i + 2 < indices.len:
    var v: array[3, Vertex]
    var clip: array[3, array[4, float32]]
    var screen: array[3, array[3, float32]] # x, y, depth
    var invW: array[3, float32]
    for k in 0 .. 2:
      v[k] = fetch(vertices, indices[i + k])
      clip[k] = transformPoint(mvp, v[k].pos)
      invW[k] = 1.0'f32 / clip[k][3]
      let ndcX = clip[k][0] * invW[k]
      let ndcY = clip[k][1] * invW[k]
      let ndcZ = clip[k][2] * invW[k]
      screen[k] = [(ndcX + 1.0'f32) * 0.5'f32 * float32(width),
                   (1.0'f32 - ndcY) * 0.5'f32 * float32(height),
                   (ndcZ + 1.0'f32) * 0.5'f32]
    i += 3

    let area = edge(screen[0][0], screen[0][1], screen[1][0], screen[1][1],
                    screen[2][0], screen[2][1])
    if abs(area) < 1e-6'f32:
      continue
    let invArea = 1.0'f32 / area
    var minX = int(floor(min(screen[0][0], min(screen[1][0], screen[2][0]))))
    var maxX = int(ceil(max(screen[0][0], max(screen[1][0], screen[2][0]))))
    var minY = int(floor(min(screen[0][1], min(screen[1][1], screen[2][1]))))
    var maxY = int(ceil(max(screen[0][1], max(screen[1][1], screen[2][1]))))
    minX = max(minX, 0); minY = max(minY, 0)
    maxX = min(maxX, width - 1); maxY = min(maxY, height - 1)

    for py in minY .. maxY:
      for px in minX .. maxX:
        let cx = float32(px) + 0.5'f32
        let cy = float32(py) + 0.5'f32
        var b: array[3, float32]
        b[0] = edge(screen[1][0], screen[1][1], screen[2][0], screen[2][1], cx, cy) * invArea
        b[1] = edge(screen[2][0], screen[2][1], screen[0][0], screen[0][1], cx, cy) * invArea
        b[2] = 1.0'f32 - b[0] - b[1]
        if b[0] < 0 or b[1] < 0 or b[2] < 0:
          continue
        if b[0] < 0.02'f32 or b[1] < 0.02'f32 or b[2] < 0.02'f32:
          result.edges[py * width + px] = true
        let depth = b[0] * screen[0][2] + b[1] * screen[1][2] +
                    b[2] * screen[2][2]
        let index = py * width + px
        if depth >= result.depths[index]:
          continue
        let wSum = b[0] * invW[0] + b[1] * invW[1] + b[2] * invW[2]
        if wSum == 0:
          continue
        var normal: Vec3
        var uv: array[2, float32]
        for c in 0 .. 2:
          normal[c] = (b[0] * v[0].normal[c] * invW[0] +
                       b[1] * v[1].normal[c] * invW[1] +
                       b[2] * v[2].normal[c] * invW[2]) / wSum
        for c in 0 .. 1:
          uv[c] = (b[0] * v[0].uv[c] * invW[0] +
                   b[1] * v[1].uv[c] * invW[1] +
                   b[2] * v[2].uv[c] * invW[2]) / wSum
        # The normal is interpolated in world space by the shader through the
        # model matrix; the cube's model has rotation only, so rotating the
        # interpolated object normal is equivalent.
        normal = normalize(transformDirection(model, normal))
        let ndl = max(normal[0] * light[0] + normal[1] * light[1] +
                      normal[2] * light[2], 0.0'f32)
        let tx = clamp(int(uv[0] * float32(texWidth)), 0, texWidth - 1)
        let ty = clamp(int(uv[1] * float32(texHeight)), 0, texHeight - 1)
        let texel = (ty * texWidth + tx) * 4
        result.depths[index] = depth
        for c in 0 .. 2:
          let albedo = float32(texture[texel + c]) / 255.0'f32
          let lit = albedo * (Ambient + lightColor[c] * ndl)
          result.pixels[index * 4 + c] = uint8(clamp(lit * 255.0'f32 + 0.5'f32,
                                                    0.0'f32, 255.0'f32))
        result.pixels[index * 4 + 3] = 255

proc dilateEdges*(image: var RefImage, radius = 2) =
  let source = image.edges
  for y in 0 ..< image.height:
    for x in 0 ..< image.width:
      if not source[y * image.width + x]:
        continue
      for dy in -radius .. radius:
        for dx in -radius .. radius:
          let nx = x + dx
          let ny = y + dy
          if nx >= 0 and ny >= 0 and nx < image.width and ny < image.height:
            image.edges[ny * image.width + nx] = true

proc geometryMatches*(a, b: RefImage, clear: array[4, uint8],
                      radius = 1): bool =
  ## Painted sets match within `radius` pixels (rasterization edge rules).
  if a.width != b.width or a.height != b.height:
    return false
  for y in 0 ..< a.height:
    for x in 0 ..< a.width:
      let paintedA = not a.isClear(x, y, clear)
      let paintedB = not b.isClear(x, y, clear)
      if paintedA == paintedB:
        continue
      var nearby = false
      for dy in -radius .. radius:
        for dx in -radius .. radius:
          let nx = x + dx
          let ny = y + dy
          if nx < 0 or ny < 0 or nx >= b.width or ny >= b.height:
            continue
          if (not b.isClear(nx, ny, clear)) == paintedA:
            nearby = true
      if not nearby:
        return false
  true

proc interiorMaxDiff*(a, b: RefImage, clear: array[4, uint8],
                      tolerance = 4, edges: seq[bool] = @[]): int =
  ## Largest channel difference on pixels that are interior in both images
  ## (all eight neighbours painted), so MSAA edges are excluded.
  result = 0
  if a.width != b.width or a.height != b.height:
    return 255
  for y in 0 ..< a.height:
    for x in 0 ..< a.width:
      var interior = true
      for dy in -1 .. 1:
        for dx in -1 .. 1:
          let nx = x + dx
          let ny = y + dy
          if nx < 0 or ny < 0 or nx >= a.width or ny >= a.height or
             a.isClear(nx, ny, clear) or b.isClear(nx, ny, clear):
            interior = false
      if not interior:
        continue
      if edges.len == a.width * a.height and edges[y * a.width + x]:
        continue
      let pa = a.pixel(x, y)
      let pb = b.pixel(x, y)
      for c in 0 ..< 4:
        result = max(result, abs(int(pa[c]) - int(pb[c])))
  if result <= tolerance:
    result = 0
