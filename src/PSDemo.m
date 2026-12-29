// "The Last Lookout" — original procedural scenery. Each layer is drawn
// just once. A test frame is a deterministic horizontal offset per layer.
#import "PSDemo.h"
#import <Accelerate/Accelerate.h>
#import <CoreGraphics/CoreGraphics.h>

typedef CGContextRef Canvas;
typedef uint32_t RGB;
static CGFloat red(RGB c){return (c >> 16) / 255.;}
static CGFloat green(RGB c){return ((c >> 8) & 255) / 255.;}
static CGFloat blue(RGB c){return (c & 255) / 255.;}
static void color(Canvas c, RGB v, CGFloat a){
    CGContextSetRGBFillColor(c,red(v),green(v),blue(v),a);
}
static void box(Canvas c, double x,double y,double w,double h){
    CGContextFillRect(c,CGRectMake(x,y,w,h));
}
static void oval(Canvas c,double x,double y,double rx,double ry){
    CGContextFillEllipseInRect(c,CGRectMake(x-rx,y-ry,2*rx,2*ry));
}
static void line(Canvas c,RGB v,double w,double x,double y,double x1,double y1){
    CGContextSetRGBStrokeColor(c,red(v),green(v),blue(v),1);
    CGContextSetLineWidth(c,w);
    CGContextMoveToPoint(c,x,y);
    CGContextAddLineToPoint(c,x1,y1);
    CGContextStrokePath(c);
}
static void poly(Canvas c, const CGPoint *p, size_t n){
    CGContextAddLines(c,p,n);
    CGContextClosePath(c);
    CGContextFillPath(c);
}
#define SHAPE(...) poly(c,(CGPoint[]){__VA_ARGS__},sizeof((CGPoint[]){__VA_ARGS__})/sizeof(CGPoint))
static CGGradientRef gradient(RGB a,RGB b,double a0,double a1){
    const CGFloat stops[]={red(a),green(a),blue(a),a0,red(b),green(b),blue(b),a1};
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGGradientRef g=CGGradientCreateWithColorComponents(space,stops,NULL,2);
    CGColorSpaceRelease(space);
    return g;
}
static void fade(Canvas c, double top, double bottom,RGB a,RGB b){
    CGGradientRef g=gradient(a,b,1,1);
    CGContextDrawLinearGradient(c,g,CGPointMake(0,top),CGPointMake(0,bottom),0);
    CGGradientRelease(g);
}
static void halo(Canvas c,double x,double y,double r,RGB v,double a){
    CGGradientRef g=gradient(v,v,a,0);
    CGPoint p=CGPointMake(x,y);
    CGContextDrawRadialGradient(c,g,p,0,p,r,0);
    CGGradientRelease(g);
}
static double noise(uint32_t *seed){
    *seed=*seed*1664525u+1013904223u;
    return (double)(*seed>>8)/16777216.;
}
static void sky(Canvas c){
    uint32_t seed=9421;
    fade(c,0,155,0x383568,0xab5676);
    fade(c,155,290,0xab5676,0xf48a65);
    fade(c,290,511,0xf48a65,0xffce80);
    color(c,0xffce80,1);box(c,0,511,1280,209);
    for(int i=0;i<110;i++){
        double x=noise(&seed)*1280, y=noise(&seed)*147;
        color(c,0xfff0bb,(1-y/160)*(.2+noise(&seed)*.65));
        double r=.36+noise(&seed)*.82;
        oval(c,x,y,r,r);
    }
    halo(c,858,272,510,0xff9954,.54);
    halo(c,858,272,233,0xffcc72,.77);
    halo(c,858,272,119,0xffeb9f,1);
    color(c,0xfff7c0,1);
    oval(c,858,272,90,90);
    for(int i=0;i<28;i++){
        double x=noise(&seed)*1350-40,y=40+noise(&seed)*324;
        if(hypot(x-858,y-272)<135) continue;
        double width=48+noise(&seed)*245, h=2+noise(&seed)*16;
        CGContextSaveGState(c);
        CGContextSetAlpha(c,.38);
        CGContextBeginTransparencyLayerWithRect(c,CGRectMake(x-width*.8,y-42,width*1.6,54),NULL);
        color(c,y<160?0xe59390:0xffb16c,1);
        oval(c,x,y-1,width*.54,1.8);
        for(int j=0;j<20;j++){
            double t=noise(&seed)-.5;
            double r=h*pow(1.-fabs(t)*1.96,1.4)*(.22+noise(&seed)*.95);
            oval(c,x+t*width,y-r*.54,width*(.05+noise(&seed)*.19),r);
        }
        color(c,0xffdd99,.52);
        oval(c,x-width*.08,y+.9,width*.42,.94);
        oval(c,x+width*.18,y+5,width*.21,.77);
        CGContextEndTransparencyLayer(c);
        CGContextRestoreGState(c);
    }
    color(c,0xffb76c,.82);
    oval(c,758,300,87,2); oval(c,947,328,112,3); oval(c,954,337,71,1.4);
}

// A periodic profile keeps the scenery continuous across the wrap point.
static double ridge(double x, int n){
    double t=x*(2*M_PI/1280);
    switch(n){
        case 0: return 347-65*cos(t-1.04)-18*cos(5*t)-12*sin(11*t)
                         +7*sin(27*t)+3*sin(79*t)+1.6*sin(191*t);
        case 1: return 418-53*cos(t-.37)+34*sin(3*t)-19*cos(7*t)
                         +5*cos(29*t)+2*sin(75*t)+sin(209*t);
        case 2: return 504-51*cos(t-2)+25*sin(3*t)+5*sin(13*t);
        case 3: return 565-61*cos(t-1.66)-24*cos(2*t-3.6)+6*sin(7*t);
        default:return 660-13*sin(t*3)-5*cos(t*11);
    }
}
static void pine(Canvas c, double x,double y,double h,uint32_t *seed){
    double w=h*(.083+.105*noise(seed));
    double tx=x+(noise(seed)-.5)*h*.046,ty=y-h;
    SHAPE({tx,ty},{x+h*.013,y+5},{x-h*.013,y+5});
    for(int side=-1;side<=1;side+=2){
        double t=.047;
        CGContextMoveToPoint(c,tx,ty);
        while(t<.87) {
            double cx=tx+(x-tx)*t, cy=ty+h*t;
            double r=side*w*(.68+noise(seed)*.43)*pow(t,.84);
            CGContextAddLineToPoint(c,cx+r*.56,cy+h*.04);
            CGContextAddLineToPoint(c,cx+r*.47,cy+.032*h);
            CGContextAddLineToPoint(c,cx+r,cy+h*(.054+noise(seed)*.036));
            CGContextAddLineToPoint(c,cx+r*.68,cy+h*.067);
            CGContextAddLineToPoint(c,cx+r*.76,cy+h*.08);
            CGContextAddLineToPoint(c,cx+r*.23,cy+h*.045);
            t+=.027+noise(seed)*.066;
        }
        CGContextAddLineToPoint(c,x,y-h*.14);
        CGContextClosePath(c);
        CGContextFillPath(c);
    }
}
static void mountains(Canvas c,int n,RGB a,RGB b){
    CGContextSaveGState(c);
    CGContextMoveToPoint(c,0,720);
    for(int i=0;i<=1280;i++)CGContextAddLineToPoint(c,i,ridge(i,n));
    CGContextAddLineToPoint(c,1280,720);CGContextClosePath(c);
    CGContextClip(c);
    fade(c,170,710,a,b);
    CGContextRestoreGState(c);
}
static void woods(Canvas c,int n,RGB ink,double step,double size){
    uint32_t seed=n*2962+183;
    color(c,ink,1);
    for(double x=0;x<1280;x+=step*(.45+noise(&seed))){
        double h=size*(.35+.82*noise(&seed));
        if(n==3 && fabs(x-335)<100) h*=.31;
        double y=ridge(x,n)+h*.15;
        uint32_t clone=seed;
        pine(c,x,y,h,&seed);
        if(x<h*.25)pine(c,x+1280,y,h,&clone);
        if(x>1280-h*.25)pine(c,x-1280,y,h,&clone);
    }
    CGContextMoveToPoint(c,0,720);
    for(int i=0;i<=1280;i++)CGContextAddLineToPoint(c,i,ridge(i,n));
    CGContextAddLineToPoint(c,1280,720); CGContextClosePath(c); CGContextFillPath(c);
}
static void lookout(Canvas c){
    // Cross-braced fire lookout with an old antenna and sunlit glass.
    CGContextSaveGState(c);
    CGContextSetRGBStrokeColor(c,.12,.105,.16,.72);
    CGContextSetLineWidth(c,.98);
    for(int i=0;i<2;i++){
        int d=i*9;
        CGContextMoveToPoint(c,375,294+d);
        CGContextAddQuadCurveToPoint(c,555,432+d*4,682,410+d);
        CGContextAddQuadCurveToPoint(c,890,558+d*2,1016,507+d);
        CGContextStrokePath(c);
    }
    color(c,0x302542,1);
    box(c,680,403,5,183); box(c,671,410,23,3); box(c,671,419,23,3);
    box(c,1014,500,5,158);box(c,1006,506,21,3);box(c,1006,515,21,3);
    CGContextTranslateCTM(c,335,303);
    RGB ink=0x302542;
    for(int i=-1;i<=1;i+=2){
        line(c,ink,6,i*33,0,i*52,205);
        line(c,ink,2,i*18,0,i*28,201);
        for(int n=0;n<3;n++){
            double x=33+n*6;
            line(c,ink,3,i*x,n*60,-i*(x+6),60+n*60);
            line(c,ink,3,-x,n*60,x,n*60);
        }
    }
    for(int n=0;n<30;n++)line(c,ink,1.75,-23,n*6,-9,n*6);
    line(c,ink,2.5,-23,0,-23,183); line(c,ink,2.5,-9,0,-9,183);
    color(c,ink,1); box(c,-66,-4,132,7);box(c,-42,-51,84,47);
    line(c,ink,2,-65,-19,65,-19);
    for(int i=-64;i<=64;i+=8)box(c,i,-19,1.65,17);
    SHAPE({-57,-49},{-46,-53},{0,-70},{53,-51},{57,-49});
    line(c,ink,2.6,-19,-61,-19,-115);
    line(c,ink,1.5,-28,-107,-9,-107); line(c,ink,1.5,-28,-101,-9,-101);
    line(c,ink,1,-19,-102,-42,-53);
    line(c,ink,1,-19,-97,7,-60);
    box(c,25,-74,7,20);box(c,23,-75,11,3);
    for(int i=0;i<7;i++){
        color(c,i<4?0xf99551:0xffde88,1);
        box(c,-38+i*11,-44,8,20);
    }
    halo(c,28,-37,42,0xffaf54,.31);
    halo(c,-19,-116,14,0xff6945,.58);
    color(c,0xffef9c,1); oval(c,-19,-116,2.2,2.2);
    CGContextRestoreGState(c);
}
static void foreground(Canvas c){
    uint32_t seed=53896;
    RGB ink=0x14162b;
    const double x[]={59,122,1091,1181,1219};
    const double h[]={322,191,236,405,217};
    color(c,ink,1);
    for(int j=0;j<5;j++){
        uint32_t clone=seed;
        pine(c,x[j],671,h[j],&seed);
        if(x[j]>640)pine(c,x[j]-1280,671,h[j],&clone);
        else pine(c,x[j]+1280,671,h[j],&clone);
    }
    woods(c,4,ink,9,53);
    color(c,0x0d1020,1);box(c,0,679,1280,41);
    for(int i=0;i<10;i++){
        double s=i*128+28;
        color(c,0x1c192a,1); box(c,s,615,9,66);
        color(c,0xff9756,1); box(c,s,615,9,5);
        color(c,0xffda85,1); box(c,s,615,9,1);
        color(c,0x282136,1); box(c,s+8,626,2,54);
    }
    color(c,0x241b32,1);box(c,0,633,1280,9);
    color(c,0xa04d50,1);box(c,0,633,1280,1.4);
    for(int i=0;i<88;i++){
        double xx=noise(&seed)*1280,yy=noise(&seed)*33+684;
        color(c,0x464057,.58);oval(c,xx,yy,noise(&seed)*13,noise(&seed)*.92);
    }
}
static void drawPlane(Canvas c,int n){
    switch(n) {
        case 0: sky(c); break;
        case 1:
            mountains(c,0,0xc36164,0xffae70);
            mountains(c,1,0x673862,0xef8063);
            for(int i=0;i<11;i++){
                double x=568+i*19, y=183-28*sin(i*.57)+sin(i*67)*19;
                double s=4+3*sin(i*2.5);
                color(c,0x51304c,.88);
                SHAPE({x-s,y-s*.36},{x-s*.38,y-s*.34},{x,y},{x+s*.36,y-s*.61},
                      {x+s,y-s*.74},{x,y+s*.32});
            }
            break;
        case 2: woods(c,2,0x703854,4,42); break;
        case 3: lookout(c); woods(c,3,0x302542,12,110); break;
        case 4: foreground(c); break;
    }
}

@implementation PSDemo {
    CVPixelBufferPoolRef _pool;
    int _w,_h;
    uint32_t *_planes[5], *_rgba;
    vImage_ARGBToYpCbCr _format;
}
- (instancetype)initWithWidth:(int)w height:(int)h {
    if(!(self=[super init]) || w<2 || h<2 || (w|h)&1 || w>8192 || h>4320)return nil;
    _w=w; _h=h;
    NSDictionary *attr=@{
        (id)kCVPixelBufferWidthKey:@(w), (id)kCVPixelBufferHeightKey:@(h),
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        (id)kCVPixelBufferMetalCompatibilityKey:@YES, (id)kCVPixelBufferIOSurfacePropertiesKey:@{},
        (id)kCVPixelBufferExtendedPixelsBottomKey:@((16-h%16)%16)
    };
    if(CVPixelBufferPoolCreate(NULL,NULL,(__bridge CFDictionaryRef)attr,&_pool))return nil;
    const vImage_YpCbCrPixelRange range={16,128,235,240,235,16,240,16};
    if(vImageConvert_ARGBToYpCbCr_GenerateConversion(kvImage_ARGBToYpCbCrMatrix_ITU_R_709_2,
        &range,&_format,kvImageARGB8888,kvImage420Yp8_CbCr8,kvImageNoFlags))return nil;
    _rgba=malloc((size_t)w*h*4);
    if(!_rgba)return nil;
    for(int i=0;i<5;i++){
        _planes[i]=calloc((size_t)w*h,4);
        if(!_planes[i])return nil;
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        Canvas c=CGBitmapContextCreate(_planes[i],w,h,8,w*4,space,
                          kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);
        if(!c)return nil;
        CGContextTranslateCTM(c,0,h);
        CGContextScaleCTM(c,w/1280.,-h/720.);
        drawPlane(c,i);
        CGContextRelease(c);
    }
    return self;
}
- (void)dealloc {
    for(int i=0;i<5;i++)free(_planes[i]);
    free(_rgba);
    if(_pool)CVPixelBufferPoolRelease(_pool);
}
- (CVPixelBufferRef)newFrameAtIndex:(int64_t)index {
    CVPixelBufferRef pb=NULL;
    if(CVPixelBufferPoolCreatePixelBuffer(NULL,_pool,&pb))return NULL;
    size_t w=_w,h=_h;
    memcpy(_rgba,_planes[0],w*h*4);
    // Vertical bounds in design units allow us to skip empty rows and
    // regions permanently occluded by another layer in front.
    const int top[]={0,119,346,165,212}, bottom[]={0,600,676,687,720};
    const double speed[]={0,1,2.5,5,12};
    for(int n=1;n<5;n++){
        int stride=MAX(1,(int)lround(speed[n]*w/1280.));
        int off=(int)(index%_w)*stride;
        off=(off%_w+_w)%_w;
        size_t y=h*top[n]/720;
        size_t rows=(h*bottom[n]+719)/720-y;
        for(int k=0;k<2;k++){
            size_t count=k ? (size_t)off : (w-off);
            if(count==0)continue;
            vImage_Buffer src={_planes[n]+y*w+(k?0:off),rows,count,4*w};
            vImage_Buffer dst={_rgba+y*w+(k?w-off:0),rows,count,4*w};
            if(vImagePremultipliedAlphaBlend_RGBA8888(&src,&dst,&dst,kvImageNoFlags)){
                CVPixelBufferRelease(pb);return NULL;
            }
        }
    }
    if(CVPixelBufferLockBaseAddress(pb,0)){CVPixelBufferRelease(pb);return NULL;}
    vImage_Buffer rgba={_rgba,h,w,4*w};
    vImage_Buffer luma={CVPixelBufferGetBaseAddressOfPlane(pb,0),h,w,CVPixelBufferGetBytesPerRowOfPlane(pb,0)};
    vImage_Buffer chroma={CVPixelBufferGetBaseAddressOfPlane(pb,1),h/2,w/2,CVPixelBufferGetBytesPerRowOfPlane(pb,1)};
    const uint8_t permute[]={3,0,1,2};
    vImage_Error err=vImageConvert_ARGB8888To420Yp8_CbCr8(&rgba,&luma,&chroma,&_format,permute,kvImageNoFlags);
    if(h%16)CVPixelBufferFillExtendedPixels(pb);
    CVPixelBufferUnlockBaseAddress(pb,0);
    if(err){CVPixelBufferRelease(pb);return NULL;}
    CVBufferSetAttachment(pb,kCVImageBufferYCbCrMatrixKey,kCVImageBufferYCbCrMatrix_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pb,kCVImageBufferColorPrimariesKey,kCVImageBufferColorPrimaries_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pb,kCVImageBufferTransferFunctionKey,kCVImageBufferTransferFunction_ITU_R_709_2,kCVAttachmentMode_ShouldPropagate);
    return pb;
}
@end
