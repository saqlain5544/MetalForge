#include "mf_audio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <pthread.h>

extern void mf_audio_set_hw_latency_ms(float ms);

static pthread_mutex_t g_audio_mu = PTHREAD_MUTEX_INITIALIZER;
static AudioUnit g_unit = NULL;
static bool g_running = false;
static uint32_t g_au_base_latency_us = 0;
static uint32_t g_last_cb_frames = 0;

static OSStatus mf_audio_cb(void *inRefCon, AudioUnitRenderActionFlags *ioFlags,
                            const AudioTimeStamp *inTs, UInt32 inBus, UInt32 inFrames,
                            AudioBufferList *ioData) {
    (void)inRefCon; (void)ioFlags; (void)inTs; (void)inBus;
    if (!ioData || ioData->mNumberBuffers == 0 || inFrames == 0) return noErr;
    AudioBuffer *b0 = &ioData->mBuffers[0];
    if (!b0->mData || b0->mDataByteSize < sizeof(float)) return noErr;

    /* Guard against 32-bit byte-size overflow and short hardware buffers */
    uint32_t max_b0_frames = (uint32_t)(b0->mDataByteSize / sizeof(float));
    uint32_t render_frames = inFrames < max_b0_frames ? inFrames : max_b0_frames;

    /* Lock-free latency update only when hardware callback slice size changes */
    uint32_t prev_frames = __atomic_load_n(&g_last_cb_frames, __ATOMIC_RELAXED);
    if (prev_frames != render_frames) {
        __atomic_store_n(&g_last_cb_frames, render_frames, __ATOMIC_RELAXED);
        uint32_t base_us = __atomic_load_n(&g_au_base_latency_us, __ATOMIC_ACQUIRE);
        float base_ms = (float)base_us * 0.001f;
        float buf_ms = ((float)render_frames / 48000.0f) * 1000.0f;
        mf_audio_set_hw_latency_ms(base_ms + buf_ms);
    }

    float *l = (float *)b0->mData;
    float *r = NULL;
    if (ioData->mNumberBuffers > 1) {
        AudioBuffer *b1 = &ioData->mBuffers[1];
        if (b1->mData && (size_t)b1->mDataByteSize >= (size_t)render_frames * sizeof(float)) {
            r = (float *)b1->mData;
        }
    }
    mf_audio_render_offline(l, r, render_frames);
    return noErr;
}

bool mf_audio_init(void) {
    pthread_mutex_lock(&g_audio_mu);
    if (g_running) {
        pthread_mutex_unlock(&g_audio_mu);
        return true;
    }

    AudioComponentDescription desc = {0};
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_DefaultOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;

    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    AudioUnit unit = NULL;
    if (!comp || AudioComponentInstanceNew(comp, &unit) != noErr || !unit) {
        pthread_mutex_unlock(&g_audio_mu);
        return false;
    }

    AudioStreamBasicDescription fmt = {0};
    fmt.mSampleRate = 48000.0;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
    fmt.mBytesPerPacket = sizeof(float);
    fmt.mFramesPerPacket = 1;
    fmt.mBytesPerFrame = sizeof(float);
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 32;

    if (AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof(fmt)) != noErr) {
        AudioComponentInstanceDispose(unit);
        pthread_mutex_unlock(&g_audio_mu);
        return false;
    }

    /* Best-effort low-latency I/O buffer hint (256 frames ~5.33ms @ 48kHz); safe if unsupported */
    UInt32 max_frames = 4096;
    (void)AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                               kAudioUnitScope_Global, 0, &max_frames, sizeof(max_frames));
#ifdef kAudioDevicePropertyBufferFrameSize
    UInt32 desired_buf_frames = 256;
    (void)AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize,
                               kAudioUnitScope_Global, 0, &desired_buf_frames, sizeof(desired_buf_frames));
#endif

    AURenderCallbackStruct cb = { mf_audio_cb, NULL };
    if (AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb)) != noErr) {
        AudioComponentInstanceDispose(unit);
        pthread_mutex_unlock(&g_audio_mu);
        return false;
    }

    if (AudioUnitInitialize(unit) != noErr) {
        AudioComponentInstanceDispose(unit);
        pthread_mutex_unlock(&g_audio_mu);
        return false;
    }

    /* Query AudioUnit processing latency + nominal buffer latency */
    Float64 au_lat_sec = 0.0;
    UInt32 lat_sz = sizeof(au_lat_sec);
    if (AudioUnitGetProperty(unit, kAudioUnitProperty_Latency,
                             kAudioUnitScope_Global, 0, &au_lat_sec, &lat_sz) != noErr) {
        au_lat_sec = 0.0;
    }
    float base_ms = (au_lat_sec > 0.0 && au_lat_sec < 1.0) ? (float)(au_lat_sec * 1000.0) : 0.0f;
    uint32_t base_us = (au_lat_sec > 0.0 && au_lat_sec < 1.0) ? (uint32_t)(au_lat_sec * 1000000.0) : 0u;
    __atomic_store_n(&g_au_base_latency_us, base_us, __ATOMIC_RELEASE);
    __atomic_store_n(&g_last_cb_frames, 0u, __ATOMIC_RELEASE);
    mf_audio_set_hw_latency_ms(base_ms + (256.0f / 48000.0f) * 1000.0f);

    if (AudioOutputUnitStart(unit) != noErr) {
        mf_audio_set_hw_latency_ms(0.0f);
        AudioUnitUninitialize(unit);
        AudioComponentInstanceDispose(unit);
        pthread_mutex_unlock(&g_audio_mu);
        return false;
    }

    g_unit = unit;
    g_running = true;
    pthread_mutex_unlock(&g_audio_mu);
    return true;
}

void mf_audio_shutdown(void) {
    pthread_mutex_lock(&g_audio_mu);
    if (!g_unit) {
        pthread_mutex_unlock(&g_audio_mu);
        return;
    }
    if (g_running) {
        AudioOutputUnitStop(g_unit);
        g_running = false;
    }
    AudioUnitUninitialize(g_unit);
    AudioComponentInstanceDispose(g_unit);
    g_unit = NULL;
    __atomic_store_n(&g_last_cb_frames, 0u, __ATOMIC_RELAXED);
    mf_audio_set_hw_latency_ms(0.0f);
    pthread_mutex_unlock(&g_audio_mu);
}
