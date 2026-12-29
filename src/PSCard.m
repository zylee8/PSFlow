#import "PSCard.h"
#import "PSCardDevice.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreAudio/CoreAudioTypes.h>
#import <stdatomic.h>
#import <math.h>

BOOL PSIsGameCapture(NSString *name,int32_t transport,AVCaptureDeviceType type,BOOL audio){
    return transport=='usb ' && [name isEqualToString:@"UGREEN 25173"] &&
        [type isEqualToString:audio?AVCaptureDeviceTypeMicrophone:AVCaptureDeviceTypeExternal];
}
BOOL PSCardFormatFits(int width,int height,OSType format,double rate){
    return width==1920 && height==1080 && format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
           isfinite(rate) && rate>=59.9 && rate<=60.1;
}
BOOL PSCardSharedFormatFits(int width,int height,OSType format){
    return ((width==1920&&height==1080)||(width==3840&&height==2160)) &&
        format==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
}
BOOL PSCardPictureValid(CVPixelBufferRef image){
    return image && CVPixelBufferGetPlaneCount(image)==2 &&
        PSCardSharedFormatFits((int)CVPixelBufferGetWidth(image),(int)CVPixelBufferGetHeight(image),
                               CVPixelBufferGetPixelFormatType(image));
}
BOOL PSCardRateIs60(CMTime low,CMTime high){
    if(!CMTIME_IS_NUMERIC(low)||!CMTIME_IS_NUMERIC(high))return NO;
    double a=CMTimeGetSeconds(low),b=CMTimeGetSeconds(high);
    return a>=1./60.1 && a<=1./59.9 && b>=1./60.1 && b<=1./59.9;
}
BOOL PSCardCanPresent(PSCardWarmup *g,double t){
    if(g->ready)return YES;
    if(!isfinite(t)||t<=0)return NO;
    if(!g->start||t<=g->start){g->start=t;g->intervals=0;return NO;}
    if(++g->intervals<12)return NO;
    double measured=g->intervals/(t-g->start);
    g->ready=(measured>=55. && measured<=66.);
    g->start=t;g->intervals=0;
    return g->ready;
}

// Session startup, reconfiguration and shutdown can block for hundreds of
// milliseconds. Never run those calls on the presentation or input thread.
// Serializing opens with teardown prevents a rapid off/on from racing USB.
static dispatch_queue_t lifecycle(void){
    static dispatch_once_t once;static dispatch_queue_t q;
    dispatch_once(&once,^{
        q=dispatch_queue_create("local.psflow.usb.session",dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0));
    });
    return q;
}
@interface PSCardInput (){
    AVCaptureSession *_session;
    AVCaptureDevice *_device;
    id _errorObserver,_disconnectObserver;
    void (^_ready)(void);
    void (^_failure)(NSString *);
    atomic_bool _started,_failed;
}
- (NSString *)configure:(AVCaptureSession *)session device:(AVCaptureDevice *)device;
- (void)started:(AVCaptureDevice *)device;
- (void)detach;
- (void)sampleReady;
- (void)fail:(NSString *)message;
- (BOOL)cancelled;
@end

@implementation PSCardInput {
    @protected
    dispatch_queue_t _samples;
    atomic_bool _cancelled,_seen;
    BOOL _sharing;
}
- (BOOL)isSound{return NO;}
- (BOOL)cancelled{return atomic_load(&_cancelled);}
- (void)sampleReady{
    if(atomic_load_explicit(&_seen,memory_order_relaxed)||atomic_exchange(&_seen,true))return;
    dispatch_async(dispatch_get_main_queue(),^{
        if(!self.cancelled&&!atomic_load(&self->_failed)&&self->_ready)self->_ready();
        self->_ready=nil;
    });
}
- (void)fail:(NSString *)message{
    if(self.cancelled||atomic_exchange(&_failed,true))return;
    dispatch_async(dispatch_get_main_queue(),^{
        if(self.cancelled)return;
        void (^failure)(NSString *)=self->_failure;
        [self stop];
        if(failure)failure(message);
    });
}
- (void)start:(void(^)(void))ready failed:(void(^)(NSString *))failure{
    NSAssert(NSThread.isMainThread,@"main queue only");
    if(atomic_exchange(&_started,true)||self.cancelled)return;
    _ready=[ready copy];_failure=[failure copy];
    BOOL audio=self.isSound;
    _samples=dispatch_queue_create(audio?"local.psflow.usb.sound":"local.psflow.usb.video",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0));
    dispatch_async(lifecycle(),^{@autoreleasepool{
        if(self.cancelled)return;
        AVMediaType media=audio?AVMediaTypeAudio:AVMediaTypeVideo;
        AVCaptureDeviceType type=audio?AVCaptureDeviceTypeMicrophone:AVCaptureDeviceTypeExternal;
        NSArray *found=[AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:@[type]
                    mediaType:media position:AVCaptureDevicePositionUnspecified].devices;
        AVCaptureDevice *device=nil;
        for(AVCaptureDevice *candidate in found){
            if(!candidate.connected||!PSIsGameCapture(candidate.localizedName,candidate.transportType,
                                                     candidate.deviceType,audio))continue;
            if(device){[self fail:@"检测到多张同型号采集卡，请只保留要使用的那一张。"];return;}
            device=candidate;
        }
        if(!device){
            [self fail:audio?@"未找到 UGREEN 25173 音频输入，画面继续播放。":@"未找到 UGREEN 25173，请接好采集卡后重试。"];return;
        }
        void (^request)(BOOL)=^(BOOL allowed){
            if(self.cancelled)return;
            if(!allowed){
                [self fail:audio?@"需在系统设置的「麦克风」中为 PSFlow 允许采集卡音频。":
                    @"请在系统设置 → 隐私与安全性 → 相机中允许 PSFlow 访问采集卡。"];return;
            }
            dispatch_async(lifecycle(),^{@autoreleasepool{
                if(!self.cancelled)[self open:device];
            }});
        };
        AVAuthorizationStatus status=[AVCaptureDevice authorizationStatusForMediaType:media];
        if(status==AVAuthorizationStatusNotDetermined){
            dispatch_async(dispatch_get_main_queue(),^{
                if(!self.cancelled)[AVCaptureDevice requestAccessForMediaType:media completionHandler:request];
            });
        }else request(status==AVAuthorizationStatusAuthorized);
    }});
}
- (void)open:(AVCaptureDevice *)device{
    BOOL audio=self.isSound;
    if(!device.connected){[self fail:@"采集卡已断开。"];return;}
    // Check before attaching any input. Never change a shared UVC format
    // or its timing on behalf of the other application.
    _sharing=!audio&&PSCardAlreadyRunning(device);
    if(_sharing){
        CMFormatDescriptionRef f=device.activeFormat.formatDescription;
        CMVideoDimensions size=f?CMVideoFormatDescriptionGetDimensions(f):(CMVideoDimensions){0};
        if(!f||!PSCardSharedFormatFits(size.width,size.height,CMFormatDescriptionGetMediaSubType(f))||
           !PSCardRateIs60(device.activeVideoMinFrameDuration,device.activeVideoMaxFrameDuration)){
            [self fail:@"采集卡正被其他应用占用。请先停止 OBS 等应用中的采集预览，再点播放。"];return;
        }
    }
    _device=device;
    _session=[AVCaptureSession new];
    __weak PSCardInput *weak=self;
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    _errorObserver=[nc addObserverForName:AVCaptureSessionRuntimeErrorNotification object:_session queue:nil
        usingBlock:^(NSNotification *n){[weak fail:audio?@"采集卡音频中断。":@"采集卡画面中断，请检查 USB 和 HDMI 连接。"];}];
    _disconnectObserver=[nc addObserverForName:AVCaptureDeviceWasDisconnectedNotification object:device queue:nil
        usingBlock:^(NSNotification *n){[weak fail:audio?@"采集卡音频设备已断开。":@"采集卡已断开。"];}];
    AVCaptureDeviceInput *input=[AVCaptureDeviceInput deviceInputWithDevice:device error:nil];
    if(!input||![_session canAddInput:input]){[self fail:@"无法打开采集卡输入。"];return;}
    @try {
        [_session beginConfiguration];
        [_session addInput:input];
        NSString *issue=[self configure:_session device:device];
        [_session commitConfiguration];
        if(issue){[self fail:issue];return;}
        if(self.cancelled)return;
        [_session startRunning];
    } @catch(NSException *ex){
        [self fail:audio?@"采集卡不支持所选声音格式。":@"无法切至 1080p60，请检查采集卡连接和 USB 带宽。"];return;
    }
    if(self.cancelled)return;
    if(!_session.running){[self fail:@"采集卡未能启动。"];return;}
    [self started:device];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        PSCardInput *s=weak;
        if(s&&!s.cancelled&&!atomic_load(&s->_seen))[s fail:audio?@"请检查 PS5 的 HDMI 声音输出。":@"未收到稳定画面。请确认 PS5 已开机，HDMI 线接在采集卡的 HDMI IN，再点播放。"];
    });
}
- (NSString *)configure:(AVCaptureSession *)session device:(AVCaptureDevice *)device{return @"无法配置输入。";}
- (void)started:(AVCaptureDevice *)device{(void)device;}
- (void)detach{}
- (void)stop{
    NSAssert(NSThread.isMainThread,@"main queue only");
    if(atomic_exchange(&_cancelled,true))return;
    _ready=nil;_failure=nil;
    dispatch_async(lifecycle(),^{@autoreleasepool{
        NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
        if(self->_errorObserver)[nc removeObserver:self->_errorObserver];
        if(self->_disconnectObserver)[nc removeObserver:self->_disconnectObserver];
        self->_errorObserver=self->_disconnectObserver=nil;
        [self detach];
        [self->_session stopRunning];
        self->_session=nil;self->_device=nil;
    }});
}
@end

@interface PSCard () <AVCaptureVideoDataOutputSampleBufferDelegate>
@end
@implementation PSCard{
    AVCaptureVideoDataOutput *_video;
    PSGapMeter _gaps;
    atomic_uint_fast64_t _count,_dropped,_invalid,_native,_stamped,_totalUS;
    double _previous;
    BOOL _break;
    unsigned _bad;
    CMTime _period;
    PSCardWarmup _gate;
    atomic_bool _rateChecked;
    atomic_uint _sourceHeight;
}
- (NSString *)configure:(AVCaptureSession *)session device:(AVCaptureDevice *)device{
    AVCaptureDeviceFormat *choice=nil;
    CMTime period=kCMTimeInvalid;
    if(!_sharing)for(AVCaptureDeviceFormat *f in device.formats){
        CMVideoDimensions size=CMVideoFormatDescriptionGetDimensions(f.formatDescription);
        FourCharCode fmt=CMFormatDescriptionGetMediaSubType(f.formatDescription);
        for(AVFrameRateRange *rate in f.videoSupportedFrameRateRanges){
            // A UVC mode advertised as 60 may actually be 60.00024. Keep
            // the driver's rational interval instead of rounding to 1/60.
            double fps=rate.maxFrameRate;
            if(!PSCardFormatFits(size.width,size.height,fmt,fps))continue;
            choice=f;period=rate.minFrameDuration;break;
        }
        if(choice)break;
    }
    if(!_sharing && (!choice||!CMTIME_IS_NUMERIC(period)))return @"未找到 1080p60 NV12 模式，请检查 USB 连接。";
    _period=period;
    _video=[AVCaptureVideoDataOutput new];
    _video.alwaysDiscardsLateVideoFrames=YES;
    if(![session canAddOutput:_video])return @"无法添加采集卡画面输出。";
    [session addOutput:_video];
    if(!_sharing){
        if(PSCardAlreadyRunning(device))return @"采集卡正在切换输入，请稍后重试。";
        if(![device lockForConfiguration:nil])return @"采集卡正忙，暂时无法设置视频格式。";
        @try{
            device.activeFormat=choice;
            device.activeVideoMinFrameDuration=period;
            device.activeVideoMaxFrameDuration=period;
        }@finally{[device unlockForConfiguration];}
    }
    _video.videoSettings=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
    [_video setSampleBufferDelegate:self queue:_samples];
    return nil;
}
- (void)verifyPeriod:(AVCaptureDevice *)device final:(BOOL)final{
    if(self.cancelled)return;
    // Changing UVC formats can restore the device's 25 Hz default as the
    // session starts. Re-read the hardware AFTER startRunning returns.
    @try{
        if(!_sharing&&!atomic_load(&_seen)&&!PSCardRateIs60(device.activeVideoMinFrameDuration,device.activeVideoMaxFrameDuration)){
            if([device lockForConfiguration:nil]){
                @try{
                    CMVideoFormatDescriptionRef fmt=device.activeFormat.formatDescription;
                    CMVideoDimensions size=CMVideoFormatDescriptionGetDimensions(fmt);
                    if(PSCardFormatFits(size.width,size.height,CMFormatDescriptionGetMediaSubType(fmt),60)){
                        device.activeVideoMinFrameDuration=_period;
                        device.activeVideoMaxFrameDuration=_period;
                    }
                }@finally{[device unlockForConfiguration];}
            }
        }
        if(PSCardRateIs60(device.activeVideoMinFrameDuration,device.activeVideoMaxFrameDuration)){
            atomic_store(&_rateChecked,true);return;
        }
    }@catch(NSException *ex){ /* limited retry during device negotiation */ }
    if(final)[self fail:_sharing?@"共享输入未保持在 60 Hz，已停止采集。":@"采集卡未能锁定 1080p60，请检查 USB 连接。"];
}
- (void)started:(AVCaptureDevice *)device{
    [self verifyPeriod:device final:NO];
    __weak PSCard *weak=self;
    for(int ms=300;ms<=900;ms+=600){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,ms*NSEC_PER_MSEC),lifecycle(),^{
            [weak verifyPeriod:device final:ms==900];
        });
    }
}
- (void)detach{
    [_video setSampleBufferDelegate:nil queue:NULL];
    self.output=nil;_video=nil;
}
- (PSCardStats)stats{
    uint64_t n=atomic_load(&_stamped);
    return (PSCardStats){atomic_load(&_count),atomic_load(&_dropped),atomic_load(&_invalid),atomic_load(&_native),
        n,n?atomic_load(&_totalUS)/(1e3*n):0.,PSGaps(&_gaps,CACurrentMediaTime()),atomic_load(&_sourceHeight)};
}
- (void)captureOutput:(AVCaptureOutput *)o didDropSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c{
    atomic_fetch_add(&_dropped,1);_break=YES;
}
- (void)captureOutput:(AVCaptureOutput *)o didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c{
    const double now=CACurrentMediaTime();
    if(self.cancelled)return;
    CVPixelBufferRef image=CMSampleBufferDataIsReady(b)?CMSampleBufferGetImageBuffer(b):NULL;
    if(!PSCardPictureValid(image)){
        atomic_fetch_add(&_invalid,1);_break=YES;
        if(++_bad>=6)[self fail:@"采集卡没有提供 1080p 或 4K NV12 画面。"];return;
    }
    _bad=0;
    unsigned height=(unsigned)CVPixelBufferGetHeight(image);
    unsigned last=atomic_exchange(&_sourceHeight,height);
    if(last&&last!=height)_break=YES;
    if(_samples && (!atomic_load(&_rateChecked)||!PSCardCanPresent(&_gate,now)))return;
    PSMarkTime(&_gaps,now);atomic_fetch_add(&_count,1);
    if(CVPixelBufferGetIOSurface(image))atomic_fetch_add(&_native,1);
    // This is a format diagnostic, not an estimate of HDMI latency. The
    // presentation timestamps for this video-only session use the host clock.
    CMTime pts=CMSampleBufferGetPresentationTimeStamp(b);
    if(CMTIME_IS_NUMERIC(pts)){
        double age=now-CMTimeGetSeconds(pts);
        if(age>=0. && age<1.0){atomic_fetch_add(&_totalUS,(uint64_t)llround(age*1e6));atomic_fetch_add(&_stamped,1);}
    }
    BOOL reset=_break || !_previous || now-_previous>.050;
    _previous=now;_break=NO;
    [self sampleReady];
    PSFrameConsumer output=self.output;
    if(output)output(image,now,reset);
}
@end

@interface PSCardSound () <AVCaptureAudioDataOutputSampleBufferDelegate>
@end
@implementation PSCardSound{
    AVCaptureAudioDataOutput *_pcm;
    BOOL _configured;
}
- (instancetype)init{
    if((self=[super init]))_audio=[PSAudio new];
    return self;
}
- (BOOL)isSound{return YES;}
- (NSString *)configure:(AVCaptureSession *)session device:(AVCaptureDevice *)device{
    _pcm=[AVCaptureAudioDataOutput new];
    if(![session canAddOutput:_pcm])return @"无法打开采集卡声音。";
    [session addOutput:_pcm];
    _pcm.audioSettings=@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVSampleRateKey:@48000,
        AVNumberOfChannelsKey:@2,AVLinearPCMBitDepthKey:@16,AVLinearPCMIsFloatKey:@NO,
        AVLinearPCMIsBigEndianKey:@NO,AVLinearPCMIsNonInterleaved:@NO};
    __weak PSCardSound *weak=self;
    _audio.failure=^(OSStatus err){[weak fail:@"无法播放采集卡声音，请检查系统输出设备。"];};
    [_pcm setSampleBufferDelegate:self queue:_samples];
    return nil;
}
- (void)detach{
    [_pcm setSampleBufferDelegate:nil queue:NULL];
    [_audio stop];_pcm=nil;
}
- (void)captureOutput:(AVCaptureOutput *)o didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c{
    if(self.cancelled||!CMSampleBufferDataIsReady(b))return;
    CMAudioFormatDescriptionRef fmt=CMSampleBufferGetFormatDescription(b);
    const AudioStreamBasicDescription *a=fmt?CMAudioFormatDescriptionGetStreamBasicDescription(fmt):NULL;
    if(!a||a->mSampleRate!=48000||a->mFormatID!=kAudioFormatLinearPCM||a->mBytesPerFrame!=4||
       a->mBitsPerChannel!=16||a->mChannelsPerFrame!=2||!(a->mFormatFlags&kAudioFormatFlagIsSignedInteger)||
       (a->mFormatFlags&(kAudioFormatFlagIsNonInterleaved|kAudioFormatFlagIsBigEndian|kAudioFormatFlagIsFloat))){
        [self fail:@"采集卡没有提供支持的 48 kHz 立体声。"];return;
    }
    CMItemCount n=CMSampleBufferGetNumSamples(b);
    if(n<=0||n>PS_AUDIO_CAPACITY)return;
    CMBlockBufferRef hold=NULL;
    AudioBufferList list={0};
    OSStatus rc=CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(b,NULL,&list,sizeof(list),
        NULL,NULL,kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,&hold);
    if(!rc&&list.mNumberBuffers==1&&list.mBuffers[0].mData&&list.mBuffers[0].mDataByteSize>=4*n){
        if(!_configured){[_audio prepareChannels:2 rate:48000];_configured=YES;}
        [_audio append:list.mBuffers[0].mData frames:(size_t)n];
        [self sampleReady];
    }
    if(hold)CFRelease(hold);
}
@end
