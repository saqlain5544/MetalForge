# Contributing to MetalForge

Thank you for contributing to MetalForge. This project targets zero-dependency, production-grade native macOS Apple Silicon performance with strict safety and zero-warning discipline.

## Prerequisites

- **Hardware / OS**: macOS on Apple Silicon (`arm64`)
- **Zig**: `0.17.0`
- **Xcode Command Line Tools**: `clang`, `libtool`, macOS SDK (`Cocoa`, `Metal`, `MetalKit`, `QuartzCore`, `CoreText`, `CoreGraphics`, `AudioToolbox`)

## Build & Verification Commands

Before opening a pull request, every check below must pass with **0 warnings**:

```bash
# 1. Zig unit tests across all safety/optimization modes
zig build test
zig build test -Doptimize=ReleaseSafe
zig build test -Doptimize=ReleaseFast

# 2. Full end-to-end verification: Zig tests + all 12 C-ABI suites (-Werror) + Showcase & Studio GPU snapshots
zig build verify-all -Doptimize=ReleaseFast

# 3. Core ReleaseFast microbenchmarks
zig build bench -Doptimize=ReleaseFast

# 4. Combined static archive, Makefile C-ABI suites & pkg-config install check
make lib && make test-c
make install PREFIX=/tmp/mf_stage_test && make uninstall PREFIX=/tmp/mf_stage_test && rm -rf /tmp/mf_stage_test
```

## Coding & Architecture Rules

1. **Zero Dependencies**: Do not introduce third-party packages or external C/Rust/Swift libraries.
2. **Zero Per-Frame Heap Allocations**: Any hot-path routine (UI layout/rendering, audio render callback, SVG/canvas tessellation, BVH/XPBD/OKLCH kernels) must operate on caller-provided buffers, fixed arenas, or bounded pools.
3. **NaN / Inf / NULL / Bounds Safety**: Every `export fn` in `src/*.zig`, every ARM64 kernel in `src/arm64_asm.S`, and every ObjC method in `src/mf_*.m` must safely handle `NULL` pointers, zero lengths, out-of-range indices, and `NaN` / `±Inf` floats.
4. **Zero-Warning Policy**:
   - All C test suites and benchmarks must compile cleanly under `clang -Wall -Wextra -Werror`.
   - `make lib` (`libtool -static`) must produce zero duplicate-symbol or linker warnings.
   - `src/arm64_asm.S` functions must follow Mach-O `arm64` AAPCS64 calling conventions (never clobbering `x18`, `x19`–`x28`, or `d8`–`d15`).
5. **C-ABI Header Discipline**:
   - Keep `include/mf_*.h` self-contained, C99/C++ (`extern "C"`) compatible, and mirrored by `src/root.zig` exports.
   - Bump `MF_ABI_VERSION` in `include/mf_version.h` (and its Zig export in `src/memory.zig`) on any binary-breaking struct or signature change.
6. **Tests & Benchmarks**:
   - Add Zig `test` blocks inside the owning `src/*.zig` file and corresponding C-ABI integration tests in `tests/`.
   - Add or update microbenchmarks in `tests/bench_core.c` when optimizing hot kernels.

## Commit Messages

Use concise Conventional Commits (`feat(...)`, `fix(...)`, `perf(...)`, `build(...)`, `docs(...)`, `test(...)`).
