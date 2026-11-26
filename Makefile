ZIG        ?= $(shell which zig || echo $(HOME)/.local/zig/zig)
CC          = clang
CFLAGS      = -O3 -arch arm64 -Wall -Wextra -Iinclude
OBJC        = -fobjc-arc
FRAMEWORKS  = -framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore \
              -framework CoreText -framework CoreGraphics -framework AudioToolbox

BUILD_DIR   = build
OBJC_OBJS   = $(BUILD_DIR)/mf_shaders_inc.o $(BUILD_DIR)/mf_audio_mac.o \
              $(BUILD_DIR)/mf_platform.o $(BUILD_DIR)/mf_metal.o $(BUILD_DIR)/mf_ui.o
ZIG_LIB     = zig-out/lib/libmetalforge_zig.a
LIB         = $(BUILD_DIR)/libmetalforge.a
SHOWCASE    = zig-out/bin/MetalForgeShowcase
COMPANION   = zig-out/bin/MetalForgeStudio

.PHONY: all lib showcase companion test clean

all: lib showcase companion

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(ZIG_LIB): src/root.zig src/anim.zig src/math.zig src/utf8.zig src/memory.zig src/concurrent.zig src/comptime_kit.zig src/a11y.zig src/layout.zig src/audio.zig build.zig
	$(ZIG) build -Doptimize=ReleaseFast

$(BUILD_DIR)/mf_shaders_inc.o: src/mf_shaders_inc.S src/mf_shaders.metal | $(BUILD_DIR)
	$(CC) -arch arm64 -c src/mf_shaders_inc.S -o $@

$(BUILD_DIR)/mf_audio_mac.o: src/mf_audio_mac.c include/mf_audio.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/mf_platform.o: src/mf_platform.m include/mf_a11y.h include/mf_platform.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_metal.o: src/mf_metal.m include/mf_metal.h include/mf_anim.h include/mf_math.h include/mf_utf8.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_ui.o: src/mf_ui.m include/mf_ui.h include/mf_metal.h include/mf_utf8.h include/mf_audio.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

lib: $(LIB)

$(LIB): $(ZIG_LIB) $(OBJC_OBJS)
	libtool -static -o $@ $(ZIG_LIB) $(OBJC_OBJS)

showcase: $(ZIG_LIB)
	$(ZIG) build showcase -Doptimize=ReleaseFast

companion: $(ZIG_LIB)
	$(ZIG) build companion -Doptimize=ReleaseFast

test:
	$(ZIG) build verify -Doptimize=ReleaseFast

clean:
	rm -rf $(BUILD_DIR) zig-out .zig-cache
