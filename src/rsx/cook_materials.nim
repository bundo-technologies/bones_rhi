## Optional RSX material cook: Cg sources -> VP/FP microcode with cgc.
##
## cgc is part of the PS3 SDK and is not on the development host, so this
## script is a no-op with a clear message there. It never invents profiles:
## the caller passes the cgc profile names the toolchain provides.
##
##   cook_materials --vp-profile:<name> --fp-profile:<name> \
##                  [--vp-limit:N] [--fp-limit:N] [--out:DIR]
##
## Each src/rsx/shaders_materials/<name>.{vcg,fcg} is compiled to
## <out>/<name>.{vpo,fpo}. The VP/FP container header gives the ucode offset
## (big-endian u32 at byte 12); every instruction is 16 bytes, so the report
## prints instructions against the limit when one was given.

import std/[os, osproc, strformat, strutils]

const
  UcodeOffsetField = 12
  InstructionBytes = 16

proc instructionCount(ucode: string): int =
  if ucode.len < UcodeOffsetField + 4:
    return -1
  let magic = (ord(ucode[0]) shl 8) or ord(ucode[1])
  if magic != 0x5650 and magic != 0x4650:
    return -1
  let offset = (ord(ucode[UcodeOffsetField]) shl 24) or
               (ord(ucode[UcodeOffsetField + 1]) shl 16) or
               (ord(ucode[UcodeOffsetField + 2]) shl 8) or
               ord(ucode[UcodeOffsetField + 3])
  if offset < 0 or offset >= ucode.len:
    return -1
  (ucode.len - offset) div InstructionBytes

proc main() =
  var vpProfile, fpProfile, outDir = ""
  var vpLimit, fpLimit = -1
  for arg in commandLineParams():
    if arg.startsWith("--vp-profile:"): vpProfile = arg[13 .. ^1]
    elif arg.startsWith("--fp-profile:"): fpProfile = arg[13 .. ^1]
    elif arg.startsWith("--vp-limit:"): vpLimit = parseInt(arg[11 .. ^1])
    elif arg.startsWith("--fp-limit:"): fpLimit = parseInt(arg[11 .. ^1])
    elif arg.startsWith("--out:"): outDir = arg[6 .. ^1]
  if vpProfile.len == 0 or fpProfile.len == 0:
    stderr.writeLine("cook_materials: --vp-profile and --fp-profile are " &
                     "required (no profile defaults are assumed)")
    quit(2)
  if outDir.len == 0:
    outDir = "build/rsx_materials"
  createDir(outDir)

  let cgc = findExe("cgc")
  if cgc.len == 0:
    echo "cook_materials: cgc not found on PATH; nothing cooked."
    echo "  (The RSX materials stay Cg sources; install the PS3 SDK to " &
         "produce VP/FP microcode.)"
    quit(0)

  let here = currentSourcePath().parentDir / "shaders_materials"
  var failed = false
  for name in ["unlit", "sprite", "lambert", "lambert_vcolor", "skinned"]:
    for (extension, stage, profile, limit) in [
        ("vcg", "vertex", vpProfile, vpLimit),
        ("fcg", "fragment", fpProfile, fpLimit)]:
      let source = here / (name & "." & extension)
      if not fileExists(source):
        continue
      let output = outDir / (name & "." &
                            (if stage == "vertex": "vpo" else: "fpo"))
      let (log, code) = execCmdEx(
        quoteShell(cgc) & " -profile " & profile & " -o " &
        quoteShell(output) & " " & quoteShell(source))
      if code != 0:
        stderr.writeLine(name, " (", stage, "): cgc failed: ", log.strip)
        failed = true
        continue
      let compiled = readFile(output)
      let instructions = instructionCount(compiled)
      var line = name & " (" & stage & "): " & $instructions & " instructions"
      if limit >= 0:
        line.add " / limit " & $limit
        if instructions > limit:
          line.add " OVER LIMIT"
          failed = true
      echo line
  if failed:
    quit(1)

main()
