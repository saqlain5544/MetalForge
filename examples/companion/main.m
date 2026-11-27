#import <Cocoa/Cocoa.h>
#import "metalforge.h"
#include "studio_helpers.h"
#import "studio_webui.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* =========================================================================
 * MetalForge Studio v5.0 — OKLCH Color System, XPBD/BVH/Hull Physics,
 * ARM64 NEON ASM, O(N) Radix Sort, SmallBlockPool, Any-Style, SVGs & Audio
 * ========================================================================= */

static const uint32_t kAccentPalette[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };
static const char *kAccentLabels[4]     = { "Ocean Sky", "Emerald", "Violet", "Amber" };

static const char *kEaseNames[12] = {
    "Linear", "Smoothstep", "Smootherstep",
    "InQuad", "OutQuad", "InOutQuad",
    "InCubic", "OutCubic", "InOutCubic",
    "OutExpo", "OutBack", "OutElastic"
};

static const char *kMaterialNames[13] = {
    "0 · Flat", "1 · Gradient V", "2 · Gradient H", "3 · Bevel Key", "4 · Aluminum",
    "5 · Frosted Glass", "6 · Halo Pulse", "7 · Soft Shadow", "8 · Radial Ring", "9 · Shimmer",
    "10 · Aurora Mesh (IGN)", "11 · Spectrum Sonar Ring", "12 · Blueprint CAD Grid"
};

static const char *kSfxNames[6] = {
    "Tactile", "Clicky", "Toggle", "Thud", "Chime", "Swoosh"
};
static const MfSfxPreset kSfxPresets[6] = {
    MF_SFX_TACTILE, MF_SFX_CLICKY, MF_SFX_TOGGLE_ON,
    MF_SFX_ERROR_THUD, MF_SFX_SUCCESS_CHIME, MF_SFX_SWOOSH
};

static const char *kWaveNames[4] = { "Sine", "Tri", "Saw", "Square" };
static const char *kNoteNames[8] = { "C4", "D4", "E4", "F4", "G4", "A4", "B4", "C5" };
static const int   kNoteMidi[8]  = { 60,   62,   64,   65,   67,   69,   71,   72   };

static const uint32_t kOklabPairs[3][2] = {
    { 0x0284C7, 0xF59E0B }, /* Sky Blue -> Warm Amber */
    { 0x8B5CF6, 0x10B981 }, /* Violet   -> Emerald */
    { 0xEC4899, 0x06B6D4 }  /* Rose     -> Cyan */
};

static const char *kCodeLangLabels[4] = { "Zig", "C/ObjC", "JSON", "Markdown" };

static const char *kStylePresetLabels[7] = {
    "Default",
    "Liquid Glass",
    "Neobrutalist",
    "Cyberpunk HUD",
    "Swiss Minimal",
    "Tactile Hardware",
    "WCAG AAA"
};

static const char *kStyleMaterialNames[5] = {
    "Flat", "Glass", "Blur", "Bevel", "Alum"
};

static const char *kCanvasToolNames[MF_CANVAS_TOOL_COUNT] = {
    "Pen", "Marker", "Glow", "Line", "Rect", "Ellipse", "Arrow", "Eraser", "Pan"
};

static const char *kCanvasToolTips[MF_CANVAS_TOOL_COUNT] = {
    "Pressure-sensitive calligraphic pen (drag to draw)",
    "Translucent chisel highlighter marker",
    "Multi-pass luminous neon glow brush",
    "Straight vector line (hold Shift to snap 45°)",
    "Vector rectangle (hold Shift for square)",
    "Vector ellipse (hold Shift for circle)",
    "Callout arrow with crisp arrowhead",
    "Spatial stroke eraser (click or drag)",
    "Pan infinite canvas (or hold Space/Option)"
};

static const uint32_t kCanvasSwatchHex[8] = {
    0x38BDF8, /* Electric Cyan */
    0x2DD4BF, /* Mint Teal */
    0xFF6B2B, /* Tactile Orange */
    0xF43F5E, /* Neon Rose */
    0xA855F7, /* Ultraviolet */
    0xFACC15, /* Solar Gold */
    0x22C55E, /* Signal Green */
    0xF8FAFC  /* Chalk White */
};

static const char *kCanvasSwatchNames[8] = {
    "Electric Cyan", "Mint Teal", "Tactile Orange", "Neon Rose",
    "Ultraviolet", "Solar Gold", "Signal Green", "Chalk White"
};

/* Distinct whitespace-only button labels for icon/swatch hit-boxes (unique FNV-1a hashes, 0 ink) */
static const char *kCanvasSwatchIds[8] = {
    " ", "  ", "   ", "    ", "     ", "      ", "       ", "        "
};
static const char *kCanvasLayerVisIds[MF_CANVAS_MAX_LAYERS] = {
    "         ", "          ", "           ", "            ",
    "             ", "              ", "               ", "                "
};
static const char *kCanvasLayerLockIds[MF_CANVAS_MAX_LAYERS] = {
    "                 ", "                  ", "                   ", "                    ",
    "                     ", "                      ", "                       ", "                        "
};

static const MfCommandItem kStudioCommands[28] = {
    { "tab_motion",   "Switch to Motion & Physics",          "Tab 1 · Analytical Springs, XPBD Chain, 2D BVH & Hull",     "⌘1"      },
    { "tab_gpu",      "Switch to GPU & Shaders",             "Tab 2 · 13 SDF Modes, OKLCH Wheel (Mode 15) & Ramp",        "⌘2"      },
    { "tab_utf8",     "Switch to UTF-8 & 100k Virtual",      "Tab 3 · BiDi, Split-Pane & 100,000-Row VirtualList",        "⌘3"      },
    { "tab_simd",     "Switch to SIMD, ASM & Concurrency",   "Tab 4 · ARM64 ASM, Radix Sort, SmallBlock, Slab & MPSC",    "⌘4"      },
    { "tab_audio",    "Switch to Pro Audio Studio & UI",     "Tab 5 · 64-Band FFT, Karplus/FM/WAV, 4-Bus Mixer & FX",     "⌘5"      },
    { "tab_ide",      "Switch to IDE & v3 (Beyond GPUI)",    "Tab 6 · GPU CodeEditor, Flexbox, Dual-Kawase Blur, Atlas",  "⌘K ⌘E"   },
    { "tab_graphs",   "Switch to SVGs & Graphs (v4.0)",      "Tab 7 · 100k LTTB, OHLC, Donut, Node-Graph & SVG Gallery",  "⌘K ⌘G"   },
    { "tab_canvas",   "Switch to Native GPU Canvas",         "Tab 8 · Infinite Zoom, 9 Tools, 8 Layers & SVG Export",     "⌘K ⌘C"   },
    { "tab_webui",    "Switch to Web UI · HTML+CSS Studio",  "Tab 9 · Zero-GC HTML DOM, CSS Grid L2, Auto-Wrap & Glass",  "⌘9"      },
    { "style_cycle",  "Cycle Any-Style Preset",              "v4.0 Any-Style · Cycle all 7 built-in design token presets", "⌘K ⌘S"   },
    { "style_def",    "Style Preset: Default (Light/Dark)",  "v4.0 Any-Style · Classic adaptive macOS Light/Dark theme",  "S0"      },
    { "style_glass",  "Style Preset: Liquid Glass",          "v4.0 Any-Style · Translucent frosted glass & soft elevation","S1"      },
    { "style_neo",    "Style Preset: Neobrutalist",          "v4.0 Any-Style · Cream/Yellow, 2.5px ink & hard shadows",   "S2"      },
    { "style_cyber",  "Style Preset: Cyberpunk HUD",         "v4.0 Any-Style · Obsidian indigo, electric cyan & magenta",  "S3"      },
    { "style_swiss",  "Style Preset: Swiss Minimal",         "v4.0 Any-Style · Gallery paper, hairlines & Swiss red",      "S4"      },
    { "style_hw",     "Style Preset: Tactile Hardware",      "v4.0 Any-Style · Anodized aluminum, orange & LED green",     "S5"      },
    { "style_aaa",    "Style Preset: WCAG AAA Contrast",     "v4.0 Any-Style · Pure black/white >=7:1 AAA accessibility",  "S6"      },
    { "theme",        "Toggle Dark / Light Appearance",      "Appearance · Reactive MfSignalStore Light/Dark toggle",     "⌘K ⌘T"   },
    { "perf_hud",     "Toggle Performance Profiler HUD",     "Telemetry · Dual-Kawase PerfHUD + Glyph Atlas stats",       "⌘K ⌘H"   },
    { "hc",           "Toggle High Contrast Mode",           "Accessibility · Boost borders & muted label contrast",      "HC"      },
    { "rm",           "Toggle Reduced Motion",               "Accessibility · Disable spring overshoot & shimmer",        "RM"      },
    { "pro_jam",      "Play Karplus-Strong + FM + WAV Jam",  "Pro Audio · Pluck string, 2-Op FM Rhodes & WAV demo loop",  "♪"       },
    { "delay_fx",     "Toggle Stereo Ping-Pong Delay FX",    "Audio DSP · 220ms cross-coupled stereo feedback delay",     "FX"      },
    { "run_bench",    "Run ARM64 ASM, Radix & ParFor Bench", "Performance · Execute ASM + NEON + Radix + MPSC suite",     "⚡"      },
    { "drawer",       "Open Studio Settings Drawer",         "Overlay · Dual-Kawase drawer + OKLCH Seed controls",        "☰"       },
    { "modal",        "Open About MetalForge v6.0 Modal",    "Overlay · v6.0.0 HTML+CSS Grid, OKLCH, XPBD & ARM64 ASM", "ℹ"       },
    { "oklch_seed",   "Apply OKLCH Seed Theme",              "v5.0 OKLCH · Generate WCAG-verified theme from OKLCH seed", "⌘K ⌘O"   },
    { "oklch_cycle",  "Cycle OKLCH Hue (+30°)",              "v5.0 OKLCH · Rotate perceptual OKLCH seed hue & live ramp", "H+30°"   }
};

@interface StudioApp : NSObject <NSApplicationDelegate, MFMetalSceneDelegate>
@property (strong, nonatomic) NSWindow *window;
@property (strong, nonatomic) MFMetalView *view;
@property (strong, nonatomic) MFMetalContext *gfx;
@property (strong, nonatomic) MFUICtx *ui;
@end

@implementation StudioApp {
    /* Global Chrome & v2.0/v4.0/v5.0 Overlays */
    int                   _tab;
    BOOL                  _dark;
    int                   _accentIdx;
    int                   _stylePresetIdx; /* 0 = Default Light/Dark, 1..6 = MfStylePresetId + 1 */
    BOOL                  _useOklchSeed;   /* v5.0 OKLCH Live Seed Theme active */
    float                 _oklchHue;       /* 0..360 deg */
    float                 _oklchChroma;    /* 0.04..0.24 */
    int                   _oklchWheelStyle;/* 0=Disc, 1=Ring+Swatch, 2=Annular */
    BOOL                  _draggingOklchWheel;
    MfRect                _oklchWheelRect;
    BOOL                  _drawerOpen;
    BOOL                  _modalOpen;
    BOOL                  _paletteOpen;
    BOOL                  _perfHudOpen;
    BOOL                  _soundEnabled;
    BOOL                  _force120Hz;
    MfFrameProfiler       _profiler;
    MfCommandPaletteState _paletteState;

    /* Tab 0: Motion & Physics */
    float           _springOmega;
    float           _springZeta;
    MfSpring1D      _spring1D;
    float           _spring1DTarget;
    MfSpring2D      _spring2D;
    float           _spring2DTx;
    float           _spring2DTy;
    float           _batchX[4];
    float           _batchV[4];
    float           _batchTargets[4];
    int             _easeIdx;
    MfTimeline      _timeline;
    uint32_t        _loopTweenId;
    uint32_t        _staggerIds[6];
    MfScrollPhysics _scrollPhys;
    MfRect          _scrollDemoCardRect;
    BOOL            _scrollDemoTouching;
    BOOL            _scrollDemoLatched;
    MfShake         _motionShake;
    MfRipplePool    _ripples;
    MfParticlePool  _particles;
    StudioXpbdLab   _xpbdLab;
    MfRect          _xpbdStageRect;

    /* Tab 1: GPU Materials & Shaders (13 Modes + MFMetalStats) */
    float          _matRadius;
    float          _matRingProg;
    float          _matElev;
    float          _gridSpacing;
    int            _gridStyle;
    float          _shaderPhase;
    float          _flowSpeed;
    float          _lineThick;
    MfParticlePool _gpuParticles;
    MfRingBuf      _frameRing;
    float          _frameHistory[32];
    int            _frameHistCount;
    uint32_t       _frameSampleSeq;

    /* Tab 2: UTF-8, Split-Pane, 100k VirtualList & Layout */
    int              _utf8PresetIdx;
    MfTextInputState _utf8Input;
    size_t           _utf8CaretByte;
    float            _utf8MaxClusters;
    float            _splitRatio;
    MfScrollView     _vlistScroll;
    int32_t          _vlistSelected;
    int              _layoutMode;
    float            _layoutGap;
    float            _layoutGridCols;
    StudioUndoStack  _undoStack;

    /* Tab 3: NEON SIMD, Math, Guard-Canaried SlabPool, Interner, MPSC & ParallelFor */
    StudioSimdState    _simd;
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
    MfFrameArena            _frameArena;
    StudioSlabTracker       _slab;
    StudioSmallBlockTracker _sbPool;
    char                    _slabStatus[112];
    MfStringInterner  *_interner;
    uint32_t           _internDedupHits;
    uint32_t           _internLastId;
    uint32_t           _internTokenSeq;
    char               _internLastStr[40];
    MfEventRing       *_eventRing;
    MfMpscQueue       *_mpscQueue;
    MfJobPool         *_jobPool;
    StudioTripleBuffer _tripleBuf;
    float              _benchBars[5];
    float              _benchSpscMops;
    float              _benchMpscMops;
    float              _benchParForMs;
    uint64_t           _benchParChecksum;
    uint64_t           _benchMpscTotal;

    /* Tab 4: Pro Audio Studio (64-Band FFT, Oscilloscope, Instruments, WAV Bank, 4-Bus FX) & UI Kit */
    int            _synthWave;
    int            _lastNoteIdx;
    float          _synthCutoff;
    float          _synthAttackMs;
    float          _synthReleaseMs;
    float          _delayMs;
    float          _delayFeedback;
    float          _delayWet;
    float          _reverbRoom;
    float          _reverbWet;
    float          _eqLowDb;
    float          _eqMidDb;
    float          _eqHighDb;
    BOOL           _compEnabled;
    float          _audioGain;
    int            _lastSfx;
    MfSampleHandle _demoSample;
    size_t         _demoSampleBytes;
    uint32_t       _demoSampleFrames;
    uint32_t       _demoSampleCh;
    float          _samplePitch;
    char           _clipboardPreview[96];
    char           _ioStatus[96];
    BOOL           _kitToggle;
    BOOL           _kitAccordion;
    float          _kitProgress;
    float          _kitSpark[14];
    float          _kitBars[5];

    /* v3.0 Global Reactive Signal Store & Context-Scoped Chord Keymap */
    StudioReactiveState _reactive;
    MfKeymap            _keymap;

    /* Tab 5: IDE & v3 (120Hz GPU Code Editor, 2-Pass Flexbox, Dual-Kawase Blur & Glyph Atlas) */
    MfTextBuffer       *_codeBuf;
    MfScrollView        _codeScroll;
    int                 _codeLangIdx;
    BOOL                _codeFocused;
    BOOL                _codeStress10k;
    uint32_t            _codeUndoDepth;
    float               _ideSplitRatio;
    int                 _flexDir;      /* 0=Row, 1=Column */
    int                 _flexJustify;  /* 0=Start, 1=Between, 2=Evenly */
    int                 _flexWrap;     /* 0=NoWrap, 1=Wrap */
    float               _flexSolveUs;

    /* Tab 6 (Tab 7 in UI): v4.0 SVGs & Graphs (100k LTTB, OHLC, Donut, Node-Graph & SVG Gallery) */
    float              *_lttbRaw;
    float              *_lttbAvg;
    uint32_t            _lttbSeed;
    MfOhlcBar           _ohlcBars[STUDIO_OHLC_COUNT];
    uint32_t            _ohlcSeed;
    MfNodeGraph         _nodeGraph;
    MfSvgDoc            _emblemDoc;
    BOOL                _svgStrokeIcons;

    /* Tab 7 (Tab 8 in UI): Native GPU Drawing Canvas Studio */
    BOOL                 _resourcesInitialized;
    MfCanvas            *_canvas;
    MfCanvasBrush        _canvasBrush;
    BOOL                 _canvasShowGrid;
    int                  _canvasColorIdx;
    MfCanvasWidgetResult _canvasLastResult;

    /* Tab 8 (Tab 9 in UI): Zero-GC HTML + CSS Grid Web UI Studio */
    StudioWebUIController *_webUi;
}

/* =========================================================================
 * Deterministic PRNG & Subsystem Helpers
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

- (void)syncActiveTheme {
    if (_useOklchSeed) {
        MfStylePresetId basePreset = (_stylePresetIdx > 0 && _stylePresetIdx <= MF_STYLE_PRESET_COUNT)
            ? (MfStylePresetId)(_stylePresetIdx - 1)
            : MF_STYLE_LIQUID_GLASS;
        MfThemeSpec spec = mf_style_from_oklch_seed(_oklchHue, _oklchChroma, _dark ? true : false, basePreset);
        [_ui applyThemeSpec:spec];
    } else if (_stylePresetIdx > 0 && _stylePresetIdx <= MF_STYLE_PRESET_COUNT) {
        [_ui applyStylePreset:(MfStylePresetId)(_stylePresetIdx - 1)];
        _dark = _ui.theme.dark;
    } else {
        _ui.theme = _dark ? mf_theme_dark(kAccentPalette[_accentIdx])
                          : mf_theme_light(kAccentPalette[_accentIdx]);
        if (self.gfx) self.gfx.clearColor = _ui.theme.bg;
    }
}

- (void)updateOklchWheelFromPoint:(NSPoint)pt {
    if (_oklchWheelRect.w <= 8.0f || _oklchWheelRect.h <= 8.0f) return;
    float cx = _oklchWheelRect.x + _oklchWheelRect.w * 0.5f;
    float cy = _oklchWheelRect.y + _oklchWheelRect.h * 0.5f;
    float dx = (float)pt.x - cx;
    float dy = (float)pt.y - cy;
    float maxR = fminf(_oklchWheelRect.w, _oklchWheelRect.h) * 0.5f - 1.5f;
    float dist = sqrtf(dx * dx + dy * dy);
    float angDeg = atan2f(dy, dx) * (180.0f / 3.14159265f);
    if (angDeg < 0.0f) angDeg += 360.0f;
    _oklchHue = fmodf(angDeg, 360.0f);
    if (_oklchWheelStyle == 0 && maxR > 1.0f) {
        float normR = fmaxf(0.0f, fminf(1.0f, dist / maxR));
        _oklchChroma = fmaxf(0.04f, fminf(0.24f, 0.04f + normR * 0.20f));
    }
    _useOklchSeed = YES;
    [self syncActiveTheme];
}

- (void)selectStylePresetIndex:(int)idx showToast:(BOOL)showToast {
    _useOklchSeed = NO;
    _stylePresetIdx = (idx >= 0 && idx <= MF_STYLE_PRESET_COUNT) ? idx : 0;
    [self syncActiveTheme];
    if (showToast && _ui) {
        char msg[80];
        snprintf(msg, sizeof(msg), "Any-Style Preset: %s", kStylePresetLabels[_stylePresetIdx]);
        [_ui pushToast:msg accentHex:kAccentPalette[_accentIdx] duration:2.0f];
    }
}

- (void)applyDelayParams {
    mf_audio_set_delay(_delayMs, _delayFeedback, _delayWet);
}

- (void)applyAudioFxRack {
    mf_audio_set_reverb(_reverbRoom, 0.35f, _reverbWet);
    mf_audio_set_eq(_eqLowDb, _eqMidDb, _eqHighDb);
    mf_audio_set_delay(_delayMs, _delayFeedback, _delayWet);
    if (_compEnabled) {
        mf_audio_set_compressor(-14.0f, 4.0f, 8.0f, 120.0f, 2.5f);
    } else {
        mf_audio_set_compressor(0.0f, 1.0f, 10.0f, 100.0f, 0.0f);
    }
}

- (void)reloadDemoWavSample {
    if (mf_audio_sample_is_valid(_demoSample)) {
        mf_audio_sample_release(_demoSample);
        _demoSample = (MfSampleHandle){ 0, 0 };
    }
    size_t need = 0;
    (void)mf_audio_generate_demo_wav(NULL, 0, &need);
    if (need > 0) {
        uint8_t *wavBuf = (uint8_t *)malloc(need);
        if (wavBuf) {
            size_t written = 0;
            if (mf_audio_generate_demo_wav(wavBuf, need, &written) && written > 0) {
                _demoSample = mf_audio_sample_load_wav(wavBuf, written);
                _demoSampleBytes = written;
                _demoSampleFrames = 0;
                _demoSampleCh = 0;
                mf_audio_sample_info(_demoSample, &_demoSampleFrames, &_demoSampleCh);
            }
            free(wavBuf);
        }
    }
}

- (void)triggerKarplusChord {
    static const float kNotes[4] = { 55.0f, 62.0f, 67.0f, 71.0f };
    static const float kPans[4]  = { -0.55f, -0.18f, 0.18f, 0.55f };
    for (int i = 0; i < 4; i++) {
        mf_audio_play_pluck(kNotes[i], 0.992f, 0.78f, kPans[i], _audioGain * 0.52f);
    }
}

- (void)triggerFmRhodesChord {
    static const float kNotes[4] = { 60.0f, 64.0f, 67.0f, 71.0f };
    static const float kPans[4]  = { -0.48f, -0.16f, 0.16f, 0.48f };
    for (int i = 0; i < 4; i++) {
        mf_audio_play_fm(kNotes[i], 2.0f, 3.2f, 1.15f, kPans[i], _audioGain * 0.42f);
    }
}

- (void)triggerSupersawChord {
    static const float kNotes[3] = { 48.0f, 55.0f, 64.0f };
    static const float kPans[3]  = { -0.45f, 0.0f, 0.45f };
    for (int i = 0; i < 3; i++) {
        mf_audio_play_pad(kNotes[i], 14.0f, fmaxf(900.0f, _synthCutoff), 0.08f, 0.55f, kPans[i], _audioGain * 0.36f);
    }
}

- (void)primeProAudioStudioOffline {
    [self applyAudioFxRack];
    mf_audio_set_master_gain(_audioGain);
    mf_audio_reset_voices();
    mf_audio_play_pluck(52.0f, 0.994f, 0.86f, -0.55f, 0.62f);
    mf_audio_play_pluck(64.0f, 0.994f, 0.84f,  0.55f, 0.58f);
    mf_audio_play_fm(60.0f, 2.0f, 3.8f, 1.4f, -0.25f, 0.48f);
    mf_audio_play_fm(71.0f, 3.0f, 4.2f, 1.2f,  0.25f, 0.44f);
    mf_audio_play_pad(48.0f, 16.0f, 3600.0f, 0.01f, 0.7f, 0.0f, 0.34f);
    if (mf_audio_sample_is_valid(_demoSample)) {
        mf_audio_sample_play(_demoSample, MF_AUDIO_BUS_MUSIC, 0.55f, 0.0f, _samplePitch, false);
    }
    mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.15f);
    /* Render 4 blocks offline so FFT 64-band spectrum, oscilloscope & MUSIC/SFX/MASTER bus meters are vibrant */
    float tmpL[512], tmpR[512];
    for (int b = 0; b < 4; b++) {
        mf_audio_render_offline(tmpL, tmpR, 512);
    }
}

- (void)playMidiNoteAtIndex:(int)idx {
    if (idx < 0 || idx >= 8) return;
    _lastNoteIdx = idx;
    float pan = ((float)idx / 7.0f) * 1.4f - 0.7f;
    mf_audio_play_note(kNoteMidi[idx], (MfWaveKind)_synthWave,
                       _synthAttackMs * 0.001f, 0.14f, 0.58f, _synthReleaseMs * 0.001f,
                       0.26f, _audioGain * 0.48f, pan, _synthCutoff);
}

- (void)playMaj9ChordWithOfflinePrime:(BOOL)primeScope {
    static const int kChord[5] = { 60, 64, 67, 71, 74 };
    static const float kPans[5] = { -0.65f, -0.32f, 0.0f, 0.32f, 0.65f };
    [self applyAudioFxRack];
    if (primeScope) mf_audio_reset_voices();
    float noteGain = primeScope ? 0.56f : (_audioGain * 0.28f);
    for (int i = 0; i < 5; i++) {
        mf_audio_play_note(kChord[i], (MfWaveKind)_synthWave,
                           _synthAttackMs * 0.001f, 0.12f, 0.78f, _synthReleaseMs * 0.001f,
                           0.40f, noteGain, kPans[i], _synthCutoff);
    }
    _lastNoteIdx = 2;
    if (primeScope) {
        mf_audio_play_pluck(64.0f, 0.992f, 0.80f, -0.35f, 0.45f);
        mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.2f);
        /* Render 3 blocks offline so headless snapshots show authentic stereo synth waveform, FFT & VU peaks */
        float tmpL[512], tmpR[512];
        for (int b = 0; b < 3; b++) {
            mf_audio_render_offline(tmpL, tmpR, 512);
        }
    }
}

- (void)refreshSlabStatus:(const char *)prefix {
    MfSlabStats st = mf_slab_pool_stats(_slab.pool);
    bool ok = mf_slab_pool_verify(_slab.pool);
    if (prefix && *prefix) {
        snprintf(_slabStatus, sizeof(_slabStatus), "%s · Live %u/%u · UAF %llu · Canaries %s",
                 prefix, st.live_count, st.capacity,
                 (unsigned long long)st.rejected_frees, ok ? "OK" : "FAIL");
    } else {
        snprintf(_slabStatus, sizeof(_slabStatus), "Live %u/%u · Peak %u · UAF Blocked %llu · Canaries %s",
                 st.live_count, st.capacity, st.peak_count,
                 (unsigned long long)st.rejected_frees, ok ? "OK" : "FAIL");
    }
}

- (void)internSampleToken:(BOOL)duplicate {
    if (!_interner) return;
    static const char *kVocab[8] = {
        "sdf_aurora", "neon_cull", "oklab_mix", "virtual_row",
        "slab_canary", "mpsc_bus", "svf_lowpass", "perf_hud"
    };
    char buf[40];
    if (duplicate && _internLastStr[0] != '\0') {
        snprintf(buf, sizeof(buf), "%s", _internLastStr);
    } else {
        uint32_t seq = _internTokenSeq++;
        if (seq < 8) snprintf(buf, sizeof(buf), "%s", kVocab[seq]);
        else snprintf(buf, sizeof(buf), "sym_%03u", seq);
    }
    uint32_t before = mf_intern_count(_interner);
    uint32_t id = mf_intern_str(_interner, buf, strlen(buf));
    uint32_t after = mf_intern_count(_interner);
    if (id != MF_INTERN_INVALID) {
        if (after == before) _internDedupHits++;
        _internLastId = id;
        size_t outLen = 0;
        const char *got = mf_intern_get(_interner, id, &outLen);
        snprintf(_internLastStr, sizeof(_internLastStr), "%s", got ? got : buf);
    }
}

- (void)runV2BenchmarkSuite {
    /* 1. NEON SIMD benchmark */
    studio_simd_run(&_simd);

    /* 2. SPSC Ring push/pop burst */
    const int spscN = 16384;
    double t0 = studio_now_sec();
    for (int i = 0; i < spscN; i++) {
        MfEvent ev = { .kind = 1, .arg_u32 = (uint32_t)i, .arg_f32 = (float)i * 0.1f, .timestamp_sec = t0 };
        mf_event_ring_push(_eventRing, ev);
        MfEvent out;
        mf_event_ring_pop(_eventRing, &out);
    }
    double t1 = studio_now_sec();
    _benchSpscMops = (float)((double)(spscN * 2) / fmax(1e-6, t1 - t0) / 1e6);

    /* 3. Lock-Free Multi-Producer Vyukov MPSC Queue across 4 workers */
    StudioMpscProducerCtx pctx[4];
    double t2 = studio_now_sec();
    for (int w = 0; w < 4; w++) {
        pctx[w].queue = _mpscQueue;
        pctx[w].producer_id = (uint32_t)w;
        pctx[w].count = 128;
        atomic_init(&pctx[w].pushed, 0);
        mf_jobpool_submit(_jobPool, studio_mpsc_producer_job, &pctx[w]);
    }
    mf_jobpool_wait_idle(_jobPool);
    uint32_t popped = 0;
    MfMpscMsg msg;
    while (mf_mpsc_pop(_mpscQueue, &msg)) popped++;
    double t3 = studio_now_sec();
    _benchMpscTotal += popped;
    _benchMpscMops = (float)((double)(popped * 2) / fmax(1e-6, t3 - t2) / 1e6);

    /* 4. Zero-allocation stack-synchronized mf_job_pool_parallel_for */
    StudioParallelForCtx pfCtx;
    atomic_init(&pfCtx.sum, 0);
    pfCtx.salt = 0x2026u + (uint32_t)_tripleBuf.consume_count;
    double t4 = studio_now_sec();
    mf_job_pool_parallel_for(_jobPool, 65536, 2048, studio_parallel_for_kernel, &pfCtx);
    double t5 = studio_now_sec();
    _benchParForMs = (float)((t5 - t4) * 1000.0);
    _benchParChecksum = atomic_load(&pfCtx.sum);

    /* 5. TripleBuffer lock-free snapshot handoff */
    for (int i = 0; i < 512; i++) {
        StudioTelemetrySnap s = { .frame_id = (uint64_t)i, .metric_ms = _benchParForMs, .events_processed = popped };
        studio_tb_publish(&_tripleBuf, s);
        StudioTelemetrySnap out;
        studio_tb_consume(&_tripleBuf, &out);
    }

    _benchBars[0] = fminf(100.0f, fmaxf(25.0f, log2f(1.0f + _benchSpscMops) * 11.5f));
    _benchBars[1] = fminf(100.0f, fmaxf(22.0f, log2f(1.0f + _benchMpscMops) * 14.0f));
    _benchBars[2] = fminf(100.0f, fmaxf(28.0f, 82.0f - _benchParForMs * 42.0f));
    _benchBars[3] = fminf(100.0f, fmaxf(38.0f, 95.0f - _simd.radix_us * 0.35f)); /* O(N) Radix 4K */
    _benchBars[4] = fminf(100.0f, fmaxf(44.0f, 98.0f - _simd.asm_minmax_us * 6.0f)); /* ARM64 ASM */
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

- (MfSyntaxLang)currentCodeLang {
    switch (_codeLangIdx) {
        case 0:  return MF_LANG_ZIG;
        case 1:  return MF_LANG_C_OBJC;
        case 2:  return MF_LANG_JSON;
        case 3:  return MF_LANG_MARKDOWN;
        default: return MF_LANG_ZIG;
    }
}

- (void)loadCodeLangIndex:(int)idx {
    _codeLangIdx = (idx >= 0 && idx < 4) ? idx : 0;
    _codeStress10k = NO;
    _codeUndoDepth = 0;
    if (_codeBuf) {
        studio_load_code_sample(_codeBuf, [self currentCodeLang]);
    }
    mf_scroll_view_scroll_to(&_codeScroll, 0.0f, 0.0f, false);
}

- (void)loadCode10kStress {
    if (!_codeBuf) return;
    _codeLangIdx = 0;
    _codeStress10k = YES;
    _codeUndoDepth = 0;
    studio_populate_10k_zig(_codeBuf);
    mf_scroll_view_scroll_to(&_codeScroll, 0.0f, 0.0f, false);
    [_ui pushToast:"Loaded 10,000 Zig lines (O(1) 120Hz render)" accentHex:0x10B981 duration:2.2f];
}

- (void)handleKeymapAction:(uint32_t)act {
    switch ((StudioKeyAction)act) {
        case STUDIO_ACT_TOGGLE_THEME:
            _stylePresetIdx = 0;
            _dark = !_dark;
            [self syncActiveTheme];
            studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
            [_ui pushToast:(_dark ? "Chord ⌘K ⌘T · Dark Theme" : "Chord ⌘K ⌘T · Light Theme")
                 accentHex:kAccentPalette[_accentIdx] duration:2.0f];
            break;
        case STUDIO_ACT_TOGGLE_HUD:
            _perfHudOpen = !_perfHudOpen;
            [_ui pushToast:(_perfHudOpen ? "Chord ⌘K ⌘H · PerfHUD ON" : "Chord ⌘K ⌘H · PerfHUD OFF")
                 accentHex:0x10B981 duration:2.0f];
            break;
        case STUDIO_ACT_JUMP_IDE:
            _tab = 5;
            studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
            [_ui pushToast:"Chord ⌘K ⌘E · IDE & v3 Tab" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
            break;
        case STUDIO_ACT_JUMP_GRAPHS:
            _tab = 6;
            studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
            [_ui pushToast:"Chord ⌘K ⌘G · SVGs & Graphs Tab" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
            break;
        case STUDIO_ACT_JUMP_CANVAS:
            _tab = 7;
            studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
            [_ui pushToast:"Chord ⌘K ⌘C · Native GPU Canvas" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
            break;
        case STUDIO_ACT_CYCLE_STYLE:
            [self selectStylePresetIndex:((_stylePresetIdx + 1) % (MF_STYLE_PRESET_COUNT + 1)) showToast:YES];
            break;
        case STUDIO_ACT_TOGGLE_OKLCH:
            _useOklchSeed = !_useOklchSeed;
            [self syncActiveTheme];
            [_ui pushToast:(_useOklchSeed ? "Chord ⌘K ⌘O · OKLCH Seed Theme ON" : "Chord ⌘K ⌘O · OKLCH Seed OFF")
                 accentHex:0x10B981 duration:2.0f];
            break;
        case STUDIO_ACT_OPEN_PALETTE:
            _paletteOpen = !_paletteOpen;
            break;
        case STUDIO_ACT_TAB_1: _tab = 0; break;
        case STUDIO_ACT_TAB_2: _tab = 1; break;
        case STUDIO_ACT_TAB_3: _tab = 2; break;
        case STUDIO_ACT_TAB_4: _tab = 3; break;
        case STUDIO_ACT_TAB_5: _tab = 4; break;
        case STUDIO_ACT_TAB_6: _tab = 5; break;
        case STUDIO_ACT_TAB_7: _tab = 6; break;
        case STUDIO_ACT_TAB_8: _tab = 7; break;
        case STUDIO_ACT_TAB_9: _tab = 8; break;
        case STUDIO_ACT_LOAD_10K_ZIG:
            [self loadCode10kStress];
            break;
        default:
            break;
    }
    studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
}

- (void)executeCommand:(int)idx {
    switch (idx) {
        case 0: _tab = 0; [_ui pushToast:"Switched to Motion & Physics" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 1: _tab = 1; [_ui pushToast:"Switched to GPU & Shaders (13 SDF)" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 2: _tab = 2; [_ui pushToast:"Switched to UTF-8 & 100k VirtualList" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 3: _tab = 3; [_ui pushToast:"Switched to SIMD, SlabPool & MPSC" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 4: _tab = 4; [_ui pushToast:"Switched to Pro Audio Studio & UI" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 5: _tab = 5; [_ui pushToast:"Switched to IDE & v3 (Beyond GPUI)" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 6: _tab = 6; [_ui pushToast:"Switched to SVGs & Graphs (v4.0)" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 7: _tab = 7; [_ui pushToast:"Switched to Native GPU Canvas" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 8: _tab = 8; [_ui pushToast:"Switched to Zero-GC HTML+CSS Web UI" accentHex:kAccentPalette[_accentIdx] duration:1.8f]; break;
        case 9:  [self selectStylePresetIndex:((_stylePresetIdx + 1) % (MF_STYLE_PRESET_COUNT + 1)) showToast:YES]; break;
        case 10: [self selectStylePresetIndex:0 showToast:YES]; break;
        case 11: [self selectStylePresetIndex:1 showToast:YES]; break;
        case 12: [self selectStylePresetIndex:2 showToast:YES]; break;
        case 13: [self selectStylePresetIndex:3 showToast:YES]; break;
        case 14: [self selectStylePresetIndex:4 showToast:YES]; break;
        case 15: [self selectStylePresetIndex:5 showToast:YES]; break;
        case 16: [self selectStylePresetIndex:6 showToast:YES]; break;
        case 17:
            _stylePresetIdx = 0;
            _dark = !_dark;
            [self syncActiveTheme];
            [_ui pushToast:(_dark ? "Dark Theme Active" : "Light Theme Active") accentHex:kAccentPalette[_accentIdx] duration:2.0f];
            break;
        case 18:
            _perfHudOpen = !_perfHudOpen;
            [_ui pushToast:(_perfHudOpen ? "PerfHUD Overlay Enabled" : "PerfHUD Hidden") accentHex:0x10B981 duration:2.0f];
            break;
        case 19:
            _ui.highContrast = !_ui.highContrast;
            [_ui pushToast:(_ui.highContrast ? "High Contrast Enabled" : "High Contrast Off") accentHex:0x8B5CF6 duration:2.0f];
            break;
        case 20:
            _ui.reducedMotion = !_ui.reducedMotion;
            [_ui pushToast:(_ui.reducedMotion ? "Reduced Motion Enabled" : "Full 120Hz Springs") accentHex:0x0284C7 duration:2.0f];
            break;
        case 21:
            [self triggerKarplusChord];
            [self triggerFmRhodesChord];
            if (mf_audio_sample_is_valid(_demoSample)) {
                mf_audio_sample_play(_demoSample, MF_AUDIO_BUS_MUSIC, _audioGain * 0.65f, 0.0f, _samplePitch, false);
            }
            [_ui pushToast:"Playing Karplus-Strong + FM + WAV Jam" accentHex:0x10B981 duration:2.0f];
            break;
        case 22:
            _delayWet = (_delayWet > 0.05f) ? 0.0f : 0.38f;
            [self applyAudioFxRack];
            [_ui pushToast:(_delayWet > 0.05f ? "Stereo Ping-Pong Delay ON" : "Stereo Delay Bypassed") accentHex:0xF59E0B duration:2.0f];
            break;
        case 23:
            _tab = 3;
            [self runV2BenchmarkSuite];
            [_ui pushToast:"NEON SIMD + ParallelFor Bench Done" accentHex:0x0284C7 duration:2.2f];
            break;
        case 24:
            _drawerOpen = YES;
            break;
        case 25:
            _modalOpen = YES;
            break;
        case 26:
            _useOklchSeed = YES;
            [self syncActiveTheme];
            {
                char msg[80];
                snprintf(msg, sizeof(msg), "OKLCH Seed Theme Active (H %.0f° · C %.2f)", _oklchHue, _oklchChroma);
                [_ui pushToast:msg accentHex:0x10B981 duration:2.2f];
            }
            break;
        case 27:
            _oklchHue = fmodf(_oklchHue + 30.0f, 360.0f);
            _useOklchSeed = YES;
            [self syncActiveTheme];
            {
                char msg[80];
                snprintf(msg, sizeof(msg), "OKLCH Seed Hue -> %.0f° (C %.2f)", _oklchHue, _oklchChroma);
                [_ui pushToast:msg accentHex:0x10B981 duration:2.0f];
            }
            break;
        default:
            break;
    }
    studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
}

- (void)applyCanvasColorIndex:(int)idx {
    int cidx = (idx >= 0 && idx < 8) ? idx : 0;
    _canvasColorIdx = cidx;
    uint32_t hex = kCanvasSwatchHex[cidx];
    _canvasBrush.color[0] = ((hex >> 16) & 0xFF) / 255.0f;
    _canvasBrush.color[1] = ((hex >> 8) & 0xFF) / 255.0f;
    _canvasBrush.color[2] = (hex & 0xFF) / 255.0f;
    _canvasBrush.color[3] = 1.0f;
}

- (void)exportCanvasSvgAction {
    if (!_canvas) return;
    static char sSvgExportBuf[131072]; /* Zero-heap fixed static export buffer (128 KB) */
    size_t svgLen = 0;
    if (!mf_canvas_export_svg(_canvas, sSvgExportBuf, sizeof(sSvgExportBuf), &svgLen) || svgLen == 0) {
        [_ui pushToast:"SVG export failed or canvas empty" accentHex:0xEF4444 duration:2.0f];
        return;
    }
    bool copied = mf_clipboard_set(sSvgExportBuf);
    char savePath[512];
    memset(savePath, 0, sizeof(savePath));
    if (mf_dialog_save_file("Export Canvas as SVG", "metalforge_canvas.svg", savePath, sizeof(savePath))) {
        if (mf_file_write_atomic(savePath, sSvgExportBuf, svgLen)) {
            char msg[96];
            snprintf(msg, sizeof(msg), "Saved SVG (%zu bytes) + copied", svgLen);
            [_ui pushToast:msg accentHex:0x10B981 duration:2.5f];
        } else {
            char msg[96];
            snprintf(msg, sizeof(msg), "Copied SVG (%zu bytes) · save failed", svgLen);
            [_ui pushToast:msg accentHex:0xF59E0B duration:2.4f];
        }
    } else {
        char msg[96];
        snprintf(msg, sizeof(msg), "%s SVG (%zu bytes)", copied ? "Copied" : "Exported", svgLen);
        [_ui pushToast:msg accentHex:0x10B981 duration:2.4f];
    }
}

- (void)initState {
    mf_safety_reset();
    _tab = 0;
    _dark = NO;
    _accentIdx = 0;
    _stylePresetIdx = 0;
    _useOklchSeed = NO;
    _oklchHue = 166.0f;
    _oklchChroma = 0.18f;
    _oklchWheelStyle = 0;
    _draggingOklchWheel = NO;
    _oklchWheelRect = (MfRect){ 0, 0, 0, 0 };
    _drawerOpen = NO;
    _modalOpen = NO;
    _paletteOpen = NO;
    _perfHudOpen = NO;
    _soundEnabled = YES;
    _force120Hz = NO;
    mf_profiler_init(&_profiler);
    memset(&_paletteState, 0, sizeof(_paletteState));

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
    _scrollDemoTouching = NO;
    _scrollDemoLatched = NO;
    memset(&_motionShake, 0, sizeof(_motionShake));
    mf_ripples_init(&_ripples);
    mf_particles_init(&_particles, 2026);
    studio_xpbd_reset(&_xpbdLab, true);
    studio_xpbd_impulse_chain(&_xpbdLab, -220.0f, -40.0f);
    for (int i = 0; i < 12; i++) studio_xpbd_step(&_xpbdLab, 1.0f / 60.0f, false, 0.0f, 0.0f);
    _xpbdStageRect = (MfRect){ 0, 0, 0, 0 };

    /* Tab 1 */
    _matRadius = 11.0f;
    _matRingProg = 0.78f;
    _matElev = 10.0f;
    _gridSpacing = 18.0f;
    _gridStyle = 1; /* Crosshair + minor blueprint lines */
    _shaderPhase = 0.85f;
    _flowSpeed = 36.0f;
    _lineThick = 2.4f;
    mf_particles_init(&_gpuParticles, 4096);
    mf_ring_init(&_frameRing, 32, 0.18f);
    _frameHistCount = 0;
    _frameSampleSeq = 0;
    for (int i = 0; i < 24; i++) {
        float sample = 0.42f + 0.10f * sinf((float)_frameSampleSeq * 0.45f);
        _frameSampleSeq++;
        mf_ring_push(&_frameRing, sample);
        _frameHistory[i] = sample;
        _frameHistCount = i + 1;
    }

    /* Tab 2 */
    memset(&_utf8Input, 0, sizeof(_utf8Input));
    [self applyUtf8Preset:0];
    _utf8MaxClusters = 14.0f;
    _splitRatio = 0.47f;
    mf_scroll_view_init(&_vlistScroll, 480.0f, 290.0f, 480.0f, 100000.0f * 32.0f);
    /* Start scrolled deep into the 100k list with fractional offset to visibly verify O(1) virtualization + scissor */
    _vlistScroll.y = 42000.0f * 32.0f + 10.0f;
    _vlistSelected = 42003;
    _layoutMode = 0;
    _layoutGap = 8.0f;
    _layoutGridCols = 3.0f;
    StudioDocState initDoc = { .score = 100, .hue_idx = 0, .pinned = true, .note = "Initial Canvas" };
    studio_undo_init(&_undoStack, initDoc);
    StudioDocState d2 = { .score = 110, .hue_idx = 1, .pinned = true, .note = "Added Aurora SDF" };
    studio_undo_push(&_undoStack, d2);
    StudioDocState d3 = { .score = 120, .hue_idx = 2, .pinned = false, .note = "Enabled 100k List" };
    studio_undo_push(&_undoStack, d3);

    /* Tab 3 */
    _mathRng = 0x51A7C0DEu;
    studio_simd_init(&_simd);
    mf_kalman_init(&_kalman, 1.5f, 9.0f, 3.0f);
    _kalmanCount = 0;
    for (int i = 0; i < 20; i++) [self stepKalmanSampleWithOutlier:(i == 9 || i == 16)];
    mf_beta_init(&_beta, 2.0f, 2.0f);
    for (int i = 0; i < 12; i++) mf_beta_observe(&_beta, (i % 4) != 0);
    [self resampleWls];

    mf_frame_arena_init(&_frameArena, 65536);
    mf_frame_arena_alloc(&_frameArena, 12288, 64);

    studio_slab_init(&_slab);
    studio_slab_alloc(&_slab, "Mesh",   0x0284C7, NULL);
    studio_slab_alloc(&_slab, "Glyph",  0x10B981, NULL);
    studio_slab_alloc(&_slab, "Audio",  0x8B5CF6, NULL);
    studio_slab_alloc(&_slab, "Shader", 0xF59E0B, NULL);
    MfSlabHandle freedH;
    if (studio_slab_free_first(&_slab, &freedH)) {
        /* Trigger one stale free to demonstrate deterministic UAF rejection counter */
        (void)mf_slab_pool_free(_slab.pool, freedH);
    }
    [self refreshSlabStatus:NULL];

    studio_sb_init(&_sbPool);
    for (int i = 0; i < 4; i++) studio_sb_alloc_next(&_sbPool);

    _interner = mf_intern_create(4096, 64);
    _internDedupHits = 0;
    _internLastId = 0;
    _internTokenSeq = 0;
    _internLastStr[0] = '\0';
    for (int i = 0; i < 5; i++) [self internSampleToken:NO];
    [self internSampleToken:YES];

    _eventRing = mf_event_ring_create();
    _mpscQueue = mf_mpsc_create();
    _jobPool = mf_jobpool_create(4);
    studio_tb_init(&_tripleBuf);
    [self runV2BenchmarkSuite];

    /* Tab 4: Pro Audio Studio */
    _synthWave = MF_WAVE_SAW;
    _lastNoteIdx = 2;
    _synthCutoff = 2600.0f;
    _synthAttackMs = 12.0f;
    _synthReleaseMs = 260.0f;
    _delayMs = 220.0f;
    _delayFeedback = 0.40f;
    _delayWet = 0.28f;
    _reverbRoom = 0.72f;
    _reverbWet = 0.28f;
    _eqLowDb = 2.5f;
    _eqMidDb = -0.5f;
    _eqHighDb = 3.0f;
    _compEnabled = YES;
    _audioGain = 0.80f;
    _lastSfx = 4;
    _demoSample = (MfSampleHandle){ 0, 0 };
    _demoSampleBytes = 0;
    _demoSampleFrames = 0;
    _demoSampleCh = 0;
    _samplePitch = 1.00f;
    mf_audio_set_master_gain(_audioGain);
    [self applyAudioFxRack];
    [self reloadDemoWavSample];

    snprintf(_clipboardPreview, sizeof(_clipboardPreview), "Ready · Click Copy or Paste");
    snprintf(_ioStatus, sizeof(_ioStatus), "Atomic temp+rename ready");
    _kitToggle = YES;
    _kitAccordion = YES;
    _kitProgress = 0.74f;
    float ks[14] = { 32, 40, 38, 52, 49, 64, 71, 68, 79, 84, 81, 90, 94, 97 };
    memcpy(_kitSpark, ks, sizeof(ks));
    float kb[5] = { 62, 84, 55, 92, 78 };
    memcpy(_kitBars, kb, sizeof(kb));

    /* v3.0 Reactive Signal Store, Chord Keymap & IDE Tab State */
    studio_reactive_init(&_reactive, _dark ? true : false, _tab, _accentIdx);
    studio_keymap_setup(&_keymap);

    _codeBuf = mf_textbuf_create(MF_TEXTBUF_DEFAULT_CAPACITY);
    memset(&_codeScroll, 0, sizeof(_codeScroll));
    mf_scroll_view_init(&_codeScroll, 540.0f, 520.0f, 540.0f, 640.0f);
    _codeLangIdx = 0;
    _codeFocused = NO;
    _codeStress10k = NO;
    _codeUndoDepth = 0;
    [self loadCodeLangIndex:0];

    _ideSplitRatio = 0.565f;
    _flexDir = 0;      /* Row */
    _flexJustify = 2;  /* Evenly */
    _flexWrap = 1;     /* Wrap */
    _flexSolveUs = 1.4f;

    /* Tab 6 (Tab 7 in UI): v4.0 SVGs & Graphs */
    _lttbSeed = 4040u;
    _lttbRaw = (float *)malloc((size_t)STUDIO_LTTB_COUNT * sizeof(float));
    _lttbAvg = (float *)malloc((size_t)STUDIO_LTTB_COUNT * sizeof(float));
    studio_generate_lttb_telemetry(_lttbRaw, _lttbAvg, STUDIO_LTTB_COUNT, _lttbSeed);
    _ohlcSeed = 777u;
    studio_generate_ohlc(_ohlcBars, STUDIO_OHLC_COUNT, _ohlcSeed);
    studio_setup_audio_node_graph(&_nodeGraph);
    studio_parse_emblem_svg(&_emblemDoc);
    _svgStrokeIcons = NO;

    /* Tab 7 (Tab 8 in UI): Native GPU Drawing Canvas Studio */
    _canvas = mf_canvas_create();
    if (_canvas) {
        mf_canvas_seed_demo(_canvas);
        MfCanvasCamera cam = mf_canvas_get_camera(_canvas);
        cam.zoom = 1.12f;
        mf_canvas_set_camera(_canvas, cam);
    }
    _canvasBrush = mf_canvas_default_brush(MF_CANVAS_TOOL_PEN);
    _canvasBrush.size = 7.0f;
    _canvasBrush.opacity = 1.0f;
    _canvasBrush.smoothing = 0.35f;
    _canvasBrush.pressure_sensitivity = 0.85f;
    _canvasBrush.filled = false;
    _canvasBrush.layer_idx = (uint8_t)(_canvas ? mf_canvas_get_active_layer(_canvas) : 1u);
    _canvasShowGrid = YES;
    [self applyCanvasColorIndex:0];
    memset(&_canvasLastResult, 0, sizeof(_canvasLastResult));
    _resourcesInitialized = YES;
}

- (void)cleanupResources {
    if (!_resourcesInitialized) return;
    _resourcesInitialized = NO;
    if (mf_audio_sample_is_valid(_demoSample)) {
        mf_audio_sample_release(_demoSample);
        _demoSample = (MfSampleHandle){ 0, 0 };
    }
    if (_lttbRaw) { free(_lttbRaw); _lttbRaw = NULL; }
    if (_lttbAvg) { free(_lttbAvg); _lttbAvg = NULL; }
    mf_frame_arena_destroy(&_frameArena);
    studio_slab_destroy(&_slab);
    studio_sb_destroy(&_sbPool);
    if (_interner)  { mf_intern_destroy(_interner);       _interner  = NULL; }
    if (_eventRing) { mf_event_ring_destroy(_eventRing);  _eventRing = NULL; }
    if (_mpscQueue) { mf_mpsc_destroy(_mpscQueue);        _mpscQueue = NULL; }
    if (_jobPool)   { mf_jobpool_destroy(_jobPool);       _jobPool   = NULL; }
    if (_codeBuf)   { mf_textbuf_destroy(_codeBuf);       _codeBuf   = NULL; }
    if (_canvas)    { mf_canvas_destroy(_canvas);         _canvas    = NULL; }
    if (_webUi)     { [_webUi cleanup];                   _webUi     = nil;  }
}

- (void)dealloc {
    [self cleanupResources];
}

/* =========================================================================
 * Tab 0: Motion & Physics (+ v5.0 XPBD Elastic Chain, 2D BVH & Convex Hull)
 * ========================================================================= */
- (BOOL)drawMotionTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    BOOL anim = !_ui.reducedMotion;
    MfRect topRow = mf_rect_split_top(&area, 342.0f, 12.0f);
    MfRect botRow = area;
    float halfW[2] = { 1.0f, 1.0f };
    float botW[3]  = { 1.38f, 0.81f, 0.81f };
    MfRect topCols[2], botCols[3];
    mf_layout_hstack(topRow, halfW, 2, 14.0f, topCols);
    mf_layout_hstack(botRow, botW,  3, 12.0f, botCols);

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
    if (!_scrollDemoTouching && mf_scroll_step(&_scrollPhys, dt)) anim = YES;
    if (mf_shake_step(&_motionShake, dt)) anim = YES;
    if (mf_ripples_step(&_ripples, dt)) anim = YES;
    if (mf_particles_step(&_particles, dt)) anim = YES;

    /* --- Card 0A: Analytical 1D/2D Springs & 4-Wide NEON Batch --- */
    [_ui card:mf_r4(topCols[0]) title:"Analytical 1D/2D Springs & 4-Wide NEON Batch" elevation:9.0f];
    MfRect c0 = mf_rect_pad(topCols[0], (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });

    MfRect presetRow = mf_rect_split_top(&c0, 26.0f, 7.0f);
    float pW[4] = { 1, 1, 1, 1 };
    MfRect pBtns[4];
    mf_layout_hstack(presetRow, pW, 4, 8.0f, pBtns);
    if ([_ui button:"Underdamped" rect:mf_r4(pBtns[0]) variant:MF_BTN_SECONDARY]) { _springOmega = 24.0f; _springZeta = 0.45f; }
    if ([_ui button:"Critical"    rect:mf_r4(pBtns[1]) variant:MF_BTN_SECONDARY]) { _springOmega = 28.0f; _springZeta = 1.00f; }
    if ([_ui button:"Overdamped"  rect:mf_r4(pBtns[2]) variant:MF_BTN_SECONDARY]) { _springOmega = 20.0f; _springZeta = 1.45f; }
    if ([_ui button:"Bounce All"  rect:mf_r4(pBtns[3]) variant:MF_BTN_PRIMARY]) {
        _spring1DTarget = (_spring1DTarget > 0.5f) ? 0.14f : 0.86f;
        _spring2DTx = (_spring2DTx > 0.5f) ? 0.22f : 0.78f;
        _spring2DTy = (_spring2DTy > 0.5f) ? 0.28f : 0.74f;
        for (int i = 0; i < 4; i++) _batchTargets[i] = 1.0f - _batchTargets[i];
        anim = YES;
    }

    MfRect slRow = mf_rect_split_top(&c0, 36.0f, 7.0f);
    MfRect slCols[2];
    mf_layout_hstack(slRow, halfW, 2, 12.0f, slCols);
    [_ui slider:"Omega (rad/s)" id:"mot_om" rect:mf_r4(slCols[0]) value:&_springOmega min:8.0f max:48.0f format:"%.0f"];
    [_ui slider:"Damping Zeta"  id:"mot_zt" rect:mf_r4(slCols[1]) value:&_springZeta  min:0.20f max:1.60f format:"%.2f"];

    /* 1D Spring Rail + Bezier tether */
    MfRect railBox = mf_rect_split_top(&c0, 34.0f, 8.0f);
    simd_float4 railR = simd_make_float4(railBox.x, railBox.y + 16.0f, railBox.w, 8.0f);
    [ctx drawRoundedRect:railR fill:_ui.theme.pill border:_ui.theme.border radius:4.0f borderWidth:0.5f clip:mf_no_clip() overlay:NO];
    float s1c = fmaxf(0.0f, fminf(1.0f, _spring1D.x));
    float puckX = railR.x + s1c * (railR.z - 20.0f);
    float tgtX = railR.x + _spring1DTarget * (railR.z - 20.0f) + 10.0f;
    [ctx drawQuadBezierP0:simd_make_float2(puckX + 10.0f, railBox.y + 20.0f)
                       p1:simd_make_float2((puckX + 10.0f + tgtX) * 0.5f, railBox.y - 4.0f)
                       p2:simd_make_float2(tgtX, railBox.y + 20.0f)
                    color:_ui.theme.accent thickness:2.0f segments:16 dashed:6.0f flowSpeed:28.0f overlay:NO];
    [ctx drawRoundedRect:simd_make_float4(tgtX - 3.0f, railBox.y + 12.0f, 6.0f, 16.0f)
                    fill:_ui.theme.warning border:simd_make_float4(0) radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    [ctx drawElevatedCard:simd_make_float4(puckX, railBox.y + 10.0f, 20.0f, 20.0f) fill:_ui.theme.accent
                   border:mf_rgba(0xFFFFFF, 1.0f) radius:10.0f elevation:5.0f dark:_dark clip:mf_no_clip() overlay:NO];

    /* Bottom split: 2D Spring Arena (left) + 4-Wide NEON Batch (right) */
    MfRect subCols[2];
    mf_layout_hstack(c0, halfW, 2, 12.0f, subCols);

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

    MfRect neonR = subCols[1];
    MfRect neonBtn = mf_rect_split_bottom(&neonR, 26.0f, 6.0f);
    [ctx drawRoundedRect:mf_r4(neonR) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"NEON 4-Wide Batch" x:(neonR.x + 8.0f) y:(neonR.y + 12.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    const uint32_t laneCols[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };
    for (int i = 0; i < 4; i++) {
        float by = neonR.y + 24.0f + (float)i * 23.0f;
        float bx = neonR.x + 10.0f, bw = neonR.w - 20.0f;
        [ctx drawRoundedRect:simd_make_float4(bx, by, bw, 11.0f) fill:_ui.theme.surface border:_ui.theme.border
                      radius:5.5f borderWidth:0.5f clip:mf_no_clip() overlay:NO];
        float v = fmaxf(0.06f, fminf(1.0f, _batchX[i]));
        [ctx drawRoundedRect:simd_make_float4(bx, by, bw * v, 11.0f) fill:mf_rgba(laneCols[i], 0.92f)
                      border:simd_make_float4(0) radius:5.5f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    }
    if ([_ui button:"Flip NEON Batch" rect:mf_r4(neonBtn) variant:MF_BTN_SECONDARY]) {
        for (int i = 0; i < 4; i++) _batchTargets[i] = 1.0f - _batchTargets[i];
        anim = YES;
    }

    /* --- Card 0B: 12 Comptime LUT Easings, Splines & 64-Slot Timeline --- */
    [_ui card:mf_r4(topCols[1]) title:"12 Comptime LUT Easings, Splines & 64-Slot Timeline" elevation:9.0f];
    MfRect c1 = mf_rect_pad(topCols[1], (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });

    MfRect easeBar = mf_rect_split_top(&c1, 26.0f, 8.0f);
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

    MfRect plotsRow = mf_rect_split_top(&c1, 118.0f, 10.0f);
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
        float gy = pr.y + 28.0f, gh = pr.h - 40.0f;
        simd_float2 prevPt = simd_make_float2(0, 0);
        for (int s = 0; s <= 24; s++) {
            float t = (float)s / 24.0f;
            float yv = (p == 0) ? mf_ease_fast(_easeIdx, t)
                     : (p == 1) ? mf_cubic_bezier(0.22f, 1.0f, 0.36f, 1.0f, t)
                                : mf_catmull_rom(0.0f, 0.15f, 0.92f, 0.45f, t);
            float yc = fmaxf(-0.18f, fminf(1.18f, yv));
            simd_float2 pt = simd_make_float2(gx + t * gw, gy + gh * (1.0f - yc));
            if (s > 0) [ctx drawLineFrom:prevPt to:pt color:plotColors[p] thickness:2.0f dashed:0.0f flowSpeed:0.0f overlay:NO];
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

    int activeTweens = 0;
    for (int i = 0; i < MF_MAX_TWEENS; i++) if (_timeline.slots[i].active) activeTweens++;
    char tlHdr[64];
    snprintf(tlHdr, sizeof(tlHdr), "64-Slot Keyframe Timeline · Active: %d/64 · Staggered", activeTweens);
    [ctx drawText:tlHdr x:c1.x y:(c1.y + 8.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    for (int i = 0; i < 6; i++) {
        float y = c1.y + 21.0f + (float)i * 17.0f;
        float tv = mf_timeline_value(&_timeline, _staggerIds[i], mf_stagger_progress(loopT, i, 6, 0.45f));
        float clamped = fmaxf(0.0f, fminf(1.0f, tv));
        char lb[16];
        snprintf(lb, sizeof(lb), "K%d", i + 1);
        [ctx drawText:lb x:c1.x y:(y + 5.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:9.5f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
        [_ui progressBar:simd_make_float4(c1.x + 24.0f, y, c1.w - 24.0f, 9.5f)
                progress:clamped shimmer:(i == 0) color:_ui.theme.accent];
    }

    /* --- Card 0C (v5.0 Hero): XPBD 12-Link Elastic Chain · 2D BVH Raycast · Convex Hull --- */
    [_ui card:mf_r4(botCols[0]) title:"v5.0 XPBD 12-Link Chain · 2D BVH Raycast · Convex Hull" elevation:9.0f];
    MfRect xArea = mf_rect_pad(botCols[0], (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });
    MfRect xBtnRow = mf_rect_split_bottom(&xArea, 28.0f, 8.0f);
    MfRect xStage = xArea;
    _xpbdStageRect = xStage;

    /* Check pointer hover inside XPBD stage to aim live 2D BVH ray */
    BOOL xHover = NO;
    float aimLocalX = 0.0f, aimLocalY = 0.0f;
    if (!_drawerOpen && !_modalOpen && !_paletteOpen && xStage.w > 10.0f && xStage.h > 10.0f) {
        NSPoint mp = ctx.mousePos;
        if (mp.x >= xStage.x && mp.x <= xStage.x + xStage.w &&
            mp.y >= xStage.y && mp.y <= xStage.y + xStage.h) {
            xHover = YES;
            aimLocalX = ((float)mp.x - xStage.x) / xStage.w * STUDIO_XPBD_STAGE_W;
            aimLocalY = ((float)mp.y - xStage.y) / xStage.h * STUDIO_XPBD_STAGE_H;
        }
    }
    studio_xpbd_step(&_xpbdLab, dt, xHover ? true : false, aimLocalX, aimLocalY);

    simd_float4 xBg = _dark ? mf_rgba(0x091020, 1.0f) : mf_rgba(0x0F172A, 0.96f);
    [ctx drawRoundedRect:mf_r4(xStage) fill:xBg border:_ui.theme.accent radius:10.0f borderWidth:1.1f clip:mf_no_clip() overlay:NO];

    /* Subtle Blueprint Grid inside XPBD/BVH stage */
    MfRectStyle xGrid = {
        .fill = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f),
        .secondary = mf_rgba(0x38BDF8, 0.16f),
        .border = simd_make_float4(0),
        .radius = 10.0f, .border_width = 0.0f, .softness = 0.9f,
        .mode = MF_SDF_BLUEPRINT_GRID,
        .extra = simd_make_float4(22.0f, 0.0f, 0.0f, 0.0f)
    };
    [ctx drawRect:mf_r4(xStage) style:xGrid clip:mf_no_clip() overlay:NO];

    float sx = xStage.w / STUDIO_XPBD_STAGE_W;
    float sy = xStage.h / STUDIO_XPBD_STAGE_H;

    [ctx pushRoundedClipRect:mf_r4(xStage) radius:10.0f];

    /* 1. Andrew's Monotone Chain Convex Hull (filled translucent polygon + crisp polyline) */
    if (_xpbdLab.hull_count >= 3u && _xpbdLab.hull_count <= 32u) {
        simd_float2 hPts[32];
        for (uint32_t i = 0; i < _xpbdLab.hull_count; i++) {
            hPts[i] = simd_make_float2(xStage.x + _xpbdLab.hull[i].x * sx,
                                       xStage.y + _xpbdLab.hull[i].y * sy);
        }
        simd_float4 hFill = simd_make_float4(_ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.16f);
        simd_float4 hEdge = simd_make_float4(_ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.85f);
        [ctx drawConvexPolygon:hPts count:_xpbdLab.hull_count color:hFill];
        [ctx drawSmoothPolyline:hPts count:_xpbdLab.hull_count thickness:1.5f color:hEdge closed:YES];
    }

    /* 2. 2D BVH Leaf Bounding Boxes (highlights the hit link's AABB in vivid amber) */
    if (_xpbdLab.show_bvh) {
        for (uint32_t i = 0; i < _xpbdLab.world.particle_count && i < STUDIO_XPBD_LINKS; i++) {
            MfRect lb = _xpbdLab.link_bounds[i];
            simd_float4 br = simd_make_float4(xStage.x + lb.x * sx, xStage.y + lb.y * sy, lb.w * sx, lb.h * sy);
            BOOL isHit = (_xpbdLab.ray_hit && _xpbdLab.hit_id == i);
            simd_float4 bf = isHit ? mf_rgba(0xF59E0B, 0.24f) : simd_make_float4(0);
            simd_float4 bb = isHit ? mf_rgba(0xFBBF24, 0.96f) : mf_rgba(0x64748B, 0.42f);
            [ctx drawRoundedRect:br fill:bf border:bb radius:3.0f borderWidth:(isHit ? 1.5f : 0.8f) clip:mf_r4(xStage) overlay:NO];
        }
    }

    /* 3. Live 2D BVH Raycast Line + Emitter + Intersection Marker */
    simd_float2 rayStart = simd_make_float2(xStage.x + _xpbdLab.ray_ox * sx, xStage.y + _xpbdLab.ray_oy * sy);
    float rayLen = _xpbdLab.ray_hit ? _xpbdLab.hit_t : 340.0f;
    simd_float2 rayEnd = simd_make_float2(xStage.x + (_xpbdLab.ray_ox + _xpbdLab.ray_dx * rayLen) * sx,
                                          xStage.y + (_xpbdLab.ray_oy + _xpbdLab.ray_dy * rayLen) * sy);
    simd_float4 rayCol = _xpbdLab.ray_hit ? mf_rgba(0xFBBF24, 0.96f) : mf_rgba(0x38BDF8, 0.72f);
    [ctx drawLineFrom:rayStart to:rayEnd color:rayCol thickness:2.0f dashed:6.0f flowSpeed:38.0f overlay:NO];
    [ctx drawRoundedRect:simd_make_float4(rayStart.x - 4.5f, rayStart.y - 4.5f, 9.0f, 9.0f)
                    fill:mf_rgba(0x38BDF8, 1.0f) border:mf_rgba(0xFFFFFF, 0.95f) radius:4.5f borderWidth:1.2f clip:mf_r4(xStage) overlay:NO];
    if (_xpbdLab.ray_hit) {
        [ctx drawRoundedRect:simd_make_float4(rayEnd.x - 5.5f, rayEnd.y - 5.5f, 11.0f, 11.0f)
                        fill:mf_rgba(0xF59E0B, 1.0f) border:mf_rgba(0xFFFFFF, 1.0f) radius:5.5f borderWidth:1.6f clip:mf_r4(xStage) overlay:NO];
    }

    /* 4. XPBD 12-Link Elastic Chain Segments & Particle Nodes */
    for (uint32_t i = 0; i + 1u < _xpbdLab.world.particle_count && i + 1u < STUDIO_XPBD_LINKS; i++) {
        MfXpbdParticle pa = _xpbdLab.world.particles[i];
        MfXpbdParticle pb = _xpbdLab.world.particles[i + 1u];
        simd_float2 p0 = simd_make_float2(xStage.x + pa.x * sx, xStage.y + pa.y * sy);
        simd_float2 p1 = simd_make_float2(xStage.x + pb.x * sx, xStage.y + pb.y * sy);
        simd_float4 segCol = mf_ui_color_mix(mf_rgba(0x38BDF8, 1.0f), mf_rgba(0x10B981, 1.0f), (float)i / 11.0f);
        [ctx drawLineFrom:p0 to:p1 color:segCol thickness:2.8f dashed:0.0f flowSpeed:0.0f overlay:NO];
    }
    for (uint32_t i = 0; i < _xpbdLab.world.particle_count && i < STUDIO_XPBD_LINKS; i++) {
        MfXpbdParticle p = _xpbdLab.world.particles[i];
        float px = xStage.x + p.x * sx;
        float py = xStage.y + p.y * sy;
        BOOL isPin = (i == 0u);
        BOOL isHit = (_xpbdLab.ray_hit && _xpbdLab.hit_id == i);
        float pr = isPin ? 6.0f : (isHit ? 6.0f : 4.6f);
        simd_float4 fill = isPin ? mf_rgba(0xF43F5E, 1.0f)
                         : (isHit ? mf_rgba(0xFBBF24, 1.0f) : mf_rgba(0x34D399, 1.0f));
        [ctx drawRoundedRect:simd_make_float4(px - pr, py - pr, pr * 2.0f, pr * 2.0f)
                        fill:fill border:mf_rgba(0xFFFFFF, 0.95f) radius:pr borderWidth:1.2f clip:mf_r4(xStage) overlay:NO];
    }

    /* Stage Top & Bottom Telemetry HUD */
    char xHud[112];
    if (_xpbdLab.ray_hit) {
        snprintf(xHud, sizeof(xHud), "XPBD %.1fµs · BVH %.1fµs · Hull %u · Ray HIT #%u (t=%.0f)",
                 _xpbdLab.solve_us, _xpbdLab.bvh_us, _xpbdLab.hull_count, _xpbdLab.hit_id, _xpbdLab.hit_t);
    } else {
        snprintf(xHud, sizeof(xHud), "XPBD %.1fµs · BVH %.1fµs · Hull %u · Ray MISS",
                 _xpbdLab.solve_us, _xpbdLab.bvh_us, _xpbdLab.hull_count);
    }
    [ctx drawTextClipped:xHud x:(xStage.x + 10.0f) y:(xStage.y + 14.0f) maxWidth:(xStage.w - 20.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:mf_rgba(0xE2E8F0, 1.0f) alpha:1.0f overlay:NO];
    [ctx drawTextClipped:"Hover to aim BVH ray · Click stage to impulse XPBD chain"
                       x:(xStage.x + 10.0f) y:(xStage.y + xStage.h - 11.0f) maxWidth:(xStage.w - 20.0f)
                    font:MF_FONT_MONO size:8.8f bold:NO color:mf_rgba(0x94A3B8, 0.92f) alpha:1.0f overlay:NO];

    [ctx popRoundedClipRect];

    MfRect xBtns[3];
    mf_layout_hstack(xBtnRow, thirdW, 3, 8.0f, xBtns);
    if ([_ui button:"Impulse Chain" rect:mf_r4(xBtns[0]) variant:MF_BTN_PRIMARY]) {
        studio_xpbd_impulse_chain(&_xpbdLab, -260.0f, -75.0f);
        anim = YES;
    }
    if ([_ui button:(_xpbdLab.show_bvh ? "BVH Boxes: ON" : "BVH Boxes: OFF") rect:mf_r4(xBtns[1]) variant:MF_BTN_SECONDARY]) {
        _xpbdLab.show_bvh = !_xpbdLab.show_bvh;
    }
    if ([_ui button:(_xpbdLab.soft_elastic ? "Mode: Elastic" : "Mode: Stiff") rect:mf_r4(xBtns[2]) variant:MF_BTN_PILL]) {
        studio_xpbd_set_elasticity(&_xpbdLab, !_xpbdLab.soft_elastic);
        studio_xpbd_impulse_chain(&_xpbdLab, 180.0f, -45.0f);
        anim = YES;
    }

    /* --- Card 0D: Momentum + Rubber-Band Scroll & Trauma Shake --- */
    _scrollDemoCardRect = botCols[1];
    simd_float4 shakeCard = simd_make_float4(botCols[1].x + _motionShake.offset_x,
                                             botCols[1].y + _motionShake.offset_y,
                                             botCols[1].w, botCols[1].h);
    [_ui card:shakeCard title:"Scroll & Trauma Shake" elevation:9.0f];
    MfRect c2 = mf_rect_pad((MfRect){ shakeCard.x, shakeCard.y, shakeCard.z, shakeCard.w },
                            (MfEdgeInsets){ 38.0f, 12.0f, 12.0f, 12.0f });

    MfRect scrView = mf_rect_split_top(&c2, 82.0f, 8.0f);
    [ctx drawRoundedRect:mf_r4(scrView) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    float overscroll = 0.0f;
    if (_scrollPhys.pos < _scrollPhys.min_pos) overscroll = _scrollPhys.pos - _scrollPhys.min_pos;
    else if (_scrollPhys.pos > _scrollPhys.max_pos) overscroll = _scrollPhys.pos - _scrollPhys.max_pos;
    float rb = mf_rubber_band(overscroll, scrView.w, 0.55f);
    float dispPos = fmaxf(_scrollPhys.min_pos, fminf(_scrollPhys.max_pos, _scrollPhys.pos)) + rb;

    for (int i = 0; i < 8; i++) {
        float bx = scrView.x + 10.0f + (float)i * 80.0f - dispPos;
        simd_float4 br = simd_make_float4(bx, scrView.y + 12.0f, 70.0f, 58.0f);
        [ctx drawRoundedRect:br fill:_ui.theme.surface border:_ui.theme.accent radius:7.0f borderWidth:1.0f
                        clip:mf_r4(scrView) overlay:NO];
        char itLbl[16];
        snprintf(itLbl, sizeof(itLbl), "Tile %d", i + 1);
        [ctx drawText:itLbl x:(bx + 35.0f) y:(scrView.y + 41.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_SANS size:11.0f bold:YES color:_ui.theme.text_primary alpha:1.0f
                 clip:mf_r4(scrView) overlay:NO];
    }

    MfRect scrBtns = mf_rect_split_top(&c2, 26.0f, 8.0f);
    MfRect s3[3];
    mf_layout_hstack(scrBtns, thirdW, 3, 6.0f, s3);
    if ([_ui button:"◀ Left"  rect:mf_r4(s3[0]) variant:MF_BTN_SECONDARY]) { mf_scroll_impulse(&_scrollPhys, 0.0f, -680.0f); anim = YES; }
    if ([_ui button:"Right ▶" rect:mf_r4(s3[1]) variant:MF_BTN_SECONDARY]) { mf_scroll_impulse(&_scrollPhys, 0.0f, 680.0f); anim = YES; }
    if ([_ui button:"Bounce"  rect:mf_r4(s3[2]) variant:MF_BTN_PILL])      { mf_scroll_impulse(&_scrollPhys, 90.0f, 420.0f); anim = YES; }

    MfRect scrStatR = mf_rect_split_top(&c2, 18.0f, 10.0f);
    char scrStat[80];
    snprintf(scrStat, sizeof(scrStat), "pos %.0f · vel %.0f · rb %.1f", _scrollPhys.pos, _scrollPhys.vel, rb);
    [ctx drawTextClipped:scrStat x:scrStatR.x y:(scrStatR.y + 9.0f) maxWidth:scrStatR.w font:MF_FONT_MONO size:9.5f bold:NO
                   color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    MfRect shLblR = mf_rect_split_top(&c2, 16.0f, 6.0f);
    char shLbl[80];
    snprintf(shLbl, sizeof(shLbl), "Trauma %.2f · (%.1f, %.1f)",
             _motionShake.trauma, _motionShake.offset_x, _motionShake.offset_y);
    [ctx drawTextClipped:shLbl x:shLblR.x y:(shLblR.y + 8.0f) maxWidth:shLblR.w font:MF_FONT_MONO size:9.5f bold:YES
                   color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    MfRect shBarR = mf_rect_split_top(&c2, 12.0f, 12.0f);
    [_ui progressBar:mf_r4(shBarR) progress:fminf(1.0f, _motionShake.trauma) shimmer:NO color:_ui.theme.danger];

    MfRect shBtnRow = mf_rect_split_bottom(&c2, 28.0f, 0.0f);
    MfRect shBtns[2];
    mf_layout_hstack(shBtnRow, halfW, 2, 6.0f, shBtns);
    if ([_ui button:"Micro-Shake" rect:mf_r4(shBtns[0]) variant:MF_BTN_DANGER]) {
        mf_shake_trigger(&_motionShake, 0.90f, 28.0f, 3.6f);
        if (_soundEnabled) mf_audio_play(MF_SFX_ERROR_THUD, 1.0f, 0.0f);
        anim = YES;
    }
    if ([_ui button:"Nudge" rect:mf_r4(shBtns[1]) variant:MF_BTN_SECONDARY]) {
        mf_shake_trigger(&_motionShake, 0.40f, 22.0f, 4.5f);
        anim = YES;
    }

    /* --- Card 0E: 16-Slot Ripples & 256-Slot GPU Particles --- */
    [_ui card:mf_r4(botCols[2]) title:"Ripples & 256-Slot Particles" elevation:9.0f];
    MfRect c3 = mf_rect_pad(botCols[2], (MfEdgeInsets){ 38.0f, 12.0f, 12.0f, 12.0f });
    MfRect pBtnRow = mf_rect_split_bottom(&c3, 28.0f, 8.0f);
    MfRect stageR = c3;

    simd_float4 stageBg = _dark ? mf_rgba(0x0B1224, 1.0f) : mf_rgba(0x0F172A, 0.94f);
    [ctx drawRoundedRect:mf_r4(stageR) fill:stageBg border:_ui.theme.border radius:10.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    int activeRip = 0, activePart = 0;
    for (int i = 0; i < MF_MAX_RIPPLES; i++) if (_ripples.items[i].active) activeRip++;
    for (int i = 0; i < MF_MAX_PARTICLES; i++) if (_particles.items[i].active) activePart++;
    char poolHud[64];
    snprintf(poolHud, sizeof(poolHud), "Rip %d/16 · Part %d/256", activeRip, activePart);
    [ctx drawTextClipped:poolHud x:(stageR.x + 10.0f) y:(stageR.y + 14.0f) maxWidth:(stageR.w - 20.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:mf_rgba(0x94A3B8, 1.0f) alpha:1.0f overlay:NO];

    [ctx pushRoundedClipRect:mf_r4(stageR) radius:10.0f];
    [ctx drawRipplePool:&_ripples overlay:NO];
    [ctx drawParticlePool:&_particles overlay:NO];
    [ctx popRoundedClipRect];

    MfRect partBtns[3];
    mf_layout_hstack(pBtnRow, thirdW, 3, 5.0f, partBtns);
    float cx = stageR.x + stageR.w * 0.5f;
    float cy = stageR.y + stageR.h * 0.54f;
    if ([_ui button:"Confetti" rect:mf_r4(partBtns[0]) variant:MF_BTN_PRIMARY]) {
        mf_particles_confetti(&_particles, cx, cy, 56);
        mf_ripples_spawn(&_ripples, cx, cy, 78.0f, 0.65f, 0.12f, 0.72f, 1.0f, 0.9f);
        if (_soundEnabled) mf_audio_play(MF_SFX_SUCCESS_CHIME, 1.0f, 0.0f);
        anim = YES;
    }
    if ([_ui button:"Sparkle" rect:mf_r4(partBtns[1]) variant:MF_BTN_SECONDARY]) {
        mf_particles_burst(&_particles, cx, cy, 40, 60.0f, 190.0f, 4.5f, 1.1f, 220.0f, 0.98f, 0.75f, 0.14f);
        anim = YES;
    }
    if ([_ui button:"Ripple" rect:mf_r4(partBtns[2]) variant:MF_BTN_PILL]) {
        mf_ripples_spawn(&_ripples, cx, cy, 85.0f, 0.75f, _ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.95f);
        anim = YES;
    }

    return anim;
}

/* =========================================================================
 * Tab 1: GPU Materials & Shaders (13 SDF Modes + v5.0 OKLCH Wheel/Ramp + Stats)
 * ========================================================================= */
- (BOOL)drawGpuTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    BOOL anim = _force120Hz || !_ui.reducedMotion;
    if (!_ui.reducedMotion) _shaderPhase += dt * 1.15f;
    if (mf_particles_step(&_gpuParticles, dt)) anim = YES;

    float ms = ctx.lastFrameMs > 0.01f
        ? ctx.lastFrameMs
        : (0.42f + 0.08f * sinf((float)_frameSampleSeq * 0.45f) + 0.03f * cosf((float)_frameSampleSeq * 1.1f));
    _frameSampleSeq++;
    mf_ring_push(&_frameRing, ms);
    if (_frameHistCount < 32) {
        _frameHistory[_frameHistCount++] = ms;
    } else {
        memmove(&_frameHistory[0], &_frameHistory[1], sizeof(float) * 31);
        _frameHistory[31] = ms;
    }

    MfRect topCard = mf_rect_split_top(&area, 368.0f, 12.0f);
    MfRect botCols[2];
    float botW[2] = { 1.24f, 0.76f };
    mf_layout_hstack(area, botW, 2, 14.0f, botCols);

    /* --- Top Card: All 13 GPU SDF Material Modes (0..12) --- */
    [_ui card:mf_r4(topCard) title:"GPU SDF Material Modes (0..12 · Oklab Gradients · Aurora · Sonar · CAD)" elevation:9.0f];
    MfRect tc = mf_rect_pad(topCard, (MfEdgeInsets){ 38.0f, 14.0f, 10.0f, 14.0f });

    MfRect slRow = mf_rect_split_top(&tc, 34.0f, 8.0f);
    float fourW[4] = { 1, 1, 1, 1 };
    MfRect slCols[4];
    mf_layout_hstack(slRow, fourW, 4, 12.0f, slCols);
    [_ui slider:"Corner Radius"    id:"gpu_rad"  rect:mf_r4(slCols[0]) value:&_matRadius   min:4.0f  max:22.0f  format:"%.0f px"];
    float ringPct = _matRingProg * 100.0f;
    if ([_ui slider:"Ring / Energy" id:"gpu_ring" rect:mf_r4(slCols[1]) value:&ringPct     min:5.0f  max:100.0f format:"%.0f%%"]) {
        _matRingProg = ringPct / 100.0f;
    }
    [_ui slider:"Shadow Elevation" id:"gpu_elev" rect:mf_r4(slCols[2]) value:&_matElev     min:2.0f  max:20.0f  format:"%.0f px"];
    [_ui slider:"Blueprint Grid"   id:"gpu_grid" rect:mf_r4(slCols[3]) value:&_gridSpacing min:10.0f max:32.0f  format:"%.0f px"];

    /* Rows 1 & 2: Classic Modes 0..9 (2x5 grid, each row 76px tall) */
    MfRect classicArea = mf_rect_split_top(&tc, 160.0f, 8.0f);
    for (int i = 0; i < 10; i++) {
        MfRect cell = mf_layout_grid_cell(classicArea, 5, i, 76.0f, 8.0f, 8.0f);
        [ctx drawRoundedRect:mf_r4(cell) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

        MfRect sw = mf_rect_inset((MfRect){ cell.x, cell.y + 4.0f, cell.w, 50.0f }, 10.0f, 2.0f);
        MfRectStyle st = {
            .fill = _ui.theme.accent,
            .secondary = _ui.theme.success,
            .border = _ui.theme.border,
            .radius = fminf(_matRadius, 14.0f),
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
                           radius:fminf(_matRadius, 12.0f) elevation:_matElev dark:_dark clip:mf_no_clip() overlay:NO];
        } else if (i == MF_MAT_RADIAL_RING) {
            float d = fminf(sw.w, sw.h);
            MfRect ringR = mf_rect_center(sw, d, d);
            [ctx drawRadialRing:mf_r4(ringR) progress:_matRingProg ringWidth:5.5f
                     trackColor:_ui.theme.border fillColor:_ui.theme.accent clip:mf_no_clip() overlay:NO];
        } else if (i == MF_MAT_SHIMMER) {
            st.fill = _ui.theme.accent;
            st.secondary = mf_rgba(0xFFFFFF, 0.55f);
        }

        if (i != MF_MAT_SHADOW && i != MF_MAT_RADIAL_RING) {
            [ctx drawRect:mf_r4(sw) style:st clip:mf_no_clip() overlay:NO];
        }
        [ctx drawText:kMaterialNames[i] x:(cell.x + cell.w * 0.5f) y:(cell.y + cell.h - 11.0f)
                align:MF_ALIGN_CENTER font:MF_FONT_SANS size:10.0f bold:YES
                color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    }

    /* Row 3: Featured GPU Shaders (Modes 10, 11, 12 — 3 wide showcase cells) */
    float thirdW[3] = { 1, 1, 1 };
    MfRect v2Cells[3];
    mf_layout_hstack(tc, thirdW, 3, 10.0f, v2Cells);

    for (int k = 0; k < 3; k++) {
        int modeIdx = 10 + k;
        MfRect cell = v2Cells[k];
        [ctx drawRoundedRect:mf_r4(cell) fill:_ui.theme.pill border:_ui.theme.accent
                      radius:9.0f borderWidth:1.1f clip:mf_no_clip() overlay:NO];
        MfRect sw = { cell.x + 8.0f, cell.y + 6.0f, cell.w - 16.0f, cell.h - 30.0f };

        if (modeIdx == MF_SDF_AURORA) {
            MfRectStyle st = {
                .fill = _ui.theme.accent,
                .secondary = mf_rgba(0xEC4899, 1.0f),
                .border = mf_rgba(0xFFFFFF, 0.28f),
                .radius = _matRadius,
                .border_width = 1.0f,
                .softness = 0.9f,
                .mode = MF_SDF_AURORA,
                .extra = simd_make_float4(_shaderPhase, 0.0f, 0.0f, 0.0f)
            };
            [ctx drawRect:mf_r4(sw) style:st clip:mf_no_clip() overlay:NO];
        } else if (modeIdx == MF_SDF_SPECTRUM_RING) {
            [ctx drawRoundedRect:mf_r4(sw) fill:mf_rgba(0x091020, 1.0f) border:_ui.theme.border
                          radius:_matRadius borderWidth:1.0f clip:mf_no_clip() overlay:NO];
            float d = fminf(sw.w, sw.h) - 2.0f;
            MfRect ringBox = mf_rect_center(sw, d, d);
            MfRectStyle st = {
                .fill = _ui.theme.accent,
                .secondary = mf_rgba(0x10B981, 1.0f),
                .border = simd_make_float4(0),
                .radius = 0.0f,
                .border_width = 0.0f,
                .softness = 0.9f,
                .mode = MF_SDF_SPECTRUM_RING,
                .extra = simd_make_float4(0.55f + _matRingProg * 0.90f, _shaderPhase * 1.4f, 2.8f, 7.0f)
            };
            [ctx drawRect:mf_r4(ringBox) style:st clip:mf_r4(sw) overlay:NO];
        } else {
            MfRectStyle st = {
                .fill = _dark ? mf_rgba(0x0B1528, 1.0f) : mf_rgba(0x0F1F3D, 0.96f),
                .secondary = mf_rgba(0x38BDF8, 0.80f),
                .border = mf_rgba(0x38BDF8, 0.45f),
                .radius = _matRadius,
                .border_width = 1.0f,
                .softness = 0.9f,
                .mode = MF_SDF_BLUEPRINT_GRID,
                .extra = simd_make_float4(_gridSpacing, _shaderPhase * 8.0f, _shaderPhase * 4.0f, (float)_gridStyle)
            };
            [ctx drawRect:mf_r4(sw) style:st clip:mf_no_clip() overlay:NO];
            const char *gLbl[3] = { "Dots", "Cross", "Lines" };
            if ([_ui button:gLbl[_gridStyle % 3] rect:simd_make_float4(sw.x + sw.w - 58.0f, sw.y + 5.0f, 52.0f, 20.0f)
                    variant:MF_BTN_PILL]) {
                _gridStyle = (_gridStyle + 1) % 3;
            }
        }

        [ctx drawText:kMaterialNames[modeIdx] x:(cell.x + 10.0f) y:(cell.y + cell.h - 12.0f)
                align:MF_ALIGN_LEFT font:MF_FONT_SANS size:10.5f bold:YES
                color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
        [_ui badge:"OKLCH/IGN" x:(cell.x + cell.w - 84.0f) y:(cell.y + cell.h - 22.0f) colorHex:mf_simd_to_hex(_ui.theme.accent)];
    }

    /* --- Bottom-Left (v5.0 Hero): GPU Mode 15 OKLCH Wheel, Seed Theme, 11-Step Ramp & APCA/WCAG --- */
    [_ui card:mf_r4(botCols[0]) title:"v5.0 OKLCH Color Engine · GPU Wheel (Mode 15) · 11-Step Ramp · APCA" elevation:9.0f];
    MfRect okA = mf_rect_pad(botCols[0], (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });

    /* Control Strip: OKLCH Seed Theme Toggle + Wheel Style + Cycle Hue */
    MfRect okBar = mf_rect_split_top(&okA, 26.0f, 8.0f);
    MfRect okSeedBtn = mf_rect_split_left(&okBar, 148.0f, 8.0f);
    MfRect okCycBtn  = mf_rect_split_right(&okBar, 108.0f, 8.0f);
    if ([_ui button:(_useOklchSeed ? "OKLCH Seed: ON" : "Apply OKLCH Seed")
               rect:mf_r4(okSeedBtn)
            variant:(_useOklchSeed ? MF_BTN_PRIMARY : MF_BTN_SECONDARY)]) {
        _useOklchSeed = !_useOklchSeed;
        [self syncActiveTheme];
        [_ui pushToast:(_useOklchSeed ? "OKLCH Live Seed Theme active" : "Restored standard preset theme")
             accentHex:0x10B981 duration:1.8f];
    }
    const char *wStyleLabels[3] = { "Disc", "Swatch", "Ring" };
    [_ui segmentedControl:"oklch_wstyle" rect:mf_r4(okBar) labels:wStyleLabels count:3 selected:&_oklchWheelStyle];
    if ([_ui button:"Hue +30°" rect:mf_r4(okCycBtn) variant:MF_BTN_PILL]) {
        _oklchHue = fmodf(_oklchHue + 30.0f, 360.0f);
        _useOklchSeed = YES;
        [self syncActiveTheme];
    }

    /* Bottom Strip (reserve 70px): 11-Step Perceptual OKLCH Tonal Ramp (50..950) */
    MfRect rampArea = mf_rect_split_bottom(&okA, 68.0f, 8.0f);

    /* Middle Split: Interactive GPU OKLCH Wheel (left) + Sliders & Live WCAG/APCA Readouts (right) */
    float wheelBoxW = fminf(164.0f, okA.h);
    MfRect wheelCol = mf_rect_split_left(&okA, wheelBoxW + 8.0f, 12.0f);
    MfRect wheelWell = mf_rect_center(wheelCol, wheelBoxW, wheelBoxW);
    [ctx drawRoundedRect:mf_r4(wheelWell) fill:_ui.theme.pill border:_ui.theme.border radius:12.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect wheelInner = mf_rect_inset(wheelWell, 7.0f, 7.0f);
    _oklchWheelRect = wheelInner;

    float wheelL = _dark ? 0.72f : 0.64f;
    [ctx drawOklchWheel:mf_r4(wheelInner)
              lightness:wheelL
              maxChroma:_oklchChroma
            selectedHue:_oklchHue
                  style:(float)_oklchWheelStyle
                   clip:mf_no_clip()
                overlay:NO];

    /* Right of Wheel: Hue/Chroma sliders + Live WCAG & APCA Contrast Cards */
    MfRect okSl1 = mf_rect_split_top(&okA, 34.0f, 6.0f);
    if ([_ui slider:"OKLCH Seed Hue (0..360°)" id:"ok_hue" rect:mf_r4(okSl1)
              value:&_oklchHue min:0.0f max:360.0f format:"%.0f°"]) {
        _useOklchSeed = YES;
        [self syncActiveTheme];
    }
    MfRect okSl2 = mf_rect_split_top(&okA, 34.0f, 8.0f);
    if ([_ui slider:"OKLCH Chroma (0.04..0.24)" id:"ok_chr" rect:mf_r4(okSl2)
              value:&_oklchChroma min:0.04f max:0.24f format:"%.2f"]) {
        _useOklchSeed = YES;
        [self syncActiveTheme];
    }

    MfColor4 surfC = { _ui.theme.surface.x, _ui.theme.surface.y, _ui.theme.surface.z, 1.0f };
    MfColor4 txtC  = { _ui.theme.text_primary.x, _ui.theme.text_primary.y, _ui.theme.text_primary.z, 1.0f };
    MfColor4 accC  = { _ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 1.0f };
    float wcagText = mf_oklch_contrast_wcag(txtC, surfC);
    float apcaText = mf_oklch_contrast_apca(txtC, surfC);
    float wcagAcc  = mf_oklch_contrast_wcag(accC, surfC);
    float apcaAcc  = mf_oklch_contrast_apca(accC, surfC);

    float halfW[2] = { 1.0f, 1.0f };
    MfRect cCards[2];
    mf_layout_hstack(okA, halfW, 2, 8.0f, cCards);

    /* Contrast Card 1: Text vs Surface */
    [ctx drawRoundedRect:mf_r4(cCards[0]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"TEXT / SURFACE" x:(cCards[0].x + 10.0f) y:(cCards[0].y + 13.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:8.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    char wtLine[40], atLine[40];
    snprintf(wtLine, sizeof(wtLine), "WCAG %.1f:1 (%s)", wcagText, wcagText >= 7.0f ? "AAA" : (wcagText >= 4.5f ? "AA" : "LG"));
    snprintf(atLine, sizeof(atLine), "APCA Lc %+.1f", apcaText);
    [ctx drawTextClipped:wtLine x:(cCards[0].x + 10.0f) y:(cCards[0].y + 34.0f) maxWidth:(cCards[0].w - 16.0f)
                    font:MF_FONT_MONO size:11.0f bold:YES color:_ui.theme.success alpha:1.0f overlay:NO];
    [ctx drawTextClipped:atLine x:(cCards[0].x + 10.0f) y:(cCards[0].y + 55.0f) maxWidth:(cCards[0].w - 16.0f)
                    font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* Contrast Card 2: Accent vs Surface */
    [ctx drawRoundedRect:mf_r4(cCards[1]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"ACCENT / SURFACE" x:(cCards[1].x + 10.0f) y:(cCards[1].y + 13.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:8.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    char waLine[40], aaLine[40];
    snprintf(waLine, sizeof(waLine), "WCAG %.1f:1 (%s)", wcagAcc, wcagAcc >= 7.0f ? "AAA" : (wcagAcc >= 4.5f ? "AA" : "UI"));
    snprintf(aaLine, sizeof(aaLine), "APCA Lc %+.1f", apcaAcc);
    [ctx drawTextClipped:waLine x:(cCards[1].x + 10.0f) y:(cCards[1].y + 34.0f) maxWidth:(cCards[1].w - 16.0f)
                    font:MF_FONT_MONO size:11.0f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];
    [ctx drawTextClipped:aaLine x:(cCards[1].x + 10.0f) y:(cCards[1].y + 55.0f) maxWidth:(cCards[1].w - 16.0f)
                    font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* 11-Step Perceptual OKLCH Tonal Ramp (50..950) */
    MfColor4 ramp[11];
    mf_oklch_tonal_ramp(_oklchHue, _oklchChroma, ramp);
    static const char *kRampSteps[11] = { "50", "100", "200", "300", "400", "500", "600", "700", "800", "900", "950" };
    char rampHdr[112];
    snprintf(rampHdr, sizeof(rampHdr), "11-Step OKLCH Tonal Ramp (H %.0f° · C %.2f · Halley-Newton sRGB Gamut Clip)", _oklchHue, _oklchChroma);
    MfRect rHdr = mf_rect_split_top(&rampArea, 15.0f, 4.0f);
    [ctx drawTextClipped:rampHdr x:rHdr.x y:(rHdr.y + 7.0f) maxWidth:rHdr.w
                    font:MF_FONT_MONO size:9.0f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    float swGap = 4.0f;
    float swW = (rampArea.w - swGap * 10.0f) / 11.0f;
    float swH = fmaxf(20.0f, rampArea.h - 15.0f);
    for (int i = 0; i < 11; i++) {
        float sx = rampArea.x + (float)i * (swW + swGap);
        simd_float4 sr = simd_make_float4(sx, rampArea.y, swW, swH);
        [ctx drawRoundedRect:sr fill:mf_c4_to_simd(ramp[i]) border:_ui.theme.border
                      radius:5.0f borderWidth:0.8f clip:mf_no_clip() overlay:NO];
        [ctx drawText:kRampSteps[i] x:(sx + swW * 0.5f) y:(rampArea.y + swH + 9.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:8.5f bold:YES color:_ui.theme.text_muted alpha:0.95f clip:mf_no_clip() overlay:NO];
    }

    /* --- Bottom-Right: Live ProMotion, MFMetalStats & Glowing Bezier Particles --- */
    [_ui card:mf_r4(botCols[1]) title:"ProMotion 120Hz · MFMetalStats & Particles" elevation:9.0f];
    MfRect br = mf_rect_pad(botCols[1], (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });
    MFMetalStats msStats = ctx.stats;
    uint64_t lookups = msStats.textCacheHits + msStats.textCacheMisses;
    float cacheHitPct = (lookups > 0) ? (100.0f * (float)msStats.textCacheHits / (float)lookups) : 100.0f;

    MfRect topStats = mf_rect_split_top(&br, 74.0f, 8.0f);
    float fpsNorm = fminf(1.0f, fmaxf(0.1f, ctx.smoothedFps / 120.0f));
    [_ui radialProgress:simd_make_float4(topStats.x, topStats.y + 1.0f, 70.0f, 70.0f)
               progress:fpsNorm label:"120Hz" color:_ui.theme.success];

    float infoX = topStats.x + 82.0f;
    float infoW = topStats.w - 84.0f;
    const char *devName = ctx.device.name ? [ctx.device.name UTF8String] : "Apple GPU";
    char l1[96], l2[96];
    snprintf(l1, sizeof(l1), "%s (%.0fx Retina)", devName, ctx.backingScale);
    snprintf(l2, sizeof(l2), "Draws:%u · SDF:%u · Cache:%u/%u",
             msStats.drawCalls, msStats.sdfCount + msStats.overlaySdfCount,
             msStats.textCacheUsed, msStats.textCacheCap);
    [ctx drawTextClipped:l1 x:infoX y:(topStats.y + 11.0f) maxWidth:infoW
                    font:MF_FONT_SANS size:11.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    [ctx drawTextClipped:l2 x:infoX y:(topStats.y + 31.0f) maxWidth:infoW
                    font:MF_FONT_MONO size:9.5f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    [_ui toggle:"120Hz Pulse" id:"gpu_pulse" rect:simd_make_float4(infoX, topStats.y + 46.0f, infoW, 24.0f) value:&_force120Hz];

    /* 4 Live MFMetalStats Pills */
    MfRect pillRow = mf_rect_split_top(&br, 44.0f, 8.0f);
    MfRect mp[4];
    mf_layout_hstack(pillRow, fourW, 4, 6.0f, mp);
    char mv0[24], mv1[24], mv2[24], mv3[24];
    snprintf(mv0, sizeof(mv0), "%.2fms", msStats.lastGpuMs);
    snprintf(mv1, sizeof(mv1), "%.2fms", msStats.lastCpuEncodeMs);
    snprintf(mv2, sizeof(mv2), "%.0f%%",  cacheHitPct);
    snprintf(mv3, sizeof(mv3), "%u",      msStats.culledCount);
    const char *mHdr[4] = { "GPU", "ENCODE", "CACHE", "CULLED" };
    const char *mVal[4] = { mv0, mv1, mv2, mv3 };
    for (int i = 0; i < 4; i++) {
        [ctx drawRoundedRect:mf_r4(mp[i]) fill:_ui.theme.pill border:_ui.theme.border radius:7.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:mHdr[i] x:(mp[i].x + mp[i].w * 0.5f) y:(mp[i].y + 12.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:8.2f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:mVal[i] x:(mp[i].x + mp[i].w * 0.5f) y:(mp[i].y + 30.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];
    }

    MfRect spkR = mf_rect_split_top(&br, 64.0f, 8.0f);
    [_ui sparkline:mf_r4(spkR) values:_frameHistory count:_frameHistCount color:_ui.theme.accent fillArea:YES];

    /* Compact Flowing Bezier & Luminous Particles Stage */
    simd_float4 vecBg = _dark ? mf_rgba(0x0B1224, 1.0f) : mf_rgba(0x0F172A, 0.94f);
    [ctx drawRoundedRect:mf_r4(br) fill:vecBg border:_ui.theme.border radius:9.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    simd_float2 n0 = simd_make_float2(br.x + 34.0f, br.y + br.h * 0.56f);
    simd_float2 n1 = simd_make_float2(br.x + br.w * 0.44f, br.y + 20.0f);
    simd_float2 n2 = simd_make_float2(br.x + br.w - 34.0f, br.y + br.h * 0.56f);
    [ctx pushRoundedClipRect:mf_r4(br) radius:9.0f];
    [ctx drawQuadBezierP0:n0 p1:simd_make_float2(br.x + br.w * 0.20f, br.y + 6.0f) p2:n1
                    color:_ui.theme.accent thickness:_lineThick segments:18 dashed:8.0f flowSpeed:_flowSpeed overlay:NO];
    [ctx drawQuadBezierP0:n1 p1:simd_make_float2(br.x + br.w * 0.72f, br.y + 6.0f) p2:n2
                    color:_ui.theme.success thickness:_lineThick segments:18 dashed:8.0f flowSpeed:_flowSpeed overlay:NO];
    const char *nodeNames[3] = { "OKLCH", "SDF", "Metal" };
    simd_float2 nodes[3] = { n0, n1, n2 };
    [ctx drawParticlePool:&_gpuParticles overlay:NO];
    for (int i = 0; i < 3; i++) {
        [ctx drawElevatedCard:simd_make_float4(nodes[i].x - 24.0f, nodes[i].y - 10.0f, 48.0f, 20.0f)
                         fill:mf_rgba(0x1E293B, 1.0f) border:_ui.theme.accent radius:10.0f elevation:4.0f
                         dark:YES clip:mf_r4(br) overlay:NO];
        [ctx drawText:nodeNames[i] x:nodes[i].x y:nodes[i].y align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:9.0f bold:YES color:mf_rgba(0xF8FAFC, 1.0f) alpha:1.0f clip:mf_r4(br) overlay:NO];
    }
    [ctx popRoundedClipRect];
    if ([_ui button:"Emit" rect:simd_make_float4(br.x + br.w - 54.0f, br.y + 6.0f, 48.0f, 20.0f) variant:MF_BTN_PILL]) {
        mf_particles_burst(&_gpuParticles, br.x + br.w * 0.44f, br.y + br.h * 0.62f, 32, 35.0f, 150.0f, 4.0f, 1.0f, 40.0f,
                           _ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z);
        anim = YES;
    }

    return anim;
}

/* =========================================================================
 * Tab 2: UTF-8/BiDi, Interactive Split-Pane & 100,000-Row O(1) VirtualList
 * ========================================================================= */
- (BOOL)drawUtf8LayoutTab:(MFMetalContext *)ctx area:(MfRect)area {
    MfRect topCard = mf_rect_split_top(&area, 416.0f, 14.0f);
    MfRect botCols[2];
    float halfW[2] = { 1, 1 };
    mf_layout_hstack(area, halfW, 2, 16.0f, botCols);

    /* --- Top Card: Interactive Split-Pane hosting UTF-8/BiDi + 100,000-Row Virtualized List --- */
    [_ui card:mf_r4(topCard) title:"Interactive Split-Pane · UTF-8 / BiDi Inspector  |  100,000-Row O(1) Virtualized List" elevation:9.0f];
    MfRect spOuter = mf_rect_pad(topCard, (MfEdgeInsets){ 40.0f, 16.0f, 12.0f, 16.0f });
    MfSplitPaneResult sp = [_ui splitDivider:"studio_utf8_vlist_split"
                                       outer:spOuter
                                       ratio:&_splitRatio
                                        minA:340.0f
                                        minB:360.0f
                                   thickness:12.0f
                                  horizontal:YES];

    /* --- Left Pane: Multilingual UTF-8 / RTL / BiDi Playground --- */
    MfRect ul = sp.pane_a;
    NSArray<NSString *> *presetItems = @[
        @"Arabic Harakat · إتقان النصوص المشكّلة",
        @"Hebrew + Latin · שלום MetalForge",
        @"CJK + Emoji ZWJ · 日本語 👨‍👩‍👧‍👦🚀",
        @"Mixed BiDi · العربية + עברית + 🏁"
    ];
    MfRect ddR = mf_rect_split_top(&ul, 28.0f, 7.0f);
    if ([_ui dropdownButton:[presetItems[_utf8PresetIdx] UTF8String] id:"utf8_preset_dd"
                       rect:mf_r4(ddR) items:presetItems selectedIndex:&_utf8PresetIdx inView:ctx.view]) {
        [self applyUtf8Preset:_utf8PresetIdx];
    }

    MfRect inpR = mf_rect_split_top(&ul, 30.0f, 7.0f);
    if ([_ui textInput:"Enter multilingual UTF-8 text..." id:"utf8_edit" rect:mf_r4(inpR) state:&_utf8Input]) {
        if (_utf8CaretByte > (size_t)_utf8Input.length) _utf8CaretByte = (size_t)_utf8Input.length;
    }

    size_t blen = strlen(_utf8Input.text);
    MfScriptInfo info = mf_utf8_analyze(_utf8Input.text, blen);
    bool isAscii = mf_simd_is_ascii((const uint8_t *)_utf8Input.text, blen);
    MfRect badgeRow = mf_rect_split_top(&ul, 22.0f, 6.0f);
    float bx = badgeRow.x;
    if (info.has_arabic)          { [_ui badge:"Arabic"   x:bx y:badgeRow.y colorHex:0x10B981]; bx += 64.0f; }
    if (info.has_rtl)             { [_ui badge:"RTL"      x:bx y:badgeRow.y colorHex:0x0284C7]; bx += 46.0f; }
    if (info.rtl_dominant)        { [_ui badge:"RTL Dom"  x:bx y:badgeRow.y colorHex:0x8B5CF6]; bx += 74.0f; }
    if (info.has_combining_marks) { [_ui badge:"Harakat"  x:bx y:badgeRow.y colorHex:0xF59E0B]; bx += 72.0f; }
    if (info.has_emoji)           { [_ui badge:"Emoji"    x:bx y:badgeRow.y colorHex:0xEC4899]; bx += 58.0f; }
    [_ui badge:(isAscii ? "SIMD: ASCII" : "SIMD: UTF-8") x:bx y:badgeRow.y colorHex:(isAscii ? 0x10B981 : 0x64748B)];

    MfRect statLine = mf_rect_split_top(&ul, 16.0f, 7.0f);
    char scBuf[96];
    snprintf(scBuf, sizeof(scBuf), "CP: %u · Clusters: %u · Bytes: %zu · Split: %.0f%%",
             info.codepoint_count, info.cluster_count, blen, sp.clamped_ratio * 100.0f);
    [ctx drawTextClipped:scBuf x:statLine.x y:(statLine.y + 8.0f) maxWidth:statLine.w
                    font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    MfRect caretRow = mf_rect_split_top(&ul, 26.0f, 7.0f);
    MfRect cPrev = mf_rect_split_left(&caretRow, 108.0f, 6.0f);
    MfRect cNext = mf_rect_split_left(&caretRow, 108.0f, 8.0f);
    if ([_ui button:"◀ Prev" rect:mf_r4(cPrev) variant:MF_BTN_SECONDARY]) {
        _utf8CaretByte = mf_utf8_prev_cluster(_utf8Input.text, blen, _utf8CaretByte);
    }
    if ([_ui button:"Next ▶" rect:mf_r4(cNext) variant:MF_BTN_SECONDARY]) {
        _utf8CaretByte = mf_utf8_next_cluster(_utf8Input.text, blen, _utf8CaretByte);
    }
    char caretInfo[64];
    snprintf(caretInfo, sizeof(caretInfo), "Caret byte: %zu/%zu", _utf8CaretByte, blen);
    [ctx drawTextClipped:caretInfo x:caretRow.x y:(caretRow.y + 13.0f) maxWidth:caretRow.w
                    font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];

    MfRect truncSl = mf_rect_split_top(&ul, 34.0f, 7.0f);
    [_ui slider:"Cluster-Safe Truncation Limit" id:"utf8_trunc" rect:mf_r4(truncSl)
          value:&_utf8MaxClusters min:4.0f max:24.0f format:"%.0f clusters"];

    char truncBuf[256];
    mf_utf8_truncate_clusters(_utf8Input.text, (size_t)_utf8MaxClusters, truncBuf, sizeof(truncBuf));
    MfRect truncBox = mf_rect_split_top(&ul, 44.0f, 8.0f);
    [ctx drawRoundedRect:mf_r4(truncBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"Truncated (…):" x:(truncBox.x + 10.0f) y:(truncBox.y + 12.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawTextClipped:truncBuf x:(truncBox.x + 10.0f) y:(truncBox.y + 30.0f) maxWidth:(truncBox.w - 20.0f)
                    font:(info.has_arabic ? MF_FONT_ARABIC : MF_FONT_SANS) size:12.5f bold:NO
                   color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    char isoBuf[320];
    size_t isoBytes = mf_utf8_bidi_isolate(_utf8Input.text, isoBuf, sizeof(isoBuf));
    MfRect isoBox = ul;
    [ctx drawRoundedRect:mf_r4(isoBox) fill:_ui.theme.pill border:_ui.theme.accent radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    char isoHdr[96];
    snprintf(isoHdr, sizeof(isoHdr), "FSI (U+2068) … PDI (U+2069) BiDi Isolated · %zu B", isoBytes);
    [ctx drawTextClipped:isoHdr x:(isoBox.x + 10.0f) y:(isoBox.y + 14.0f) maxWidth:(isoBox.w - 20.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];
    char mixedMenu[380];
    snprintf(mixedMenu, sizeof(mixedMenu), "Menu Item: %s  [⌘K]", isoBuf);
    [ctx drawTextClipped:mixedMenu x:(isoBox.x + 10.0f) y:(isoBox.y + 38.0f) maxWidth:(isoBox.w - 20.0f)
                    font:(info.has_arabic ? MF_FONT_ARABIC : MF_FONT_SANS) size:13.0f bold:NO
                   color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* --- Right Pane: 100,000-Row O(1) Virtualized List with Hardware Scissor Clipping --- */
    MfRect vrPane = sp.pane_b;
    MfRect jumpRow = mf_rect_split_top(&vrPane, 28.0f, 6.0f);
    float qW[4] = { 1, 1, 1, 1 };
    MfRect jBtns[4];
    mf_layout_hstack(jumpRow, qW, 4, 6.0f, jBtns);
    if ([_ui button:"Top (#0)"    rect:mf_r4(jBtns[0]) variant:MF_BTN_SECONDARY]) mf_scroll_view_scroll_to(&_vlistScroll, 0.0f, 0.0f, !_ui.reducedMotion);
    if ([_ui button:"Row #42k"    rect:mf_r4(jBtns[1]) variant:MF_BTN_PRIMARY])   mf_scroll_view_scroll_to(&_vlistScroll, 0.0f, 42000.0f * 32.0f, !_ui.reducedMotion);
    if ([_ui button:"Row #75k"    rect:mf_r4(jBtns[2]) variant:MF_BTN_SECONDARY]) mf_scroll_view_scroll_to(&_vlistScroll, 0.0f, 75000.0f * 32.0f, !_ui.reducedMotion);
    if ([_ui button:"End (#100k)" rect:mf_r4(jBtns[3]) variant:MF_BTN_PILL])      mf_scroll_view_scroll_to(&_vlistScroll, 0.0f, 99990.0f * 32.0f, !_ui.reducedMotion);

    MfRect vMetaR = mf_rect_split_top(&vrPane, 18.0f, 6.0f);
    MfRect vWell  = vrPane;
    [ctx drawRoundedRect:mf_r4(vWell) fill:_ui.theme.pill border:_ui.theme.border radius:9.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect listVp = mf_rect_inset(vWell, 2.0f, 2.0f);

    MfVirtualListInfo vlist = [_ui beginVirtualList:"studio_100k_list"
                                               rect:mf_r4(listVp)
                                          rowHeight:32.0f
                                         totalCount:100000
                                           overscan:2
                                              state:&_vlistScroll];

    static const char *kRowCats[6] = { "GPU SDF", "NEON SIMD", "CoreAudio", "BiDi UTF-8", "SlabPool", "MPSC Bus" };
    static const uint32_t kRowCols[6] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B, 0xEC4899, 0x06B6D4 };

    for (uint32_t idx = vlist.range.first_idx; idx < vlist.range.last_idx; idx++) {
        uint32_t cat = idx % 6u;
        char rowA11y[48];
        snprintf(rowA11y, sizeof(rowA11y), "Event #%05u %s", idx, kRowCats[cat]);
        MfVirtualRowResult row = [_ui virtualListRow:&vlist index:idx selected:&_vlistSelected label:rowA11y];
        simd_float4 rr = row.rect;
        float cy = rr.y + rr.w * 0.5f;

        /* Colored category dot */
        [ctx drawRoundedRect:simd_make_float4(rr.x + 12.0f, cy - 3.5f, 7.0f, 7.0f)
                        fill:mf_rgba(kRowCols[cat], 1.0f) border:simd_make_float4(0)
                      radius:3.5f borderWidth:0.0f clip:mf_no_clip() overlay:NO];

        char idxStr[16], titleStr[56], metStr[24];
        snprintf(idxStr, sizeof(idxStr), "#%05u", idx);
        snprintf(titleStr, sizeof(titleStr), "%s · Frame Dispatch", kRowCats[cat]);
        float latMs = 0.14f + (float)((idx * 37u) % 68u) * 0.01f;
        snprintf(metStr, sizeof(metStr), "%.2f ms", latMs);

        [ctx drawText:idxStr x:(rr.x + 26.0f) y:cy align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:10.5f bold:YES
                color:(row.selected ? _ui.theme.accent : _ui.theme.text_muted) alpha:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawTextClipped:titleStr x:(rr.x + 84.0f) y:cy maxWidth:fmaxf(60.0f, rr.z - 166.0f)
                        font:MF_FONT_SANS size:11.5f bold:(row.selected ? YES : NO)
                       color:_ui.theme.text_primary alpha:1.0f overlay:NO];
        [ctx drawText:metStr x:(rr.x + rr.z - 22.0f) y:cy align:MF_ALIGN_RIGHT
                 font:MF_FONT_MONO size:10.0f bold:YES
                color:mf_rgba(kRowCols[cat], 1.0f) alpha:1.0f clip:mf_no_clip() overlay:NO];
    }
    [_ui endVirtualList];

    uint32_t visN = (vlist.range.last_idx > vlist.range.first_idx) ? (vlist.range.last_idx - vlist.range.first_idx) : 0u;
    char vMetaBuf[112];
    snprintf(vMetaBuf, sizeof(vMetaBuf), "100,000 Rows · O(1) Drawn: %u [%u..%u) · Selected: #%d · Scissor Clipped",
             visN, vlist.range.first_idx, vlist.range.last_idx, _vlistSelected);
    [ctx drawTextClipped:vMetaBuf x:vMetaR.x y:(vMetaR.y + 9.0f) maxWidth:vMetaR.w
                    font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* --- Bottom-Left: Declarative Rect Splits, HStack, VStack & Grid --- */
    [_ui card:mf_r4(botCols[0]) title:"Declarative Layout (Splits · HStack · VStack · Grid)" elevation:9.0f];
    MfRect ur = mf_rect_pad(botCols[0], (MfEdgeInsets){ 40.0f, 16.0f, 12.0f, 16.0f });

    const char *lModes[4] = { "Splits", "HStack", "VStack", "Grid" };
    MfRect segR = mf_rect_split_top(&ur, 26.0f, 8.0f);
    [_ui segmentedControl:"lay_mode" rect:mf_r4(segR) labels:lModes count:4 selected:&_layoutMode];

    MfRect lSlRow = mf_rect_split_top(&ur, 34.0f, 8.0f);
    MfRect lSl[2];
    mf_layout_hstack(lSlRow, halfW, 2, 10.0f, lSl);
    [_ui slider:"Gap (px)"     id:"lay_gap"  rect:mf_r4(lSl[0]) value:&_layoutGap      min:2.0f max:16.0f format:"%.0f px"];
    [_ui slider:"Grid Columns" id:"lay_cols" rect:mf_r4(lSl[1]) value:&_layoutGridCols min:2.0f max:4.0f  format:"%.0f cols"];

    [ctx drawRoundedRect:mf_r4(ur) fill:_ui.theme.pill border:_ui.theme.border radius:9.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect inner = mf_rect_inset(ur, 8.0f, 8.0f);
    const uint32_t boxHex[6] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B, 0xEC4899, 0x06B6D4 };

    if (_layoutMode == 0) {
        MfRect rem = inner;
        MfRect hdr = mf_rect_split_top(&rem, 30.0f, _layoutGap);
        MfRect side = mf_rect_split_left(&rem, 96.0f, _layoutGap);
        MfRect foot = mf_rect_split_bottom(&rem, 26.0f, _layoutGap);
        MfRect parts[4] = { hdr, side, rem, foot };
        const char *pNames[4] = { "Header", "Left", "Main", "Footer" };
        for (int i = 0; i < 4; i++) {
            [ctx drawRoundedRect:mf_r4(parts[i]) fill:mf_rgba(boxHex[i], _dark ? 0.28f : 0.16f)
                          border:mf_rgba(boxHex[i], 0.9f) radius:6.0f borderWidth:1.2f clip:mf_no_clip() overlay:NO];
            char dim[48];
            snprintf(dim, sizeof(dim), "%s %.0f×%.0f", pNames[i], parts[i].w, parts[i].h);
            [ctx drawText:dim x:(parts[i].x + parts[i].w * 0.5f) y:(parts[i].y + parts[i].h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_r4(parts[i]) overlay:NO];
        }
    } else if (_layoutMode == 1) {
        float wts[4] = { 1.0f, 2.0f, 1.5f, 1.0f };
        MfRect out[4];
        mf_layout_hstack(inner, wts, 4, _layoutGap, out);
        for (int i = 0; i < 4; i++) {
            [ctx drawRoundedRect:mf_r4(out[i]) fill:mf_rgba(boxHex[i], _dark ? 0.28f : 0.16f)
                          border:mf_rgba(boxHex[i], 0.9f) radius:6.0f borderWidth:1.2f clip:mf_no_clip() overlay:NO];
            char dim[32];
            snprintf(dim, sizeof(dim), "w=%.1f", wts[i]);
            [ctx drawText:dim x:(out[i].x + out[i].w * 0.5f) y:(out[i].y + out[i].h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_no_clip() overlay:NO];
        }
    } else if (_layoutMode == 2) {
        float wts[4] = { 1.0f, 1.8f, 1.2f, 1.0f };
        MfRect out[4];
        mf_layout_vstack(inner, wts, 4, _layoutGap, out);
        for (int i = 0; i < 4; i++) {
            [ctx drawRoundedRect:mf_r4(out[i]) fill:mf_rgba(boxHex[i], _dark ? 0.28f : 0.16f)
                          border:mf_rgba(boxHex[i], 0.9f) radius:6.0f borderWidth:1.2f clip:mf_no_clip() overlay:NO];
            char dim[48];
            snprintf(dim, sizeof(dim), "VStack[%d] w=%.1f", i, wts[i]);
            [ctx drawText:dim x:(out[i].x + out[i].w * 0.5f) y:(out[i].y + out[i].h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_no_clip() overlay:NO];
        }
    } else {
        int cols = (int)roundf(_layoutGridCols);
        if (cols < 2) cols = 2;
        if (cols > 4) cols = 4;
        float rowH = (inner.h - _layoutGap) * 0.5f;
        int total = cols * 2;
        for (int i = 0; i < total; i++) {
            MfRect gc = mf_layout_grid_cell(inner, cols, i, rowH, _layoutGap, _layoutGap);
            uint32_t hx = boxHex[i % 6];
            [ctx drawRoundedRect:mf_r4(gc) fill:mf_rgba(hx, _dark ? 0.28f : 0.16f)
                          border:mf_rgba(hx, 0.9f) radius:6.0f borderWidth:1.2f clip:mf_no_clip() overlay:NO];
            char dim[24];
            snprintf(dim, sizeof(dim), "#%d", i + 1);
            [ctx drawText:dim x:(gc.x + gc.w * 0.5f) y:(gc.y + gc.h * 0.5f)
                    align:MF_ALIGN_CENTER font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_primary
                    alpha:1.0f clip:mf_no_clip() overlay:NO];
        }
    }

    /* --- Bottom-Right: Bounded UndoStack (⌘Z / ⇧⌘Z) --- */
    [_ui card:mf_r4(botCols[1]) title:"Bounded UndoStack (⌘Z Undo · ⇧⌘Z Redo · 16-Slot Ring)" elevation:9.0f];
    MfRect uc = mf_rect_pad(botCols[1], (MfEdgeInsets){ 40.0f, 16.0f, 12.0f, 16.0f });

    MfRect uBtnRow = mf_rect_split_top(&uc, 28.0f, 10.0f);
    float uW[4] = { 1, 1, 1, 1 };
    MfRect uBtns[4];
    mf_layout_hstack(uBtnRow, uW, 4, 8.0f, uBtns);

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
    if ([_ui button:"↶ Undo" rect:mf_r4(uBtns[2]) variant:MF_BTN_SECONDARY]) {
        if (studio_undo_step_back(&_undoStack)) [_ui pushToast:"Undo applied" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
    }
    if ([_ui button:"↷ Redo" rect:mf_r4(uBtns[3]) variant:MF_BTN_SECONDARY]) {
        if (studio_undo_step_forward(&_undoStack)) [_ui pushToast:"Redo applied" accentHex:0x10B981 duration:1.8f];
    }

    curDoc = studio_undo_current(&_undoStack);
    MfRect docBox = mf_rect_split_top(&uc, 66.0f, 10.0f);
    [ctx drawRoundedRect:mf_r4(docBox) fill:_ui.theme.pill border:mf_rgba(kAccentPalette[curDoc.hue_idx], 0.85f)
                  radius:9.0f borderWidth:1.4f clip:mf_no_clip() overlay:NO];
    char docLine1[72], docLine2[72];
    snprintf(docLine1, sizeof(docLine1), "Score: %d  ·  Palette: %s", curDoc.score, kAccentLabels[curDoc.hue_idx]);
    snprintf(docLine2, sizeof(docLine2), "Last Action: %s  ·  Cursor %d/%d", curDoc.note, _undoStack.cursor + 1, _undoStack.count);
    [ctx drawText:docLine1 x:(docBox.x + 12.0f) y:(docBox.y + 22.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_SANS size:13.0f bold:YES color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawTextClipped:docLine2 x:(docBox.x + 12.0f) y:(docBox.y + 46.0f) maxWidth:(docBox.w - 24.0f)
                    font:MF_FONT_MONO size:10.5f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* 8-Slot Undo Ring Visualization */
    [ctx drawRoundedRect:mf_r4(uc) fill:_ui.theme.pill border:_ui.theme.border radius:9.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect slotsArea = mf_rect_inset(uc, 10.0f, 10.0f);
    for (int i = 0; i < 8; i++) {
        MfRect sc = mf_layout_grid_cell(slotsArea, 8, i, slotsArea.h, 6.0f, 0.0f);
        BOOL used = (i < _undoStack.count);
        BOOL active = (i == _undoStack.cursor);
        BOOL isRedo = (used && i > _undoStack.cursor);
        simd_float4 fill = active ? _ui.theme.accent
                         : (isRedo ? mf_rgba(0xF59E0B, 0.22f)
                                   : (used ? _ui.theme.surface : simd_make_float4(0)));
        simd_float4 bord = active ? _ui.theme.accent : (isRedo ? _ui.theme.warning : _ui.theme.border);
        [ctx drawRoundedRect:mf_r4(sc) fill:fill border:bord radius:7.0f borderWidth:(active ? 1.8f : 1.0f) clip:mf_no_clip() overlay:NO];
        char sn[16];
        snprintf(sn, sizeof(sn), used ? "%d" : "—", used ? _undoStack.items[i].score : 0);
        [ctx drawText:sn x:(sc.x + sc.w * 0.5f) y:(sc.y + sc.h * 0.38f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:11.0f bold:YES
                color:(active ? mf_rgba(0xFFFFFF, 1.0f) : _ui.theme.text_primary) alpha:(used ? 1.0f : 0.4f)
                 clip:mf_no_clip() overlay:NO];
        const char *tag = active ? "NOW" : (isRedo ? "REDO" : (used ? "PAST" : "FREE"));
        [ctx drawText:tag x:(sc.x + sc.w * 0.5f) y:(sc.y + sc.h * 0.72f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:8.5f bold:YES
                color:(active ? mf_rgba(0xE0F2FE, 1.0f) : _ui.theme.text_muted) alpha:0.9f
                 clip:mf_no_clip() overlay:NO];
    }
    return NO;
}

/* =========================================================================
 * Tab 3: ARM64 NEON SIMD, Math, SlabPool, StringInterner, MPSC & ParallelFor
 * ========================================================================= */
- (BOOL)drawMathMemTab:(MFMetalContext *)ctx area:(MfRect)area {
    MfRect topRow = mf_rect_split_top(&area, 350.0f, 14.0f);
    MfRect botRow = area;
    float halfW[2] = { 1, 1 };
    float thirdW[3] = { 1, 1, 1 };
    float fourW[4] = { 1, 1, 1, 1 };
    MfRect topCols[2], botCols[2];
    mf_layout_hstack(topRow, halfW, 2, 16.0f, topCols);
    mf_layout_hstack(botRow, halfW, 2, 16.0f, botCols);

    /* --- Card 3A: ARM64 NEON & Hand-Tuned ASM (Oklab · Cull · MinMax · Dot · ASCII) --- */
    [_ui card:mf_r4(topCols[0]) title:"ARM64 NEON & ASM (v5.0) · Oklab · MinMax · Dot · ASCII" elevation:9.0f];
    MfRect sArea = mf_rect_pad(topCols[0], (MfEdgeInsets){ 38.0f, 14.0f, 10.0f, 14.0f });

    MfRect sBtnRow = mf_rect_split_top(&sArea, 26.0f, 7.0f);
    MfRect sb[3];
    mf_layout_hstack(sBtnRow, thirdW, 3, 8.0f, sb);
    if ([_ui button:"Run ASM+NEON" rect:mf_r4(sb[0]) variant:MF_BTN_PRIMARY]) {
        studio_simd_run(&_simd);
        [_ui pushToast:"ARM64 ASM + NEON + Radix Sort verified" accentHex:0x10B981 duration:1.8f];
    }
    if ([_ui button:"Shift Cull Box" rect:mf_r4(sb[1]) variant:MF_BTN_SECONDARY]) {
        _simd.clip_phase = (_simd.clip_phase + 1) % 4;
        static const MfRect kClips[4] = {
            { 0.20f, 0.16f, 0.56f, 0.66f },
            { 0.04f, 0.08f, 0.44f, 0.80f },
            { 0.48f, 0.12f, 0.48f, 0.74f },
            { 0.28f, 0.26f, 0.42f, 0.48f }
        };
        _simd.clip_norm = kClips[_simd.clip_phase];
        studio_simd_run(&_simd);
    }
    if ([_ui button:"Cycle Oklab" rect:mf_r4(sb[2]) variant:MF_BTN_PILL]) {
        _simd.oklab_pair_idx = (_simd.oklab_pair_idx + 1) % 3;
    }

    /* Oklab Perceptual vs Naive sRGB Gradient Comparison */
    MfRect okBox = mf_rect_split_top(&sArea, 58.0f, 7.0f);
    [ctx drawRoundedRect:mf_r4(okBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfColor4 cA = mf_hex_to_color4(kOklabPairs[_simd.oklab_pair_idx][0], 1.0f);
    MfColor4 cB = mf_hex_to_color4(kOklabPairs[_simd.oklab_pair_idx][1], 1.0f);
    float swX = okBox.x + 106.0f;
    float swW = (okBox.w - 116.0f) / 16.0f;
    [ctx drawText:"Oklab Lerp:" x:(okBox.x + 10.0f) y:(okBox.y + 17.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"sRGB Lerp:"  x:(okBox.x + 10.0f) y:(okBox.y + 41.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.2f bold:NO  color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    for (int i = 0; i < 16; i++) {
        float t = (float)i / 15.0f;
        MfColor4 okC = mf_color_oklab_lerp(cA, cB, t);
        simd_float4 srgbC = simd_make_float4(cA.r + (cB.r - cA.r) * t,
                                             cA.g + (cB.g - cA.g) * t,
                                             cA.b + (cB.b - cA.b) * t, 1.0f);
        [ctx drawRoundedRect:simd_make_float4(swX + (float)i * swW, okBox.y + 7.0f, swW - 1.5f, 18.0f)
                        fill:mf_c4_to_simd(okC) border:simd_make_float4(0) radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
        [ctx drawRoundedRect:simd_make_float4(swX + (float)i * swW, okBox.y + 32.0f, swW - 1.5f, 18.0f)
                        fill:srgbC border:simd_make_float4(0) radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    }

    /* Spatial Cull Field (mf_simd_cull_rects) */
    MfRect cullBox = mf_rect_split_top(&sArea, 114.0f, 7.0f);
    simd_float4 fieldBg = _dark ? mf_rgba(0x091020, 1.0f) : mf_rgba(0x0F172A, 0.94f);
    [ctx drawRoundedRect:mf_r4(cullBox) fill:fieldBg border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect cf = mf_rect_pad(cullBox, (MfEdgeInsets){ 21.0f, 10.0f, 7.0f, 10.0f });

    char cullHdr[88];
    snprintf(cullHdr, sizeof(cullHdr), "mf_simd_cull_rects · Vis %zu/48 · 2048-rect: %.1f µs · %s",
             _simd.demo_vis_count, _simd.cull_us, _simd.used_arm64_asm ? "ARM64 ASM" : "SIMD");
    [ctx drawTextClipped:cullHdr x:(cullBox.x + 10.0f) y:(cullBox.y + 11.0f) maxWidth:(cullBox.w - 20.0f)
                    font:MF_FONT_MONO size:9.2f bold:YES color:mf_rgba(0x94A3B8, 1.0f) alpha:1.0f overlay:NO];

    for (int i = 0; i < STUDIO_SIMD_DEMO_RECTS; i++) {
        MfRect nr = _simd.demo_rects[i];
        simd_float4 rr = simd_make_float4(cf.x + nr.x * cf.w, cf.y + nr.y * cf.h, nr.w * cf.w, nr.h * cf.h);
        BOOL vis = (_simd.demo_visible[i] != 0);
        simd_float4 fill = vis ? mf_rgba(0x10B981, 0.78f) : mf_rgba(0x475569, 0.25f);
        simd_float4 bord = vis ? mf_rgba(0x34D399, 0.95f) : mf_rgba(0x64748B, 0.35f);
        [ctx drawRoundedRect:rr fill:fill border:bord radius:3.0f borderWidth:0.8f clip:mf_r4(cf) overlay:NO];
    }
    simd_float4 clipPx = simd_make_float4(cf.x + _simd.clip_norm.x * cf.w,
                                          cf.y + _simd.clip_norm.y * cf.h,
                                          _simd.clip_norm.w * cf.w,
                                          _simd.clip_norm.h * cf.h);
    [ctx drawRoundedRect:clipPx fill:simd_make_float4(_ui.theme.accent.x, _ui.theme.accent.y, _ui.theme.accent.z, 0.12f)
                  border:_ui.theme.accent radius:5.0f borderWidth:1.6f clip:mf_no_clip() overlay:NO];

    /* Bottom 3 Live ARM64 ASM Telemetry Pills: _mf_asm_minmax_f32 · _mf_asm_dot_f32 · _mf_asm_is_ascii */
    MfRect sBot[3];
    mf_layout_hstack(sArea, thirdW, 3, 7.0f, sBot);

    [ctx drawRoundedRect:mf_r4(sBot[0]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"ASM MINMAX 4K" x:(sBot[0].x + 8.0f) y:(sBot[0].y + 13.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:8.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    char mm1[40], mm2[40];
    snprintf(mm1, sizeof(mm1), "[%.0f, %.0f]", _simd.sig_min, _simd.sig_max);
    snprintf(mm2, sizeof(mm2), "%.2f µs · 16f/it", _simd.asm_minmax_us);
    [ctx drawTextClipped:mm1 x:(sBot[0].x + 8.0f) y:(sBot[0].y + 33.0f) maxWidth:(sBot[0].w - 14.0f)
                    font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    [ctx drawTextClipped:mm2 x:(sBot[0].x + 8.0f) y:(sBot[0].y + 52.0f) maxWidth:(sBot[0].w - 14.0f)
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];

    [ctx drawRoundedRect:mf_r4(sBot[1]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"ASM FMA DOT 4K" x:(sBot[1].x + 8.0f) y:(sBot[1].y + 13.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:8.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    char dt1[40], dt2[40];
    snprintf(dt1, sizeof(dt1), "dot = %.2f", _simd.asm_dot_val);
    snprintf(dt2, sizeof(dt2), "%.2f µs · 4xFMA", _simd.asm_dot_us);
    [ctx drawTextClipped:dt1 x:(sBot[1].x + 8.0f) y:(sBot[1].y + 33.0f) maxWidth:(sBot[1].w - 14.0f)
                    font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    [ctx drawTextClipped:dt2 x:(sBot[1].x + 8.0f) y:(sBot[1].y + 52.0f) maxWidth:(sBot[1].w - 14.0f)
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];

    [ctx drawRoundedRect:mf_r4(sBot[2]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    [ctx drawText:"ASM 64B ASCII" x:(sBot[2].x + 8.0f) y:(sBot[2].y + 13.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:8.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    char asc1[40], asc2[40];
    snprintf(asc1, sizeof(asc1), "ASC:%s UTF:%s", _simd.asm_ascii_pure_ok ? "T" : "F", _simd.asm_ascii_utf8_ok ? "T" : "F");
    if (_simd.asm_ascii_us < 0.1f) {
        snprintf(asc2, sizeof(asc2), "%.1f ns · 64B/it", fmaxf(1.0f, _simd.asm_ascii_us * 1000.0f));
    } else {
        snprintf(asc2, sizeof(asc2), "%.2f µs · 64B/it", _simd.asm_ascii_us);
    }
    [ctx drawTextClipped:asc1 x:(sBot[2].x + 8.0f) y:(sBot[2].y + 33.0f) maxWidth:(sBot[2].w - 14.0f)
                    font:MF_FONT_MONO size:10.5f bold:YES color:_ui.theme.success alpha:1.0f overlay:NO];
    [ctx drawTextClipped:asc2 x:(sBot[2].x + 8.0f) y:(sBot[2].y + 52.0f) maxWidth:(sBot[2].w - 14.0f)
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* --- Card 3B: Kalman1D (3σ Gate) · Bayesian EIG · WLS Regression --- */
    [_ui card:mf_r4(topCols[1]) title:"Kalman1D (3σ Gate) · Bayesian EIG · WLS Regression" elevation:9.0f];
    MfRect mRight = mf_rect_pad(topCols[1], (MfEdgeInsets){ 40.0f, 16.0f, 12.0f, 16.0f });

    /* Top half: Kalman1D */
    MfRect kSec = mf_rect_split_top(&mRight, 148.0f, 10.0f);
    MfRect kBtnRow = mf_rect_split_top(&kSec, 26.0f, 6.0f);
    MfRect kBtns[3];
    mf_layout_hstack(kBtnRow, thirdW, 3, 6.0f, kBtns);
    if ([_ui button:"Step Kalman"  rect:mf_r4(kBtns[0]) variant:MF_BTN_PRIMARY])   [self stepKalmanSampleWithOutlier:NO];
    if ([_ui button:"5σ Outlier"   rect:mf_r4(kBtns[1]) variant:MF_BTN_DANGER])    [self stepKalmanSampleWithOutlier:YES];
    if ([_ui button:"Reset Filter" rect:mf_r4(kBtns[2]) variant:MF_BTN_SECONDARY]) {
        mf_kalman_init(&_kalman, 1.5f, 9.0f, 3.0f);
        _kalmanCount = 0;
        for (int i = 0; i < 8; i++) [self stepKalmanSampleWithOutlier:NO];
    }
    MfRect kFoot = mf_rect_split_bottom(&kSec, 16.0f, 4.0f);
    [ctx drawRoundedRect:mf_r4(kSec) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    if (_kalmanCount >= 2) {
        float minV = 25.0f, maxV = 105.0f;
        float px = kSec.x + 10.0f, pw = kSec.w - 20.0f;
        float py = kSec.y + 10.0f, ph = kSec.h - 20.0f;
        simd_float2 prevEst = simd_make_float2(0, 0);
        for (int i = 0; i < _kalmanCount; i++) {
            float tx = px + ((float)i / (float)(_kalmanCount - 1)) * pw;
            float ry = py + ph * (1.0f - fmaxf(0.0f, fminf(1.0f, (_kalmanRaw[i] - minV) / (maxV - minV))));
            float ey = py + ph * (1.0f - fmaxf(0.0f, fminf(1.0f, (_kalmanEst[i] - minV) / (maxV - minV))));
            simd_float4 dotCol = _kalmanOutlier[i] ? _ui.theme.danger : mf_rgba(0x94A3B8, 0.85f);
            float r = _kalmanOutlier[i] ? 4.0f : 2.6f;
            [ctx drawRoundedRect:simd_make_float4(tx - r, ry - r, r * 2.0f, r * 2.0f)
                            fill:dotCol border:simd_make_float4(0) radius:r borderWidth:0.0f clip:mf_no_clip() overlay:NO];
            simd_float2 ep = simd_make_float2(tx, ey);
            if (i > 0) [ctx drawLineFrom:prevEst to:ep color:_ui.theme.accent thickness:2.2f dashed:0.0f flowSpeed:0.0f overlay:NO];
            prevEst = ep;
        }
    }
    char kStat[96];
    snprintf(kStat, sizeof(kStat), "Kalman μ=%.2f · σ=%.2f · Obs=%u · Outliers Gated=%u",
             _kalman.mean, mf_kalman_stddev(&_kalman), _kalman.observations, _kalman.outliers);
    [ctx drawTextClipped:kStat x:kFoot.x y:(kFoot.y + 8.0f) maxWidth:kFoot.w
                    font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* Bottom half: BetaBinomial (left) + WLS Regression (right) */
    MfRect bwCols[2];
    mf_layout_hstack(mRight, halfW, 2, 10.0f, bwCols);

    MfRect betaBox = bwCols[0];
    MfRect bBtns = mf_rect_split_top(&betaBox, 24.0f, 6.0f);
    MfRect bb[2];
    mf_layout_hstack(bBtns, halfW, 2, 6.0f, bb);
    if ([_ui button:"Hit ✓"  rect:mf_r4(bb[0]) variant:MF_BTN_PRIMARY]) mf_beta_observe(&_beta, true);
    if ([_ui button:"Miss ✗" rect:mf_r4(bb[1]) variant:MF_BTN_DANGER])  mf_beta_observe(&_beta, false);
    [ctx drawRoundedRect:mf_r4(betaBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    float a = _beta.alpha, b = _beta.beta;
    float mode = (a > 1.0f && b > 1.0f) ? (a - 1.0f) / (a + b - 2.0f) : 0.5f;
    float peak = powf(fmaxf(0.01f, mode), a - 1.0f) * powf(fmaxf(0.01f, 1.0f - mode), b - 1.0f);
    if (peak < 1e-6f) peak = 1.0f;
    simd_float2 prevB = simd_make_float2(0, 0);
    for (int i = 0; i <= 24; i++) {
        float x = 0.02f + 0.96f * ((float)i / 24.0f);
        float dens = (powf(x, a - 1.0f) * powf(1.0f - x, b - 1.0f)) / peak;
        float gx = betaBox.x + 8.0f + ((float)i / 24.0f) * (betaBox.w - 16.0f);
        float gy = betaBox.y + betaBox.h - 22.0f - fminf(1.0f, dens) * (betaBox.h - 36.0f);
        simd_float2 pt = simd_make_float2(gx, gy);
        if (i > 0) [ctx drawLineFrom:prevB to:pt color:_ui.theme.success thickness:2.0f dashed:0.0f flowSpeed:0.0f overlay:NO];
        prevB = pt;
    }
    char betaStat[64];
    snprintf(betaStat, sizeof(betaStat), "α%.0f/β%.0f · EIG %.3fb", _beta.alpha, _beta.beta, mf_beta_info_gain_bits(&_beta));
    [ctx drawTextClipped:betaStat x:(betaBox.x + 8.0f) y:(betaBox.y + betaBox.h - 10.0f) maxWidth:(betaBox.w - 16.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    MfRect wlsBox = bwCols[1];
    MfRect wTop = mf_rect_split_top(&wlsBox, 24.0f, 6.0f);
    if ([_ui button:"Resample WLS" rect:mf_r4(wTop) variant:MF_BTN_SECONDARY]) [self resampleWls];
    [ctx drawRoundedRect:mf_r4(wlsBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    float wx0 = wlsBox.x + 10.0f, ww = wlsBox.w - 20.0f;
    float wy0 = wlsBox.y + 10.0f, wh = wlsBox.h - 30.0f;
    for (int i = 0; i < 10; i++) {
        float nx = (_wlsX[i] - 1.0f) / 9.0f;
        float ny = fmaxf(0.0f, fminf(1.0f, (_wlsY[i] - 2.0f) / 24.0f));
        float sx = wx0 + nx * ww, sy = wy0 + wh * (1.0f - ny);
        [ctx drawRoundedRect:simd_make_float4(sx - 3.0f, sy - 3.0f, 6.0f, 6.0f)
                        fill:_ui.theme.warning border:simd_make_float4(0) radius:3.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
    }
    if (_wlsFit.valid) {
        float yL = (_wlsFit.intercept + _wlsFit.slope * 1.0f - 2.0f) / 24.0f;
        float yR = (_wlsFit.intercept + _wlsFit.slope * 10.0f - 2.0f) / 24.0f;
        [ctx drawLineFrom:simd_make_float2(wx0, wy0 + wh * (1.0f - fmaxf(0.0f, fminf(1.0f, yL))))
                       to:simd_make_float2(wx0 + ww, wy0 + wh * (1.0f - fmaxf(0.0f, fminf(1.0f, yR))))
                    color:_ui.theme.accent thickness:2.2f dashed:0.0f flowSpeed:0.0f overlay:NO];
    }
    char wlsStat[64];
    snprintf(wlsStat, sizeof(wlsStat), "m=%.2f · R²=%.3f", _wlsFit.slope, _wlsFit.r_squared);
    [ctx drawTextClipped:wlsStat x:(wlsBox.x + 8.0f) y:(wlsBox.y + wlsBox.h - 10.0f) maxWidth:(wlsBox.w - 16.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* --- Card 3C: SlabPool · SmallBlockPool (v5.0) · Interner · FrameArena --- */
    [_ui card:mf_r4(botCols[0]) title:"SlabPool · SmallBlockPool (v5.0) · Interner · Arena" elevation:9.0f];
    MfRect mArea = mf_rect_pad(botCols[0], (MfEdgeInsets){ 38.0f, 14.0f, 10.0f, 14.0f });

    /* Section 1: Guard-Canaried MfSlabPool */
    MfRect slBtnsR = mf_rect_split_top(&mArea, 24.0f, 5.0f);
    MfRect slb[4];
    mf_layout_hstack(slBtnsR, fourW, 4, 6.0f, slb);
    if ([_ui button:"Alloc Slab" rect:mf_r4(slb[0]) variant:MF_BTN_PRIMARY]) {
        static const uint32_t hc[4] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B };
        static const char *hn[4] = { "Node", "Buf", "Mesh", "Audio" };
        MfSlabHandle nh;
        if (studio_slab_alloc(&_slab, hn[_slab.spawn_seq % 4], hc[_slab.spawn_seq % 4], &nh)) {
            char msg[32]; snprintf(msg, sizeof(msg), "Alloc #%u g%u", nh.index, nh.gen);
            [self refreshSlabStatus:msg];
        } else {
            [self refreshSlabStatus:"Pool Full"];
        }
    }
    if ([_ui button:"Free Slot" rect:mf_r4(slb[1]) variant:MF_BTN_SECONDARY]) {
        MfSlabHandle fh;
        if (studio_slab_free_first(&_slab, &fh)) {
            char msg[32]; snprintf(msg, sizeof(msg), "Freed #%u", fh.index);
            [self refreshSlabStatus:msg];
        }
    }
    if ([_ui button:"Stale UAF" rect:mf_r4(slb[2]) variant:MF_BTN_DANGER]) {
        if (_slab.has_stale_handle && !mf_slab_pool_free(_slab.pool, _slab.stale_handle)) {
            [self refreshSlabStatus:"UAF Blocked!"];
            [_ui pushToast:"SlabPool blocked stale UAF free!" accentHex:0x10B981 duration:2.0f];
        }
    }
    if ([_ui button:"Canaries ✓" rect:mf_r4(slb[3]) variant:MF_BTN_PILL]) {
        bool ok = mf_slab_pool_verify(_slab.pool);
        [self refreshSlabStatus:(ok ? "Verified" : "CORRUPT")];
        [_ui pushToast:(ok ? "All SlabPool guard canaries intact" : "Canary mismatch!") accentHex:(ok ? 0x10B981 : 0xEF4444) duration:2.0f];
    }

    MfRect slabGrid = mf_rect_split_top(&mArea, 68.0f, 5.0f);
    for (int i = 0; i < 8; i++) {
        MfRect sc = mf_layout_grid_cell(slabGrid, 4, i, 31.0f, 5.0f, 5.0f);
        bool occ = _slab.occupied[i];
        simd_float4 fill = occ ? mf_rgba(_slab.colors[i], _dark ? 0.30f : 0.16f) : _ui.theme.pill;
        simd_float4 bord = occ ? mf_rgba(_slab.colors[i], 0.90f) : _ui.theme.border;
        [ctx drawRoundedRect:mf_r4(sc) fill:fill border:bord radius:6.0f borderWidth:1.1f clip:mf_no_clip() overlay:NO];
        char s1[24], s2[24];
        snprintf(s1, sizeof(s1), "#%d·g%u", i, _slab.last_gen[i]);
        snprintf(s2, sizeof(s2), "%s", occ ? _slab.labels[i] : "FREE");
        [ctx drawText:s1 x:(sc.x + sc.w * 0.5f) y:(sc.y + 10.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:9.0f bold:YES color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:s2 x:(sc.x + sc.w * 0.5f) y:(sc.y + 22.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_SANS size:9.0f bold:NO color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
    }
    MfRect slabStR = mf_rect_split_top(&mArea, 15.0f, 6.0f);
    [ctx drawTextClipped:_slabStatus x:slabStR.x y:(slabStR.y + 7.0f) maxWidth:slabStR.w
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.success alpha:1.0f overlay:NO];

    /* Section 2 (v5.0): Segregated Size-Class MfSmallBlockPool (32..1024B) */
    MfRect sbBox = mf_rect_split_top(&mArea, 52.0f, 6.0f);
    [ctx drawRoundedRect:mf_r4(sbBox) fill:_ui.theme.pill border:_ui.theme.accent radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect sbIn = mf_rect_inset(sbBox, 8.0f, 5.0f);
    MfRect sbTop = mf_rect_split_top(&sbIn, 22.0f, 4.0f);
    MfRect sbFreeBtn = mf_rect_split_right(&sbTop, 68.0f, 5.0f);
    MfRect sbAllocBtn = mf_rect_split_right(&sbTop, 74.0f, 6.0f);
    if ([_ui button:"+SB Alloc" rect:mf_r4(sbAllocBtn) variant:MF_BTN_PRIMARY])  (void)studio_sb_alloc_next(&_sbPool);
    if ([_ui button:"Free SB"   rect:mf_r4(sbFreeBtn)  variant:MF_BTN_SECONDARY]) (void)studio_sb_free_one(&_sbPool);
    MfSmallBlockStats sbSt = _sbPool.pool ? mf_sballoc_stats(_sbPool.pool) : (MfSmallBlockStats){0};
    bool sbOk = _sbPool.pool ? mf_sballoc_verify(_sbPool.pool) : false;
    [ctx drawTextClipped:"MfSmallBlockPool (6 Classes: 32..1024B)" x:sbTop.x y:(sbTop.y + 11.0f) maxWidth:sbTop.w
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];
    char sbLine[112];
    snprintf(sbLine, sizeof(sbLine), "Live %u/%u blks · %zuB req (%zuB cls) · Peak %u · Canaries %s",
             sbSt.live_blocks, sbSt.total_capacity_blocks, sbSt.live_bytes, sbSt.live_class_bytes,
             sbSt.peak_blocks, sbOk ? "OK" : "FAIL");
    [ctx drawTextClipped:sbLine x:sbIn.x y:(sbIn.y + 9.0f) maxWidth:sbIn.w
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* Section 3: MfStringInterner */
    MfRect intBox = mf_rect_split_top(&mArea, 52.0f, 6.0f);
    [ctx drawRoundedRect:mf_r4(intBox) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfRect intIn = mf_rect_inset(intBox, 8.0f, 5.0f);
    MfRect intBtnsR = mf_rect_split_top(&intIn, 22.0f, 4.0f);
    MfRect ib[3];
    mf_layout_hstack(intBtnsR, thirdW, 3, 6.0f, ib);
    if ([_ui button:"Intern New" rect:mf_r4(ib[0]) variant:MF_BTN_PRIMARY])   [self internSampleToken:NO];
    if ([_ui button:"Intern Dup" rect:mf_r4(ib[1]) variant:MF_BTN_SECONDARY]) [self internSampleToken:YES];
    if ([_ui button:"Reset Pool" rect:mf_r4(ib[2]) variant:MF_BTN_GHOST]) {
        mf_intern_reset(_interner);
        _internDedupHits = 0; _internTokenSeq = 0; _internLastStr[0] = '\0';
        [self internSampleToken:NO];
    }
    char intStat[112];
    snprintf(intStat, sizeof(intStat), "Interner · Unique %u/64 · Dedup %u · Last #%u \"%s\"",
             mf_intern_count(_interner), _internDedupHits, _internLastId, _internLastStr);
    [ctx drawTextClipped:intStat x:intIn.x y:(intIn.y + 9.0f) maxWidth:intIn.w
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];

    /* Section 4: Ping-Pong FrameArena */
    MfRect faTop = mf_rect_split_top(&mArea, 22.0f, 5.0f);
    MfRect faB2 = mf_rect_split_right(&faTop, 72.0f, 5.0f);
    MfRect faB1 = mf_rect_split_right(&faTop, 78.0f, 5.0f);
    if ([_ui button:"+6KB Bump" rect:mf_r4(faB1) variant:MF_BTN_SECONDARY]) mf_frame_arena_alloc(&_frameArena, 6144, 64);
    if ([_ui button:"Swap Buf"  rect:mf_r4(faB2) variant:MF_BTN_PILL])      mf_frame_arena_swap(&_frameArena);
    char faInfo[80];
    snprintf(faInfo, sizeof(faInfo), "FrameArena #%u · Peak %.1f/64KB · Swaps %llu",
             _frameArena.active_idx, (float)mf_frame_arena_peak(&_frameArena) / 1024.0f,
             (unsigned long long)_frameArena.total_swaps);
    [ctx drawTextClipped:faInfo x:faTop.x y:(faTop.y + 11.0f) maxWidth:faTop.w
                    font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    float b0 = (float)_frameArena.offset[0] / (float)_frameArena.capacity_per_frame;
    float b1 = (float)_frameArena.offset[1] / (float)_frameArena.capacity_per_frame;
    [_ui progressBar:simd_make_float4(mArea.x, mArea.y + 1.0f, mArea.w, 9.0f)  progress:b0 shimmer:(_frameArena.active_idx == 0) color:_ui.theme.accent];
    [_ui progressBar:simd_make_float4(mArea.x, mArea.y + 13.0f, mArea.w, 9.0f) progress:b1 shimmer:(_frameArena.active_idx == 1) color:_ui.theme.success];

    /* --- Card 3D: MfMpscQueue · JobPool parallel_for · O(N) Radix Sort (v5.0) --- */
    [_ui card:mf_r4(botCols[1]) title:"MPSC · ParFor · O(N) Radix Sort (v5.0) · SpscRing" elevation:9.0f];
    MfRect cArea = mf_rect_pad(botCols[1], (MfEdgeInsets){ 38.0f, 14.0f, 10.0f, 14.0f });
    MfRect bTop = mf_rect_split_top(&cArea, 26.0f, 8.0f);
    MfRect runBtn = mf_rect_split_left(&bTop, 138.0f, 8.0f);
    MfRect mpscBtn = mf_rect_split_left(&bTop, 118.0f, 8.0f);
    if ([_ui button:"Run v5.0 Suite" rect:mf_r4(runBtn) variant:MF_BTN_PRIMARY]) {
        [self runV2BenchmarkSuite];
        [_ui pushToast:"v5.0 ASM + Radix Sort + MPSC + ParFor done" accentHex:kAccentPalette[_accentIdx] duration:2.0f];
    }
    if ([_ui button:"Burst MPSC" rect:mf_r4(mpscBtn) variant:MF_BTN_SECONDARY]) {
        for (uint32_t k = 0; k < 64; k++) {
            MfMpscMsg m = { .kind = 7, .flags = 1, .tag = k, .payload = NULL };
            mf_mpsc_push(_mpscQueue, m);
        }
        MfMpscMsg out;
        while (mf_mpsc_pop(_mpscQueue, &out)) _benchMpscTotal++;
    }
    char wBadge[48];
    snprintf(wBadge, sizeof(wBadge), "%u Workers", mf_jobpool_worker_count(_jobPool));
    [_ui badge:wBadge x:bTop.x y:(bTop.y + 3.0f) colorHex:0x10B981];

    MfRect pillsRow = mf_rect_split_top(&cArea, 50.0f, 8.0f);
    MfRect mp[4];
    mf_layout_hstack(pillsRow, fourW, 4, 8.0f, mp);
    char m0[28], m1[28], m2[28], m3[28];
    snprintf(m0, sizeof(m0), "%.1f M/s", _benchSpscMops);
    snprintf(m1, sizeof(m1), "%.1f M/s", _benchMpscMops);
    snprintf(m2, sizeof(m2), "%.2f ms",  _benchParForMs);
    snprintf(m3, sizeof(m3), "%.1f µs",  _simd.radix_us);
    const char *mTitles[4] = { "SPSC RING", "MPSC QUEUE", "PAR_FOR 64K", "RADIX 4K O(N)" };
    const char *mVals[4]   = { m0, m1, m2, m3 };
    for (int i = 0; i < 4; i++) {
        [ctx drawRoundedRect:mf_r4(mp[i]) fill:_ui.theme.pill border:_ui.theme.border radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:mTitles[i] x:(mp[i].x + mp[i].w * 0.5f) y:(mp[i].y + 14.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:8.2f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:mVals[i] x:(mp[i].x + mp[i].w * 0.5f) y:(mp[i].y + 34.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_ROUNDED size:12.0f bold:YES
                color:(i == 3 ? _ui.theme.success : _ui.theme.text_primary) alpha:1.0f clip:mf_no_clip() overlay:NO];
    }

    MfRect footR = mf_rect_split_bottom(&cArea, 18.0f, 6.0f);
    const char *bLabels[5] = { "SPSC", "MPSC", "ParFor", "Radix", "ASM" };
    [_ui barChart:mf_r4(cArea) values:_benchBars labels:bLabels count:5 color:_ui.theme.accent];

    char cFoot[128];
    snprintf(cFoot, sizeof(cFoot), "Radix %u: %s · MPSC %llu msgs · Hash 0x%llX · TB %llu",
             _simd.radix_count, _simd.radix_sorted_ok ? "SORTED ✓" : "ERR",
             (unsigned long long)_benchMpscTotal,
             (unsigned long long)(_benchParChecksum & 0xFFFFu),
             (unsigned long long)_tripleBuf.consume_count);
    [ctx drawTextClipped:cFoot x:footR.x y:(footR.y + 9.0f) maxWidth:footR.w
                    font:MF_FONT_MONO size:9.4f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    return NO;
}

/* =========================================================================
 * Tab 4 (Tab 5 in UI): Pro Audio Studio (64-Band FFT, Oscilloscope, Karplus,
 * FM Rhodes, Supersaw, WAV Sample Bank, 4-Bus Mixer, FX Rack) & UI Kit
 * ========================================================================= */
- (BOOL)drawAudioUiTab:(MFMetalContext *)ctx area:(MfRect)area {
    float halfW[2]  = { 1.0f, 1.0f };
    float thirdW[3] = { 1.0f, 1.0f, 1.0f };
    float fourW[4]  = { 1.0f, 1.0f, 1.0f, 1.0f };

    MfRect visRow  = mf_rect_split_top(&area, 194.0f, 12.0f);
    MfRect midRow  = mf_rect_split_top(&area, 294.0f, 12.0f);
    MfRect botCard = area;

    /* --- Row 1: 64-Band Real-Time FFT Spectrum Analyzer + Stereo Oscilloscope & 4-Bus Meters --- */
    float visW[2] = { 1.24f, 1.0f };
    MfRect visCols[2];
    mf_layout_hstack(visRow, visW, 2, 14.0f, visCols);

    simd_float4 fftLow  = _ui.theme.accent;
    simd_float4 fftHigh = (_stylePresetIdx > 0)
        ? mf_c4_to_simd([_ui currentStyle].accent2)
        : _ui.theme.success;
    [_ui spectrumAnalyzer:"v4_pro_fft_spectrum"
                     rect:mf_r4(visCols[0])
                    title:"64-Band Real-Time FFT Spectrum Analyzer"
                 colorLow:fftLow
                colorHigh:fftHigh];

    [_ui card:mf_r4(visCols[1]) title:"Oscilloscope & Live 4-Bus RMS/Peak Meters" elevation:8.0f];
    MfRect scArea = mf_rect_pad(visCols[1], (MfEdgeInsets){ 36.0f, 12.0f, 10.0f, 12.0f });
    MfRect scopeR = mf_rect_split_top(&scArea, 90.0f, 8.0f);
    [_ui oscilloscope:mf_r4(scopeR) title:"Stereo Output Scope" color:_ui.theme.accent];

    /* Live MUSIC / SFX / MASTER Bus RMS & Peak Bars (mf_audio_bus_meter) */
    static const MfAudioBus kBusIds[3] = { MF_AUDIO_BUS_MUSIC, MF_AUDIO_BUS_SFX, MF_AUDIO_BUS_MASTER };
    static const char *kBusNames[3]    = { "MUSIC", "SFX", "MASTER" };
    simd_float4 busCols[3] = { _ui.theme.accent, _ui.theme.warning, _ui.theme.success };
    float busRowH = fmaxf(14.0f, scArea.h / 3.0f);
    for (int b = 0; b < 3; b++) {
        float pkL = 0.0f, pkR = 0.0f, rmsL = 0.0f, rmsR = 0.0f;
        mf_audio_bus_meter(kBusIds[b], &pkL, &pkR, &rmsL, &rmsR);
        float pk  = fminf(1.0f, fmaxf(pkL, pkR));
        float rms = fminf(1.0f, fmaxf(rmsL, rmsR));
        float by  = scArea.y + (float)b * busRowH;
        float midY = by + busRowH * 0.5f;

        [ctx drawText:kBusNames[b] x:scArea.x y:midY align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f
                 clip:mf_no_clip() overlay:NO];

        float trackX = scArea.x + 52.0f;
        float trackW = fmaxf(40.0f, scArea.w - 114.0f);
        float trackH = 8.0f;
        float trackY = midY - trackH * 0.5f;
        [ctx drawRoundedRect:simd_make_float4(trackX, trackY, trackW, trackH)
                        fill:_ui.theme.pill border:_ui.theme.border
                      radius:4.0f borderWidth:0.8f clip:mf_no_clip() overlay:NO];
        if (rms > 0.004f) {
            [ctx drawRoundedRect:simd_make_float4(trackX, trackY, fmaxf(4.0f, trackW * rms), trackH)
                            fill:busCols[b] border:simd_make_float4(0)
                          radius:4.0f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
        }
        if (pk > 0.008f) {
            float px = trackX + fminf(trackW - 3.0f, trackW * pk);
            [ctx drawRoundedRect:simd_make_float4(px, trackY - 1.0f, 3.0f, trackH + 2.0f)
                            fill:_ui.theme.danger border:simd_make_float4(0)
                          radius:1.5f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
        }
        char dbStr[24];
        if (pk > 0.001f) snprintf(dbStr, sizeof(dbStr), "%+.0fdB", 20.0f * log10f(pk));
        else snprintf(dbStr, sizeof(dbStr), "-inf");
        [ctx drawText:dbStr x:(scArea.x + scArea.w) y:midY align:MF_ALIGN_RIGHT
                 font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.text_primary alpha:0.92f
                 clip:mf_no_clip() overlay:NO];
    }

    /* --- Row 2: Expressive Instruments + WAV Sample Bank (Left) | Studio FX Rack (Right) --- */
    float midW[2] = { 1.06f, 0.94f };
    MfRect midCols[2];
    mf_layout_hstack(midRow, midW, 2, 14.0f, midCols);

    /* Left Card: Expressive Instruments & Generational WAV Sample Bank */
    [_ui card:mf_r4(midCols[0]) title:"Expressive Instruments & WAV Sample Bank" elevation:8.0f];
    MfRect instA = mf_rect_pad(midCols[0], (MfEdgeInsets){ 38.0f, 14.0f, 10.0f, 14.0f });

    /* 1. v4 Expressive Instrument Pads */
    MfRect padRow = mf_rect_split_top(&instA, 30.0f, 7.0f);
    MfRect pads[4];
    mf_layout_hstack(padRow, fourW, 4, 6.0f, pads);
    if ([_ui button:"Karplus Pluck" rect:mf_r4(pads[0]) variant:MF_BTN_PRIMARY]) {
        [self triggerKarplusChord];
        [_ui pushToast:"Karplus-Strong Plucked String (4-voice)" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
    }
    if ([_ui button:"FM Rhodes" rect:mf_r4(pads[1]) variant:MF_BTN_SECONDARY]) {
        [self triggerFmRhodesChord];
        [_ui pushToast:"2-Op FM Rhodes / Bell Chord" accentHex:0x10B981 duration:1.8f];
    }
    if ([_ui button:"Supersaw Pad" rect:mf_r4(pads[2]) variant:MF_BTN_SECONDARY]) {
        [self triggerSupersawChord];
        [_ui pushToast:"3-Osc Detuned Stereo Supersaw Pad" accentHex:0x8B5CF6 duration:1.8f];
    }
    if ([_ui button:"Full Studio Jam" rect:mf_r4(pads[3]) variant:MF_BTN_PILL]) {
        [self primeProAudioStudioOffline];
        [_ui pushToast:"Karplus + FM + Pad + WAV Loop Active" accentHex:0xF59E0B duration:1.8f];
    }

    /* 2. Classic Polyphonic Synth Wave + Maj9 Trigger */
    MfRect waveRow = mf_rect_split_top(&instA, 26.0f, 6.0f);
    MfRect chordBtn = mf_rect_split_right(&waveRow, 126.0f, 8.0f);
    [_ui segmentedControl:"synth_wave" rect:mf_r4(waveRow) labels:kWaveNames count:4 selected:&_synthWave];
    if ([_ui button:"Maj9 Chord ♪" rect:mf_r4(chordBtn) variant:MF_BTN_PRIMARY]) {
        [self playMaj9ChordWithOfflinePrime:NO];
        [_ui pushToast:"Polyphonic Maj9 Synth Chord" accentHex:0x10B981 duration:1.8f];
    }

    /* 3. Interactive 1-Octave MIDI Piano Keys */
    MfRect keysRow = mf_rect_split_top(&instA, 30.0f, 8.0f);
    float keyW[8] = { 1, 1, 1, 1, 1, 1, 1, 1 };
    MfRect keyBtns[8];
    mf_layout_hstack(keysRow, keyW, 8, 4.0f, keyBtns);
    for (int i = 0; i < 8; i++) {
        MfButtonVariant v = (i == _lastNoteIdx) ? MF_BTN_PRIMARY : MF_BTN_SECONDARY;
        if ([_ui button:kNoteNames[i] rect:mf_r4(keyBtns[i]) variant:v]) {
            [self playMidiNoteAtIndex:i];
        }
    }

    /* 4. WAV Sample Bank Demo Pad with Generational Handle Badge & Pitch Slider */
    MfRect wavBox = mf_rect_split_top(&instA, 92.0f, 7.0f);
    [ctx drawRoundedRect:mf_r4(wavBox) fill:_ui.theme.pill border:_ui.theme.border
                  radius:(_stylePresetIdx > 0 ? [_ui currentStyle].radius_sm : 8.0f)
             borderWidth:(_stylePresetIdx > 0 ? fminf(2.0f, [_ui currentStyle].border_width) : 1.0f)
                    clip:mf_no_clip() overlay:NO];
    MfRect wavIn = mf_rect_inset(wavBox, 10.0f, 8.0f);

    MfRect wavTop = mf_rect_split_top(&wavIn, 26.0f, 8.0f);
    MfRect playWavBtn = mf_rect_split_left(&wavTop, 134.0f, 6.0f);
    MfRect relWavBtn  = mf_rect_split_left(&wavTop, 74.0f, 8.0f);
    if ([_ui button:"▶ Play WAV Bank" rect:mf_r4(playWavBtn) variant:MF_BTN_PRIMARY]) {
        if (!mf_audio_sample_is_valid(_demoSample)) [self reloadDemoWavSample];
        if (mf_audio_sample_is_valid(_demoSample)) {
            mf_audio_sample_play(_demoSample, MF_AUDIO_BUS_MUSIC, _audioGain * 0.85f, 0.0f, _samplePitch, false);
            [_ui pushToast:"Playing 48kHz Stereo WAV Sample Loop" accentHex:0x10B981 duration:1.8f];
        }
    }
    if ([_ui button:"Reload" rect:mf_r4(relWavBtn) variant:MF_BTN_SECONDARY]) {
        [self reloadDemoWavSample];
        [_ui pushToast:"Reloaded WAV (generation bumped)" accentHex:0x0284C7 duration:1.8f];
    }
    char handleLbl[48];
    if (mf_audio_sample_is_valid(_demoSample)) {
        snprintf(handleLbl, sizeof(handleLbl), "Handle #%u·g%u (%.0fKB)",
                 _demoSample.index, _demoSample.gen, (float)_demoSampleBytes / 1024.0f);
    } else {
        snprintf(handleLbl, sizeof(handleLbl), "Handle Invalid");
    }
    [_ui badge:handleLbl x:wavTop.x y:(wavTop.y + 2.0f) colorHex:(mf_audio_sample_is_valid(_demoSample) ? 0x10B981 : 0xEF4444)];

    [_ui slider:"WAV Pitch / Playback Rate" id:"aud_spitch" rect:mf_r4(wavIn)
          value:&_samplePitch min:0.50f max:2.00f format:"%.2fx"];

    /* 5. Master Gain Slider + SVF Cutoff */
    MfRect gainCols[2];
    mf_layout_hstack(instA, halfW, 2, 10.0f, gainCols);
    float gainPct = _audioGain * 100.0f;
    if ([_ui slider:"Master Bus Gain" id:"aud_gain" rect:mf_r4(gainCols[0]) value:&gainPct min:0.0f max:100.0f format:"%.0f%%"]) {
        _audioGain = gainPct / 100.0f;
        mf_audio_set_master_gain(_audioGain);
        mf_audio_bus_set(MF_AUDIO_BUS_MASTER, _audioGain * 1.25f, 0.0f, !_soundEnabled);
    }
    [_ui slider:"Synth SVF Cutoff" id:"syn_cut" rect:mf_r4(gainCols[1]) value:&_synthCutoff min:300.0f max:8000.0f format:"%.0f Hz"];

    /* Right Card: Studio FX Rack (Reverb · 3-Band EQ · Ping-Pong Delay · Compressor) */
    [_ui card:mf_r4(midCols[1]) title:"4-Bus FX Rack (Reverb · 3-Band EQ · Delay · Comp)" elevation:8.0f];
    MfRect fxA = mf_rect_pad(midCols[1], (MfEdgeInsets){ 38.0f, 14.0f, 10.0f, 14.0f });
    BOOL fxChanged = NO;

    /* 1. Stereo Reverb (mf_audio_set_reverb) */
    MfRect revRow = mf_rect_split_top(&fxA, 36.0f, 8.0f);
    MfRect revSl[2];
    mf_layout_hstack(revRow, halfW, 2, 10.0f, revSl);
    float roomPct = _reverbRoom * 100.0f;
    if ([_ui slider:"Reverb Room" id:"fx_rroom" rect:mf_r4(revSl[0]) value:&roomPct min:10.0f max:95.0f format:"%.0f%%"]) {
        _reverbRoom = roomPct / 100.0f; fxChanged = YES;
    }
    float revWetPct = _reverbWet * 100.0f;
    if ([_ui slider:"Reverb Wet" id:"fx_rwet" rect:mf_r4(revSl[1]) value:&revWetPct min:0.0f max:100.0f format:"%.0f%%"]) {
        _reverbWet = revWetPct / 100.0f; fxChanged = YES;
    }

    /* 2. 3-Band RBJ Stereo EQ (mf_audio_set_eq) */
    MfRect eqRow = mf_rect_split_top(&fxA, 36.0f, 8.0f);
    MfRect eqSl[3];
    mf_layout_hstack(eqRow, thirdW, 3, 12.0f, eqSl);
    if ([_ui slider:"EQ Lo"  id:"fx_eql" rect:mf_r4(eqSl[0]) value:&_eqLowDb  min:-12.0f max:12.0f format:"%+.1fdB"]) fxChanged = YES;
    if ([_ui slider:"EQ Mid" id:"fx_eqm" rect:mf_r4(eqSl[1]) value:&_eqMidDb  min:-12.0f max:12.0f format:"%+.1fdB"]) fxChanged = YES;
    if ([_ui slider:"EQ Hi"  id:"fx_eqh" rect:mf_r4(eqSl[2]) value:&_eqHighDb min:-12.0f max:12.0f format:"%+.1fdB"]) fxChanged = YES;

    /* 3. Stereo Ping-Pong Delay (mf_audio_set_delay) */
    MfRect delRow = mf_rect_split_top(&fxA, 36.0f, 8.0f);
    MfRect delSl[3];
    mf_layout_hstack(delRow, thirdW, 3, 12.0f, delSl);
    if ([_ui slider:"Delay" id:"fx_dms" rect:mf_r4(delSl[0]) value:&_delayMs min:20.0f max:480.0f format:"%.0fms"]) fxChanged = YES;
    float fbPct = _delayFeedback * 100.0f;
    if ([_ui slider:"Fdbk"  id:"fx_fb"  rect:mf_r4(delSl[1]) value:&fbPct    min:0.0f  max:80.0f  format:"%.0f%%"]) {
        _delayFeedback = fbPct / 100.0f; fxChanged = YES;
    }
    float wetPct = _delayWet * 100.0f;
    if ([_ui slider:"Wet"   id:"fx_wet" rect:mf_r4(delSl[2]) value:&wetPct   min:0.0f  max:100.0f format:"%.0f%%"]) {
        _delayWet = wetPct / 100.0f; fxChanged = YES;
    }

    /* 4. Dynamics Compressor Toggle + Quick Reset Buttons */
    MfRect compRow = mf_rect_split_top(&fxA, 28.0f, 8.0f);
    MfRect resetBtn = mf_rect_split_right(&compRow, 82.0f, 6.0f);
    MfRect flatBtn  = mf_rect_split_right(&compRow, 74.0f, 8.0f);
    if ([_ui toggle:"Bus Compressor (4:1)" id:"fx_comp" rect:mf_r4(compRow) value:&_compEnabled]) {
        fxChanged = YES;
    }
    if ([_ui button:"Flat EQ" rect:mf_r4(flatBtn) variant:MF_BTN_SECONDARY]) {
        _eqLowDb = 0.0f; _eqMidDb = 0.0f; _eqHighDb = 0.0f; fxChanged = YES;
    }
    if ([_ui button:"Reset FX" rect:mf_r4(resetBtn) variant:MF_BTN_GHOST]) {
        _reverbRoom = 0.65f; _reverbWet = 0.25f; _eqLowDb = 0.0f; _eqMidDb = 0.0f; _eqHighDb = 0.0f;
        _delayMs = 220.0f; _delayFeedback = 0.35f; _delayWet = 0.25f; _compEnabled = YES; fxChanged = YES;
    }
    if (fxChanged) [self applyAudioFxRack];

    /* 5. Procedural SFX Trigger Strip (feeds SFX Bus Meter) */
    MfRect sfxRow = mf_rect_split_top(&fxA, 26.0f, 8.0f);
    float sfxW[6] = { 1, 1, 1, 1, 1, 1 };
    MfRect sfxBtns[6];
    mf_layout_hstack(sfxRow, sfxW, 6, 4.0f, sfxBtns);
    for (int i = 0; i < 6; i++) {
        if ([_ui button:kSfxNames[i] rect:mf_r4(sfxBtns[i]) variant:(i == _lastSfx ? MF_BTN_PILL : MF_BTN_SECONDARY)]) {
            _lastSfx = i;
            if (_soundEnabled) mf_audio_play(kSfxPresets[i], 1.0f, 0.0f);
        }
    }

    /* 6. Compact Platform, Haptics & VoiceOver A11y Strip */
    MfRect platRow = fxA;
    MfRect platBtns[4];
    mf_layout_hstack(platRow, fourW, 4, 6.0f, platBtns);
    if ([_ui button:"Haptic" rect:mf_r4(platBtns[0]) variant:MF_BTN_SECONDARY]) mf_haptic_perform(MF_HAPTIC_GENERIC);
    if ([_ui button:"Copy UTF-8" rect:mf_r4(platBtns[1]) variant:MF_BTN_SECONDARY]) {
        mf_clipboard_set("MetalForge Studio v4.0 · Pro Audio 🚀");
        [_ui pushToast:"Copied UTF-8 to macOS Clipboard" accentHex:0x10B981 duration:1.8f];
    }
    if ([_ui button:"VoiceOver" rect:mf_r4(platBtns[2]) variant:MF_BTN_SECONDARY]) {
        [_ui announce:"MetalForge Studio v4.0 Pro Audio Studio active"];
        [_ui pushToast:"Sent VoiceOver announcement" accentHex:0x8B5CF6 duration:1.8f];
    }
    if ([_ui button:"Atomic I/O" rect:mf_r4(platBtns[3]) variant:MF_BTN_PILL]) {
        const char *payload = "{\"engine\":\"MetalForge v4.0\",\"proAudio\":true}\n";
        bool ok = mf_file_write_atomic("/tmp/metalforge_studio_v4_test.json", payload, strlen(payload));
        if (ok) [_ui pushToast:"Atomic temp+rename verified" accentHex:0x10B981 duration:1.8f];
    }

    /* --- Row 3: Any-Style Adaptive Immediate-Mode Native UI Kit --- */
    [_ui card:mf_r4(botCard) title:"Any-Style Immediate-Mode Native UI Kit" elevation:8.0f];
    MfRect uk = mf_rect_pad(botCard, (MfEdgeInsets){ 36.0f, 14.0f, 10.0f, 14.0f });
    MfRect uCols[3];
    mf_layout_hstack(uk, thirdW, 3, 16.0f, uCols);

    /* Col 1: 5 Button Variants, Semantic Badges, Spring Toggle */
    MfRect k1 = uCols[0];
    MfRect bRow1 = mf_rect_split_top(&k1, 26.0f, 7.0f);
    MfRect b3[3];
    mf_layout_hstack(bRow1, thirdW, 3, 6.0f, b3);
    [_ui button:"Primary"   rect:mf_r4(b3[0]) variant:MF_BTN_PRIMARY];
    [_ui button:"Secondary" rect:mf_r4(b3[1]) variant:MF_BTN_SECONDARY];
    [_ui button:"Ghost"     rect:mf_r4(b3[2]) variant:MF_BTN_GHOST];

    MfRect bRow2 = mf_rect_split_top(&k1, 26.0f, 7.0f);
    MfRect b2[2];
    mf_layout_hstack(bRow2, halfW, 2, 8.0f, b2);
    [_ui button:"Danger"   rect:mf_r4(b2[0]) variant:MF_BTN_DANGER];
    [_ui button:"Pill CTA" rect:mf_r4(b2[1]) variant:MF_BTN_PILL];

    MfRect bdgR = mf_rect_split_top(&k1, 22.0f, 7.0f);
    [_ui badge:"Accent"  x:bdgR.x           y:bdgR.y colorHex:kAccentPalette[_accentIdx]];
    [_ui badge:"Success" x:(bdgR.x + 68.0f) y:bdgR.y colorHex:0x10B981];
    [_ui badge:"Warning" x:(bdgR.x + 140.0f) y:bdgR.y colorHex:0xF59E0B];
    [_ui badge:"Danger"  x:(bdgR.x + 214.0f) y:bdgR.y colorHex:0xEF4444];

    MfRect togR = mf_rect_split_top(&k1, 26.0f, 4.0f);
    [_ui toggle:"Spring Toggle Switch" id:"kit_tog" rect:mf_r4(togR) value:&_kitToggle];

    char a11yLine[72];
    snprintf(a11yLine, sizeof(a11yLine), "A11y Nodes: %u · Style: %s · Latency %.1fms",
             _ui.a11yTree->count, kStylePresetLabels[_stylePresetIdx], mf_audio_get_latency_ms());
    [ctx drawTextClipped:a11yLine x:k1.x y:(k1.y + 12.0f) maxWidth:k1.w
                    font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* Col 2: Shimmer Progress, Radial Progress Rings, Overlay Triggers */
    MfRect k2 = uCols[1];
    float kp = _kitProgress * 100.0f;
    MfRect kSlR = mf_rect_split_top(&k2, 34.0f, 6.0f);
    if ([_ui slider:"Shimmer & Radial Progress" id:"kit_prog" rect:mf_r4(kSlR) value:&kp min:0.0f max:100.0f format:"%.0f%%"]) {
        _kitProgress = kp / 100.0f;
    }
    MfRect kBarR = mf_rect_split_top(&k2, 10.0f, 8.0f);
    [_ui progressBar:mf_r4(kBarR) progress:_kitProgress shimmer:YES color:_ui.theme.accent];

    MfRect ringRow = mf_rect_split_top(&k2, 62.0f, 6.0f);
    [_ui radialProgress:simd_make_float4(ringRow.x + 28.0f, ringRow.y, 60.0f, 60.0f)
               progress:_kitProgress label:"DSP" color:_ui.theme.accent];
    [_ui radialProgress:simd_make_float4(ringRow.x + 134.0f, ringRow.y, 60.0f, 60.0f)
               progress:0.96f label:"HiFi" color:_ui.theme.success];

    MfRect ovBtns[3];
    mf_layout_hstack(k2, thirdW, 3, 6.0f, ovBtns);
    if ([_ui button:"⌘K Palette" rect:mf_r4(ovBtns[0]) variant:MF_BTN_PRIMARY])   _paletteOpen = YES;
    if ([_ui button:"Drawer"     rect:mf_r4(ovBtns[1]) variant:MF_BTN_SECONDARY]) _drawerOpen = YES;
    if ([_ui button:"Modal"      rect:mf_r4(ovBtns[2]) variant:MF_BTN_SECONDARY]) _modalOpen = YES;

    /* Col 3: Sparkline + Bar Chart */
    MfRect k3 = uCols[2];
    MfRect spR = mf_rect_split_top(&k3, 72.0f, 8.0f);
    [_ui sparkline:mf_r4(spR) values:_kitSpark count:14 color:_ui.theme.accent fillArea:YES];
    const char *kbLbl[5] = { "Sub", "Low", "Mid", "Pres", "Air" };
    [_ui barChart:mf_r4(k3) values:_kitBars labels:kbLbl count:5 color:_ui.theme.success];

    return NO;
}

/* =========================================================================
 * Tab 5: IDE & v3 ("Beyond GPUI") — 120Hz CodeEditor, 2-Pass Flexbox,
 * Dual-Kawase Backdrop Blur, Single-Draw Glyph Atlas & Reactive Signals
 * ========================================================================= */
- (BOOL)drawIdeV3Tab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    BOOL anim = _force120Hz || !_ui.reducedMotion;
    if (!_ui.reducedMotion) _shaderPhase += dt * 1.05f;

    MfSplitPaneResult sp = [_ui splitDivider:"studio_v3_ide_split"
                                       outer:area
                                       ratio:&_ideSplitRatio
                                        minA:440.0f
                                        minB:350.0f
                                   thickness:12.0f
                                  horizontal:YES];

    /* =====================================================================
     * Left/Primary Pane: 120Hz GPU Code Editor (MfTextBuffer + Squiggles)
     * ===================================================================== */
    [_ui card:mf_r4(sp.pane_a) title:"120Hz GPU Code Editor (MfTextBuffer · Glyph Atlas · Squiggles)" elevation:9.0f];
    MfRect edArea = mf_rect_pad(sp.pane_a, (MfEdgeInsets){ 40.0f, 14.0f, 12.0f, 14.0f });

    /* Top Language Selector + 10k Stress + Undo Toolbar */
    MfRect tbRow = mf_rect_split_top(&edArea, 28.0f, 7.0f);
    MfRect stressBtn = mf_rect_split_right(&tbRow, 94.0f, 6.0f);
    MfRect undoBtn   = mf_rect_split_right(&tbRow, 68.0f, 6.0f);

    int prevLang = _codeLangIdx;
    if ([_ui segmentedControl:"ide_lang_seg" rect:mf_r4(tbRow) labels:kCodeLangLabels count:4 selected:&_codeLangIdx]) {
        if (_codeLangIdx != prevLang || _codeStress10k) {
            [self loadCodeLangIndex:_codeLangIdx];
        }
    }
    if ([_ui button:"↶ Undo" rect:mf_r4(undoBtn) variant:MF_BTN_SECONDARY]) {
        if (_codeBuf && mf_textbuf_undo(_codeBuf)) {
            if (_codeUndoDepth > 0) _codeUndoDepth--;
            [_ui pushToast:"Code Editor Undo applied" accentHex:kAccentPalette[_accentIdx] duration:1.6f];
        }
    }
    if ([_ui button:(_codeStress10k ? "10k Active" : "10k Lines")
               rect:mf_r4(stressBtn)
            variant:(_codeStress10k ? MF_BTN_PRIMARY : MF_BTN_PILL)]) {
        if (_codeStress10k) {
            [self loadCodeLangIndex:0];
            [_ui pushToast:"Restored Zig sample snippet" accentHex:kAccentPalette[_accentIdx] duration:1.6f];
        } else {
            [self loadCode10kStress];
        }
    }
    [_ui setTooltip:"Populate 10,000 lines of Zig for 120Hz O(1) stress test (⌘K ⌘L)" forRect:mf_r4(stressBtn)];

    /* Diagnostic Summary Strip */
    MfRect diagStrip = mf_rect_split_top(&edArea, 18.0f, 6.0f);
    MfDiagnostic diags[16];
    uint32_t dCount = _codeBuf ? mf_textbuf_get_diagnostics(_codeBuf, diags, 16) : 0u;
    uint32_t errN = 0, warnN = 0, infoN = 0;
    for (uint32_t i = 0; i < dCount; i++) {
        if (diags[i].severity == MF_DIAG_ERROR) errN++;
        else if (diags[i].severity == MF_DIAG_WARNING) warnN++;
        else infoN++;
    }
    float dx = diagStrip.x;
    float dMidY = diagStrip.y + diagStrip.h * 0.5f;
    const simd_float4 dotCols[3] = {
        _ui.theme.danger,
        _ui.theme.warning,
        _dark ? mf_rgba(0x38BDF8, 1.0f) : mf_rgba(0x0284C7, 1.0f)
    };
    char dLbl[3][24];
    snprintf(dLbl[0], sizeof(dLbl[0]), "%u Err",  errN);
    snprintf(dLbl[1], sizeof(dLbl[1]), "%u Warn", warnN);
    snprintf(dLbl[2], sizeof(dLbl[2]), "%u Info", infoN);
    for (int i = 0; i < 3; i++) {
        [ctx drawRoundedRect:simd_make_float4(dx, dMidY - 3.5f, 7.0f, 7.0f)
                        fill:dotCols[i] border:simd_make_float4(0) radius:3.5f borderWidth:0.0f
                        clip:mf_no_clip() overlay:NO];
        [ctx drawText:dLbl[i] x:(dx + 11.0f) y:dMidY align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:9.8f bold:YES color:_ui.theme.text_primary alpha:1.0f
                 clip:mf_no_clip() overlay:NO];
        dx += 58.0f;
    }
    [ctx drawTextClipped:"Wavy GPU Squiggles · Bracket Match · UTF-8 Gap Buffer"
                       x:(dx + 4.0f) y:dMidY maxWidth:fmaxf(40.0f, diagStrip.x + diagStrip.w - (dx + 4.0f))
                    font:MF_FONT_MONO size:9.5f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* Reserve Bottom Status Footer before rendering CodeEditor */
    MfRect footR = mf_rect_split_bottom(&edArea, 26.0f, 6.0f);

    MfCodeEditorResult edRes = [_ui codeEditor:"studio_v3_code_editor"
                                          rect:mf_r4(edArea)
                                        buffer:_codeBuf
                                          lang:[self currentCodeLang]
                                        scroll:&_codeScroll
                                       focused:&_codeFocused];
    if (edRes.changed) {
        _codeUndoDepth++;
        anim = YES;
    }

    /* Clean Editor Status Footer (Ln/Col, Total Lines, Undo Depth, Language) */
    [ctx drawRoundedRect:mf_r4(footR) fill:_ui.theme.pill border:_ui.theme.border
                  radius:6.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    MfTextBufferState bState = _codeBuf ? mf_textbuf_state(_codeBuf) : (MfTextBufferState){0};
    uint32_t undoDepthDisp = bState.can_undo ? (_codeUndoDepth > 0 ? _codeUndoDepth : 1u) : 0u;
    char footLeft[96], footRight[96];
    snprintf(footLeft, sizeof(footLeft), "Ln %u, Col %u  ·  %u Lines  ·  %s%s",
             edRes.cursor_line + 1u, edRes.cursor_col + 1u, edRes.line_count,
             kCodeLangLabels[_codeLangIdx], _codeStress10k ? " (10k)" : "");
    snprintf(footRight, sizeof(footRight), "Undo: %u (%s/%s)  ·  %.1f KB",
             undoDepthDisp,
             bState.can_undo ? "U" : "-",
             bState.can_redo ? "R" : "-",
             (float)bState.byte_len / 1024.0f);
    float fMidY = footR.y + footR.h * 0.5f;
    [ctx drawText:footLeft x:(footR.x + 10.0f) y:fMidY align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.8f bold:YES color:_ui.theme.text_primary alpha:1.0f
             clip:mf_r4(footR) overlay:NO];
    [ctx drawText:footRight x:(footR.x + footR.w - 10.0f) y:fMidY align:MF_ALIGN_RIGHT
             font:MF_FONT_MONO size:9.5f bold:NO color:_ui.theme.accent alpha:1.0f
             clip:mf_r4(footR) overlay:NO];

    /* =====================================================================
     * Right/Secondary Split Pane: Top = 2-Pass Flexbox | Bottom = Blur & Atlas
     * ===================================================================== */
    MfRect rightCol = sp.pane_b;
    MfRect flexCard = mf_rect_split_top(&rightCol, 368.0f, 14.0f);
    MfRect blurCard = rightCol;

    /* --- Top Right Card: Live 2-Pass Flexbox Playground (MfFlexTree) --- */
    [_ui card:mf_r4(flexCard) title:"Live 2-Pass Flexbox Playground (MfFlexTree)" elevation:9.0f];
    MfRect fc = mf_rect_pad(flexCard, (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });

    /* Row 1: Direction (Row/Col) + Wrap (NoWrap/Wrap) */
    MfRect fRow1 = mf_rect_split_top(&fc, 26.0f, 6.0f);
    float halfW[2] = { 1.0f, 1.0f };
    MfRect fRow1Cols[2];
    mf_layout_hstack(fRow1, halfW, 2, 8.0f, fRow1Cols);
    const char *dirLabels[2]  = { "Row", "Column" };
    const char *wrapLabels[2] = { "NoWrap", "Wrap" };
    [_ui segmentedControl:"ide_flex_dir"  rect:mf_r4(fRow1Cols[0]) labels:dirLabels  count:2 selected:&_flexDir];
    [_ui segmentedControl:"ide_flex_wrap" rect:mf_r4(fRow1Cols[1]) labels:wrapLabels count:2 selected:&_flexWrap];

    /* Row 2: Justify (Start / Between / Evenly) */
    MfRect fRow2 = mf_rect_split_top(&fc, 26.0f, 8.0f);
    const char *justLabels[3] = { "Start", "Between", "Evenly" };
    [_ui segmentedControl:"ide_flex_just" rect:mf_r4(fRow2) labels:justLabels count:3 selected:&_flexJustify];

    /* Reserve Footer Telemetry Row */
    MfRect fFoot = mf_rect_split_bottom(&fc, 20.0f, 6.0f);

    /* Flexbox Playground Canvas */
    [ctx drawRoundedRect:mf_r4(fc) fill:_ui.theme.pill border:_ui.theme.border
                  radius:9.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];

    static const char *kFlexNames[5]  = { "Nav", "Editor", "Flex", "Blur", "Atlas" };
    static const uint32_t kFlexHex[5] = { 0x0284C7, 0x10B981, 0x8B5CF6, 0xF59E0B, 0xEC4899 };
    static const float kRowWrapW[5]   = { 108.0f, 124.0f, 102.0f, 120.0f, 114.0f };
    static const float kRowFlatW[5]   = {  60.0f,  68.0f,  58.0f,  62.0f,  60.0f };
    static const float kColWrapH[5]   = {  52.0f,  58.0f,  50.0f,  56.0f,  52.0f };
    static const float kColFlatH[5]   = {  30.0f,  34.0f,  30.0f,  32.0f,  30.0f };

    MfFlexStyle rootSt = mf_flex_style_default();
    rootSt.direction = (_flexDir == 0) ? MF_FLEX_ROW : MF_FLEX_COLUMN;
    rootSt.wrap = (_flexWrap != 0) ? MF_FLEX_WRAP : MF_FLEX_NO_WRAP;
    if (_flexJustify == 0)      rootSt.justify_content = MF_FLEX_JUSTIFY_START;
    else if (_flexJustify == 1) rootSt.justify_content = MF_FLEX_JUSTIFY_SPACE_BETWEEN;
    else                        rootSt.justify_content = MF_FLEX_JUSTIFY_SPACE_EVENLY;
    rootSt.align_items = MF_FLEX_ALIGN_CENTER;
    rootSt.padding[0] = 10.0f; rootSt.padding[1] = 10.0f;
    rootSt.padding[2] = 10.0f; rootSt.padding[3] = 10.0f;
    rootSt.row_gap = 8.0f;
    rootSt.col_gap = 8.0f;

    double tFlex0 = studio_now_sec();
    [_ui flexReset];
    uint32_t flexRoot = [_ui flexAddNode:&rootSt parent:MF_FLEX_INVALID];
    uint32_t flexNodes[5];
    for (int i = 0; i < 5; i++) {
        MfFlexStyle cst = mf_flex_style_default();
        if (_flexDir == 0) {
            cst.width = _flexWrap ? kRowWrapW[i] : kRowFlatW[i];
            cst.height = _flexWrap ? 76.0f : 112.0f;
            cst.flex_shrink = _flexWrap ? 0.0f : 1.0f;
        } else {
            cst.width = _flexWrap ? 174.0f : 260.0f;
            cst.height = _flexWrap ? kColWrapH[i] : kColFlatH[i];
            cst.flex_shrink = _flexWrap ? 0.0f : 1.0f;
        }
        flexNodes[i] = [_ui flexAddNode:&cst parent:flexRoot];
    }
    [_ui flexSolveRoot:flexRoot origin:simd_make_float2(fc.x, fc.y) width:fc.w height:fc.h];
    double tFlex1 = studio_now_sec();
    float curUs = (float)((tFlex1 - tFlex0) * 1e6);
    _flexSolveUs = _flexSolveUs * 0.85f + curUs * 0.15f;

    /* Draw Solved Oklab Flex Cards with Exact Computed Rects */
    for (int i = 0; i < 5; i++) {
        simd_float4 nr = [_ui flexRectForNode:flexNodes[i]];
        simd_float4 baseCol = mf_rgba(kFlexHex[i], 1.0f);
        simd_float4 cardFill = mf_ui_color_mix(_ui.theme.surface, baseCol, _dark ? 0.28f : 0.18f);
        simd_float4 cardBord = mf_ui_color_mix(baseCol, _ui.theme.text_primary, _dark ? 0.15f : 0.05f);
        [ctx drawRoundedRect:nr fill:cardFill border:cardBord radius:8.0f borderWidth:1.25f
                        clip:mf_r4(fc) overlay:NO];

        float cx = nr.x + nr.z * 0.5f;
        float cy = nr.y + nr.w * 0.5f;
        char dimBuf[32], posBuf[32];
        snprintf(dimBuf, sizeof(dimBuf), "%.0f×%.0f", nr.z, nr.w);
        snprintf(posBuf, sizeof(posBuf), "@(%.0f,%.0f)", nr.x - fc.x, nr.y - fc.y);

        if (nr.w >= 54.0f) {
            [ctx drawText:kFlexNames[i] x:cx y:(cy - 15.0f) align:MF_ALIGN_CENTER
                     font:MF_FONT_SANS size:11.0f bold:YES color:_ui.theme.text_primary alpha:1.0f
                     clip:nr overlay:NO];
            [ctx drawText:dimBuf x:cx y:(cy + 1.0f) align:MF_ALIGN_CENTER
                     font:MF_FONT_MONO size:9.5f bold:YES color:baseCol alpha:1.0f
                     clip:nr overlay:NO];
            [ctx drawText:posBuf x:cx y:(cy + 15.0f) align:MF_ALIGN_CENTER
                     font:MF_FONT_MONO size:8.5f bold:NO color:_ui.theme.text_muted alpha:0.95f
                     clip:nr overlay:NO];
        } else {
            char inlineLbl[48];
            snprintf(inlineLbl, sizeof(inlineLbl), "%s · %s %s", kFlexNames[i], dimBuf, posBuf);
            [ctx drawText:inlineLbl x:cx y:cy align:MF_ALIGN_CENTER
                     font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_primary alpha:1.0f
                     clip:nr overlay:NO];
        }
    }

    char flexMeta[96];
    snprintf(flexMeta, sizeof(flexMeta), "Nodes: %u · Solve: %.1f µs · 2-Pass Zero-Alloc",
             mf_flex_node_count(_ui.flexTree), _flexSolveUs);
    [ctx drawTextClipped:flexMeta x:fFoot.x y:(fFoot.y + 10.0f) maxWidth:(fFoot.w - 96.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    char sigGenShort[32];
    snprintf(sigGenShort, sizeof(sigGenShort), "SigGen #%llu",
             (unsigned long long)mf_signal_dirty_generation(&_reactive.store));
    [ctx drawText:sigGenShort x:(fFoot.x + fFoot.w) y:(fFoot.y + 10.0f) align:MF_ALIGN_RIGHT
             font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.accent alpha:1.0f
             clip:mf_no_clip() overlay:NO];

    /* --- Bottom Right Card: Dual-Kawase GPU Backdrop Blur & Glyph Atlas --- */
    [_ui card:mf_r4(blurCard) title:"Dual-Kawase Backdrop Blur & Glyph Atlas" elevation:9.0f];
    MfRect bc = mf_rect_pad(blurCard, (MfEdgeInsets){ 38.0f, 14.0f, 12.0f, 14.0f });

    /* Animated Aurora + Blueprint CAD Grid Backdrop Stage */
    MfRect stageR = mf_rect_split_top(&bc, 162.0f, 10.0f);
    MfRectStyle auroraSt = {
        .fill = _ui.theme.accent,
        .secondary = mf_rgba(0xEC4899, 1.0f),
        .border = mf_rgba(0xFFFFFF, 0.20f),
        .radius = 10.0f,
        .border_width = 1.0f,
        .softness = 0.9f,
        .mode = MF_SDF_AURORA,
        .extra = simd_make_float4(_shaderPhase, 0.0f, 0.0f, 0.0f)
    };
    [ctx drawRect:mf_r4(stageR) style:auroraSt clip:mf_no_clip() overlay:NO];

    MfRectStyle gridSt = {
        .fill = simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f),
        .secondary = mf_rgba(0xF8FAFC, 0.44f),
        .border = simd_make_float4(0),
        .radius = 10.0f,
        .border_width = 0.0f,
        .softness = 0.9f,
        .mode = MF_SDF_BLUEPRINT_GRID,
        .extra = simd_make_float4(16.0f, _shaderPhase * 10.0f, _shaderPhase * 5.0f, 1.0f)
    };
    [ctx drawRect:mf_r4(stageR) style:gridSt clip:mf_no_clip() overlay:NO];

    /* Vibrant geometric rings in base layer passing behind the glass edges for unmistakable refraction */
    [ctx pushRoundedClipRect:mf_r4(stageR) radius:10.0f];
    MfRectStyle ringL = {
        .fill = mf_rgba(0x38BDF8, 0.95f),
        .secondary = mf_rgba(0x10B981, 0.95f),
        .border = simd_make_float4(0),
        .radius = 0.0f, .border_width = 0.0f, .softness = 0.9f,
        .mode = MF_SDF_SPECTRUM_RING,
        .extra = simd_make_float4(0.95f, _shaderPhase * 1.4f, 3.2f, 6.0f)
    };
    [ctx drawRect:simd_make_float4(stageR.x - 16.0f, stageR.y + 16.0f, 132.0f, 132.0f)
            style:ringL clip:mf_r4(stageR) overlay:NO];
    MfRectStyle ringR = ringL;
    ringR.fill = mf_rgba(0xF59E0B, 0.95f);
    ringR.secondary = mf_rgba(0xEC4899, 0.95f);
    ringR.extra = simd_make_float4(0.95f, -_shaderPhase * 1.2f, 3.2f, 8.0f);
    [ctx drawRect:simd_make_float4(stageR.x + stageR.w - 116.0f, stageR.y + 16.0f, 132.0f, 132.0f)
            style:ringR clip:mf_r4(stageR) overlay:NO];

    [ctx drawText:"RAW AURORA + BLUEPRINT CAD GRID" x:(stageR.x + 12.0f) y:(stageR.y + 14.0f)
            align:MF_ALIGN_LEFT font:MF_FONT_MONO size:8.8f bold:YES
            color:mf_rgba(0xFFFFFF, 0.85f) alpha:1.0f clip:mf_r4(stageR) overlay:NO];
    [ctx popRoundedClipRect];

    /* Floating Real-Time Dual-Kawase Frosted Glass Badge on top */
    MfRect glassR = mf_rect_center(stageR, fminf(284.0f, stageR.w - 32.0f), 82.0f);
    BOOL globalOvOpen = (_drawerOpen || _modalOpen || _paletteOpen);
    BOOL glassOv = !globalOvOpen;
    if (glassOv) {
        MfRectStyle gSh = {
            .fill = simd_make_float4(0.01f, 0.02f, 0.08f, _dark ? 0.48f : 0.22f),
            .secondary = simd_make_float4(0), .border = simd_make_float4(0),
            .radius = 14.0f, .border_width = 0.0f, .softness = 1.0f,
            .mode = MF_MAT_SHADOW, .extra = simd_make_float4(14.0f, 0, 0, 0)
        };
        [ctx drawRect:simd_make_float4(glassR.x, glassR.y + 4.0f, glassR.w, glassR.h)
                style:gSh clip:mf_no_clip() overlay:YES];

        simd_float4 glassTint = _dark ? mf_rgba(0x0B1324, 0.44f) : mf_rgba(0xFFFFFF, 0.54f);
        [ctx drawBackdropBlurRect:mf_r4(glassR) radius:14.0f tint:glassTint blurStrength:2.2f];
        [ctx drawRoundedRect:mf_r4(glassR) fill:simd_make_float4(0)
                      border:mf_rgba(0xFFFFFF, _dark ? 0.34f : 0.65f)
                      radius:14.0f borderWidth:1.0f clip:mf_no_clip() overlay:YES];
    } else {
        MfRectStyle fallbackGlass = {
            .fill = _dark ? mf_rgba(0x0B1324, 0.62f) : mf_rgba(0xFFFFFF, 0.72f),
            .secondary = _ui.theme.accent,
            .border = mf_rgba(0xFFFFFF, 0.40f),
            .radius = 14.0f, .border_width = 1.0f, .softness = 0.9f,
            .mode = MF_MAT_GLASS, .extra = simd_make_float4(0)
        };
        [ctx drawRect:mf_r4(glassR) style:fallbackGlass clip:mf_no_clip() overlay:NO];
    }

    float gcx = glassR.x + glassR.w * 0.5f;
    float gcy = glassR.y + glassR.h * 0.5f;
    simd_float4 glassTitleCol = _dark ? mf_rgba(0xF8FAFC, 1.0f) : mf_rgba(0x0F172A, 1.0f);
    simd_float4 glassSubCol   = _dark ? mf_rgba(0xCBD5E1, 0.95f) : mf_rgba(0x334155, 0.95f);
    simd_float4 glassAccCol   = _dark ? mf_rgba(0x38BDF8, 1.0f) : mf_rgba(0x0369A1, 1.0f);
    [ctx drawText:"Real-Time Dual-Kawase Frosted Glass" x:gcx y:(gcy - 18.0f) align:MF_ALIGN_CENTER
             font:MF_FONT_ROUNDED size:12.5f bold:YES color:glassTitleCol alpha:1.0f
             clip:mf_r4(glassR) overlay:glassOv];
    [ctx drawText:"4-Pass Half/Quarter-Res Metal Blur · <0.15ms" x:gcx y:(gcy + 2.0f) align:MF_ALIGN_CENTER
             font:MF_FONT_MONO size:9.5f bold:NO color:glassSubCol alpha:1.0f
             clip:mf_r4(glassR) overlay:glassOv];
    [ctx drawText:"drawBackdropBlurRect: · Live Scene Refraction" x:gcx y:(gcy + 20.0f) align:MF_ALIGN_CENTER
             font:MF_FONT_MONO size:9.2f bold:YES color:glassAccCol alpha:1.0f
             clip:mf_r4(glassR) overlay:glassOv];

    /* Live MFMetalStats Glyph Atlas 4-Pill Telemetry Row */
    MFMetalStats msStats = ctx.stats;
    MfRect atlasRow = mf_rect_split_top(&bc, 48.0f, 8.0f);
    float fourW[4] = { 1, 1, 1, 1 };
    MfRect ap[4];
    mf_layout_hstack(atlasRow, fourW, 4, 8.0f, ap);
    char av0[24], av1[24], av2[24], av3[24];
    snprintf(av0, sizeof(av0), "%u",     msStats.atlasGlyphCount);
    snprintf(av1, sizeof(av1), "%.1f%%", msStats.atlasOccupancy * 100.0f);
    snprintf(av2, sizeof(av2), "%u",     msStats.atlasDrawCalls);
    snprintf(av3, sizeof(av3), "%u",     msStats.drawCalls);
    const char *aHdr[4] = { "ATLAS GLYPHS", "OCCUPANCY", "ATLAS DRAWS", "TOTAL DRAWS" };
    const char *aVal[4] = { av0, av1, av2, av3 };
    for (int i = 0; i < 4; i++) {
        [ctx drawRoundedRect:mf_r4(ap[i]) fill:_ui.theme.pill border:_ui.theme.border
                      radius:7.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
        [ctx drawText:aHdr[i] x:(ap[i].x + ap[i].w * 0.5f) y:(ap[i].y + 13.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:8.2f bold:YES color:_ui.theme.text_muted alpha:1.0f
                 clip:mf_no_clip() overlay:NO];
        [ctx drawText:aVal[i] x:(ap[i].x + ap[i].w * 0.5f) y:(ap[i].y + 32.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:12.0f bold:YES
                color:(i < 2 ? _ui.theme.accent : _ui.theme.success) alpha:1.0f
                 clip:mf_no_clip() overlay:NO];
    }

    /* Reactive MfSignalStore & Chord Keymap Status Strip */
    [ctx drawRoundedRect:mf_r4(bc) fill:_ui.theme.pill border:_ui.theme.border
                  radius:8.0f borderWidth:1.0f clip:mf_no_clip() overlay:NO];
    uint64_t derivedHash = mf_signal_get_u64(&_reactive.store, _reactive.sig_derived_hash, 0);
    char sigLine[120], chordLine[120];
    snprintf(sigLine, sizeof(sigLine), "MfSignalStore · Gen #%llu · Obs %llu · GPU %.2fms · 0x%04llX",
             (unsigned long long)mf_signal_dirty_generation(&_reactive.store),
             (unsigned long long)_reactive.observer_hits,
             msStats.lastGpuMs,
             (unsigned long long)(derivedHash & 0xFFFFu));
    snprintf(chordLine, sizeof(chordLine), "Chords: ⌘K ⌘T Theme · ⌘K ⌘H HUD · ⌘K ⌘E IDE · ⌘K ⌘P Palette");
    [ctx drawTextClipped:sigLine x:(bc.x + 10.0f) y:(bc.y + 16.0f) maxWidth:(bc.w - 20.0f)
                    font:MF_FONT_MONO size:9.3f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];
    [ctx drawTextClipped:chordLine x:(bc.x + 10.0f) y:(bc.y + 36.0f) maxWidth:(bc.w - 20.0f)
                    font:MF_FONT_MONO size:9.0f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    return anim;
}

/* =========================================================================
 * Tab 6 (Tab 7 in UI): v4.0 SVGs & Graphs — 100k LTTB Line/Area, OHLC
 * Candlesticks, GPU Vector Donut, Draggable Node-Graph & GPU SVG Gallery
 * ========================================================================= */
- (BOOL)drawSvgGraphsTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    (void)dt;
    BOOL anim = !_ui.reducedMotion;

    /* Compact Top Action & Telemetry Strip */
    MfRect toolBar = mf_rect_split_top(&area, 28.0f, 10.0f);
    MfRect bRegen  = mf_rect_split_left(&toolBar, 126.0f, 8.0f);
    MfRect bOhlc   = mf_rect_split_left(&toolBar, 120.0f, 8.0f);
    MfRect bResetG = mf_rect_split_left(&toolBar, 122.0f, 8.0f);
    MfRect bSvgMod = mf_rect_split_left(&toolBar, 120.0f, 12.0f);

    if ([_ui button:"Regen 100k Wave" rect:mf_r4(bRegen) variant:MF_BTN_PRIMARY]) {
        _lttbSeed += 137u;
        studio_generate_lttb_telemetry(_lttbRaw, _lttbAvg, STUDIO_LTTB_COUNT, _lttbSeed);
        [_ui pushToast:"Generated 100,000-pt telemetry wave" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
    }
    if ([_ui button:"New OHLC Bars" rect:mf_r4(bOhlc) variant:MF_BTN_SECONDARY]) {
        _ohlcSeed += 91u;
        studio_generate_ohlc(_ohlcBars, STUDIO_OHLC_COUNT, _ohlcSeed);
    }
    if ([_ui button:"Reset Node Patch" rect:mf_r4(bResetG) variant:MF_BTN_SECONDARY]) {
        studio_setup_audio_node_graph(&_nodeGraph);
        [_ui pushToast:"Reset 5-node Audio/GPU signal patch" accentHex:0x10B981 duration:1.8f];
    }
    if ([_ui button:(_svgStrokeIcons ? "SVG: Stroke" : "SVG: Filled") rect:mf_r4(bSvgMod) variant:MF_BTN_PILL]) {
        _svgStrokeIcons = !_svgStrokeIcons;
    }

    char barMeta[112];
    snprintf(barMeta, sizeof(barMeta), "LTTB 100,000 pts · %u OHLC · 5-Node DAG · %u SVG Shapes",
             (unsigned)STUDIO_OHLC_COUNT, _emblemDoc.shape_count);
    [ctx drawText:barMeta x:(toolBar.x + toolBar.w) y:(toolBar.y + 14.0f) align:MF_ALIGN_RIGHT
             font:MF_FONT_MONO size:10.0f bold:YES color:_ui.theme.text_muted alpha:1.0f
             clip:mf_r4(toolBar) overlay:NO];

    MfRect topRow = mf_rect_split_top(&area, 316.0f, 14.0f);
    MfRect botRow = area;

    /* --- Row 1: Data Visualization Row (LTTB Line/Area · OHLC Candlestick · GPU Donut) --- */
    float vizW[3] = { 1.38f, 1.16f, 0.90f };
    MfRect vizCols[3];
    mf_layout_hstack(topRow, vizW, 3, 14.0f, vizCols);

    simd_float4 accent2 = (_stylePresetIdx > 0)
        ? mf_c4_to_simd([_ui currentStyle].accent2)
        : mf_rgba(0xEC4899, 1.0f);

    /* 1A. Multi-Series LTTB Line / Area Chart (100,000 points downsampled in O(N)) */
    MfLineChartSeries lineSeries[2] = {
        { .name = "100k Raw", .values = _lttbRaw, .count = STUDIO_LTTB_COUNT, .color = _ui.theme.accent, .fill_area = true  },
        { .name = "MA-1024",  .values = _lttbAvg, .count = STUDIO_LTTB_COUNT, .color = accent2,          .fill_area = false }
    };
    [_ui lineChart:"v4_lttb_line" rect:mf_r4(vizCols[0]) title:"LTTB 100k Telemetry"
            series:lineSeries seriesCount:2];

    /* 1B. OHLC Financial Candlestick Chart (36 candles + volume bars) */
    [_ui candlestickChart:"v4_ohlc_chart" rect:mf_r4(vizCols[1]) title:"OHLC Market (36)"
                  candles:_ohlcBars count:STUDIO_OHLC_COUNT];

    /* 1C. GPU Vector Donut Chart (MetalForge 120Hz Frame/Memory Budget) */
    MfDonutItem donutItems[5] = {
        { .label = "SDF Pass",    .value = 28.0f, .color = _ui.theme.accent  },
        { .label = "Glyph Atlas", .value = 19.0f, .color = accent2           },
        { .label = "Dual-Kawase", .value = 16.0f, .color = _ui.theme.success },
        { .label = "SVG & Graph", .value = 21.0f, .color = _ui.theme.warning },
        { .label = "CoreAudio",   .value = 16.0f, .color = mf_rgba(0xA78BFA, 1.0f) }
    };
    [_ui donutChart:"v4_budget_donut" rect:mf_r4(vizCols[2]) title:"Frame Budget (%)"
              items:donutItems count:5 innerRatio:0.56f];

    /* --- Row 2: Interactive Draggable Node-Graph (Left) + GPU SVG Vector Gallery (Right) --- */
    float botW[2] = { 1.66f, 1.0f };
    MfRect botCols[2];
    mf_layout_hstack(botRow, botW, 2, 14.0f, botCols);

    /* 2A. Interactive Audio/GPU Signal Patch Node-Graph */
    [_ui card:mf_r4(botCols[0]) title:"Interactive Audio/GPU Signal Patch (Drag Nodes & Wires)" elevation:8.0f];
    MfRect ngPad  = mf_rect_pad(botCols[0], (MfEdgeInsets){ 38.0f, 12.0f, 10.0f, 12.0f });
    MfRect ngFoot = mf_rect_split_bottom(&ngPad, 18.0f, 6.0f);

    MfNodeGraphResult ngRes = [_ui nodeGraph:"v4_audio_node_graph" rect:mf_r4(ngPad) graph:&_nodeGraph];

    /* Overlay human-readable DSP module names cleanly inside each node body (above port row) */
    [ctx pushRoundedClipRect:mf_r4(ngPad) radius:(_stylePresetIdx > 0 ? [_ui currentStyle].radius_md : 12.0f)];
    for (uint32_t ni = 0; ni < 5u && ni < MF_GRAPH_MAX_NODES; ni++) {
        const MfGraphNode *nd = &_nodeGraph.nodes[ni];
        if (!nd->alive) continue;
        float nx = ngPad.x + nd->x;
        float ny = ngPad.y + nd->y;
        uint32_t tag = nd->user_tag % 5u;
        [ctx drawTextClipped:kStudioGraphNodeNames[tag] x:(nx + 8.0f) y:(ny + 35.0f) maxWidth:(nd->w - 16.0f)
                        font:MF_FONT_SANS size:10.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
        [ctx drawTextClipped:kStudioGraphNodeSubs[tag] x:(nx + 8.0f) y:(ny + 48.0f) maxWidth:(nd->w - 16.0f)
                        font:MF_FONT_MONO size:8.5f bold:NO color:_ui.theme.text_muted alpha:0.95f overlay:NO];
    }
    [ctx popRoundedClipRect];

    if (ngRes.edge_created) {
        [_ui pushToast:"Connected typed Bezier wire (DAG valid)" accentHex:0x10B981 duration:1.8f];
    } else if (ngRes.cycle_rejected) {
        [_ui pushToast:"Blocked cycle or mismatched port type!" accentHex:0xEF4444 duration:2.0f];
    }

    uint32_t topo[8];
    uint32_t topoN = mf_graph_topo_sort(&_nodeGraph, topo, 8u);
    char topoBuf[48];
    size_t toff = 0;
    for (uint32_t i = 0; i < topoN && toff + 8 < sizeof(topoBuf); i++) {
        toff += (size_t)snprintf(topoBuf + toff, sizeof(topoBuf) - toff, "%s%u", i ? "→" : "", topo[i] + 1u);
    }
    char ngStatus[128];
    snprintf(ngStatus, sizeof(ngStatus), "Kahn Topo: [%s] · %u Nodes · %u Wires · Sel: %s",
             topoN ? topoBuf : "-", _nodeGraph.node_count, _nodeGraph.edge_count,
             (ngRes.selected_node >= 0 && ngRes.selected_node < 5) ? kStudioGraphNodeNames[ngRes.selected_node] : "None");
    [ctx drawTextClipped:ngStatus x:ngFoot.x y:(ngFoot.y + 9.0f) maxWidth:ngFoot.w
                    font:MF_FONT_MONO size:9.6f bold:YES color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* 2B. GPU SVG Vector Gallery (Built-in svgIcon: Grid + Multi-Shape <svg> svgDoc: Emblem) */
    [_ui card:mf_r4(botCols[1]) title:"GPU SVG Vector Gallery (svgIcon & svgDoc)" elevation:8.0f];
    MfRect svgPad = mf_rect_pad(botCols[1], (MfEdgeInsets){ 38.0f, 12.0f, 10.0f, 12.0f });

    /* Top: 4x3 Grid of 12 Crisp GPU-Tessellated Built-in 24x24 Icons */
    MfRect iconGrid = mf_rect_split_top(&svgPad, 152.0f, 10.0f);
    static const MfIconId kGalleryIcons[12] = {
        MF_ICON_PLAY, MF_ICON_WAVEFORM, MF_ICON_VOLUME, MF_ICON_BOLT,
        MF_ICON_GRAPH, MF_ICON_CHART, MF_ICON_LAYERS, MF_ICON_SLIDERS,
        MF_ICON_CODE, MF_ICON_TERMINAL, MF_ICON_SPARKLES, MF_ICON_LOCK
    };
    static const char *kGalleryLabels[12] = {
        "Play", "Wave", "Audio", "Bolt",
        "Graph", "Chart", "Layers", "Sliders",
        "Code", "Term", "Spark", "Lock"
    };
    simd_float4 iconCols[4] = { _ui.theme.accent, accent2, _ui.theme.success, _ui.theme.warning };
    float tileRad = (_stylePresetIdx > 0) ? [_ui currentStyle].radius_sm : 7.0f;
    for (int i = 0; i < 12; i++) {
        MfRect cell = mf_layout_grid_cell(iconGrid, 4, i, 46.0f, 6.0f, 6.0f);
        [ctx drawRoundedRect:mf_r4(cell) fill:_ui.theme.pill border:_ui.theme.border
                      radius:tileRad borderWidth:0.9f clip:mf_no_clip() overlay:NO];
        simd_float4 icR = simd_make_float4(cell.x + (cell.w - 19.0f) * 0.5f, cell.y + 6.0f, 19.0f, 19.0f);
        [_ui svgIcon:kGalleryIcons[i] rect:icR color:iconCols[i % 4]
         strokeWidth:(_svgStrokeIcons ? 1.8f : 0.0f)];
        [ctx drawText:kGalleryLabels[i] x:(cell.x + cell.w * 0.5f) y:(cell.y + cell.h - 9.0f)
                align:MF_ALIGN_CENTER font:MF_FONT_MONO size:8.8f bold:YES
                color:_ui.theme.text_muted alpha:0.95f clip:mf_no_clip() overlay:NO];
    }

    /* Bottom: Multi-Shape Custom <svg> Emblem via svgDoc: + Live Vector Engine Info */
    float embDim = fminf(124.0f, svgPad.h);
    MfRect embBox = mf_rect_split_left(&svgPad, embDim, 10.0f);
    MfRect embFrame = mf_rect_center(embBox, embDim, embDim);
    [ctx drawRoundedRect:mf_r4(embFrame) fill:_ui.theme.pill border:_ui.theme.accent
                  radius:tileRad borderWidth:1.2f clip:mf_no_clip() overlay:NO];
    MfRect embInner = mf_rect_inset(embFrame, 6.0f, 6.0f);
    [_ui svgDoc:&_emblemDoc rect:mf_r4(embInner)];

    [ctx drawTextClipped:"Custom <svg> Emblem" x:svgPad.x y:(svgPad.y + 14.0f) maxWidth:svgPad.w
                    font:MF_FONT_SANS size:12.0f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    char sInfo1[64], sInfo2[64], sInfo3[64];
    snprintf(sInfo1, sizeof(sInfo1), "ViewBox: %.0f×%.0f · %u Shapes",
             _emblemDoc.viewbox_w, _emblemDoc.viewbox_h, _emblemDoc.shape_count);
    snprintf(sInfo2, sizeof(sInfo2), "Ear-Clip Triangulation");
    snprintf(sInfo3, sizeof(sInfo3), "AA Stroke + Zero Heap");
    [ctx drawTextClipped:sInfo1 x:svgPad.x y:(svgPad.y + 36.0f) maxWidth:svgPad.w
                    font:MF_FONT_MONO size:9.6f bold:YES color:_ui.theme.accent alpha:1.0f overlay:NO];
    [ctx drawTextClipped:sInfo2 x:svgPad.x y:(svgPad.y + 56.0f) maxWidth:svgPad.w
                    font:MF_FONT_MONO size:9.4f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    [ctx drawTextClipped:sInfo3 x:svgPad.x y:(svgPad.y + 74.0f) maxWidth:svgPad.w
                    font:MF_FONT_MONO size:9.4f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    [_ui badge:"32 Built-in Icons" x:svgPad.x y:(svgPad.y + 92.0f) colorHex:0x10B981];

    return anim;
}

/* =========================================================================
 * Tab 7 (Tab 8 in UI): Native GPU Drawing Canvas Studio (9 Tools, 8 Layers,
 * Infinite Retina Zoom, 1-Draw-Call AA Mesh, Coalesced Pressure & SVG Export)
 * ========================================================================= */
- (BOOL)drawCanvasTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt {
    (void)dt;
    if (!_canvas) return NO;

    /* Keep brush target layer synced with active layer */
    uint32_t activeLayer = mf_canvas_get_active_layer(_canvas);
    _canvasBrush.layer_idx = (uint8_t)activeLayer;

    /* Split workspace: Main Canvas (left) + Sleek Tool & Layer Inspector (right, 294px) */
    MfRect rightPanel = mf_rect_split_right(&area, 294.0f, 12.0f);
    MfRect leftWork   = area;

    /* ---------------------------------------------------------------------
     * Left Column: 9-Tool Strip + Infinite GPU Drawing Canvas + Telemetry Bar
     * --------------------------------------------------------------------- */
    MfRect toolRow = mf_rect_split_top(&leftWork, 30.0f, 10.0f);
    float toolWts[MF_CANVAS_TOOL_COUNT] = { 1, 1, 1, 1, 1, 1, 1, 1, 1 };
    MfRect toolBtns[MF_CANVAS_TOOL_COUNT];
    mf_layout_hstack(toolRow, toolWts, MF_CANVAS_TOOL_COUNT, 5.0f, toolBtns);
    for (int t = 0; t < MF_CANVAS_TOOL_COUNT; t++) {
        BOOL sel = (_canvasBrush.tool == (uint32_t)t);
        if ([_ui button:kCanvasToolNames[t] rect:mf_r4(toolBtns[t])
                variant:(sel ? MF_BTN_PRIMARY : MF_BTN_SECONDARY)]) {
            _canvasBrush.tool = (uint32_t)t;
        }
        [_ui setTooltip:kCanvasToolTips[t] forRect:mf_r4(toolBtns[t])];
    }

    MfRect telRow  = mf_rect_split_bottom(&leftWork, 48.0f, 10.0f);
    MfRect canvasR = leftWork;

    /* Interactive Native GPU Drawing Canvas (1-Draw-Call AA Mesh + Blueprint Grid) */
    _canvasLastResult = [_ui drawingCanvas:"studio_canvas"
                                      rect:mf_r4(canvasR)
                                    canvas:_canvas
                                     brush:&_canvasBrush
                                  showGrid:_canvasShowGrid];

    /* Bottom Live Canvas Telemetry Strip (6 Crisp Pills) */
    MfCanvasCamera cam = mf_canvas_get_camera(_canvas);
    float telWts[6] = { 0.80f, 0.80f, 1.56f, 0.74f, 0.82f, 1.28f };
    MfRect tp[6];
    mf_layout_hstack(telRow, telWts, 6, 6.0f, tp);

    char tv0[24], tv1[24], tv2[40], tv3[24], tv4[24], tv5[32];
    snprintf(tv0, sizeof(tv0), "%u", mf_canvas_stroke_count(_canvas));
    snprintf(tv1, sizeof(tv1), "%u", mf_canvas_point_count(_canvas));
    snprintf(tv2, sizeof(tv2), "%uv / %ut", _canvasLastResult.visible_verts, _canvasLastResult.visible_tris);
    snprintf(tv3, sizeof(tv3), "%u", _canvasLastResult.culled_strokes);
    snprintf(tv4, sizeof(tv4), "%.0f%%", cam.zoom * 100.0f);
    snprintf(tv5, sizeof(tv5), "%.0f, %.0f", _canvasLastResult.cursor_world_x, _canvasLastResult.cursor_world_y);

    const char *tHdr[6] = { "STROKES", "POINTS", "1 DRAW CALL", "CULLED", "ZOOM", "WORLD (X, Y)" };
    const char *tVal[6] = { tv0, tv1, tv2, tv3, tv4, tv5 };
    float pillRad = (_stylePresetIdx > 0) ? [_ui currentStyle].radius_sm : 7.0f;
    float pillBw  = (_stylePresetIdx > 0) ? fminf(1.8f, [_ui currentStyle].border_width) : 1.0f;
    for (int i = 0; i < 6; i++) {
        [ctx drawRoundedRect:mf_r4(tp[i]) fill:_ui.theme.pill border:_ui.theme.border
                      radius:pillRad borderWidth:pillBw clip:mf_no_clip() overlay:NO];
        [ctx drawText:tHdr[i] x:(tp[i].x + tp[i].w * 0.5f) y:(tp[i].y + 13.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:8.3f bold:YES color:_ui.theme.text_muted alpha:1.0f
                 clip:mf_r4(tp[i]) overlay:NO];
        simd_float4 vCol = (i == 2) ? _ui.theme.success : ((i == 4) ? _ui.theme.accent : _ui.theme.text_primary);
        [ctx drawText:tVal[i] x:(tp[i].x + tp[i].w * 0.5f) y:(tp[i].y + 33.0f) align:MF_ALIGN_CENTER
                 font:MF_FONT_MONO size:11.0f bold:YES color:vCol alpha:1.0f
                 clip:mf_r4(tp[i]) overlay:NO];
    }

    /* ---------------------------------------------------------------------
     * Right Column: Brush & Palette | Interactive Layer Stack | Actions & SVG
     * --------------------------------------------------------------------- */
    MfRect brushCard = mf_rect_split_top(&rightPanel, 276.0f, 12.0f);
    MfRect layerCard = mf_rect_split_top(&rightPanel, 264.0f, 12.0f);
    MfRect actCard   = rightPanel;

    /* --- Card 1: Brush & Palette (8 Swatches, Size/Opacity/Smoothing, Toggles) --- */
    [_ui card:mf_r4(brushCard) title:"Brush & Palette" elevation:8.0f];
    MfRect bc = mf_rect_pad(brushCard, (MfEdgeInsets){ 38.0f, 12.0f, 10.0f, 12.0f });

    /* 8 Curated Vibrant Color Swatches + Active Highlight Ring */
    MfRect swRow = mf_rect_split_top(&bc, 28.0f, 9.0f);
    float swWts[8] = { 1, 1, 1, 1, 1, 1, 1, 1 };
    MfRect swCells[8];
    mf_layout_hstack(swRow, swWts, 8, 5.0f, swCells);
    for (int i = 0; i < 8; i++) {
        MfRect cell = swCells[i];
        float dim = fminf(cell.w, cell.h);
        MfRect swR = mf_rect_center(cell, dim, dim);
        if ([_ui button:kCanvasSwatchIds[i] rect:mf_r4(swR) variant:MF_BTN_GHOST]) {
            [self applyCanvasColorIndex:i];
        }
        [_ui setTooltip:kCanvasSwatchNames[i] forRect:mf_r4(swR)];

        BOOL active = (i == _canvasColorIdx);
        simd_float4 swCol = mf_rgba(kCanvasSwatchHex[i], 1.0f);
        if (active) {
            [ctx drawRoundedRect:mf_r4(swR) fill:simd_make_float4(0)
                          border:_ui.theme.text_primary radius:(dim * 0.5f) borderWidth:2.0f
                            clip:mf_no_clip() overlay:NO];
            MfRect innerSw = mf_rect_inset(swR, 3.5f, 3.5f);
            [ctx drawRoundedRect:mf_r4(innerSw) fill:swCol border:simd_make_float4(0)
                          radius:(innerSw.w * 0.5f) borderWidth:0.0f clip:mf_no_clip() overlay:NO];
        } else {
            MfRect innerSw = mf_rect_inset(swR, 2.0f, 2.0f);
            [ctx drawRoundedRect:mf_r4(innerSw) fill:swCol border:_ui.theme.border
                          radius:(innerSw.w * 0.5f) borderWidth:0.9f clip:mf_no_clip() overlay:NO];
        }
    }

    /* Size, Opacity, Smoothing Sliders */
    MfRect sSize = mf_rect_split_top(&bc, 36.0f, 6.0f);
    [_ui slider:"Size" id:"cv_brush_size" rect:mf_r4(sSize)
          value:&_canvasBrush.size min:1.0f max:48.0f format:"%.1f pt"];

    MfRect sOpa = mf_rect_split_top(&bc, 36.0f, 6.0f);
    float opPct = _canvasBrush.opacity * 100.0f;
    if ([_ui slider:"Opacity" id:"cv_brush_opa" rect:mf_r4(sOpa)
              value:&opPct min:5.0f max:100.0f format:"%.0f%%"]) {
        _canvasBrush.opacity = opPct / 100.0f;
    }

    MfRect sSmo = mf_rect_split_top(&bc, 36.0f, 9.0f);
    float smPct = _canvasBrush.smoothing * 100.0f;
    if ([_ui slider:"Smoothing" id:"cv_brush_smooth" rect:mf_r4(sSmo)
              value:&smPct min:0.0f max:95.0f format:"%.0f%%"]) {
        _canvasBrush.smoothing = smPct / 100.0f;
    }

    /* Filled Shape & Grid Toggles */
    MfRect tFill = mf_rect_split_top(&bc, 24.0f, 6.0f);
    BOOL filledBool = _canvasBrush.filled ? YES : NO;
    if ([_ui toggle:"Filled Shape" id:"cv_filled_tog" rect:mf_r4(tFill) value:&filledBool]) {
        _canvasBrush.filled = filledBool ? true : false;
    }
    MfRect tGrid = mf_rect_split_top(&bc, 24.0f, 0.0f);
    [_ui toggle:"Blueprint Grid" id:"cv_grid_tog" rect:mf_r4(tGrid) value:&_canvasShowGrid];

    /* --- Card 2: Interactive Layer Stack (Select, Eye, Lock, Opacity Readout & Slider) --- */
    uint32_t layerCount = mf_canvas_layer_count(_canvas);
    if (layerCount == 0u) layerCount = 1u;
    if (layerCount > MF_CANVAS_MAX_LAYERS) layerCount = MF_CANVAS_MAX_LAYERS;

    char layerCardTitle[48];
    snprintf(layerCardTitle, sizeof(layerCardTitle), "Layers (%u / %u)", layerCount, (unsigned)MF_CANVAS_MAX_LAYERS);
    [_ui card:mf_r4(layerCard) title:layerCardTitle elevation:8.0f];
    MfRect lc = mf_rect_pad(layerCard, (MfEdgeInsets){ 38.0f, 12.0f, 10.0f, 12.0f });

    /* Bottom controls inside Layer Stack: Add/Clear Layer + Active Layer Opacity Slider */
    MfRect layerActRow = mf_rect_split_bottom(&lc, 24.0f, 8.0f);
    float halfW[2] = { 1.0f, 1.0f };
    MfRect lActBtns[2];
    mf_layout_hstack(layerActRow, halfW, 2, 6.0f, lActBtns);
    if ([_ui button:"+ Add Layer" rect:mf_r4(lActBtns[0]) variant:MF_BTN_SECONDARY]) {
        if (layerCount < MF_CANVAS_MAX_LAYERS) {
            char newName[MF_CANVAS_LAYER_NAME_MAX];
            snprintf(newName, sizeof(newName), "Layer %u", layerCount + 1u);
            if (mf_canvas_layer_set(_canvas, layerCount, newName, true, false, 1.0f)) {
                mf_canvas_set_active_layer(_canvas, layerCount);
                activeLayer = layerCount;
                _canvasBrush.layer_idx = (uint8_t)activeLayer;
                layerCount = mf_canvas_layer_count(_canvas);
            }
        } else {
            [_ui pushToast:"Max 8 layers reached" accentHex:0xF59E0B duration:1.8f];
        }
    }
    if ([_ui button:"Clear Layer" rect:mf_r4(lActBtns[1]) variant:MF_BTN_SECONDARY]) {
        if (mf_canvas_layer_clear(_canvas, activeLayer)) {
            [_ui pushToast:"Cleared active layer" accentHex:kAccentPalette[_accentIdx] duration:1.6f];
        }
    }

    MfRect layerOpaRow = mf_rect_split_bottom(&lc, 36.0f, 8.0f);
    MfCanvasLayer activeL;
    memset(&activeL, 0, sizeof(activeL));
    if (mf_canvas_layer_get(_canvas, activeLayer, &activeL)) {
        float lOpPct = activeL.opacity * 100.0f;
        if ([_ui slider:"Active Layer Opacity" id:"cv_layer_opa" rect:mf_r4(layerOpaRow)
                  value:&lOpPct min:0.0f max:100.0f format:"%.0f%%"]) {
            mf_canvas_layer_set(_canvas, activeLayer, activeL.name, activeL.visible, activeL.locked, lOpPct / 100.0f);
        }
    }

    /* Layer Rows (top-most painter layer first) */
    float rowGap = (layerCount > 4u) ? 4.0f : 6.0f;
    float rowH = fminf(36.0f, fmaxf(18.0f, (lc.h - (float)(layerCount - 1u) * rowGap) / (float)layerCount));
    for (uint32_t row = 0; row < layerCount; row++) {
        uint32_t idx = (layerCount - 1u) - row;
        MfCanvasLayer lyr;
        memset(&lyr, 0, sizeof(lyr));
        if (!mf_canvas_layer_get(_canvas, idx, &lyr)) continue;

        BOOL isActive = (idx == activeLayer);
        MfRect rr = { lc.x, lc.y + (float)row * (rowH + rowGap), lc.w, rowH };
        simd_float4 rowFill = isActive
            ? mf_ui_color_mix(_ui.theme.surface, _ui.theme.accent, _dark ? 0.22f : 0.14f)
            : _ui.theme.pill;
        simd_float4 rowBord = isActive ? _ui.theme.accent : _ui.theme.border;
        [ctx drawRoundedRect:mf_r4(rr) fill:rowFill border:rowBord
                      radius:pillRad borderWidth:(isActive ? 1.5f : 0.9f) clip:mf_no_clip() overlay:NO];
        if (isActive) {
            [ctx drawRoundedRect:simd_make_float4(rr.x + 2.0f, rr.y + 5.0f, 3.0f, rr.h - 10.0f)
                            fill:_ui.theme.accent border:simd_make_float4(0)
                          radius:1.5f borderWidth:0.0f clip:mf_no_clip() overlay:NO];
        }

        MfRect innerR = mf_rect_inset(rr, 7.0f, 3.0f);
        float iconBtnW = fminf(24.0f, innerR.h + 2.0f);
        MfRect visR  = mf_rect_split_left(&innerR, iconBtnW, 4.0f);
        MfRect lockR = mf_rect_split_left(&innerR, iconBtnW, 5.0f);
        MfRect opaR  = mf_rect_split_right(&innerR, 38.0f, 4.0f);
        MfRect selR  = innerR;

        /* Visibility Eye Toggle */
        if ([_ui button:kCanvasLayerVisIds[idx] rect:mf_r4(visR) variant:MF_BTN_GHOST]) {
            mf_canvas_layer_set(_canvas, idx, lyr.name, !lyr.visible, lyr.locked, lyr.opacity);
            lyr.visible = !lyr.visible;
        }
        [_ui setTooltip:(lyr.visible ? "Hide layer" : "Show layer") forRect:mf_r4(visR)];
        {
            float eDim = fminf(15.0f, fminf(visR.w, visR.h) - 2.0f);
            MfRect eIcon = mf_rect_center(visR, eDim, eDim);
            simd_float4 eyeCol = lyr.visible
                ? (isActive ? _ui.theme.accent : _ui.theme.text_primary)
                : simd_make_float4(_ui.theme.text_muted.x, _ui.theme.text_muted.y, _ui.theme.text_muted.z, 0.42f);
            [_ui svgPath:"M 2 12 Q 12 4 22 12 Q 12 20 2 12 Z"
                 viewBox:simd_make_float4(0, 0, 24, 24)
                    rect:mf_r4(eIcon)
                    fill:simd_make_float4(0)
                  stroke:eyeCol
             strokeWidth:1.8f];
            if (lyr.visible) {
                float pSz = fmaxf(3.5f, eDim * 0.28f);
                MfRect pup = mf_rect_center(eIcon, pSz, pSz);
                [ctx drawRoundedRect:mf_r4(pup) fill:eyeCol border:simd_make_float4(0)
                              radius:(pSz * 0.5f) borderWidth:0.0f clip:mf_no_clip() overlay:NO];
            } else {
                [ctx drawLineFrom:simd_make_float2(eIcon.x + 2.0f, eIcon.y + eIcon.h - 2.0f)
                               to:simd_make_float2(eIcon.x + eIcon.w - 2.0f, eIcon.y + 2.0f)
                            color:_ui.theme.danger thickness:1.5f dashed:0.0f flowSpeed:0.0f overlay:NO];
            }
        }

        /* Lock Toggle */
        if ([_ui button:kCanvasLayerLockIds[idx] rect:mf_r4(lockR) variant:MF_BTN_GHOST]) {
            mf_canvas_layer_set(_canvas, idx, lyr.name, lyr.visible, !lyr.locked, lyr.opacity);
            lyr.locked = !lyr.locked;
        }
        [_ui setTooltip:(lyr.locked ? "Unlock layer" : "Lock layer") forRect:mf_r4(lockR)];
        {
            float lDim = fminf(13.0f, fminf(lockR.w, lockR.h) - 2.0f);
            MfRect lIcon = mf_rect_center(lockR, lDim, lDim);
            simd_float4 lkCol = lyr.locked
                ? _ui.theme.warning
                : simd_make_float4(_ui.theme.text_muted.x, _ui.theme.text_muted.y, _ui.theme.text_muted.z, 0.36f);
            [_ui svgIcon:MF_ICON_LOCK rect:mf_r4(lIcon) color:lkCol strokeWidth:(lyr.locked ? 0.0f : 1.5f)];
        }

        /* Click-to-Select Layer Label (clean ghost hit button inside highlighted row) */
        char lyrLbl[48];
        snprintf(lyrLbl, sizeof(lyrLbl), "L%u · %s", idx + 1u, lyr.name[0] ? lyr.name : "Layer");
        if ([_ui button:lyrLbl rect:mf_r4(selR) variant:MF_BTN_GHOST]) {
            mf_canvas_set_active_layer(_canvas, idx);
            activeLayer = idx;
            _canvasBrush.layer_idx = (uint8_t)idx;
        }

        /* Opacity Readout */
        char opStr[16];
        snprintf(opStr, sizeof(opStr), "%.0f%%", lyr.opacity * 100.0f);
        [ctx drawText:opStr x:(opaR.x + opaR.w - 2.0f) y:(opaR.y + opaR.h * 0.5f) align:MF_ALIGN_RIGHT
                 font:MF_FONT_MONO size:9.5f bold:YES
                color:(isActive ? _ui.theme.accent : _ui.theme.text_muted) alpha:(lyr.visible ? 1.0f : 0.45f)
                 clip:mf_no_clip() overlay:NO];
    }

    /* --- Card 3: Canvas Actions & Zero-Alloc SVG Export --- */
    [_ui card:mf_r4(actCard) title:"Actions & SVG Export" elevation:8.0f];
    MfRect ac = mf_rect_pad(actCard, (MfEdgeInsets){ 38.0f, 12.0f, 10.0f, 12.0f });

    MfRect urRow = mf_rect_split_top(&ac, 28.0f, 7.0f);
    MfRect urBtns[2];
    mf_layout_hstack(urRow, halfW, 2, 7.0f, urBtns);
    if ([_ui button:"↶ Undo" rect:mf_r4(urBtns[0]) variant:MF_BTN_SECONDARY]) {
        if (mf_canvas_undo(_canvas)) [_ui pushToast:"Canvas Undo" accentHex:kAccentPalette[_accentIdx] duration:1.4f];
    }
    if ([_ui button:"↷ Redo" rect:mf_r4(urBtns[1]) variant:MF_BTN_SECONDARY]) {
        if (mf_canvas_redo(_canvas)) [_ui pushToast:"Canvas Redo" accentHex:0x10B981 duration:1.4f];
    }

    MfRect utilRow = mf_rect_split_top(&ac, 28.0f, 8.0f);
    float thirdW[3] = { 1.15f, 0.98f, 0.87f };
    MfRect utilBtns[3];
    mf_layout_hstack(utilRow, thirdW, 3, 6.0f, utilBtns);
    if ([_ui button:"Reset View" rect:mf_r4(utilBtns[0]) variant:MF_BTN_SECONDARY]) {
        mf_canvas_reset_view(_canvas);
        [_ui pushToast:"Camera reset to 100%" accentHex:kAccentPalette[_accentIdx] duration:1.5f];
    }
    if ([_ui button:"Re-Seed" rect:mf_r4(utilBtns[1]) variant:MF_BTN_SECONDARY]) {
        mf_canvas_seed_demo(_canvas);
        MfCanvasCamera resetCam = mf_canvas_get_camera(_canvas);
        resetCam.zoom = 1.12f;
        mf_canvas_set_camera(_canvas, resetCam);
        [_ui pushToast:"Re-seeded 3-layer vector demo" accentHex:0x10B981 duration:1.8f];
    }
    if ([_ui button:"Clear" rect:mf_r4(utilBtns[2]) variant:MF_BTN_DANGER]) {
        mf_canvas_clear(_canvas);
        [_ui pushToast:"Canvas cleared (⌘Z to undo)" accentHex:0xEF4444 duration:1.8f];
    }

    if ([_ui button:"Export SVG" rect:mf_r4(ac) variant:MF_BTN_PRIMARY]) {
        [self exportCanvasSvgAction];
    }
    [_ui setTooltip:"Export vector canvas to zero-alloc SVG buffer (clipboard + Save dialog)" forRect:mf_r4(ac)];

    return _canvasLastResult.drawing ? YES : NO;
}

/* =========================================================================
 * Tab 9: Zero-GC HTML + CSS Web UI Showcase (Grid · Auto-Wrap · Glass)
 * ========================================================================= */
- (BOOL)drawWebUiTab:(MFMetalContext *)ctx area:(MfRect)area dt:(float)dt time:(double)nowSec {
    if (!_webUi && ctx) {
        _webUi = [[StudioWebUIController alloc] initWithMetalContext:ctx];
    }
    if (!_webUi) return NO;
    BOOL isDark = _dark || (_stylePresetIdx > 0 && _ui.theme.bg.x < 0.25f);
    return [_webUi drawInRect:simd_make_float4(area.x, area.y, area.w, area.h)
                         dark:isDark dt:dt time:nowSec];
}

/* =========================================================================
 * Main 120Hz Render Frame (with MfFrameProfiler + Named Spans + v2 Overlays)
 * ========================================================================= */
- (BOOL)metalContext:(MFMetalContext *)ctx updateAndDrawWithDt:(float)dt time:(double)nowSec {
    (void)nowSec;
    mf_profiler_begin_frame(&_profiler);
    int32_t spChrome = mf_profiler_begin_span(&_profiler, "chrome");

    [self syncActiveTheme];
    _ui.soundEnabled = _soundEnabled;

    [_ui beginFrameWithDt:dt];

    /* v3.0/v4.0 Context-Scoped Chord Keymap Dispatch (⌘K ⌘T/H/E/P/S/G · ⌘1..7) */
    if (!_paletteOpen) {
        const char *kmCtx = (_tab == 5 && _codeFocused) ? "editor" : "global";
        uint32_t kmAct = STUDIO_ACT_NONE;
        MfKeymapMatch kmRes = [_ui dispatchKeymap:&_keymap context:kmCtx outAction:&kmAct];
        if (kmRes == MF_KEYMAP_MATCHED) {
            [self handleKeymapAction:kmAct];
        }
    }

    /* Sync global MfSignalStore (theme/tab/accent -> derived hash + observer flush) */
    studio_reactive_sync(&_reactive, _dark ? true : false, _tab, _accentIdx);
    [self syncActiveTheme];

    float w = ctx.viewportWidth;
    float h = ctx.viewportHeight;
    float chromeBorderW = (_stylePresetIdx > 0) ? fmaxf(1.0f, [_ui currentStyle].border_width) : 1.0f;

    /* 1. Top Toolbar (54px) */
    [ctx drawRoundedRect:simd_make_float4(0, 0, w, 54.0f) fill:_ui.theme.surface_elevated
                  border:_ui.theme.border radius:0.0f borderWidth:chromeBorderW clip:mf_no_clip() overlay:NO];

    if ([_ui button:"☰ Drawer" rect:simd_make_float4(14.0f, 13.0f, 80.0f, 28.0f) variant:MF_BTN_SECONDARY]) {
        _drawerOpen = !_drawerOpen;
    }
    [ctx drawText:"MetalForge Studio" x:104.0f y:27.0f align:MF_ALIGN_LEFT
             font:MF_FONT_ROUNDED size:15.5f bold:YES color:_ui.theme.text_primary alpha:1.0f
             clip:mf_no_clip() overlay:NO];
    char verBadge[40];
    snprintf(verBadge, sizeof(verBadge), "v%s · %s", mf_version_string(), _useOklchSeed ? "Seed" : "OKLCH");
    [_ui badge:verBadge x:250.0f y:17.0f colorHex:mf_simd_to_hex(_ui.theme.accent)];

    /* Top-Bar ⌘K ⌘P Spotlight Command Palette Pill */
    simd_float4 cmdBtnR = simd_make_float4(382.0f, 13.0f, 122.0f, 28.0f);
    if ([_ui button:"⌘K ⌘P Palette" rect:cmdBtnR variant:(_paletteOpen ? MF_BTN_PRIMARY : MF_BTN_PILL)]) {
        _paletteOpen = !_paletteOpen;
    }
    [_ui setTooltip:"Open Spotlight Command Palette (⌘K ⌘P)" forRect:cmdBtnR];

    /* Top-right controls */
    float rx = w - 14.0f;
    rx -= 72.0f;
    if ([_ui button:(_dark ? "☀ Light" : "☾ Dark") rect:simd_make_float4(rx, 13.0f, 72.0f, 28.0f) variant:MF_BTN_SECONDARY]) {
        _stylePresetIdx = 0;
        _dark = !_dark;
        [self syncActiveTheme];
        [_ui pushToast:(_dark ? "Dark Theme Active" : "Light Theme Active") accentHex:kAccentPalette[_accentIdx] duration:2.0f];
    }
    rx -= 60.0f;
    if ([_ui button:"About" rect:simd_make_float4(rx, 13.0f, 54.0f, 28.0f) variant:MF_BTN_PILL]) {
        _modalOpen = YES;
    }
    rx -= 52.0f;
    simd_float4 hudBtnR = simd_make_float4(rx, 13.0f, 46.0f, 28.0f);
    if ([_ui button:"HUD" rect:hudBtnR variant:(_perfHudOpen ? MF_BTN_PRIMARY : MF_BTN_SECONDARY)]) {
        _perfHudOpen = !_perfHudOpen;
    }
    [_ui setTooltip:"Toggle PerfHUD Profiler Overlay (⇧⌘P)" forRect:hudBtnR];

    rx -= 58.0f;
    if ([_ui button:(_soundEnabled ? "SFX On" : "Muted") rect:simd_make_float4(rx, 13.0f, 52.0f, 28.0f)
            variant:(_soundEnabled ? MF_BTN_SECONDARY : MF_BTN_DANGER)]) {
        _soundEnabled = !_soundEnabled;
        mf_audio_set_muted(!_soundEnabled);
    }
    rx -= 38.0f;
    if ([_ui button:"RM" rect:simd_make_float4(rx, 13.0f, 32.0f, 28.0f)
            variant:(_ui.reducedMotion ? MF_BTN_PRIMARY : MF_BTN_GHOST)]) {
        _ui.reducedMotion = !_ui.reducedMotion;
    }
    [_ui setTooltip:"Toggle Reduced Motion" forRect:simd_make_float4(rx, 13.0f, 32.0f, 28.0f)];

    rx -= 38.0f;
    if ([_ui button:"HC" rect:simd_make_float4(rx, 13.0f, 32.0f, 28.0f)
            variant:(_ui.highContrast ? MF_BTN_PRIMARY : MF_BTN_GHOST)]) {
        _ui.highContrast = !_ui.highContrast;
    }
    [_ui setTooltip:"Toggle High Contrast" forRect:simd_make_float4(rx, 13.0f, 32.0f, 28.0f)];

    rx -= 104.0f;
    NSArray<NSString *> *accItems = @[ @"Ocean Sky", @"Emerald", @"Violet", @"Amber" ];
    if ([_ui dropdownButton:kAccentLabels[_accentIdx] id:"top_acc_dd"
                       rect:simd_make_float4(rx, 13.0f, 98.0f, 28.0f)
                      items:accItems selectedIndex:&_accentIdx inView:ctx.view]) {
        if (_stylePresetIdx != 0) _stylePresetIdx = 0;
        [self syncActiveTheme];
    }

    /* v4.0 Live Any-Style 6-Preset Switcher Dropdown Pill */
    rx -= 148.0f;
    NSArray<NSString *> *styleItems = @[
        @"Default", @"Liquid Glass", @"Neobrutalist", @"Cyberpunk HUD",
        @"Swiss Minimal", @"Tactile Hardware", @"WCAG AAA"
    ];
    simd_float4 styleDdR = simd_make_float4(rx, 13.0f, 142.0f, 28.0f);
    if ([_ui dropdownButton:kStylePresetLabels[_stylePresetIdx] id:"top_style_dd"
                       rect:styleDdR items:styleItems selectedIndex:&_stylePresetIdx inView:ctx.view]) {
        [self selectStylePresetIndex:_stylePresetIdx showToast:YES];
    }
    [_ui setTooltip:"Switch Any-Style Design Preset (⌘K ⌘S)" forRect:styleDdR];

    if (rx > 620.0f) {
        float dispMs = (ctx.lastFrameMs > 0.01f) ? ctx.lastFrameMs : ctx.stats.lastCpuEncodeMs;
        char hud[64];
        snprintf(hud, sizeof(hud), "%.2f ms · %.0f FPS", dispMs, ctx.smoothedFps);
        [ctx drawText:hud x:(rx - 10.0f) y:27.0f align:MF_ALIGN_RIGHT
                 font:MF_FONT_MONO size:10.0f bold:NO color:_ui.theme.text_muted alpha:1.0f
                 clip:mf_no_clip() overlay:NO];
    }

    /* 2. Left Navigation Sidebar (276px — fits all 8 modules, Any-Style card, Telemetry & full SafetyBadge at 1.04x) */
    float sideW = 276.0f;
    [ctx drawRoundedRect:simd_make_float4(0, 54.0f, sideW, h - 54.0f) fill:_ui.theme.surface
                  border:_ui.theme.border radius:0.0f borderWidth:chromeBorderW clip:mf_no_clip() overlay:NO];

    [ctx drawText:"STUDIO MODULES (v6.0)" x:14.0f y:66.0f align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:NO];

    const char *navLabels[9] = {
        "1 · Motion & Physics",
        "2 · GPU & Shaders",
        "3 · UTF-8 & Virtual",
        "4 · SIMD, ASM & Mem",
        "5 · Pro Audio & UI",
        "6 · IDE & v3",
        "7 · SVGs & Graphs",
        "8 · Canvas",
        "9 · Web UI · HTML+CSS"
    };
    const char *navSubs[9] = {
        "Springs · XPBD · BVH · Hull",
        "13 SDF · OKLCH Wheel · Ramp",
        "BiDi · SplitPane · 100k List",
        "ARM64 ASM · Radix · SB Pool",
        "FFT · Pluck · FM · WAV · Mixer",
        "Editor · Flex · Blur · Chords",
        "LTTB · OHLC · Donut · Nodes",
        "Infinite Zoom · 8 Layers · SVG",
        "Zero-GC HTML · CSS Grid · Wrap"
    };
    float navAvailH = (h - 296.0f) - 82.0f;
    float navStride = fminf(44.5f, fmaxf(37.5f, navAvailH / 9.0f));
    float navBtnH   = fminf(27.0f, navStride - 14.5f);
    for (int i = 0; i < 9; i++) {
        float ny = 75.0f + (float)i * navStride;
        simd_float4 nr = simd_make_float4(12.0f, ny, sideW - 24.0f, navBtnH);
        if ([_ui button:navLabels[i] rect:nr variant:(i == _tab ? MF_BTN_PRIMARY : MF_BTN_GHOST)]) {
            _tab = i;
        }
        [ctx drawText:navSubs[i] x:20.0f y:(ny + navBtnH + 7.5f) align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:8.5f bold:NO color:_ui.theme.text_muted alpha:0.92f clip:mf_no_clip() overlay:NO];
    }

    /* Sidebar Any-Style + OKLCH Live Seed & WCAG/APCA Contrast Card */
    MfThemeSpec curSpec = [_ui currentStyle];
    float sideCardRad = (_stylePresetIdx > 0 || _useOklchSeed) ? curSpec.radius_md : 10.0f;
    float sideCardBw  = (_stylePresetIdx > 0 || _useOklchSeed) ? fminf(2.2f, curSpec.border_width) : 1.0f;
    simd_float4 stCardR = simd_make_float4(12.0f, h - 296.0f, sideW - 24.0f, 106.0f);
    [ctx drawRoundedRect:stCardR fill:_ui.theme.pill border:_ui.theme.border
                  radius:sideCardRad borderWidth:sideCardBw clip:mf_no_clip() overlay:NO];
    [ctx drawText:(_useOklchSeed ? "OKLCH SEED ENGINE (⌘K ⌘O)" : "ANY-STYLE ENGINE (⌘K ⌘S)")
                x:(stCardR.x + 10.0f) y:(stCardR.y + 15.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];
    char sideDdLbl[40];
    if (_useOklchSeed) {
        snprintf(sideDdLbl, sizeof(sideDdLbl), "OKLCH H%.0f° · C%.2f", _oklchHue, _oklchChroma);
    } else {
        snprintf(sideDdLbl, sizeof(sideDdLbl), "%s", kStylePresetLabels[_stylePresetIdx]);
    }
    if ([_ui dropdownButton:sideDdLbl id:"side_style_dd"
                       rect:simd_make_float4(stCardR.x + 10.0f, stCardR.y + 27.0f, stCardR.z - 20.0f, 26.0f)
                      items:styleItems selectedIndex:&_stylePresetIdx inView:ctx.view]) {
        [self selectStylePresetIndex:_stylePresetIdx showToast:YES];
    }
    char stMeta1[64], stMeta2[64];
    MfColor4 sideFg = { _ui.theme.text_primary.x, _ui.theme.text_primary.y, _ui.theme.text_primary.z, 1.0f };
    MfColor4 sideBg = { _ui.theme.surface.x, _ui.theme.surface.y, _ui.theme.surface.z, 1.0f };
    float contrast = mf_oklch_contrast_wcag(sideFg, sideBg);
    float apcaLc   = mf_oklch_contrast_apca(sideFg, sideBg);
    const char *matName = ((_stylePresetIdx > 0 || _useOklchSeed) && curSpec.material_style < 5u) ? kStyleMaterialNames[curSpec.material_style] : "Adaptive";
    snprintf(stMeta1, sizeof(stMeta1), "WCAG %.1f:1 · APCA Lc %+.0f", contrast, apcaLc);
    snprintf(stMeta2, sizeof(stMeta2), "Mat:%s · Rad %.0f · %s",
             matName,
             ((_stylePresetIdx > 0 || _useOklchSeed) ? curSpec.radius_md : 12.0f),
             ((_stylePresetIdx > 0 || _useOklchSeed) && curSpec.hard_shadow) ? "HardSh" : "SoftSh");
    [ctx drawTextClipped:stMeta1 x:(stCardR.x + 10.0f) y:(stCardR.y + 69.0f) maxWidth:(stCardR.z - 20.0f)
                    font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    [ctx drawTextClipped:stMeta2 x:(stCardR.x + 10.0f) y:(stCardR.y + 89.0f) maxWidth:(stCardR.z - 20.0f)
                    font:MF_FONT_MONO size:9.0f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];

    /* Sidebar Bottom Live Engine Telemetry Card */
    MFMetalStats mStats = ctx.stats;
    simd_float4 telR = simd_make_float4(12.0f, h - 182.0f, sideW - 24.0f, 138.0f);
    [ctx drawRoundedRect:telR fill:_ui.theme.pill border:_ui.theme.border
                  radius:sideCardRad borderWidth:sideCardBw clip:mf_no_clip() overlay:NO];
    char telHdr[48];
    snprintf(telHdr, sizeof(telHdr), "ENGINE TELEMETRY v%s", mf_version_string());
    [ctx drawText:telHdr x:(telR.x + 10.0f) y:(telR.y + 15.0f) align:MF_ALIGN_LEFT
             font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:NO];
    char t1[56], t2[56], t3[56], t4[56], t5[56];
    snprintf(t1, sizeof(t1), "View: %.0f×%.0f @%.0fx Retina", w, h, ctx.backingScale);
    snprintf(t2, sizeof(t2), "GPU: %.2fms · Draws: %u", mStats.lastGpuMs, mStats.drawCalls);
    snprintf(t3, sizeof(t3), "Atlas: %u glyphs (%.1f%%)", mStats.atlasGlyphCount, mStats.atlasOccupancy * 100.0f);
    snprintf(t4, sizeof(t4), "SigGen: #%llu · A11y: %u",
             (unsigned long long)mf_signal_dirty_generation(&_reactive.store),
             _ui.a11yTree->count);
    snprintf(t5, sizeof(t5), "⌘K ⌘O OKLCH · ⌘K ⌘S Style");
    [ctx drawTextClipped:t1 x:(telR.x + 10.0f) y:(telR.y + 36.0f) maxWidth:(telR.z - 20.0f) font:MF_FONT_MONO size:9.6f bold:NO color:_ui.theme.text_primary alpha:1.0f overlay:NO];
    [ctx drawTextClipped:t2 x:(telR.x + 10.0f) y:(telR.y + 55.0f) maxWidth:(telR.z - 20.0f) font:MF_FONT_MONO size:9.6f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    [ctx drawTextClipped:t3 x:(telR.x + 10.0f) y:(telR.y + 74.0f) maxWidth:(telR.z - 20.0f) font:MF_FONT_MONO size:9.6f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    [ctx drawTextClipped:t4 x:(telR.x + 10.0f) y:(telR.y + 93.0f) maxWidth:(telR.z - 20.0f) font:MF_FONT_MONO size:9.6f bold:NO color:_ui.theme.text_muted alpha:1.0f overlay:NO];
    [ctx drawTextClipped:t5 x:(telR.x + 10.0f) y:(telR.y + 118.0f) maxWidth:(telR.z - 20.0f) font:MF_FONT_MONO size:9.2f bold:YES color:_ui.theme.accent alpha:0.95f overlay:NO];

    /* Sidebar Footer Live Zero-Leak Safety Auditor Badge (w = 264px -> full unclipped text even at 1.04x!) */
    [_ui safetyBadge:simd_make_float4(6.0f, h - 36.0f, sideW - 12.0f, 28.0f)];
    mf_profiler_end_span(&_profiler, spChrome);

    /* 3. Active Tab Content Area */
    int32_t spTab = mf_profiler_begin_span(&_profiler, "tab_content");
    MfRect content = { sideW + 16.0f, 70.0f, w - sideW - 32.0f, h - 86.0f };
    BOOL anim = NO;
    if (_tab == 0)      anim = [self drawMotionTab:ctx area:content dt:dt];
    else if (_tab == 1) anim = [self drawGpuTab:ctx area:content dt:dt];
    else if (_tab == 2) anim = [self drawUtf8LayoutTab:ctx area:content];
    else if (_tab == 3) anim = [self drawMathMemTab:ctx area:content];
    else if (_tab == 4) anim = [self drawAudioUiTab:ctx area:content];
    else if (_tab == 5) anim = [self drawIdeV3Tab:ctx area:content dt:dt];
    else if (_tab == 6) anim = [self drawSvgGraphsTab:ctx area:content dt:dt];
    else if (_tab == 7) anim = [self drawCanvasTab:ctx area:content dt:dt];
    else                anim = [self drawWebUiTab:ctx area:content dt:dt time:nowSec];
    mf_profiler_end_span(&_profiler, spTab);

    /* 4. Global Overlays (Drawer, Modal, ⌘K Command Palette, Frosted PerfHUD) */
    int32_t spOv = mf_profiler_begin_span(&_profiler, "overlays");

    /* Slide-Over Drawer (with v5.0 OKLCH Live Seed Controls) */
    float dx = [_ui beginDrawer:"studio_drawer" open:&_drawerOpen width:290.0f fromRight:NO];
    if (dx > -290.0f) {
        char drwHdr[48];
        snprintf(drwHdr, sizeof(drwHdr), "Studio Settings (v%s)", mf_version_string());
        [ctx drawText:drwHdr x:(dx + 20.0f) y:30.0f align:MF_ALIGN_LEFT
                 font:MF_FONT_ROUNDED size:16.0f bold:YES color:_ui.theme.text_primary alpha:1.0f
                 clip:mf_no_clip() overlay:YES];
        if ([_ui toggle:"Dark Appearance" id:"drw_dark" rect:simd_make_float4(dx + 20.0f, 60.0f, 250.0f, 26.0f) value:&_dark]) {
            if (!_useOklchSeed) _stylePresetIdx = 0;
            [self syncActiveTheme];
        }
        BOOL rm = _ui.reducedMotion;
        if ([_ui toggle:"Reduced Motion" id:"drw_rm" rect:simd_make_float4(dx + 20.0f, 94.0f, 250.0f, 26.0f) value:&rm]) {
            _ui.reducedMotion = rm;
        }
        BOOL hc = _ui.highContrast;
        if ([_ui toggle:"High Contrast" id:"drw_hc" rect:simd_make_float4(dx + 20.0f, 128.0f, 250.0f, 26.0f) value:&hc]) {
            _ui.highContrast = hc;
        }
        [_ui toggle:"PerfHUD Profiler" id:"drw_hud" rect:simd_make_float4(dx + 20.0f, 162.0f, 250.0f, 26.0f) value:&_perfHudOpen];
        if ([_ui toggle:"CoreAudio SFX" id:"drw_sfx" rect:simd_make_float4(dx + 20.0f, 196.0f, 250.0f, 26.0f) value:&_soundEnabled]) {
            mf_audio_set_muted(!_soundEnabled);
        }
        BOOL hap = _ui.hapticsEnabled;
        if ([_ui toggle:"Force Touch Haptics" id:"drw_hap" rect:simd_make_float4(dx + 20.0f, 230.0f, 250.0f, 26.0f) value:&hap]) {
            _ui.hapticsEnabled = hap;
        }
        if ([_ui dropdownButton:kStylePresetLabels[_stylePresetIdx] id:"drw_style_dd"
                           rect:simd_make_float4(dx + 20.0f, 268.0f, 250.0f, 28.0f)
                          items:styleItems selectedIndex:&_stylePresetIdx inView:ctx.view]) {
            [self selectStylePresetIndex:_stylePresetIdx showToast:YES];
        }

        /* v5.0 OKLCH Live Seed Theme Section inside Drawer */
        [ctx drawText:"v5.0 OKLCH LIVE SEED THEME" x:(dx + 20.0f) y:314.0f align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.accent alpha:1.0f clip:mf_no_clip() overlay:YES];
        if ([_ui toggle:"OKLCH Live Seed" id:"drw_oklch" rect:simd_make_float4(dx + 20.0f, 328.0f, 250.0f, 26.0f) value:&_useOklchSeed]) {
            [self syncActiveTheme];
        }
        if ([_ui slider:"OKLCH Hue" id:"drw_ok_hue" rect:simd_make_float4(dx + 20.0f, 362.0f, 250.0f, 34.0f)
                  value:&_oklchHue min:0.0f max:360.0f format:"%.0f°"]) {
            _useOklchSeed = YES;
            [self syncActiveTheme];
        }
        if ([_ui slider:"OKLCH Chroma" id:"drw_ok_chr" rect:simd_make_float4(dx + 20.0f, 404.0f, 250.0f, 34.0f)
                  value:&_oklchChroma min:0.04f max:0.24f format:"%.2f"]) {
            _useOklchSeed = YES;
            [self syncActiveTheme];
        }
        /* Mini 11-step OKLCH Tonal Ramp Bar */
        MfColor4 drwRamp[11];
        mf_oklch_tonal_ramp(_oklchHue, _oklchChroma, drwRamp);
        float dSwW = 250.0f / 11.0f;
        for (int i = 0; i < 11; i++) {
            [ctx drawRoundedRect:simd_make_float4(dx + 20.0f + (float)i * dSwW, 446.0f, dSwW - 2.0f, 16.0f)
                            fill:mf_c4_to_simd(drwRamp[i]) border:_ui.theme.border
                          radius:3.0f borderWidth:0.6f clip:mf_no_clip() overlay:YES];
        }
        char drwCon[64];
        snprintf(drwCon, sizeof(drwCon), "WCAG %.1f:1 · APCA Lc %+.1f", contrast, apcaLc);
        [ctx drawText:drwCon x:(dx + 20.0f) y:476.0f align:MF_ALIGN_LEFT
                 font:MF_FONT_MONO size:9.5f bold:YES color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];

        if ([_ui button:"Trigger Studio Toast" rect:simd_make_float4(dx + 20.0f, 498.0f, 250.0f, 32.0f) variant:MF_BTN_PRIMARY]) {
            char toastMsg[64];
            snprintf(toastMsg, sizeof(toastMsg), "MetalForge Studio v%s 120Hz Active", mf_version_string());
            [_ui pushToast:toastMsg accentHex:0x10B981 duration:2.4f];
        }
        if ([_ui button:"Close Settings Drawer" rect:simd_make_float4(dx + 20.0f, 540.0f, 250.0f, 30.0f) variant:MF_BTN_SECONDARY]) {
            _drawerOpen = NO;
        }
        [_ui endDrawer];
    }

    /* Spring Modal Dialog */
    simd_float4 mr;
    char modalTitle[64];
    snprintf(modalTitle, sizeof(modalTitle), "About MetalForge Studio v%s", mf_version_string());
    if ([_ui beginModal:"studio_modal" open:&_modalOpen size:simd_make_float2(576.0f, 272.0f)
                  title:modalTitle outRect:&mr]) {
        [ctx drawText:"Zero-GC HTML+CSS Grid Engine, OKLCH, XPBD/BVH & ARM64 ASM"
                    x:(mr.x + 20.0f) y:(mr.y + 62.0f) align:MF_ALIGN_LEFT font:MF_FONT_SANS size:12.5f bold:YES
                color:_ui.theme.text_primary alpha:1.0f clip:mf_no_clip() overlay:YES];
        [ctx drawText:"• v6.0 Web Engine: Zero-GC HTML+CSS DOM · Grid L2 · Knuth-Plass Wrap"
                    x:(mr.x + 20.0f) y:(mr.y + 88.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.2f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];
        [ctx drawText:"• v5.0 OKLCH & Physics: GPU Wheel (Mode 15) · XPBD · 2D BVH · Hull"
                    x:(mr.x + 20.0f) y:(mr.y + 110.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.2f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];
        [ctx drawText:"• ARM64 NEON ASM · O(N) Radix Sort · SmallBlockPool · 0-Leak Safety"
                    x:(mr.x + 20.0f) y:(mr.y + 132.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.2f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];
        [ctx drawText:"• Any-Style · 100k LTTB · OHLC · Node-Graph · Pro Audio · GPU Canvas"
                    x:(mr.x + 20.0f) y:(mr.y + 154.0f) align:MF_ALIGN_LEFT font:MF_FONT_MONO size:10.2f bold:NO
                color:_ui.theme.text_muted alpha:1.0f clip:mf_no_clip() overlay:YES];
        char verLine[112];
        snprintf(verLine, sizeof(verLine), "• Library: v%s (ABI %u) · GPU: %s",
                 mf_version_string(), mf_abi_version(),
                 ctx.device.name ? [ctx.device.name UTF8String] : "Apple GPU");
        [ctx drawTextClipped:verLine x:(mr.x + 20.0f) y:(mr.y + 182.0f) maxWidth:(mr.z - 40.0f)
                        font:MF_FONT_MONO size:10.2f bold:YES color:_ui.theme.accent alpha:1.0f overlay:YES];
        if ([_ui button:"Close Modal" rect:simd_make_float4(mr.x + mr.z - 124.0f, mr.y + mr.w - 46.0f, 104.0f, 30.0f)
                variant:MF_BTN_PRIMARY]) {
            _modalOpen = NO;
        }
        [_ui endModal];
    }

    /* ⌘K ⌘P Spotlight Command Palette */
    int execCmd = -1;
    if ([_ui beginCommandPalette:"studio_palette"
                            open:&_paletteOpen
                           state:&_paletteState
                           items:kStudioCommands
                           count:28
                outExecutedIndex:&execCmd]) {
        [_ui endCommandPalette];
    }
    if (execCmd >= 0) {
        [self executeCommand:execCmd];
    }

    /* Frosted Glass PerfHUD Overlay (positioned cleanly top-right, clear of centered Palette) */
    if (_perfHudOpen) {
        BOOL prevOv = _ui.overlayMode;
        _ui.overlayMode = YES;
        simd_float4 hudRect = simd_make_float4(w - 284.0f, 66.0f, 270.0f, 180.0f);
        [_ui perfHud:hudRect profiler:&_profiler stats:ctx.stats];
        _ui.overlayMode = prevOv;
    }

    /* Pending Chord Keymap Indicator Pill (auto-hidden unless chord prefix is active) */
    [_ui chordIndicator:&_keymap];

    mf_profiler_end_span(&_profiler, spOv);
    [_ui endFrame];
    mf_profiler_end_frame(&_profiler);
    return anim || _ui.needsAnimation;
}

/* =========================================================================
 * Input & AppKit Delegate Routing (Coalesced Force Touch Pressure + Scroll)
 * ========================================================================= */
- (void)handleInteractiveDownAt:(NSPoint)pt {
    if (_drawerOpen || _modalOpen || _paletteOpen) return;
    if (_tab == 1 && _oklchWheelRect.w > 8.0f && _oklchWheelRect.h > 8.0f) {
        float cx = _oklchWheelRect.x + _oklchWheelRect.w * 0.5f;
        float cy = _oklchWheelRect.y + _oklchWheelRect.h * 0.5f;
        float r = fminf(_oklchWheelRect.w, _oklchWheelRect.h) * 0.5f;
        float dx = (float)pt.x - cx, dy = (float)pt.y - cy;
        if (dx * dx + dy * dy <= r * r) {
            _draggingOklchWheel = YES;
            [self updateOklchWheelFromPoint:pt];
            [self.gfx wake];
        }
    } else if (_tab == 0 && _xpbdStageRect.w > 10.0f && _xpbdStageRect.h > 10.0f) {
        if (pt.x >= _xpbdStageRect.x && pt.x <= _xpbdStageRect.x + _xpbdStageRect.w &&
            pt.y >= _xpbdStageRect.y && pt.y <= _xpbdStageRect.y + _xpbdStageRect.h) {
            float lx = ((float)pt.x - _xpbdStageRect.x) / _xpbdStageRect.w * STUDIO_XPBD_STAGE_W;
            float ly = ((float)pt.y - _xpbdStageRect.y) / _xpbdStageRect.h * STUDIO_XPBD_STAGE_H;
            studio_xpbd_impulse_at(&_xpbdLab, lx, ly);
            [self.gfx wake];
        }
    }
}

- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt {
    float p = (ctx && ctx.lastPointerPressure > 0.0f) ? ctx.lastPointerPressure : 1.0f;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        if ([_webUi handleMouseDownAt:pt]) { [self.gfx wake]; return; }
    }
    [_ui onMouseDownAt:pt pressure:p];
    [self handleInteractiveDownAt:pt];
}
- (void)metalContext:(MFMetalContext *)ctx mouseDownAt:(NSPoint)pt pressure:(float)pressure {
    (void)ctx;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        if ([_webUi handleMouseDownAt:pt]) { [self.gfx wake]; return; }
    }
    [_ui onMouseDownAt:pt pressure:pressure];
    [self handleInteractiveDownAt:pt];
}
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt {
    float p = (ctx && ctx.lastPointerPressure > 0.0f) ? ctx.lastPointerPressure : 1.0f;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        if ([_webUi handleMouseDraggedAt:pt]) { [self.gfx wake]; return; }
    }
    [_ui onMouseDraggedAt:pt pressure:p];
    if (_draggingOklchWheel) {
        [self updateOklchWheelFromPoint:pt];
        [self.gfx wake];
    }
}
- (void)metalContext:(MFMetalContext *)ctx mouseDraggedAt:(NSPoint)pt pressure:(float)pressure {
    (void)ctx;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        if ([_webUi handleMouseDraggedAt:pt]) { [self.gfx wake]; return; }
    }
    [_ui onMouseDraggedAt:pt pressure:pressure];
    if (_draggingOklchWheel) {
        [self updateOklchWheelFromPoint:pt];
        [self.gfx wake];
    }
}
- (void)metalContext:(MFMetalContext *)ctx mouseUpAt:(NSPoint)pt {
    (void)ctx;
    _draggingOklchWheel = NO;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        [_webUi handleMouseUpAt:pt];
    }
    [_ui onMouseUpAt:pt];
}
- (void)metalContext:(MFMetalContext *)ctx mouseMovedAt:(NSPoint)pt {
    (void)ctx;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        if ([_webUi handleMouseMovedAt:pt]) [self.gfx wake];
    }
    [_ui onMouseMovedAt:pt];
}

- (void)metalContext:(MFMetalContext *)ctx scrollWithEvent:(NSEvent *)event at:(NSPoint)pt {
    (void)ctx;
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen) {
        if ([_webUi handleScrollEvent:event at:pt]) {
            [self.gfx wake];
            return;
        }
    }
    [_ui onScrollEvent:event at:pt];

    /* Tab 0 Card 0D ("Scroll & Trauma Shake") interactive horizontal tile strip */
    if (_tab == 0 && !_paletteOpen && !_drawerOpen && !_modalOpen) {
        NSEventPhase phase = event.phase;
        NSEventPhase mphase = event.momentumPhase;
        BOOL inCard = (_scrollDemoCardRect.w > 10.0f &&
                       pt.x >= _scrollDemoCardRect.x && pt.x <= _scrollDemoCardRect.x + _scrollDemoCardRect.w &&
                       pt.y >= _scrollDemoCardRect.y && pt.y <= _scrollDemoCardRect.y + _scrollDemoCardRect.h);
        if (phase == NSEventPhaseMayBegin || phase == NSEventPhaseBegan) {
            _scrollDemoLatched = inCard;
            if (_scrollDemoLatched) {
                _scrollDemoTouching = YES;
                _scrollPhys.vel = 0.0f;
            }
        }
        BOOL target = _scrollDemoLatched || (phase == NSEventPhaseNone && mphase == NSEventPhaseNone && inCard);
        if (target) {
            float dx = isfinite((float)event.scrollingDeltaX) ? (float)event.scrollingDeltaX : 0.0f;
            float dy = isfinite((float)event.scrollingDeltaY) ? (float)event.scrollingDeltaY : 0.0f;
            float delta = (fabsf(dx) >= fabsf(dy)) ? dx : dy;
            if (phase == NSEventPhaseChanged || phase == NSEventPhaseStationary) {
                _scrollDemoTouching = YES;
                _scrollPhys.pos -= delta;
                _scrollPhys.vel = 0.0f;
            } else if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
                _scrollDemoTouching = NO;
                _scrollPhys.pos -= delta;
                _scrollPhys.vel = 0.0f;
            } else if (mphase == NSEventPhaseBegan || mphase == NSEventPhaseChanged) {
                _scrollDemoTouching = NO;
                float move = -delta;
                if (_scrollPhys.pos >= _scrollPhys.min_pos && _scrollPhys.pos <= _scrollPhys.max_pos) {
                    _scrollPhys.vel = 0.0f;
                    _scrollPhys.pos += move;
                } else if ((_scrollPhys.pos < _scrollPhys.min_pos && move < 0.0f) ||
                           (_scrollPhys.pos > _scrollPhys.max_pos && move > 0.0f)) {
                    _scrollPhys.pos += move * 0.18f;
                } else {
                    _scrollPhys.pos += move;
                }
            } else if (mphase == NSEventPhaseEnded || mphase == NSEventPhaseCancelled) {
                _scrollDemoTouching = NO;
                _scrollDemoLatched = NO;
            } else if (!event.hasPreciseScrollingDeltas) {
                float step = -delta;
                if (!((_scrollPhys.pos <= _scrollPhys.min_pos && step < 0.0f) ||
                      (_scrollPhys.pos >= _scrollPhys.max_pos && step > 0.0f))) {
                    if (_scrollPhys.vel * step < 0.0f) _scrollPhys.vel = 0.0f;
                    mf_scroll_impulse(&_scrollPhys, step * 7.0f, step * 110.0f);
                }
            } else {
                _scrollPhys.pos = fmaxf(_scrollPhys.min_pos, fminf(_scrollPhys.max_pos, _scrollPhys.pos - delta));
                _scrollPhys.vel = 0.0f;
            }
        }
        if (phase == NSEventPhaseEnded || phase == NSEventPhaseCancelled) {
            _scrollDemoTouching = NO;
        }
        if (mphase == NSEventPhaseEnded || mphase == NSEventPhaseCancelled) {
            _scrollDemoLatched = NO;
        }
    } else {
        _scrollDemoTouching = NO;
        _scrollDemoLatched = NO;
    }
    [self.gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx magnify:(CGFloat)magnification at:(NSPoint)pt {
    (void)ctx;
    [_ui onMagnify:magnification at:pt];
    [self.gfx wake];
}

- (void)metalContext:(MFMetalContext *)ctx keyDownWithEvent:(NSEvent *)e {
    (void)ctx;
    NSEventModifierFlags mods = e.modifierFlags;
    BOOL cmd = ((mods & NSEventModifierFlagCommand) != 0);
    BOOL shift = ((mods & NSEventModifierFlagShift) != 0);
    NSString *chars = [e.charactersIgnoringModifiers lowercaseString];

    /* Canvas O(1) Undo/Redo on Tab 8 (⌘Z / ⇧⌘Z) */
    if (cmd && !_paletteOpen && _tab == 7 && [chars isEqualToString:@"z"]) {
        if (shift) {
            if (_canvas && mf_canvas_redo(_canvas)) [_ui pushToast:"Canvas Redo (⇧⌘Z)" accentHex:0x10B981 duration:1.6f];
        } else {
            if (_canvas && mf_canvas_undo(_canvas)) [_ui pushToast:"Canvas Undo (⌘Z)" accentHex:kAccentPalette[_accentIdx] duration:1.6f];
        }
        [self.gfx wake];
        return;
    }

    /* Tab 9 Zero-GC HTML+CSS DOM text input routing (preserve ⌘ shortcuts when not typing) */
    if (_tab == 8 && _webUi && !_drawerOpen && !_modalOpen && !_paletteOpen && !cmd) {
        if ([_webUi hasFocusedTextInput] && [_webUi handleKeyDownEvent:e]) {
            [self.gfx wake];
            return;
        }
    }

    /* UndoStack shortcut when not editing in the v3 CodeEditor or Tab 9 Web UI */
    BOOL webTyping = (_tab == 8 && _webUi && [_webUi hasFocusedTextInput]);
    if (cmd && !_paletteOpen && !(_tab == 5 && _codeFocused) && !webTyping && [chars isEqualToString:@"z"]) {
        if (shift) {
            if (studio_undo_step_forward(&_undoStack)) [_ui pushToast:"Redo (⇧⌘Z)" accentHex:0x10B981 duration:1.8f];
        } else {
            if (studio_undo_step_back(&_undoStack)) [_ui pushToast:"Undo (⌘Z)" accentHex:kAccentPalette[_accentIdx] duration:1.8f];
        }
        [self.gfx wake];
        return;
    }
    /* Forward all keys (including ⌘K chords & editor editing keys) to MFUICtx */
    [_ui onKeyDown:e];
    [self.gfx wake];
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
    self.window.title = [NSString stringWithFormat:@"MetalForge Studio v%s — Zero-GC HTML+CSS Grid, OKLCH, XPBD/BVH & ARM64 ASM", mf_version_string()];
    self.window.minSize = NSMakeSize(1160, 720);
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

    /* 1. Motion & Physics (Light) with XPBD/BVH/Hull, active particles, ripples, springs & toast */
    _tab = 0; _dark = NO; _accentIdx = 0; _stylePresetIdx = 0; _useOklchSeed = NO; _perfHudOpen = NO; _paletteOpen = NO;
    studio_xpbd_reset(&_xpbdLab, true);
    studio_xpbd_impulse_chain(&_xpbdLab, -260.0f, -55.0f);
    mf_particles_confetti(&_particles, 1135.0f, 595.0f, 56);
    mf_ripples_spawn(&_ripples, 1135.0f, 595.0f, 76.0f, 0.70f, 0.01f, 0.52f, 0.78f, 0.95f);
    [_ui pushToast:"MetalForge Studio v6.0.0 · 120Hz Ready" accentHex:0x10B981 duration:0.65f];
    for (int i = 0; i < 16; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:(double)i * 0.016];
    BOOL ok1 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"01_motion_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:0.35];

    /* Let shot 1 toast auto-dismiss cleanly before shot 2 */
    for (int i = 0; i < 32; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:0.4 + (double)i * 0.016];

    /* 2. GPU Materials & Shaders (Dark) — 13 SDF Modes + OKLCH Wheel/Ramp + Live MFMetalStats */
    _tab = 1; _dark = YES; _accentIdx = 2; _stylePresetIdx = 0; _useOklchSeed = NO;
    _oklchHue = 278.0f; _oklchChroma = 0.19f; _oklchWheelStyle = 0;
    mf_particles_burst(&_gpuParticles, 1068.0f, 742.0f, 36, 26.0f, 95.0f, 3.8f, 1.0f, 24.0f, 0.54f, 0.36f, 0.96f);
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:1.0 + (double)i * 0.016];
    BOOL ok2 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"02_gpu_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:1.25];

    /* 3. UTF-8, Split-Pane & 100,000-Row Virtualized List (Light) */
    _tab = 2; _dark = NO; _accentIdx = 1; _stylePresetIdx = 0;
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:1.5 + (double)i * 0.016];
    BOOL ok3 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"03_utf8_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:1.7];

    /* 4. NEON SIMD, Math, Guard-Canaried SlabPool, Interner, MPSC & ParallelFor (Dark) */
    _tab = 3; _dark = YES; _accentIdx = 0; _stylePresetIdx = 0;
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:2.0 + (double)i * 0.016];
    BOOL ok4 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"04_math_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:2.2];

    /* 5. Pro Audio Studio & Native UI Kit (Light Default) */
    _tab = 4; _dark = NO; _accentIdx = 3; _stylePresetIdx = 0;
    [self playMaj9ChordWithOfflinePrime:YES];
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:2.5 + (double)i * 0.016];
    BOOL ok5 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"05_audio_ui_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:2.7];

    /* 6. Slide-Over Drawer + High Contrast + Keyboard Focus Ring (Dark) */
    _tab = 1; _dark = YES; _accentIdx = 0; _stylePresetIdx = 0; _drawerOpen = YES; _modalOpen = NO;
    _ui.highContrast = YES;
    for (int i = 0; i < 26; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:3.0 + (double)i * 0.016];
    uint64_t drwFocusId = mf_fnv1a("Trigger Studio Toast", strlen("Trigger Studio Toast"), 0);
    mf_a11y_set_focus(_ui.a11yTree, drwFocusId, true);
    BOOL ok6 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"06_drawer_hc_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:3.5];

    /* 7. Spring Modal Dialog (Light) */
    _drawerOpen = NO; _modalOpen = YES; _dark = NO; _stylePresetIdx = 0; _ui.highContrast = NO; _tab = 0;
    mf_a11y_clear_focus(_ui.a11yTree);
    for (int i = 0; i < 30; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:3.7 + (double)i * 0.016];
    BOOL ok7 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"07_modal_light.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:4.2];

    /* 8. v2.0 Spotlight ⌘K Command Palette + Frosted PerfHUD + Live Shaders (Dark) */
    _modalOpen = NO; _drawerOpen = NO; _dark = YES; _accentIdx = 0; _stylePresetIdx = 0; _tab = 1;
    _paletteOpen = YES; _perfHudOpen = YES;
    for (int i = 0; i < 30; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:4.5 + (double)i * 0.016];
    _paletteState.selected_index = 6;
    /* Seed profiler with smooth 120Hz ProMotion frame pacing right before snapshot */
    mf_profiler_reset(&_profiler);
    for (int i = 0; i < 48; i++) {
        float simMs = 7.92f + 0.28f * sinf((float)i * 0.38f) + 0.12f * cosf((float)i * 0.92f);
        mf_profiler_record_frame_ms(&_profiler, simMs);
    }
    BOOL ok8 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"08_v2_palette_hud.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:5.1];

    /* 9. v3.0 IDE & v3 Tab (Dark) — GPU CodeEditor + Squiggles + Flexbox + Dual-Kawase Blur + Glyph Atlas */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 5; _dark = YES; _accentIdx = 0; _stylePresetIdx = 0;
    _flexDir = 0; _flexJustify = 2; _flexWrap = 1;
    [self loadCodeLangIndex:0];
    _codeFocused = YES;
    _shaderPhase = 1.35f;
    for (int i = 0; i < 18; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:5.4 + (double)i * 0.016];
    BOOL ok9 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"09_v3_ide_dark.png"]
                                       width:W height:H dt:(1.0f / 60.0f) time:5.75];

    /* 10. v4.0 SVGs & Graphs Tab in Cyberpunk HUD Preset — 100k LTTB, OHLC, Donut, Node-Graph & SVG Gallery */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 6; _stylePresetIdx = (int)MF_STYLE_CYBERPUNK_HUD + 1;
    studio_setup_audio_node_graph(&_nodeGraph);
    for (int i = 0; i < 14; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:6.0 + (double)i * 0.016];
    BOOL ok10 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"10_v4_svg_graphs_cyber.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:6.35];

    /* 11. v4.0 Pro Audio Studio in Neobrutalist Preset — 64-Band FFT, Oscilloscope, Karplus+FM+WAV, FX Rack */
    _tab = 4; _stylePresetIdx = (int)MF_STYLE_NEOBRUTALIST + 1;
    _reverbRoom = 0.76f; _reverbWet = 0.34f;
    _eqLowDb = 3.5f; _eqMidDb = -1.0f; _eqHighDb = 4.0f;
    _compEnabled = YES;
    [self primeProAudioStudioOffline];
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:6.6 + (double)i * 0.016];
    BOOL ok11 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"11_v4_audio_neobrutal.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:6.95];

    /* 12. v4.0 Native GPU Drawing Canvas Studio in Tactile Hardware Preset — 9 Tools, 8 Layers, 1-Draw-Call Mesh */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 7; _stylePresetIdx = (int)MF_STYLE_TACTILE_HARDWARE + 1; _useOklchSeed = NO;
    _canvasShowGrid = YES;
    _canvasBrush.tool = MF_CANVAS_TOOL_PEN;
    [self applyCanvasColorIndex:0];
    if (_canvas) {
        mf_canvas_seed_demo(_canvas);
        MfCanvasCamera cam = mf_canvas_get_camera(_canvas);
        cam.zoom = 1.12f;
        mf_canvas_set_camera(_canvas, cam);
    }
    [_ui onMouseMovedAt:NSMakePoint(760.0, 520.0)];
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:7.2 + (double)i * 0.016];
    BOOL ok12 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"12_v4_canvas_studio.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:7.55];

    /* 13. v5.0 Live OKLCH Seed Theme Showcase — GPU Mode 15 Wheel, 11-Step Ramp, WCAG/APCA, Aurora & Safety Badge */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 1; _dark = YES; _stylePresetIdx = 0;
    _useOklchSeed = YES; _oklchHue = 166.0f; _oklchChroma = 0.18f; _oklchWheelStyle = 0;
    _shaderPhase = 1.28f;
    mf_particles_burst(&_gpuParticles, 1068.0f, 742.0f, 34, 26.0f, 95.0f, 3.8f, 1.0f, 24.0f, 0.14f, 0.88f, 0.72f);
    for (int i = 0; i < 14; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:7.8 + (double)i * 0.016];
    BOOL ok13 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"13_v5_oklch_xpbd.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:8.15];

    /* 14. v6.0 Zero-GC HTML + CSS Web UI Showcase — SaaS Bento Dashboard (Dark) */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 8; _dark = YES; _stylePresetIdx = 0; _useOklchSeed = NO; _accentIdx = 0;
    if (!_webUi) _webUi = [[StudioWebUIController alloc] initWithMetalContext:self.gfx];
    [_webUi selectPreset:0];
    [_webUi triggerDemoDeploy];
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:8.4 + (double)i * 0.016];
    BOOL ok14 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"14_v6_webui_bento_dark.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:8.75];

    /* 15. v6.0 Zero-GC HTML + CSS Web UI Showcase — Auto-Wrap Typography Lab (Light) */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 8; _dark = NO; _stylePresetIdx = 0; _useOklchSeed = NO; _accentIdx = 0;
    [_webUi selectPreset:1];
    for (int i = 0; i < 12; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:9.0 + (double)i * 0.016];
    BOOL ok15 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"15_v6_webui_typo_light.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:9.35];

    /* 16. v6.0 Zero-GC HTML + CSS Web UI Showcase — Native <mf-*> Tools (Dark) */
    _paletteOpen = NO; _perfHudOpen = NO; _drawerOpen = NO; _modalOpen = NO;
    _tab = 8; _dark = YES; _stylePresetIdx = 0; _useOklchSeed = NO; _accentIdx = 0;
    [_webUi selectPreset:3];
    for (int i = 0; i < 4; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:9.5 + (double)i * 0.016];
    [_webUi triggerToolsBurst];
    for (int i = 0; i < 10; i++) [self metalContext:self.gfx updateAndDrawWithDt:(1.0f / 60.0f) time:9.58 + (double)i * 0.016];
    BOOL ok16 = [self.gfx renderSnapshotToPng:[dir stringByAppendingPathComponent:@"16_v6_webui_tools_dark.png"]
                                        width:W height:H dt:(1.0f / 60.0f) time:9.78];

    [self cleanupResources];
    printf("METALFORGE_COMPANION_VERIFY: motion=%d gpu=%d utf8=%d math=%d audio=%d drawer=%d modal=%d palette_hud=%d ide_v3=%d svg_graphs=%d audio_pro=%d canvas=%d oklch_v5=%d webui_bento=%d webui_typo=%d webui_tools=%d\n",
           ok1, ok2, ok3, ok4, ok5, ok6, ok7, ok8, ok9, ok10, ok11, ok12, ok13, ok14, ok15, ok16);
    return (ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9 && ok10 && ok11 && ok12 && ok13 && ok14 && ok15 && ok16) ? 0 : 1;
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
