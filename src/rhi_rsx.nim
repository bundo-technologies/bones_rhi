## RSX backend for the PS3, in Nim.
##
## Port of src/rsx/core.c (fork of ps3_rsx2d): FIFO management with the
## two-phase rewind protocol, cache coherence, the fixed-function 2D pipelines,
## texture slots, flips/present and diagnostics. Shader microcode is embedded
## data (rhi_rsx_shaders.nim); the GCM/RSX foreign declarations live in
## rhi_rsx_gcm.nim.
##
## There is no PSL1GHT runtime on the host, so this file is compile-checked
## only (`nim check`), never executed here. On the PS3 it is built by the game.

import rhi_types
import rhi_rsx_gcm
import rhi_rsx_shaders
import rhi_ui
export rhi_ui

const
  RhiMaxCmds = 8192
  RhiMaxVerts = RhiMaxCmds * 4
  RhiFillFloats = 7
  RhiMaxBlendQuads = RhiMaxCmds
  RhiMaxTexQuads = RhiMaxCmds
  RhiTexFloats = 9
  GcmLabelIndex = 255

  RhiRsxMaxFramebuffers = 2
  RhiRsxCbSize = 0x100000'u32

  RhiFifoLabelOffset = 0x1000'u32
  RhiFifoHeadWords = 16384'u32
  RhiFifoReserve = 256'u32 * 1024'u32
  RhiFifoStartOffset = RhiFifoLabelOffset + 4'u32 * 4'u32 +
                       RhiFifoHeadWords * 4'u32
  RhiRewindTimeoutUs = 100 * 1000

type
  RhiFb = object
    width, height: int
    id: int
    mem: ptr uint32
    offset: U32

  RhiRsxRewindDebug* = object
    laps*: U32
    timeouts*: U32
    abortedFrames*: U32
    lastLapStart*: U32
    lastGet*: U32
    lastPut*: U32
    lastLabel*: U32
    lastLabelSeen*: U32
    lastWaitUs*: U32
    flipTimeouts*: U32
    lastFlipStatus*: U32
    lastFlipWaitUs*: U32
    lastTail*: U32
    lastBeginOff*: U32

  RhiTextureSlot = object
    mem: pointer
    offset: U32
    cap: U32
    w, h: int

  RhiDrawRun = object
    first: U16
    count: U16
    kind: U8
    alpha: U8
    textureSlot: U8
    clipX, clipY, clipW, clipH: U16

var
  gCtx: ptr GcmContextData
  gResWidth: U32
  gResHeight: U32
  gIoBase: pointer
  gCbSize: U32
  gPresentationHz = 60
  gPresentInterval = 1
  gNextPresentVblank: U64
  gFlipMode: U32 = U32(GcmFlipVsync)
  gStats: RhiStats
  gLastError = RhiError.reOk
  gArenaBytes: U32
  gDepthOffset: U32
  gDepthBufferSize: U32
  gDepthBuffer: pointer
  gRewind: RhiRsxRewindDebug
  gRewindLabel: U32
  gLogLineHook*: proc(line: cstring) {.cdecl.}

  gRectVp: ptr RsxVertexProgram
  gRectFp: ptr RsxFragmentProgram
  gRectVpUcode: pointer
  gRectFpOffset: U32
  gRectVpBlob: array[(160 + 3) div 4, U32]
  gRectFpBlob: array[(80 + 3) div 4, U32]
  gAttrPos: ptr RsxProgramAttrib
  gAttrColor: ptr RsxProgramAttrib
  gFillVerts: pointer
  gBlendVerts: pointer

  gTexVp: ptr RsxVertexProgram
  gTexFp: ptr RsxFragmentProgram
  gTexVpUcode: pointer
  gTexFpOffset: U32
  gTexuiFp: ptr RsxFragmentProgram
  gTexuiFpOffset: U32
  gTexVpBlob: array[(192 + 3) div 4, U32]
  gTexFpBlob: array[(128 + 3) div 4, U32]
  gTexuiFpBlob: array[(176 + 3) div 4, U32]
  gRectFpUcodeMem: pointer
  gTexFpUcodeMem: pointer
  gTexuiFpUcodeMem: pointer
  gTexAttrPos: ptr RsxProgramAttrib
  gTexAttrColor: ptr RsxProgramAttrib
  gTexAttrUv: ptr RsxProgramAttrib
  gTexUnit: ptr RsxProgramAttrib
  gTexVerts: pointer
  gUiVerts: pointer
  gTexMem: pointer
  gTexOffset: U32
  gTexCap: U32
  gTexW: int
  gTexH: int
  gUiMem: pointer
  gUiOffset: U32
  gUiCap: U32
  gUiW: int
  gUiH: int
  gExtraTex: array[RhiTextureSlots - 2, RhiTextureSlot]
  gFramebuffers: array[RhiRsxMaxFramebuffers, RhiFb]
  gDrawRuns: array[RhiMaxCmds, RhiDrawRun]

proc offsetPtr[T](p: ptr T, offset: int): ptr T =
  cast[ptr T](cast[uint](p) + uint(offset))

proc syncRange(p: pointer, size: U32) =
  ## Flush the PPU-written range and order it before the RSX reads it.
  var cur = cast[uint](p)
  let last = cur + uint(size)
  while cur < last:
    {.emit: "asm volatile(\"dcbst 0,%0\" : : \"r\" (cur) : \"memory\");".}
    cur += 32
  {.emit: "asm volatile(\"eieio\\n\\tisync\" : : : \"memory\");".}

proc rewindLog(line: string) =
  if gLogLineHook != nil:
    gLogLineHook(cstring(line))

proc setRhiLogLine*(hook: proc(line: cstring) {.cdecl.}) =
  ## Divergence from the C backend: the weak `rhi_log_line` symbol becomes a
  ## settable hook (Nim has no weak symbols).
  gLogLineHook = hook

proc rsx2dInitContext(hostAddr: pointer, hostSize: U32): bool =
  gIoBase = hostAddr
  gCbSize = RhiRsxCbSize
  when defined(powerpc64):
    if gcmInitDefaultFifoMode(S32(GcmDefaultFifoModeConditional)) != 0:
      return false
    if gcmInitBody(addr gCtx, RhiRsxCbSize, hostSize, hostAddr) != 0 or
       gCtx == nil:
      return false
    # Own the whole command buffer as one fragment.
    gCtx.`end` = cast[ptr uint32](offsetPtr(cast[ptr uint8](hostAddr),
                                           int(RhiRsxCbSize) - 4))
    rsxHeapInit() != 0
  else:
    if rsxInit(addr gCtx, RhiRsxCbSize, hostSize, hostAddr) != 0 or
       gCtx == nil:
      return false
    true

proc waitFinish(context: ptr GcmContextData, labelValue: U32) =
  rsxSetWriteBackendLabel(context, U8(GcmLabelIndex), labelValue)
  rsxFlushBuffer(context)
  while cast[ptr U32](gcmGetLabelAddress(U8(GcmLabelIndex)))[] != labelValue:
    discard usleep(30)

proc waitRsxIdle(context: ptr GcmContextData) =
  let labelValue = 1'u32
  rsxSetWriteBackendLabel(context, U8(GcmLabelIndex), labelValue)
  rsxSetWaitLabel(context, U8(GcmLabelIndex), labelValue)
  waitFinish(context, labelValue + 1)

proc rewindReport(stage: string, tail, beginOff, get, put, label, labelSeen,
                  waitUs: U32, timedOut: bool) =
  var line = "[rsx] rewind " & stage
  if timedOut:
    line.add " TIMEOUT"
    line.add " label=" & $label & " seen=" & $labelSeen
  line.add " lap=" & $(gRewind.laps + 1'u32)
  line.add " tail=0x" & $tail & " begin=0x" & $beginOff
  line.add " get=0x" & $get & " put=0x" & $put
  line.add " wait=" & $waitUs & "us"
  rewindLog(line)

proc waitFifoValue(observed: ptr U32, want: U32, elapsedUs: ptr S64): bool =
  let start = sysGetSystemTime()
  while observed[] != want:
    if sysGetSystemTime() - start >= S64(RhiRewindTimeoutUs):
      elapsedUs[] = sysGetSystemTime() - start
      return false
    discard usleep(30)
  elapsedUs[] = sysGetSystemTime() - start
  true

proc rhiBeginFrame*(): bool =
  if gCtx == nil or gIoBase == nil:
    return false
  if gCbSize < 0x2000'u32:
    return false
  gStats.submitted = 0
  gStats.drawn = 0
  gStats.dropped = 0

  var off: U32
  discard gcmAddressToOffset(gCtx.current, addr off)
  if off + RhiFifoReserve < gCbSize:
    return true

  let ctrl = gcmGetControlRegister()
  let labelAddr = cast[ptr U32](gcmGetLabelAddress(U8(GcmLabelIndex)))
  let lapStartTime = sysGetSystemTime()

  let tail = gCtx.current
  var tailOff: U32
  var beginOff: U32
  if gcmAddressToOffset(tail, addr tailOff) != 0 or
     gcmAddressToOffset(offsetPtr(cast[ptr uint8](gIoBase),
                                 int(RhiFifoLabelOffset)), addr beginOff) != 0:
    rewindLog("[rsx] rewind offset conversion failed")
    gLastError = RhiError.rePresent
    return false

  # Phase 0: drain the previous lap.
  block:
    let waitStart = sysGetSystemTime()
    while ctrl.get != ctrl.put:
      if sysGetSystemTime() - waitStart >= S64(RhiRewindTimeoutUs):
        let waitUs = U32(sysGetSystemTime() - waitStart)
        inc gRewind.timeouts
        inc gRewind.abortedFrames
        gRewind.lastTail = tailOff
        gRewind.lastBeginOff = beginOff
        gRewind.lastGet = ctrl.get
        gRewind.lastPut = ctrl.put
        gRewind.lastLabel = 0
        gRewind.lastLabelSeen = labelAddr[]
        gRewind.lastWaitUs = waitUs
        rewindReport("drain", tailOff, beginOff, ctrl.get, ctrl.put, 0,
                     labelAddr[], waitUs, true)
        gLastError = RhiError.rePresent
        return false
      discard usleep(30)

  # Head at the jump target: acknowledgement label plus NOPs.
  gCtx.current = cast[ptr uint32](offsetPtr(cast[ptr uint8](gIoBase),
                                            int(RhiFifoLabelOffset)))
  inc gRewindLabel
  let label = gRewindLabel
  rsxSetWriteBackendLabel(gCtx, U8(GcmLabelIndex), label)
  rsxSetNopCommand(gCtx, RhiFifoHeadWords)
  gCtx.current = tail

  # Phase 1: write the JUMP at the tail, publish up to it, wait GET at tail.
  rsxSetJumpCommand(gCtx, beginOff)
  {.emit: "asm volatile(\"sync\" ::: \"memory\");".}
  ctrl.put = tailOff
  {.emit: "asm volatile(\"sync\" ::: \"memory\");".}
  var elapsedUs: S64
  if not waitFifoValue(addr ctrl.get, tailOff, addr elapsedUs):
    inc gRewind.timeouts
    inc gRewind.abortedFrames
    gRewind.lastTail = tailOff
    gRewind.lastBeginOff = beginOff
    gRewind.lastGet = ctrl.get
    gRewind.lastPut = ctrl.put
    gRewind.lastLabel = label
    gRewind.lastLabelSeen = labelAddr[]
    gRewind.lastWaitUs = U32(elapsedUs)
    rewindReport("jump-publish", tailOff, beginOff, ctrl.get, ctrl.put, label,
                 labelAddr[], U32(elapsedUs), true)
    gLastError = RhiError.rePresent
    return false

  # Phase 2: release the JUMP and wait for GET at begin.
  ctrl.put = beginOff
  {.emit: "asm volatile(\"sync\" ::: \"memory\");".}
  if not waitFifoValue(addr ctrl.get, beginOff, addr elapsedUs):
    inc gRewind.timeouts
    inc gRewind.abortedFrames
    gRewind.lastTail = tailOff
    gRewind.lastBeginOff = beginOff
    gRewind.lastGet = ctrl.get
    gRewind.lastPut = ctrl.put
    gRewind.lastLabel = label
    gRewind.lastLabelSeen = labelAddr[]
    gRewind.lastWaitUs = U32(elapsedUs)
    rewindReport("jump-follow", tailOff, beginOff, ctrl.get, ctrl.put, label,
                 labelAddr[], U32(elapsedUs), true)
    gLastError = RhiError.rePresent
    return false

  gCtx.begin = cast[ptr uint32](offsetPtr(cast[ptr uint8](gIoBase),
                                          int(RhiFifoLabelOffset)))
  gCtx.current = cast[ptr uint32](offsetPtr(cast[ptr uint8](gIoBase),
                                            int(RhiFifoStartOffset)))
  gCtx.`end` = cast[ptr uint32](offsetPtr(cast[ptr uint8](gIoBase),
                                          int(gCbSize) - 4))
  discard gcmAddressToOffset(gCtx.current, addr off)
  ctrl.put = off
  {.emit: "asm volatile(\"sync\" ::: \"memory\");".}

  inc gRewind.laps
  gRewind.lastTail = tailOff
  gRewind.lastBeginOff = beginOff
  gRewind.lastGet = ctrl.get
  gRewind.lastPut = ctrl.put
  gRewind.lastLabel = label
  gRewind.lastLabelSeen = labelAddr[]
  gRewind.lastWaitUs = U32(sysGetSystemTime() - lapStartTime)
  rewindReport("done", tailOff, beginOff, ctrl.get, ctrl.put, label,
               labelAddr[], gRewind.lastWaitUs, false)
  true

proc rhiRsxDebug*(debug: ptr RhiRsxRewindDebug) =
  if debug != nil:
    debug[] = gRewind

proc rhiRsxRewindLaps*(): U32 = gRewind.laps
proc rhiRsxRewindTimeouts*(): U32 = gRewind.timeouts

# ---------------------------------------------------------------------------
# Pipelines
# ---------------------------------------------------------------------------

proc pipelineInit(): bool =
  var fpUcode: pointer
  var fpSize: U32
  var vpSize: U32

  copyMem(addr gRectVpBlob[0], unsafeAddr RhiColorVpo[0], RhiColorVpo.len)
  copyMem(addr gRectFpBlob[0], unsafeAddr RhiColorFpo[0], RhiColorFpo.len)
  gRectVp = cast[ptr RsxVertexProgram](addr gRectVpBlob[0])
  gRectFp = cast[ptr RsxFragmentProgram](addr gRectFpBlob[0])
  rsxVertexProgramGetUCode(gRectVp, addr gRectVpUcode, addr vpSize)
  rsxFragmentProgramGetUCode(gRectFp, addr fpUcode, addr fpSize)

  var buf = rsxMemalign(64, fpSize)
  if buf == nil:
    return false
  copyMem(buf, fpUcode, int(fpSize))
  if rsxAddressToOffset(buf, addr gRectFpOffset) != 0:
    rsxFree(buf)
    return false
  gRectFpUcodeMem = buf

  gAttrPos = rsxVertexProgramGetAttrib(gRectVp, "position")
  gAttrColor = rsxVertexProgramGetAttrib(gRectVp, "color")
  if gAttrPos == nil or gAttrColor == nil:
    rsxFree(buf)
    return false

  gFillVerts = rsxMemalign(64, U32(RhiMaxVerts * RhiFillFloats *
                                  sizeof(F32)))
  if gFillVerts == nil:
    rsxFree(buf)
    return false

  copyMem(addr gTexVpBlob[0], unsafeAddr RhiTexVpo[0], RhiTexVpo.len)
  copyMem(addr gTexFpBlob[0], unsafeAddr RhiTexFpo[0], RhiTexFpo.len)
  gTexVp = cast[ptr RsxVertexProgram](addr gTexVpBlob[0])
  gTexFp = cast[ptr RsxFragmentProgram](addr gTexFpBlob[0])
  rsxVertexProgramGetUCode(gTexVp, addr gTexVpUcode, addr vpSize)
  rsxFragmentProgramGetUCode(gTexFp, addr fpUcode, addr fpSize)

  buf = rsxMemalign(64, fpSize)
  if buf == nil:
    rsxFree(gFillVerts)
    gFillVerts = nil
    return false
  copyMem(buf, fpUcode, int(fpSize))
  if rsxAddressToOffset(buf, addr gTexFpOffset) != 0:
    rsxFree(buf)
    rsxFree(gFillVerts)
    gFillVerts = nil
    return false
  gTexFpUcodeMem = buf

  gTexAttrPos = rsxVertexProgramGetAttrib(gTexVp, "position")
  gTexAttrColor = rsxVertexProgramGetAttrib(gTexVp, "color")
  gTexAttrUv = rsxVertexProgramGetAttrib(gTexVp, "texcoord")
  gTexUnit = rsxFragmentProgramGetAttrib(gTexFp, "texture")
  if gTexAttrPos == nil or gTexAttrColor == nil or gTexAttrUv == nil or
     gTexUnit == nil:
    rsxFree(buf)
    rsxFree(gFillVerts)
    gFillVerts = nil
    return false

  gTexVerts = rsxMemalign(64, U32(RhiMaxTexQuads * 4 * RhiTexFloats *
                                 sizeof(F32)))
  if gTexVerts == nil:
    rsxFree(buf)
    rsxFree(gFillVerts)
    gFillVerts = nil
    return false

  copyMem(addr gTexuiFpBlob[0], unsafeAddr RhiTexuiFpo[0], RhiTexuiFpo.len)
  gTexuiFp = cast[ptr RsxFragmentProgram](addr gTexuiFpBlob[0])
  rsxFragmentProgramGetUCode(gTexuiFp, addr fpUcode, addr fpSize)

  buf = rsxMemalign(64, fpSize)
  if buf == nil:
    rsxFree(gTexVerts)
    gTexVerts = nil
    return false
  copyMem(buf, fpUcode, int(fpSize))
  if rsxAddressToOffset(buf, addr gTexuiFpOffset) != 0:
    rsxFree(buf)
    rsxFree(gTexVerts)
    gTexVerts = nil
    return false
  gTexuiFpUcodeMem = buf

  gUiVerts = rsxMemalign(64, U32(RhiMaxTexQuads * 4 * RhiTexFloats *
                                sizeof(F32)))
  if gUiVerts == nil:
    rsxFree(gTexVerts)
    gTexVerts = nil
    rsxFree(buf)
    rsxFree(gFillVerts)
    gFillVerts = nil
    return false

  gBlendVerts = rsxMemalign(64, U32(RhiMaxBlendQuads * 4 * RhiFillFloats *
                                   sizeof(F32)))
  if gBlendVerts == nil:
    rsxFree(gTexVerts)
    gTexVerts = nil
    rsxFree(buf)
    rsxFree(gFillVerts)
    gFillVerts = nil
    return false
  true

proc pipelineFree() =
  for i in 0 ..< (RhiTextureSlots - 2):
    if gExtraTex[i].mem != nil:
      rsxFree(gExtraTex[i].mem)
    gExtraTex[i] = RhiTextureSlot()
  if gBlendVerts != nil:
    rsxFree(gBlendVerts)
  if gTexuiFpUcodeMem != nil:
    rsxFree(gTexuiFpUcodeMem)
  if gUiVerts != nil:
    rsxFree(gUiVerts)
  if gTexVerts != nil:
    rsxFree(gTexVerts)
  if gTexFpUcodeMem != nil:
    rsxFree(gTexFpUcodeMem)
  if gRectFpUcodeMem != nil:
    rsxFree(gRectFpUcodeMem)
  if gFillVerts != nil:
    rsxFree(gFillVerts)
  gBlendVerts = nil
  gUiVerts = nil
  gTexVerts = nil
  gFillVerts = nil
  gTexuiFpUcodeMem = nil
  gTexFpUcodeMem = nil
  gRectFpUcodeMem = nil

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

proc initBackend(width, height: int, hostAddr: pointer, hostSize: int): bool =
  if hostAddr == nil or hostSize <= 0:
    return false
  gArenaBytes = U32(hostSize)
  if not rsx2dInitContext(hostAddr, U32(hostSize)):
    return false

  var state: VideoState
  if videoGetState(0, 0, addr state) != 0 or state.state != 0:
    discard rsxFinish(gCtx, 0)
    gCtx = nil
    return false
  var resolution: VideoResolution
  if videoGetResolution(S32(state.displayMode.resolution),
                        addr resolution) != 0:
    discard rsxFinish(gCtx, 0)
    gCtx = nil
    return false

  gResWidth = U32(resolution.width)
  gResHeight = U32(resolution.height)
  if width > 0 and height > 0:
    gResWidth = U32(width)
    gResHeight = U32(height)

  var config: VideoConfiguration
  config.resolution = state.displayMode.resolution
  config.format = U8(VideoBufferFormatXrgb)
  config.pitch = U32(resolution.width) * U32(sizeof(U32))
  config.aspect = state.displayMode.aspect

  waitRsxIdle(gCtx)
  if videoConfigure(0, addr config, nil, 0) != 0:
    discard rsxFinish(gCtx, 0)
    gCtx = nil
    return false
  gPresentationHz = 60
  gPresentInterval = 1
  gNextPresentVblank = 0
  gFlipMode = U32(GcmFlipVsync)
  gcmSetFlipMode(gFlipMode)

  let depthSize = U32(resolution.width) * U32(resolution.height) * 2'u32
  gDepthBuffer = rsxMemalign(64, depthSize)
  if gDepthBuffer == nil:
    discard rsxFinish(gCtx, 0)
    gCtx = nil
    return false
  if rsxAddressToOffset(gDepthBuffer, addr gDepthOffset) != 0:
    rsxFree(gDepthBuffer)
    gDepthBuffer = nil
    discard rsxFinish(gCtx, 0)
    gCtx = nil
    return false
  gDepthBufferSize = depthSize

  if not pipelineInit():
    rsxFree(gDepthBuffer)
    gDepthBuffer = nil
    discard rsxFinish(gCtx, 0)
    gCtx = nil
    return false
  gcmResetFlipStatus()
  true

proc rhiInit*(width, height: int, hostArena: pointer, arenaSize: int): bool =
  if not initBackend(width, height, hostArena, arenaSize):
    gLastError = RhiError.reInit
    return false
  true

proc clearTextureBackend()

proc rhiShutdown*() =
  if gCtx == nil:
    return
  pipelineFree()
  clearTextureBackend()
  if gDepthBuffer != nil:
    rsxFree(gDepthBuffer)
    gDepthBuffer = nil
  discard rsxFinish(gCtx, 1)
  gCtx = nil

proc rhiGetResolution*(width, height: var int): bool =
  width = int(gResWidth)
  height = int(gResHeight)
  gResWidth > 0 and gResHeight > 0

proc framebufferFind(id: int): ptr RhiFb =
  for i in 0 ..< RhiRsxMaxFramebuffers:
    if gFramebuffers[i].mem != nil and gFramebuffers[i].id == id:
      return addr gFramebuffers[i]
  nil

proc rhiBindFramebuffer*(id: int) =
  let buffer = framebufferFind(id)
  if buffer == nil:
    return
  var sf: GcmSurface
  sf.`type` = U8(GcmSurfaceTypeLinear)
  sf.antiAlias = U8(GcmSurfaceCenter1)
  sf.colorFormat = U8(GcmSurfaceX8R8G8B8)
  sf.colorTarget = U8(GcmSurfaceTarget0)
  sf.colorLocation[0] = U8(GcmLocationRsx)
  sf.colorOffset[0] = buffer.offset
  sf.colorPitch[0] = U32(sizeof(U32)) * U32(buffer.width)
  sf.colorLocation[1] = U8(GcmLocationRsx)
  sf.colorLocation[2] = U8(GcmLocationRsx)
  sf.colorLocation[3] = U8(GcmLocationRsx)
  sf.colorOffset[1] = 0
  sf.colorOffset[2] = 0
  sf.colorOffset[3] = 0
  sf.colorPitch[1] = 64
  sf.colorPitch[2] = 64
  sf.colorPitch[3] = 64
  sf.depthFormat = U8(GcmSurfaceZetaZ16)
  sf.depthLocation = U8(GcmLocationRsx)
  sf.depthOffset = gDepthOffset
  sf.depthPitch = U32(sizeof(U16)) * U32(buffer.width)
  sf.width = U16(buffer.width)
  sf.height = U16(buffer.height)
  rsxSetSurface(gCtx, addr sf)

proc rhiClear*(rgb: uint32) =
  let bg = 0xFF000000'u32 or (rgb and 0x00FFFFFF'u32)
  rsxSetClearColor(gCtx, bg)
  rsxSetClearDepthStencil(gCtx, 0xFFFFFFFF'u32)
  rsxClearSurface(gCtx, GcmClearR or GcmClearG or GcmClearB or GcmClearA or
                       GcmClearS or GcmClearZ)

proc waitFlip() =
  let waitStart = sysGetSystemTime()
  while gcmGetFlipStatus() != 0:
    if sysGetSystemTime() - waitStart >= S64(RhiRewindTimeoutUs):
      let waitUs = U32(sysGetSystemTime() - waitStart)
      inc gRewind.flipTimeouts
      gRewind.lastFlipStatus = gcmGetFlipStatus()
      gRewind.lastFlipWaitUs = waitUs
      rewindLog("[rsx] flip TIMEOUT status=" & $gRewind.lastFlipStatus &
                " wait=" & $waitUs & "us")
      break
    discard usleep(200)
  gcmResetFlipStatus()

proc flipBuffer(id: int): bool =
  if gcmSetFlip(gCtx, U8(id)) != 0:
    return false
  rsxFlushBuffer(gCtx)
  gcmSetWaitFlip(gCtx)
  true

proc rhiFlip*(id: int) =
  discard flipBuffer(id)

proc rhiSetPresentationHz*(hz: int): bool =
  if hz != 30 and hz != 60:
    return false
  gPresentationHz = hz
  gPresentInterval = if hz == 30: 2 else: 1
  gNextPresentVblank = 0
  true

proc rhiPresent*(id: int): bool =
  if gPresentInterval < 1:
    gPresentInterval = 1
  var now = gcmGetVBlankCount()
  if gNextPresentVblank == 0:
    gNextPresentVblank = now
  now = gcmGetVBlankCount()
  if now < gNextPresentVblank:
    while now < gNextPresentVblank:
      discard usleep(200)
      now = gcmGetVBlankCount()
  elif now > gNextPresentVblank:
    gNextPresentVblank = now

  waitFlip()
  if not flipBuffer(id):
    gLastError = RhiError.rePresent
    return false
  gNextPresentVblank = gcmGetVBlankCount() + U64(gPresentInterval)
  true

proc addFramebufferBackend(id, width, height: int): bool =
  var buffer: ptr RhiFb
  if width <= 0 or height <= 0 or id < 0:
    return false
  for i in 0 ..< RhiRsxMaxFramebuffers:
    if gFramebuffers[i].mem != nil and gFramebuffers[i].id == id:
      buffer = addr gFramebuffers[i]
      break
    if gFramebuffers[i].mem == nil and buffer == nil:
      buffer = addr gFramebuffers[i]
  if buffer == nil:
    return false
  if buffer.mem != nil:
    rsxFree(buffer.mem)
    buffer.mem = nil
  let pitch = int(sizeof(U32)) * width
  let size = pitch * height
  buffer.mem = cast[ptr uint32](rsxMemalign(64, U32(size)))
  if buffer.mem == nil:
    return false
  if rsxAddressToOffset(buffer.mem, addr buffer.offset) != 0:
    rsxFree(buffer.mem)
    buffer.mem = nil
    return false
  if gcmSetDisplayBuffer(U8(id), buffer.offset, U32(pitch), U32(width),
                         U32(height)) != 0:
    rsxFree(buffer.mem)
    buffer.mem = nil
    return false
  buffer.width = width
  buffer.height = height
  buffer.id = id
  true

proc rhiAddFramebuffer*(id, width, height: int): bool =
  if not addFramebufferBackend(id, width, height):
    gLastError = RhiError.reFramebuffer
    return false
  true

# ---------------------------------------------------------------------------
# Geometry emission
# ---------------------------------------------------------------------------

proc emitFill(v: ptr UncheckedArray[F32], x, y, w, h: int, color: uint32) =
  let l = F32(x) / F32(gResWidth) * 2.0'f32 - 1.0'f32
  let r = F32(x + w) / F32(gResWidth) * 2.0'f32 - 1.0'f32
  let t = 1.0'f32 - F32(y) / F32(gResHeight) * 2.0'f32
  let b = 1.0'f32 - F32(y + h) / F32(gResHeight) * 2.0'f32
  let fr = F32((color shr 16) and 0xff) / 255.0'f32
  let fg = F32((color shr 8) and 0xff) / 255.0'f32
  let fb = F32(color and 0xff) / 255.0'f32
  let fa = F32((color shr 24) and 0xff) / 255.0'f32
  v[0] = l; v[1] = t; v[2] = 0.0'f32; v[3] = fr; v[4] = fg; v[5] = fb; v[6] = fa
  v[7] = r; v[8] = t; v[9] = 0.0'f32; v[10] = fr; v[11] = fg; v[12] = fb; v[13] = fa
  v[14] = r; v[15] = b; v[16] = 0.0'f32; v[17] = fr; v[18] = fg; v[19] = fb; v[20] = fa
  v[21] = l; v[22] = b; v[23] = 0.0'f32; v[24] = fr; v[25] = fg; v[26] = fb; v[27] = fa

proc emitTexquad(v: ptr UncheckedArray[F32], c: RhiCmd, useAlpha: bool) =
  let x = int(c.x)
  let y = int(c.y)
  let w = int(c.w)
  let h = int(c.h)
  let l = F32(x) / F32(gResWidth) * 2.0'f32 - 1.0'f32
  let r = F32(x + w) / F32(gResWidth) * 2.0'f32 - 1.0'f32
  let t = 1.0'f32 - F32(y) / F32(gResHeight) * 2.0'f32
  let b = 1.0'f32 - F32(y + h) / F32(gResHeight) * 2.0'f32
  let fr = F32((c.color shr 16) and 0xff) / 255.0'f32
  let fg = F32((c.color shr 8) and 0xff) / 255.0'f32
  let fb = F32(c.color and 0xff) / 255.0'f32
  let fa = if useAlpha: F32((c.color shr 24) and 0xff) / 255.0'f32 else: 1.0'f32
  let u0 = F32(c.u0) / 65536.0'f32
  let v0 = F32(c.v0) / 65536.0'f32
  let u1 = F32(c.u1) / 65536.0'f32
  let v1 = F32(c.v1) / 65536.0'f32
  v[0] = l; v[1] = t; v[2] = 0.0'f32; v[3] = fr; v[4] = fg; v[5] = fb; v[6] = fa; v[7] = u0; v[8] = v0
  v[9] = r; v[10] = t; v[11] = 0.0'f32; v[12] = fr; v[13] = fg; v[14] = fb; v[15] = fa; v[16] = u1; v[17] = v0
  v[18] = r; v[19] = b; v[20] = 0.0'f32; v[21] = fr; v[22] = fg; v[23] = fb; v[24] = fa; v[25] = u1; v[26] = v1
  v[27] = l; v[28] = b; v[29] = 0.0'f32; v[30] = fr; v[31] = fg; v[32] = fb; v[33] = fa; v[34] = u0; v[35] = v1

proc texPassBegin(mem: pointer, offset: U32, tw, th: int,
                  fp: ptr RsxFragmentProgram, fpOffset: U32) =
  var tex: GcmTexture
  tex.format = U8(GcmTextureFormatA8R8G8B8 or GcmTextureFormatLin)
  tex.mipmap = 1
  tex.dimension = U8(GcmTextureDims2D)
  tex.cubemap = U8(GcmFalse)
  tex.remap = (U32(GcmTextureRemapTypeRemap) shl GcmTextureRemapTypeBShift) or
              (U32(GcmTextureRemapTypeRemap) shl GcmTextureRemapTypeGShift) or
              (U32(GcmTextureRemapTypeRemap) shl GcmTextureRemapTypeRShift) or
              (U32(GcmTextureRemapTypeRemap) shl GcmTextureRemapTypeAShift) or
              (U32(GcmTextureRemapColorB) shl GcmTextureRemapColorBShift) or
              (U32(GcmTextureRemapColorG) shl GcmTextureRemapColorGShift) or
              (U32(GcmTextureRemapColorR) shl GcmTextureRemapColorRShift) or
              (U32(GcmTextureRemapColorA) shl GcmTextureRemapColorAShift)
  tex.width = U16(tw)
  tex.height = U16(th)
  tex.depth = 1
  tex.pitch = U32(tw) * 4'u32
  tex.location = U8(GcmLocationRsx)
  tex.offset = offset
  rsxLoadTexture(gCtx, gTexUnit.index, addr tex)
  rsxTextureControl(gCtx, gTexUnit.index, U32(GcmTrue), 0'u32 shl 8,
                    12'u32 shl 8, U32(GcmTextureMaxAniso1))
  rsxTextureFilter(gCtx, gTexUnit.index, 0, U32(GcmTextureNearest),
                   U32(GcmTextureNearest), U32(GcmTextureConvolutionQuincunx))
  rsxTextureWrapMode(gCtx, gTexUnit.index, U32(GcmTextureClampToEdge),
                     U32(GcmTextureClampToEdge), U32(GcmTextureClampToEdge),
                     0, U32(GcmTextureZfuncLess), 0)
  rsxSetBlendFunc(gCtx, GcmSrcAlpha, GcmOneMinusSrcAlpha, GcmSrcAlpha,
                  GcmOneMinusSrcAlpha)
  rsxSetBlendEquation(gCtx, GcmFuncAdd, GcmFuncAdd)
  rsxSetBlendEnable(gCtx, U8(GcmTrue))
  rsxLoadVertexProgram(gCtx, gTexVp, gTexVpUcode)
  rsxLoadFragmentProgramLocation(gCtx, fp, fpOffset, U8(GcmLocationRsx))
  rsxInvalidateTextureCache(gCtx, GcmInvalidateTexture)

proc texPassDraw(verts: pointer, firstQuad, quads: int) =
  var vOffset: U32
  let first = offsetPtr(cast[ptr F32](verts),
                        firstQuad * 4 * RhiTexFloats)
  syncRange(first, U32(quads * 4 * RhiTexFloats * sizeof(F32)))
  discard rsxAddressToOffset(first, addr vOffset)
  let stride = U32(RhiTexFloats * sizeof(F32))
  rsxBindVertexArrayAttrib(gCtx, gTexAttrPos.index, 0, vOffset, stride, 3,
                           GcmVertexDataTypeF32, U8(GcmLocationRsx))
  rsxBindVertexArrayAttrib(gCtx, gTexAttrColor.index, 0,
                           vOffset + U32(3 * sizeof(F32)), stride, 4,
                           GcmVertexDataTypeF32, U8(GcmLocationRsx))
  rsxBindVertexArrayAttrib(gCtx, gTexAttrUv.index, 0,
                           vOffset + U32(7 * sizeof(F32)), stride, 2,
                           GcmVertexDataTypeF32, U8(GcmLocationRsx))
  rsxDrawVertexArray(gCtx, GcmTypeQuads, 0, U32(quads * 4))
  rsxInvalidateVertexCache(gCtx)

proc rectPassDraw(verts: pointer, firstQuad, quads: int) =
  if quads <= 0:
    return
  var vOffset: U32
  let first = offsetPtr(cast[ptr F32](verts), firstQuad * 4 * RhiFillFloats)
  syncRange(first, U32(quads * 4 * RhiFillFloats * sizeof(F32)))
  rsxLoadVertexProgram(gCtx, gRectVp, gRectVpUcode)
  rsxLoadFragmentProgramLocation(gCtx, gRectFp, gRectFpOffset,
                                 U8(GcmLocationRsx))
  discard rsxAddressToOffset(first, addr vOffset)
  let stride = U32(RhiFillFloats * sizeof(F32))
  rsxBindVertexArrayAttrib(gCtx, gAttrPos.index, 0, vOffset, stride, 3,
                           GcmVertexDataTypeF32, U8(GcmLocationRsx))
  rsxBindVertexArrayAttrib(gCtx, gAttrColor.index, 0,
                           vOffset + U32(3 * sizeof(F32)), stride, 4,
                           GcmVertexDataTypeF32, U8(GcmLocationRsx))
  rsxDrawVertexArray(gCtx, GcmTypeQuads, 0, U32(quads * 4))
  rsxInvalidateVertexCache(gCtx)

proc textureSlotGet(slot: int, mem: var pointer, offset: var U32, w, h: var int): bool

proc rhiDraw*(commands: ptr RhiCmd, count: int): int =
  var runsN = 0
  var fillCount = 0
  var blendCount = 0
  var texCount = 0
  var uiCount = 0
  var clipX = 0
  var clipY = 0
  var clipW = int(gResWidth)
  var clipH = int(gResHeight)

  if commands == nil or count <= 0:
    return 0
  gStats.submitted += int32(count)
  var effective = count
  if effective > RhiMaxCmds:
    gStats.dropped += int32(effective - RhiMaxCmds)
    gLastError = RhiError.reOverflow
    effective = RhiMaxCmds
  gStats.drawn += int32(effective)

  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  for i in 0 ..< effective:
    let c = table[i]
    let kind = c.kind and 0xFF'u32
    let slotCode = (c.kind shr 8) and 0x0F'u32
    let textureSlot = U8(if slotCode != 0: slotCode - 1
                        elif kind == 4: 1'u32 else: 0'u32)
    var slot = -1
    let alpha = U8(c.color shr 24)

    if kind == 7: # reset clip
      clipX = 0; clipY = 0; clipW = int(gResWidth); clipH = int(gResHeight)
      continue
    if kind == 6: # set clip
      clipX = if c.x < 0: 0 else: int(c.x)
      clipY = if c.y < 0: 0 else: int(c.y)
      var right = int(c.x +% c.w)
      var bottom = int(c.y +% c.h)
      if right > int(gResWidth): right = int(gResWidth)
      if bottom > int(gResHeight): bottom = int(gResHeight)
      clipW = if right > clipX: right - clipX else: 0
      clipH = if bottom > clipY: bottom - clipY else: 0
      continue

    if kind == 1 and fillCount < RhiMaxCmds:
      emitFill(cast[ptr UncheckedArray[F32]](
        offsetPtr(cast[ptr uint8](gFillVerts), fillCount * 4 * RhiFillFloats)),
        int(c.x), int(c.y), int(c.w), int(c.h), c.color)
      slot = fillCount
      inc fillCount
    elif kind == 3 and blendCount < RhiMaxBlendQuads:
      emitFill(cast[ptr UncheckedArray[F32]](
        offsetPtr(cast[ptr uint8](gBlendVerts), blendCount * 4 * RhiFillFloats)),
        int(c.x), int(c.y), int(c.w), int(c.h), c.color)
      slot = blendCount
      inc blendCount
    elif (kind == 2 or kind == 5) and texCount < RhiMaxTexQuads:
      emitTexquad(cast[ptr UncheckedArray[F32]](
        offsetPtr(cast[ptr uint8](gTexVerts), texCount * 4 * RhiTexFloats)), c, kind == 5)
      slot = texCount
      inc texCount
    elif kind == 4 and uiCount < RhiMaxTexQuads:
      emitTexquad(cast[ptr UncheckedArray[F32]](
        offsetPtr(cast[ptr uint8](gUiVerts), uiCount * 4 * RhiTexFloats)), c, true)
      slot = uiCount
      inc uiCount
    if slot < 0:
      continue

    let last = if runsN > 0: addr gDrawRuns[runsN - 1] else: nil
    if last != nil and last.kind == U8(kind) and
       last.textureSlot == textureSlot and
       int(last.clipX) == clipX and int(last.clipY) == clipY and
       int(last.clipW) == clipW and int(last.clipH) == clipH and
       ((kind != 3 and kind != 4 and kind != 5) or last.alpha == alpha):
      inc last.count
    else:
      gDrawRuns[runsN].first = U16(slot)
      gDrawRuns[runsN].count = 1
      gDrawRuns[runsN].kind = U8(kind)
      gDrawRuns[runsN].alpha = alpha
      gDrawRuns[runsN].textureSlot = textureSlot
      gDrawRuns[runsN].clipX = U16(clipX)
      gDrawRuns[runsN].clipY = U16(clipY)
      gDrawRuns[runsN].clipW = U16(clipW)
      gDrawRuns[runsN].clipH = U16(clipH)
      inc runsN

  rsxSetColorMask(gCtx, GcmColorMaskB or GcmColorMaskG or GcmColorMaskR or
                       GcmColorMaskA)
  let w = F32(gResWidth)
  let h = F32(gResHeight)
  var scale: array[4, F32]
  var offset: array[4, F32]
  scale[0] = w * 0.5'f32
  scale[1] = h * -0.5'f32
  scale[2] = (1.0'f32 - 0.0'f32) * 0.5'f32
  scale[3] = 0.0'f32
  offset[0] = w * 0.5'f32
  offset[1] = h * 0.5'f32
  offset[2] = (1.0'f32 + 0.0'f32) * 0.5'f32
  offset[3] = 0.0'f32
  rsxSetViewport(gCtx, 0, 0, U32(w), U32(h), 0.0'f32, 1.0'f32,
                 addr scale[0], addr offset[0])
  rsxSetScissor(gCtx, 0, 0, U32(w), U32(h))
  rsxSetDepthTestEnable(gCtx, U8(GcmFalse))
  rsxSetDepthWriteEnable(gCtx, 0)
  rsxSetLogicOpEnable(gCtx, U8(GcmFalse))
  rsxSetShadeModel(gCtx, GcmShadeModelSmooth)
  rsxSetFrontFace(gCtx, GcmFrontfaceCcw)
  rsxSetZMinMaxControl(gCtx, U8(GcmFalse), U8(GcmTrue), U8(GcmFalse))
  for i in 0 ..< 8:
    rsxSetViewportClip(gCtx, U32(i), U32(w), U32(h))

  for i in 0 ..< runsN:
    let run = addr gDrawRuns[i]
    let ca = U32(run.alpha) shl 24
    if run.clipW == 0 or run.clipH == 0:
      continue
    rsxSetScissor(gCtx, U32(run.clipX), U32(run.clipY), U32(run.clipW),
                  U32(run.clipH))
    case int(run.kind)
    of 1: # fill
      rsxSetBlendEnable(gCtx, U8(GcmFalse))
      rectPassDraw(gFillVerts, int(run.first), int(run.count))
    of 3: # blend
      if ca == 0'u32:
        continue
      rsxSetBlendColor(gCtx, ca, ca)
      rsxSetBlendFunc(gCtx, GcmConstantAlpha, GcmOneMinusConstantAlpha,
                      GcmConstantAlpha, GcmOneMinusConstantAlpha)
      rsxSetBlendEquation(gCtx, GcmFuncAdd, GcmFuncAdd)
      rsxSetBlendEnable(gCtx, U8(GcmTrue))
      rectPassDraw(gBlendVerts, int(run.first), int(run.count))
    of 2: # textured
      var mem: pointer
      var textureOffset: U32
      var tw, th: int
      if not textureSlotGet(int(run.textureSlot), mem, textureOffset, tw, th) or
         tw <= 0 or th <= 0:
        continue
      texPassBegin(mem, textureOffset, tw, th, gTexFp, gTexFpOffset)
      texPassDraw(gTexVerts, int(run.first), int(run.count))
    of 5: # textured alpha
      var mem: pointer
      var textureOffset: U32
      var tw, th: int
      if ca == 0'u32 or
         not textureSlotGet(int(run.textureSlot), mem, textureOffset, tw, th) or
         tw <= 0 or th <= 0:
        continue
      texPassBegin(mem, textureOffset, tw, th, gTexuiFp, gTexuiFpOffset)
      rsxSetBlendColor(gCtx, ca, ca)
      rsxSetBlendFunc(gCtx, GcmConstantAlpha, GcmOneMinusConstantAlpha,
                      GcmConstantAlpha, GcmOneMinusConstantAlpha)
      rsxSetBlendEquation(gCtx, GcmFuncAdd, GcmFuncAdd)
      rsxSetBlendEnable(gCtx, U8(GcmTrue))
      texPassDraw(gTexVerts, int(run.first), int(run.count))
    of 4: # UI
      var mem: pointer
      var textureOffset: U32
      var tw, th: int
      if ca == 0'u32 or
         not textureSlotGet(int(run.textureSlot), mem, textureOffset, tw, th) or
         tw <= 0 or th <= 0:
        continue
      texPassBegin(mem, textureOffset, tw, th, gTexuiFp, gTexuiFpOffset)
      rsxSetBlendColor(gCtx, ca, ca)
      rsxSetBlendFunc(gCtx, GcmConstantAlpha, GcmOneMinusConstantAlpha,
                      GcmConstantAlpha, GcmOneMinusConstantAlpha)
      rsxSetBlendEquation(gCtx, GcmFuncAdd, GcmFuncAdd)
      rsxSetBlendEnable(gCtx, U8(GcmTrue))
      texPassDraw(gUiVerts, int(run.first), int(run.count))
    else:
      discard
  rsxSetBlendEnable(gCtx, U8(GcmFalse))
  rsxSetDepthTestEnable(gCtx, U8(GcmTrue))
  rsxSetDepthWriteEnable(gCtx, 1)
  effective

proc textureSlotGet(slot: int, mem: var pointer, offset: var U32, w, h: var int): bool =
  if slot == 0:
    mem = gTexMem; offset = gTexOffset; w = gTexW; h = gTexH
    return gTexMem != nil
  if slot == 1:
    mem = gUiMem; offset = gUiOffset; w = gUiW; h = gUiH
    return gUiMem != nil
  if slot < 2 or slot >= RhiTextureSlots:
    return false
  let t = addr gExtraTex[slot - 2]
  mem = t.mem; offset = t.offset; w = t.w; h = t.h
  t.mem != nil

proc setTextureBackend(width, height: int, rgba: pointer): bool =
  if rgba == nil or width <= 0 or height <= 0 or (width mod 16) != 0 or
     width > 4096 or height > 4096:
    return false
  let size = U32(width * height * 4)
  if gTexMem == nil or size > gTexCap:
    let mem = rsxMemalign(64, size)
    if mem == nil:
      return false
    if gTexMem != nil:
      rsxFree(gTexMem)
    gTexMem = mem
    gTexCap = size
    if rsxAddressToOffset(gTexMem, addr gTexOffset) != 0:
      rsxFree(gTexMem)
      gTexMem = nil
      gTexCap = 0
      return false
  copyMem(gTexMem, rgba, int(size))
  syncRange(gTexMem, size)
  gTexW = width
  gTexH = height
  true

proc clearTextureBackend() =
  if gTexMem != nil:
    rsxFree(gTexMem)
    gTexMem = nil
  gTexOffset = 0
  gTexCap = 0
  gTexW = 0
  gTexH = 0

proc setUiTextureBackend(width, height: int, rgba: pointer): bool =
  if rgba == nil or width <= 0 or height <= 0 or (width mod 16) != 0 or
     width > 4096 or height > 4096:
    return false
  let size = U32(width * height * 4)
  if gUiMem == nil or size > gUiCap:
    let mem = rsxMemalign(64, size)
    if mem == nil:
      return false
    if gUiMem != nil:
      rsxFree(gUiMem)
    gUiMem = mem
    gUiCap = size
    if rsxAddressToOffset(gUiMem, addr gUiOffset) != 0:
      rsxFree(gUiMem)
      gUiMem = nil
      gUiCap = 0
      return false
  copyMem(gUiMem, rgba, int(size))
  syncRange(gUiMem, size)
  gUiW = width
  gUiH = height
  true

proc clearUiTexture() =
  if gUiMem != nil:
    rsxFree(gUiMem)
    gUiMem = nil
  gUiOffset = 0
  gUiCap = 0
  gUiW = 0
  gUiH = 0

proc textureReject(slot: int, reason: string) =
  let line = "texture slot " & $slot & " rejected: " & reason
  if gLogLineHook != nil:
    gLogLineHook(cstring(line))
  else:
    stderr.writeLine("[bones_rhi] " & line)
  gLastError = RhiError.reTexture

proc rhiSetTextureSlot*(slot, width, height: int, rgba: pointer): bool =
  if rgba == nil:
    textureReject(slot, "no data")
    return false
  if width <= 0 or height <= 0:
    textureReject(slot, "empty size " & $width & "x" & $height)
    return false
  if slot < 0 or slot >= RhiTextureSlots:
    textureReject(slot, "slot outside 0.." & $(RhiTextureSlots - 1))
    return false
  if (width mod 16) != 0:
    textureReject(slot, "width " & $width & "%16 != 0")
    return false
  if width > 4096 or height > 4096:
    textureReject(slot, "dimension " & $width & "x" & $height & " > 4096")
    return false
  if slot == 0:
    if setTextureBackend(width, height, rgba):
      return true
    gLastError = RhiError.reTexture
    return false
  if slot == 1:
    if setUiTextureBackend(width, height, rgba):
      return true
    gLastError = RhiError.reTexture
    return false
  let t = addr gExtraTex[slot - 2]
  let size = U32(width * height * 4)
  if t.mem == nil or size > t.cap:
    let mem = rsxMemalign(64, size)
    if mem == nil:
      return false
    if t.mem != nil:
      rsxFree(t.mem)
    t.mem = mem
    t.cap = size
    if rsxAddressToOffset(t.mem, addr t.offset) != 0:
      rsxFree(t.mem)
      t[] = RhiTextureSlot()
      return false
  copyMem(t.mem, rgba, int(size))
  syncRange(t.mem, size)
  t.w = width
  t.h = height
  true

proc rhiClearTextureSlot*(slot: int) =
  if slot == 0:
    clearTextureBackend()
    return
  if slot == 1:
    clearUiTexture()
    return
  if slot < 2 or slot >= RhiTextureSlots:
    return
  let t = addr gExtraTex[slot - 2]
  if t.mem != nil:
    rsxFree(t.mem)
  t[] = RhiTextureSlot()

proc liveTextureCount(): int =
  if gTexMem != nil: inc result
  if gUiMem != nil: inc result
  for i in 0 ..< (RhiTextureSlots - 2):
    if gExtraTex[i].mem != nil: inc result

proc rhiStats*(): RhiStats =
  result.submitted = gStats.submitted
  result.drawn = gStats.drawn
  result.dropped = gStats.dropped
  result.textures = int32(liveTextureCount())
  result.arenaBytes = int32(gArenaBytes)

proc rhiLastError*(): RhiError =
  gLastError

# ---------------------------------------------------------------------------
# C ABI (bindings/rhi.h)
# ---------------------------------------------------------------------------

proc rhiInitAbi(width, height: cint, hostAddr: pointer,
                hostSize: cint): cint {.exportc: "rhi_init", cdecl.} =
  cint(if rhiInit(int(width), int(height), hostAddr, int(hostSize)): 1 else: 0)

proc rhiShutdownAbi() {.exportc: "rhi_shutdown", cdecl.} =
  rhiShutdown()

proc rhiGetResolutionAbi(width, height: ptr cint)
  {.exportc: "rhi_get_resolution", cdecl.} =
  var w, h: int
  if rhiGetResolution(w, h):
    if width != nil: width[] = cint(w)
    if height != nil: height[] = cint(h)

proc rhiAddFramebufferAbi(id, width, height: cint): cint
  {.exportc: "rhi_add_framebuffer", cdecl.} =
  cint(if rhiAddFramebuffer(int(id), int(width), int(height)): 1 else: 0)

proc rhiBindFramebufferAbi(id: cint)
  {.exportc: "rhi_bind_framebuffer", cdecl.} =
  rhiBindFramebuffer(int(id))

proc rhiClearAbi(rgb: uint32) {.exportc: "rhi_clear", cdecl.} =
  rhiClear(rgb)

proc rhiBeginFrameAbi(): cint {.exportc: "rhi_begin_frame", cdecl.} =
  cint(if rhiBeginFrame(): 1 else: 0)

proc rhiDrawAbi(cmds: ptr RhiCmd, count: cint): cint
  {.exportc: "rhi_draw", cdecl.} =
  cint(rhiDraw(cmds, int(count)))

proc rhiFlipAbi(id: cint) {.exportc: "rhi_flip", cdecl.} =
  rhiFlip(int(id))

proc rhiPresentAbi(id: cint): cint {.exportc: "rhi_present", cdecl.} =
  cint(if rhiPresent(int(id)): 1 else: 0)

proc rhiSetPresentationHzAbi(hz: cint): cint
  {.exportc: "rhi_set_presentation_hz", cdecl.} =
  cint(if rhiSetPresentationHz(int(hz)): 1 else: 0)

proc rhiSetTextureSlotAbi(slot, width, height: cint, rgba: pointer): cint
  {.exportc: "rhi_set_texture_slot", cdecl.} =
  cint(if rhiSetTextureSlot(int(slot), int(width), int(height), rgba): 1 else: 0)

proc rhiClearTextureSlotAbi(slot: cint)
  {.exportc: "rhi_clear_texture_slot", cdecl.} =
  rhiClearTextureSlot(int(slot))

proc rhiStatsAbi(stats: ptr RhiStats) {.exportc: "rhi_stats", cdecl.} =
  if stats != nil:
    stats[] = rhiStats()

proc rhiLastErrorAbi(): cint {.exportc: "rhi_last_error", cdecl.} =
  cint(ord(rhiLastError()))

# The internal debug surface of src/rsx/rhi_rsx.h, kept as C symbols.
proc rhiRsxDebugAbi(debug: ptr RhiRsxRewindDebug)
  {.exportc: "rhi_rsx_debug", cdecl.} =
  rhiRsxDebug(debug)

proc rhiRsxRewindLapsAbi(): U32
  {.exportc: "rhi_rsx_rewind_laps", cdecl.} =
  rhiRsxRewindLaps()

proc rhiRsxRewindTimeoutsAbi(): U32
  {.exportc: "rhi_rsx_rewind_timeouts", cdecl.} =
  rhiRsxRewindTimeouts()
