// PSFlow icon. All geometry is in a top-left-origin 1024 x 1024 design grid.
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#include <math.h>

static CGColorSpaceRef space;
static CGContextRef ctx;

typedef struct {
    CGFloat pos;
    unsigned rgb;
    CGFloat opacity;
} Stop;

static CGColorRef color(unsigned rgb, CGFloat a) {
    CGFloat c[4] = {(rgb >> 16) / 255., ((rgb >> 8) & 255) / 255., (rgb & 255) / 255., a};
    return CGColorCreate(space, c);
}

static CGGradientRef gradient(const Stop *stops, size_t count) {
    CGFloat components[count * 4], locations[count];
    for (size_t i=0; i<count; i++) {
        CGColorRef c = color(stops[i].rgb, stops[i].opacity);
        memcpy(&components[i*4], CGColorGetComponents(c), 4 * sizeof(CGFloat));
        locations[i] = stops[i].pos;
        CGColorRelease(c);
    }
    return CGGradientCreateWithColorComponents(space, components, locations, count);
}

static void wash(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2,
                 const Stop *stops, size_t count) {
    CGGradientRef g = gradient(stops, count);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(x1,y1), CGPointMake(x2,y2),
        kCGGradientDrawsAfterEndLocation | kCGGradientDrawsBeforeStartLocation);
    CGGradientRelease(g);
}

static void pool(CGFloat x, CGFloat y, CGFloat rx, CGFloat ry, unsigned rgb, CGFloat a) {
    Stop stops[] = {{0,rgb,a}, {.48,rgb,a*.43}, {1,rgb,0}};
    CGGradientRef g = gradient(stops, 3);
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx,x,y);
    CGContextScaleCTM(ctx,rx,ry);
    CGContextDrawRadialGradient(ctx, g, CGPointZero, 0., CGPointZero, 1., 0);
    CGContextRestoreGState(ctx);
    CGGradientRelease(g);
}

static void line(CGPathRef shape, CGFloat w, unsigned rgb, CGFloat a) {
    CGColorRef c = color(rgb,a);
    CGContextAddPath(ctx,shape);
    CGContextSetLineWidth(ctx,w);
    CGContextSetStrokeColorWithColor(ctx,c);
    CGContextStrokePath(ctx);
    CGColorRelease(c);
}

static void dropShadow(CGPathRef shape, CGFloat dy, CGFloat blur, unsigned rgb, CGFloat a) {
    CGColorRef c = color(rgb,a);
    CGContextSaveGState(ctx);
    // CoreGraphics shadow offsets in a bitmap context use bottom-up coordinates.
    CGFloat k = CGBitmapContextGetWidth(ctx) / 1024.;
    CGContextSetShadowWithColor(ctx,CGSizeMake(0,-dy*k),blur*k,c);
    CGContextSetFillColorWithColor(ctx,c);
    CGContextAddPath(ctx,shape);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);
    CGColorRelease(c);
}

static CGPathRef tile(CGFloat inset) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGFloat scale = (412.-inset)/412.;
    CGPathMoveToPoint(p,NULL,512.-162.*scale,512.-412.*scale);
    for (int i=0; i<4; i++) {
        CGAffineTransform m = CGAffineTransformMakeTranslation(512,512);
        m = CGAffineTransformRotate(m,i*M_PI_2);
        m = CGAffineTransformScale(m,scale,scale);
        CGPathAddLineToPoint(p,&m,162,-412);
        CGPathAddCurveToPoint(p,&m,274,-412,319,-399,359,-359);
        CGPathAddCurveToPoint(p,&m,399,-319,412,-274,412,-162);
    }
    CGPathCloseSubpath(p);
    return p;
}

static void glass(void) {
    CGPathRef p = tile(0);
    dropShadow(p,14,26,0x00091d,.34);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx,p);
    CGContextClip(ctx);
    wash(380,100,610,925,(Stop[]){
        {0,0x263d57,1}, {.25,0x112139,1}, {.60,0x091227,1}, {1,0x070b17,1}
    },4);
    pool(260,230,575,492,0x2088b4,.24);
    pool(779,661,442,631,0x3945c4,.23);
    pool(535,900,385,150,0x374c93,.14);
    // A shallow reflection on the upper edge.
    wash(0,99,0,195,(Stop[]){{0,0xbdedff,.16},{.18,0xbdefff,.045},{1,0xc2e9ff,0}},3);
    line(p,14,0x050911,.44);
    line(p,6,0xc1e8ff,.35);
    CGPathRef inner = tile(7);
    CGContextAddPath(ctx,inner);
    CGContextSetLineWidth(ctx,3);
    CGContextReplacePathWithStrokedPath(ctx);
    CGContextClip(ctx);
    wash(0,103,0,917,(Stop[]){
        {0,0xe3faff,.71},{.28,0x87d0fa,.10},{.7,0x6171d5,.07},{1,0x7193db,.32}
    },4);
    CGPathRelease(inner);
    CGContextRestoreGState(ctx);
    CGPathRelease(p);
}

// A swept-back ribbon, with a curved fold on the leading edge.
static CGPathRef ribbon(void) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p,NULL,271,318);
    CGPathAddLineToPoint(p,NULL,389,318);
    CGPathAddCurveToPoint(p,NULL,409,318,419,322,432,335);
    CGPathAddLineToPoint(p,NULL,577,481);
    CGPathAddCurveToPoint(p,NULL,593,497,591,515,574,528);
    CGPathAddLineToPoint(p,NULL,353,695);
    CGPathAddCurveToPoint(p,NULL,340,705,329,709,312,709);
    CGPathAddLineToPoint(p,NULL,187,709);
    CGPathAddCurveToPoint(p,NULL,175,709,172,699,182,691);
    CGPathAddLineToPoint(p,NULL,422,510);
    CGPathAddCurveToPoint(p,NULL,429,504,429,499,423,493);
    CGPathAddLineToPoint(p,NULL,263,337);
    CGPathAddCurveToPoint(p,NULL,254,328,258,318,271,318);
    CGPathCloseSubpath(p);
    return p;
}

static void arrow(BOOL first) {
    CGPathRef p = ribbon();
    dropShadow(p,13,23,0x020614,.54);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx,p);
    CGContextClip(ctx);
    if (first) {
        wash(233,720,335,451,(Stop[]){
            {0,0x1091d9,1}, {.36,0x1bc9f6,1}, {.76,0x51e9ff,1}, {1,0xc3fcff,1}
        },4);
    } else {
        wash(185,633,564,521,(Stop[]){
            {0,0x6551ee,1},{.46,0x8778fc,1},{1,0xc7baff,1}
        },3);
    }
    line(p,6,0xeeffff,.17);
    CGMutablePathRef blade = CGPathCreateMutable();
    CGPathMoveToPoint(blade,NULL,200,252);
    CGPathAddLineToPoint(blade,NULL,612,252);
    CGPathAddLineToPoint(blade,NULL,612,504);
    CGPathAddLineToPoint(blade,NULL,583,519);
    CGPathAddCurveToPoint(blade,NULL,579,499,559,495,528,496);
    CGPathAddLineToPoint(blade,NULL,464,496);
    CGPathAddCurveToPoint(blade,NULL,443,496,436,499,421,511);
    CGPathAddLineToPoint(blade,NULL,200,511);
    CGPathCloseSubpath(blade);
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx,blade);
    CGContextClip(ctx);
    if (first) {
        wash(303,310,504,529,(Stop[]){
            {0,0xd8feff,1},{.35,0x8bf5ff,1},{.79,0x2bd7f3,1},{1,0x12b6da,1}
        },4);
    } else {
        wash(305,302,480,542,(Stop[]){
            {0,0xb2dcff,1},{.28,0x8cbfff,1},{.65,0x6a91ff,1},{1,0x5457dc,1}
        },4);
    }
    line(p,6,0xffffff,.27);
    CGContextRestoreGState(ctx);
    CGPathRelease(blade);
    CGContextRestoreGState(ctx);
    CGPathRelease(p);
}

static CGImageRef render(size_t n) {
    size_t pixels = n < 512 ? n * 4 : n * 2;
    const CGBitmapInfo info = kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big;
    ctx = CGBitmapContextCreate(NULL,pixels,pixels,8,0,space,info);
    CGContextTranslateCTM(ctx,0,pixels);
    CGContextScaleCTM(ctx,pixels/1024.,-(CGFloat)pixels/1024.);
    glass();
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx,235,0);
    arrow(NO);
    CGContextRestoreGState(ctx);
    arrow(YES);
    CGImageRef large = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    ctx = CGBitmapContextCreate(NULL,n,n,8,0,space,info);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationHigh);
    CGContextDrawImage(ctx,CGRectMake(0,0,n,n),large);
    CGImageRelease(large);
    CGImageRef result = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return result;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        int sizes[] = {16,32,128,256,512};
        for (int i=0; i<5; i++) for (int d=1; d<=2; d++) {
            int n=sizes[i];
            NSString *name = [NSString stringWithFormat:@"icon_%dx%d%@.png",n,n,d==2 ? @"@2x" : @""];
            NSURL *file = [[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] URLByAppendingPathComponent:name];
            CGImageRef img = render(n*d);
            CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)file,CFSTR("public.png"),1,NULL);
            if (!dest) return 3;
            CGImageDestinationAddImage(dest,img,NULL);
            BOOL success = CGImageDestinationFinalize(dest);
            CFRelease(dest);
            CGImageRelease(img);
            if (!success) return 4;
        }
        CGColorSpaceRelease(space);
    }
    return 0;
}
