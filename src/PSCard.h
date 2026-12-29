#pragma once
#import "PSDecoder.h"
#import "PSAudio.h"
#import <AVFoundation/AVFoundation.h>

// Only this named external USB game-capture device. Never default to a camera
// or the Mac's microphone. HDMI audio is optional and requires user opt-in.
BOOL PSIsGameCapture(NSString *name, int32_t transport, AVCaptureDeviceType type, BOOL audio);
BOOL PSCardFormatFits(int width,int height,OSType format,double rate);
BOOL PSCardSharedFormatFits(int width,int height,OSType format);
BOOL PSCardPictureValid(CVPixelBufferRef image);
BOOL PSCardRateIs60(CMTime low,CMTime high);
// Verify actual callback cadence before replacing a running picture.
// Only timestamps are retained. No warm-up frames enter the player.
typedef struct { double start; unsigned intervals; BOOL ready; } PSCardWarmup;
BOOL PSCardCanPresent(PSCardWarmup *gate,double now);
typedef struct {
    uint64_t count,discarded,invalid,zeroCopy,stamps;
    double deliveryMS;
    PSGapStats gaps;
    unsigned sourceHeight;
} PSCardStats;

@interface PSCardInput : NSObject
// All lifecycle callbacks on the main queue, after authorization. A switch
// happens only after the format and rate are verified. No cached warm-up frames.
- (void)start:(void(^)(void))ready failed:(void(^)(NSString *message))failure;
- (void)stop;
@end

@interface PSCard : PSCardInput
@property(atomic,copy) PSFrameConsumer output;
@property(nonatomic,readonly) PSCardStats stats;
@end

@interface PSCardSound : PSCardInput
@property(nonatomic,readonly) PSAudio *audio;
@end
