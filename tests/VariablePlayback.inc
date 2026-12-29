// Exercise a single decoder and a single player across all rate changes.
// Count real Metal submissions for the middle three seconds of each segment.
// Occlusion may suppress presentation callbacks, so report those separately.
static void variable(PSPlayer *player, NSArray<NSData *> *pictures, dispatch_block_t done){
    PSProfile *p=[PSProfile new];p.width=1920;p.hevc=YES;p.targetFPS=60;
    PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:YES fps:60];
    decoder.output=[player startStream:p];
    static const int rates[]={60,24,20,27,30,60};
    int count=sizeof(rates)/sizeof(rates[0]);
    __block int stage=0,seq=0;
    __block BOOL warmed=NO;
    __block void (^play)(void);
    __weak PSPlayer *owner=player;
    player.report=^(PSReport *r){
        CHECK(r.maxQueued<=2 && r.maxLeadMS<=26.01 && r.maxSubmitAgeMS<=26.01);
        if(!warmed){warmed=YES;return;}
        int hz=rates[stage];
        printf("Dynamic HEVC %2d Hz: submitted=%.2f/s shown=%.2f/s added=%lu (two=%lu) missed=%lu late=%lu wait=%.1fms lead=%.1fms cost=%.2fms\n",
            hz,r.submitted/3.,r.shown/3.,(unsigned long)r.generated,(unsigned long)r.doubles,
            (unsigned long)r.missed,(unsigned long)r.expired,r.maxWaitMS,r.maxLeadMS,r.midMS);
        if(checkPresentation){
            printf("Visible presentation %2d Hz: actual=%.2f/s local=%.2fms max=%.2fms queued=%lu\n",
                hz,r.outputFPS,r.localMS,r.maxLocalMS,(unsigned long)r.maxQueued);
            printf("Visual %d Hz: unique=%d fresh=%lu synthetic=%lu repeat=%lu unknown=%lu\n",hz,
                r.visualFPS,(unsigned long)r.freshOriginals,(unsigned long)r.freshGenerated,
                (unsigned long)r.repeated,(unsigned long)r.unmeasured);
            CHECK(!r.submittedOnly && r.shown>0 && r.originalsShown>0);
            CHECK(r.hasVisualRate && !r.unmeasured && r.visualFPS>=MIN(48,hz*1.55) && r.localMS<50);
            CHECK(r.freshOriginals+r.freshGenerated+r.repeated==r.shown);
        }
        CHECK(!decoder.failures&&decoder.hardware);
        CHECK(r.submitted>=(NSUInteger)MIN(150,hz*5) && r.submitted<=188);
        if(hz==60)CHECK(!r.generated && !r.interpolating);
        if(hz<30)CHECK(r.doubles>0 || r.avoided>0 || r.expired>0);
        if(hz<=30)CHECK(r.generated>=(NSUInteger)hz*2 && r.interpolating);
        warmed=NO;
        if(++stage<count){play();return;}
        CHECK(decoder.decoded==(NSUInteger)seq);
        printf("PASS one live-style adaptive session, 60 → 24 → 20 → 27 → 30 → 60, %d decoded\n",seq);
        [decoder close];decoder.output=nil;
        owner.report=nil;play=nil;done();
    };
    play=^{
        int hz=rates[stage];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            double start=CACurrentMediaTime()+.05;
            for(int i=0;i<4*hz;i++)@autoreleasepool{
                static const double jitter[]={0,.002,-.003,.002,-.001,.001,-.002,.003,-.002,0,.001,-.001};
                double wait=start+i/(double)hz+jitter[i%12]-CACurrentMediaTime();
                if(wait>0)[NSThread sleepForTimeInterval:wait];
                if(i==hz)[player tick];
                NSData *unit=pictures[(seq++)%ClipFrames];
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
