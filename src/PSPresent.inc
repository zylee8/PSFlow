// The presentation queue owns the schedule. Drawable acquisition and a
// single motion command run independently. Both can be invalidated.
- (void)discardHead{
    if(_scheduled.firstObject.original)_skipped++;else _filtered++;
    [_scheduled removeObjectAtIndex:0];
}
- (void)resetSchedule{
    // Do not clear _motionBusy here. Its actual Metal completion releases
    // the one in-flight slot even if a seek or mode change invalidated it.
    if(_pendingMotion){
        _filtered+=_pendingMotion.frames.count-1;
        _pendingMotion=nil;
    }
    dispatch_source_set_timer(_expiry,DISPATCH_TIME_FOREVER,DISPATCH_TIME_FOREVER,0);
    while(_scheduled.count)[self discardHead];
    _drawable=nil;_canvasEpoch++;
    _nextTime=_sourceTime=0;_outputClock=(PSTargetClock){.credit=.5};
    _latency=(PSLatency){0};_motionCost=0;
    dispatch_source_set_timer(_wake,DISPATCH_TIME_FOREVER,DISPATCH_TIME_FOREVER,0);
}
- (void)enqueue:(NSArray *)frames at:(double)arrival schedule:(PSPresentation)p{
    // An early burst may run into the previous group. Never leave orphan
    // intermediates behind if the original they lead to has been superseded.
    double first=p.real-p.count*p.step;
    double now=CACurrentMediaTime(),spacing=PSMinSpacing(1./_displayLimit);
    PSQueuedPicture *prior=_scheduled.lastObject;
    BOOL burstPair=!p.count && prior.original && _acquiring && p.real<=now && prior.due<=now &&
                   PSFreshPair(now,prior.received,arrival,_displayLimit);
    if(burstPair){
        while(_scheduled.count>1)[self discardHead];
    }else if(prior.original && now-prior.received<=PSMaxFrameAge &&
       first<fmax(now,prior.due)+spacing && p.real>=fmax(now,prior.due)+spacing){
        while(_scheduled.count>1)[self discardHead];
        unsigned n=PSRoomAfter(fmax(now,prior.due),p.real,p.step,spacing,p.count);
        _filtered+=p.count-n;
        p.count=n;first=p.real-p.count*p.step;
    }
    while(!burstPair && _scheduled.count && (_scheduled.count+p.count+1>PSMaxScheduled ||
                               _scheduled.lastObject.due>first-.003 ||
                               _scheduled.firstObject.received!=_scheduled.lastObject.received)){
        double old=_scheduled.firstObject.received;
        while(_scheduled.count&&_scheduled.firstObject.received==old)[self discardHead];
    }
    for(int k=(int)p.count;k>=0;k--){
        PSQueuedPicture *f=[PSQueuedPicture new];
        f.pixel=k?frames[PSPhaseIndex((unsigned)frames.count-1,p.count,p.count-k)]:frames.lastObject;
        f.received=arrival;f.due=p.real-k*p.step;f.original=k==0;
        f.reserved=f.original && p.reserved;
        [_scheduled addObject:f];
    }
    _peakScheduled=MAX(_peakScheduled,(int)_scheduled.count);
    if(p.count>=2)_triples++;
    [self presentNext];
}
- (void)presentNext{
    if(_active!=atomic_load(&_version)||self.suspended||_source==Standby){
        [self resetSchedule];return;
    }
    double now=CACurrentMediaTime();
    while(_scheduled.count){
        PSQueuedPicture *f=_scheduled.firstObject;
        if(f.original && _scheduled.count>1 && _scheduled[1].original &&
           _scheduled[1].due<=now && !PSFreshPair(now,f.received,_scheduled[1].received,_displayLimit)){
            [self discardHead];continue;
        }
        if(now-f.received<=PSMaxFrameAge &&
           (f.original || (now-f.due<=.0045 && now-f.received<=PSMaxFrameAge-1./_displayLimit)))break;
        [self discardHead];
    }
    if(!_scheduled.count && !_pendingMotion){_drawable=nil;return;}
    if(!_drawable){
        if(_acquiring)return;
        _acquiring=YES;
        __weak PSPlayer *weak=self;NSUInteger epoch=_canvasEpoch;
        [_renderer requestDrawable:_q ready:^(id<CAMetalDrawable> d){
            PSPlayer *s=weak;if(!s)return;
            s->_acquiring=NO;
            if(s->_canvasEpoch==epoch){
                s->_drawable=d;
                if(!d&&s->_scheduled.count)[s discardHead];
            }
            if(d || s->_scheduled.count)[s presentNext];
        }];
        return;
    }
    if(!_scheduled.count)return;
    PSQueuedPicture *picture=_scheduled.firstObject;
    // Submit just before its slot. All later pictures stay cancellable in
    // application memory, instead of occupying all three Metal drawables.
    // At the top refresh rate the synchronized layer already consumes
    // exactly one slot per refresh. Stacking a second minimum-time request
    // on each drawable can miss a whole refresh when a callback runs late.
    BOOL saturated=self.effectiveFPS>=120;
    double ahead=saturated?.012:(self.effectiveFPS>60&&!picture.reserved?.0055:0.);
    double wait=picture.due-now-ahead;
    if(wait>.00015){
        dispatch_source_set_timer(_wake,dispatch_time(DISPATCH_TIME_NOW,(int64_t)(wait*NSEC_PER_SEC)),
                                  DISPATCH_TIME_FOREVER,100*NSEC_PER_USEC);
        return;
    }
    [_scheduled removeObjectAtIndex:0];
    id<CAMetalDrawable> drawable=_drawable;_drawable=nil;
    double arrival=picture.received,due=picture.due;BOOL real=picture.original;
    NSUInteger canvas=_canvasEpoch;
    uint64_t sequence=_latency.submitted+1;
    __weak PSPlayer *weak=self;NSUInteger token=_active;
    void (^shown)(double,NSData *)=^(double ts,NSData *summary){
        PSPlayer *s=weak;if(!s)return;
        dispatch_async(s->_q,^{
            if(token!=s->_active||!isfinite(ts)||ts<=s->_visible.last)return;
            s->_shown++;PSMarkTime(&s->_displayMeter,ts);
            if(!real)s->_generatedShown++;
#ifdef PSFLOW_VISUAL_AUDIT
            const PSVisual *pixels=summary.length==sizeof(PSVisual)?summary.bytes:NULL;
            PSVisOutcome result=PSPresentVisual(&s->_visible,pixels,ts);
            if(result==PSVisChanged){
                if(real)s->_freshOriginals++;else s->_freshGenerated++;
                // One sample per source group. A generated picture can be
                // its first visible change. Never reset the key at a tick.
                if(arrival>s->_lastChangeGroup && ts>=arrival){
                    s->_lastChangeGroup=arrival;
                    s->_detail.firstChanges++;
                    s->_detail.firstChangeMS+=1e3*(ts-arrival);
                }
                PSMarkTime(&s->_changeMeter,ts);
            }else if(result==PSVisSame)s->_repeated++;
            else s->_unmeasured++;
#else
            // Keep timestamp accounting independent of the input cadence
            // detector. There is no output-image sampling in the app.
            PSRecordPresentation(&s->_visible,ts);
            s->_unmeasured++;
#endif
            if(real&&ts>=arrival&&ts-arrival<1.){
                if(canvas==s->_canvasEpoch){
                    PSVisibleOriginal(&s->_latency,sequence,ts);
                    PSFeedback(&s->_latency,due,ts);
                }
                double delta=1000*(ts-arrival);
                s->_detail.submitToShowMS+=fmax(0.,1000*(ts-now));
                s->_maxLocal=MAX(s->_maxLocal,delta);s->_delay+=delta;s->_real++;
            }
        });
    };
    _maxSubmitAge=MAX(_maxSubmitAge,(now-arrival)*1000.);
    if([_renderer render:(__bridge CVPixelBufferRef)picture.pixel original:real drawable:drawable
                  atTime:self.effectiveFPS>60?0:picture.due presented:shown]){
        _submitted++;PSMarkTime(&_submitMeter,CACurrentMediaTime());
        if(!real)_added++;else _latency.submitted++;
        if(real&&!_ready){
            _ready=YES;
            dispatch_async(dispatch_get_main_queue(),^{if(atomic_load(&self->_version)==token && self.firstFrame)self.firstFrame();});
        }
    }else if(real)_skipped++;else _filtered++;
    if(_scheduled.count)[self presentNext];
}
