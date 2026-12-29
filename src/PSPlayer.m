#import "PSPlayer.h"
#import "PSRenderer.h"
#import "PSDemo.h"
#import "PSPipeline.h"
#import "PSCadence.h"
#import "PSContentCadence.h"
#include "PSReadContent.inc"
#import <os/lock.h>
#import <stdatomic.h>
#import <VideoToolbox/VideoToolbox.h>

@implementation PSReport
@end

// At most one previous original plus one complete 20 -> 120 group.
enum { PSMaxScheduled=PSMaxInserts+2 };
@interface PSQueuedPicture : NSObject
@property(nonatomic,strong) id pixel;
@property(nonatomic) double received,due;
@property(nonatomic) BOOL original,reserved;
@end
@implementation PSQueuedPicture
@end

// One cancellable group. Only the serial presentation queue may inspect it.
@interface PSPhaseWork : NSObject
@property(nonatomic) double received,started,expires;
@property(nonatomic) PSFramePlan plan;
@property(nonatomic,copy) NSArray *frames;
@end
@implementation PSPhaseWork
@end

typedef NS_ENUM(NSInteger, Source){Standby,Demo,LAN};
@implementation PSPlayer{
    dispatch_queue_t _q;
    dispatch_source_t _timer,_wake,_expiry;
    PSPhaseWork *_pendingMotion;
    BOOL _motionBusy;
    NSMutableArray<PSQueuedPicture *> *_scheduled;
    id<CAMetalDrawable> _drawable;
    BOOL _acquiring;
    NSUInteger _canvasEpoch;
    int _displayLimit,_peakScheduled;
    double _maxSubmitAge;
    PSTargetClock _outputClock;
    PSLatency _latency;
    double _motionCost;
    NSUInteger _avoided;
    PSPlaybackDetail _detail;
    double _lastChangeGroup;
    PSRenderer *_renderer;
    PSPipeline *_pipeline;
    PSDemo *_scene;
    PSProfile *_mode;
    Source _source;
    int _sceneWidth;
    int64_t _step;
    atomic_ulong _version;
    NSUInteger _active;
    double _start,_lastGood,_delay,_midTime,_nextTime;
    double _sourceTime,_maxLocal,_maxWait,_maxLead,_maxReserve;
    PSCadence _cadence;
    PSFramePlan _lastPlan,_earlierPlan;
    NSUInteger _added,_filtered,_triples;
    int _maxPending;
    PSGapMeter _displayMeter,_changeMeter;
    PSVisMeter _visible;
    PSVisual _inputSamples[2];
    PSContentCadence _content;
    BOOL _inputValid;
    unsigned _inputIndex;
    float _recentMotion;
    NSUInteger _newInputs,_omitted,_rawCompared,_folded;
    double _comparisonTime;
    NSUInteger _freshOriginals,_freshGenerated,_repeated,_unmeasured,_generatedShown;
    int _samples,_shown,_submitted,_real,_between,_skipped;
    BOOL _ready;
    NSString *_formatError;
    os_unfair_lock _lock;
    id _latest,_earlier;

    double _earlierArrival;
    PSGapMeter _submitMeter;
    BOOL _refreshing;
    double _arrival;
    NSUInteger _tag;
    atomic_int _replaced;
    VTPixelTransferSessionRef _resize;
    CVPixelBufferPoolRef _normalized;
    int _normW;
}
- (instancetype)initWithLayer:(CAMetalLayer *)layer{
    if(!(self=[super init]))return nil;
    _lock=(os_unfair_lock)OS_UNFAIR_LOCK_INIT;
    _q=dispatch_queue_create("local.psflow.presentation",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0));
    _renderer=[[PSRenderer alloc]initWithLayer:layer];if(!_renderer)return nil;
    _pipeline=[[PSPipeline alloc]initWithRenderer:_renderer];
    _displayLimit=120;
    _scheduled=[NSMutableArray arrayWithCapacity:PSMaxScheduled];
    _wake=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,DISPATCH_TIMER_STRICT,_q);
    __weak PSPlayer *weak=self;
    dispatch_source_set_event_handler(_wake,^{@autoreleasepool{[weak presentNext];}});
    dispatch_source_set_timer(_wake,DISPATCH_TIME_FOREVER,DISPATCH_TIME_FOREVER,0);
    dispatch_resume(_wake);
    _expiry=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,DISPATCH_TIMER_STRICT,_q);
    dispatch_source_set_event_handler(_expiry,^{@autoreleasepool{[weak expireMotion];}});
    dispatch_source_set_timer(_expiry,DISPATCH_TIME_FOREVER,DISPATCH_TIME_FOREVER,0);
    dispatch_resume(_expiry);
    return self;
}
- (void)dealloc{
    if(_timer)dispatch_source_cancel(_timer);
    if(_wake)dispatch_source_cancel(_wake);
    if(_expiry)dispatch_source_cancel(_expiry);
    if(_resize){VTPixelTransferSessionInvalidate(_resize);CFRelease(_resize);}
    if(_normalized)CFRelease(_normalized);
}
- (void)ensureScene:(int)width{
    if(_scene && _sceneWidth==width)return;
    _sceneWidth=width;_scene=[[PSDemo alloc]initWithWidth:width height:width*9/16];
}
- (void)countReset{
    _start=CACurrentMediaTime();
    _newInputs=_omitted=_rawCompared=_folded=0;_comparisonTime=0;
    _freshOriginals=_freshGenerated=_repeated=_unmeasured=_generatedShown=0;
    _samples=_shown=_submitted=_real=_between=_skipped=0;_delay=_midTime=0;
    _added=_filtered=_triples=0;_maxLocal=_maxWait=_maxLead=_maxReserve=0;
    _peakScheduled=(int)_scheduled.count;_maxSubmitAge=0;_avoided=0;
    _detail=(PSPlaybackDetail){0};
}
- (void)begin:(Source)src profile:(PSProfile *)p tag:(NSUInteger)tag{
    if(tag!=atomic_load(&_version))return;
    if(_timer){dispatch_source_cancel(_timer);_timer=nil;}
    memset(&_submitMeter,0,sizeof(_submitMeter));
    memset(&_displayMeter,0,sizeof(_displayMeter));
    memset(&_changeMeter,0,sizeof(_changeMeter));
    memset(&_visible,0,sizeof(_visible));
    _lastChangeGroup=0;
    _inputValid=NO;_content=(PSContentCadence){0};
    os_unfair_lock_lock(&_lock);
    if(_tag!=tag){_latest=_earlier=nil;_tag=tag;_cadence=(PSCadence){0};_maxPending=0;}
    os_unfair_lock_unlock(&_lock);
    _source=src;_active=tag;_mode=p;_ready=NO;_formatError=nil;
    [self resetSchedule];
    [_renderer setComparisonEnabled:NO];
    _nextTime=0;_lastGood=0;_step=0;_sourceTime=0;
    atomic_store(&_replaced,0);
    if(src==Standby){
        [_pipeline configureWidth:1280 output:1920 interpolate:NO];
        [self still];
    }else{
        [_pipeline configureWidth:p.width output:p.output interpolate:YES];
        if(src==Demo){
            [self ensureScene:p.width];
            _timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,_q);
            dispatch_source_set_timer(_timer,DISPATCH_TIME_NOW,NSEC_PER_SEC/30,NSEC_PER_MSEC/2);
            __weak PSPlayer *weak=self;
            dispatch_source_set_event_handler(_timer,^{[weak advance:tag];});
            dispatch_resume(_timer);
        }else{_scene=nil;_sceneWidth=0;}
    }
    [self countReset];
}
- (void)idle{
    NSUInteger tag=atomic_fetch_add(&_version,1)+1;
    dispatch_async(_q,^{@autoreleasepool{[self begin:Standby profile:nil tag:tag];}});
}
- (void)still{
    if(_source!=Standby)return;
    [self ensureScene:1280];
    CVPixelBufferRef b=[_scene newFrameAtIndex:0];if(!b)return;
    [_renderer render:b original:YES atTime:0 presented:nil];
    CVPixelBufferRelease(b);
}
- (void)repaint {
    dispatch_async(_q,^{@autoreleasepool{if(self->_source==Standby)[self still];}});
}
- (void)playDemo:(PSProfile *)p{
    NSUInteger tag=atomic_fetch_add(&_version,1)+1;
    PSProfile *cfg=[p copy];[cfg normalize];
    dispatch_async(_q,^{@autoreleasepool{[self begin:Demo profile:cfg tag:tag];}});
}
- (void)advance:(NSUInteger)tag{
    @autoreleasepool{
        if(_source!=Demo||self.suspended||tag!=atomic_load(&_version))return;
        CVPixelBufferRef b=[_scene newFrameAtIndex:_step++];
        if(!b)return;
        [self render:b time:CACurrentMediaTime() plan:(PSFramePlan){.period=1./30.,.inserts=1,.reset=_step==1,.filling=true} urgent:NO];
        CVPixelBufferRelease(b);
    }
}
- (void)setComparisonEnabled:(BOOL)enabled{
    NSUInteger tag=atomic_load(&_version);
    dispatch_async(_q,^{
        if(tag!=self->_active||self->_source==Standby)return;
        [self resetSchedule];
        [self->_renderer setComparisonEnabled:enabled];
        // Start the comparison on an original, without touching receive timing.
        [self->_pipeline reset];
    });
}
- (int)effectiveFPS{
    return MIN(_mode.targetFPS,_displayLimit);
}
- (void)setDisplayLimit:(int)hz{
    dispatch_async(_q,^{
        int previous=self.effectiveFPS;
        self->_displayLimit=hz>0?MIN(hz,120):60;
        if(self->_source!=Standby&&self.effectiveFPS!=previous){
            [self resetSchedule];[self->_pipeline reset];
        }
    });
}
- (void)adjust:(PSProfile *)profile{
    PSProfile *p=[profile copy];[p normalize];NSUInteger tag=atomic_load(&_version);
    dispatch_async(_q,^{
        if(tag!=self->_active||self->_source==Standby)return;
        BOOL sameSize=self->_mode.width==p.width && self->_mode.output==p.output;
        [self resetSchedule];
        if(self->_source==Demo){[self ensureScene:p.width];}
        self->_mode=p;
        if(sameSize){
            // Preserve the decoder, the measured content cadence and HUD.
            [self->_pipeline reset];return;
        }
        [self->_pipeline configureWidth:self->_source==Demo?p.width:self->_pipeline.width output:p.output interpolate:YES];
        self->_inputValid=NO;self->_content=(PSContentCadence){0};
        self->_nextTime=0;self->_sourceTime=0;[self countReset];
    });
}
- (PSFrameConsumer)startStream:(PSProfile *)profile{
    NSUInteger tag=atomic_fetch_add(&_version,1)+1;
    PSProfile *p=[profile copy];[p normalize];
    dispatch_async(_q,^{@autoreleasepool{[self begin:LAN profile:p tag:tag];}});
    __weak PSPlayer *weak=self;
    return ^(CVPixelBufferRef b,double t,BOOL reset){[weak submit:b at:t tag:tag reset:reset];};
}
// The decode callback never blocks on Metal. Keep the newest two pictures
// during a burst and only retain an older picture for at most 12 ms. There
// is one scheduled work item regardless of how many pictures are received.
- (void)submit:(CVPixelBufferRef)b at:(double)when tag:(NSUInteger)tag reset:(BOOL)reset{
    if(!b||self.suspended||tag!=atomic_load(&_version)||!isfinite(when)||when<=0)return;
    os_unfair_lock_lock(&_lock);
    if(tag!=atomic_load(&_version)){os_unfair_lock_unlock(&_lock);return;}
    if(_tag!=tag){_latest=_earlier=nil;_tag=tag;_cadence=(PSCadence){0};_maxPending=0;}
    if(_cadence.used && when<=_cadence.times[_cadence.used-1]){
        atomic_fetch_add(&_replaced,1);os_unfair_lock_unlock(&_lock);return;
    }
    PSFramePlan plan=PSObserve(&_cadence,when,reset);
    BOOL dropped=(_earlier!=nil);
    if(dropped){_earlier=nil;atomic_fetch_add(&_replaced,1);}
    if(_latest){
        if(!plan.reset && CACurrentMediaTime()-_arrival<=PSQueueFresh){
            _earlier=_latest;_earlierArrival=_arrival;_earlierPlan=_lastPlan;
            if(dropped)_earlierPlan.reset=true;
        }else{
            plan.reset=true;atomic_fetch_add(&_replaced,1);
        }
    }
    _lastPlan=plan;_arrival=when;_latest=(__bridge id)b;
    _maxPending=MAX(_maxPending,_earlier?2:1);
    BOOL start=!_refreshing;_refreshing=YES;
    os_unfair_lock_unlock(&_lock);
    if(start)dispatch_async(_q,^{[self pump];});
}
- (void)pump{
    @autoreleasepool{
        os_unfair_lock_lock(&_lock);
        id pb;NSUInteger token=_tag;double ts;PSFramePlan plan;
        BOOL older=_earlier && CACurrentMediaTime()-_earlierArrival<=PSQueueFresh;
        if(older){
            pb=_earlier;ts=_earlierArrival;plan=_earlierPlan;
            plan.inserts=0; // a newer picture is already available
        }else{
            if(_earlier)atomic_fetch_add(&_replaced,1);
            pb=_latest;_latest=nil;ts=_arrival;plan=_lastPlan;
            if(_earlier)plan.reset=true;
        }
        _earlier=nil;
        os_unfair_lock_unlock(&_lock);
        if(pb && token==_active && token==atomic_load(&_version) && _source==LAN && !self.suspended){
            double age=CACurrentMediaTime()-ts;
            if(age>PSMaxFrameAge){
                _skipped++;[_pipeline reset];[self resetSchedule];
            }else{
                _maxWait=MAX(_maxWait,age*1000.);
                if(age>.012)plan.inserts=0;
                [self render:(__bridge CVPixelBufferRef)pb time:ts plan:plan urgent:older||age>.012||plan.urgent];
            }
        }
        os_unfair_lock_lock(&_lock);
        BOOL again=(_latest!=nil);_refreshing=again;
        os_unfair_lock_unlock(&_lock);
        if(again)dispatch_async(_q,^{[self pump];});
    }
}
// A few decoders expose the padded height or a non-IOSurface output. Convert
// those frames through the clean aperture without reading pixels to the CPU.
- (id)normalize:(CVPixelBufferRef)b width:(int)w{
    if(CVPixelBufferGetWidth(b)==(size_t)w && CVPixelBufferGetHeight(b)==(size_t)w*9/16 &&
       CVPixelBufferGetIOSurface(b))return (__bridge id)b;
    if(!_resize){
        if(VTPixelTransferSessionCreate(NULL,&_resize)!=noErr)return nil;
        VTSessionSetProperty(_resize,kVTPixelTransferPropertyKey_RealTime,kCFBooleanTrue);
        VTSessionSetProperty(_resize,kVTPixelTransferPropertyKey_ScalingMode,kVTScalingMode_CropSourceToCleanAperture);
    }
    if(!_normalized||w!=_normW){
        if(_normalized){CFRelease(_normalized);_normalized=NULL;}
        NSDictionary *attrs=@{(id)kCVPixelBufferWidthKey:@(w),(id)kCVPixelBufferHeightKey:@(w*9/16),
            (id)kCVPixelBufferIOSurfacePropertiesKey:@{},(id)kCVPixelBufferMetalCompatibilityKey:@YES,
            (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
        if(CVPixelBufferPoolCreate(NULL,NULL,(__bridge CFDictionaryRef)attrs,&_normalized))return nil;
        _normW=w;
    }
    CVPixelBufferRef out=NULL;
    if(CVPixelBufferPoolCreatePixelBuffer(NULL,_normalized,&out))return nil;
    OSStatus status=VTPixelTransferSessionTransferImage(_resize,b,out);
    if(status){CVPixelBufferRelease(out);return nil;}
    return CFBridgingRelease(out);
}
- (void)render:(CVPixelBufferRef)source time:(double)arrival plan:(PSFramePlan)plan urgent:(BOOL)urgent{
    int w=(int)CVPixelBufferGetWidth(source);
    // A second capture client can switch the USB provider to UHD. Scale
    // only the newest accepted buffer, in the same bounded render queue.
    if(w==3840 && CVPixelBufferGetHeight(source)==2160 &&
       CVPixelBufferGetPixelFormatType(source)==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)w=1920;
    if(w!=1920&&w!=1280&&w!=960&&w!=640){_formatError=@"主机返回了不支持的画面尺寸。";return;}
    id normalized=[self normalize:source width:w];
    if(!normalized){_formatError=@"无法读取解码图像。";return;}
    if(w!=_pipeline.width){
        [self resetSchedule];
        [_pipeline configureWidth:w output:_mode.output interpolate:YES];
        plan.reset=true;_inputValid=NO;_content=(PSContentCadence){0};
    }
    BOOL moving=YES;
    PSLumaGrid luma;
    const PSLumaGrid *sharedLuma=NULL;
    if(_source==LAN){
        double start=CACurrentMediaTime();
        PSVisual *current=&_inputSamples[_inputIndex];
        BOOL read=PSReadContent((__bridge CVPixelBufferRef)normalized,current,&luma);
        if(read)sharedLuma=&luma;
        BOOL measured=read&&_inputValid;
        if(!measured||arrival-_content.lastTime>.165)_recentMotion=0;
        BOOL changed=!measured || PSChangedRelative(PSCompare(current,&_inputSamples[1-_inputIndex]),&_recentMotion,false);
        moving=measured&&changed;
        if(measured){_rawCompared++;_newInputs+=changed;}
        if(read)_inputIndex^=1;
        _inputValid=read;
        PSContentPlan content=PSContentObserve(&_content,arrival,plan,measured,changed,urgent);
        _comparisonTime+=(CACurrentMediaTime()-start)*1000.;
        if(content.folding)_folded++;
        if(content.omit){_omitted++;_samples++;_lastGood=CACurrentMediaTime();return;}
        plan=content.frame;
    }
    // A newer non-omitted picture wins. Finish the older real frame now
    // instead of letting interpolation hold the presentation queue.
    if(_pendingMotion)[self finishMotion:NO];
    // If the display is already a full refresh late, spend no additional
    // GPU time generating phases for a group it cannot show.
    if(_scheduled.count && _scheduled.lastObject.due<CACurrentMediaTime()-.008)urgent=YES;
    plan=PSAtTarget(&_outputClock,plan,self.effectiveFPS,moving,urgent);
    plan.screen=_displayLimit;
    if(!moving)plan.filling=false;
    double before=CACurrentMediaTime();
    plan.budget=PSDeadline(&_latency,plan.hz,before);
    if(_displayLimit<=60 && _latency.overhead<.040 && plan.inserts)
        plan.budget=fmax(plan.budget,.018);
    _detail.resets+=plan.reset;
    _detail.rushed+=plan.urgent;
    unsigned allowed=PSFit(plan,before-arrival,_motionCost?:.002);
    unsigned fit=PSProtectOriginals(&_latency,allowed,plan.period,before);
    _detail.deadlineCuts+=plan.inserts-allowed;
    _detail.displayCuts+=allowed-fit;
    if(_motionBusy){_detail.busyCuts+=fit;fit=0;}
    _avoided+=plan.inserts-fit;
    plan.inserts=fit;
    if(plan.reset||!_sourceTime){[_pipeline reset];_sourceTime=arrival;_nextTime=0;}
    else _sourceTime+=plan.period;
    PSPhaseWork *job=fit?[PSPhaseWork new]:nil;
    void (^completed)(BOOL,double)=nil;
    if(job){
        job.received=arrival;job.started=before;job.plan=plan;
        job.expires=arrival+PSWorkLimit(plan);
        __weak PSPlayer *weak=self;
        NSUInteger canvas=_canvasEpoch;
        completed=^(BOOL success,double gpuSeconds){
            PSPlayer *s=weak;if(!s)return;
            dispatch_async(s->_q,^{@autoreleasepool{
                s->_motionBusy=NO;
                if(success && gpuSeconds>0 && canvas==s->_canvasEpoch){
                    s->_detail.gpuMS+=gpuSeconds*1e3;
                    s->_detail.gpuSamples++;
                }
                if(s->_pendingMotion==job)[s finishMotion:success];
            }});
        };
    }
    NSArray *frames=[_pipeline process:(__bridge CVPixelBufferRef)normalized time:_sourceTime
                             inserts:plan.filling?(int)plan.inserts:-1 luma:sharedLuma ready:completed];
    if(!frames.count){_formatError=@"无法处理视频帧。";return;}
    _formatError=nil;
    double now=CACurrentMediaTime();
    _samples++;_lastGood=now;
    if(frames.count>1){
        job.frames=frames;_pendingMotion=job;_motionBusy=YES;
        [self expireMotion];
        // Acquisition may overlap motion estimation. No generated surface
        // is enqueued or sampled until the completion handler succeeds.
        if(_pendingMotion)[self presentNext];
    }else{
        [self scheduleFrames:frames at:arrival plan:plan];
    }
}
- (void)expireMotion{
    if(!_pendingMotion)return;
    double remaining=_pendingMotion.expires-CACurrentMediaTime();
    if(remaining<=0){[self finishMotion:NO];return;}
    dispatch_source_set_timer(_expiry,dispatch_time(DISPATCH_TIME_NOW,(int64_t)(remaining*NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,100*NSEC_PER_USEC);
}
- (void)finishMotion:(BOOL)success{
    PSPhaseWork *job=_pendingMotion;
    if(!job)return;
    _pendingMotion=nil;
    dispatch_source_set_timer(_expiry,DISPATCH_TIME_FOREVER,DISPATCH_TIME_FOREVER,0);
    if(self.suspended || _active!=atomic_load(&_version) || _source==Standby){
        [self resetSchedule];return;
    }
    double now=CACurrentMediaTime(),elapsed=now-job.started;
    PSFramePlan plan=job.plan;
    NSArray *frames=job.frames;
    if(success){
        _midTime+=elapsed*1e3;_between++;
        double cost=MIN(.006,elapsed);
        _motionCost=_motionCost?.85*_motionCost+.15*cost:cost;
    }
    if(!success || now>job.expires){
        _filtered+=frames.count-1;
        _detail.bypasses++;
        frames=@[frames.lastObject];
        plan.urgent=true;
    }
    [self scheduleFrames:frames at:job.received plan:plan];
}
- (void)scheduleFrames:(NSArray *)frames at:(double)arrival plan:(PSFramePlan)plan{
    double now=CACurrentMediaTime();
    unsigned extra=(unsigned)frames.count-1;
    if(_source==LAN && now-arrival>PSMaxFrameAge){
        _skipped++;_filtered+=extra;[_pipeline reset];[self resetSchedule];return;
    }
    if(!extra && plan.inserts){plan.filling=false;}
    PSPresentation schedule=PSPace(plan,arrival,now,_nextTime,extra);
    _filtered+=extra-schedule.count;
    _maxReserve=MAX(_maxReserve,plan.reserve*1000.);
    _maxLead=MAX(_maxLead,(schedule.real-arrival)*1000.);
    [self enqueue:frames at:arrival schedule:schedule];
    _nextTime=schedule.real;
}
#include "PSPresent.inc"
- (void)tick{
    dispatch_async(_q,^{
        if(self->_source==Standby||self.suspended)return;
        double now=CACurrentMediaTime(),dt=now-self->_start;
        if(dt<.48)return;
        PSReport *s=[PSReport new];
        s.endedAt=now;
        s.targetFPS=self->_mode.targetFPS;s.displayFPS=self.effectiveFPS;
        s.peakScheduled=self->_peakScheduled;s.maxSubmitAgeMS=self->_maxSubmitAge;
        s.avoided=self->_avoided;
        PSPlaybackDetail detail=self->_detail;
        if(detail.gpuSamples)detail.gpuMS/=detail.gpuSamples;
        if(detail.firstChanges)detail.firstChangeMS/=detail.firstChanges;
        if(self->_real)detail.submitToShowMS/=self->_real;
        s.detail=detail;
        s.inputHeight=self->_pipeline.width*9/16;s.outputHeight=self->_pipeline.output*9/16;
        s.sampleFPS=self->_samples/dt; s.submittedOnly=!self->_shown && self->_submitted>0;
        s.outputFPS=(s.submittedOnly?self->_submitted:self->_shown)/dt;
        s.localMS=self->_real?self->_delay/self->_real:0;s.midMS=self->_between?self->_midTime/self->_between:0;
        s.metalFX=self->_renderer.lastUsedFX;s.interpolating=self->_added>0;
        s.generated=self->_added;s.generatedShown=self->_generatedShown;
        s.expired=self->_filtered;s.doubles=self->_triples;
        s.maxLocalMS=self->_maxLocal;s.maxWaitMS=self->_maxWait;s.maxLeadMS=self->_maxLead;s.reserveMS=self->_maxReserve;
        s.displayGaps=PSGaps(&self->_displayMeter,now);
        s.changeGaps=PSGaps(&self->_changeMeter,now);
        PSFrameCounts counts=PSLastSecond(&self->_visible,now);
        s.presentedFPS=counts.presented;
        s.hasVisualRate=counts.changed>=0;
        s.visualFPS=MAX(0,counts.changed);
        s.freshOriginals=self->_freshOriginals;s.freshGenerated=self->_freshGenerated;
        s.repeated=self->_repeated;s.unmeasured=self->_unmeasured;
        s.newInputs=self->_newInputs;s.omitted=self->_omitted;
        s.compared=self->_rawCompared;s.folding=self->_folded;
        s.compareMS=self->_rawCompared?self->_comparisonTime/self->_rawCompared:0;
        os_unfair_lock_lock(&self->_lock);
        s.maxQueued=self->_maxPending;self->_maxPending=0;
        os_unfair_lock_unlock(&self->_lock);
        s.missed=self->_skipped+atomic_exchange(&self->_replaced,0);
        s.submitted=self->_submitted;s.shown=self->_shown;s.originalsShown=self->_real;
        s.submitGaps=PSGaps(&self->_submitMeter,now);
        s.warning=self->_formatError?:self->_pipeline.warning?:self->_renderer.problem;
        if(!s.warning && self->_ready && now-self->_lastGood>2)s.warning=@"画面暂未更新，正在等待主机数据。";
        NSUInteger token=self->_active;
        [self countReset];
        dispatch_async(dispatch_get_main_queue(),^{if(atomic_load(&self->_version)==token && self.report)self.report(s);});
    });
}
@end
