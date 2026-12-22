## Small 3D helper layer over the core RHI.
##
## Keeps the test scenes and future engine integration free of hand-rolled
## matrix math and Vulkan/OpenGL conventions:
##   - column-major 4x4 matrices (GL and Vulkan both consume this layout),
##   - perspective / lookAt / model transforms,
##   - a frame uniform block (MVP, model, light direction/colour) laid out for
##     std140 so one buffer feeds both backends,
##   - mesh creation (vertex + 32-bit index buffer),
##   - standard vertex layouts and a render pass with a depth attachment.
##
## The projection keeps OpenGL's [-1, 1] clip-space z. Vulkan clips at
## [0, w]; for a scene fully in front of the camera the visible result is
## identical (Vulkan just maps the positive half to [0, 1] depth), which keeps
## one matrix shared by both backends and by the reference rasterizer.

import std/math

import rhi_core

type
  Mat4* = array[16, float32]
  Vec3* = array[3, float32]
  FrameUniforms* = object
    ## std140: two mat4 then two vec4 = 160 bytes.
    mvp*: Mat4
    model*: Mat4
    lightDir*: array[4, float32]
    lightColor*: array[4, float32]

  Camera* = object
    eye*, center*, up*: Vec3
    fovY*: float32
    nearPlane*, farPlane*: float32

  Mesh* = object
    vertexBuffer*: Buffer
    indexBuffer*: Buffer
    indexCount*: uint32

  MaterialSceneUniforms* = object
    ## std140 layout of the material library's Scene block:
    ##   mat4 viewProj; mat4 model; vec4 baseColor; vec4 lightDir;
    ## lightDir.xyz points towards the light, lightDir.w is the ambient term.
    viewProj*: Mat4
    model*: Mat4
    baseColor*: array[4, float32]
    lightDir*: array[4, float32]

static:
  doAssert sizeof(FrameUniforms) == 160
  doAssert sizeof(MaterialSceneUniforms) == 160

proc identity*(): Mat4 =
  result[0] = 1
  result[5] = 1
  result[10] = 1
  result[15] = 1

proc `*`*(a, b: Mat4): Mat4 =
  ## Column-major a * b.
  for col in 0 ..< 4:
    for row in 0 ..< 4:
      var sum = 0.0'f32
      for k in 0 ..< 4:
        sum += a[k * 4 + row] * b[col * 4 + k]
      result[col * 4 + row] = sum

proc translation*(x, y, z: float32): Mat4 =
  result = identity()
  result[12] = x
  result[13] = y
  result[14] = z

proc scale*(x, y, z: float32): Mat4 =
  result = identity()
  result[0] = x
  result[5] = y
  result[10] = z

proc rotationX*(angle: float32): Mat4 =
  let c = cos(angle)
  let s = sin(angle)
  result = identity()
  result[5] = c
  result[6] = s
  result[9] = -s
  result[10] = c

proc rotationY*(angle: float32): Mat4 =
  let c = cos(angle)
  let s = sin(angle)
  result = identity()
  result[0] = c
  result[2] = -s
  result[8] = s
  result[10] = c

proc perspective*(fovY, aspect, near, far: float32): Mat4 =
  let f = 1.0'f32 / tan(fovY * 0.5'f32)
  result[0] = f / aspect
  result[5] = f
  result[10] = (far + near) / (near - far)
  result[11] = -1.0'f32
  result[14] = 2.0'f32 * far * near / (near - far)

proc lookAt*(eye, center, up: Vec3): Mat4 =
  var f = [center[0] - eye[0], center[1] - eye[1], center[2] - eye[2]]
  var flen = sqrt(f[0] * f[0] + f[1] * f[1] + f[2] * f[2])
  if flen == 0: flen = 1
  for i in 0 .. 2: f[i] = f[i] / flen
  var s = [f[1] * up[2] - f[2] * up[1], f[2] * up[0] - f[0] * up[2],
           f[0] * up[1] - f[1] * up[0]]
  var slen = sqrt(s[0] * s[0] + s[1] * s[1] + s[2] * s[2])
  if slen == 0: slen = 1
  for i in 0 .. 2: s[i] = s[i] / slen
  let u = [s[1] * f[2] - s[2] * f[1], s[2] * f[0] - s[0] * f[2],
           s[0] * f[1] - s[1] * f[0]]
  result = identity()
  result[0] = s[0]; result[1] = u[0]; result[2] = -f[0]
  result[4] = s[1]; result[5] = u[1]; result[6] = -f[1]
  result[8] = s[2]; result[9] = u[2]; result[10] = -f[2]
  result[12] = -(s[0] * eye[0] + s[1] * eye[1] + s[2] * eye[2])
  result[13] = -(u[0] * eye[0] + u[1] * eye[1] + u[2] * eye[2])
  result[14] = f[0] * eye[0] + f[1] * eye[1] + f[2] * eye[2]

proc transformPoint*(m: Mat4, p: Vec3): array[4, float32] =
  for row in 0 ..< 4:
    result[row] = m[row] * p[0] + m[4 + row] * p[1] + m[8 + row] * p[2] +
                  m[12 + row]

proc transformDirection*(m: Mat4, d: Vec3): Vec3 =
  for row in 0 ..< 3:
    result[row] = m[row] * d[0] + m[4 + row] * d[1] + m[8 + row] * d[2]

proc viewProjection*(camera: Camera, aspect: float32): Mat4 =
  perspective(camera.fovY, aspect, camera.nearPlane, camera.farPlane) *
    lookAt(camera.eye, camera.center, camera.up)

proc normalize*(v: Vec3): Vec3 =
  let length = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
  if length == 0:
    return v
  [v[0] / length, v[1] / length, v[2] / length]

proc pos3Layout*(): VertexLayout =
  VertexLayout(stride: 12, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0)])

proc pos3Normal3Color4Layout*(): VertexLayout =
  ## Stride 40: position (0), normal (1), colour (3).
  VertexLayout(stride: 40, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0),
    VertexAttribute(location: 1, format: fmtR32G32B32Float, offset: 12),
    VertexAttribute(location: 3, format: fmtR32G32B32A32Float, offset: 24)])

proc pos3Color4Layout*(): VertexLayout =
  ## Stride 40: position (0), colour (3); normal bytes are skipped.
  VertexLayout(stride: 40, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0),
    VertexAttribute(location: 3, format: fmtR32G32B32A32Float, offset: 24)])

proc skinnedLayout*(): VertexLayout =
  ## Stride 72: position (0), normal (1), colour (3), bone indices (4, uvec4),
  ## bone weights (5, vec4).
  VertexLayout(stride: 72, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0),
    VertexAttribute(location: 1, format: fmtR32G32B32Float, offset: 12),
    VertexAttribute(location: 3, format: fmtR32G32B32A32Float, offset: 24),
    VertexAttribute(location: 4, format: fmtR32G32B32A32UInt, offset: 40),
    VertexAttribute(location: 5, format: fmtR32G32B32A32Float, offset: 56)])

proc pos3Normal3Uv2Layout*(): VertexLayout =
  VertexLayout(stride: 32, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0),
    VertexAttribute(location: 1, format: fmtR32G32B32Float, offset: 12),
    VertexAttribute(location: 2, format: fmtR32G32Float, offset: 24)])

proc createMesh*(device: Device, vertices: openArray[float32],
                 indices: openArray[uint32]): Mesh =
  if vertices.len == 0 or indices.len == 0:
    return
  result.vertexBuffer = createBuffer(device, BufferDesc(
    size: uint64(vertices.len * sizeof(float32)), usage: buVertex),
    unsafeAddr vertices[0])
  result.indexBuffer = createBuffer(device, BufferDesc(
    size: uint64(indices.len * sizeof(uint32)), usage: buIndex),
    unsafeAddr indices[0])
  result.indexCount = uint32(indices.len)

proc destroyMesh*(mesh: var Mesh) =
  destroyBuffer(mesh.vertexBuffer)
  destroyBuffer(mesh.indexBuffer)
  mesh.vertexBuffer = Buffer(0)
  mesh.indexBuffer = Buffer(0)
  mesh.indexCount = 0

proc colorDepthPass*(color, depth: Texture, clear: array[4, float32],
                     clearDepth = 1.0'f32,
                     colorLoad = loClear,
                     depthLoad = loClear): RenderPassDesc =
  RenderPassDesc(
    colorTarget: color,
    depthTarget: depth,
    colorLoadOp: colorLoad,
    colorStoreOp: soStore,
    depthLoadOp: depthLoad,
    depthStoreOp: soStore,
    clear: ClearValue(r: clear[0], g: clear[1], b: clear[2], a: clear[3],
                      depth: clearDepth))

proc cubeMesh*(): tuple[vertices: seq[float32], indices: seq[uint32]] =
  ## Unit cube centred at the origin: 24 vertices (one quad per face) with
  ## position, outward normal and 0..1 UV, and 36 indices.
  const faces = [
    # normal, u axis, v axis
    ([0.0'f32, 0.0, 1.0], [1.0'f32, 0.0, 0.0], [0.0'f32, 1.0, 0.0]),   # +z
    ([0.0'f32, 0.0, -1.0], [-1.0'f32, 0.0, 0.0], [0.0'f32, 1.0, 0.0]), # -z
    ([1.0'f32, 0.0, 0.0], [0.0'f32, 0.0, -1.0], [0.0'f32, 1.0, 0.0]),  # +x
    ([-1.0'f32, 0.0, 0.0], [0.0'f32, 0.0, 1.0], [0.0'f32, 1.0, 0.0]),  # -x
    ([0.0'f32, 1.0, 0.0], [1.0'f32, 0.0, 0.0], [0.0'f32, 0.0, -1.0]),  # +y
    ([0.0'f32, -1.0, 0.0], [1.0'f32, 0.0, 0.0], [0.0'f32, 0.0, 1.0])]  # -y
  var vertexBase = 0
  for face in faces:
    let n = face[0]
    let uAx = face[1]
    let vAx = face[2]
    for corner in 0 ..< 4:
      let cu = (if corner == 1 or corner == 2: 1.0'f32 else: -1.0'f32)
      let cv = (if corner >= 2: 1.0'f32 else: -1.0'f32)
      for k in 0 ..< 3:
        result.vertices.add (n[k] + uAx[k] * cu + vAx[k] * cv) * 0.5'f32
      for k in 0 ..< 3:
        result.vertices.add n[k]
      result.vertices.add (if cu > 0: 1.0'f32 else: 0.0'f32)
      result.vertices.add (if cv > 0: 1.0'f32 else: 0.0'f32)
    let first = uint32(vertexBase)
    result.indices.add [first, first + 1, first + 2, first, first + 2, first + 3]
    vertexBase += 4

proc cubePos3Normal3Color4*(color: array[4, float32]): seq[float32] =
  ## The cube mesh with a constant vertex colour, stride 40.
  let (vertices, _) = cubeMesh()
  var i = 0
  while i + 8 <= vertices.len:
    result.add [vertices[i], vertices[i + 1], vertices[i + 2],
                vertices[i + 3], vertices[i + 4], vertices[i + 5],
                color[0], color[1], color[2], color[3]]
    i += 8
