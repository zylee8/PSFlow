#pragma once
#import "PSStability.h"
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

typedef void (^PSFrameConsumer)(CVPixelBufferRef buffer, double receivedAt, BOOL discontinuity);

// One compressed access unit per call. No image copies into CPU BGRA memory.
@interface PSDecoder : NSObject
@property(atomic,copy) PSFrameConsumer output;
@property(atomic,copy) void (^onFailure)(OSStatus code);
@property(atomic,readonly) BOOL hardware;
@property(atomic,readonly) BOOL hevc;
@property(atomic,readonly) NSUInteger decoded;
@property(atomic,readonly) NSUInteger failures;
@property(atomic,readonly) NSUInteger below1080;
@property(atomic,readonly) PSGapStats inputGaps;
@property(atomic,readonly) PSGapStats decodeGaps;
- (instancetype)initWithHEVC:(BOOL)hevc fps:(int)fps;
- (BOOL)push:(const uint8_t *)data length:(size_t)length receivedAt:(double)time missing:(int)missing;
- (void)drain;
- (void)close;
@end
