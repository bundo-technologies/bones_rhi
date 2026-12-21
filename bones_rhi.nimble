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

task testshader, "Shader abstraction, material library and RSX container checks":
  exec "mkdir -p build/tests"
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src " &
       "-o:build/tests/t_shader tests/t_shader.nim"

task cookshaders, "Regenerate the embedded material SPIR-V (needs glslc)":
  exec "mkdir -p build/tools"
  exec "nim c -r --hints:off --warnings:off --path:src " &
       "-o:build/tools/cook_shaders tools/cook_shaders.nim --materials"

task testgl, "OpenGL core backend checks under Xvfb":
  exec "mkdir -p build/tests"
  exec "xvfb-run -a nim c -r --hints:off --warnings:off --path:src " &
       "--nimcache:build/nimcache-gl -o:build/tests/t_gl tests/t_gl.nim"

task testvk, "Vulkan image tests against the ref raster (skips without a device)":
  exec "mkdir -p build/tests"
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull --path:src " &
       "--nimcache:build/nimcache-vk " &
       "-o:build/tests/t_vulkan_images tests/t_vulkan_images.nim"

task testvkfresh, "Vulkan image tests with a clean cache":
  exec "rm -rf build/nimcache-vk build/tests/t_vulkan_images"
  exec "nimble testvk"

task testvkwindow, "Vulkan X11 present checks (skips without a presentable DISPLAY)":
  exec "mkdir -p build/tests"
  exec "xvfb-run -a nim c -r --hints:off --warnings:off --path:src " &
       "--nimcache:build/nimcache-vkw -o:build/tests/t_vk_window tests/t_vk_window.nim"

task testvkc, "Vulkan core backend checks (buffer, texture, RT, pipeline, draw, readback)":
  exec "mkdir -p build/tests"
  exec "nim c -r --hints:off --warnings:off --path:src " &
       "--nimcache:build/nimcache-vkc -o:build/tests/t_vk_core tests/t_vk_core.nim"

task testabi, "Compile-time ABI checks only":
  exec "nim check --hints:off --warnings:off -d:bonesRhiNull --path:src tests/t_foundation.nim"
