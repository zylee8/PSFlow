// Local 30 Hz test source. Call serially. The caller owns the returned buffer.
#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

@interface PSDemo : NSObject
- (instancetype)initWithWidth:(int)width height:(int)height;
- (CVPixelBufferRef)newFrameAtIndex:(int64_t)index CF_RETURNS_RETAINED;
@end
