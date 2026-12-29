#import "PSCard.h"
#import "PSRecentPlayback.h"
#import <QuartzCore/QuartzCore.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"Card test failed on line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
// No real capture session, device discovery or privacy prompts.
@interface PSCard(SampleTest)
- (void)captureOutput:(AVCaptureOutput *)o didOutputSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c;
- (void)captureOutput:(AVCaptureOutput *)o didDropSampleBuffer:(CMSampleBufferRef)b fromConnection:(AVCaptureConnection *)c;
@end
static CMSampleBufferRef sample(int width,int height,OSType type){
    CVPixelBufferRef image=NULL;CMVideoFormatDescriptionRef desc=NULL;CMSampleBufferRef buf=NULL;
    NSDictionary *attrs=@{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    CHECK(!CVPixelBufferCreate(NULL,width,height,type,(__bridge CFDictionaryRef)attrs,&image));
    CHECK(!CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&desc));
    CMSampleTimingInfo t={CMTimeMake(1,60),CMClockGetTime(CMClockGetHostTimeClock()),kCMTimeInvalid};
    CHECK(!CMSampleBufferCreateReadyWithImageBuffer(NULL,image,desc,&t,&buf));
    CFRelease(desc);CVPixelBufferRelease(image);return buf;
}
int main(void){@autoreleasepool{
    CHECK(PSIsGameCapture(@"UGREEN 25173",'usb ',AVCaptureDeviceTypeExternal,NO));
    CHECK(PSIsGameCapture(@"UGREEN 25173",'usb ',AVCaptureDeviceTypeMicrophone,YES));
    CHECK(!PSIsGameCapture(@"UGREEN 25173",'usb ',AVCaptureDeviceTypeBuiltInWideAngleCamera,NO));
    CHECK(!PSIsGameCapture(@"UGREEN 25173",'bltn',AVCaptureDeviceTypeMicrophone,YES));
    CHECK(!PSIsGameCapture(@"UGREEN 25173",'usb ',AVCaptureDeviceTypeExternal,YES));
    CHECK(!PSIsGameCapture(@"USB Camera",'usb ',AVCaptureDeviceTypeExternal,NO));
    CHECK(PSCardFormatFits(1920,1080,'420v',60.00024));
    CHECK(PSCardFormatFits(1920,1080,'420v',59.94));
    CHECK(!PSCardFormatFits(1920,1080,'420f',60));
    CHECK(!PSCardFormatFits(1920,1080,'420v',NAN));
    CHECK(!PSCardFormatFits(1920,1080,'420v',120));
    CHECK(!PSCardFormatFits(3840,2160,'420v',60));
    CHECK(PSCardSharedFormatFits(3840,2160,'420v'));
    CHECK(PSCardSharedFormatFits(1920,1080,'420v'));
    CHECK(!PSCardSharedFormatFits(3840,2160,'420f'));
    CHECK(!PSCardSharedFormatFits(3840,1080,'420v'));
    CHECK(!PSCardFormatFits(1920,1080,'420v',30));
    CMTime p=CMTimeMake(1000000,60000240);
    CHECK(PSCardRateIs60(p,p)&&PSCardRateIs60(CMTimeMake(1001,60000),p));
    CHECK(!PSCardRateIs60(CMTimeMake(1,25),p)&&!PSCardRateIs60(p,CMTimeMake(1,25)));
    CHECK(!PSCardRateIs60(kCMTimeInvalid,p));
    PSCardWarmup gate={0};
    for(int i=0;i<=24;i++)CHECK(!PSCardCanPresent(&gate,1+i/25.));
    for(int i=1;i<12;i++)CHECK(!PSCardCanPresent(&gate,1.96+i/60.));
    CHECK(PSCardCanPresent(&gate,2.16));
    CHECK(PSCardCanPresent(&gate,2.31)); // no streaming queue after warm-up
    PSCard *card=[PSCard new];
    CMSampleBufferRef good=sample(1920,1080,'420v'),wrong=sample(1280,720,'420v'),rgb=sample(1920,1080,'BGRA');
    CMSampleBufferRef uhd=sample(3840,2160,'420v');
    CHECK(PSCardPictureValid(CMSampleBufferGetImageBuffer(uhd)));
    CHECK(PSCardPictureValid(CMSampleBufferGetImageBuffer(good)));
    CHECK(!PSCardPictureValid(CMSampleBufferGetImageBuffer(wrong)));
    CHECK(!PSCardPictureValid(CMSampleBufferGetImageBuffer(rgb)));
    __block unsigned calls=0,resets=0;
    card.output=^(CVPixelBufferRef image,double now,BOOL reset){
        CHECK(now>0 && (image==CMSampleBufferGetImageBuffer(good)||image==CMSampleBufferGetImageBuffer(uhd)));
        calls++;resets+=reset;
    };
    [card captureOutput:nil didOutputSampleBuffer:good fromConnection:nil];
    [card captureOutput:nil didOutputSampleBuffer:good fromConnection:nil];
    CHECK(calls==2&&resets==1);
    [card captureOutput:nil didDropSampleBuffer:good fromConnection:nil];
    [card captureOutput:nil didOutputSampleBuffer:good fromConnection:nil];
    [card captureOutput:nil didOutputSampleBuffer:wrong fromConnection:nil];
    [card captureOutput:nil didOutputSampleBuffer:rgb fromConnection:nil];
    [card captureOutput:nil didOutputSampleBuffer:good fromConnection:nil];
    CHECK(calls==4&&resets==3&&card.stats.discarded==1&&card.stats.invalid==2);
    CHECK(card.stats.zeroCopy==4&&card.stats.count==4);
    [card captureOutput:nil didOutputSampleBuffer:uhd fromConnection:nil];
    CHECK(card.stats.sourceHeight==2160 && resets==4);
    [card captureOutput:nil didOutputSampleBuffer:uhd fromConnection:nil];
    [card captureOutput:nil didOutputSampleBuffer:good fromConnection:nil];
    CHECK(card.stats.sourceHeight==1080 && resets==5 && card.stats.invalid==2);
    [card stop];[card stop];[card captureOutput:nil didOutputSampleBuffer:good fromConnection:nil];
    CHECK(calls==7);
    CFRelease(uhd);CFRelease(good);CFRelease(wrong);CFRelease(rgb);
    PSRecentTotals t={.seconds=10,.height=1080,.target=90,.cap=90,.shown=800,.changed=700};
    NSString *s=[PSRecentSourceLines(t,YES,YES) componentsJoinedByString:@" "];
    CHECK([s containsString:@"采集卡直连"]&&[s containsString:@"采集回调"]&&![s containsString:@"PS5 串流"]);
    puts("PASS: USB identity, 1080p60 NV12, shared UHD transition, direct surface, discard + reset, stop, source-specific metrics.");
}return 0;}
