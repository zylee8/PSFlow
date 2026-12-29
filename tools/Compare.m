// Export the actual paired drawable path, at full 1080p per panel.
#import <AppKit/AppKit.h>
#import <Accelerate/Accelerate.h>
#import "PSDemo.h"
#import "PSPipeline.h"

enum { W=3840, H=1440, HEADER=180, FOOTER=180, START=183 };
static void fail(NSString *reason) {
    NSLog(@"Comparison unavailable: %@",reason);
    exit(1);
}
static NSColor *ink(int n) {
    return [NSColor colorWithSRGBRed:((n>>16)&255)/255. green:((n>>8)&255)/255. blue:(n&255)/255. alpha:1];
}
static void label(NSString *s,CGFloat x, CGFloat y, CGFloat size, NSFontWeight weight, int rgb, int alignment) {
    NSDictionary *a=@{NSFontAttributeName:[NSFont systemFontOfSize:size weight:weight], NSForegroundColorAttributeName:ink(rgb)};
    NSSize sz=[s sizeWithAttributes:a];
    [s drawAtPoint:NSMakePoint(round(x-sz.width*alignment/2.),round(H-y-sz.height/2.)) withAttributes:a];
}
static NSData *overlay(BOOL replay) {
    NSMutableData *buf=[NSMutableData dataWithLength:W*H*4];
    CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c=CGBitmapContextCreate(buf.mutableBytes,W,H,8,W*4,cs,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(cs);
    CGContextSetRGBFillColor(c,.045,.066,.095,1);
    CGContextFillRect(c,CGRectMake(0,0,W,H));
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:c flipped:NO]];
    for(int k=0;k<2;k++){
        CGFloat base=k*W/2+90;
        int accent=k?0x76e4d0:0xd0d8e5;
        [ink(accent) setFill];
        NSRectFill(NSMakeRect(base,H-126,7,72));
        label(k?@"B   自动插帧":@"A   未插帧",base+40,90,55,NSFontWeightSemibold,accent,0);
        label(k?@"每两张原帧间补一张":@"只显示原帧",(k+1)*W/2-90,90,39,NSFontWeightMedium,0xabb7ca,2);
    }
    label(@"PSFlow",90,H-90,51,NSFontWeightBold,0xffffff,0);
    label(@"离线演示",310,H-90,42,NSFontWeightMedium,0xbac9e1,0);
    label(@"同一段 1080p 画面   ·   30 fps 输入   ·   超分关闭",W*.5,H-90,40,NSFontWeightMedium,0xbac9e1,1);
    label(replay?@"0.25×   慢速回放":@"1×   原速播放",W-90,H-90,47,NSFontWeightSemibold,0x76e4d0,2);
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(c);
    return buf;
}
static void composite(NSData *pair,NSData *hud,int repeats){
    static uint8_t pixels[W*H*4],nv12[W*H*3/2];
    static vImage_ARGBToYpCbCr format;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        const vImage_YpCbCrPixelRange r={16,128,235,240,235,16,240,16};
        if(vImageConvert_ARGBToYpCbCr_GenerateConversion(kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2,
                &r,&format,kvImageARGB8888,kvImage420Yp8_CbCr8,kvImageNoFlags))fail(@"BT.709");
    });
    if(pair.length!=W*(H-HEADER-FOOTER)*4)fail(@"Invalid pair");
    memcpy(pixels,hud.bytes,HEADER*W*4);
    memcpy(pixels+HEADER*W*4,pair.bytes,pair.length);
    memcpy(pixels+(H-FOOTER)*W*4,(const uint8_t *)hud.bytes+(H-FOOTER)*W*4,FOOTER*W*4);
    vImage_Buffer rgba={pixels,H,W,W*4},y={nv12,H,W,W},uv={nv12+W*H,H/2,W/2,W};
    uint8_t map[]={3,2,1,0};
    if(vImageConvert_ARGB8888To420Yp8_CbCr8(&rgba,&y,&uv,&format,map,kvImageNoFlags))fail(@"NV12");
    for(int i=0;i<repeats;i++)if(fwrite(nv12,1,sizeof(nv12),stdout)!=sizeof(nv12))fail(@"ffmpeg pipe");
}
int main(void) {
    @autoreleasepool {
        PSDemo *demo=[[PSDemo alloc] initWithWidth:1920 height:1080];
        PSRenderer *renderer=[[PSRenderer alloc] initWithLayer:nil];
        PSPipeline *pipeline=[[PSPipeline alloc] initWithRenderer:renderer];
        [pipeline configureWidth:1920 output:0 interpolate:YES];
        [renderer setComparisonEnabled:YES];
        if(!pipeline.interpolating)fail(pipeline.warning ?: @"Motion unavailable");
        for(int replay=0;replay<2;replay++)@autoreleasepool {
            // Play five seconds normally, then replay the first second at 1/4 speed.
            int pairs=replay?30:150, repeats=replay?4:1;
            NSData *hud=overlay(replay);
            [pipeline reset];

            for(int n=0;n<=pairs;n++)@autoreleasepool{
                CVPixelBufferRef source=[demo newFrameAtIndex:START+n];
                if(!source)fail(@"Demo input");
                NSArray *frames=[pipeline process:source time:n/30.];
                if(frames.count!=(n?2:1)) fail(pipeline.warning ?: @"Missing interpolated frame");
                if(n)composite([renderer snapshot:(__bridge CVPixelBufferRef)frames[0] original:NO],hud,repeats);
                if(n<pairs)composite([renderer snapshot:(__bridge CVPixelBufferRef)frames.lastObject],hud,repeats);
                if(renderer.lastUsedFX)fail(@"Unexpected scaling");
                CVPixelBufferRelease(source);
            }
        }
        return fflush(stdout)?1:0;
    }
}
