#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import "PSDecoder.h"
#import "PSPipeline.h"
#include <stdatomic.h>
#define PASS(x) do{if(!(x)){fprintf(stderr,"check failed at %d: %s\n",__LINE__,#x);exit(1);}}while(0)

#include "TestStream.h"

int main(int argc,const char *argv[]) {
    @autoreleasepool{
        PSDecoder *bad=[[PSDecoder alloc]initWithHEVC:YES fps:60];
        __block unsigned errors=0;
        bad.onFailure=^(OSStatus code){PASS(code!=0);errors++;};
        const uint8_t broken[]={0,0,1,0x80};
        for(unsigned i=0;i<32;i++)
            PASS(![bad push:broken length:sizeof(broken) receivedAt:CACurrentMediaTime() missing:0]);
        PASS(errors==32 && bad.failures==32 && !bad.decoded);
        [bad close];
        puts("PASS every invalid access unit reaches recovery independently of UI throttling");
        for(int h=0;h<=1;h++)@autoreleasepool{
            NSData *all=[NSData dataWithContentsOfFile:h?@"build/assets/test.h265":@"build/assets/test.h264"];
            PASS(all.length>0);
            NSArray *units=split(all,h);
            PASS(units.count==36);
            PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:!h fps:30];
            __block NSMutableArray *sample=[NSMutableArray array]; __block int resets=0;
            decoder.onFailure=^(OSStatus e){NSLog(@"Decode failure %d",e);};
            decoder.output=^(CVPixelBufferRef b,double t,BOOL reset){
                @synchronized(sample){
                    if(reset)resets++;
                    if(!sample.count)printf("Decoder frame %zu × %zu\n",CVPixelBufferGetWidth(b),CVPixelBufferGetHeight(b));
                    PASS(CVPixelBufferGetWidth(b)==1920 && CVPixelBufferGetHeight(b)==1080);
                    PASS(CVPixelBufferGetIOSurface(b)!=NULL);
                    if(sample.count<6)[sample addObject:(__bridge id)b];
                }
            };
            int i=0;
            for(NSData *unit in units) {
                // Exercise the header-only callback and the first IDR separately.
                const uint8_t *b=unit.bytes;size_t off=0;
                if(i==0) {
                    for(size_t j=0;j+4<unit.length;j++) {
                        if(b[j]||b[j+1]||b[j+2]!=1)continue;
                        int t=h?(b[j+3]>>1)&63:b[j+3]&31;
                        if((h && t<=31)||(!h && t==5)){off=j;break;}
                    }
                    PASS(off>0);
                    PASS([decoder push:b length:off receivedAt:CACurrentMediaTime() missing:0]);
                }
                PASS([decoder push:b+off length:unit.length-off receivedAt:CACurrentMediaTime() missing:i==10?1:0]);
                i++;
            }
            [decoder drain];
            printf("H.26%d %lu frames -> %lu, errors=%lu resets=%d hardware=%s\n",4+h,units.count,decoder.decoded,decoder.failures,resets,decoder.hardware?"YES":"NO");
            PASS(decoder.hardware && decoder.hevc==h && decoder.decoded==36 && decoder.failures==0 && resets>=2);
            PSRenderer *r=[[PSRenderer alloc]initWithLayer:nil];PSPipeline *pipe=[[PSPipeline alloc]initWithRenderer:r];
            [pipe configureWidth:1920 output:2560 interpolate:YES];PASS(pipe.interpolating);
            int n=0,j=0;
            for(id src in sample)@autoreleasepool{
                NSArray *pair=[pipe process:(__bridge CVPixelBufferRef)src time:(++j)/30.];
                for(id f in pair){
                    NSData *img=[r snapshot:(__bridge CVPixelBufferRef)f];PASS(img.length==2560*1440*4 && r.lastUsedFX);n++;
                }
            }
            PASS(n==11);
            printf("PASS integrated VT decode → Metal interpolation → %d x MetalFX 1440p\n",n);
            [decoder close]; decoder.output=nil;

            // The receiver may reuse its buffer immediately after acceptance.
            // Exercise mutable, destroyed input and a damaged packet *between*
            // valid access units. The first good picture after it must reset.
            PSDecoder *reuse=[[PSDecoder alloc]initWithHEVC:h fps:30];
            __block int resetAt=-1;
            reuse.output=^(CVPixelBufferRef b,double t,BOOL reset){
                if(reset)resetAt=(int)t;
            };
            int index=0;
            for(NSData *u in units)@autoreleasepool{
                if(index==9){
                    [reuse drain];
                    PASS(reuse.decoded==9 && resetAt==1);
                    PASS(![reuse push:broken length:sizeof(broken) receivedAt:9.5 missing:0]);
                }
                NSMutableData *mutable=[u mutableCopy];
                PASS([reuse push:mutable.bytes length:mutable.length receivedAt:++index missing:0]);
                memset(mutable.mutableBytes,0xa5,mutable.length);
            }
            [reuse drain];
            PASS(reuse.decoded==36 && reuse.failures==1 && resetAt==10);
            [reuse close];reuse.output=nil;
            printf("PASS H.26%d receiver buffer ownership, bad packet rejection and next-frame reset\n",4+h);

            // Decode two size changes without tearing down the application.
            // The synthetic main clip has 36 pictures and the 720p clip has 60.
            PSDecoder *native=[[PSDecoder alloc]initWithHEVC:h fps:60];
            NSData *small=[NSData dataWithContentsOfFile:h?@"build/assets/small.h265":@"build/assets/small.h264"];
            PASS(small.length);
            NSArray *tiny=split(small,h);
            PASS(tiny.count==60);
            __block int transitions=0;
            for(NSArray *chunk in @[units,tiny,units]){
                NSUInteger width=chunk==tiny?1280:1920;
                native.output=^(CVPixelBufferRef b,double time,BOOL reset){
                    PASS(CVPixelBufferGetWidth(b)==width && CVPixelBufferGetHeight(b)==width*9/16);
                    if(reset)transitions++;
                };
                for(NSData *u in chunk) PASS([native push:u.bytes length:u.length receivedAt:CACurrentMediaTime() missing:0]);
                [native drain];PASS(native.hardware);
            }
            PASS(transitions==3 && native.decoded==132 && native.failures==0 && native.below1080==60);
            PASS(native.inputGaps.maxUS>0 && native.decodeGaps.maxUS>0);
            printf("PASS H.26%d adaptive size 1080p → 720p60 → 1080p, 132/132 frames, 3 format resets\n",4+h);
            [native close];native.output=nil;

        }
    }
    return 0;
}
