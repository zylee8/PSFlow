// Visible, non-activating Metal test. No PSN, controller, screen capture or sound.
// Parameters: target, delivery pattern, side-by-side, content rate, duration.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "PSPlayer.h"
#import "TestStream.h"
#import <os/lock.h>
#define ENSURE(x) do{if(!(x)){fprintf(stderr,"Benchmark failed at line %d: %s\n",__LINE__,#x);exit(2);}}while(0)
enum { Limit=4096 };
static os_unfair_lock lock=OS_UNFAIR_LOCK_INIT;
static double start,end,lastGroup,previous;
static double ages[Limit],gaps[Limit],first[Limit],push[Limit];
static unsigned ageN,gapN,firstN,pushN,changed,originals,generated,shown,slowJobs;
static double ageSum,firstSum,pushSum;
static int pattern;
static int order(const void *a,const void *b){
    double x=*(const double *)a,y=*(const double *)b;return (x>y)-(x<y);
}
static double quantile(double *v,unsigned n,double f){
    if(!n)return 0;
    qsort(v,n,sizeof(double),order);
    return v[(int)ceil(f*n)-1];
}
// Only verified presentation callbacks reach this test hook. The start and
// end are fixed host-clock times, independent of GUI timer wake-up jitter.
void PSObserveMetal(double ts,bool real,bool different,double received){
    os_unfair_lock_lock(&lock);
    if(ts>=start && ts<end){
        double ms=1e3*(ts-received);
        ENSURE(ms>=0 && shown<Limit);
        shown++;
        if(real){ages[ageN++]=ms;ageSum+=ms;}
        if(different){
            if(previous)gaps[gapN++]=1e3*(ts-previous);
            previous=ts;changed++;
            if(real)originals++;else generated++;
            if(received>lastGroup){
                first[firstN++]=ms;firstSum+=ms;lastGroup=received;
            }
        }
    }
    os_unfair_lock_unlock(&lock);
}
// Used only on the motion command queue, never on the presentation queue.
// An event simulates unavailable motion output without a CPU busy loop.
void PSDelayMotion(id<MTLCommandBuffer> command){
    static unsigned jobs;
    if(pattern!=4 || ++jobs%6)return;
    id<MTLSharedEvent> gate=[command.device newSharedEvent];ENSURE(gate);
    [command encodeWaitForEvent:gate value:1];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_MSEC),
                   dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE,0),^{gate.signaledValue=1;});
    double now=CACurrentMediaTime();
    if(now>=start && now<end)slowJobs++;
}
static double offset(int i){
    int k=i%60;
    if(pattern==1)return i/60+(k<7?k*.0035:.0245+(k-7)*(.85883/52.));
    if(pattern==2){
        const double jitter[]={0,5,-4,3,-5,7,0,-4,2,-6,3,-1};
        return i/60.+.001*jitter[i%12];
    }
    if(pattern==3)return i/60+(k<8?k*.001:.008+(k-8)*(.859/51.));
    return i/60.;
}
int main(int argc,char **argv){@autoreleasepool{
    ENSURE(argc==6);
    int target=atoi(argv[1]),paired=atoi(argv[3]),rate=atoi(argv[4]),seconds=atoi(argv[5]);
    pattern=atoi(argv[2]);
    ENSURE((target==60||target==90||target==120) && pattern>=0 && pattern<=4);
    ENSURE((rate==60||rate==30||rate==24||rate==20||!rate) && seconds>=3 && seconds<=25);
    NSString *source=rate==60?@"build/assets/native.h265":[NSString stringWithFormat:@"build/assets/hold-%d.h265",rate];
    NSArray *clip=split([NSData dataWithContentsOfFile:source],YES);ENSURE(clip.count==120);
    NSApplication *app=NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSRect screen=NSScreen.mainScreen.visibleFrame;
    NSPanel *window=[[NSPanel alloc]initWithContentRect:NSMakeRect(NSMaxX(screen)-34,NSMinY(screen)+2,paired?32:16,9)
              styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    window.hasShadow=NO;window.alphaValue=.08;window.hidesOnDeactivate=NO;window.ignoresMouseEvents=YES;
    window.collectionBehavior=NSWindowCollectionBehaviorTransient|NSWindowCollectionBehaviorFullScreenAuxiliary;
    if([NSProcessInfo.processInfo.environment[@"PSFLOW_FOLLOW_SPACES"] isEqual:@"1"]){
        window.collectionBehavior|=NSWindowCollectionBehaviorCanJoinAllSpaces;
        [window setFrameOrigin:NSMakePoint(NSMidX(screen)-NSWidth(window.frame)/2,NSMaxY(screen)-48)];
    }
    window.level=NSFloatingWindowLevel;
    CAMetalLayer *layer=[CAMetalLayer layer];window.contentView.layer=layer;window.contentView.wantsLayer=YES;
    PSPlayer *player=[[PSPlayer alloc]initWithLayer:layer];ENSURE(player);[window orderFrontRegardless];
    PSProfile *p=[PSProfile new];p.width=1920;p.targetFPS=target;p.hevc=YES;p.output=0;
    PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:YES fps:60];
    int hz=(int)NSScreen.mainScreen.maximumFramesPerSecond;
    [player setDisplayLimit:hz];
    decoder.output=[player startStream:p];if(paired)[player setComparisonEnabled:YES];
    __block BOOL warm=NO;
    player.report=^(PSReport *s){
        ENSURE(s.inputHeight==1080 && decoder.hardware && !decoder.failures && s.maxQueued<=2);
        ENSURE(s.peakScheduled<=7 && s.maxSubmitAgeMS<=26.01 && s.shown==s.freshOriginals+s.freshGenerated+s.repeated+s.unmeasured);
        if(!warm){warm=YES;return;}
        os_unfair_lock_lock(&lock);
        ENSURE(decoder.decoded==(seconds+2)*60ul && pushN==seconds*60u);
        if(s.unmeasured || !shown || !ageN || s.submittedOnly)
            fprintf(stderr,"Incomplete display sample: visible=%d shown=%u originals=%u unknown=%lu submittedOnly=%d\n",
                    !!(window.occlusionState&NSWindowOcclusionStateVisible),shown,ageN,s.unmeasured,s.submittedOnly);
        ENSURE(!s.unmeasured && shown && ageN && !s.submittedOnly);
        ENSURE(changed==originals+generated && changed<=shown);
        if((rate==60&&target==60)||!rate)ENSURE(!s.generated && !generated);
        if(!rate)ENSURE(!changed);
        if(pattern==4)ENSURE(slowJobs);
        unsigned over25=0,over50=0,over100=0;
        for(unsigned i=0;i<gapN;i++){
            over25+=gaps[i]>=24.98;over50+=gaps[i]>=49.98;over100+=gaps[i]>=99.98;
        }
        printf("target=%d burst=%d paired=%d source=%d elapsed=%d changed=%.3f shown=%.3f "
               "originals=%.3f useful=%.3f repeated=%u dropped=%lu expired=%lu meanMS=%.3f "
               "p50=%.3f p95=%.3f gap50=%.3f gap95=%.3f over25=%d over50=%d over100=%d "
               "cost=%.3f peakQueue=%lu lead=%.3f counted=%u firstMean=%.3f first95=%.3f firstCount=%u "
               "pushMean=%.3f push95=%.3f maxSubmit=%.3f queued=%d cap=%d display=%d err=%lu rx100=%llu "
               "raw=%lu folded=%lu skippedRep=%lu reduced=%lu slowJobs=%u",
               target,pattern,paired,rate,seconds,(double)changed/seconds,(double)shown/seconds,
               (double)originals/seconds,(double)generated/seconds,shown-changed,s.missed,s.expired,ageSum/ageN,
               quantile(ages,ageN,.5),quantile(ages,ageN,.95),quantile(gaps,gapN,.5),quantile(gaps,gapN,.95),
               over25,over50,over100,s.midMS,s.maxQueued,s.maxLeadMS,changed,firstSum/(firstN?:1),quantile(first,firstN,.95),firstN,
               pushSum/pushN,quantile(push,pushN,.95),s.maxSubmitAgeMS,s.peakScheduled,s.displayFPS,hz,decoder.failures,
               decoder.inputGaps.n100,s.newInputs,s.folding,s.omitted,s.avoided,slowJobs);
#ifdef PSFLOW_DETAIL
        PSPlaybackDetail m=s.detail;
        ENSURE(s.avoided==m.deadlineCuts+m.displayCuts+m.busyCuts);
        ENSURE(m.firstChanges<=s.freshOriginals+s.freshGenerated);
        if(pattern==4)ENSURE(m.bypasses>0);
        printf(" gpuMS=%.3f gpuSamples=%lu submitToShowMS=%.3f cutBudget=%lu cutDisplay=%lu cutBusy=%lu bypass=%lu rushed=%lu resets=%lu",
               m.gpuMS,m.gpuSamples,m.submitToShowMS,m.deadlineCuts,m.displayCuts,m.busyCuts,m.bypasses,m.rushed,m.resets);
#endif
        puts("");os_unfair_lock_unlock(&lock);
        [window orderOut:nil];[decoder close];exit(0);
    };
    double epoch=CACurrentMediaTime()+.12;
    start=epoch+2;end=start+seconds;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        for(int i=0;i<(seconds+2)*60;i++)@autoreleasepool{
            double wait=epoch+offset(i)-CACurrentMediaTime();
            if(wait>0)[NSThread sleepForTimeInterval:wait];
            if(i==120)[player tick];
            NSData *unit=clip[i%120];
            double received=CACurrentMediaTime();
            ENSURE([decoder push:unit.bytes length:unit.length receivedAt:received missing:0]);
            if(i>=120){
                push[pushN++]=1e3*(CACurrentMediaTime()-received);
                pushSum+=push[pushN-1];
            }
        }
        [decoder drain];
        double wait=end+.12-CACurrentMediaTime();
        if(wait>0)[NSThread sleepForTimeInterval:wait];
        [player tick];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(seconds+7)*NSEC_PER_SEC),dispatch_get_main_queue(),^{exit(8);});
    [app run];
}return 0;}
