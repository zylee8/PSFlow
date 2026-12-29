#import "PSRecentPlayback.h"
#define CHECK(x) do{if(!(x)){fprintf(stderr,"Recent failed line %d: %s\n",__LINE__,#x);exit(1);}}while(0)

int main(void){@autoreleasepool{
    PSRecentPlayback h={0};
    PSReading r={.end=100,.target=90,.cap=90,.height=1080,.visible=YES,.receiveGaps=27,.displayGaps=21};
    PSRecordReading(&h,r);
    CHECK(!PSRecentSummary(&h,100).seconds);
    r.end=101;r.receiveGaps++;r.shown=75;r.changed=70;r.generated=40;r.originals=30;r.originalMS=20;
    r.detail=(PSPlaybackDetail){.firstChangeMS=10,.firstChanges=20,.gpuMS=2,.gpuSamples=10,.submitToShowMS=15,.busyCuts=4};
    PSRecordReading(&h,r);
    r.end=102;r.displayGaps+=2;r.shown=40;r.changed=38;r.generated=28;r.originals=10;r.originalMS=40;
    r.detail=(PSPlaybackDetail){.firstChangeMS=40,.firstChanges=10,.gpuMS=5,.gpuSamples=20,.submitToShowMS=35,.displayCuts=5};
    PSRecordReading(&h,r);
    PSRecentTotals t=PSRecentSummary(&h,102.3);
    CHECK(t.seconds==2 && t.receiveGaps==1 && t.displayGaps==2);
    CHECK(t.shown==115 && t.changed==108 && t.generated==68);
    CHECK(t.originalMS==25 && t.submitMS==20 && t.firstMS==20 && t.gpuMS==4);
    CHECK(t.cutBusy==4 && t.cutDisplay==5);
    NSString *s=[PSRecentLines(t,YES) componentsJoinedByString:@"\n"];
    CHECK([s containsString:@"PS5 串流"] && [s containsString:@"收帧 1 次"] && [s containsString:@"上屏 2 次"]);
    r.end++;r.visible=NO;r.receiveGaps+=12;PSRecordReading(&h,r);
    r.end++;r.visible=YES;r.receiveGaps+=11;PSRecordReading(&h,r);
    r.end++;r.shown=r.changed=r.generated=r.originals=0;r.detail=(PSPlaybackDetail){0};
    PSRecordReading(&h,r);
    t=PSRecentSummary(&h,105.1);
    CHECK(t.seconds==3 && t.receiveGaps==1 && t.shown==115);
    r.unknown=1;r.shown=1;r.end++;PSRecordReading(&h,r);
    s=[PSRecentLines(PSRecentSummary(&h,106.2),NO) componentsJoinedByString:@"\n"];
    CHECK(![s containsString:@"变化"] && [s containsString:@"FPS"] && ![s containsString:@"收帧"]);
    CHECK(!PSRecentSummary(&h,167).seconds);
    h=(PSRecentPlayback){0};
    for(int i=0;i<150;i++){
        r.end++;r.receiveGaps++;PSRecordReading(&h,r);
    }
    t=PSRecentSummary(&h,r.end);
    CHECK(h.used==PSRecentCapacity && t.seconds==60 && t.receiveGaps==60 && t.shown==60);
    CHECK(PSRecentSummary(&h,r.end+.01).seconds==59);
    r.end++;r.target=120;PSRecordReading(&h,r);CHECK(h.used==1);
    r.end++;PSRecordReading(&h,r);CHECK(h.used==2);
    r.end++;r.receiveGaps=0;PSRecordReading(&h,r);CHECK(h.used==1);
    r.end++;r.cap=60;PSRecordReading(&h,r);CHECK(h.used==1);
    r.end++;r.height=720;PSRecordReading(&h,r);CHECK(h.used==1);
    r.end=NAN;PSRecordReading(&h,r);CHECK(h.used==1);
    puts("PASS visible time, weighted latencies, unknown samples, 60 s expiry, wrap and resets");
}return 0;}
