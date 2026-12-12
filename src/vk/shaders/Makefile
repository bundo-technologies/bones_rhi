# Regenerate the embedded SPIR-V arrays in ../device.c.
#
#   sudo xbps-install -S glslang      # glslangValidator is a build-time tool
#   make -C src/vk/shaders embed
#
# The game build itself never needs glslang: it compiles the committed arrays.

GLSLANG ?= glslangValidator
# vulkan1.2 emits SPIR-V 1.5: this RADV build segfaults compiling the
# glslang SPIR-V 1.6 output, and 1.5 is all Vulkan 1.3 devices need.
TARGET  ?= vulkan1.2
SOURCES := quad.vert quad.frag solid.frag
SPV     := $(SOURCES:%=build/%.spv)

.PHONY: all embed clean

all: $(SPV)

build/%.spv: % | build
	$(GLSLANG) -V --target-env $(TARGET) -o $@ $<

build:
	mkdir -p build

embed: all
	python3 embed.py

clean:
	rm -rf build
