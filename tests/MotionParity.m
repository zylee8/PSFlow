#import <Foundation/Foundation.h>
#import "PSMotion.h"
#import "PSDemo.h"
#import "PSDecoder.h"
#import "TestStream.h"
#import <QuartzCore/QuartzCore.h>
@interface PSReferenceMotion : NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
- (NSArray *)intermediatesFrom:(CVPixelBufferRef)a to:(CVPixelBufferRef)b count:(int)count;
@end
#define EXPECT(x) do{if(!(x)){fprintf(stderr,"Failed %d\n",__LINE__);exit(2);}}while(0)
static unsigned long long pixelCount,changed,absolute;static int maximum,frames,pairs;
static double slow[512],fast[512];
static int order(const void *a,const void *b){double x=*(double *)a,y=*(double *)b;return(x>y)-(x<y);}
static void compare(CVPixelBufferRef l,CVPixelBufferRef r){
    EXPECT(CVPixelBufferGetPixelFormatType(l)=='420v' && CVPixelBufferGetPixelFormatType(r)=='420v');
    EXPECT(CVPixelBufferGetWidth(l)==CVPixelBufferGetWidth(r) && CVPixelBufferGetHeight(l)==CVPixelBufferGetHeight(r));
    EXPECT(CVPixelBufferLockBaseAddress(l,kCVPixelBufferLock_ReadOnly)==0);
    EXPECT(CVPixelBufferLockBaseAddress(r,kCVPixelBufferLock_ReadOnly)==0);
    for(int plane=0;plane<2;plane++){
        int h=(int)CVPixelBufferGetHeightOfPlane(l,plane),w=(int)CVPixelBufferGetWidth(l);
        const uint8_t *a=CVPixelBufferGetBaseAddressOfPlane(l,plane),*b=CVPixelBufferGetBaseAddressOfPlane(r,plane);
        EXPECT(a&&b);
        for(int j=0;j<h;j++){
            pixelCount+=w;
            if(memcmp(a,b,w))for(int i=0;i<w;i++){
                int d=abs((int)a[i]-b[i]);
                if(d){changed++;absolute+=d;if(d>maximum)maximum=d;}
            }
            a+=CVPixelBufferGetBytesPerRowOfPlane(l,plane);b+=CVPixelBufferGetBytesPerRowOfPlane(r,plane);
        }
    }
    CVPixelBufferUnlockBaseAddress(l,kCVPixelBufferLock_ReadOnly);
    CVPixelBufferUnlockBaseAddress(r,kCVPixelBufferLock_ReadOnly);frames++;
}
static void pair(PSReferenceMotion *ref,PSMotion *new,CVPixelBufferRef a,CVPixelBufferRef b,int n){
    NSArray *v[2];
    for(int i=0;i<2;i++){
        BOOL second=(pairs+i)&1; double t=CACurrentMediaTime();
        v[second]=second?[new intermediatesFrom:a to:b count:n ready:nil]:[ref intermediatesFrom:a to:b count:n];
        (second?fast:slow)[pairs]=1e3*(CACurrentMediaTime()-t);
        EXPECT((int)v[second].count==n);
    }
    for(int j=0;j<n;j++)compare((__bridge CVPixelBufferRef)v[0][j],(__bridge CVPixelBufferRef)v[1][j]);
    pairs++;
}
static void report(int width,const char *type){
    EXPECT(pairs>0 && frames>0 && pixelCount>0);
    qsort(fast,pairs,sizeof(double),order);qsort(slow,pairs,sizeof(double),order);
    printf("%s width=%d samples=%d images=%d bytes=%llu changed=%llu mae=%.9f max=%d old50=%.3f old95=%.3f new50=%.3f new95=%.3f\n",type,width,pairs,frames,pixelCount,changed,1.*absolute/pixelCount,maximum,slow[pairs/2],slow[(int)(pairs*.95)],fast[pairs/2],fast[(int)(pairs*.95)]);
    EXPECT(changed==0);
    pairs=frames=maximum=0;pixelCount=changed=absolute=0;
}
int main(void){@autoreleasepool{
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    PSReferenceMotion *base=[[PSReferenceMotion alloc]initWithDevice:device];
    PSMotion *new=[[PSMotion alloc]initWithDevice:device];EXPECT(base&&new);
    for(NSNumber *w in @[@640,@960,@1280,@1920])@autoreleasepool{
        int width=w.intValue;
        PSDemo *demo=[[PSDemo alloc]initWithWidth:width height:width*9/16];
        for(int i=0;i<30;i++)@autoreleasepool{
            CVPixelBufferRef a=[demo newFrameAtIndex:i*7],b=[demo newFrameAtIndex:i*7+1+i%5];
            pair(base,new,a,b,i%5+1);
            CVPixelBufferRelease(a);CVPixelBufferRelease(b);
        }
        report(width,"demo");
    }
    for(NSNumber *rate in @[@30,@60])@autoreleasepool{
        NSString *src=rate.intValue==60?@"build/assets/native.h265":@"build/assets/hold-30.h265";
        NSArray *clip=split([NSData dataWithContentsOfFile:src],YES);
        EXPECT(clip.count==120);
        PSDecoder *dec=[[PSDecoder alloc]initWithHEVC:YES fps:60];
        __block id prev=nil;
        __block unsigned pos=0;
        dec.output=^(CVPixelBufferRef img,double ts,BOOL reset){
            if(pos++%(60/rate.intValue)==0)@autoreleasepool{
                if(prev)pair(base,new,(__bridge CVPixelBufferRef)prev,img,2);
                prev=(__bridge id)img;
            }
        };
        for(NSData *data in clip)@autoreleasepool{
            EXPECT([dec push:data.bytes length:data.length receivedAt:CACurrentMediaTime() missing:0]);
            [dec drain];
        }
        EXPECT(!dec.failures&&pos==120);[dec close];
        report(1920,rate.intValue==60?"HEVC60":"HEVC30");
    }
}return 0;}
