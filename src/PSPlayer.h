#pragma once
#import <QuartzCore/QuartzCore.h>
#import "PSDecoder.h"
#import "PSConsole.h"

// Per reporting interval. The first three counts are mutually exclusive
// phases. A bypass or rush is counted in groups, not missing pictures.
typedef struct {
    NSUInteger deadlineCuts,displayCuts,busyCuts;
    NSUInteger bypasses,rushed,resets;
    NSUInteger gpuSamples,firstChanges;
    double gpuMS,firstChangeMS,submitToShowMS;
} PSPlaybackDetail;

@interface PSReport : NSObject
@property PSPlaybackDetail detail;
@property double endedAt;
@property int inputHeight,outputHeight;
@property float sampleFPS,outputFPS,localMS,midMS;
// The HUD uses presentedFPS alone. Content audit is for offline tests only.
@property int presentedFPS,visualFPS;
@property NSUInteger generatedShown;
@property BOOL hasVisualRate;
@property NSUInteger freshOriginals,freshGenerated,repeated,unmeasured;
@property PSGapStats changeGaps;
@property NSUInteger newInputs,omitted,compared,folding;
@property double compareMS;
@property NSUInteger missed,submitted,shown,originalsShown;
@property PSGapStats submitGaps,displayGaps;
@property NSUInteger generated,expired,doubles,maxQueued;
@property NSUInteger avoided;
@property double maxLocalMS,maxWaitMS,maxLeadMS,reserveMS;
@property int targetFPS,displayFPS,peakScheduled;
@property double maxSubmitAgeMS;
@property BOOL submittedOnly,metalFX,interpolating;
@property(copy) NSString *warning;
@end

@interface PSPlayer : NSObject
- (instancetype)initWithLayer:(CAMetalLayer *)layer;
@property(nonatomic,copy) void (^report)(PSReport *);
@property(nonatomic,copy) void (^firstFrame)(void);
@property(atomic) BOOL suspended;
- (void)idle;
- (void)repaint;
- (void)playDemo:(PSProfile *)profile;
- (PSFrameConsumer)startStream:(PSProfile *)profile;
- (void)adjust:(PSProfile *)profile;
- (void)setDisplayLimit:(int)hz;
- (void)setComparisonEnabled:(BOOL)enabled;
- (void)tick;
@end
