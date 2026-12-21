## Checks for the multi-platform shader layer (src/rhi_shader.nim) and the
## fixed material library (src/rhi_shader_materials.nim).
##
## GLSL is recompiled when glslc/glslangValidator is available. The RSX
## fallback tools (spirv-cross, cgc) are not installed here, so the fallback is
## checked through its detection/reporting path, never by running cgc.
##
## The RSX container checks use the committed microcode in
## src/rsx/*_vpo.h / *_fpo.h (via rhi_rsx_shaders): they verify the header
## parsing against real data instead of an invented layout or limit.

import std/[os, strutils]

import rhi_core
import rhi_shader
import rhi_shader_materials
import rhi_rsx_shaders

proc bytesOf(data: openArray[uint8]): string =
  result = newString(data.len)
  for i, value in data:
    result[i] = char(value)

block spirvInstructionCounting:
  # Header (5 words) + two instructions: 1 word and 3 words.
  let words = [SpirvMagic, 0x00010500'u32, 0x000d0007'u32, 0x00000001'u32,
               0x00000000'u32,
               (1'u32 shl 16) or 17'u32,       # wordCount 1, opcode 17
               (3'u32 shl 16) or 54'u32, 1'u32, 2'u32]
  doAssert spirvInstructionCount(words) == 2
  doAssert spirvWellFormed(words)
  doAssert spirvInstructionCount(@[SpirvMagic]) == 0
  # A zero word count stops the walk instead of looping forever.
  doAssert spirvInstructionCount(@[SpirvMagic, 0'u32, 0'u32, 0'u32, 0'u32,
                                   0'u32]) == 0
  # An instruction that runs past the end is malformed.
  doAssert not spirvWellFormed(@[SpirvMagic, 0'u32, 0'u32, 0'u32, 0'u32,
                                (2'u32 shl 16)])
  # A bad magic number is rejected, not counted as instructions.
  doAssert not spirvWellFormed(@[0'u32, 0'u32, 0'u32, 0'u32, 0'u32, 17'u32])

block rsxContainerParsing:
  # Counts from the committed VP/FP containers (ucode offset at byte 20).
  doAssert rsxInstructionCount(bytesOf(RhiColorVpo)) == 3
  doAssert rsxInstructionCount(bytesOf(RhiColorFpo)) == 1
  doAssert rsxInstructionCount(bytesOf(RhiTexVpo)) == 4
  doAssert rsxInstructionCount(bytesOf(RhiTexFpo)) == 2
  doAssert rsxInstructionCount(bytesOf(RhiTexuiFpo)) == 5
  doAssert rsxUcodeOffset(bytesOf(RhiColorVpo)) == 112
  doAssert rsxUcodeOffset(bytesOf(RhiColorFpo)) == 64
  doAssert rsxMagic(bytesOf(RhiTexVpo)) == RsxMagicVertex
  doAssert rsxMagic(bytesOf(RhiTexFpo)) == RsxMagicFragment
  doAssert rsxInstructionCount("short") == -1
  var bad = bytesOf(RhiColorVpo)
  bad[0] = 'X'
  doAssert rsxInstructionCount(bad) == -1

block roundTrip:
  let words = [SpirvMagic, 1'u32, 2'u32, 3'u32, 4'u32]
  doAssert spirvWords(spirvBytes(words)) == @words

block noInventedRsxLimits:
  # The exact RSX limits come from the SDK; the defaults must not pretend.
  doAssert DefaultRsxLimits.vertex == 0
  doAssert DefaultRsxLimits.fragment == 0

block materialLibrary:
  doAssert ord(high(MaterialShader)) + 1 == 5
  for material in MaterialShader:
    let program = materialProgram(material)
    doAssert program.name.len > 0
    doAssert materialName(material).len > 0
    doAssert program.vertex.glsl.startsWith("#version 450")
    doAssert program.fragment.glsl.startsWith("#version 450")
    for source in [program.vertex, program.fragment]:
      doAssert source.spirv.len > 5
      doAssert source.spirv[0] == SpirvMagic
      # vulkan1.2 emits SPIR-V 1.5 (major 1, minor 5), per the README.
      doAssert ((source.spirv[1] shr 16) and 0xff) == 1
      doAssert ((source.spirv[1] shr 8) and 0xff) == 5
      doAssert spirvWellFormed(source.spirv)
      doAssert spirvInstructionCount(source.spirv) > 0
      # Cg is a documented placeholder for the RSX phase (B2).
      doAssert source.cg.len == 0

block embeddedGlslMatchesSources:
  let dir = "src/shaders/materials"
  if dirExists(dir):
    for material in MaterialShader:
      let program = materialProgram(material)
      doAssert program.vertex.glsl == readFile(dir / (program.name & ".vert"))
      doAssert program.fragment.glsl ==
        readFile(dir / (program.name & ".frag"))
  else:
    echo "t_shader: material sources not found, stale-embed check skipped"

block cookCompilesEveryMaterialWhenAvailable:
  let tools = findToolchain()
  if tools.glslc.len > 0:
    for material in MaterialShader:
      let program = materialProgram(material)
      var cooked = ShaderProgram(name: program.name)
      cooked.setGlsl(ssVertex, program.vertex.glsl)
      cooked.setGlsl(ssFragment, program.fragment.glsl)
      let report = cook(cooked, tools, fallbackRsx = false)
      doAssert cooked.vertex.spirv[0] == SpirvMagic
      doAssert cooked.fragment.spirv[0] == SpirvMagic
      doAssert report.spirvInstructions > 0
  else:
    echo "t_shader: glslc not available, GLSL compile skipped"

block cookNeverReplacesCg:
  var program = ShaderProgram(name: "keep")
  program.setSpirv(ssVertex, [SpirvMagic, 0x00010500'u32, 0'u32, 0'u32, 0'u32])
  program.setCg(ssVertex, "existing cg")
  # A toolchain with no cgc: the fallback must leave the Cg source alone.
  let report = cook(program, CookToolchain(), fallbackRsx = true)
  doAssert program.vertex.cg == "existing cg"
  doAssert not report.rsxFallbackUsed

block missingGlslcIsClear:
  var program = ShaderProgram(name: "noGlsLc")
  program.setGlsl(ssVertex, "#version 450\nvoid main() {}\n")
  var raised = false
  try:
    discard cook(program, CookToolchain(), fallbackRsx = false)
  except CookError as error:
    raised = true
    doAssert error.msg.contains("glslc")
  doAssert raised

block computeIsTierOne:
  var program = ShaderProgram(name: "compute")
  var raised = false
  try:
    program.setGlsl(ssCompute, "#version 450\nvoid main() {}\n")
  except CookError as error:
    raised = true
    doAssert error.msg.contains("tier 1")
  doAssert raised

echo "bones_rhi: shader layer checks OK"
