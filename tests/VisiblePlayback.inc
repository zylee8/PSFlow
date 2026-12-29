// A single 1080p60 hardware decoder. Only the number of genuinely different
// pictures changes. The ordinary HUD counter and both frame types are checked.
static void heldPictures(PSPlayer *player, NSArray<NSData *> *ordinary, dispatch_block_t done){
    BOOL burst=[NSProcessInfo.processInfo.environment[@"PSFLOW_HELD_BURSTS"] isEqual:@"1"];
    const int rates[]={0,30,24,20,60};
    NSMutableArray<NSArray<NSData *> *> *segments=[NSMutableArray array];
    for(int k=0;k<4;k++){
        NSString *path=[NSString stringWithFormat:@"build/assets/hold-%d.h265",rates[k]];
        NSData *data=[NSData dataWithContentsOfFile:path];CHECK(data.length);
        NSArray *pictures=split(data,YES);CHECK(pictures.count==ClipFrames);
        [segments addObject:pictures];
    }
    [segments addObject:ordinary];
    PSProfile *p=[PSProfile new];p.width=1920;p.hevc=YES;p.output=0;p.targetFPS=60;
    PSDecoder *decoder=[[PSDecoder alloc]initWithHEVC:YES fps:60];
    decoder.output=[player startStream:p];
    if([NSProcessInfo.processInfo.environment[@"PSFLOW_COMPARE_TEST"] isEqual:@"1"]){
        [player setComparisonEnabled:YES];
        printf("A/B enabled in the same HEVC session\n");
    }
    __block int stage=0;
    __block BOOL warm=NO;
    __weak PSPlayer *owner=player;
    __block void (^play)(void);
    __block BOOL ok=YES;
    player.report=^(PSReport *r){
        CHECK(r.maxQueued<=2 && r.maxLeadMS<=26.01 && r.maxSubmitAgeMS<=26.01 && decoder.hardware&&!decoder.failures);
        if(!warm){warm=YES;return;}
        int hz=((int[]){0,30,24,20,60})[stage];
        printf("Repeated %d: changes=%lu removed=%lu added=%lu shown=%lu fresh=%lu distinctAdded=%lu repeats=%lu unknown=%lu HUD=%d ms=%.1f compare=%.3fms queue=%lu\n",
            hz,(unsigned long)r.newInputs,(unsigned long)r.omitted,(unsigned long)r.generated,(unsigned long)r.shown,
            (unsigned long)r.freshOriginals,(unsigned long)r.freshGenerated,(unsigned long)r.repeated,
            (unsigned long)r.unmeasured,r.hasVisualRate?r.visualFPS:-1,r.localMS,r.compareMS,(unsigned long)r.maxQueued);
        double useful=r.shown?(r.freshOriginals+r.freshGenerated)*r.outputFPS/r.shown:0.;
        if(burst)printf("Burst held %d: changed=%.2f/s scheduled=%.2fms local=%.2fms g100=%llu failures=%lu\n",
            hz,useful,r.maxLeadMS,r.localMS,r.changeGaps.n100,(unsigned long)decoder.failures);
        CHECK(r.shown==r.repeated+r.freshOriginals+r.freshGenerated+r.unmeasured);
        ok &= r.hasVisualRate && !r.unmeasured && r.localMS>0 && r.localMS<50;
        if(!hz)ok &= !r.generated && r.visualFPS<=2 && r.freshOriginals<=6;
        else if(hz==60)ok &= !r.generated && !r.omitted && r.visualFPS>=(burst?42:52);
        else if(burst){
            ok &= useful>=MIN(46,hz*1.50) && r.omitted>=(60-hz)*1.7 && r.freshGenerated>=hz*1.35;
        }
        else{
            int expected=(60-hz)*3;
            ok &= fabs((double)r.newInputs-3*hz)<=8 && r.omitted>=expected*.85 &&
                  r.freshGenerated>=MIN(expected,3*hz)*.78 && r.visualFPS>=MIN(48,hz*1.55);
        }
        warm=NO;
        if(++stage<5){play();return;}
        CHECK(decoder.decoded==1200);CHECK(ok);
        [decoder close];decoder.output=nil;
        owner.report=nil;play=nil;
        printf("PASS compressed duplicates, static noise and return to real 60 Hz, 1200 decoded\n");
        done();
    };
    play=^{
        NSArray<NSData *> *pictures=segments[stage];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            double start=CACurrentMediaTime()+.05;
            for(int i=0;i<240;i++)@autoreleasepool{
                // A short gap, then a packet burst, on a clock that has no
                // phase relationship to the source picture cadence.
                int k=i%31;
                double offset=burst?(i/31)*31./60.+(k<6?k*.005:.030+(k-6)*(.380/24.)):i/60.;
                double wait=start+offset-CACurrentMediaTime();
                if(wait>0)[NSThread sleepForTimeInterval:wait];
                if(i==60)[player tick];
                NSData *unit=pictures[i%ClipFrames];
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
