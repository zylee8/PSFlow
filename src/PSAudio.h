#pragma once
#import "PSStability.h"
#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <stdatomic.h>

#define PS_AUDIO_CAPACITY 16384
typedef struct {
    atomic_uint_fast64_t head,tail; // single producer (Opus), single consumer (AudioUnit)
    atomic_uint targetFrames;
    atomic_int gain;
    atomic_bool suppress;
    atomic_bool ready;
    // Consumer-local playout state. Only modified on the audio callback thread.
    bool started,recover;
    unsigned reserve,window,minimum,credit,fadeIn;
    uint64_t gap;
    atomic_uint_fast64_t played,underruns,silence,longestSilence,discarded,overruns,resampled;
    atomic_bool compare;
    PSPlayoutReference reference;
    PSOutputClock outputClock;
    int16_t samples[PS_AUDIO_CAPACITY*2];
} PSRing;
void PSRingWrite(PSRing *r,const int16_t *pcm,size_t frames,unsigned channels);
void PSRingRender(PSRing *r,float *left,float *right,unsigned frames);

typedef struct {
    uint64_t played,underruns,silence,longestSilence,discarded,overruns;
    unsigned rate;
    PSGapStats arrival;
    uint64_t queued,resampled;
    uint64_t referencePlayed,referencePadded;
    bool referenceInvalid;
    uint64_t outputCallbacks,outputStamps,outputBreaks;
} PSAudioStats;

@interface PSAudio : NSObject
#ifdef PSFLOW_LOOPBACK_TEST
- (uint64_t)testConsumedFrames;
#endif
@property(nonatomic,readonly) uint64_t receivedFrames;
@property(nonatomic,readonly) PSAudioStats stats;
@property(nonatomic) float volume;
@property(nonatomic) BOOL interpolating;
@property(nonatomic) BOOL suspended;
@property(atomic,copy) void (^failure)(OSStatus);
- (void)enablePlayoutComparison;
- (void)prepareChannels:(uint32_t)channels rate:(uint32_t)rate;
- (void)append:(const int16_t *)pcm frames:(size_t)n;
- (void)stop;
@end
