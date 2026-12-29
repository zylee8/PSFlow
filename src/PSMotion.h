#pragma once
#import <Metal/Metal.h>
#import <CoreVideo/CoreVideo.h>

// Confined to PSPlayer's serial presentation queue. All output phases share
// the same motion field. No live frame, texture or per-frame history is kept
// by the estimator after its command buffer has completed.
@interface PSMotion : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
// With a completion handler the returned buffers are GPU destinations.
// Never sample them until the callback reports success. No callback on nil.
- (NSArray *)intermediatesFrom:(CVPixelBufferRef)a to:(CVPixelBufferRef)b count:(int)count
                        ready:(void (^)(BOOL success,double gpuSeconds))ready;
- (void)discardSurfaces;
@end
