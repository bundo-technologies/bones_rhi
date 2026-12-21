## Multi-platform shader programs for the core layer.
##
## A ShaderProgram carries one source per backend:
##   - OpenGL: GLSL
##   - Vulkan: SPIR-V
##   - RSX:    Cg compiled to VP/FP microcode
##
## The cook step (a desktop tool, see tools/cook_shaders.nim) fills the missing
## representations: GLSL -> SPIR-V with glslc/glslang, always targeting
## `vulkan1.2` (SPIR-V 1.5), as the README requires, and, optionally, an RSX
## fallback GLSL -> SPIR-V -> HLSL (spirv-cross) -> Cg (cgc) with an
## instruction/limit report.
##
## The fallback NEVER replaces Cg source that already exists. When the RSX
## tools are missing the fallback is reported as unavailable, not silently
## skipped, and the Cg section stays empty. The cgc profiles are not baked in:
## they are supplied by the caller from the PS3 SDK (see docs/SHADERS.md).
##
## This module has no engine material-format dependency: parsing .shader files
## with {pc}/{ps3} sections is the engine's job; here a program is plain Nim
## data. The fixed material library lives in rhi_shader_materials (generated
## from src/shaders/materials by the cook).

import std/[os, osproc, strutils]

import rhi_core

type
  ShaderSourceKind* = enum
    ssGlsl, ssSpirv, ssCg

  ShaderSource* = object
    ## One stage's sources. `glsl` is required for the desktop cook; `spirv`
    ## and `cg` are produced when missing (cg only through the RSX fallback).
    glsl*: string
    spirv*: seq[uint32]
    cg*: string

  ShaderProgram* = object
    name*: string
    vertex*: ShaderSource
    fragment*: ShaderSource

  CookToolchain* = object
    ## Located optional tools; a missing tool is an empty string.
    glslc*: string
    spirvCross*: string
    cgc*: string
    vertexProfile*: string
      ## cgc profile for the vertex stage, from the PS3 SDK. Empty means the
      ## RSX fallback cannot run (no profile is invented here).
    fragmentProfile*: string
      ## cgc profile for the fragment stage.

  RsxLimits* = object
    ## Instruction ceilings in 16-byte instructions. 0 means unknown/not
    ## checked. The exact RSX shader limits belong to the SDK (the 3D plan
    ## only says "tight shader limits"), so no number is baked in here.
    vertex*: int
    fragment*: int

  CookReport* = object
    name*: string
    spirvInstructions*: int
    rsxVertexInstructions*: int
    rsxFragmentInstructions*: int
    rsxFallbackUsed*: bool
    notes*: seq[string]

  CookError* = object of CatchableError

const
  DefaultRsxLimits* = RsxLimits(vertex: 0, fragment: 0)
  ## SPIR-V magic number (little-endian words).
  SpirvMagic* = 0x07230203'u32
  ## RSX instruction size in bytes: every VP/FP instruction is four words.
  RsxInstructionBytes* = 16
  ## Offset of the ucode offset in the VP/FP container header (big-endian).
  ## Verified against the committed containers in src/rsx/*_vpo.h / *_fpo.h.
  RsxUcodeOffsetField* = 20
  ## "VP"/"FP" magic at the start of a container, as the first two bytes.
  RsxMagicVertex* = 0x5650'u16
  RsxMagicFragment* = 0x4650'u16

proc findToolchain*(): CookToolchain =
  ## Locates the optional tools on PATH; missing tools stay empty strings.
  result.glslc = findExe("glslc")
  if result.glslc.len == 0:
    result.glslc = findExe("glslangValidator")
  result.spirvCross = findExe("spirv-cross")
  result.cgc = findExe("cgc")

proc glslStageFlag(stage: ShaderStage): string =
  case stage
  of ssVertex: "vert"
  of ssFragment: "frag"
  of ssCompute: "comp"

proc checkStage(stage: ShaderStage) =
  ## Only the graphics stages are cooked here; compute is tier 1 on Vulkan
  ## and does not exist on the RSX (see docs/3D_PLAN.md).
  if stage == ssCompute:
    raise newException(CookError,
      "compute shaders are tier 1 and not part of the material cook")

proc setGlsl*(program: var ShaderProgram, stage: ShaderStage, source: string) =
  checkStage(stage)
  case stage
  of ssVertex: program.vertex.glsl = source
  of ssFragment: program.fragment.glsl = source
  of ssCompute: discard

proc setSpirv*(program: var ShaderProgram, stage: ShaderStage,
               words: openArray[uint32]) =
  checkStage(stage)
  case stage
  of ssVertex: program.vertex.spirv = @words
  of ssFragment: program.fragment.spirv = @words
  of ssCompute: discard

proc setCg*(program: var ShaderProgram, stage: ShaderStage, source: string) =
  ## Records existing Cg source. The cook never overwrites it.
  checkStage(stage)
  case stage
  of ssVertex: program.vertex.cg = source
  of ssFragment: program.fragment.cg = source
  of ssCompute: discard

proc sourceOf(program: ShaderProgram, stage: ShaderStage): ShaderSource =
  case stage
  of ssVertex: program.vertex
  of ssFragment: program.fragment
  of ssCompute: ShaderSource()

proc spirvWords*(bytes: string): seq[uint32] =
  ## Reinterprets a SPIR-V byte blob as words. The cook runs on a
  ## little-endian desktop host, which is SPIR-V's word order.
  if bytes.len mod 4 != 0:
    raise newException(CookError, "SPIR-V size is not a multiple of four")
  result = newSeq[uint32](bytes.len div 4)
  if bytes.len > 0:
    copyMem(addr result[0], unsafeAddr bytes[0], bytes.len)

proc spirvBytes*(words: openArray[uint32]): string =
  result = newString(words.len * 4)
  if words.len > 0:
    copyMem(addr result[0], unsafeAddr words[0], result.len)

proc spirvInstructionCount*(words: openArray[uint32]): int =
  ## Walks the SPIR-V instruction stream: each instruction starts with
  ## (wordCount shl 16) or opcode. Malformed streams stop the count.
  if words.len < 5 or words[0] != SpirvMagic:
    return 0
  var i = 5
  while i < words.len:
    let wordCount = int(words[i] shr 16)
    if wordCount == 0 or i + wordCount > words.len:
      break
    inc result
    i += wordCount

proc spirvWellFormed*(words: openArray[uint32]): bool =
  ## True when the module has the magic number and every instruction fits.
  if words.len < 5 or words[0] != SpirvMagic:
    return false
  var i = 5
  while i < words.len:
    let wordCount = int(words[i] shr 16)
    if wordCount == 0 or i + wordCount > words.len:
      return false
    i += wordCount
  true

proc readBe32(data: string, offset: int): int =
  (ord(data[offset]) shl 24) or (ord(data[offset + 1]) shl 16) or
    (ord(data[offset + 2]) shl 8) or ord(data[offset + 3])

proc rsxMagic*(ucode: string): uint16 =
  ## The container magic ("VP"/"FP"), or 0 when the blob is too short.
  if ucode.len < 2:
    return 0
  (uint16(ord(ucode[0])) shl 8) or uint16(ord(ucode[1]))

proc rsxUcodeOffset*(ucode: string): int =
  ## Byte offset of the microcode inside a VP/FP container, or -1.
  ## The header layout follows the committed src/rsx containers.
  if ucode.len < RsxUcodeOffsetField + 4:
    return -1
  let magic = rsxMagic(ucode)
  if magic != RsxMagicVertex and magic != RsxMagicFragment:
    return -1
  let offset = readBe32(ucode, RsxUcodeOffsetField)
  if offset < 0 or offset > ucode.len:
    return -1
  offset

proc rsxInstructionCount*(ucode: string): int =
  ## Counts 16-byte microcode instructions in a VP/FP container.
  ## Returns -1 when the container is invalid.
  let offset = rsxUcodeOffset(ucode)
  if offset < 0:
    return -1
  let size = ucode.len - offset
  if size mod RsxInstructionBytes != 0:
    return -1
  size div RsxInstructionBytes

proc runTool(tool: string, args: string, what: string): string =
  let (output, code) = execCmdEx(quoteShell(tool) & " " & args)
  if code != 0:
    raise newException(CookError,
      what & " failed (exit " & $code & "): " & output.strip)
  output

proc cookSpirv(program: var ShaderProgram, stage: ShaderStage,
               tools: CookToolchain, workDir: string) =
  let source = sourceOf(program, stage)
  if source.spirv.len > 0 or source.glsl.len == 0:
    return
  if tools.glslc.len == 0:
    raise newException(CookError,
      "glslc/glslangValidator not found: cannot compile GLSL to SPIR-V")
  let flag = glslStageFlag(stage)
  let input = workDir / (program.name & "." & flag & ".glsl")
  let output = workDir / (program.name & "." & flag & ".spv")
  writeFile(input, source.glsl)
  if tools.glslc.endsWith("glslangValidator"):
    discard runTool(tools.glslc, "-V --target-env vulkan1.2 -S " & flag &
                    " -o " & quoteShell(output) & " " & quoteShell(input),
                    "glslangValidator")
  else:
    discard runTool(tools.glslc, "--target-env=vulkan1.2 -fshader-stage=" &
                    flag & " -o " & quoteShell(output) & " " &
                    quoteShell(input), "glslc")
  let words = spirvWords(readFile(output))
  if not spirvWellFormed(words):
    raise newException(CookError, "glslc produced an invalid SPIR-V module")
  program.setSpirv(stage, words)

proc cookRsxFallback(program: var ShaderProgram, stage: ShaderStage,
                     tools: CookToolchain, limits: RsxLimits,
                     report: var CookReport, workDir: string) =
  ## GLSL -> SPIR-V -> HLSL -> Cg -> VP/FP. Only fills an empty Cg section.
  let source = sourceOf(program, stage)
  if source.cg.len > 0:
    report.notes.add "stage " & $stage & ": Cg source present, kept as is"
    return
  if tools.spirvCross.len == 0 or tools.cgc.len == 0:
    report.notes.add "stage " & $stage &
      ": RSX fallback unavailable (spirv-cross/cgc not found); Cg left empty"
    return
  let profile =
    if stage == ssVertex: tools.vertexProfile else: tools.fragmentProfile
  if profile.len == 0:
    report.notes.add "stage " & $stage &
      ": RSX fallback unavailable (cgc profile not configured; " &
      "see docs/SHADERS.md); Cg left empty"
    return
  if source.spirv.len == 0:
    report.notes.add "stage " & $stage &
      ": RSX fallback needs SPIR-V first (no glslc?); Cg left empty"
    return
  let flag = glslStageFlag(stage)
  let spvPath = workDir / (program.name & "." & flag & ".spv")
  writeFile(spvPath, spirvBytes(source.spirv))
  let hlslPath = workDir / (program.name & "." & flag & ".hlsl")
  discard runTool(tools.spirvCross,
    "--hlsl --shader-stage=" & flag & " --output " & quoteShell(hlslPath) &
    " " & quoteShell(spvPath), "spirv-cross")
  let cgOut = workDir / (program.name & "." & flag & ".cg.bin")
  discard runTool(tools.cgc,
    "-profile " & profile & " -o " & quoteShell(cgOut) & " " &
    quoteShell(hlslPath), "cgc")
  let compiled = readFile(cgOut)
  let instructions = rsxInstructionCount(compiled)
  if instructions < 0:
    raise newException(CookError,
      "cgc output for " & $stage &
      " is not a VP/FP container (see docs/SHADERS.md)")
  let limit = if stage == ssVertex: limits.vertex else: limits.fragment
  if stage == ssVertex:
    report.rsxVertexInstructions = instructions
  else:
    report.rsxFragmentInstructions = instructions
  if limit > 0 and instructions > limit:
    raise newException(CookError,
      $stage & " shader needs " & $instructions & " instructions but the " &
      "configured RSX limit is " & $limit & " (program " & report.name & ")")
  program.setCg(stage, compiled)
  report.rsxFallbackUsed = true
  if limit > 0:
    report.notes.add "stage " & $stage & ": RSX fallback produced " &
      $instructions & "/" & $limit & " instructions"
  else:
    report.notes.add "stage " & $stage & ": RSX fallback produced " &
      $instructions & " instructions (no limit configured)"

proc cook*(program: var ShaderProgram, tools: CookToolchain,
           fallbackRsx = true, limits = DefaultRsxLimits,
           workDir = ""): CookReport =
  ## Fills the missing backend representations of `program`.
  ##
  ## - SPIR-V is compiled from GLSL when missing (always, for Vulkan).
  ## - The RSX fallback runs only when requested and only for an empty Cg
  ##   section; existing Cg is never replaced.
  ## - Raises CookError with a clear message when a required tool is missing
  ##   or a configured RSX limit is exceeded.
  result.name = program.name
  let dir = if workDir.len > 0: workDir else:
    getTempDir() / "bones_rhi_cook"
  createDir(dir)

  cookSpirv(program, ssVertex, tools, dir)
  cookSpirv(program, ssFragment, tools, dir)

  result.spirvInstructions = max(
    spirvInstructionCount(program.vertex.spirv),
    spirvInstructionCount(program.fragment.spirv))

  # Existing Cg is reported, never touched; the fallback only fills gaps.
  if fallbackRsx:
    cookRsxFallback(program, ssVertex, tools, limits, result, dir)
    cookRsxFallback(program, ssFragment, tools, limits, result, dir)
  else:
    if program.vertex.cg.len > 0 or program.fragment.cg.len > 0:
      result.notes.add "Cg source present, kept as is"
