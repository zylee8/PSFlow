// This test embeds the player implementation in its own translation unit.
// It can hold and release a motion completion at exactly the required point
// without adding test selectors or extra synchronization to the shipped app.
#import "PSPlayer.m"
#define CHECK(c) do{if(!(c)){fprintf(stderr,"Deadline failure at %d: %s\n",__LINE__,#c);exit(1);}}while(0)

@interface DelayedPipeline : PSPipeline
@property(nonatomic,copy) void (^releaseJob)(BOOL,double);
@end
@implementation DelayedPipeline
- (int)width{return 640;}
- (void)configureWidth:(int)w output:(int)o interpolate:(BOOL)want{[self reset];}
- (NSArray *)process:(CVPixelBufferRef)source time:(double)t inserts:(int)n luma:(const PSLumaGrid *)grid
               ready:(void (^)(BOOL,double))completion{
    id real=(__bridge id)source;
    if(n<=0)return @[real];
    CHECK(completion && !_releaseJob);
    self.releaseJob=completion;
    return @[@"generated",real];
}
@end

@interface InspectPlayer : PSPlayer
@end
@implementation InspectPlayer
- (void)presentNext{} // Keep the scheduled queue available for inspection.
- (void)still{}
@end

@implementation PSPlayer (TimingTest)
- (void)checkSharedInput:(CVPixelBufferRef)uhd{
    dispatch_sync(_q,^{
        id normalized=[self normalize:uhd width:1920];
        CVPixelBufferRef hd=(__bridge CVPixelBufferRef)normalized;
        CHECK(hd && hd!=uhd && CVPixelBufferGetIOSurface(hd));
        CHECK(CVPixelBufferGetWidth(hd)==1920 && CVPixelBufferGetHeight(hd)==1080 &&
              CVPixelBufferGetPixelFormatType(hd)=='420v');
        CHECK([self normalize:hd width:1920]==normalized);
    });
}
- (void)checkInvalidation:(CVPixelBufferRef)source{
    DelayedPipeline *pipe=[[DelayedPipeline alloc]initWithRenderer:nil];
    PSProfile *cfg=[PSProfile new];cfg.width=640;cfg.targetFPS=90;
    for(int mode=0;mode<=6;mode++){
        dispatch_sync(_q,^{
            [self resetSchedule];
            self->_source=Demo;
            self->_active=atomic_load(&self->_version);
            self->_pipeline=pipe;self->_mode=cfg;
            self.suspended=NO;
            [self render:source time:CACurrentMediaTime() plan:(PSFramePlan){.filling=true,.period=1./30.} urgent:NO];
            CHECK(pipe.releaseJob && self->_motionBusy && self->_pendingMotion);
            if(mode==0)self->_pendingMotion.expires=CACurrentMediaTime()-1;
            if(mode==1)[self setComparisonEnabled:YES];
            if(mode==2){PSProfile *p=[cfg copy];p.targetFPS=60;[self adjust:p];}
            if(mode==3)[self idle];
            if(mode==4)self.suspended=YES;
            if(mode==5)[self setDisplayLimit:60];
            if(mode==6){
                [self render:source time:CACurrentMediaTime() plan:(PSFramePlan){.filling=true,.period=1./30.} urgent:NO];
                CHECK(!self->_pendingMotion && self->_motionBusy);
            }
            pipe.releaseJob(YES,.001);
            pipe.releaseJob=nil;
        });
        dispatch_sync(_q,^{
            CHECK(!self->_motionBusy && !self->_pendingMotion);
            if(mode==0 || mode==6){
                // A replacement can preserve both originals if their
                // deadlines fit. Neither may carry the late synthetic image.
                CHECK(self->_scheduled.count>=1 && self->_scheduled.count<=(mode==6?2u:1u));
                for(PSQueuedPicture *picture in self->_scheduled)
                    CHECK(picture.original && picture.pixel==(__bridge id)source);
            }else CHECK(!self->_scheduled.count);
            self->_displayLimit=120;
        });
    }
}
@end
int main(void){@autoreleasepool{
    CVPixelBufferRef source=NULL;
    NSDictionary *attrs=@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{},(id)kCVPixelBufferMetalCompatibilityKey:@YES};
    CHECK(CVPixelBufferCreate(NULL,640,360,'420v',(__bridge CFDictionaryRef)attrs,&source)==kCVReturnSuccess);
    InspectPlayer *player=[[InspectPlayer alloc]initWithLayer:nil];
    CHECK(player);[player checkInvalidation:source];CVPixelBufferRelease(source);
    CVPixelBufferRef uhd=NULL;
    CHECK(CVPixelBufferCreate(NULL,3840,2160,'420v',(__bridge CFDictionaryRef)attrs,&uhd)==kCVReturnSuccess);
    [player checkSharedInput:uhd];CVPixelBufferRelease(uhd);
    puts("PASS UHD input to 1080p IOSurface using VideoToolbox and native 1080p passthrough");
    puts("PASS expired and late motion after A/B, target change, idle, suspension, refresh change and replacement");
}return 0;}
