// One continuous HEVC decoder, the same Metal layer and one A/B session.
// Measure after a one-second warmup at each rate. No access to a console.
typedef struct { int source, target, limit; BOOL burst; } PSPlaybackCase;
static const PSPlaybackCase cases[]={
    {30,60,120,NO},{30,90,120,NO},{30,120,120,NO},
    {60,60,120,NO},{60,90,120,NO},{60,120,120,NO},
    {24,90,120,NO},{20,90,120,NO},{20,120,120,NO},
    {0,120,120,NO},{60,120,60,NO},{30,120,60,NO},
    {30,90,120,YES},{60,90,120,YES},{30,90,120,NO}
};
static void targetPlayback(PSPlayer *player,NSArray<NSData *> *native,dispatch_block_t done){
    const int count=sizeof(cases)/sizeof(cases[0]);
    NSMutableDictionary *clips=[@{@60:native} mutableCopy];
    for(NSNumber *rate in @[@0,@20,@24,@30]){
        NSString *path=[NSString stringWithFormat:@"build/assets/hold-%@.h265",rate];
        NSArray *packets=split([NSData dataWithContentsOfFile:path],YES);
        CHECK(packets.count==ClipFrames);clips[rate]=packets;
    }
    PSProfile *p=[PSProfile new];p.width=1920;p.hevc=YES;p.targetFPS=cases[0].target;
    PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:YES fps:60];
    decoder.output=[player startStream:p];[player setComparisonEnabled:YES];
    __block int stage=0;
    __block BOOL warm=NO,ok=YES;
    __block void (^play)(void);
    __weak PSPlayer *owner=player;
    int display=(int)NSScreen.mainScreen.maximumFramesPerSecond;
    player.report=^(PSReport *r){
        CHECK(r.maxQueued<=2 && r.peakScheduled<=7 && r.maxLeadMS<=26.01 && r.maxSubmitAgeMS<=26.01);
        CHECK(decoder.hardware && !decoder.failures && r.inputHeight==1080);
        if(!warm){warm=YES;return;}
        PSPlaybackCase c=cases[stage];
        int cap=MIN(display,MIN(c.target,c.limit));
        CHECK(r.targetFPS==c.target && r.displayFPS==cap);
        CHECK(r.shown==r.repeated+r.freshOriginals+r.freshGenerated+r.unmeasured);
        PSPlaybackDetail detail=r.detail;
        CHECK(detail.firstChanges<=r.freshOriginals+r.freshGenerated);
        CHECK(detail.deadlineCuts+detail.displayCuts+detail.busyCuts==r.avoided);
        CHECK(!detail.firstChanges || (detail.firstChangeMS>=0 && isfinite(detail.firstChangeMS)));
        CHECK(!detail.gpuSamples || (detail.gpuMS>0 && isfinite(detail.gpuMS)));
        CHECK(!r.originalsShown || (detail.submitToShowMS>=0 && detail.submitToShowMS<=r.localMS+.01));
        double effective=r.shown?(r.freshOriginals+r.freshGenerated)*r.outputFPS/r.shown:0;
        printf("TEST source=%d target=%d cap=%d burst=%d fps=%.2f originals=%lu new=%lu repeated=%lu unmeasured=%lu localMS=%.2f maxLead=%.2f maxSubmit=%.2f decodedQueue=%lu pending=%d avoided=%lu expired=%lu missed=%lu\n",
               c.source,c.target,cap,c.burst,effective,r.freshOriginals,r.freshGenerated,r.repeated,r.unmeasured,
               r.localMS,r.maxLeadMS,r.maxSubmitAgeMS,r.maxQueued,r.peakScheduled,r.avoided,r.expired,r.missed);
        ok &= !r.unmeasured && r.hasVisualRate && !r.submittedOnly;
        ok &= r.presentedFPS>0 && r.presentedFPS>=r.visualFPS;
        printf("HUD presented=%d changed=%d\n",r.presentedFPS,r.visualFPS);
        if(!c.source)ok &= !r.generated && effective<=2;
        else{
            // A late optional frame must not be kept to meet a throughput
            // target. Require a visible improvement and bound latency instead.
            double sustainable=MIN(cap,2*c.source);
            ok &= effective>=(c.burst?.72:.83)*sustainable && effective<=cap+3;
            ok &= r.localMS>0 && r.localMS<50;
            if(c.source==60 && cap==60)ok &= !r.generated;
            if(cap>c.source)ok &= r.freshGenerated>0 && effective>c.source;
            if(c.source==20&&cap>60)ok &= r.avoided>0;
        }
        if(++stage<count){warm=NO;play();return;}
        CHECK(decoder.decoded==(NSUInteger)count*240);
        [decoder close];decoder.output=nil;owner.report=nil;play=nil;
        CHECK(ok);
        printf("PASS live switching, display cap, 20/24/30/60, gaps, static, bounded queue and recovery\n");
        done();
    };
    play=^{
        PSPlaybackCase c=cases[stage];
        NSArray<NSData *> *clip=clips[@(c.source)];
        [player setDisplayLimit:MIN(display,c.limit)];
        p.targetFPS=c.target;[player adjust:p];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            double start=CACurrentMediaTime()+.025;
            for(int i=0;i<240;i++)@autoreleasepool{
                int k=i%60;
                double offset=c.burst?i/60+(k<7?k*.0035:.0245+(k-7)*(.85883/52.)):i/60.;
                double wait=start+offset-CACurrentMediaTime();
                if(wait>0)[NSThread sleepForTimeInterval:wait];
                if(i==60)[player tick];
                NSData *unit=clip[i%ClipFrames];
                CHECK([decoder push:unit.bytes length:unit.length receivedAt:CACurrentMediaTime() missing:0]);
            }
            [decoder drain];
            double wait=start+4.-CACurrentMediaTime();
            if(wait>0)[NSThread sleepForTimeInterval:wait];
            [player tick];
        });
    };
    play();
}
