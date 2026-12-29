#import "PSDecoder.h"
#import <QuartzCore/QuartzCore.h>
#import <VideoToolbox/VideoToolbox.h>
#import <stdatomic.h>

#include "PSAccessUnit.h"

@interface PSDecoder ()
@property(atomic,readwrite) BOOL hardware;
@property(atomic,readwrite) BOOL hevc;
@end
@implementation PSDecoder {
    VTDecompressionSessionRef _session;
    CMVideoFormatDescriptionRef _format;
    NSData *_sets[3]; // H.264 SPS/PPS; HEVC VPS/SPS/PPS.
    BOOL _changed, _resetOnPicture;
    int _fps;
    int64_t _stamp;
    atomic_ulong _decodedCount,_failureCount,_below1080;
    PSGapMeter _inputMeter,_decodeMeter;
    atomic_bool _asyncError;
    int _consecutiveErrors;
}
- (instancetype)initWithHEVC:(BOOL)hevc fps:(int)fps {
    if(!(self=[super init]))return nil;
    _hevc=hevc; _fps=fps==60?60:30;
    return self;
}
- (NSUInteger)decoded {return atomic_load(&_decodedCount);}
- (NSUInteger)failures {return atomic_load(&_failureCount);}
- (NSUInteger)below1080{return atomic_load(&_below1080);}
- (PSGapStats)inputGaps{return PSGaps(&_inputMeter,CACurrentMediaTime());}
- (PSGapStats)decodeGaps{return PSGaps(&_decodeMeter,CACurrentMediaTime());}
- (void)drain {
    if(_session)VTDecompressionSessionWaitForAsynchronousFrames(_session);
}
- (void)tearDown {
    if(_session){
        [self drain];VTDecompressionSessionInvalidate(_session);CFRelease(_session);_session=NULL;
    }
    if(_format){CFRelease(_format);_format=NULL;}
    self.hardware=NO;
}
- (void)close {
    @synchronized(self){
        [self tearDown];
        for(int i=0;i<3;i++)_sets[i]=nil;
        _changed=NO;_resetOnPicture=YES;
    }
}
- (void)dealloc {
    if(_session){VTDecompressionSessionInvalidate(_session);CFRelease(_session);}
    if(_format)CFRelease(_format);
}
- (void)error:(OSStatus)e {
    atomic_fetch_add(&_failureCount,1);
    void (^f)(OSStatus)=self.onFailure;
    // Recovery must hear every failure. The UI rate-limits its own warning.
    if(f)f(e);
}
- (OSStatus)setup {
    int n=_hevc?3:2;
    const uint8_t *data[3]={0}; size_t lens[3]={0};
    for(int i=0;i<n;i++){
        if(!_sets[i].length)return kVTVideoDecoderBadDataErr;
        data[i]=_sets[i].bytes; lens[i]=_sets[i].length;
    }
    CMVideoFormatDescriptionRef fresh=NULL;
    OSStatus rc=_hevc ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(kCFAllocatorDefault,n,data,lens,4,NULL,&fresh):
        CMVideoFormatDescriptionCreateFromH264ParameterSets(kCFAllocatorDefault,n,data,lens,4,&fresh);
    if(rc || !fresh)return rc?:kVTVideoDecoderBadDataErr;
    CMVideoDimensions dim=CMVideoFormatDescriptionGetDimensions(fresh);
    if(dim.width<160 || dim.width>4096 || dim.height<90 || dim.height>2304){
        CFRelease(fresh);return kVTVideoDecoderUnsupportedDataFormatErr;
    }
    [self tearDown];_format=fresh;
    NSDictionary *spec=@{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder:@YES};
    NSDictionary *attrs=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
       (id)kCVPixelBufferIOSurfacePropertiesKey:@{},(id)kCVPixelBufferMetalCompatibilityKey:@YES};
    rc=VTDecompressionSessionCreate(NULL,_format,(__bridge CFDictionaryRef)spec,(__bridge CFDictionaryRef)attrs,NULL,&_session);
    if(rc)return rc;
    VTSessionSetProperty(_session,kVTDecompressionPropertyKey_RealTime,kCFBooleanTrue);
    CFTypeRef hardware=NULL;
    if(!VTSessionCopyProperty(_session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,NULL,&hardware) && hardware){
        self.hardware=CFEqual(hardware,kCFBooleanTrue);CFRelease(hardware);
    }
    _changed=NO;_resetOnPicture=YES;_consecutiveErrors=0;
    return noErr;
}
- (void)selectCodec:(BOOL)hevc {
    if(hevc==_hevc)return;
    self.hevc=hevc;for(int i=0;i<3;i++)_sets[i]=nil;
    _changed=YES;
}
- (BOOL)push:(const uint8_t *)data length:(size_t)length receivedAt:(double)time missing:(int)missing{
    @synchronized(self){
        PSNALList slices;
        PSAccessUnit unit;
        if(!PSParseNALs(&slices,data,length) ||
           !PSClassifyNALs(&unit,&slices,data,_hevc,!_session)){
            _resetOnPicture=YES;[self error:kVTVideoDecoderBadDataErr];return NO;
        }
        [self selectCodec:unit.hevc];
        for(int i=0;i<3;i++){
            PSNAL set=unit.sets[i];
            if(!set.size)continue;
            const uint8_t *bytes=data+set.offset;
            NSData *previous=_sets[i]; // May be empty after a codec change.
            if(!previous || previous.length!=set.size || memcmp(previous.bytes,bytes,set.size)){
                _sets[i]=[NSData dataWithBytes:bytes length:set.size];
                _changed=YES;
            }
        }
        if(!slices.count)return YES;
        PSMarkTime(&_inputMeter,time);
        if(atomic_exchange(&_asyncError,false)){
            _resetOnPicture=YES;
            if(++_consecutiveErrors>=3)_changed=YES;
        }else _consecutiveErrors=0;
        if(_changed || !_session){
            OSStatus rc=[self setup];
            if(rc){[self error:rc];return NO;}
        }
        CMBlockBufferRef bb=NULL;
        CMSampleBufferRef sample=NULL;
        // One owned allocation. Borrowing the compressed buffer would be
        // unsafe after returning to Chiaki while VT still reads the sample.
        size_t size=unit.bytes,contiguous=0;
        char *destination=NULL;
        OSStatus rc=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,size,kCFAllocatorDefault,NULL,
                         0,size,kCMBlockBufferAssureMemoryNowFlag,&bb);
        if(!rc)rc=CMBlockBufferGetDataPointer(bb,0,&contiguous,NULL,&destination);
        if(!rc && (!destination || contiguous<size))rc=kCMBlockBufferBlockAllocationFailedErr;
        if(!rc)PSPackSlices((uint8_t *)destination,data,&slices);
        _stamp+=1+MIN(MAX(missing,0),30);
        CMSampleTimingInfo timing={CMTimeMake(1,_fps),CMTimeMake(_stamp,_fps),kCMTimeInvalid};
        if(!rc)rc=CMSampleBufferCreateReady(NULL,bb,_format,1,1,&timing,1,&size,&sample);
        if(bb)CFRelease(bb);
        if(rc || !sample){_resetOnPicture=YES;[self error:rc?:kVTVideoDecoderBadDataErr];return NO;}
        BOOL reset=_resetOnPicture || missing>0; _resetOnPicture=NO;
        __weak PSDecoder *weak=self;
        VTDecodeInfoFlags flags=0;
        rc=VTDecompressionSessionDecodeFrameWithOutputHandler(_session,sample,kVTDecodeFrame_EnableAsynchronousDecompression,&flags,
            ^(OSStatus status,VTDecodeInfoFlags infoFlags,CVImageBufferRef frame,CMTime pts,CMTime duration){
            @autoreleasepool {
                PSDecoder *strong=weak;if(!strong)return;
                if(status || (infoFlags&kVTDecodeInfo_FrameDropped) || !frame || CVPixelBufferGetPixelFormatType(frame)!='420v'){
                    atomic_store(&strong->_asyncError,true);
                    [strong error:status?:kVTVideoDecoderBadDataErr];return;
                }
                PSMarkTime(&strong->_decodeMeter,CACurrentMediaTime());
                if(CVPixelBufferGetWidth(frame)<1920)atomic_fetch_add(&strong->_below1080,1);
                atomic_fetch_add(&strong->_decodedCount,1);
                PSFrameConsumer output=strong.output;
                if(output)output(frame,time,reset);
            }
        });
        CFRelease(sample);
        if(rc){
            [self error:rc];_resetOnPicture=YES;
            if(rc==kVTInvalidSessionErr || rc==kVTVideoDecoderMalfunctionErr)_changed=YES;
            return NO;
        }
        // A synchronous drop cannot be a usable reference for libchiaki.
        // Do not report a second error if VT also invoked the output block.
        if(flags&kVTDecodeInfo_FrameDropped){_resetOnPicture=YES;return NO;}
        return YES;
    }
}
@end
