#import "PSRenderer.h"

// Reuse the same read lock as content cadence detection in the live path.
enum { PSLumaWidth=32, PSLumaHeight=18, PSLumaCount=PSLumaWidth*PSLumaHeight };
typedef struct { uint8_t values[PSLumaCount]; } PSLumaGrid;
static inline void PSReadLuma(PSLumaGrid *out,const uint8_t *p,size_t stride,int w,int h){
    for(int y=0;y<PSLumaHeight;y++){
        const uint8_t *row=p+((2*y+1)*h/(2*PSLumaHeight))*stride;
        for(int x=0;x<PSLumaWidth;x++)
            out->values[y*PSLumaWidth+x]=row[(2*x+1)*w/(2*PSLumaWidth)];
    }
}

// All calls confined to a single serial queue. Output width 0 means no MetalFX.
@interface PSPipeline : NSObject
@property(nonatomic,readonly) BOOL interpolating;
@property(nonatomic,readonly) NSString *warning;
@property(nonatomic,readonly) double lastCost;
@property(nonatomic,readonly) double lastChange;
@property(nonatomic,readonly) BOOL black;
@property(nonatomic,readonly) int width;
@property(nonatomic,readonly) int output;
- (instancetype)initWithRenderer:(PSRenderer *)renderer;
- (void)configureWidth:(int)width output:(int)output interpolate:(BOOL)interpolate;
- (NSArray *)process:(CVPixelBufferRef)source time:(double)time;
- (NSArray *)process:(CVPixelBufferRef)source time:(double)time inserts:(int)inserts;
// The last object is the immediately usable original. Only arrays with
// intermediate frames trigger ready, once all their GPU writes have ended.
- (NSArray *)process:(CVPixelBufferRef)source time:(double)time inserts:(int)inserts luma:(const PSLumaGrid *)luma
              ready:(void (^)(BOOL success,double gpuSeconds))ready;
- (void)reset;
@end
