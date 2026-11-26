#include "mf_audio.h"
#include <AudioToolbox/AudioToolbox.h>

static AudioUnit g_unit = NULL;
static bool g_running = false;

static OSStatus mf_audio_cb(void *inRefCon, AudioUnitRenderActionFlags *ioFlags,
                            const AudioTimeStamp *inTs, UInt32 inBus, UInt32 inFrames,
                            AudioBufferList *ioData) {
    (void)inRefCon; (void)ioFlags; (void)inTs; (void)inBus;
    if (!ioData || ioData->mNumberBuffers == 0) return noErr;
    float *l = (float *)ioData->mBuffers[0].mData;
    float *r = ioData->mNumberBuffers > 1 ? (float *)ioData->mBuffers[1].mData : NULL;
    mf_audio_render_offline(l, r, inFrames);
    return noErr;
}

bool mf_audio_init(void) {
    if (g_running) return true;
    AudioComponentDescription desc = {0};
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_DefaultOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;

    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (!comp || AudioComponentInstanceNew(comp, &g_unit) != noErr) return false;

    AudioStreamBasicDescription fmt = {0};
    fmt.mSampleRate = 48000.0;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
    fmt.mBytesPerPacket = sizeof(float);
    fmt.mFramesPerPacket = 1;
    fmt.mBytesPerFrame = sizeof(float);
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 32;

    AudioUnitSetProperty(g_unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof(fmt));
    AURenderCallbackStruct cb = { mf_audio_cb, NULL };
    AudioUnitSetProperty(g_unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb));

    if (AudioUnitInitialize(g_unit) == noErr && AudioOutputUnitStart(g_unit) == noErr) {
        g_running = true;
        return true;
    }
    return false;
}

void mf_audio_shutdown(void) {
    if (!g_unit) return;
    if (g_running) { AudioOutputUnitStop(g_unit); g_running = false; }
    AudioUnitUninitialize(g_unit);
    AudioComponentInstanceDispose(g_unit);
    g_unit = NULL;
}
