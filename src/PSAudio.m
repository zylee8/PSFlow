#import "PSAudio.h"
#import <QuartzCore/QuartzCore.h>

void PSRingWrite(PSRing *r,const int16_t *pcm,size_t frames,unsigned channels) {
    if(!r||!pcm||!frames||frames>PS_AUDIO_CAPACITY || !(channels==1||channels==2))return;
    uint64_t h=atomic_load_explicit(&r->head,memory_order_relaxed);
    uint64_t t=atomic_load_explicit(&r->tail,memory_order_acquire);
    if(h-t+frames>PS_AUDIO_CAPACITY){
        atomic_fetch_add(&r->overruns,1);atomic_fetch_add(&r->discarded,frames);return;
    }
    for(size_t j=0;j<frames;j++){
        size_t i=((h+j)&(PS_AUDIO_CAPACITY-1))*2;
        r->samples[i]=pcm[channels*j];
        r->samples[i+1]=pcm[channels*j+channels-1];
    }
    atomic_store_explicit(&r->head,h+frames,memory_order_release);
}
static inline void missingAudio(PSRing *r,unsigned frames){
    if(!r->started)return;
    if(!r->gap)atomic_fetch_add(&r->underruns,1);
    r->gap+=frames;
    atomic_fetch_add(&r->silence,frames);
    PSMaxCounter(&r->longestSilence,r->gap);
}
void PSRingRender(PSRing *r,float *left,float *right,unsigned frames){
    memset(left,0,frames*sizeof(float));memset(right,0,frames*sizeof(float));
    uint64_t head=atomic_load_explicit(&r->head,memory_order_acquire);
    uint64_t t=atomic_load_explicit(&r->tail,memory_order_relaxed);
    uint64_t available=head-t;
    unsigned target=atomic_load_explicit(&r->targetFrames,memory_order_relaxed);
    bool suppressed=atomic_load_explicit(&r->suppress,memory_order_relaxed);
    if(atomic_load_explicit(&r->compare,memory_order_relaxed)){
        PSReferenceRender(&r->reference,head,frames,target,suppressed,PS_AUDIO_CAPACITY);
    }
    if(suppressed){
        atomic_store(&r->tail,head);atomic_store(&r->ready,false);
        r->started=r->recover=false;r->gap=r->reserve=0;
        r->window=r->credit=r->fadeIn=0;return;
    }
    // The PS5 sends 48 kHz audio. Start with 30 ms for native video. During
    // burst delivery, keep the catch-up PCM instead of deleting every block
    // over 50 ms. Bound the backlog and immediately resync after long pauses.
    unsigned goal=MAX(target,r->reserve),refill=MAX(frames,goal);
    if(!atomic_load(&r->ready) && available<refill){missingAudio(r,frames);return;}
    atomic_store(&r->ready,true);
    const unsigned hard=MAX(refill,7680U);
    if(available>hard){
        unsigned keep=r->started && r->gap<12000?MAX(refill,6720U):refill;
        atomic_fetch_add(&r->discarded,available-keep);
        t=head-keep;available=keep;
        r->fadeIn=48;r->recover=false;r->window=r->credit=0;
    }
    unsigned n=(unsigned)MIN(available,frames);
    // Measure the low-water mark over two seconds, including the valleys
    // between bursts. Only shrink a sustained excess. No locks, allocation or
    // calls to Objective-C in this code path. Maximum rate correction is 0.625%.
    unsigned low=(unsigned)available-n;
    if(!r->window||low<r->minimum)r->minimum=low;
    r->window+=frames;
    if(r->window>=96000){
        r->recover=r->minimum>target;
        if(!r->recover)r->credit=0;
        r->window=0;
    }
    unsigned extra=0;
    if(r->recover&&low>target){
        r->credit+=n;extra=MIN(low-target,r->credit/160);
        r->credit%=160;
    }
    float scale=atomic_load_explicit(&r->gain,memory_order_relaxed)/(1000.f*32768.f);
    if(!extra){
        for(unsigned j=0;j<n;j++){
            size_t i=((t+j)&(PS_AUDIO_CAPACITY-1))*2;
            left[j]=scale*r->samples[i];right[j]=scale*r->samples[i+1];
        }
    }else{
        // A small, continuous resampling adjustment avoids periodically
        // discarding an audible chunk. Both channels share the same phase.
        for(unsigned j=0;j<n;j++){
            unsigned phase=j*extra;
            size_t i=((t+j+phase/n)&(PS_AUDIO_CAPACITY-1))*2;
            size_t k=(i+2)&(2*PS_AUDIO_CAPACITY-1);
            float mix=(float)(phase%n)/n;
            left[j]=scale*(r->samples[i]+mix*(r->samples[k]-r->samples[i]));
            right[j]=scale*(r->samples[i+1]+mix*(r->samples[k+1]-r->samples[i+1]));
        }
        atomic_fetch_add(&r->resampled,extra);
    }
    for(unsigned j=0;j<n&&r->fadeIn;j++){
        float v=(49-r->fadeIn)/48.f;
        left[j]*=v;right[j]*=v;r->fadeIn--;
    }
    atomic_store_explicit(&r->tail,t+n+extra,memory_order_release);
    if(n){r->started=true;r->gap=0;atomic_fetch_add(&r->played,n);}
    if(n<frames){
        for(unsigned j=0;j<MIN(n,48U);j++){
            float v=j/48.f;left[n-1-j]*=v;right[n-1-j]*=v;
        }
        missingAudio(r,frames-n);
        r->reserve=MIN(2400U,goal+480U);
        r->recover=false;r->credit=r->window=0;r->fadeIn=48;
        atomic_store(&r->ready,false);
    }
}
static OSStatus Pull(void *user, AudioUnitRenderActionFlags *flags,const AudioTimeStamp *stamp,
                     UInt32 bus, UInt32 count,AudioBufferList *io){
    if(!io||io->mNumberBuffers<2||!io->mBuffers[0].mData||!io->mBuffers[1].mData ||
       io->mBuffers[0].mDataByteSize<count*sizeof(float)||io->mBuffers[1].mDataByteSize<count*sizeof(float))
        return kAudio_ParamError;
    PSRing *ring=user;
    if(atomic_load_explicit(&ring->compare,memory_order_relaxed)){
        bool valid=stamp&&(stamp->mFlags&kAudioTimeStampSampleTimeValid);
        PSMarkOutputClock(&ring->outputClock,valid,valid?stamp->mSampleTime:0,count);
    }
    PSRingRender(ring,io->mBuffers[0].mData,io->mBuffers[1].mData,count);
    return noErr;
}
@implementation PSAudio {
    PSRing *_ring;
    AudioUnit _unit;
    dispatch_queue_t _audio;
    atomic_uint _channels,_rate;
    atomic_bool _ended;
    PSGapMeter _arrival;
}
- (instancetype)init {
    if(!(self=[super init]))return nil;
    _ring=calloc(1,sizeof(PSRing));if(!_ring)return nil;
    atomic_store(&_ring->gain,800);atomic_store(&_ring->targetFrames,1440);
    _audio=dispatch_queue_create("local.psflow.audio",DISPATCH_QUEUE_SERIAL);
    return self;
}
- (void)dealloc{[self stopUnit];free(_ring);}
#ifdef PSFLOW_LOOPBACK_TEST
- (uint64_t)testConsumedFrames{return atomic_load(&_ring->tail);}
#endif
- (uint64_t)receivedFrames{return atomic_load(&_ring->head);}
- (void)enablePlayoutComparison{atomic_store(&_ring->compare,true);}
- (PSAudioStats)stats{
    uint64_t tail=atomic_load(&_ring->tail),head=atomic_load(&_ring->head);
    return (PSAudioStats){atomic_load(&_ring->played),atomic_load(&_ring->underruns),
        atomic_load(&_ring->silence),atomic_load(&_ring->longestSilence),atomic_load(&_ring->discarded),
        atomic_load(&_ring->overruns),atomic_load(&_rate),PSGaps(&_arrival,CACurrentMediaTime()),head>=tail?head-tail:0,atomic_load(&_ring->resampled),
        atomic_load(&_ring->reference.played),atomic_load(&_ring->reference.padded),
        atomic_load(&_ring->reference.invalid)||atomic_load(&_ring->overruns)>0,
        atomic_load(&_ring->outputClock.callbacks),atomic_load(&_ring->outputClock.stamped),
        atomic_load(&_ring->outputClock.discontinuities)};
}
- (float)volume{return atomic_load(&_ring->gain)/1000.f;}
- (void)setVolume:(float)volume{atomic_store(&_ring->gain,(int)lround(fmax(0,fmin(1,volume))*1000));}
- (BOOL)interpolating{return atomic_load(&_ring->targetFrames)>1440;}
- (void)setInterpolating:(BOOL)on{atomic_store(&_ring->targetFrames,on?1920:1440);}
- (BOOL)suspended{return atomic_load(&_ring->suppress);}
- (void)setSuspended:(BOOL)suspended{atomic_store(&_ring->suppress,suspended);}
- (void)stopUnit{
    if(_unit){AudioOutputUnitStop(_unit);AudioUnitUninitialize(_unit);
        AudioComponentInstanceDispose(_unit);_unit=NULL;}
}
- (OSStatus)openUnit:(uint32_t)rate {
    [self stopUnit];
    AudioComponentDescription desc={.componentType=kAudioUnitType_Output,
        .componentSubType=kAudioUnitSubType_DefaultOutput,.componentManufacturer=kAudioUnitManufacturer_Apple};
    AudioComponent c=AudioComponentFindNext(NULL,&desc);
    if(!c)return kAudioUnitErr_Uninitialized;
    OSStatus rc=AudioComponentInstanceNew(c,&_unit);
    if(rc)return rc;
    AudioStreamBasicDescription stream={.mSampleRate=rate,.mFormatID=kAudioFormatLinearPCM,
        .mFormatFlags=kAudioFormatFlagsNativeFloatPacked|kAudioFormatFlagIsNonInterleaved,
        .mFramesPerPacket=1,.mBytesPerPacket=4,.mBytesPerFrame=4,.mBitsPerChannel=32,.mChannelsPerFrame=2};
    AURenderCallbackStruct cb={Pull,_ring};
    rc=AudioUnitSetProperty(_unit,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&stream,sizeof(stream));
    if(!rc)rc=AudioUnitSetProperty(_unit,kAudioUnitProperty_SetRenderCallback,kAudioUnitScope_Input,0,&cb,sizeof(cb));
    if(!rc)rc=AudioUnitInitialize(_unit);
    if(!rc)rc=AudioOutputUnitStart(_unit);
    if(rc)[self stopUnit];
    return rc;
}
- (void)prepareChannels:(uint32_t)channels rate:(uint32_t)rate{
    if(atomic_load(&_ended))return;
    if((channels!=1 && channels!=2)||rate<8000||rate>96000){
        void (^cb)(OSStatus)=self.failure;
        if(cb)cb(kAudioUnitErr_FormatNotSupported);return;
    }
    atomic_store(&_channels,channels);
    uint32_t last=atomic_exchange(&_rate,rate);
    dispatch_async(_audio,^{
        if(atomic_load(&self->_ended)||(last==rate && self->_unit))return;
        OSStatus status=[self openUnit:rate];
        void (^cb)(OSStatus)=self.failure;
        if(status && cb)cb(status);
    });
}
- (void)append:(const int16_t *)pcm frames:(size_t)n{
    if(!atomic_load(&_ended)&&pcm&&n){
        PSMarkTime(&_arrival,CACurrentMediaTime());
        PSRingWrite(_ring,pcm,n,atomic_load(&_channels));
    }
}
- (void)stop{
    if(atomic_exchange(&_ended,true))return;
    atomic_store(&_ring->suppress,true);
    dispatch_sync(_audio,^{[self stopUnit];});
}
@end
