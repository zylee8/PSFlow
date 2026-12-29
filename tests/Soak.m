// Real-time 1080p60 playback. No synthetic GPU delays, screen capture,
// speakers, gamepad polling or network access. Use a visible Mac desktop.
#import <AppKit/AppKit.h>
#import <mach/mach.h>
#import "PSRecentPlayback.h"
#import "TestStream.h"
#define CHECK(c) do{if(!(c)){fprintf(stderr,"Soak failure %d: %s\n",__LINE__,#c);exit(1);}}while(0)
static double memoryMiB(void){
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t size=TASK_VM_INFO_COUNT;
    CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&size)==KERN_SUCCESS);
    return vm.phys_footprint/1048576.;
}
static void until(double time){
    double delay=time-CACurrentMediaTime();
    if(delay>0)[NSThread sleepForTimeInterval:delay];
}
int main(int argc,char **argv){@autoreleasepool{
    int duration=argc==2?atoi(argv[1]):120;
    BOOL hideOnce=[NSProcessInfo.processInfo.environment[@"PSFLOW_OCCLUSION_TEST"] isEqual:@"1"];
    CHECK(duration>=90 && duration<=3600 && duration%30==0);
    setbuf(stdout,NULL);
    NSArray<NSData *> *held=split([NSData dataWithContentsOfFile:@"build/assets/hold-30.h265"],YES);
    NSArray<NSData *> *native=split([NSData dataWithContentsOfFile:@"build/assets/native.h265"],YES);
    CHECK(held.count==120 && native.count==120);
    NSApplication *app=NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSRect screen=NSScreen.mainScreen.visibleFrame;
    BOOL follow=[NSProcessInfo.processInfo.environment[@"PSFLOW_FOLLOW_SPACES"] isEqual:@"1"];
    NSRect area=follow?NSMakeRect(NSMidX(screen)-8,NSMaxY(screen)-48,16,9):NSMakeRect(NSMaxX(screen)-18,NSMinY(screen)+2,16,9);
    NSPanel *panel=[[NSPanel alloc]initWithContentRect:area
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    panel.hasShadow=NO;panel.alphaValue=.08;panel.hidesOnDeactivate=NO;panel.ignoresMouseEvents=YES;
    panel.collectionBehavior=NSWindowCollectionBehaviorTransient|NSWindowCollectionBehaviorFullScreenAuxiliary;
    if(follow)panel.collectionBehavior|=NSWindowCollectionBehaviorCanJoinAllSpaces;
    panel.level=NSFloatingWindowLevel;
    CAMetalLayer *layer=[CAMetalLayer layer];panel.contentView.layer=layer;panel.contentView.wantsLayer=YES;
    PSPlayer *player=[[PSPlayer alloc]initWithLayer:layer];CHECK(player);[panel orderFrontRegardless];
    PSProfile *p=[PSProfile new];p.width=1920;p.targetFPS=90;p.hevc=YES;p.output=0;
    PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:YES fps:60];
    [player setDisplayLimit:(int)NSScreen.mainScreen.maximumFramesPerSecond];
    decoder.output=[player startStream:p];
    __block PSRecentPlayback recent={0};
    __block int elapsed=0;
    __block NSUInteger observed=0;
    __block double last=0;
    puts("second,span,pattern,decoded,shown,changed,originals,generated,repeated,unknown,localMS,firstMS,submitToShowMS,gpuMS,peakQueue,scheduled,maxSubmitMS,missed,rx100,show100,footprintMiB,windowSeconds,windowChangesPerSecond,bypass,visible,submitted,waitMS,expired,probeHidden");
    __block BOOL hidden=NO,sawHidden=NO;
    player.report=^(PSReport *s){
        elapsed++;
        CHECK(decoder.hardware && !decoder.failures && s.inputHeight==1080 && s.targetFPS==90);
        CHECK(s.endedAt>last && s.maxQueued<=2 && s.peakScheduled<=7 && s.maxSubmitAgeMS<=26.01);
        CHECK(s.shown==s.freshOriginals+s.freshGenerated+s.repeated+s.unmeasured);
        CHECK(s.detail.firstChanges<=s.freshOriginals+s.freshGenerated);
        CHECK(s.detail.deadlineCuts+s.detail.displayCuts+s.detail.busyCuts==s.avoided);
        observed+=s.shown;
        PSReading r={.end=s.endedAt,.visible=!!(panel.occlusionState&NSWindowOcclusionStateVisible),
            .target=s.targetFPS,.cap=s.displayFPS,.height=s.inputHeight,
            .receiveGaps=decoder.inputGaps.n100,.displayGaps=s.displayGaps.n100,
            .shown=s.shown,.changed=s.freshOriginals+s.freshGenerated,.generated=s.freshGenerated,
            .unknown=s.unmeasured,.originals=s.originalsShown,.missed=s.missed,.originalMS=s.localMS,.detail=s.detail};
        PSRecordReading(&recent,r);
        PSRecentTotals t=PSRecentSummary(&recent,r.end);
        CHECK(t.seconds<=60.001 && t.changed<=t.shown && t.generated<=t.changed);
        int mode=((elapsed-1)%30)/10;
        if(hidden && !r.visible)sawHidden=YES;
        printf("%d,%.4f,%s,%lu,%lu,%lu,%lu,%lu,%lu,%lu,%.3f,%.3f,%.3f,%.3f,%lu,%d,%.3f,%lu,%llu,%llu,%.2f,%.3f,%.3f,%lu,%d,%lu,%.3f,%lu,%d\n",
            elapsed,last?r.end-last:0,mode==0?"held30":mode==1?"burst30":"native60",decoder.decoded,r.shown,
            r.changed,s.freshOriginals,s.freshGenerated,s.repeated,s.unmeasured,s.localMS,s.detail.firstChangeMS,
            s.detail.submitToShowMS,s.detail.gpuMS,s.maxQueued,s.peakScheduled,s.maxSubmitAgeMS,s.missed,
            r.receiveGaps,r.displayGaps,memoryMiB(),t.seconds,t.seconds?t.changed/t.seconds:0,s.detail.bypasses,
            (int)r.visible,s.submitted,s.maxWaitMS,s.expired,(int)hidden);
        last=r.end;
        if(elapsed>=duration){
            CHECK(decoder.decoded==60ul*duration && observed>0 && t.seconds>55 && t.firstN && t.originalN);
            CHECK(t.receiveGaps>=15 && t.shown>0 && t.changed>0);
            if(hideOnce)CHECK(sawHidden && !hidden && r.visible && s.shown && s.freshOriginals);
            [panel orderOut:nil];[decoder close];exit(0);
        }
    };
    double epoch=CACurrentMediaTime()+.12;
    if(hideOnce){
        // Hide only this non-activating fixture. No app switch, sleep or
        // screen capture. Straddle two 1 Hz reports during a burst segment.
        double delay=epoch-CACurrentMediaTime()+duration-41.5;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            hidden=YES;[panel orderOut:nil];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)((delay+1)*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [panel orderFrontRegardless];hidden=NO;
        });
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        for(int i=0;i<60*duration;i++)@autoreleasepool{
            int second=i/60,mode=second%30/10,k=i%60;
            double offset=mode==1?(k<7?k*.0035:.0245+(k-7)*(.85883/52.)):k/60.;
            until(epoch+second+offset);
            if(i>0 && !k)[player tick];
            NSData *u=(mode==2?native:held)[i%120];
            CHECK([decoder push:u.bytes length:u.length receivedAt:CACurrentMediaTime() missing:0]);
        }
        [decoder drain];until(epoch+duration+.12);[player tick];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(duration+8)*NSEC_PER_SEC),dispatch_get_main_queue(),^{exit(8);});
    [app run];
}return 0;}
