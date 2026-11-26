# Security & Memory Safety Policy

## Memory-Safety Guarantees

MetalForge is engineered for deterministic, crash-free desktop applications on macOS Apple Silicon:

- **Zero Per-Frame Heap Allocations**: Core frame pipelines (Metal batching, Flexbox layout, 2D BVH, XPBD physics, SVG tessellation, LTTB/FFT charts, OKLCH color math, and Real-Time Audio DSP) operate on fixed-capacity or ping-pong arena storage with bounded memory footprints.
- **Generational Handles & Guard Canaries**: `MfSlabPool`, `MfSmallBlockPool`, `MfSignalStore`, and `MfSampleBank` reject stale handles, double frees, and out-of-bounds indices deterministically. In `Debug` and `ReleaseSafe` builds, freed memory is poisoned (`0xDE`) and head/tail guard canaries detect buffer overruns via `mf_slab_pool_verify()` and `mf_sballoc_verify()`.
- **NaN / Inf / NULL Hardening**: Every exported C-ABI function and ARM64 assembly kernel guards against `NULL` pointers, zero counts, non-finite floats (`NaN` / `±Inf`), and malformed UTF-8 / SVG / WAV inputs without undefined behavior or process aborts.
- **Automatic Scope Unwinding & Fault Telemetry**: Unbalanced clip, scroll, overlay, modal, and style scopes are unwound automatically at end-of-frame, with lock-free atomic counters and optional user fault hooks in `MfSafetyStats`.
- **ABI Contract Verification**: Consumers should verify `mf_abi_is_compatible()` (`include/mf_version.h`) at startup to guard against mismatched headers and static libraries.
- **Strict Compiler Enforcement**: All C-ABI test suites and benchmarks compile with `-Wall -Wextra -Werror` and are validated across Zig `Debug`, `ReleaseSafe`, and `ReleaseFast` build modes.

## Supported Versions

| Version | Supported |
| --- | --- |
| `5.0.x` | Yes |
| `< 5.0` | No — upgrade to `5.0.0` |

## Reporting a Vulnerability

If you discover a memory-safety defect, crash, undefined behavior, audio/GPU race condition, or parser vulnerability (e.g., in SVG, WAV, or UTF-8 decoding):

1. **Do not** open a public issue with exploit details before coordination.
2. Report privately to the maintainers via GitHub Security Advisories (**Security → Advisories → Report a vulnerability**) with:
   - Affected subsystem and commit/version (`mf_version_string()`).
   - Minimal C, Objective-C, or Zig reproducer and build mode (`Debug` / `ReleaseSafe` / `ReleaseFast`).
   - Observed crash log, sanitizer/canary output, or unexpected state.
3. We aim to acknowledge reports within **48 hours** and deliver a fix with a regression test covering all affected inputs.
