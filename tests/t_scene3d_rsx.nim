## RSX 3D scene gate (B2).
##
## Mirrors tests/t_scene3d.nim on the RSX core backend: the same cube,
## camera, light and depth-tested pass, compared with tests/ref_raster3d.nim.
##
## There is no PSL1GHT runtime on the development host, so this file is
## compile-checked only there (`nim check`). On PS3/RPCS3 it runs when the Cg
## materials have been cooked to VP/FP microcode (build/rsx_materials), and
## otherwise skips with the expected hardware gate description.

import std/[math, os]

import rhi_core
import rhi_rsx
import rhi_scene
import ref_raster3d

const
  Width = 160
  Height = 120
  UcodeDir = "build/rsx_materials"
  ClearColor = [14'u8, 14'u8, 28'u8, 255'u8]

proc loadUcode(name: string): seq[uint8] =
  let path = UcodeDir / name
  if not fileExists(path):
    return
  let data = readFile(path)
  result = newSeq[uint8](data.len)
  if data.len > 0:
    copyMem(addr result[0], unsafeAddr data[0], data.len)

proc flipRows(pixels: var seq[uint8], width, height: int) =
  for y in 0 ..< height div 2:
    let other = height - 1 - y
    for x in 0 ..< width * 4:
      swap(pixels[y * width * 4 + x], pixels[other * width * 4 + x])

let device = createRsxCoreDevice()
if uint32(device) == 0:
  echo "t_scene3d_rsx: SKIP (no RSX device; the host build is compile-only)"
  quit(0)

let vertexUcode = loadUcode("lambert.vpo")
let fragmentUcode = loadUcode("lambert.fpo")
if vertexUcode.len == 0 or fragmentUcode.len == 0:
  echo "t_scene3d_rsx: SKIP (no cooked Cg microcode in " & UcodeDir & ")"
  echo "  hardware gate: the cube of tests/t_scene3d.nim rendered by the"
  echo "  RSX core backend (depth test, lambert lighting) and compared"
  echo "  against tests/ref_raster3d.nim; cgc is not available on the host."
  destroyDevice(device)
  quit(0)

let (cubeVertices, cubeIndices) = cubeMesh()
let model = rotationY(0.6'f32) * rotationX(0.25'f32)
let camera = Camera(eye: [0.0'f32, 0.0'f32, 3.0'f32],
                    center: [0.0'f32, 0.0'f32, 0.0'f32],
                    up: [0.0'f32, 1.0'f32, 0.0'f32],
                    fovY: 60.0'f32 * PI / 180.0'f32,
                    nearPlane: 0.1'f32, farPlane: 100.0'f32)
let viewProj = camera.viewProjection(float32(Width) / float32(Height))
let mvp = viewProj * model
let light = normalize([0.4'f32, 0.8'f32, 0.6'f32])
var scene = MaterialSceneUniforms(
  viewProj: viewProj, model: model, baseColor: [1.0'f32, 1.0, 1.0, 1.0],
  lightDir: [light[0], light[1], light[2], 0.2'f32])

var mesh = createMesh(device, cubeVertices, cubeIndices)
let sceneBuffer = createBuffer(device, BufferDesc(
  size: uint64(sizeof(scene)), usage: buUniform), addr scene)
let vertexShader = createShader(device, ShaderDesc(
  stage: ssVertex, spirv: addr vertexUcode[0],
  spirvSize: vertexUcode.len))
let fragmentShader = createShader(device, ShaderDesc(
  stage: ssFragment, spirv: addr fragmentUcode[0],
  spirvSize: fragmentUcode.len))
doAssert uint32(vertexShader) != 0 and uint32(fragmentShader) != 0

let pipeline = createPipeline(device, PipelineDesc(
  vertexShader: vertexShader, fragmentShader: fragmentShader,
  vertexLayout: VertexLayout(stride: 32, attributes: @[
    VertexAttribute(location: 0, format: fmtR32G32B32Float, offset: 0),
    VertexAttribute(location: 1, format: fmtR32G32B32Float, offset: 12)]),
  topology: tpTriangleList, cullMode: cmNone, frontFace: ffCounterClockwise,
  depthTest: true, depthWrite: true, depthCompare: coLess, blendMode: bmOpaque,
  colorFormat: fmtR8G8B8A8Unorm, depthFormat: fmtD24UnormS8UInt))
doAssert uint32(pipeline) != 0

let target = createRenderTarget(device, RenderTargetDesc(
  width: Width, height: Height, colorFormat: fmtR8G8B8A8Unorm,
  depthFormat: fmtD24UnormS8UInt, sampleCount: 1))
doAssert uint32(target) != 0
let color = colorTexture(target)
let depth = depthTexture(target)

let list = createCommandList(device)
cmdBegin(list)
cmdBeginPass(list, RenderPassDesc(
  colorTarget: color, depthTarget: depth, colorLoadOp: loClear,
  colorStoreOp: soStore, depthLoadOp: loClear, depthStoreOp: soStore,
  clear: ClearValue(r: float32(ClearColor[0]) / 255.0'f32,
                    g: float32(ClearColor[1]) / 255.0'f32,
                    b: float32(ClearColor[2]) / 255.0'f32, a: 1.0,
                    depth: 1.0'f32)))
cmdBindPipeline(list, pipeline)
cmdBindVertexBuffer(list, mesh.vertexBuffer)
cmdBindIndexBuffer(list, mesh.indexBuffer)
cmdBindUniformBuffer(list, 0, sceneBuffer, 0, uint64(sizeof(scene)))
cmdDrawIndexed(list, mesh.indexCount)
cmdEndPass(list)
cmdEnd(list)
submit(device, list)

var pixels = newSeq[uint8](Width * Height * 4)
doAssert readTexture(device, color, addr pixels[0], pixels.len)
flipRows(pixels, Width, Height)

# The oracle: white albedo, light colour 0.8 so its formula
# albedo * (0.2 + 0.8 * N.L) equals the lambert material's.
let whiteTexture = @[255'u8, 255, 255, 255, 255, 255, 255, 255,
                     255, 255, 255, 255, 255, 255, 255, 255]
let oracle = rasterize3d(cubeVertices, cubeIndices, mvp, model, light,
                         [0.8'f32, 0.8, 0.8], whiteTexture, 2, 2, Width, Height,
                         ClearColor)
let image = RefImage(width: Width, height: Height, pixels: pixels)
doAssert geometryMatches(oracle, image, ClearColor, 1),
  "RSX geometry differs from the 3D oracle"
let diff = interiorMaxDiff(oracle, image, ClearColor, 8)
doAssert diff == 0, "RSX interior colour differs: " & $diff
echo "t_scene3d_rsx: RSX 3D scene matches the oracle"

destroyCommandList(list)
destroyRenderTarget(target)
destroyPipeline(pipeline)
destroyShader(vertexShader)
destroyShader(fragmentShader)
destroyBuffer(sceneBuffer)
destroyMesh(mesh)
destroyDevice(device)
