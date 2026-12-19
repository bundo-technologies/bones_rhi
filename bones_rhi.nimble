version       = "0.1.0"
author        = "Folou"
description   = "Deterministic 2D render hardware interface (RSX, null, Vulkan later)"
license       = "GPL-3.0-or-later"
srcDir        = "src"
requires      "nim >= 2.2.0"
skipDirs      = @["build"]

task test, "Run the headless ABI/behaviour checks":
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src -o:build/tests/foundation tests/t_foundation.nim"

task testui, "UI/text layer checks (Nim port of src/ui.c)":
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src -o:build/tests/t_ui tests/t_ui.nim"

task testgl, "OpenGL core backend checks under Xvfb":
  exec "mkdir -p build/tests"
  exec "xvfb-run -a nim c -r --hints:off --warnings:off --path:src " &
       "--nimcache:build/nimcache-gl -o:build/tests/t_gl tests/t_gl.nim"

task testvk, "Vulkan image tests against the ref raster (skips without a device)":
  exec "mkdir -p build/tests"
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src " &
       "--nimcache:build/nimcache-vk " &
       "-o:build/tests/t_vulkan_images tests/t_vulkan_images.nim"

task testvkfresh, "Vulkan image tests with a clean cache (after editing C)":
  ## Nim's cache does not always notice changes in the C files the test
  ## compiles through {.compile.}, so a run can silently exercise the previous
  ## device.c. Use this after touching src/vk or src/ui.c.
  exec "rm -rf build/nimcache-vk build/tests/t_vulkan_images"
  exec "nimble testvk"

task swaptest, "Run the minimal X11 swapchain demo (skips without DISPLAY)":
  exec "mkdir -p build/tests"
  exec "gcc -std=gnu11 -O2 -Isrc/vk tools/swap_demo.c src/vk/device.c " &
       "-lX11 -lvulkan -lm -o build/tests/swap_demo"
  exec "build/tests/swap_demo"

task windowtestbuild, "Build the X11 window/present test (device + stream + present + ui)":
  exec "mkdir -p build/tests"
  exec "gcc -std=gnu11 -O2 -Wall -Wextra -Isrc/vk -Ibindings -Isrc " &
       "tools/window_test.c src/vk/device.c src/vk/stream.c " &
       "src/vk/present.c src/ui.c -lX11 -lvulkan -lm " &
       "-o build/tests/window_test"

task windowtest, "Run the X11 window/present test (skips without DISPLAY)":
  exec "nimble windowtestbuild"
  exec "build/tests/window_test"

task testabi, "Compile-time ABI checks only":
  exec "nim check --hints:off --warnings:off -d:bonesRhiNull --path:src tests/t_foundation.nim"
