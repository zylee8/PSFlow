#import "PSPipeline.h"
#import "PSMotion.h"
#import "PSCadence.h"

@implementation PSPipeline {
    PSRenderer *_renderer;
    PSMotion *_motion;
    id _previous;
    double _lastTime;
    PSLumaGrid _luma;
    BOOL _hasSamples,_previousBlack,_cut;
}
- (instancetype)initWithRenderer:(PSRenderer *)renderer {
    if (!(self=[super init])) return nil;
    _renderer=renderer;
    return self;
}
- (void)reset {
    _previous=nil;_hasSamples=NO;_previousBlack=NO;_lastTime=0;_lastCost=0;
    _lastChange=0;_black=NO;_cut=NO;
}
- (void)configureWidth:(int)width output:(int)output interpolate:(BOOL)interpolate {
    [self reset];
    _width=width; _output=output?:width;
    [_renderer setOutputWidth:_output height:_output*9/16 useFX:(output>width)];
    _warning=nil;
    if(interpolate && !_motion)_motion=[[PSMotion alloc]initWithDevice:_renderer.device];
    if(!interpolate)[_motion discardSurfaces];
    _interpolating=interpolate && _motion!=nil;
    if(interpolate && !_motion)_warning=@"自动补帧不可用，正在直出原帧。";
}
// Sparse luma protects fades and cuts. Never interpolate into or out of black.
- (BOOL)scan:(CVPixelBufferRef)source luma:(const PSLumaGrid *)samples {
    PSLumaGrid local;
    if(!samples){
        if(CVPixelBufferLockBaseAddress(source,kCVPixelBufferLock_ReadOnly)!=0)return NO;
        const uint8_t *p=CVPixelBufferGetBaseAddressOfPlane(source,0);
        if(p)PSReadLuma(&local,p,CVPixelBufferGetBytesPerRowOfPlane(source,0),_width,_width*9/16);
        CVPixelBufferUnlockBaseAddress(source,kCVPixelBufferLock_ReadOnly);
        if(!p)return NO;
        samples=&local;
    }
    int sum=0,bright=0,widespread=0;
    for(int i=0;i<PSLumaCount;i++){
        uint8_t value=samples->values[i];
        int delta=abs((int)value-_luma.values[i]);
        sum+=delta;bright+=value>27;widespread+=delta>=12;
    }
    double change=_hasSamples?sum/(double)PSLumaCount:0;
    // Preserve the hard cut guard. A smaller but sudden, frame-wide jump
    // (flash or menu transition) should not drag one scene into the next.
    _cut=change>=48 || (change>=28 && change-_lastChange>=20 && widespread*5>=PSLumaCount*4);
    _luma=*samples;_black=bright<2;_lastChange=change;_hasSamples=YES;
    return YES;
}
- (NSArray *)process:(CVPixelBufferRef)source time:(double)time {
    return [self process:source time:time inserts:1];
}
- (NSArray *)process:(CVPixelBufferRef)source time:(double)time inserts:(int)inserts {
    return [self process:source time:time inserts:inserts luma:NULL ready:nil];
}
- (NSArray *)process:(CVPixelBufferRef)source time:(double)time inserts:(int)inserts luma:(const PSLumaGrid *)luma
              ready:(void (^)(BOOL,double))ready {
    _lastCost=0;
    if(!source || CVPixelBufferGetPixelFormatType(source)!='420v' || CVPixelBufferGetWidth(source)!=(size_t)_width ||
       CVPixelBufferGetHeight(source)!=(size_t)_width*9/16){[self reset];return @[];}
    id original=(__bridge id)source;
    // A negative request is a direct path: no luma read, resize or GPU estimator.
    if(!_interpolating||inserts<0){if(_previous)[self reset];return @[original];}
    double start=CACurrentMediaTime();
    if(![self scan:source luma:luma]){[self reset];return @[original];}
    BOOL continuous=_previous&&time>_lastTime&&time-_lastTime<.075&&time-_lastTime>.012&&
                    !_cut&&!_black&&!_previousBlack;
    _lastTime=time;_previousBlack=_black;
    id prior=_previous; _previous=original;
    if(!continuous||!inserts)return @[original];
    NSArray *middle=[_motion intermediatesFrom:(__bridge CVPixelBufferRef)prior to:source
                                      count:MIN(inserts,PSMaxInserts) ready:ready];
    if(!ready)_lastCost=(CACurrentMediaTime()-start)*1000;
    if(!middle.count){_warning=@"补帧暂时不可用，正在直出原帧。";return @[original];}
    _warning=nil;
    return [middle arrayByAddingObject:original];
}
@end
