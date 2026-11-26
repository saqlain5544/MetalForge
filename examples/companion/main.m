#import <Cocoa/Cocoa.h>
#import "metalforge.h"
#include "studio_helpers.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* =========================================================================
 * MetalForge Studio — Comprehensive Native macOS Companion App
 * Exercises every Zig core module, Metal SDF material, CoreAudio DSP preset,
 * UTF-8/BiDi engine, Accessibility tree, Layout engine, and UI Kit widget.
 * ========================================================================= */

static const uint32_t kAccentPalette[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };
static const char *kAccentLabels[4]     = { "Ocean Sky", "Emerald", "Violet", "Amber" };

static const char *kEaseNames[12] = {
    "Linear", "Smoothstep", "Smootherstep",
    "InQuad", "OutQuad", "InOutQuad",
    "InCubic", "OutCubic", "InOutCubic",
    "OutExpo", "OutBack", "OutElastic"
};

static const char *kMaterialNames[10] = {
    "0 · Flat", "1 · Gradient V", "2 · Gradient H", "3 · Bevel Key", "4 · Aluminum",
    "5 · Frosted Glass", "6 · Halo Pulse", "7 · Soft Shadow", "8 · Radial Ring", "9 · Shimmer"
};

static const char *kSfxNames[9] = {
    "Tactile", "Clicky", "Linear",
    "UI Tick", "Toggle On", "Toggle Off",
    "Error Thud", "Success", "Swoosh"
};

/* Background JobPool benchmark context */
typedef struct {
    _Atomic uint64_t *counter;
    uint32_t iterations;
} BenchJobCtx;

static void bench_worker_job(void *raw) {
    BenchJobCtx *ctx = (BenchJobCtx *)raw;
    uint64_t acc = 0;
    for (uint32_t i = 0; i < ctx->iterations; i++) {
        acc += (uint64_t)((i * 2654435761u) ^ (i >> 3));
    }
    atomic_fetch_add_explicit(ctx->counter, (acc & 1u) + 1u, memory_order_relaxed);
}

static double now_monotonic_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

@interface StudioApp : NSObject <NSApplicationDelegate, MFMetalSceneDelegate>
@property (strong, nonatomic) NSWindow *window;
@property (strong, nonatomic) MFMetalView *view;
@property (strong, nonatomic) MFMetalContext *gfx;
@property (strong, nonatomic) MFUICtx *ui;
@end

@implementation StudioApp {
    /* Global Chrome */
    int   _tab;
    BOOL  _dark;
    int   _accentIdx;
    BOOL  _drawerOpen;
    BOOL  _modalOpen;
    BOOL  _soundEnabled;
    BOOL  _force120Hz;

    /* Tab 0: Motion & Physics */
    float          _springOmega;
    float          _springZeta;
    MfSpring1D     _spring1D;
    float          _spring1DTarget;
    MfSpring2D     _spring2D;
    float          _spring2DTx;
    float          _spring2DTy;
    float          _batchX[4];
    float          _batchV[4];
    float          _batchTargets[4];
    int            _easeIdx;
    MfTimeline     _timeline;
    uint32_t       _loopTweenId;
    uint32_t       _staggerIds[6];
    MfScrollPhysics _scrollPhys;
    MfShake        _motionShake;
    MfRipplePool   _ripples;
    MfParticlePool _particles;

    /* Tab 1: GPU Materials & Shaders */
    float          _matRadius;
    float          _matRingProg;
    float          _matElev;
    float          _flowSpeed;
    float          _lineThick;
    MfParticlePool _gpuParticles;
    MfRingBuf      _frameRing;
    float          _frameHistory[32];
    int            _frameHistCount;

    /* Tab 2: UTF-8, RTL & Layout */
    int              _utf8PresetIdx;
    MfTextInputState _utf8Input;
    size_t           _utf8CaretByte;
    float            _utf8MaxClusters;
    int              _layoutMode;
    float            _layoutGap;
    float            _layoutGridCols;
    StudioUndoStack  _undoStack;

    /* Tab 3: Math, Memory & Concurrency */
    MfKalman1D         _kalman;
    float              _kalmanRaw[32];
    float              _kalmanEst[32];
    bool               _kalmanOutlier[32];
    int                _kalmanCount;
    uint32_t           _mathRng;
    MfBetaBinomial     _beta;
    float              _wlsX[10];
    float              _wlsY[10];
    float              _wlsW[10];
    MfLinearFit        _wlsFit;
    MfFrameArena       _frameArena;
    StudioFixedPool    _fixedPool;
    StudioPoolHandle   _lastFreedHandle;
    bool               _hasFreedHandle;
    char               _poolStatus[96];
    MfEventRing       *_eventRing;
    MfJobPool         *_jobPool;
    StudioTripleBuffer _tripleBuf;
    float              _benchBars[5];
    float              _benchSpscMops;
    uint64_t           _benchJobsDone;
    float              _benchJobMs;

    /* Tab 4: Audio, Platform & UI Kit */
    float _audioPan;
    float _audioPitch;
    float _audioGain;
    int   _lastSfx;
    float _audioWave[48];
    char  _clipboardPreview[96];
    char  _ioStatus[96];
    BOOL  _kitToggle;
    BOOL  _kitAccordion;
    float _kitProgress;
    float _kitSpark[14];
    float _kitBars[5];
}

/* =========================================================================
 * Deterministic PRNG helper for Math tab & Demos
 * ========================================================================= */
- (float)nextRand01 {
    _mathRng = _mathRng * 1664525u + 1013904223u;
    return (float)((_mathRng >> 8) & 0xFFFFFFu) / (float)0x1000000u;
}

- (void)resampleWls {
    for (int i = 0; i < 10; i++) {
        _wlsX[i] = (float)i + 1.0f;
        float noise = ([self nextRand01] - 0.5f) * 3.4f;
        _wlsY[i] = 4.0f + 1.85f * _wlsX[i] + noise;
        _wlsW[i] = 0.6f + 0.4f * ((float)i / 9.0f);
    }
    _wlsFit = mf_wls_fit(_wlsX, _wlsY, _wlsW, 10);
}

- (void)stepKalmanSampleWithOutlier:(BOOL)forceOutlier {
    float trueVal = 50.0f + 8.0f * sinf((float)_kalmanCount * 0.35f);
    float z = forceOutlier
        ? (trueVal + 42.0f)
        : (trueVal + ([self nextRand01] - 0.5f) * 7.0f);
    bool accepted = mf_kalman_update(&_kalman, z);
    if (_kalmanCount < 32) {
        _kalmanRaw[_kalmanCount] = z;
        _kalmanEst[_kalmanCount] = _kalman.mean;
        _kalmanOutlier[_kalmanCount] = !accepted;
        _kalmanCount++;
    } else {
        memmove(&_kalmanRaw[0], &_kalmanRaw[1], sizeof(float) * 31);
        memmove(&_kalmanEst[0], &_kalmanEst[1], sizeof(float) * 31);
        memmove(&_kalmanOutlier[0], &_kalmanOutlier[1], sizeof(bool) * 31);
        _kalmanRaw[31] = z;
        _kalmanEst[31] = _kalman.mean;
        _kalmanOutlier[31] = !accepted;
    }
}

- (void)synthesizeWaveForPreset:(MfSfxPreset)preset {
    _lastSfx = (int)preset;
    mf_audio_reset_voices();
    mf_audio_play(preset, _audioPitch, _audioPan);
    float bufL[1024], bufR[1024];
    mf_audio_render_offline(bufL, bufR, 1024);
    for (int i = 0; i < 48; i++) {
        int idx = (i * 1024) / 48;
        float s = 0.5f * (bufL[idx] + bufR[idx]);
        _audioWave[i] = 50.0f + fmaxf(-1.0f, fminf(1.0f, s * 2.2f)) * 45.0f;
    }
}

- (void)runConcurrencyBenchmark {
    /* 1. SPSC Ring push/pop burst */
    const int N = 16384;
    double t0 = now_monotonic_sec();
    for (int i = 0; i < N; i++) {
        MfEvent ev = { .kind = 1, .arg_u32 = (uint32_t)i, .arg_f32 = (float)i * 0.1f, .timestamp_sec = t0 };
        mf_event_ring_push(_eventRing, ev);
        MfEvent out;
        mf_event_ring_pop(_eventRing, &out);
    }
    double t1 = now_monotonic_sec();
    double spscSec = fmax(1e-6, t1 - t0);
    _benchSpscMops = (float)((double)(N * 2) / spscSec / 1e6);

    /* 2. TripleBuffer lock-free handoff */
    double t2 = now_monotonic_sec();
    for (int i = 0; i < 2048; i++) {
        StudioTelemetrySnap s = { .frame_id = (uint64_t)i, .metric_ms = 0.42f, .events_processed = (uint32_t)i };
        studio_tb_publish(&_tripleBuf, s);
        StudioTelemetrySnap out;
        studio_tb_consume(&_tripleBuf, &out);
    }
    double t3 = now_monotonic_sec();
    double tbMops = (double)(2048 * 2) / fmax(1e-6, t3 - t2) / 1e6;

    /* 3. JobPool parallel batch */
    _Atomic uint64_t done = 0;
    BenchJobCtx jobs[32];
    double t4 = now_monotonic_sec();
    for (int i = 0; i < 32; i++) {
        jobs[i].counter = &done;
        jobs[i].iterations = 4096;
        mf_jobpool_submit(_jobPool, bench_worker_job, &jobs[i]);
    }
    mf_jobpool_wait_idle(_jobPool);
    double t5 = now_monotonic_sec();
    _benchJobsDone += atomic_load(&done);
    _benchJobMs = (float)((t5 - t4) * 1000.0);

    _benchBars[0] = fminf(100.0f, _benchSpscMops * 2.5f);
    _benchBars[1] = fminf(100.0f, (float)tbMops * 2.2f);
    _benchBars[2] = fminf(100.0f, fmaxf(12.0f, 100.0f - _benchJobMs * 8.0f));
    _benchBars[3] = 94.0f; /* FrameArena O(1) bump */
    _benchBars[4] = 98.0f; /* NEON 4-wide SIMD */
}

- (void)applyUtf8Preset:(int)idx {
    static const char *kPresets[4] = {
        "إتقان النصوص المشكّلة · بِسْمِ اللَّهِ",
        "שלום MetalForge · עברית RTL + LTR",
        "日本語テスト · 👨‍👩‍👧‍👦🚀✨ GPU",
        "ID-42: العربية (مُشكَّل) + עברית + 🏁"
    };
    _utf8PresetIdx = (idx >= 0 && idx < 4) ? idx : 0;
    snprintf(_utf8Input.text, sizeof(_utf8Input.text), "%s", kPresets[_utf8PresetIdx]);
    _utf8Input.length = (int)strlen(_utf8Input.text);
    _utf8Input.cursor = _utf8Input.length;
    _utf8CaretByte = (size_t)_utf8Input.length;
}

- (void)startStaggerTimeline {
    for (int i = 0; i < 6; i++) {
        _staggerIds[i] = mf_timeline_start(&_timeline, 0.0f, 1.0f, 0.75f, (float)i * 0.09f, (MfEaseKind)_easeIdx);
    }
}

- (void)initState {
    _tab = 0;
    _dark = NO;
    _accentIdx = 0;
    _drawerOpen = NO;
    _modalOpen = NO;
    _soundEnabled = YES;
    _force120Hz = NO;

    /* Tab 0 */
    _springOmega = 24.0f;
    _springZeta = 0.62f;
    _spring1D = (MfSpring1D){ 0.18f, 0.0f };
    _spring1DTarget = 0.82f;
    _spring2D = (MfSpring2D){ 0.25f, 0.30f, 0.0f, 0.0f };
    _spring2DTx = 0.76f;
    _spring2DTy = 0.68f;
    for (int i = 0; i < 4; i++) {
        _batchX[i] = 0.15f + 0.12f * (float)i;
        _batchV[i] = 0.0f;
        _batchTargets[i] = 0.88f - 0.14f * (float)i;
    }
    _easeIdx = MF_EASE_OUT_BACK;
    mf_timeline_init(&_timeline);
    _loopTweenId = mf_timeline_start_loop(&_timeline, 0.0f, 1.0f, 1.8f, MF_EASE_LINEAR, true);
    [self startStaggerTimeline];
    mf_scroll_init(&_scrollPhys, 0.0f, 400.0f);
    _scrollPhys.pos = 140.0f;
    memset(&_motionShake, 0, sizeof(_motionShake));
    mf_ripples_init(&_ripples);
    mf_particles_init(&_particles, 2026);

    /* Tab 1 */
    _matRadius = 12.0f;
    _matRingProg = 0.78f;
    _matElev = 10.0f;
    _flowSpeed = 36.0f;
    _lineThick = 2.4f;
    mf_particles_init(&_gpuParticles, 4096);
    mf_ring_init(&_frameRing, 32, 0.18f);
    _frameHistCount = 0;
    for (int i = 0; i < 24; i++) {
        float sample = 0.42f + 0.10f * sinf((float)i * 0.45f);
        mf_ring_push(&_frameRing, sample);
        _frameHistory[i] = sample;
        _frameHistCount = i + 1;
    }

    /* Tab 2 */
    memset(&_utf8Input, 0, sizeof(_utf8Input));
    [self applyUtf8Preset:0];
    _utf8MaxClusters = 14.0f;
    _layoutMode = 0;
    _layoutGap = 10.0f;
    _layoutGridCols = 3.0f;
    StudioDocState initDoc = { .score = 100, .hue_idx = 0, .pinned = true, .note = "Initial Canvas" };
    studio_undo_init(&_undoStack, initDoc);
    StudioDocState d2 = { .score = 110, .hue_idx = 1, .pinned = true, .note = "Added SDF Layer" };
    studio_undo_push(&_undoStack, d2);
    StudioDocState d3 = { .score = 120, .hue_idx = 2, .pinned = false, .note = "Tuned Spring" };
    studio_undo_push(&_undoStack, d3);

    /* Tab 3 */
    _mathRng = 0x51A7C0DEu;
    mf_kalman_init(&_kalman, 1.5f, 9.0f, 3.0f);
    _kalmanCount = 0;
    for (int i = 0; i < 20; i++) {
        [self stepKalmanSampleWithOutlier:(i == 9 || i == 16)];
    }
    mf_beta_init(&_beta, 2.0f, 2.0f);
    for (int i = 0; i < 12; i++) mf_beta_observe(&_beta, (i % 4) != 0);
    [self resampleWls];

    mf_frame_arena_init(&_frameArena, 65536);
    mf_frame_arena_alloc(&_frameArena, 12288, 64);
    studio_pool_init(&_fixedPool);
    StudioPoolHandle h0, h1, h2;
    studio_pool_alloc(&_fixedPool, "Mesh", 0x0284C7, &h0);
    studio_pool_alloc(&_fixedPool, "Glyph", 0x10B981, &h1);
    studio_pool_alloc(&_fixedPool, "Audio", 0x8B5CF6, &h2);
    studio_pool_free(&_fixedPool, h1);
    _lastFreedHandle = h1;
    _hasFreedHandle = true;
    snprintf(_poolStatus, sizeof(_poolStatus), "Alive: %u/8 · Stale handle ready (slot %u g%u)",
             _fixedPool.alive_count, h1.index, h1.generation);

    _eventRing = mf_event_ring_create();
    _jobPool = mf_jobpool_create(4);
    studio_tb_init(&_tripleBuf);
    [self runConcurrencyBenchmark];

    /* Tab 4 */
    _audioPan = 0.0f;
    _audioPitch = 1.0f;
    _audioGain = 0.75f;
    [self synthesizeWaveForPreset:MF_SFX_SUCCESS_CHIME];
    snprintf(_clipboardPreview, sizeof(_clipboardPreview), "Ready · Click Copy or Paste");
    snprintf(_ioStatus, sizeof(_ioStatus), "Atomic temp+rename ready");
    _kitToggle = YES;
    _kitAccordion = YES;
    _kitProgress = 0.74f;
    float ks[14] = { 32, 40, 38, 52, 49, 64, 71, 68, 79, 84, 81, 90, 94, 97 };
    memcpy(_kitSpark, ks, sizeof(ks));
    float kb[5] = { 62, 84, 55, 92, 78 };
    memcpy(_kitBars, kb, sizeof(kb));
}

- (void)cleanupResources {
    mf_frame_arena_destroy(&_frameArena);
    if (_eventRing) { mf_event_ring_destroy(_eventRing); _eventRing = NULL; }
    if (_jobPool) { mf_jobpool_destroy(_jobPool); _jobPool = NULL; }
}

/* =========================================================================
 * Tab 0: Motion & Physics
 * ========================================================================= */
- (BOOL)drawMotionTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    BOOL anim = NO;
    MfRect topRow = mf_rect_split_top(&area, 366.0f, 16.0f);
    MfRect botRow = area;
    float halfW[2] = { 1.0f, 1.0f };
    MfRect topCols[2], botCols[2];
    mf_layout_hstack(topRow, halfW, 2, 16.0f, topCols);
    mf_layout_hstack(botRow, halfW, 2, 16.0f, botCols);

    /* Physics ticks */
    float prev1 = _spring1D.x;
    mf_spring_step(&_spring1D, _spring1DTarget, (MfSpringConfig){ _springOmega, _springZeta }, dt);
    if (fabsf(_spring1D.x - prev1) > 0.0005f || fabsf(_spring1D.v) > 0.005f) anim = YES;

    float prev2x = _spring2D.x, prev2y = _spring2D.y;
    mf_spring2d_step(&_spring2D, _spring2DTx, _spring2DTy, (MfSpringConfig){ _springOmega, _springZeta }, dt);
    if (fabsf(_spring2D.x - prev2x) > 0.0005f || fabsf(_spring2D.y - prev2y) > 0.0005f) anim = YES;

    float prevBx = _batchX[0];
    mf_spring_batch_step(_batchX, _batchV, _batchTargets, 4, _springOmega * 0.9f, dt);
    if (fabsf(_batchX[0] - prevBx) > 0.0005f || fabsf(_batchV[0]) > 0.005f) anim = YES;

    if (mf_timeline_tick(&_timeline, dt)) anim = YES;
    if (mf_scroll_step(&_scrollPhys, dt)) anim = YES;
    if (mf_shake_step(&_motionShake, dt)) anim = YES;
    if (mf_ripples_step(&_ripples, dt)) anim = YES;
    if (mf_particles_step(&_particles, dt)) anim = YES;

    /* --- Card 0A: Analytical 1D/2D Springs & 4-Wide NEON Batch --- */
    [_ui card:mf_r4(topCols[0]) title:"Analytical 1D/2D Springs & 4-Wide NEON Batch" elevation:9.0f];
    MfRect c0 = mf_rect_pad(topCols[0], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    MfRect presetRow = mf_rect_split_top(&c0, 28.0f, 8.0f);
    float pW[4] = { 1, 1, 1, 1 };
    MfRect pBtns[4];
    mf_layout_hstack(presetRow, pW, 4, 8.0f, pBtns);
    if ([_ui button:"Underdamped" rect:mf_r4(pBtns[0]) variant:MF_BTN_SECONDARY]) { _springOmega = 24.0f; _springZeta = 0.45f; }
    if ([_ui button:"Critical" rect:mf_r4(pBtns[1]) variant:MF_BTN_SECONDARY]) { _springOmega = 28.0f; _springZeta = 1.00f; }
    if ([_ui button:"Overdamped" rect:mf_r4(pBtns[2]) variant:MF_BTN_SECONDARY]) { _springOmega = 20.0f; _springZeta = 1.45f; }
    if ([_ui button:"Bounce All" rect:mf_r4(pBtns[3]) variant:MF_BTN_PRIMARY]) {
        _spring1DTarget = (_spring1DTarget > 0.5f) ? 0.14f : 0.86f;
        _spring2DTx = (_spring2DTx > 0.5f) ? 0.22f : 0.78f;
        _spring2DTy = (_spring2DTy > 0.5f) ? 0.28f : 0.74f;
        for (int i = 0; i < 4; i++) _batchTargets[i] = 1.0f - _batchTargets[i];
        anim = YES;
    }

    MfRect slRow = mf_rect_split_top(&c0, 38.0f, 8.0f);
    MfRect slCols[2];
    mf_layout_hstack(slRow, halfW, 2, 12.0f, slCols);
    [_ui slider:"Omega (rad/s)" id:"mot_om" rect:mf_r4(slCols[0]) value:&_springOmega min:8.0f max:48.0f format:"%.0f"];
    [_ui slider:"Damping Zeta" id:"mot_zt" rect:mf_r4(slCols[1]) value:&_springZeta min:0.20f max:1.60f format:"%.2f"];

    /* 1D Spring Rail + Bezier tether */
    MfRect railBox = mf_rect_split_top(&c0, 38.0f, 10.0f);
    simd_float4 railR = simd_make_float4(railBox.x, railBox.y + 18.0f, railBox.w, 8.0f);
    [ctx drawRoundedRect:railR fill:_ui.theme.pill border:_ui.theme.border radius:4.0f borderWidth:0.5f clip:mf_no_clip() overlay:NO];
    float s1c = fmaxf(0.0f, fminf(1.0f, _spring1D.x));
    float puckX = railR.x + s1c * (railR.z - 20.0f);
    float tgtX = railR.x + _spring1DTarget * (railR.z - 20.0f) + 10.0f;
    [ctx drawQuadBezierP0:simd_make_float2(puckX + 10.0f, railBox.y + 22.0f)
                       p1:simd_make_float2((puckX + 10.0f + tgtX) * 0.5f, railBox.y - 4.0f)
                       p2:simd_make_float2(tgtX, railBox.y + 22.0f)
                    color:_ui.theme.accent thickness:2.0f segments:16 dashed:6.0f flowSpeed:28.0f overlay:NO];
    [ctx drawRoundedRect:simd_make_float4(tgtX - 3.0f, railBox.y + 14.0f, 6.0f, 16.0f)
                    fill:_ui.theme.warning border:simd_make_float4(0) radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    [ctx drawElevatedCard:simd_make_float4(puckX, railBox.y + 12.0f, 20.0f, 20.0f) fill:_ui.theme.accent
                   border:mf_rgba(0xFFFFFF, 1.0f) radius:10.0f elevation:5.0f dark:_dark clip:mf_no_clip() overlay:NO];

    /* Bottom split: 2D Spring Arena (left) + 4-Wide NEON Batch (right) */
    MfRect subCols[2];
    mf_layout_hstack(c0, halfW, 2, 12.0f, subCols);

    /* 2D Arena */
    MfRect arenaR = subCols[0];
    MfRect arenaBtn = mf_rect_split_bottom(&arenaR, 26.0f, 6.0f);
    [ctx drawRoundedRect:mf_r4(arenaR) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"2D SIMD Spring" x:(arenaR.x + 8.0f) y:(arenaR.y + 12.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    float ox = arenaR.x + 16.0f + fmaxf(0.0f, fminf(1.0f, _spring2D.x)) * (arenaR.w - 32.0f);
    float oy = arenaR.y + 24.0f + fmaxf(0.0f, fminf(1.0f, _spring2D.y)) * (arenaR.h - 38.0f);
    float tx2 = arenaR.x + 16.0f + _spring2DTx * (arenaR.w - 32.0f);
    float ty2 = arenaR.y + 24.0f + _spring2DTy * (arenaR.h - 38.0f);
    [ctx drawLineFrom:simd_make_float2(ox, oy) to:simd_make_float2(tx2, ty2)
                color:_ui.theme.accent thickness:1.6f dashed:5.0f flowSpeed:24.0f overlay:NO];
    [ctx drawRoundedRect:simd_make_float4(tx2 - 5.0f, ty2 - 5.0f, 10.0f, 10.0f)
                    fill:simd_make_float4(0) border:_ui.theme.warning radius:5.0f borderWidth:1.6f clip:mf_no_clip() overlay:NO];
    [ctx drawElevatedCard:simd_make_float4(ox - 9.0f, oy - 9.0f, 18.0f, 18.0f) fill:_ui.theme.success
                   border:mf_rgba(0xFFFFFF, 1.0f) radius:9.0f elevation:5.0f dark:_dark clip:mf_no_clip() overlay:NO];
    if ([_ui button:"Retarget 2D" rect:mf_r4(arenaBtn) variant:MF_BTN_SECONDARY]) {
        _spring2DTx = 0.15f + [self nextRand01] * 0.70f;
        _spring2DTy = 0.15f + [self nextRand01] * 0.70f;
        anim = YES;
    }

    /* 4-Wide NEON Batch */
    MfRect neonR = subCols[1];
    MfRect neonBtn = mf_rect_split_bottom(&neonR, 26.0f, 6.0f);
    [ctx drawRoundedRect:mf_r4(neonR) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"NEON 4-Wide Batch" x:(neonR.x + 8.0f) y:(neonR.y + 12.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    const uint32_t laneCols[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };
    for (int i = 0; i < 4; i++) {
        float by = neonR.y + 26.0f + (float)i * 25.0f;
        float bx = neonR.x + 10.0f, bw = neonR.w - 20.0f;
        [ctx drawRoundedRect:simd_make_float4(bx, by, bw, 12.0f) fill:_ui.theme.surface border:_ui.theme.border
                      radius:6.0f borderWidth:0.5f clip:mf_no_clip() overlay:NO];
        float v = fmaxf(0.06f, fminf(1.0f, _batchX[i]));
        [ctx drawRoundedRect:simd_make_float4(bx, by, bw * v, 12.0f) fill:mf_rgba(laneCols[i], 0.92f)
                      border:simd_make_float4(0) radius:6.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    }
    if ([_ui button:"Flip NEON Batch" rect:mf_r4(neonBtn) variant:MF_BTN_SECONDARY]) {
        for (int i = 0; i < 4; i++) _batchTargets[i] = 1.0f - _batchTargets[i];
        anim = YES;
    }

    /* --- Card 0B: 12 Comptime LUT Easings, Splines & 64-Slot Timeline --- */
    [_ui card:mf_r4(topCols[1]) title:"12 Comptime LUT Easings, Splines & 64-Slot Timeline" elevation:9.0f];
    MfRect c1 = mf_rect_pad(topCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    MfRect easeBar = mf_rect_split_top(&c1, 28.0f, 10.0f);
    MfRect replayBtn = mf_rect_split_right(&easeBar, 122.0f, 8.0f);
    NSMutableArray<NSString *> *easeItems = [NSMutableArray arrayWithCapacity:12];
    for (int i = 0; i < 12; i++) [easeItems addObject:[NSString stringWithUTF8String:kEaseNames[i]]];
    char easeLbl[48];
    snprintf(easeLbl, sizeof(easeLbl), "LUT #%d · %s", _easeIdx, kEaseNames[_easeIdx]);
    if ([_ui dropdownButton:easeLbl id:"mot_ease_dd" rect:mf_r4(easeBar) items:easeItems selectedIndex:&_easeIdx inView:ctx.view]) {
        [self startStaggerTimeline];
        anim = YES;
    }
    if ([_ui button:"Replay Timeline" rect:mf_r4(replayBtn) variant:MF_BTN_PRIMARY]) {
        [self startStaggerTimeline];
        anim = YES;
    }

    /* 3 Curve Plots: Comptime LUT, Cubic Bezier, Catmull-Rom */
    MfRect plotsRow = mf_rect_split_top(&c1, 134.0f, 12.0f);
    float thirdW[3] = { 1, 1, 1 };
    MfRect plotCols[3];
    mf_layout_hstack(plotsRow, thirdW, 3, 10.0f, plotCols);
    float loopT = mf_timeline_value(&_timeline, _loopTweenId, 0.5f);

    const char *plotTitles[3] = { "Comptime LUT", "Cubic-Bezier", "Catmull-Rom" };
    simd_float4 plotColors[3] = { _ui.theme.accent, _ui.theme.success, _ui.theme.warning };
    for (int p = 0; p < 3; p++) {
        MfRect pr = plotCols[p];
        [ctx drawRoundedRect:mf_r4(pr) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:plotTitles[p] x:(pr.x + 8.0f) y:(pr.y + 12.0f) align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
        float gx = pr.x + 12.0f, gw = pr.w - 24.0f;
        float gy = pr.y + 30.0f, gh = pr.h - 44.0f;
        simd_float2 prevPt = simd_make_float2(0, 0);
        for (int s = 0; s <= 24; s++) {
            float t = (float)s / 24.0f;
            float yv = 0.0f;
            if (p == 0) yv = mf_ease_fast(_easeIdx, t);
            else if (p == 1) yv = mf_cubic_bezier(0.22f, 1.0f, 0.36f, 1.0f, t);
            else yv = mf_catmull_rom(0.0f, 0.15f, 0.92f, 0.45f, t);
            float yc = fmaxf(-0.18f, fminf(1.18f, yv));
            simd_float2 pt = simd_make_float2(gx + t * gw, gy + gh * (1.0f - yc));
            if (s > 0) {
                [ctx drawLineFrom:prevPt to:pt color:plotColors[p] thickness:2.0f dashed:0.0f flowSpeed:0.0f overlay:NO];
            }
            prevPt = pt;
        }
        float curY = (p == 0) ? mf_ease_fast(_easeIdx, loopT)
                   : (p == 1) ? mf_cubic_bezier(0.22f, 1.0f, 0.36f, 1.0f, loopT)
                              : mf_catmull_rom(0.0f, 0.15f, 0.92f, 0.45f, loopT);
        curY = fmaxf(-0.18f, fminf(1.18f, curY));
        float bx = gx + loopT * gw;
        float by = gy + gh * (1.0f - curY);
        [ctx drawRoundedRect:simd_make_float4(bx - 4.5f, by - 4.5f, 9.0f, 9.0f)
                        fill:plotColors[p] border:mf_rgba(0xFFFFFF, 1.0f) radius:4.5f borderWidth:1.5f clip:mf_no_clip() overlay:NO];
    }

    /* Staggered 64-Slot Timeline Bars */
    int activeTweens = 0;
    for (int i = 0; i < MF_MAX_TWEENS; i++) if (_timeline.slots[i].active) activeTweens++;
    char tlHdr[64];
    snprintf(tlHdr, sizeof(tlHdr), "64-Slot Keyframe Timeline · Active: %d/64 · Staggered", activeTweens);
    [ctx drawText:tlHdr x:c1.x y:(c1.y + 8.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    for (int i = 0; i < 6; i++) {
        float y = c1.y + 22.0f + (float)i * 17.5f;
        float tv = mf_timeline_value(&_timeline, _staggerIds[i], mf_stagger_progress(loopT, i, 6, 0.45f));
        float clamped = fmaxf(0.0f, fminf(1.0f, tv));
        char lb[16];
        snprintf(lb, sizeof(lb), "K%d", i + 1);
        [ctx drawText:lb x:c1.x y:(y + 5.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.0f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
        [_ui progressBar:simd_make_float4(c1.x + 26.0f, y, c1.w - 26.0f, 10.0f)
                progress:clamped shimmer:(i == 0) color:_ui.theme.accent];
    }

    /* --- Card 0C: Momentum + Rubber-Band Scroll & Trauma Shake --- */
    simd_float4 shakeCard = simd_make_float4(botCols[0].x + _motionShake.offset_x,
                                             botCols[0].y + _motionShake.offset_y,
                                             botCols[0].w, botCols[0].h);
    [_ui card:shakeCard title:"Momentum + Rubber-Band Scroll & Trauma Shake" elevation:9.0f];
    MfRect c2 = mf_rect_pad((MfRect){ shakeCard.x, shakeCard.y, shakeCard.z, shakeCard.w },
                            (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    /* Scroll viewport */
    MfRect scrView = mf_rect_split_top(&c2, 92.0f, 10.0f);
    [ctx drawRoundedRect:mf_r4(scrView) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    float overscroll = 0.0f;
    if (_scrollPhys.pos < _scrollPhys.min_pos) overscroll = _scrollPhys.pos - _scrollPhys.min_pos;
    else if (_scrollPhys.pos > _scrollPhys.max_pos) overscroll = _scrollPhys.pos - _scrollPhys.max_pos;
    float rb = mf_rubber_band(overscroll, scrView.w, 0.55f);
    float dispPos = fmaxf(_scrollPhys.min_pos, fminf(_scrollPhys.max_pos, _scrollPhys.pos)) + rb;

    for (int i = 0; i < 8; i++) {
        float bx = scrView.x + 12.0f + (float)i * 102.0f - dispPos;
        simd_float4 br = simd_make_float4(bx, scrView.y + 14.0f, 88.0f, 64.0f);
        [ctx drawRoundedRect:br fill:_ui.theme.surface border:_ui.theme.accent radius:7.0f borderWidth:1.0f
                        clip:mf_r4(scrView) overlay:NO];
        char itLbl[16];
        snprintf(itLbl, sizeof(itLbl), "Tile %d", i + 1);
        [ctx drawText:itLbl x:(bx + 44.0f) y:(scrView.y + 46.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_SANS size:11.5f bold:YES color:_ui.theme.text_primary alpha:1.0f
                 clip:mf_r4(scrView) overlay:NO];
    }

    MfRect scrBtns = mf_rect_split_top(&c2, 28.0f, 10.0f);
    MfRect s3[3];
    mf_layout_hstack(scrBtns, thirdW, 3, 8.0f, s3);
    if ([_ui button:"◀ Flick Left" rect:mf_r4(s3[0]) variant:MF_BTN_SECONDARY]) {
        mf_scroll_impulse(&_scrollPhys, 0.0f, -680.0f); anim = YES;
    }
    if ([_ui button:"Flick Right ▶" rect:mf_r4(s3[1]) variant:MF_BTN_SECONDARY]) {
        mf_scroll_impulse(&_scrollPhys, 0.0f, 680.0f); anim = YES;
    }
    if ([_ui button:"Overscroll" rect:mf_r4(s3[2]) variant:MF_BTN_PILL]) {
        mf_scroll_impulse(&_scrollPhys, 90.0f, 420.0f); anim = YES;
    }

    char scrStat[80];
    snprintf(scrStat, sizeof(scrStat), "pos: %.1f · vel: %.1f px/s · rubber-band: %.1f px",
             _scrollPhys.pos, _scrollPhys.vel, rb);
    [ctx drawText:scrStat x:c2.x y:(c2.y + 8.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.5f bold:NO
            color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    /* Trauma Shake section */
    MfRect shArea = { c2.x, c2.y + 28.0f, c2.w, c2.h - 28.0f };
    char shLbl[80];
    snprintf(shLbl, sizeof(shLbl), "Trauma: %.2f · Offset: (%.1f, %.1f)",
             _motionShake.trauma, _motionShake.offset_x, _motionShake.offset_y);
    [ctx drawText:shLbl x:shArea.x y:(shArea.y + 10.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.5f bold:YES
            color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    [_ui progressBar:simd_make_float4(shArea.x, shArea.y + 24.0f, shArea.w, 12.0f)
            progress:fminf(1.0f, _motionShake.trauma) shimmer:NO color:_ui.theme.danger];

    MfRect shBtnRow = { shArea.x, shArea.y + 48.0f, shArea.w, 30.0f };
    MfRect shBtns[2];
    mf_layout_hstack(shBtnRow, halfW, 2, 10.0f, shBtns);
    if ([_ui button:"Trigger Micro-Shake" rect:mf_r4(shBtns[0]) variant:MF_BTN_DANGER]) {
        mf_shake_trigger(&_motionShake, 0.90f, 28.0f, 3.6f);
        if (_soundEnabled) mf_audio_play(MF_SFX_ERROR_THUD, 1.0f, 0.0f);
        anim = YES;
    }
    if ([_ui button:"Gentle Nudge" rect:mf_r4(shBtns[1]) variant:MF_BTN_SECONDARY]) {
        mf_shake_trigger(&_motionShake, 0.40f, 22.0f, 4.5f);
        anim = YES;
    }

    /* --- Card 0D: 16-Slot Ripples & 256-Slot GPU Particles --- */
    [_ui card:mf_r4(botCols[1]) title:"16-Slot Ripples & 256-Slot GPU Particles" elevation:9.0f];
    MfRect c3 = mf_rect_pad(botCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect pBtnRow = mf_rect_split_bottom(&c3, 30.0f, 10.0f);
    MfRect stageR = c3;

    simd_float4 stageBg = _dark ? mf_rgba(0x0B1224, 1.0f) : mf_rgba(0x0F172A, 0.94f);
    [ctx drawRoundedRect:mf_r4(stageR) fill:stageBg border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    int activeRip = 0, activePart = 0;
    for (int i = 0; i < MF_MAX_RIPPLES; i++) if (_ripples.items[i].active) activeRip++;
    for (int i = 0; i < MF_MAX_PARTICLES; i++) if (_particles.items[i].active) activePart++;
    char poolHud[64];
    snprintf(poolHud, sizeof(poolHud), "Ripples: %d/16 · Particles: %d/256", activeRip, activePart);
    [ctx drawText:poolHud x:(stageR.x + 12.0f) y:(stageR.y + 14.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:YES color:mf_rgba(0x94A3B8, 1.0f) alpha:1.0f clip:mf_no_clip() overlay:NO];

    [ctx drawRipplePool:&_ripples overlay:NO];
    [ctx drawParticlePool:&_particles overlay:NO];

    MfRect partBtns[3];
    mf_layout_hstack(pBtnRow, thirdW, 3, 8.0f, partBtns);
    float cx = stageR.x + stageR.w * 0.5f;
    float cy = stageR.y + stageR.h * 0.55f;
    if ([_ui button:"Confetti Burst" rect:mf_r4(partBtns[0]) variant:MF_BTN_PRIMARY]) {
        mf_particles_confetti(&_particles, cx, cy, 56);
        mf_ripples_spawn(&_ripples, cx, cy, 96.0f, 0.65f, 0.12f, 0.72f, 1.0f, 0.9f);
        if (_soundEnabled) mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
        anim = YES;
    }
    if ([_ui button:"Sparkle Burst" rect:mf_r4(partBtns[1]) variant:MF_BTN_SECONDARY]) {
        mf_particles_burst(&_particles, cx, cy, 40, 80.0f, 240.0f, 5.0f, 1.1f, 220.0f, 0.98f, 0.75f, 0.14f);
        anim = YES;
    }
    if ([_ui button:"Spawn Ripple" rect:mf_r4(partBtns[2]) variant:MF_BTN_PILL]) {
        mf_ripples_spawn(&_ripples, cx, cy, 105.0f, 0.75f, _ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.95f);
        anim = YES;
    }

    return anim;
}

/* =========================================================================
 * Tab 1: GPU Materials & Shaders
 * ========================================================================= */
- (BOOL)drawGpuTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    BOOL anim = _force120Hz;
    if (mf_particles_step(&_gpuParticles, dt)) anim = YES;

    /* Record live frame telemetry */
    float ms = ctx.lastFrameMs > 0.01f
        ? ctx.lastFrameMs
        : (0.42f + 0.08f * sinf((float)_frameHistCount * 0.45f) + 0.03f * cosf((float)_frameHistCount * 1.1f));
    mf_ring_push(&_frameRing, ms);
    if (_frameHistCount < 32) {
        _frameHistory[_frameHistCount++] = ms;
    } else {
        memmove(&_frameHistory[0], &_frameHistory[1], sizeof(float) * 31);
        _frameHistory[31] = ms;
    }

    MfRect topCard = mf_rect_split_top(&area, 412.0f, 16.0f);
    MfRect botCols[2];
    float halfW[2] = { 1, 1 };
    mf_layout_hstack(area, halfW, 2, 16.0f, botCols);

    /* --- Top Card: All 10 SDF Material Modes --- */
    [_ui card:mf_r4(topCard) title:"All 10 GPU SDF Material Modes (Analytic AA · Zero Textures)" elevation:9.0f];
    MfRect tc = mf_rect_pad(topCard, (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    MfRect slRow = mf_rect_split_top(&tc, 38.0f, 12.0f);
    float thirdW[3] = { 1, 1, 1 };
    MfRect slCols[3];
    mf_layout_hstack(slRow, thirdW, 3, 14.0f, slCols);
    [_ui slider:"Corner Radius" id:"gpu_rad" rect:mf_r4(slCols[0]) value:&_matRadius min:4.0f max:24.0f format:"%.0f px"];
    float ringPct = _matRingProg * 100.0f;
    if ([_ui slider:"Radial Ring Progress" id:"gpu_ring" rect:mf_r4(slCols[1]) value:&ringPct min:5.0f max:100.0f format:"%.0f%%"]) {
        _matRingProg = ringPct / 100.0f;
    }
    [_ui slider:"Shadow Elevation" id:"gpu_elev" rect:mf_r4(slCols[2]) value:&_matElev min:2.0f max:20.0f format:"%.0f px"];

    /* 2x5 Grid via mf_layout_grid_cell */
    for (int i = 0; i < 10; i++) {
        MfRect cell = mf_layout_grid_cell(tc, 5, i, 142.0f, 12.0f, 12.0f);
        [ctx drawRoundedRect:mf_r4(cell) fill:_ui.theme.pill border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

        MfRect sw = mf_rect_inset((MfRect){ cell.x, cell.y + 8.0f, cell.w, 96.0f }, 12.0f, 4.0f);
        MfRectStyle st = {
            .fill = _ui.theme.accent,
            .secondary = _ui.theme.success,
            .border = _ui.theme.border,
            .radius = _matRadius,
            .border_width = 1.2f,
            .softness = 0.9f,
            .mode = (MfMaterialMode)i,
            .extra = simd_make_float4(0)
        };
        if (i == MF_MAT_FLAT) {
            st.fill = _ui.theme.surface;
            st.border = _ui.theme.accent;
            st.border_width = 2.0f;
        } else if (i == MF_MAT_BEVEL_KEY) {
            st.fill = _dark ? mf_rgba(0x1E293B, 1.0f) : mf_rgba(0xE2E8F0, 1.0f);
            st.secondary = _ui.theme.surface;
        } else if (i == MF_MAT_ALUMINUM) {
            st.fill = _dark ? mf_rgba(0x334155, 1.0f) : mf_rgba(0xCBD5E1, 1.0f);
            st.secondary = mf_rgba(0x94A3B8, 1.0f);
        } else if (i == MF_MAT_GLASS) {
            st.fill = simd_make_float4(_ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.25f);
            st.border = mf_rgba(0xFFFFFF, 0.55f);
        } else if (i == MF_MAT_HALO_PULSE) {
            st.fill = simd_make_float4(_ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.85f);
            st.secondary = _ui.theme.accent;
            st.border = _ui.theme.accent;
            st.extra = simd_make_float4(1.0f, 0.0f, 0.0f, 0.0f);
        } else if (i == MF_MAT_SHADOW) {
            [ctx drawElevatedCard:mf_r4(sw) fill:_ui.theme.surface border:_ui.theme.border
                           radius:_matRadius elevation:_matElev dark:_dark clip:mf_no_clip() overlay:NO];
        } else if (i == MF_MAT_RADIAL_RING) {
            float d = fminf(sw.w, sw.h);
            MfRect ringR = mf_rect_center(sw, d, d);
            [ctx drawRadialRing:mf_r4(ringR) progress:_matRingProg ringWidth:7.5f
                     trackColor:_ui.theme.border fillColor:_ui.theme.accent clip:mf_no_clip() overlay:NO];
        } else if (i == MF_MAT_SHIMMER) {
            st.fill = _ui.theme.accent;
            st.secondary = mf_rgba(0xFFFFFF, 0.55f);
        }

        if (i != MF_MAT_SHADOW && i != MF_MAT_RADIAL_RING) {
            [ctx drawRect:mf_r4(sw) style:st clip:mf_no_clip() overlay:NO];
        }

        [ctx drawText:kMaterialNames[i] x:(cell.x + cell.w * 0.5f) y:(cell.y + cell.h - 18.0f)
                align:MF_ALIGN_CENTER font:MF_FONT_SANS size:11.5f bold:YES
                color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    }

    /* --- Bottom-Left: Antialiased Flowing Lines, Quadratic Bezier Arcs & Luminous Particles --- */
    [_ui card:mf_r4(botCols[0]) title:"Flowing Bezier Arcs, Marched Dashes & Luminous Particles" elevation:9.0f];
    MfRect bl = mf_rect_pad(botCols[0], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect ctrlRow = mf_rect_split_top(&bl, 36.0f, 10.0f);
    MfRect emitBtn = mf_rect_split_right(&ctrlRow, 96.0f, 10.0f);
    MfRect bSl[2];
    mf_layout_hstack(ctrlRow, halfW, 2, 10.0f, bSl);
    [_ui slider:"Dash Flow" id:"gpu_flow" rect:mf_r4(bSl[0]) value:&_flowSpeed min:0.0f max:80.0f format:"%.0f"];
    [_ui slider:"Thickness" id:"gpu_thk" rect:mf_r4(bSl[1]) value:&_lineThick min:1.0f max:4.5f format:"%.1f"];

    simd_float4 vecBg = _dark ? mf_rgba(0x0B1224, 1.0f) : mf_rgba(0x0F172A, 0.94f);
    [ctx drawRoundedRect:mf_r4(bl) fill:vecBg border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    simd_float2 n0 = simd_make_float2(bl.x + 56.0f, bl.y + bl.h * 0.52f);
    simd_float2 n1 = simd_make_float2(bl.x + bl.w * 0.50f, bl.y + 42.0f);
    simd_float2 n2 = simd_make_float2(bl.x + bl.w - 56.0f, bl.y + bl.h * 0.52f);
    simd_float2 n3 = simd_make_float2(bl.x + bl.w * 0.50f, bl.y + bl.h - 36.0f);

    if ([_ui button:"Emit Glow" rect:mf_r4(emitBtn) variant:MF_BTN_PRIMARY]) {
        mf_particles_burst(&_gpuParticles, n1.x, n1.y, 36, 40.0f, 180.0f, 4.5f, 1.0f, 60.0f, 0.22f, 0.74f, 0.97f);
        anim = YES;
    }

    [ctx drawQuadBezierP0:n0 p1:simd_make_float2(bl.x + bl.w * 0.24f, bl.y + 18.0f) p2:n1
                    color:_ui.theme.accent thickness:_lineThick segments:22 dashed:10.0f flowSpeed:_flowSpeed overlay:NO];
    [ctx drawQuadBezierP0:n1 p1:simd_make_float2(bl.x + bl.w * 0.76f, bl.y + 18.0f) p2:n2
                    color:_ui.theme.success thickness:_lineThick segments:22 dashed:10.0f flowSpeed:_flowSpeed overlay:NO];
    [ctx drawQuadBezierP0:n0 p1:simd_make_float2(bl.x + bl.w * 0.28f, bl.y + bl.h - 14.0f) p2:n3
                    color:_ui.theme.warning thickness:_lineThick segments:20 dashed:7.0f flowSpeed:(_flowSpeed * 0.75f) overlay:NO];
    [ctx drawLineFrom:n3 to:n2 color:mf_rgba(0xA78BFA, 0.95f) thickness:_lineThick dashed:0.0f flowSpeed:0.0f overlay:NO];
    [ctx drawParticlePool:&_gpuParticles overlay:NO];

    const char *nodeNames[4] = { "Zig", "SDF", "Metal", "120Hz" };
    simd_float2 nodes[4] = { n0, n1, n2, n3 };
    for (int i = 0; i < 4; i++) {
        [ctx drawElevatedCard:simd_make_float4(nodes[i].x - 28.0f, nodes[i].y - 14.0f, 56.0f, 28.0f)
                         fill:mf_rgba(0x1E293B, 1.0f) border:_ui.theme.accent radius:14.0f elevation:6.0f
                         dark:YES clip:mf_no_clip() overlay:NO];
        [ctx drawText:nodeNames[i] x:nodes[i].x y:nodes[i].y align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:11.0f bold:YES color:mf_rgba(0xF8FAFC, 1.0f) alpha:1.0f clip:mf_no_clip() overlay:NO];
    }

    /* --- Bottom-Right: Live ProMotion Frame & Idle Telemetry --- */
    [_ui card:mf_r4(botCols[1]) title:"ProMotion 120Hz Frame & Idle-Sleep Telemetry" elevation:9.0f];
    MfRect br = mf_rect_pad(botCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect topStats = mf_rect_split_top(&br, 96.0f, 10.0f);

    float fpsNorm = fminf(1.0f, fmaxf(0.1f, ctx.smoothedFps / 120.0f));
    [_ui radialProgress:simd_make_float4(topStats.x, topStats.y + 4.0f, 88.0f, 88.0f)
               progress:fpsNorm label:"ProMotion" color:_ui.theme.success];

    float infoX = topStats.x + 104.0f;
    const char *devName = ctx.device.name ? [ctx.device.name UTF8String] : "Apple GPU";
    char l1[96], l2[96], l3[96];
    snprintf(l1, sizeof(l1), "GPU: %s", devName);
    snprintf(l2, sizeof(l2), "Mean: %.2f ms · σ: %.2f ms · CV: %.1f%%",
             mf_ring_mean(&_frameRing), mf_ring_stddev(&_frameRing), mf_ring_cv(&_frameRing) * 100.0f);
    snprintf(l3, sizeof(l3), "Scale: %.1fx Retina · Idle Sleep: %s",
             ctx.backingScale, _force120Hz ? "Active 120Hz" : "0% GPU when settled");

    [ctx drawTextClipped:l1 x:infoX y:(topStats.y + 16.0f) maxWidth:(topStats.w - 110.0f)
                    font:MF_FONT_SANS size:12.0f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    [ctx drawText:l2 x:infoX y:(topStats.y + 38.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:l3 x:infoX y:(topStats.y + 58.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [_ui toggle:"Keep 120Hz Pulse" id:"gpu_pulse" rect:simd_make_float4(infoX, topStats.y + 72.0f, topStats.w - 108.0f, 24.0f) value:&_force120Hz];

    [_ui sparkline:mf_r4(br) values:_frameHistory count:_frameHistCount color:_ui.theme.accent fillArea:YES];
    return anim;
}

/* =========================================================================
 * Tab 2: Typography, UTF-8/RTL & Layout
 * ========================================================================= */
- (BOOL)drawUtf8LayoutTab:(MFMetalContext *)ctx area:(MfRect)area {
    MfRect topRow = mf_rect_split_top(&area, 444.0f, 16.0f);
    MfRect botCard = area;
    float halfW[2] = { 1, 1 };
    MfRect topCols[2];
    mf_layout_hstack(topRow, halfW, 2, 16.0f, topCols);

    /* --- Top-Left: Multilingual UTF-8 / RTL / BiDi Playground --- */
    [_ui card:mf_r4(topCols[0]) title:"Multilingual UTF-8 / RTL / BiDi Playground" elevation:9.0f];
    MfRect ul = mf_rect_pad(topCols[0], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    NSArray<NSString *> *presetItems = @[
        @"Arabic Harakat · إتقان النصوص المشكّلة",
        @"Hebrew + Latin · שלום MetalForge",
        @"CJK + Emoji ZWJ · 日本語 👨‍👩‍👧‍👦🚀",
        @"Mixed BiDi · العربية + עברית + 🏁"
    ];
    MfRect ddR = mf_rect_split_top(&ul, 30.0f, 10.0f);
    if ([_ui dropdownButton:[presetItems[_utf8PresetIdx] UTF8String] id:"utf8_preset_dd"
                       rect:mf_r4(ddR) items:presetItems selectedIndex:&_utf8PresetIdx inView:ctx.view]) {
        [self applyUtf8Preset:_utf8PresetIdx];
    }

    MfRect inpR = mf_rect_split_top(&ul, 34.0f, 10.0f);
    if ([_ui textInput:"Enter multilingual UTF-8 text..." id:"utf8_edit" rect:mf_r4(inpR) state:&_utf8Input]) {
        if (_utf8CaretByte > (size_t)_utf8Input.length) _utf8CaretByte = (size_t)_utf8Input.length;
    }

    /* Live mf_utf8_analyze */
    size_t blen = strlen(_utf8Input.text);
    MfScriptInfo info = mf_utf8_analyze(_utf8Input.text, blen);
    MfRect badgeRow = mf_rect_split_top(&ul, 26.0f, 8.0f);
    float bx = badgeRow.x;
    if (info.has_arabic)          { [_ui badge:"Arabic" x:bx y:badgeRow.y colorHex:0x10B981]; bx += 68.0f; }
    if (info.has_rtl)             { [_ui badge:"RTL" x:bx y:badgeRow.y colorHex:0x0284C7]; bx += 48.0f; }
    if (info.rtl_dominant)        { [_ui badge:"RTL Dominant" x:bx y:badgeRow.y colorHex:0x8B5CF6]; bx += 102.0f; }
    if (info.has_combining_marks) { [_ui badge:"Harakat/Marks" x:bx y:badgeRow.y colorHex:0xF59E0B]; bx += 108.0f; }
    if (info.has_emoji)           { [_ui badge:"Emoji/ZWJ" x:bx y:badgeRow.y colorHex:0xEC4899]; }

    MfRect statLine = mf_rect_split_top(&ul, 20.0f, 10.0f);
    char scBuf[96];
    snprintf(scBuf, sizeof(scBuf), "Codepoints: %u · Grapheme Clusters: %u · UTF-8 Bytes: %zu",
             info.codepoint_count, info.cluster_count, blen);
    [ctx drawText:scBuf x:statLine.x y:(statLine.y + 8.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    /* Cluster-Safe Caret Navigation */
    MfRect caretRow = mf_rect_split_top(&ul, 28.0f, 8.0f);
    MfRect cPrev = mf_rect_split_left(&caretRow, 118.0f, 8.0f);
    MfRect cNext = mf_rect_split_left(&caretRow, 118.0f, 10.0f);
    if ([_ui button:"◀ Prev Cluster" rect:mf_r4(cPrev) variant:MF_BTN_SECONDARY]) {
        _utf8CaretByte = mf_utf8_prev_cluster(_utf8Input.text, blen, _utf8CaretByte);
    }
    if ([_ui button:"Next Cluster ▶" rect:mf_r4(cNext) variant:MF_BTN_SECONDARY]) {
        _utf8CaretByte = mf_utf8_next_cluster(_utf8Input.text, blen, _utf8CaretByte);
    }
    char caretInfo[64];
    snprintf(caretInfo, sizeof(caretInfo), "Caret byte: %zu / %zu", _utf8CaretByte, blen);
    [ctx drawText:caretInfo x:caretRow.x y:(caretRow.y + 14.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:11.0f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];

    /* Cluster-Safe Ellipsis Truncation */
    MfRect truncSl = mf_rect_split_top(&ul, 36.0f, 8.0f);
    [_ui slider:"Cluster-Safe Truncation Limit" id:"utf8_trunc" rect:mf_r4(truncSl)
          value:&_utf8MaxClusters min:4.0f max:24.0f format:"%.0f clusters"];

    char truncBuf[256];
    mf_utf8_truncate_clusters(_utf8Input.text, (size_t)_utf8MaxClusters, truncBuf, sizeof(truncBuf));
    MfRect truncBox = mf_rect_split_top(&ul, 40.0f, 10.0f);
    [ctx drawRoundedRect:mf_r4(truncBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"Truncated (…):" x:(truncBox.x + 10.0f) y:(truncBox.y + 12.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawTextClipped:truncBuf x:(truncBox.x + 10.0f) y:(truncBox.y + 28.0f) maxWidth:(truncBox.w - 20.0f)
                    font:(info.has_arabic ? MF_FONT_ARABIC : MF_FONT_SANS) size:13.0f bold:NO
                   color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* FSI/PDI BiDi Isolation Preview */
    char isoBuf[320];
    size_t isoBytes = mf_utf8_bidi_isolate(_utf8Input.text, isoBuf, sizeof(isoBuf));
    MfRect isoBox = ul;
    [ctx drawRoundedRect:mf_r4(isoBox) fill:_ui.theme.pill border:_ui.theme.accent radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    char isoHdr[96];
    snprintf(isoHdr, sizeof(isoHdr), "FSI (U+2068) … PDI (U+2069) BiDi Isolated · %zu bytes", isoBytes);
    [ctx drawText:isoHdr x:(isoBox.x + 10.0f) y:(isoBox.y + 14.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];
    char mixedMenu[380];
    snprintf(mixedMenu, sizeof(mixedMenu), "Menu Item: %s  [⌘K]", isoBuf);
    [ctx drawTextClipped:mixedMenu x:(isoBox.x + 10.0f) y:(isoBox.y + 38.0f) maxWidth:(isoBox.w - 20.0f)
                    font:(info.has_arabic ? MF_FONT_ARABIC : MF_FONT_SANS) size:13.5f bold:NO
                   color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* --- Top-Right: Declarative Rect Splits, HStack, VStack & Grid --- */
    [_ui card:mf_r4(topCols[1]) title:"Declarative Zero-Alloc Layout (Splits · HStack · VStack · Grid)" elevation:9.0f];
    MfRect ur = mf_rect_pad(topCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    const char *lModes[4] = { "Rect Splits", "HStack", "VStack", "Grid" };
    MfRect segR = mf_rect_split_top(&ur, 30.0f, 10.0f);
    [_ui segmentedControl:"lay_mode" rect:mf_r4(segR) labels:lModes count:4 selected:&_layoutMode];

    MfRect lSlRow = mf_rect_split_top(&ur, 36.0f, 12.0f);
    MfRect lSl[2];
    mf_layout_hstack(lSlRow, halfW, 2, 12.0f, lSl);
    [_ui slider:"Gap (px)" id:"lay_gap" rect:mf_r4(lSl[0]) value:&_layoutGap min:2.0f max:20.0f format:"%.0f px"];
    [_ui slider:"Grid Columns" id:"lay_cols" rect:mf_r4(lSl[1]) value:&_layoutGridCols min:2.0f max:4.0f format:"%.0f cols"];

    /* Live Layout Canvas */
    [ctx drawRoundedRect:mf_r4(ur) fill:_ui.theme.pill border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect inner = mf_rect_inset(ur, 12.0f, 12.0f);
    const uint32_t boxHex[6] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B, 0xEC4899, 0x06B6D4 };

    if (_layoutMode == 0) {
        MfRect rem = inner;
        MfRect hdr = mf_rect_split_top(&rem, 48.0f, _layoutGap);
        MfRect side = mf_rect_split_left(&rem, 118.0f, _layoutGap);
        MfRect foot = mf_rect_split_bottom(&rem, 44.0f, _layoutGap);
        MfRect parts[4] = { hdr, side, rem, foot };
        const char *pNames[4] = { "split_top (Header)", "Left", "Main Remainder", "split_bottom (Footer)" };
        for (int i = 0; i < 4; i++) {
            simd_float4 col = mf_rgba(boxHex[i], _dark ? 0.28f : 0.16f);
            [ctx drawRoundedRect:mf_r4(parts[i]) fill:col border:mf_rgba(boxHex[i], 0.9f)
                          radius:7.0f borderWidth:1.4f clip:mf_no_clip() overlay:NO];
            char dim[64];
            snprintf(dim, sizeof(dim), "%s · %.0f×%.0f", pNames[i], parts[i].w, parts[i].h);
            [ctx drawText:dim x:(parts[i].x + parts[i].w * 0.5f) y:(parts[i].y + parts[i].h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_r4(parts[i]) overlay:NO];
        }
    } else if (_layoutMode == 1) {
        float wts[4] = { 1.0f, 2.0f, 1.5f, 1.0f };
        MfRect out[4];
        mf_layout_hstack(inner, wts, 4, _layoutGap, out);
        for (int i = 0; i < 4; i++) {
            [ctx drawRoundedRect:mf_r4(out[i]) fill:mf_rgba(boxHex[i], _dark ? 0.28f : 0.16f)
                          border:mf_rgba(boxHex[i], 0.9f) radius:7.0f borderWidth:1.4f clip:mf_no_clip() overlay:NO];
            char dim[48];
            snprintf(dim, sizeof(dim), "w=%.1f\n%.0fpx", wts[i], out[i].w);
            [ctx drawText:dim x:(out[i].x + out[i].w * 0.5f) y:(out[i].y + out[i].h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:11.0f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_no_clip() overlay:NO];
        }
    } else if (_layoutMode == 2) {
        float wts[4] = { 1.0f, 1.8f, 1.2f, 1.0f };
        MfRect out[4];
        mf_layout_vstack(inner, wts, 4, _layoutGap, out);
        for (int i = 0; i < 4; i++) {
            [ctx drawRoundedRect:mf_r4(out[i]) fill:mf_rgba(boxHex[i], _dark ? 0.28f : 0.16f)
                          border:mf_rgba(boxHex[i], 0.9f) radius:7.0f borderWidth:1.4f clip:mf_no_clip() overlay:NO];
            char dim[64];
            snprintf(dim, sizeof(dim), "VStack[%d] weight=%.1f · %.0f×%.0f", i, wts[i], out[i].w, out[i].h);
            [ctx drawText:dim x:(out[i].x + out[i].w * 0.5f) y:(out[i].y + out[i].h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:11.0f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_no_clip() overlay:NO];
        }
    } else {
        int cols = (int)roundf(_layoutGridCols);
        if (cols < 2) cols = 2;
        if (cols > 4) cols = 4;
        float rowH = (inner.h - _layoutGap * 2.0f) / 3.0f;
        int total = cols * 3;
        if (total > 12) total = 12;
        for (int i = 0; i < total; i++) {
            MfRect gc = mf_layout_grid_cell(inner, cols, i, rowH, _layoutGap, _layoutGap);
            uint32_t hx = boxHex[i % 6];
            [ctx drawRoundedRect:mf_r4(gc) fill:mf_rgba(hx, _dark ? 0.28f : 0.16f)
                          border:mf_rgba(hx, 0.9f) radius:7.0f borderWidth:1.4f clip:mf_no_clip() overlay:NO];
            char dim[32];
            snprintf(dim, sizeof(dim), "#%d (%.0f×%.0f)", i + 1, gc.w, gc.h);
            [ctx drawText:dim x:(gc.x + gc.w * 0.5f) y:(gc.y + gc.h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_no_clip() overlay:NO];
        }
    }

    /* --- Bottom Card: Live UndoStack (Undo / Redo) --- */
    [_ui card:mf_r4(botCard) title:"Live Bounded UndoStack (⌘Z Undo · ⇧⌘Z Redo · 16-Slot Ring)" elevation:9.0f];
    MfRect uc = mf_rect_pad(botCard, (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    MfRect uBtnRow = mf_rect_split_top(&uc, 30.0f, 12.0f);
    float uW[6] = { 1, 1, 1, 1, 1, 1 };
    MfRect uBtns[6];
    mf_layout_hstack(uBtnRow, uW, 6, 8.0f, uBtns);

    StudioDocState curDoc = studio_undo_current(&_undoStack);
    if ([_ui button:"+10 Score" rect:mf_r4(uBtns[0]) variant:MF_BTN_PRIMARY]) {
        curDoc.score += 10;
        snprintf(curDoc.note, sizeof(curDoc.note), "Score -> %d", curDoc.score);
        studio_undo_push(&_undoStack, curDoc);
    }
    if ([_ui button:"Cycle Hue" rect:mf_r4(uBtns[1]) variant:MF_BTN_SECONDARY]) {
        curDoc.hue_idx = (curDoc.hue_idx + 1) % 4;
        snprintf(curDoc.note, sizeof(curDoc.note), "Hue -> %s", kAccentLabels[curDoc.hue_idx]);
        studio_undo_push(&_undoStack, curDoc);
    }
    if ([_ui button:"Toggle Pin" rect:mf_r4(uBtns[2]) variant:MF_BTN_SECONDARY]) {
        curDoc.pinned = !curDoc.pinned;
        snprintf(curDoc.note, sizeof(curDoc.note), curDoc.pinned ? "Pinned Layer" : "Unpinned Layer");
        studio_undo_push(&_undoStack, curDoc);
    }
    if ([_ui button:"Checkpoint" rect:mf_r4(uBtns[3]) variant:MF_BTN_PILL]) {
        snprintf(curDoc.note, sizeof(curDoc.note), "Snapshot #%d", _undoStack.count + 1);
        studio_undo_push(&_undoStack, curDoc);
    }
    if ([_ui button:"↶ Undo (⌘Z)" rect:mf_r4(uBtns[4]) variant:MF_BTN_SECONDARY]) {
        if (studio_undo_step_back(&_undoStack)) {
            [_ui pushToast:"Undo applied" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
        }
    }
    if ([_ui button:"↷ Redo (⇧⌘Z)" rect:mf_r4(uBtns[5]) variant:MF_BTN_SECONDARY]) {
        if (studio_undo_step_forward(&_undoStack)) {
            [_ui pushToast:"Redo applied" accentHex:0x10B981 duration:1.8f];
        }
    }

    curDoc = studio_undo_current(&_undoStack);
    MfRect docBox = mf_rect_split_left(&uc, 310.0f, 14.0f);
    [ctx drawRoundedRect:mf_r4(docBox) fill:_ui.theme.pill border:mf_rgba(kAccentPalette[curDoc.hue_idx], 0.85f)
                  radius:10.0f borderWidth:1.5f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"ACTIVE DOCUMENT STATE" x:(docBox.x + 14.0f) y:(docBox.y + 18.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    char docLine1[64], docLine2[64];
    snprintf(docLine1, sizeof(docLine1), "Score: %d  ·  Palette: %s", curDoc.score, kAccentLabels[curDoc.hue_idx]);
    snprintf(docLine2, sizeof(docLine2), "Action: %s", curDoc.note);
    [ctx drawText:docLine1 x:(docBox.x + 14.0f) y:(docBox.y + 46.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_SANS size:13.5f bold:YES color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:docLine2 x:(docBox.x + 14.0f) y:(docBox.y + 72.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:11.5f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [_ui badge:(curDoc.pinned ? "Pinned" : "Unpinned") x:(docBox.x + 14.0f) y:(docBox.y + 94.0f)
      colorHex:(curDoc.pinned ? 0x10B981 : 0x64748B)];

    /* Undo Ring Timeline Visualization */
    [ctx drawRoundedRect:mf_r4(uc) fill:_ui.theme.pill border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    char histHdr[80];
    snprintf(histHdr, sizeof(histHdr), "UndoStack Ring · Cursor: %d / %d · Undo Depth: %d · Redo Depth: %d",
             _undoStack.cursor + 1, _undoStack.count, _undoStack.cursor, _undoStack.count - 1 - _undoStack.cursor);
    [ctx drawText:histHdr x:(uc.x + 14.0f) y:(uc.y + 18.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    MfRect slotsArea = { uc.x + 14.0f, uc.y + 36.0f, uc.w - 28.0f, uc.h - 48.0f };
    for (int i = 0; i < 8; i++) {
        MfRect sc = mf_layout_grid_cell(slotsArea, 8, i, slotsArea.h, 8.0f, 0.0f);
        BOOL used = (i < _undoStack.count);
        BOOL active = (i == _undoStack.cursor);
        BOOL isRedo = (used && i > _undoStack.cursor);
        simd_float4 fill = active ? _ui.theme.accent
                         : (isRedo ? mf_rgba(0xF59E0B, 0.22f)
                                   : (used ? _ui.theme.surface : simd_make_float4(0)));
        simd_float4 bord = active ? _ui.theme.accent : (isRedo ? _ui.theme.warning : _ui.theme.border);
        [ctx drawRoundedRect:mf_r4(sc) fill:fill border:bord radius:8.0f borderWidth:(active ? 2.0f : 1.0f) clip:mf_no_clip() overlay:NO];
        char sn[16];
        snprintf(sn, sizeof(sn), used ? "%d" : "—", used ? _undoStack.items[i].score : 0);
        [ctx drawText:sn x:(sc.x + sc.w * 0.5f) y:(sc.y + sc.h * 0.42f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:12.0f bold:YES
                color:(active ? mf_rgba(0xFFFFFF, 1.0f) : _ui.theme.text_primary) alpha:(used ? 1.0f : 0.4f)
                 clip:mf_no_clip() overlay:NO];
        const char *tag = active ? "NOW" : (isRedo ? "REDO" : (used ? "PAST" : "FREE"));
        [ctx drawText:tag x:(sc.x + sc.w * 0.5f) y:(sc.y + sc.h * 0.72f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:9.0f bold:YES
                color:(active ? mf_rgba(0xE0F2FE, 1.0f) : _ui.theme.text_muted) alpha:0.9f
                 clip:mf_no_clip() overlay:NO];
    }
    return NO;
}

/* =========================================================================
 * Tab 3: Math, Memory & Concurrency
 * ========================================================================= */
- (BOOL)drawMathMemTab:(MFMetalContext *)ctx area:(MfRect)area {
    MfRect topRow = mf_rect_split_top(&area, 366.0f, 16.0f);
    MfRect botRow = area;
    float halfW[2] = { 1, 1 };
    float thirdW[3] = { 1, 1, 1 };
    MfRect topCols[2], botCols[2];
    mf_layout_hstack(topRow, halfW, 2, 16.0f, topCols);
    mf_layout_hstack(botRow, halfW, 2, 16.0f, botCols);

    /* --- Card 3A: Kalman1D Filter with 3σ Outlier Gate --- */
    [_ui card:mf_r4(topCols[0]) title:"Kalman1D Filter with Adaptive 3σ Outlier Gate" elevation:9.0f];
    MfRect kArea = mf_rect_pad(topCols[0], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect kBtnRow = mf_rect_split_top(&kArea, 28.0f, 10.0f);
    MfRect kBtns[3];
    mf_layout_hstack(kBtnRow, thirdW, 3, 8.0f, kBtns);
    if ([_ui button:"Step Sample" rect:mf_r4(kBtns[0]) variant:MF_BTN_PRIMARY]) [self stepKalmanSampleWithOutlier:NO];
    if ([_ui button:"Inject 5σ Outlier" rect:mf_r4(kBtns[1]) variant:MF_BTN_DANGER]) [self stepKalmanSampleWithOutlier:YES];
    if ([_ui button:"Reset Kalman" rect:mf_r4(kBtns[2]) variant:MF_BTN_SECONDARY]) {
        mf_kalman_init(&_kalman, 1.5f, 9.0f, 3.0f);
        _kalmanCount = 0;
        for (int i = 0; i < 8; i++) [self stepKalmanSampleWithOutlier:NO];
    }

    MfRect kFooter = mf_rect_split_bottom(&kArea, 24.0f, 8.0f);
    [ctx drawRoundedRect:mf_r4(kArea) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    if (_kalmanCount >= 2) {
        float minV = 25.0f, maxV = 105.0f;
        float px = kArea.x + 12.0f, pw = kArea.w - 24.0f;
        float py = kArea.y + 16.0f, ph = kArea.h - 28.0f;
        simd_float2 prevEst = simd_make_float2(0, 0);
        for (int i = 0; i < _kalmanCount; i++) {
            float tx = px + ((float)i / (float)(_kalmanCount - 1)) * pw;
            float ry = py + ph * (1.0f - fmaxf(0.0f, fminf(1.0f, (_kalmanRaw[i] - minV) / (maxV - minV))));
            float ey = py + ph * (1.0f - fmaxf(0.0f, fminf(1.0f, (_kalmanEst[i] - minV) / (maxV - minV))));
            simd_float4 dotCol = _kalmanOutlier[i] ? _ui.theme.danger : mf_rgba(0x94A3B8, 0.85f);
            float r = _kalmanOutlier[i] ? 4.5f : 3.0f;
            [ctx drawRoundedRect:simd_make_float4(tx - r, ry - r, r * 2.0f, r * 2.0f)
                            fill:dotCol border:simd_make_float4(0) radius:r borderWidth:0.0f clip:mf_no_clip() overlay:NO];
            simd_float2 ep = simd_make_float2(tx, ey);
            if (i > 0) {
                [ctx drawLineFrom:prevEst to:ep color:_ui.theme.accent thickness:2.4f dashed:0.0f flowSpeed:0.0f overlay:NO];
            }
            prevEst = ep;
        }
    }
    char kStat[96];
    snprintf(kStat, sizeof(kStat), "Mean: %.2f · σ: %.2f · Obs: %u · Outliers Gated: %u",
             _kalman.mean, mf_kalman_stddev(&_kalman), _kalman.observations, _kalman.outliers);
    [ctx drawText:kStat x:kFooter.x y:(kFooter.y + 12.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    /* --- Card 3B: Bayesian BetaBinomial EIG + WLS Regression --- */
    [_ui card:mf_r4(topCols[1]) title:"Bayesian BetaBinomial Posterior/EIG & WLS Regression" elevation:9.0f];
    MfRect bArea = mf_rect_pad(topCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect betaBox = mf_rect_split_top(&bArea, 146.0f, 12.0f);
    MfRect wlsBox = bArea;

    /* Beta-Binomial */
    MfRect betaBtns = mf_rect_split_top(&betaBox, 26.0f, 8.0f);
    MfRect bb[3];
    mf_layout_hstack(betaBtns, thirdW, 3, 8.0f, bb);
    if ([_ui button:"Observe Hit ✓" rect:mf_r4(bb[0]) variant:MF_BTN_PRIMARY]) mf_beta_observe(&_beta, true);
    if ([_ui button:"Observe Miss ✗" rect:mf_r4(bb[1]) variant:MF_BTN_DANGER]) mf_beta_observe(&_beta, false);
    if ([_ui button:"Reset Prior" rect:mf_r4(bb[2]) variant:MF_BTN_SECONDARY]) mf_beta_init(&_beta, 2.0f, 2.0f);

    [ctx drawRoundedRect:mf_r4(betaBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    /* Plot unnormalized Beta PDF */
    float a = _beta.alpha, b = _beta.beta;
    float mode = (a > 1.0f && b > 1.0f) ? (a - 1.0f) / (a + b - 2.0f) : 0.5f;
    float peak = powf(fmaxf(0.01f, mode), a - 1.0f) * powf(fmaxf(0.01f, 1.0f - mode), b - 1.0f);
    if (peak < 1e-6f) peak = 1.0f;
    simd_float2 prevB = simd_make_float2(0, 0);
    for (int i = 0; i <= 32; i++) {
        float x = 0.02f + 0.96f * ((float)i / 32.0f);
        float dens = (powf(x, a - 1.0f) * powf(1.0f - x, b - 1.0f)) / peak;
        float gx = betaBox.x + 12.0f + ((float)i / 32.0f) * (betaBox.w - 24.0f);
        float gy = betaBox.y + betaBox.h - 24.0f - fminf(1.0f, dens) * (betaBox.h - 42.0f);
        simd_float2 pt = simd_make_float2(gx, gy);
        if (i > 0) [ctx drawLineFrom:prevB to:pt color:_ui.theme.success thickness:2.2f dashed:0.0f flowSpeed:0.0f overlay:NO];
        prevB = pt;
    }
    char betaStat[96];
    snprintf(betaStat, sizeof(betaStat), "α=%.0f β=%.0f · Mean=%.3f · 95%%LB=%.3f · EIG=%.4f bits",
             _beta.alpha, _beta.beta, mf_beta_mean(&_beta), mf_beta_lower_bound(&_beta, 1.645f), mf_beta_info_gain_bits(&_beta));
    [ctx drawText:betaStat x:(betaBox.x + 10.0f) y:(betaBox.y + betaBox.h - 11.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    /* WLS Linear Regression */
    MfRect wlsTop = mf_rect_split_top(&wlsBox, 26.0f, 6.0f);
    MfRect wlsBtn = mf_rect_split_right(&wlsTop, 118.0f, 8.0f);
    if ([_ui button:"Resample WLS" rect:mf_r4(wlsBtn) variant:MF_BTN_SECONDARY]) [self resampleWls];
    char wlsHdr[80];
    snprintf(wlsHdr, sizeof(wlsHdr), "y = %.2f + %.2f·x  ·  R² = %.3f",
             _wlsFit.intercept, _wlsFit.slope, _wlsFit.r_squared);
    [ctx drawText:wlsHdr x:wlsTop.x y:(wlsTop.y + 13.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:11.0f bold:YES color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];

    [ctx drawRoundedRect:mf_r4(wlsBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    float wx0 = wlsBox.x + 14.0f, ww = wlsBox.w - 28.0f;
    float wy0 = wlsBox.y + 12.0f, wh = wlsBox.h - 24.0f;
    for (int i = 0; i < 10; i++) {
        float nx = (_wlsX[i] - 1.0f) / 9.0f;
        float ny = fmaxf(0.0f, fminf(1.0f, (_wlsY[i] - 2.0f) / 24.0f));
        float sx = wx0 + nx * ww, sy = wy0 + wh * (1.0f - ny);
        [ctx drawRoundedRect:simd_make_float4(sx - 3.5f, sy - 3.5f, 7.0f, 7.0f)
                        fill:_ui.theme.warning border:simd_make_float4(0) radius:3.5f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    }
    if (_wlsFit.valid) {
        float yL = (_wlsFit.intercept + _wlsFit.slope * 1.0f - 2.0f) / 24.0f;
        float yR = (_wlsFit.intercept + _wlsFit.slope * 10.0f - 2.0f) / 24.0f;
        [ctx drawLineFrom:simd_make_float2(wx0, wy0 + wh * (1.0f - fmaxf(0.0f, fminf(1.0f, yL))))
                       to:simd_make_float2(wx0 + ww, wy0 + wh * (1.0f - fmaxf(0.0f, fminf(1.0f, yR))))
                    color:_ui.theme.accent thickness:2.4f dashed:0.0f flowSpeed:0.0f overlay:NO];
    }

    /* --- Card 3C: FrameArena Ping-Pong & FixedPool Generational Handles --- */
    [_ui card:mf_r4(botCols[0]) title:"FrameArena Ping-Pong & FixedPool Generational Handles" elevation:9.0f];
    MfRect mArea = mf_rect_pad(botCols[0], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    MfRect faBtns = mf_rect_split_top(&mArea, 26.0f, 8.0f);
    MfRect fb[2];
    mf_layout_hstack(faBtns, halfW, 2, 8.0f, fb);
    if ([_ui button:"Alloc 6KB Scratch" rect:mf_r4(fb[0]) variant:MF_BTN_PRIMARY]) {
        mf_frame_arena_alloc(&_frameArena, 6144, 64);
    }
    if ([_ui button:"Swap Ping-Pong" rect:mf_r4(fb[1]) variant:MF_BTN_SECONDARY]) {
        mf_frame_arena_swap(&_frameArena);
    }

    char faInfo[96];
    snprintf(faInfo, sizeof(faInfo), "Active Buf #%u · Peak: %.1f KB / 64 KB · Swaps: %llu",
             _frameArena.active_idx, (float)mf_frame_arena_peak(&_frameArena) / 1024.0f,
             (unsigned long long)_frameArena.total_swaps);
    MfRect faStatR = mf_rect_split_top(&mArea, 18.0f, 6.0f);
    [ctx drawText:faInfo x:faStatR.x y:(faStatR.y + 8.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    MfRect barRow = mf_rect_split_top(&mArea, 36.0f, 12.0f);
    float b0 = (float)_frameArena.offset[0] / (float)_frameArena.capacity_per_frame;
    float b1 = (float)_frameArena.offset[1] / (float)_frameArena.capacity_per_frame;
    [_ui progressBar:simd_make_float4(barRow.x, barRow.y, barRow.w, 13.0f) progress:b0 shimmer:(_frameArena.active_idx == 0) color:_ui.theme.accent];
    [_ui progressBar:simd_make_float4(barRow.x, barRow.y + 19.0f, barRow.w, 13.0f) progress:b1 shimmer:(_frameArena.active_idx == 1) color:_ui.theme.success];

    /* FixedPool 8-slot generational handle grid */
    MfRect pCtrl = mf_rect_split_bottom(&mArea, 26.0f, 8.0f);
    MfRect pStatR = mf_rect_split_bottom(&mArea, 16.0f, 6.0f);
    for (int i = 0; i < STUDIO_POOL_CAP; i++) {
        MfRect sc = mf_layout_grid_cell(mArea, 4, i, (mArea.h - 8.0f) * 0.5f, 8.0f, 8.0f);
        StudioPoolSlot *sl = &_fixedPool.slots[i];
        simd_float4 fill = sl->occupied ? mf_rgba(sl->color_hex, _dark ? 0.30f : 0.16f) : _ui.theme.pill;
        simd_float4 bord = sl->occupied ? mf_rgba(sl->color_hex, 0.9f) : _ui.theme.border;
        [ctx drawRoundedRect:mf_r4(sc) fill:fill border:bord radius:7.0f borderWidth:1.2f clip:mf_no_clip() overlay:NO];
        char l1[24], l2[24];
        snprintf(l1, sizeof(l1), "#%d · g%u", i, sl->generation);
        snprintf(l2, sizeof(l2), "%s", sl->occupied ? sl->label : "FREE");
        [ctx drawText:l1 x:(sc.x + sc.w * 0.5f) y:(sc.y + sc.h * 0.36f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:l2 x:(sc.x + sc.w * 0.5f) y:(sc.y + sc.h * 0.70f) align:MF_ALIGN_CENTER
                 font:MF_FONT_SANS size:10.0f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    }
    [ctx drawText:_poolStatus x:pStatR.x y:(pStatR.y + 8.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    MfRect pb[3];
    mf_layout_hstack(pCtrl, thirdW, 3, 8.0f, pb);
    if ([_ui button:"Spawn Handle" rect:mf_r4(pb[0]) variant:MF_BTN_PRIMARY]) {
        StudioPoolHandle nh;
        static const uint32_t hc[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };
        if (studio_pool_alloc(&_fixedPool, "Node", hc[_fixedPool.total_allocs % 4], &nh)) {
            snprintf(_poolStatus, sizeof(_poolStatus), "Spawned slot %u (g%u) · Alive: %u/8",
                     nh.index, nh.generation, _fixedPool.alive_count);
        } else {
            snprintf(_poolStatus, sizeof(_poolStatus), "Pool full (8/8) — free a slot first");
        }
    }
    if ([_ui button:"Free First" rect:mf_r4(pb[1]) variant:MF_BTN_SECONDARY]) {
        for (uint32_t i = 0; i < STUDIO_POOL_CAP; i++) {
            if (_fixedPool.slots[i].occupied) {
                StudioPoolHandle fh = { i, _fixedPool.slots[i].generation };
                studio_pool_free(&_fixedPool, fh);
                _lastFreedHandle = fh;
                _hasFreedHandle = true;
                snprintf(_poolStatus, sizeof(_poolStatus), "Freed slot %u (gen -> %u)",
                         i, _fixedPool.slots[i].generation);
                break;
            }
        }
    }
    if ([_ui button:"Test Stale ABA" rect:mf_r4(pb[2]) variant:MF_BTN_DANGER]) {
        if (_hasFreedHandle && !studio_pool_free(&_fixedPool, _lastFreedHandle)) {
            snprintf(_poolStatus, sizeof(_poolStatus), "ABA blocked! Stale (%u,g%u) rejected (%u total)",
                     _lastFreedHandle.index, _lastFreedHandle.generation, _fixedPool.aba_rejections);
            [_ui pushToast:"Generational Handle blocked ABA!" accentHex:0x10B981 duration:2.2f];
        }
    }

    /* --- Card 3D: SpscRing / TripleBuffer / JobPool Live Benchmark --- */
    [_ui card:mf_r4(botCols[1]) title:"SpscRing · TripleBuffer · JobPool Live Benchmark" elevation:9.0f];
    MfRect cArea = mf_rect_pad(botCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect bTop = mf_rect_split_top(&cArea, 30.0f, 10.0f);
    MfRect runBtn = mf_rect_split_left(&bTop, 168.0f, 10.0f);
    if ([_ui button:"Run Live Benchmark" rect:mf_r4(runBtn) variant:MF_BTN_PRIMARY]) {
        [self runConcurrencyBenchmark];
        [_ui pushToast:"Concurrency benchmark completed" accentHex:kAccentPalette[_accentIdx] duration:2.0f];
    }
    char wBadge[48];
    snprintf(wBadge, sizeof(wBadge), "%u Workers Active", mf_jobpool_worker_count(_jobPool));
    [_ui badge:wBadge x:bTop.x y:(bTop.y + 4.0f) colorHex:0x10B981];

    MfRect pillsRow = mf_rect_split_top(&cArea, 54.0f, 12.0f);
    MfRect mp[3];
    mf_layout_hstack(pillsRow, thirdW, 3, 8.0f, mp);
    char m0[40], m1[40], m2[40];
    snprintf(m0, sizeof(m0), "%.1f M/s", _benchSpscMops);
    snprintf(m1, sizeof(m1), "%llu", (unsigned long long)_tripleBuf.consume_count);
    snprintf(m2, sizeof(m2), "%.2f ms", _benchJobMs);
    const char *mTitles[3] = { "SPSC RING", "TRIPLEBUF SWAPS", "JOBPOOL (32)" };
    const char *mVals[3] = { m0, m1, m2 };
    for (int i = 0; i < 3; i++) {
        [ctx drawRoundedRect:mf_r4(mp[i]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:mTitles[i] x:(mp[i].x + mp[i].w * 0.5f) y:(mp[i].y + 15.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:9.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:mVals[i] x:(mp[i].x + mp[i].w * 0.5f) y:(mp[i].y + 36.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_ROUNDED size:14.0f bold:YES color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    }

    const char *bLabels[5] = { "SPSC", "Triple", "Jobs", "Arena", "NEON" };
    [_ui barChart:mf_r4(cArea) values:_benchBars labels:bLabels count:5 color:_ui.theme.accent];
    return NO;
}

/* =========================================================================
 * Tab 4: Audio, Platform, Accessibility & Full UI Kit
 * ========================================================================= */
- (BOOL)drawAudioUiTab:(MFMetalContext *)ctx area:(MfRect)area {
    MfRect topRow = mf_rect_split_top(&area, 382.0f, 16.0f);
    MfRect botCard = area;
    float halfW[2] = { 1, 1 };
    float thirdW[3] = { 1, 1, 1 };
    MfRect topCols[2];
    mf_layout_hstack(topRow, halfW, 2, 16.0f, topCols);

    /* --- Top-Left: 9-Preset Procedural CoreAudio Soundboard --- */
    [_ui card:mf_r4(topCols[0]) title:"9-Preset Procedural CoreAudio Soundboard (Offline + Live DSP)" elevation:9.0f];
    MfRect aArea = mf_rect_pad(topCols[0], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    MfRect padGrid = mf_rect_split_top(&aArea, 114.0f, 10.0f);
    for (int i = 0; i < 9; i++) {
        MfRect cell = mf_layout_grid_cell(padGrid, 3, i, 32.0f, 8.0f, 8.0f);
        MfButtonVariant var = (i == _lastSfx) ? MF_BTN_PRIMARY : MF_BTN_SECONDARY;
        if ([_ui button:kSfxNames[i] rect:mf_r4(cell) variant:var]) {
            [self synthesizeWaveForPreset:(MfSfxPreset)i];
            if (_soundEnabled) mf_audio_play((MfSfxPreset)i, _audioPitch, _audioPan);
        }
    }

    MfRect slRow = mf_rect_split_top(&aArea, 38.0f, 10.0f);
    MfRect asl[3];
    mf_layout_hstack(slRow, thirdW, 3, 10.0f, asl);
    [_ui slider:"Stereo Pan" id:"aud_pan" rect:mf_r4(asl[0]) value:&_audioPan min:-1.0f max:1.0f format:"%+.2f"];
    [_ui slider:"Pitch / Filter" id:"aud_pit" rect:mf_r4(asl[1]) value:&_audioPitch min:0.6f max:1.6f format:"%.2fx"];
    float gainPct = _audioGain * 100.0f;
    if ([_ui slider:"Master Gain" id:"aud_gain" rect:mf_r4(asl[2]) value:&gainPct min:0.0f max:100.0f format:"%.0f%%"]) {
        _audioGain = gainPct / 100.0f;
        mf_audio_set_master_gain(_audioGain);
    }

    /* Synthesized DSP Waveform Preview */
    char wHdr[64];
    snprintf(wHdr, sizeof(wHdr), "Synthesized DSP Waveform · Preset: %s", kSfxNames[_lastSfx]);
    MfRect wHdrR = mf_rect_split_top(&aArea, 16.0f, 4.0f);
    [ctx drawText:wHdr x:wHdrR.x y:(wHdrR.y + 8.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [_ui sparkline:mf_r4(aArea) values:_audioWave count:48 color:_ui.theme.success fillArea:YES];

    /* --- Top-Right: Platform, Haptics, Clipboard, Atomic I/O & VoiceOver A11y --- */
    [_ui card:mf_r4(topCols[1]) title:"Platform, Haptics, Clipboard, Atomic I/O & VoiceOver A11y" elevation:9.0f];
    MfRect pArea = mf_rect_pad(topCols[1], (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });

    /* Haptics Row */
    MfRect hapRow = mf_rect_split_top(&pArea, 28.0f, 10.0f);
    MfRect hb[3];
    mf_layout_hstack(hapRow, thirdW, 3, 8.0f, hb);
    if ([_ui button:"Haptic: Generic" rect:mf_r4(hb[0]) variant:MF_BTN_SECONDARY]) mf_haptic_perform(MF_HAPTIC_GENERIC);
    if ([_ui button:"Haptic: Align" rect:mf_r4(hb[1]) variant:MF_BTN_SECONDARY]) mf_haptic_perform(MF_HAPTIC_ALIGNMENT);
    if ([_ui button:"Haptic: Level" rect:mf_r4(hb[2]) variant:MF_BTN_SECONDARY]) mf_haptic_perform(MF_HAPTIC_LEVEL_CHANGE);

    /* Clipboard Row */
    MfRect clipRow = mf_rect_split_top(&pArea, 28.0f, 6.0f);
    MfRect cb[2];
    mf_layout_hstack(clipRow, halfW, 2, 8.0f, cb);
    if ([_ui button:"Copy UTF-8 (⌘C)" rect:mf_r4(cb[0]) variant:MF_BTN_PRIMARY]) {
        mf_clipboard_set("MetalForge Studio · إتقان 🚀");
        snprintf(_clipboardPreview, sizeof(_clipboardPreview), "Copied: MetalForge Studio · إتقان 🚀");
        [_ui pushToast:"Copied UTF-8 to macOS Clipboard" accentHex:0x10B981 duration:2.0f];
    }
    if ([_ui button:"Paste (⌘V)" rect:mf_r4(cb[1]) variant:MF_BTN_SECONDARY]) {
        char pbuf[96];
        size_t n = mf_clipboard_get(pbuf, sizeof(pbuf));
        if (n > 0) snprintf(_clipboardPreview, sizeof(_clipboardPreview), "Pasted: %s", pbuf);
        else snprintf(_clipboardPreview, sizeof(_clipboardPreview), "(Clipboard empty)");
    }
    MfRect clipStat = mf_rect_split_top(&pArea, 18.0f, 8.0f);
    [ctx drawTextClipped:_clipboardPreview x:clipStat.x y:(clipStat.y + 8.0f) maxWidth:clipStat.w
                    font:MF_FONT_MONO size:10.0f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* Atomic Save / Load Row */
    MfRect ioRow = mf_rect_split_top(&pArea, 28.0f, 6.0f);
    MfRect iob[3];
    mf_layout_hstack(ioRow, thirdW, 3, 8.0f, iob);
    if ([_ui button:"Save Preset..." rect:mf_r4(iob[0]) variant:MF_BTN_SECONDARY]) {
        char path[512];
        if (mf_dialog_save_file("Save MetalForge Studio Preset", "studio_preset.json", path, sizeof(path))) {
            const char *payload = "{\"app\":\"MetalForge Studio\",\"version\":\"1.2.0\"}\n";
            bool ok = mf_file_write_atomic(path, payload, strlen(payload));
            snprintf(_ioStatus, sizeof(_ioStatus), ok ? "Atomic save OK" : "Atomic save failed");
        }
    }
    if ([_ui button:"Open Preset..." rect:mf_r4(iob[1]) variant:MF_BTN_SECONDARY]) {
        char path[512];
        if (mf_dialog_open_file("Open MetalForge Preset", "json", path, sizeof(path))) {
            snprintf(_ioStatus, sizeof(_ioStatus), "Opened: %s", path);
        }
    }
    if ([_ui button:"Atomic Test" rect:mf_r4(iob[2]) variant:MF_BTN_PILL]) {
        const char *tmp = "/tmp/metalforge_studio_atomic_test.json";
        const char *payload = "{\"atomic\":true,\"engine\":\"MetalForge\"}\n";
        bool ok = mf_file_write_atomic(tmp, payload, strlen(payload));
        snprintf(_ioStatus, sizeof(_ioStatus), ok ? "Atomic write verified (/tmp)" : "Atomic write error");
        if (ok) [_ui pushToast:"Crash-safe atomic write succeeded!" accentHex:0x10B981 duration:2.0f];
    }
    MfRect ioStat = mf_rect_split_top(&pArea, 18.0f, 10.0f);
    [ctx drawTextClipped:_ioStatus x:ioStat.x y:(ioStat.y + 8.0f) maxWidth:ioStat.w
                    font:MF_FONT_MONO size:10.0f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* VoiceOver / A11y Inspector */
    [ctx drawRoundedRect:mf_r4(pArea) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect ai = mf_rect_inset(pArea, 10.0f, 8.0f);
    float fs = _ui.fontScale;
    MfRect fsSl = mf_rect_split_top(&ai, 36.0f, 8.0f);
    if ([_ui slider:"Dynamic Font Scale" id:"a11y_fscale" rect:mf_r4(fsSl) value:&fs min:0.85f max:1.30f format:"%.2fx"]) {
        _ui.fontScale = fs;
    }
    MfRect aBtnR = mf_rect_split_top(&ai, 28.0f, 8.0f);
    MfRect ab[2];
    mf_layout_hstack(aBtnR, halfW, 2, 8.0f, ab);
    if ([_ui button:"Announce VoiceOver" rect:mf_r4(ab[0]) variant:MF_BTN_PRIMARY]) {
        [_ui announce:"MetalForge Studio accessibility tree is active"];
        [_ui pushToast:"Sent VoiceOver live announcement" accentHex:0x8B5CF6 duration:2.0f];
    }
    if ([_ui button:"Cycle Focus (Tab)" rect:mf_r4(ab[1]) variant:MF_BTN_SECONDARY]) {
        mf_a11y_focus_next(_ui.a11yTree);
    }
    char a11yInfo[96];
    snprintf(a11yInfo, sizeof(a11yInfo), "A11y Nodes: %u/256 · OS Dark: %s · Focus Ring: %s",
             _ui.a11yTree->count, mf_os_is_dark_mode() ? "Yes" : "No",
             _ui.a11yTree->keyboard_nav_active ? "Visible" : "Idle");
    [ctx drawText:a11yInfo x:ai.x y:(ai.y + 10.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    /* --- Bottom Card: Complete Immediate-Mode Native UI Kit Showcase --- */
    [_ui card:mf_r4(botCard) title:"Complete Immediate-Mode Native UI Kit Showcase" elevation:9.0f];
    MfRect uk = mf_rect_pad(botCard, (MfEdgeInsets){ 42.0f, 16.0f, 14.0f, 16.0f });
    MfRect uCols[3];
    mf_layout_hstack(uk, thirdW, 3, 18.0f, uCols);

    /* Col 1: 5 Button Variants, Badges, Toggle, Accordion */
    MfRect k1 = uCols[0];
    MfRect bRow1 = mf_rect_split_top(&k1, 28.0f, 8.0f);
    MfRect b3[3];
    mf_layout_hstack(bRow1, thirdW, 3, 6.0f, b3);
    [_ui button:"Primary" rect:mf_r4(b3[0]) variant:MF_BTN_PRIMARY];
    [_ui button:"Secondary" rect:mf_r4(b3[1]) variant:MF_BTN_SECONDARY];
    [_ui button:"Ghost" rect:mf_r4(b3[2]) variant:MF_BTN_GHOST];

    MfRect bRow2 = mf_rect_split_top(&k1, 28.0f, 10.0f);
    MfRect b2[2];
    mf_layout_hstack(bRow2, halfW, 2, 8.0f, b2);
    [_ui button:"Danger" rect:mf_r4(b2[0]) variant:MF_BTN_DANGER];
    [_ui button:"Pill CTA" rect:mf_r4(b2[1]) variant:MF_BTN_PILL];

    MfRect bdgR = mf_rect_split_top(&k1, 24.0f, 10.0f);
    [_ui badge:"Accent" x:bdgR.x y:bdgR.y colorHex:kAccentPalette[_accentIdx]];
    [_ui badge:"Success" x:(bdgR.x + 70.0f) y:bdgR.y colorHex:0x10B981];
    [_ui badge:"Warning" x:(bdgR.x + 144.0f) y:bdgR.y colorHex:0xF59E0B];
    [_ui badge:"Danger" x:(bdgR.x + 220.0f) y:bdgR.y colorHex:0xEF4444];

    MfRect togR = mf_rect_split_top(&k1, 28.0f, 8.0f);
    [_ui toggle:"Spring Toggle Switch" id:"kit_tog" rect:mf_r4(togR) value:&_kitToggle];

    float accP = 0.0f;
    MfRect accR = mf_rect_split_top(&k1, 30.0f, 6.0f);
    [_ui accordionHeader:"Collapsible Accordion" id:"kit_acc" rect:mf_r4(accR) expanded:&_kitAccordion animProgress:&accP];
    if (accP > 0.05f) {
        [ctx drawText:"Zero WebView · Pure Metal + Zig 0.17" x:(k1.x + 8.0f) y:(k1.y + 12.0f)
                align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.5f bold:NO
                color:_ui.theme.text_muted alpha:accP clip:mf_no_clip() overlay:NO];
    }

    /* Col 2: Shimmer Bar, Radial Rings, Tooltip, Toast, Drawer/Modal triggers */
    MfRect k2 = uCols[1];
    float kp = _kitProgress * 100.0f;
    MfRect kSlR = mf_rect_split_top(&k2, 36.0f, 8.0f);
    if ([_ui slider:"Shimmer & Radial Progress" id:"kit_prog" rect:mf_r4(kSlR) value:&kp min:0.0f max:100.0f format:"%.0f%%"]) {
        _kitProgress = kp / 100.0f;
    }
    MfRect kBarR = mf_rect_split_top(&k2, 14.0f, 12.0f);
    [_ui progressBar:mf_r4(kBarR) progress:_kitProgress shimmer:YES color:_ui.theme.accent];

    MfRect ringRow = mf_rect_split_top(&k2, 86.0f, 12.0f);
    [_ui radialProgress:simd_make_float4(ringRow.x + 20.0f, ringRow.y, 82.0f, 82.0f)
               progress:_kitProgress label:"Progress" color:_ui.theme.accent];
    [_ui radialProgress:simd_make_float4(ringRow.x + 136.0f, ringRow.y, 82.0f, 82.0f)
               progress:0.95f label:"Quality" color:_ui.theme.success];

    MfRect ovRow = mf_rect_split_top(&k2, 28.0f, 8.0f);
    MfRect ovBtns[3];
    mf_layout_hstack(ovRow, thirdW, 3, 6.0f, ovBtns);
    if ([_ui button:"Toast" rect:mf_r4(ovBtns[0]) variant:MF_BTN_PRIMARY]) {
        [_ui pushToast:"Auto-dismiss spring toast!" accentHex:kAccentPalette[_accentIdx] duration:2.4f];
    }
    [_ui setTooltip:"Hover tooltip rendered in overlay pass" forRect:mf_r4(ovBtns[0])];
    if ([_ui button:"Drawer" rect:mf_r4(ovBtns[1]) variant:MF_BTN_SECONDARY]) _drawerOpen = YES;
    if ([_ui button:"Modal" rect:mf_r4(ovBtns[2]) variant:MF_BTN_SECONDARY]) _modalOpen = YES;

    /* Col 3: Sparkline + Bar Chart */
    MfRect k3 = uCols[2];
    MfRect spR = mf_rect_split_top(&k3, 114.0f, 12.0f);
    [_ui sparkline:mf_r4(spR) values:_kitSpark count:14 color:_ui.theme.accent fillArea:YES];
    const char *kbLbl[5] = { "Q1", "Q2", "Q3", "Q4", "Q5" };
    [_ui barChart:mf_r4(k3) values:_kitBars labels:kbLbl count:5 color:_ui.theme.success];

    return NO;
}

/* =========================================================================
 * Main 120Hz Render Frame
 * ========================================================================= */
- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec {
    (void)nowSec;
    _ui.theme = _dark ? mf_theme_dark(kAccentPalette[_accentIdx]) : mf_theme_light(kAccentPalette[_accentIdx]);
    _ui.soundEnabled = _soundEnabled;

    [_ui beginFrameWithDt:dt];

    float w = ctx.viewportWidth;
    float h = ctx.viewportHeight;

    /* 1. Top Toolbar (54px) */
    [ctx drawRoundedRect:simd_make_float4(0, 0, w, 54.0f) fill:_ui.theme.surface_elevated
                  border:_ui.theme.border radius:0.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    if ([_ui button:"☰ Drawer" rect:simd_make_float4(14.0f, 13.0f, 84.0f, 28.0f) variant:MF_BTN_SECONDARY]) {
        _drawerOpen = !_drawerOpen;
    }
    [ctx drawText:"MetalForge Studio" x:110.0f y:27.0f align:MF_ALIGN_LEFT
             font:MF_FONT_ROUNDED size:16.0f bold:YES color:_ui.theme.text_primary alpha:1.0f
             clip:mf_no_clip() overlay:NO];
    [_ui badge:"v1.2 · Zig+Metal" x:264.0f y:17.0f colorHex:kAccentPalette[_accentIdx]];

    /* Top-right controls */
    float rx = w - 14.0f;
    rx -= 78.0f;
    if ([_ui button:(_dark ? "☀ Light" : "☾ Dark") rect:simd_make_float4(rx, 13.0f, 78.0f, 28.0f) variant:MF_BTN_SECONDARY]) {
        _dark = !_dark;
        [_ui pushToast:(_dark ? "Dark Theme Active" : "Light Theme Active") accentHex:kAccentPalette[_accentIdx] duration:2.0f];
    }
    rx -= 70.0f;
    if ([_ui button:"About" rect:simd_make_float4(rx, 13.0f, 62.0f, 28.0f) variant:MF_BTN_PILL]) {
        _modalOpen = YES;
    }
    rx -= 48.0f;
    if ([_ui button:(_soundEnabled ? "SFX On" : "Muted") rect:simd_make_float4(rx - 14.0f, 13.0f, 54.0f, 28.0f)
            variant:(_soundEnabled ? MF_BTN_SECONDARY : MF_BTN_DANGER)]) {
        _soundEnabled = !_soundEnabled;
        mf_audio_set_muted(!_soundEnabled);
    }
    rx -= 62.0f;
    if ([_ui button:"RM" rect:simd_make_float4(rx, 13.0f, 40.0f, 28.0f)
            variant:(_ui.reducedMotion ? MF_BTN_PRIMARY : MF_BTN_GHOST)]) {
        _ui.reducedMotion = !_ui.reducedMotion;
    }
    [_ui setTooltip:"Toggle Reduced Motion" forRect:simd_make_float4(rx, 13.0f, 40.0f, 28.0f)];

    rx -= 46.0f;
    if ([_ui button:"HC" rect:simd_make_float4(rx, 13.0f, 40.0f, 28.0f)
            variant:(_ui.highContrast ? MF_BTN_PRIMARY : MF_BTN_GHOST)]) {
        _ui.highContrast = !_ui.highContrast;
    }
    [_ui setTooltip:"Toggle High Contrast" forRect:simd_make_float4(rx, 13.0f, 40.0f, 28.0f)];

    rx -= 126.0f;
    NSArray<NSString *> *accItems = @[ @"Ocean Sky", @"Emerald", @"Violet", @"Amber" ];
    [_ui dropdownButton:kAccentLabels[_accentIdx] id:"top_acc_dd"
                   rect:simd_make_float4(rx, 13.0f, 118.0f, 28.0f)
                  items:accItems selectedIndex:&_accentIdx inView:ctx.view];

    char hud[64];
    snprintf(hud, sizeof(hud), "%.2f ms · %.0f FPS", ctx.lastFrameMs, ctx.smoothedFps);
    [ctx drawText:hud x:(rx - 14.0f) y:27.0f align:MF_ALIGN_RIGHT
             font:MF_FONT_MONO size:11.0f bold:NO color:_ui.theme.text_muted alpha:1.0f
             clip:mf_no_clip() overlay:NO];

    /* 2. Left Navigation Sidebar (212px) */
    float sideW = 212.0f;
    [ctx drawRoundedRect:simd_make_float4(0, 54.0f, sideW, h - 54.0f) fill:_ui.theme.surface
                  border:_ui.theme.border radius:0.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    [ctx drawText:"STUDIO MODULES" x:16.0f y:76.0f align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    const char *navLabels[5] = {
        "1 · Motion & Physics",
        "2 · GPU & Materials",
        "3 · UTF-8 & Layout",
        "4 · Math & Memory",
        "5 · Audio & UI Kit"
    };
    const char *navSubs[5] = {
        "Springs · Splines · Particles",
        "10 SDF Modes · Bezier · 120Hz",
        "RTL/BiDi · Flexbox · Undo",
        "Kalman · Bayes · Arena · Jobs",
        "9 SFX · A11y · Controls"
    };
    for (int i = 0; i < 5; i++) {
        float ny = 94.0f + (float)i * 60.0f;
        simd_float4 nr = simd_make_float4(12.0f, ny, sideW - 24.0f, 34.0f);
        if ([_ui button:navLabels[i] rect:nr variant:(i == _tab ? MF_BTN_PRIMARY : MF_BTN_GHOST)]) {
            _tab = i;
        }
        [ctx drawText:navSubs[i] x:22.0f y:(ny + 45.0f) align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:9.5f bold:NO color:_ui.theme.text_muted alpha:0.9f clip:mf_no_clip() overlay:NO];
    }

    /* Sidebar Bottom Live Telemetry Card */
    simd_float4 telR = simd_make_float4(12.0f, h - 154.0f, sideW - 24.0f, 140.0f);
    [ctx drawRoundedRect:telR fill:_ui.theme.pill border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"ENGINE TELEMETRY" x:(telR.x + 12.0f) y:(telR.y + 18.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];
    char t1[48], t2[48], t3[48], t4[48];
    snprintf(t1, sizeof(t1), "View: %.0f×%.0f @%.0fx", w, h, ctx.backingScale);
    snprintf(t2, sizeof(t2), "A11y Nodes: %u / 256", _ui.a11yTree->count);
    snprintf(t3, sizeof(t3), "Arena Peak: %.1f KB", (float)mf_frame_arena_peak(&_frameArena) / 1024.0f);
    snprintf(t4, sizeof(t4), "Tab: Focus · ⌘Z: Undo");
    [ctx drawText:t1 x:(telR.x + 12.0f) y:(telR.y + 42.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.0f bold:NO color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:t2 x:(telR.x + 12.0f) y:(telR.y + 64.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.0f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:t3 x:(telR.x + 12.0f) y:(telR.y + 86.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.0f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:t4 x:(telR.x + 12.0f) y:(telR.y + 116.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:0.9f clip:mf_no_clip() overlay:NO];

    /* 3. Active Tab Content Area */
    MfRect content = { sideW + 16.0f, 70.0f, w - sideW - 32.0f, h - 86.0f };
    BOOL anim = NO;
    if (_tab == 0)      anim = [self drawMotionTab:ctx area:content dt:dt];
    else if (_tab == 1) anim = [self drawGpuTab:ctx area:content dt:dt];
    else if (_tab == 2) anim = [self drawUtf8LayoutTab:ctx area:content];
    else if (_tab == 3) anim = [self drawMathMemTab:ctx area:content];
    else                anim = [self drawAudioUiTab:ctx area:content];

    /* 4. Global Slide-Over Drawer */
    float dx = [_ui beginDrawer:"studio_drawer" open:&_drawerOpen width:290.0f fromRight:NO];
    if (dx > -290.0f) {
        [ctx drawText:"Studio Settings" x:(dx + 20.0f) y:30.0f align:MF_ALIGN_LEFT
                 font:MF_FONT_ROUNDED size:16.0f bold:YES color:_ui.theme.text_primary alpha:1.0f
                 clip:mf_no_clip() overlay:YES];
        [_ui toggle:"Dark Appearance" id:"drw_dark" rect:simd_make_float4(dx + 20.0f, 62.0f, 250.0f, 28.0f) value:&_dark];
        BOOL rm = _ui.reducedMotion;
        if ([_ui toggle:"Reduced Motion" id:"drw_rm" rect:simd_make_float4(dx + 20.0f, 98.0f, 250.0f, 28.0f) value:&rm]) {
            _ui.reducedMotion = rm;
        }
        BOOL hc = _ui.highContrast;
        if ([_ui toggle:"High Contrast" id:"drw_hc" rect:simd_make_float4(dx + 20.0f, 134.0f, 250.0f, 28.0f) value:&hc]) {
            _ui.highContrast = hc;
        }
        if ([_ui toggle:"CoreAudio SFX" id:"drw_sfx" rect:simd_make_float4(dx + 20.0f, 170.0f, 250.0f, 28.0f) value:&_soundEnabled]) {
            mf_audio_set_muted(!_soundEnabled);
        }
        BOOL hap = _ui.hapticsEnabled;
        if ([_ui toggle:"Force Touch Haptics" id:"drw_hap" rect:simd_make_float4(dx + 20.0f, 206.0f, 250.0f, 28.0f) value:&hap]) {
            _ui.hapticsEnabled = hap;
        }
        if ([_ui button:"Trigger Studio Toast" rect:simd_make_float4(dx + 20.0f, 254.0f, 250.0f, 32.0f) variant:MF_BTN_PRIMARY]) {
            [_ui pushToast:"MetalForge Studio 120Hz Active" accentHex:0x10B981 duration:2.4f];
        }
        if ([_ui button:"Close Settings Drawer" rect:simd_make_float4(dx + 20.0f, 298.0f, 250.0f, 30.0f) variant:MF_BTN_SECONDARY]) {
            _drawerOpen = NO;
        }
        [_ui endDrawer];
    }

    /* 5. Global Spring Modal Dialog */
    simd_float4 mr;
    if ([_ui beginModal:"studio_modal" open:&_modalOpen size:simd_make_float2(510.0f, 214.0f)
                  title:"About MetalForge Studio" outRect:&mr]) {
        [ctx drawText:"Pure Zig 0.17 + Objective-C + Metal 120Hz Native Framework"
                    x:(mr.x + 20.0f) y:(mr.y + 66.0f) align:MF_ALIGN_LEFT font:MF_FONT_SANS size:12.5f bold:YES
                color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:YES];
        [ctx drawText:"• Zero Electron · Zero WebView · Zero Per-Frame Allocations"
                    x:(mr.x + 20.0f) y:(mr.y + 94.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.5f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];
        [ctx drawText:"• 10 SDF Materials · Full UTF-8/BiDi · CoreAudio · VoiceOver"
                    x:(mr.x + 20.0f) y:(mr.y + 116.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.5f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];
        char gpuLine[96];
        snprintf(gpuLine, sizeof(gpuLine), "• Active GPU: %s", ctx.device.name ? [ctx.device.name UTF8String] : "Apple GPU");
        [ctx drawTextClipped:gpuLine x:(mr.x + 20.0f) y:(mr.y + 138.0f) maxWidth:(mr.z - 40.0f)
                        font:MF_FONT_MONO size:10.5f bold:NO color:_ui.theme.accent alpha:1.0f overlay:YES];
        if ([_ui button:"Close Modal" rect:simd_make_float4(mr.x + mr.z - 124.0f, mr.y + mr.w - 46.0f, 104.0f, 30.0f)
                variant:MF_BTN_PRIMARY]) {
            _modalOpen = NO;
        }
        [_ui endModal];
    }

    [_ui endFrame];
    return anim || _ui.needsAnimation;
}

/* =========================================================================
 * Input & AppKit Delegate Routing
 * ========================================================================= */
- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt    { (void)ctx; [_ui onMouseDownAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt { (void)ctx; [_ui onMouseDraggedAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt      { (void)ctx; [_ui onMouseUpAt:pt]; }
- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt   { (void)ctx; [_ui onMouseMovedAt:pt]; }

- (void)metalContext:(MFMetalContext *)ctx scrollDeltaY:(CGFloat)deltaY at:(NSPoint)pt {
    (void)ctx; (void)pt;
    if (_tab == 0) {
        mf_scroll_impulse(&_scrollPhys, -(float)deltaY * 1.5f, -(float)deltaY * 22.0f);
        [self.gfx wake];
    }
}

- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)e {
    (void)ctx;
    NSEventModifierFlags mods = e.modifierFlags;
    NSString *chars = [e.charactersIgnoringModifiers lowercaseString];
    if ((mods & NSEventModifierFlagCommand) && [chars isEqualToString:@"z"]) {
        if (mods & NSEventModifierFlagShift) {
            if (studio_undo_step_forward(&_undoStack)) {
                [_ui pushToast:"Redo (⇧⌘Z)" accentHex:0x10B981 duration:1.8f];
            }
        } else {
            if (studio_undo_step_back(&_undoStack)) {
                [_ui pushToast:"Undo (⌘Z)" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
            }
        }
        [self.gfx wake];
        return;
    }
    [_ui onKeyDown:e];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    [self initState];
    mf_audio_init();

    NSRect frame = NSMakeRect(0, 0, 1280, 800);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                         NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                                                backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"MetalForge Studio — Native macOS Companion App";
    self.window.minSize = NSMakeSize(1120, 720);
    [self.window center];

    self.view = [[MFMetalView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
    self.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.window.contentView = self.view;

    self.gfx = [[MFMetalContext alloc] initWithView:self.view];
    self.gfx.delegate = self;
    self.ui = [[MFUICtx alloc] initWithMetalContext:self.gfx];

    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.view];
    [NSApp activate];
}

- (void)applicationWillTerminate:(NSNotification *)n {
    (void)n;
    [self cleanupResources];
    mf_audio_shutdown();
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

/* =========================================================================
 * Headless Offscreen Retina GPU Snapshot Verification (--verify-shots <dir>)
 * ========================================================================= */
- (int)runVerifyShotsInDir:(NSString *)dir {
    [self initState];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

    const int W = 1280, H = 800;
    self.view = [[MFMetalView alloc] initWithFrame:NSMakeRect(0, 0, W, H) device:MTLCreateSystemDefaultDevice()];
    self.gfx = [[MFMetalContext alloc] initWithView:self.view];
    self.gfx.delegate = self;
    self.ui = [[MFUICtx alloc] initWithMetalContext:self.gfx];

    /* 1. Motion & Physics (Light) with active particles, ripples, springs & toast */
    _tab = 0; _dark = NO; _accentIdx = 0;
    mf_particles_confetti(&_particles, 1005.0f, 610.0f, 56);
    mf_ripples_spawn(&_ripples, 1005.0f, 610.0f, 82.0f, 0.70f, 0.01f, 0.52f, 0.78f, 0.95f);
    [_ui pushToast:"MetalForge Studio · 120Hz Ready" accentHex:0x10B981 duration:0.65f];
    for (int i = 0; i < 16; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:(double)i * 0.016];
    BOOL ok1 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"01_motion_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:0.35];

    /* Let shot 1 toast auto-dismiss cleanly before shot 2 */
    for (int i = 0; i < 32; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:0.4 + (double)i * 0.016];

    /* 2. GPU Materials & Shaders (Dark) */
    _tab = 1; _dark = YES; _accentIdx = 2;
    mf_particles_burst(&_gpuParticles, 482.0f, 650.0f, 40, 35.0f, 130.0f, 4.5f, 1.0f, 30.0f, 0.54f, 0.36f, 0.96f);
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:1.0 + (double)i * 0.016];
    BOOL ok2 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"02_gpu_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:1.25];

    /* 3. UTF-8, RTL & Layout (Light) */
    _tab = 2; _dark = NO; _accentIdx = 1;
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:1.5 + (double)i * 0.016];
    BOOL ok3 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"03_utf8_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:1.7];

    /* 4. Math, Memory & Concurrency (Dark) */
    _tab = 3; _dark = YES; _accentIdx = 0;
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:2.0 + (double)i * 0.016];
    BOOL ok4 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"04_math_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:2.2];

    /* 5. Audio, Platform & UI Kit (Light) */
    _tab = 4; _dark = NO; _accentIdx = 3;
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:2.5 + (double)i * 0.016];
    BOOL ok5 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"05_audio_ui_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:2.7];

    /* 6. Slide-Over Drawer + High Contrast + Keyboard Focus Ring (Dark) */
    _tab = 1; _dark = YES; _accentIdx = 0; _drawerOpen = YES; _modalOpen = NO;
    _ui.highContrast = YES;
    for (int i = 0; i < 26; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:3.0 + (double)i * 0.016];
    /* Focus a visible Drawer control so the high-contrast focus ring renders prominently */
    uint64_t drwFocusId = mf_fnv1a("Trigger Studio Toast", strlen("Trigger Studio Toast"), 0);
    mf_a11y_set_focus(_ui.a11yTree, drwFocusId, true);
    BOOL ok6 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"06_drawer_hc_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:3.5];

    /* 7. Spring Modal Dialog (Light) */
    _drawerOpen = NO; _modalOpen = YES; _dark = NO; _ui.highContrast = NO; _tab = 0;
    mf_a11y_clear_focus(_ui.a11yTree);
    for (int i = 0; i < 30; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:3.7 + (double)i * 0.016];
    BOOL ok7 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"07_modal_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:4.2];

    [self cleanupResources];
    printf("METALFORGE_COMPANION_VERIFY: motion=%d gpu=%d utf8=%d math=%d audio=%d drawer=%d modal=%d\n",
           ok1, ok2, ok3, ok4, ok5, ok6, ok7);
    return (ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7) ? 0 : 1;
}

@end

int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        StudioApp *app = [[StudioApp alloc] init];
        if (argc >= 3 && strcmp(argv[1], "--verify-shots") == 0) {
            return [app runVerifyShotsInDir:[NSString stringWithUTF8String:argv[2]]];
        }
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp setDelegate:app];
        [NSApp run];
    }
    return 0;
}
