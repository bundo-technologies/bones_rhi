version       = "0.1.0"
author        = "Folou"
description   = "Deterministic 2D render hardware interface (RSX, null, Vulkan later)"
license       = "GPL-3.0-or-later"
srcDir        = "src"
requires      "nim >= 2.2.0"
skipDirs      = @["build"]

task test, "Run the headless ABI/behaviour checks":
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src -o:build/tests/foundation tests/t_foundation.nim"

task testvk, "Vulkan image tests against the ref raster (skips without a device)":
  exec "mkdir -p build/tests"
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src -o:build/tests/t_vulkan_images tests/t_vulkan_images.nim"

task testabi, "Compile-time ABI checks only":
  exec "nim check --hints:off --warnings:off -d:bonesRhiNull --path:src tests/t_foundation.nim"
