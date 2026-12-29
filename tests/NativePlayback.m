#import <AppKit/AppKit.h>
#import "PSPlayer.h"
#import "TestStream.h"

// Local test patterns only. The default run stays behind other windows.
// No network, controller, saved preference, screen recording or audio device.
#define CHECK(c) do{ if(!(c)){fprintf(stderr,"FAIL native player line %d: %s\n",__LINE__,#c);exit(1);} }while(0)
enum { Frames=360, Rate=60, ClipFrames=120 };
static BOOL checkPresentation;

static void run(PSPlayer *player, NSArray<NSData *> *pictures, BOOL bursts, dispatch_block_t next){
    PSProfile *p=[PSProfile new];
    p.width=1920;p.hevc=YES;p.output=0;p.targetFPS=60;
    PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:YES fps:Rate];
    decoder.output=[player startStream:p];
    __block BOOL first=NO;
    player.firstFrame=^{first=YES;};
    __weak PSPlayer *owner=player;
    player.report=^(PSReport *report){
        CHECK(first && !report.metalFX && !report.interpolating);
        CHECK(report.inputHeight==1080 && report.outputHeight==1080);
        CHECK(decoder.decoded==Frames && !decoder.failures && decoder.hardware && !decoder.below1080);
        CHECK(report.submitted+report.missed==Frames);
        CHECK(report.submitted >= Frames*(bursts?.73:.85));
        if(bursts)CHECK(decoder.inputGaps.n100>=5);
        printf("PASS native HEVC 1080p60 %s: decoded=%lu submitted=%lu skipped=%lu gaps100=%llu max_submit_gap=%.1fms\n",
            bursts?"bursts":"paced",(unsigned long)decoder.decoded,(unsigned long)report.submitted,
            (unsigned long)report.missed,(unsigned long long)decoder.inputGaps.n100,report.submitGaps.maxUS/1000.);
        decoder.output=nil;[decoder close];
        owner.report=nil;owner.firstFrame=nil;
        next();
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        double start=CACurrentMediaTime()+.08;
        for(int i=0;i<Frames;++i)@autoreleasepool{
            int target=i;
            // Hold 6 pictures once per second, then deliver all six at once.
            if(bursts && i%Rate>=18 && i%Rate<24)target=i-i%Rate+24;
            double wait=start+target/(double)Rate-CACurrentMediaTime();
            if(wait>0)[NSThread sleepForTimeInterval:wait];
            NSData *unit=pictures[i%ClipFrames];
            CHECK([decoder push:unit.bytes length:unit.length receivedAt:CACurrentMediaTime() missing:0]);
        }
        [decoder drain];
        // Allow the final asynchronous render to drain before reading counters.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,450*NSEC_PER_MSEC),dispatch_get_main_queue(),^{[player tick];});
    });
}
#include "VariablePlayback.inc"
#include "VisiblePlayback.inc"
#include "TargetPlayback.inc"
int main(void){@autoreleasepool{
    setbuf(stdout,NULL);
    NSData *data=[NSData dataWithContentsOfFile:@"build/assets/native.h265"];
    CHECK(data.length);
    NSArray<NSData *> *pictures=split(data,YES);
    CHECK(pictures.count==ClipFrames);
    printf("Local synthetic HEVC data rate %.2f Mbps\n",data.length*8e-6*Rate/ClipFrames);
    NSApplication *app=NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    checkPresentation=[NSProcessInfo.processInfo.environment[@"PSFLOW_PRESENT_TEST"] isEqual:@"1"];
    BOOL targets=[NSProcessInfo.processInfo.environment[@"PSFLOW_TARGET_TEST"] isEqual:@"1"];
    CHECK(!targets||checkPresentation);
    NSWindow *window;
    if(checkPresentation){
        // Explicit opt-in only. A completely occluded CAMetalLayer may never get a
        // presentedTime. Keep the 1080p drawable but composite into a small corner.
        NSRect screen=NSScreen.mainScreen.visibleFrame;
        NSRect area=NSMakeRect(NSMaxX(screen)-18,NSMinY(screen)+2,16,9);
        window=[[NSPanel alloc]initWithContentRect:area
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
            backing:NSBackingStoreBuffered defer:NO];
        window.hasShadow=NO;window.alphaValue=.08;window.hidesOnDeactivate=NO;
        window.level=NSFloatingWindowLevel;
        window.collectionBehavior=NSWindowCollectionBehaviorTransient|NSWindowCollectionBehaviorFullScreenAuxiliary;
    }else{
        window=[[NSWindow alloc]initWithContentRect:NSMakeRect(70,110,640,360)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    }
    window.ignoresMouseEvents=YES;
    CAMetalLayer *layer=[CAMetalLayer layer];
    window.contentView.layer=layer;window.contentView.wantsLayer=YES;
    PSPlayer *player=[[PSPlayer alloc]initWithLayer:layer];CHECK(player);
    if(checkPresentation)[window orderFrontRegardless];
    else [window orderBack:nil];
    id activity=[NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:@"Native playback test"];
    dispatch_async(dispatch_get_main_queue(),^{
        if(checkPresentation){
            BOOL held=[NSProcessInfo.processInfo.environment[@"PSFLOW_REPEAT_TEST"] isEqual:@"1"];
            (targets?targetPlayback:(held?heldPictures:variable))(player,pictures,^{
                [NSProcessInfo.processInfo endActivity:activity];[window orderOut:nil];exit(0);
            });
            return;
        }
        run(player,pictures,NO,^{
            run(player,pictures,YES,^{
                variable(player,pictures,^{
                    [NSProcessInfo.processInfo endActivity:activity];[window orderOut:nil];exit(0);
                });
            });
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(targets?85:55)*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        fprintf(stderr,"FAIL native playback timeout\n");exit(1);
    });
    [app run];return 1;
}}
