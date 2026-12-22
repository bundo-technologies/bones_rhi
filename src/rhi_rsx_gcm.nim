## PSL1GHT GCM/RSX foreign declarations for the RSX backend.
##
## This is the foreign-function interface, not a backend: the logic lives in
## rhi_rsx.nim. Types come from the PS3 toolchain headers; the legacy `rsx*`
## helpers that core.c used are declared by name (they come from the game's
## PSL1GHT build).
##
## The host has no PSL1GHT runtime, so this module is compile-checked only
## (`nim check`), never executed or linked here.

type
  U32* = uint32
  S32* = int32
  F32* = float32
  U64* = uint64
  S64* = int64
  U8* = uint8
  U16* = uint16
  Vu32* = uint32

  GcmContextData* {.importc: "_gcmCtxData", header: "<rsx/gcm_sys.h>",
    bycopy.} = object
    begin*: ptr uint32
    `end`*: ptr uint32
    current*: ptr uint32
    callback*: pointer

  GcmControlRegister* {.importc: "_gcmCtrlRegister",
    header: "<rsx/gcm_sys.h>", bycopy.} = object
    put*: Vu32
    get*: Vu32
    `ref`*: Vu32

  GcmSurface* {.importc: "_gcmSurface", header: "<rsx/gcm_sys.h>",
    bycopy.} = object
    `type`*: U8
    antiAlias*: U8
    colorFormat*: U8
    colorTarget*: U8
    colorLocation*: array[4, U8]
    colorOffset*: array[4, U32]
    colorPitch*: array[4, U32]
    depthFormat*: U8
    depthLocation*: U8
    depthPad*: array[2, U8]
    depthOffset*: U32
    depthPitch*: U32
    width*: U16
    height*: U16
    x*: U16
    y*: U16

  GcmTexture* {.importc: "_gcmTexture", header: "<rsx/gcm_sys.h>",
    bycopy.} = object
    format*: U8
    mipmap*: U8
    dimension*: U8
    cubemap*: U8
    remap*: U32
    width*: U16
    height*: U16
    depth*: U16
    location*: U8
    pad*: U8
    pitch*: U32
    offset*: U32

  VideoDisplayMode* {.importc: "_videodisplaymode",
    header: "<sysutil/video.h>", bycopy.} = object
    resolution*: U8
    scanMode*: U8
    conversion*: U8
    aspect*: U8
    padding*: array[2, U8]
    width*: U16
    height*: U16
    padding2*: array[6, U8]
    refreshRate*: U8

  VideoState* {.importc: "_videostate", header: "<sysutil/video.h>",
    bycopy.} = object
    state*: U8
    colorSpace*: U8
    padding*: array[6, U8]
    displayMode*: VideoDisplayMode

  VideoConfiguration* {.importc: "_videoconfig",
    header: "<sysutil/video.h>", bycopy.} = object
    resolution*: U8
    format*: U8
    aspect*: U8
    padding*: array[9, U8]
    pitch*: U32

  VideoResolution* {.importc: "_videoresolution",
    header: "<sysutil/video.h>", bycopy.} = object
    width*: U16
    height*: U16

  RsxVertexProgram* {.importc: "rsxVertexProgram",
    header: "<rsx/rsx_program.h>", incompleteStruct.} = object
  RsxFragmentProgram* {.importc: "rsxFragmentProgram",
    header: "<rsx/rsx_program.h>", incompleteStruct.} = object
  RsxProgramAttrib* {.importc: "rsxProgramAttrib",
    header: "<rsx/rsx_program.h>", bycopy.} = object
    index*: U8

const
  # GCM constants, from the PSL1GHT headers.
  GcmLabelIndex* = 255
  GcmFlipVsync* = 2
  GcmDefaultFifoModeConditional* = 2
  GcmLocationRsx* = 0
  GcmSurfaceX8R8G8B8* = 5
  GcmSurfaceTarget0* = 1
  GcmSurfaceTargetMrt1* = 0x13
  GcmSurfaceTargetMrt2* = 0x17
  GcmSurfaceTargetMrt3* = 0x1f
  GcmSurfaceZetaZ16* = 1
  GcmSurfaceTypeLinear* = 1
  GcmSurfaceCenter1* = 0
  GcmClearR* = 0x10'u32
  GcmClearG* = 0x20'u32
  GcmClearB* = 0x40'u32
  GcmClearA* = 0x80'u32
  GcmClearS* = 0x02'u32
  GcmClearZ* = 0x01'u32
  GcmTextureFormatA8R8G8B8* = 5
  GcmTextureFormatLin* = 0x20
  GcmTextureDims2D* = 2
  GcmTrue* = 1
  GcmFalse* = 0
  GcmTextureRemapTypeBShift* = 14
  GcmTextureRemapTypeGShift* = 12
  GcmTextureRemapTypeRShift* = 10
  GcmTextureRemapTypeAShift* = 8
  GcmTextureRemapColorB* = 3
  GcmTextureRemapColorG* = 2
  GcmTextureRemapColorR* = 1
  GcmTextureRemapColorA* = 0
  GcmTextureRemapColorBShift* = 6
  GcmTextureRemapColorGShift* = 4
  GcmTextureRemapColorRShift* = 2
  GcmTextureRemapColorAShift* = 0
  GcmTextureRemapTypeRemap* = 2
  GcmTextureMaxAniso1* = 0
  GcmTextureNearest* = 1
  GcmTextureConvolutionQuincunx* = 1
  GcmTextureClampToEdge* = 3
  GcmTextureZfuncLess* = 1
  GcmSrcAlpha* = 0x0302'u32
  GcmOneMinusSrcAlpha* = 0x0303'u32
  GcmConstantAlpha* = 0x8003'u32
  GcmOneMinusConstantAlpha* = 0x8004'u32
  GcmFuncAdd* = 0x8006'u32
  GcmTypeQuads* = 8'u32
  GcmVertexDataTypeF32* = 2'u32
  GcmColorMaskB* = 0x00000001'u32
  GcmColorMaskG* = 0x00000100'u32
  GcmColorMaskR* = 0x00010000'u32
  GcmColorMaskA* = 0x01000000'u32
  GcmShadeModelSmooth* = 0x1D01'u32
  GcmFrontfaceCcw* = 0x0901'u32
  GcmInvalidateTexture* = 1'u32
  GcmTypePoints* = 1'u32
  GcmTypeLines* = 2'u32
  GcmTypeTriangles* = 5'u32
  GcmFrontfaceCw* = 0x0900'u32
  GcmIndexType32B* = 0'u8
  GcmSurfaceZetaZ24S8* = 2
  GcmNever* = 0x0200'u32
  GcmLess* = 0x0201'u32
  GcmEqual* = 0x0202'u32
  GcmLequal* = 0x0203'u32
  GcmGreater* = 0x0204'u32
  GcmGequal* = 0x0206'u32
  GcmAlways* = 0x0207'u32
  GcmCullFront* = 0x0404'u32
  GcmCullBack* = 0x0405'u32
  GcmCullAll* = 0x0408'u32
  VideoBufferFormatXrgb* = 0
  VideoAspectAuto* = 0
  VideoAspect4x3* = 1
  VideoAspect16x9* = 2

# GCM entry points (in the PSL1GHT headers).
proc gcmInitDefaultFifoMode*(mode: S32): S32
  {.importc: "gcmInitDefaultFifoMode", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmInitBody*(ctx: ptr ptr GcmContextData, cmdSize: U32, ioSize: U32,
                  ioAddress: pointer): S32
  {.importc: "gcmInitBody", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmAddressToOffset*(address: pointer, offset: ptr U32): S32
  {.importc: "gcmAddressToOffset", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmGetControlRegister*(): ptr GcmControlRegister
  {.importc: "gcmGetControlRegister", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmGetLabelAddress*(index: U8): ptr U32
  {.importc: "gcmGetLabelAddress", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmSetFlipMode*(mode: U32)
  {.importc: "gcmSetFlipMode", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmResetFlipStatus*()
  {.importc: "gcmResetFlipStatus", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmSetDisplayBuffer*(bufferId: U8, offset: U32, pitch: U32, width: U32,
                          height: U32): S32
  {.importc: "gcmSetDisplayBuffer", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmSetFlip*(ctx: ptr GcmContextData, bufferId: U8): S32
  {.importc: "gcmSetFlip", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmSetWaitFlip*(ctx: ptr GcmContextData)
  {.importc: "gcmSetWaitFlip", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmGetFlipStatus*(): U32
  {.importc: "gcmGetFlipStatus", header: "<rsx/gcm_sys.h>", cdecl.}
proc gcmGetVBlankCount*(): U64
  {.importc: "gcmGetVBlankCount", header: "<rsx/gcm_sys.h>", cdecl.}

proc videoGetState*(videoOut: S32, deviceIndex: S32, state: ptr VideoState): S32
  {.importc: "videoGetState", header: "<sysutil/video.h>", cdecl.}
proc videoGetResolution*(resolutionId: S32,
                         resolution: ptr VideoResolution): S32
  {.importc: "videoGetResolution", header: "<sysutil/video.h>", cdecl.}
proc videoConfigure*(videoOut: S32, config: ptr VideoConfiguration,
                     option: pointer, blocking: S32): S32
  {.importc: "videoConfigure", header: "<sysutil/video.h>", cdecl.}

proc sysGetSystemTime*(): S64
  {.importc: "sysGetSystemTime", header: "<sys/systime.h>", cdecl.}
proc usleep*(usec: uint32): cint
  {.importc: "usleep", header: "<unistd.h>", cdecl.}

# RSX helpers. They are the legacy PSL1GHT wrapper layer used by the original
# ps3_rsx2d; the game's toolchain provides them.
proc rsxInit*(ctx: ptr ptr GcmContextData, cmdSize: U32, ioSize: U32,
              ioAddress: pointer): S32
  {.importc: "rsxInit", header: "<rsx/rsx.h>", cdecl.}
proc rsxHeapInit*(): S32 {.importc: "rsxHeapInit", cdecl.}
proc rsxFinish*(ctx: ptr GcmContextData, flag: U32): S32
  {.importc: "rsxFinish", cdecl.}
proc rsxFlushBuffer*(ctx: ptr GcmContextData)
  {.importc: "rsxFlushBuffer", cdecl.}
proc rsxSetWriteBackendLabel*(ctx: ptr GcmContextData, index: U8, value: U32)
  {.importc: "rsxSetWriteBackendLabel", cdecl.}
proc rsxSetWaitLabel*(ctx: ptr GcmContextData, index: U8, value: U32)
  {.importc: "rsxSetWaitLabel", cdecl.}
proc rsxSetNopCommand*(ctx: ptr GcmContextData, count: U32)
  {.importc: "rsxSetNopCommand", cdecl.}
proc rsxSetJumpCommand*(ctx: ptr GcmContextData, offset: U32)
  {.importc: "rsxSetJumpCommand", cdecl.}
proc rsxSetSurface*(ctx: ptr GcmContextData, surface: ptr GcmSurface)
  {.importc: "rsxSetSurface", cdecl.}
proc rsxSetClearColor*(ctx: ptr GcmContextData, color: U32)
  {.importc: "rsxSetClearColor", cdecl.}
proc rsxSetClearDepthStencil*(ctx: ptr GcmContextData, value: U32)
  {.importc: "rsxSetClearDepthStencil", cdecl.}
proc rsxClearSurface*(ctx: ptr GcmContextData, mask: U32)
  {.importc: "rsxClearSurface", cdecl.}
proc rsxSetColorMask*(ctx: ptr GcmContextData, mask: U32)
  {.importc: "rsxSetColorMask", cdecl.}
proc rsxSetViewport*(ctx: ptr GcmContextData, x, y, width, height: U32,
                     minZ, maxZ: F32, scale, offset: ptr F32)
  {.importc: "rsxSetViewport", cdecl.}
proc rsxSetScissor*(ctx: ptr GcmContextData, x, y, w, h: U32)
  {.importc: "rsxSetScissor", cdecl.}
proc rsxSetDepthTestEnable*(ctx: ptr GcmContextData, enable: U8)
  {.importc: "rsxSetDepthTestEnable", cdecl.}
proc rsxSetDepthWriteEnable*(ctx: ptr GcmContextData, enable: U8)
  {.importc: "rsxSetDepthWriteEnable", cdecl.}
proc rsxSetLogicOpEnable*(ctx: ptr GcmContextData, enable: U8)
  {.importc: "rsxSetLogicOpEnable", cdecl.}
proc rsxSetShadeModel*(ctx: ptr GcmContextData, model: U32)
  {.importc: "rsxSetShadeModel", cdecl.}
proc rsxSetFrontFace*(ctx: ptr GcmContextData, face: U32)
  {.importc: "rsxSetFrontFace", cdecl.}
proc rsxSetZMinMaxControl*(ctx: ptr GcmContextData, zmin: U8, zmax: U8,
                           zw: U8)
  {.importc: "rsxSetZMinMaxControl", cdecl.}
proc rsxSetViewportClip*(ctx: ptr GcmContextData, index: U32, w: U32, h: U32)
  {.importc: "rsxSetViewportClip", cdecl.}
proc rsxSetBlendEnable*(ctx: ptr GcmContextData, enable: U8)
  {.importc: "rsxSetBlendEnable", cdecl.}
proc rsxSetBlendColor*(ctx: ptr GcmContextData, color: U32, color2: U32)
  {.importc: "rsxSetBlendColor", cdecl.}
proc rsxSetBlendFunc*(ctx: ptr GcmContextData, sfactor: U32, dfactor: U32,
                      sfactorAlpha: U32, dfactorAlpha: U32)
  {.importc: "rsxSetBlendFunc", cdecl.}
proc rsxSetBlendEquation*(ctx: ptr GcmContextData, equation: U32,
                          equation2: U32)
  {.importc: "rsxSetBlendEquation", cdecl.}
proc rsxLoadTexture*(ctx: ptr GcmContextData, index: U8,
                     texture: ptr GcmTexture)
  {.importc: "rsxLoadTexture", cdecl.}
proc rsxTextureControl*(ctx: ptr GcmContextData, index: U8, enable: U32,
                        minLod: U32, maxLod: U32, maxAniso: U32)
  {.importc: "rsxTextureControl", cdecl.}
proc rsxTextureFilter*(ctx: ptr GcmContextData, index: U8, bias: U8,
                       minFilter: U32, magFilter: U32, convolution: U32)
  {.importc: "rsxTextureFilter", cdecl.}
proc rsxTextureWrapMode*(ctx: ptr GcmContextData, index: U8, wrapS: U32,
                         wrapT: U32, wrapR: U32, unsignedRemap: U8,
                         zfunc: U32, gamma: U8)
  {.importc: "rsxTextureWrapMode", cdecl.}
proc rsxLoadVertexProgram*(ctx: ptr GcmContextData, vp: ptr RsxVertexProgram,
                           ucode: pointer)
  {.importc: "rsxLoadVertexProgram", cdecl.}
proc rsxLoadFragmentProgramLocation*(ctx: ptr GcmContextData,
                                     fp: ptr RsxFragmentProgram,
                                     offset: U32, location: U8)
  {.importc: "rsxLoadFragmentProgramLocation", cdecl.}
proc rsxInvalidateTextureCache*(ctx: ptr GcmContextData, mask: U32)
  {.importc: "rsxInvalidateTextureCache", cdecl.}
proc rsxBindVertexArrayAttrib*(ctx: ptr GcmContextData, index: U8,
                               buffer: U8, offset: U32, stride: U32,
                               count: U8, dataType: U32, location: U8)
  {.importc: "rsxBindVertexArrayAttrib", cdecl.}
proc rsxDrawVertexArray*(ctx: ptr GcmContextData, prim: U32, first: U32,
                         count: U32)
  {.importc: "rsxDrawVertexArray", cdecl.}
proc rsxInvalidateVertexCache*(ctx: ptr GcmContextData)
  {.importc: "rsxInvalidateVertexCache", cdecl.}
proc rsxSetDepthFunc*(ctx: ptr GcmContextData, depthFunc: U32)
  {.importc: "rsxSetDepthFunc", cdecl.}
proc rsxSetCullFace*(ctx: ptr GcmContextData, cull: U32)
  {.importc: "rsxSetCullFace", cdecl.}
proc rsxSetCullFaceEnable*(ctx: ptr GcmContextData, enable: U32)
  {.importc: "rsxSetCullFaceEnable", cdecl.}
proc rsxSetVertexProgramConstants*(ctx: ptr GcmContextData, start: U32,
                                   count: U32, data: ptr F32)
  {.importc: "rsxSetVertexProgramConstants", cdecl.}
proc rsxDrawIndexArray*(ctx: ptr GcmContextData, prim: U8, offset: U32,
                        count: U32, dataType: U8, location: U8)
  {.importc: "rsxDrawIndexArray", cdecl.}
proc rsxMemalign*(alignment: U32, size: U32): pointer
  {.importc: "rsxMemalign", header: "<rsx/mm.h>", cdecl.}
proc rsxFree*(p: pointer)
  {.importc: "rsxFree", header: "<rsx/mm.h>", cdecl.}
proc rsxAddressToOffset*(p: pointer, offset: ptr U32): S32
  {.importc: "rsxAddressToOffset", cdecl.}
proc rsxVertexProgramGetUCode*(vp: ptr RsxVertexProgram, ucode: ptr pointer,
                               size: ptr U32)
  {.importc: "rsxVertexProgramGetUCode", header: "<rsx/rsx_program.h>", cdecl.}
proc rsxFragmentProgramGetUCode*(fp: ptr RsxFragmentProgram,
                                 ucode: ptr pointer, size: ptr U32)
  {.importc: "rsxFragmentProgramGetUCode", header: "<rsx/rsx_program.h>", cdecl.}
proc rsxVertexProgramGetAttrib*(vp: ptr RsxVertexProgram,
                                name: cstring): ptr RsxProgramAttrib
  {.importc: "rsxVertexProgramGetAttrib", header: "<rsx/rsx_program.h>", cdecl.}
proc rsxFragmentProgramGetAttrib*(fp: ptr RsxFragmentProgram,
                                  name: cstring): ptr RsxProgramAttrib
  {.importc: "rsxFragmentProgramGetAttrib", header: "<rsx/rsx_program.h>", cdecl.}
