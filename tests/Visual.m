#import <Foundation/Foundation.h>
#include "PSContentCadence.h"
#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL visual line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
static PSVisual a,b;
static PSVisMeter meter;
static void source(int hz){
    PSContentCadence gate={0};
    PSCadence raw={0};
    int removed=0,generated=0;
    for(int i=0;i<660;i++){
        double ts=25+i/60.;
        bool changed=hz && (i*hz/60!=(i-1)*hz/60);
        PSContentPlan p=PSContentObserve(&gate,ts,PSObserve(&raw,ts,false),i!=0,changed,false);
        CHECK(p.frame.inserts<=2);
        if(i>=60){removed+=p.omit;generated+=p.frame.inserts;}
        if(hz==60||!hz)CHECK(!p.folding && !p.omit && !p.frame.inserts);
    }
    if(hz>0&&hz<60)CHECK(removed==10*(60-hz) && generated==removed);
    for(int i=0;i<60;i++){
        double ts=36+i/60.;
        PSContentPlan p=PSContentObserve(&gate,ts,PSObserve(&raw,ts,false),true,true,false);
        CHECK(!p.omit);
        if(i>=3)CHECK(!p.frame.inserts && !p.folding);
    }
}
static void sharedClock(void){
    for(int rate=20;rate<=30;rate+=5){
        PSContentCadence gate={0};PSCadence raw={0};
        double last=0;int active=0,adds=0;
        for(int i=0;i<31*30;i++){
            int k=i%31;
            double t=8.+(i/31)*31./60.+(k<6?k*.005:.030+(k-6)*(.380/24.));
            bool changed=i*rate/60!=(i-1)*rate/60;
            PSFramePlan r=PSObserve(&raw,t,false);
            PSContentPlan c=PSContentObserve(&gate,t,r,i>0,changed,false);
            if(i>=31)active+=c.folding;
            if(!k&&i>0)CHECK(c.frame.reset&&!c.frame.inserts&&!c.omit);
            if(c.omit)continue;
            PSPresentation v=PSPace(c.frame,t,t+(c.frame.inserts?.0041:.0012),last,c.frame.inserts);
            CHECK(v.real-t<=PSMaxFrameAge+.000001);
            if(i>=31)adds+=v.count;
            last=v.real;
        }
        CHECK(active>31*28 && adds*60./(31*29)>=(60-rate)*.70);
    }
}
int main(void){
    PSVisMeter stamps={0};
    for(int i=1;i<=360;i++){
        double t=1+i/120.;
        PSRecordPresentation(&stamps,t);
        PSRecordPresentation(&stamps,t);
        PSRecordPresentation(&stamps,t-.002);
    }
    PSRecordPresentation(&stamps,NAN);
    PSRecordPresentation(&stamps,INFINITY);
    PSRecordPresentation(&stamps,0);
    CHECK(stamps.next==360 && PSLastSecond(&stamps,4.).presented==120);
    CHECK(PSLastSecond(&stamps,4.).changed==-1 && PSLastSecond(&stamps,5.).presented==-1);
    puts("PASS timestamp-only HUD counts presentations and ignores duplicate, invalid and stale callbacks");
    for(int n=0;n<PSVisCells;n++)a.cell[n]=(PSCell){16*100,128,128};
    b=a;
    CHECK(PSVisibleRate(&meter,1)==-1 && PSLastSecond(&meter,1).presented==-1);
    CHECK(PSPresentVisual(&meter,&a,1)==PSVisChanged);
    for(int i=1;i<=120;i++)CHECK(PSPresentVisual(&meter,&a,1+i/60.)==PSVisSame);
    CHECK(PSVisibleRate(&meter,3)==0 && PSLastSecond(&meter,3).presented==60);
    for(int i=0;i<PSVisCells;i++)b.cell[i].y+=(i%3-1)*9;
    CHECK(PSPresentVisual(&meter,&b,3.1)==PSVisSame);
    b=a;b.cell[10].y=16*240;
    CHECK(PSPresentVisual(&meter,&b,3.2)==PSVisSame);
    for(int i=0;i<12;i++)b.cell[i%4+PSVisWidth*(i/4)].y=16*134;
    CHECK(PSPresentVisual(&meter,&b,3.3)==PSVisChanged);
    int uniqueTimestamps=PSLastSecond(&meter,3.31).presented;
    CHECK(PSPresentVisual(&meter,&a,3.3)==PSVisSame && PSPresentVisual(&meter,&a,3.29)==PSVisSame);
    CHECK(PSVisibleRate(&meter,3.31)==1 && PSLastSecond(&meter,3.31).presented==uniqueTimestamps);
    b=a;for(int i=0;i<PSVisCells;i++)b.cell[i].v=162;
    CHECK(PSPresentVisual(&meter,&b,3.4)==PSVisChanged);
    int beforeMiss=PSLastSecond(&meter,3.6).presented;
    CHECK(PSPresentVisual(&meter,NULL,3.5)==PSVisInvalid && PSVisibleRate(&meter,3.6)==-1);
    CHECK(PSLastSecond(&meter,3.6).presented==beforeMiss+1);
    CHECK(PSPresentVisual(&meter,&b,4.6)==PSVisSame && PSVisibleRate(&meter,4.6)==0);
    // Alternating originals and synthetic duplicates must still count once.
    memset(&meter,0,sizeof(meter));
    for(int i=0;i<600;i++)PSPresentVisual(&meter,(i/2)%2?&a:&b,5+i/60.);
    CHECK(PSVisibleRate(&meter,14.99)==30 && PSLastSecond(&meter,14.99).presented==60);
    for(int i=0;i<600;i++)PSPresentVisual(&meter,i%2?&a:&b,15+i/60.);
    CHECK(PSVisibleRate(&meter,24.99)==60 && PSLastSecond(&meter,24.99).presented==60);
    CHECK(PSVisibleRate(&meter,26)==-1 && PSLastSecond(&meter,26).presented==-1);
    memset(&meter,0,sizeof(meter));
    for(int i=0;i<600;i++)PSPresentVisual(&meter,(i/4)%2?&a:&b,30+i/120.);
    PSFrameCounts last=PSLastSecond(&meter,34.999);
    CHECK(last.presented==120 && last.changed==30);
    last=PSLastSecond(&meter,35.499);
    CHECK(last.presented==60 && last.changed==15);
    memset(&meter,0,sizeof(meter));
    PSPresentVisual(&meter,&a,50.);PSPresentVisual(&meter,&b,50.5);PSPresentVisual(&meter,&b,51.);
    last=PSLastSecond(&meter,51.);
    CHECK(last.presented==2 && last.changed==1);
    CHECK(PSLastSecond(&meter,50.5).presented==2);
    CHECK(PSLastSecond(&meter,52.).presented==-1);
    printf("PASS same trailing second for presented and changed, 60/0, 60/30, 60/60, 120/30, missing sample and delayed reporting\n");
    printf("PASS visible rate ignores holds, single-pixel noise, duplicated timestamps and unobserved frames; sees local and chroma changes\n");
    int rates[]={0,20,24,25,27,30,60};
    for(int i=0;i<7;i++)source(rates[i]);
    PSContentCadence gate={0};
    for(int i=0;i<60;i++){
        PSContentPlan p=PSContentObserve(&gate,10+i/60.,(PSFramePlan){.period=PSFrameStep},i>0,i%2==0,true);
        CHECK(!p.frame.inserts);
    }
    CHECK(gate.active);
    PSContentPlan loss=PSContentObserve(&gate,12,(PSFramePlan){.period=PSFrameStep},true,true,false);
    CHECK(loss.frame.reset && !loss.omit && !loss.frame.inserts && !gate.active);
    sharedClock();
    printf("PASS recurring gap resets picture references without relearning the held-frame cadence\n");
    printf("PASS 20–30 Hz held in 60, real 60 bypass, urgent originals, static and post-gap recovery\n");
}
