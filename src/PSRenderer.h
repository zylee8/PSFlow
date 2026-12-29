#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>

@interface PSRenderer : NSObject
@property(nonatomic,readonly) id<MTLDevice> device;
@property(nonatomic,readonly) BOOL supportsFX;
@property(nonatomic,readonly) BOOL lastUsedFX;
@property(nonatomic,readonly) NSString *problem;
- (instancetype)initWithLayer:(CAMetalLayer *)layer;
- (void)setOutputWidth:(int)width height:(int)height useFX:(BOOL)useFX;
- (void)setComparisonEnabled:(BOOL)enabled;
- (BOOL)render:(CVPixelBufferRef)buffer original:(BOOL)original atTime:(double)time presented:(void(^)(double,NSData *))presented;
- (void)requestDrawable:(dispatch_queue_t)queue ready:(void(^)(id<CAMetalDrawable>))ready;
- (BOOL)render:(CVPixelBufferRef)buffer original:(BOOL)original drawable:(id<CAMetalDrawable>)d
        atTime:(double)time presented:(void(^)(double,NSData *))presented;
// Only used in the offline validation runner. Returns a packed BGRA frame.
- (NSData *)snapshot:(CVPixelBufferRef)buffer;
- (NSData *)snapshot:(CVPixelBufferRef)buffer original:(BOOL)original;
@end
