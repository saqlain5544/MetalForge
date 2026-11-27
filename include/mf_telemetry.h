#ifndef MF_TELEMETRY_H
#define MF_TELEMETRY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Zero-Allocation 256-Frame Ring Profiler & Per-Frame Named Phase Spans
 *    Implemented in Zig 0.17 (src/telemetry.zig) with Apple Silicon monotonic clock.
 * ========================================================================= */
#define MF_PROFILER_HISTORY       256
#define MF_PROFILER_MAX_SPANS     16
#define MF_PROFILER_SPAN_NAME_MAX 32

typedef struct {
    char     name[MF_PROFILER_SPAN_NAME_MAX];
    uint64_t start_ns;
    uint64_t end_ns;
    float    duration_ms;
    bool     active;
} MfSpanRecord;

typedef struct {
    float    avg_ms;
    float    min_ms;
    float    max_ms;
    float    p50_ms;
    float    p95_ms;
    float    p99_ms;
    float    fps;
    float    jitter_ms;
    uint32_t sample_count;
    uint64_t total_frames;
    uint64_t dropped_120hz;  /* Frames exceeding 8.333ms */
    uint64_t dropped_60hz;   /* Frames exceeding 16.667ms */
} MfProfilerStats;

typedef struct {
    float        frame_times_ms[MF_PROFILER_HISTORY];
    MfSpanRecord current_spans[MF_PROFILER_MAX_SPANS];
    MfSpanRecord last_spans[MF_PROFILER_MAX_SPANS];
    uint64_t     frame_start_ns;
    uint32_t     head;
    uint32_t     count;
    uint64_t     total_frames;
    uint64_t     dropped_120hz;
    uint64_t     dropped_60hz;
    uint32_t     current_span_count;
    uint32_t     last_span_count;
    bool         in_frame;
} MfFrameProfiler;

uint64_t        mf_time_now_ns(void);
void            mf_profiler_init(MfFrameProfiler *p);
void            mf_profiler_reset(MfFrameProfiler *p);
void            mf_profiler_begin_frame(MfFrameProfiler *p);
float           mf_profiler_end_frame(MfFrameProfiler *p);
void            mf_profiler_record_frame_ms(MfFrameProfiler *p, float ms);
int32_t         mf_profiler_begin_span(MfFrameProfiler *p, const char *name);
float           mf_profiler_end_span(MfFrameProfiler *p, int32_t span_idx);
MfProfilerStats mf_profiler_stats(const MfFrameProfiler *p);
uint32_t        mf_profiler_last_span_count(const MfFrameProfiler *p);
bool            mf_profiler_last_span(const MfFrameProfiler *p, uint32_t idx, MfSpanRecord *out);

/* =========================================================================
 * 2. Lock-Free Atomic Memory-Safety & Budget Telemetry Counters
 *    Pass NULL for `b` to operate on the global default memory budget.
 * ========================================================================= */
typedef struct {
    uint64_t current_bytes;
    uint64_t peak_bytes;
    uint64_t limit_bytes;
    uint64_t live_objects;
    uint64_t peak_objects;
    uint64_t total_allocs;
    uint64_t total_frees;
    uint64_t failed_bounds_checks;
} MfMemBudgetStats;

typedef struct {
    uint64_t current_bytes;
    uint64_t peak_bytes;
    uint64_t limit_bytes;
    uint64_t live_objects;
    uint64_t peak_objects;
    uint64_t total_allocs;
    uint64_t total_frees;
    uint64_t failed_bounds_checks;
} MfMemBudget;

void             mf_mem_budget_init(MfMemBudget *b, uint64_t limit_bytes);
bool             mf_mem_budget_track_alloc(MfMemBudget *b, size_t bytes);
bool             mf_mem_budget_track_free(MfMemBudget *b, size_t bytes);
void             mf_mem_budget_record_bounds_fail(MfMemBudget *b);
MfMemBudgetStats mf_mem_budget_stats(const MfMemBudget *b);

static inline bool mf_mem_budget_has_leaks(const MfMemBudget *b) {
    MfMemBudgetStats st = mf_mem_budget_stats(b);
    return st.live_objects > 0 || st.current_bytes > 0;
}

#ifdef __cplusplus
}
#endif

#endif /* MF_TELEMETRY_H */
