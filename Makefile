ZIG        ?= $(shell which zig || echo $(HOME)/.local/zig/zig)
PREFIX     ?= /usr/local
LIBDIR     ?= $(PREFIX)/lib
INCLUDEDIR ?= $(PREFIX)/include/metalforge
PKGCONFIGDIR ?= $(LIBDIR)/pkgconfig
CC          = clang
CFLAGS      = -O3 -arch arm64 -Wall -Wextra -Iinclude
TEST_CFLAGS = -O2 -arch arm64 -Wall -Wextra -Werror -Iinclude
BENCH_FLAGS = -O3 -arch arm64 -Wall -Wextra -Werror -Iinclude
OBJC        = -fobjc-arc
FRAMEWORKS  = -framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore \
              -framework CoreText -framework CoreGraphics -framework AudioToolbox

BUILD_DIR   = build
OBJC_OBJS   = $(BUILD_DIR)/mf_shaders_inc.o $(BUILD_DIR)/mf_audio_mac.o \
              $(BUILD_DIR)/mf_platform.o $(BUILD_DIR)/mf_metal.o $(BUILD_DIR)/mf_css_metal.o \
              $(BUILD_DIR)/mf_dom_metal.o $(BUILD_DIR)/mf_dom_app.o $(BUILD_DIR)/mf_ui.o
ZIG_SRCS    = src/root.zig src/anim.zig src/math.zig src/utf8.zig src/memory.zig \
              src/concurrent.zig src/comptime_kit.zig src/a11y.zig src/layout.zig \
              src/audio.zig src/audio_codec.zig src/simd.zig src/telemetry.zig \
              src/flexbox.zig src/reactive.zig src/text_buffer.zig \
              src/svg.zig src/charts.zig src/style.zig src/canvas.zig \
              src/oklch.zig src/geom_physics.zig \
              src/css.zig src/css_types.zig src/css_grid.zig src/css_text.zig src/css_anim.zig \
              src/css_parser.zig src/dom.zig src/dom_tools.zig \
              src/arm64_asm.S
ZIG_LIB     = zig-out/lib/libmetalforge_zig.a
LIB         = $(BUILD_DIR)/libmetalforge.a
SHOWCASE    = zig-out/bin/MetalForgeShowcase
COMPANION   = zig-out/bin/MetalForgeStudio
DOM_APP     = zig-out/bin/MetalForgeDomApp

TEST_C_BINS = $(BUILD_DIR)/test_math $(BUILD_DIR)/test_anim $(BUILD_DIR)/test_audio \
              $(BUILD_DIR)/test_memory_concurrent $(BUILD_DIR)/test_a11y_layout \
              $(BUILD_DIR)/test_simd_telemetry $(BUILD_DIR)/test_flex_reactive \
              $(BUILD_DIR)/test_text_buffer $(BUILD_DIR)/test_svg_charts_style \
              $(BUILD_DIR)/test_canvas $(BUILD_DIR)/test_oklch \
              $(BUILD_DIR)/test_geom_physics $(BUILD_DIR)/test_css $(BUILD_DIR)/test_dom \
              $(BUILD_DIR)/test_dom_tools \
              $(BUILD_DIR)/test_ui_input $(BUILD_DIR)/test_css_render $(BUILD_DIR)/test_dom_render \
              $(BUILD_DIR)/test_dom_app
BENCH_BIN   = $(BUILD_DIR)/bench_core

.PHONY: all lib showcase companion dom-app test test-c bench install uninstall clean

all: lib showcase companion

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(ZIG_LIB): $(ZIG_SRCS) $(wildcard include/*.h) build.zig
	$(ZIG) build -Doptimize=ReleaseFast

$(BUILD_DIR)/mf_shaders_inc.o: src/mf_shaders_inc.S src/mf_shaders.metal | $(BUILD_DIR)
	$(CC) -arch arm64 -c src/mf_shaders_inc.S -o $@

$(BUILD_DIR)/mf_audio_mac.o: src/mf_audio_mac.c include/mf_audio.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD_DIR)/mf_platform.o: src/mf_platform.m include/mf_a11y.h include/mf_platform.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_metal.o: src/mf_metal.m include/mf_metal.h include/mf_anim.h include/mf_math.h include/mf_utf8.h include/mf_memory.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_css_metal.o: src/mf_css_metal.m include/mf_css_metal.h include/mf_css.h include/mf_metal.h include/mf_math.h include/mf_utf8.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_dom_metal.o: src/mf_dom_metal.m include/mf_dom_metal.h include/mf_dom.h include/mf_css_metal.h include/mf_metal.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_dom_app.o: src/mf_dom_app.m include/mf_dom_app.h include/mf_dom_metal.h include/mf_dom.h include/mf_metal.h include/mf_platform.h include/mf_audio.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

$(BUILD_DIR)/mf_ui.o: src/mf_ui.m include/mf_ui.h include/mf_metal.h include/mf_utf8.h include/mf_audio.h include/mf_canvas.h | $(BUILD_DIR)
	$(CC) $(CFLAGS) $(OBJC) -c $< -o $@

lib: $(LIB)

$(LIB): $(ZIG_LIB) $(OBJC_OBJS)
	libtool -static -o $@ $(ZIG_LIB) $(OBJC_OBJS)

showcase: $(ZIG_LIB)
	$(ZIG) build showcase -Doptimize=ReleaseFast

companion: $(ZIG_LIB)
	$(ZIG) build companion -Doptimize=ReleaseFast

dom-app: $(ZIG_LIB)
	$(ZIG) build dom-app -Doptimize=ReleaseFast

test:
	$(ZIG) build verify -Doptimize=ReleaseFast

$(BUILD_DIR)/test_math: tests/test_math.c include/mf_math.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_anim: tests/test_anim.c include/mf_anim.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_audio: tests/test_audio.c include/mf_audio.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_memory_concurrent: tests/test_memory_concurrent.c include/mf_memory.h include/mf_concurrent.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -lpthread -o $@

$(BUILD_DIR)/test_a11y_layout: tests/test_a11y_layout.c include/mf_a11y.h include/mf_layout.h include/mf_platform.h $(BUILD_DIR)/mf_platform.o $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(BUILD_DIR)/mf_platform.o $(ZIG_LIB) -framework Cocoa -framework QuartzCore -framework AppKit -lm -o $@

$(BUILD_DIR)/test_simd_telemetry: tests/test_simd_telemetry.c include/mf_simd.h include/mf_telemetry.h include/mf_utf8.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_flex_reactive: tests/test_flex_reactive.c include/mf_flexbox.h include/mf_reactive.h include/mf_layout.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_text_buffer: tests/test_text_buffer.c include/mf_text_buffer.h include/mf_utf8.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_svg_charts_style: tests/test_svg_charts_style.c include/mf_svg.h include/mf_charts.h include/mf_style.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_canvas: tests/test_canvas.c include/mf_canvas.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_oklch: tests/test_oklch.c include/mf_oklch.h include/mf_style.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_geom_physics: tests/test_geom_physics.c include/mf_geom.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_css: tests/test_css.c include/mf_css.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_dom: tests/test_dom.c include/mf_dom.h include/mf_css.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_dom_tools: tests/test_dom_tools.c include/mf_dom_tools.h include/mf_dom.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $< $(ZIG_LIB) -lm -o $@

$(BUILD_DIR)/test_ui_input: tests/test_ui_input.m include/mf_ui.h include/mf_metal.h $(OBJC_OBJS) $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $(OBJC) $< $(OBJC_OBJS) $(ZIG_LIB) $(FRAMEWORKS) -lm -o $@

$(BUILD_DIR)/test_css_render: tests/test_css_render.m include/mf_css_metal.h include/mf_css.h include/mf_metal.h $(OBJC_OBJS) $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $(OBJC) $< $(OBJC_OBJS) $(ZIG_LIB) $(FRAMEWORKS) -lm -o $@

$(BUILD_DIR)/test_dom_render: tests/test_dom_render.m include/mf_dom_metal.h include/mf_dom.h include/mf_css_metal.h include/mf_metal.h $(OBJC_OBJS) $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $(OBJC) $< $(OBJC_OBJS) $(ZIG_LIB) $(FRAMEWORKS) -lm -o $@

$(BUILD_DIR)/test_dom_app: tests/test_dom_app.m include/mf_dom_app.h include/mf_dom_metal.h include/mf_dom.h $(OBJC_OBJS) $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(TEST_CFLAGS) $(OBJC) $< $(OBJC_OBJS) $(ZIG_LIB) $(FRAMEWORKS) -lm -o $@

test-c: $(TEST_C_BINS)
	@for bin in $(TEST_C_BINS); do \
		./$$bin || exit 1; \
	done

$(BENCH_BIN): tests/bench_core.c include/mf_simd.h include/mf_oklch.h include/mf_geom.h include/mf_telemetry.h include/mf_memory.h include/mf_concurrent.h include/mf_utf8.h include/mf_flexbox.h include/mf_reactive.h include/mf_text_buffer.h include/mf_svg.h include/mf_charts.h include/mf_style.h include/mf_audio.h include/mf_canvas.h $(ZIG_LIB) | $(BUILD_DIR)
	$(CC) $(BENCH_FLAGS) $< $(ZIG_LIB) -lm -lpthread -o $@

bench: $(BENCH_BIN)
	./$(BENCH_BIN)

install: $(LIB) metalforge.pc.in
	@mkdir -p "$(DESTDIR)$(LIBDIR)" "$(DESTDIR)$(INCLUDEDIR)" "$(DESTDIR)$(PKGCONFIGDIR)"
	install -m 644 $(LIB) "$(DESTDIR)$(LIBDIR)/libmetalforge.a"
	install -m 644 include/*.h "$(DESTDIR)$(INCLUDEDIR)/"
	sed 's|@PREFIX@|$(PREFIX)|g' metalforge.pc.in > "$(DESTDIR)$(PKGCONFIGDIR)/metalforge.pc"
	@chmod 644 "$(DESTDIR)$(PKGCONFIGDIR)/metalforge.pc"

uninstall:
	rm -f "$(DESTDIR)$(LIBDIR)/libmetalforge.a"
	rm -rf "$(DESTDIR)$(INCLUDEDIR)"
	rm -f "$(DESTDIR)$(PKGCONFIGDIR)/metalforge.pc"

clean:
	rm -rf $(BUILD_DIR) zig-out .zig-cache
