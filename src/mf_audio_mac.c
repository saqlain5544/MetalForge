#include "mf_audio.h"
#include <AudioToolbox/AudioToolbox.h>
#include <pthread.h>

static pthread_mutex_t g_audio_mu = PTHREAD_MUTEX_INITIALIZER;
static AudioUnit g_unit = NULL;
static bool g_running = false;

static OSStatus mf_audio_cb(void *inRefCon, AudioUnitRenderActionFlags *ioFlags,
                            const AudioTimeStamp *inTs, UInt32 inBus, UInt32 inFrames,
                            AudioBufferList *ioData) {
    (void)inRefCon; (void)ioFlags; (void)inTs; (void)inBus;
    if (!ioData || ioData->mNumberBuffers == 0 || inFrames == 0) return noErr;
    AudioBuffer *b0 = &ioData->mBuffers[0];
    if (!b0->mData || b0->mDataByteSize < inFrames * sizeof(float)) return noErr;
    float *l = (float *)b0->mData;
    float *r = NULL;
    if (ioData->mNumberBuffers > 1) {
        AudioBuffer *b1 = &ioData->mBuffers[1];
        if (b1->mData && b1->mDataByteSize >= inFrames * sizeof(float)) {
            r = (float *)b1->mData;
        }
    }
    mf_audio_render_offline(l, r, inFrames);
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

    if (AudioOutputUnitStart(unit) != noErr) {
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
    pthread_mutex_unlock(&g_audio_mu);
}
