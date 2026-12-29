#import <Foundation/Foundation.h>
#import "PSCadence.h"
#import "PSReceive.h"
#include <unistd.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);} }while(0)
static void rateTest(int hz, bool jitter){
    PSCadence s={0};
    int n=hz*15,total=0,add=0,three=0;
    double last=0,worst=0;
    for(int i=0;i<n;i++){
        const double noise[]={0,3.2,-2.3,1.4,-4.1,2.8,-1,.4,3.5,-2.5,.5,-.6};
        double arrival=4+i/(double)hz+(jitter?.001*noise[i%12]:0.);
        PSFramePlan plan=PSObserve(&s,arrival,false);
        CHECK(plan.inserts<=2);
        if(hz==60)CHECK(!plan.inserts&&!plan.filling);
        PSPresentation p=PSPace(plan,arrival,arrival+(plan.inserts?.005:.002),last,plan.reset?0:plan.inserts);
        CHECK(p.real-arrival<=PSMaxFrameAge+1e-8);
        CHECK(p.real>=arrival && p.real>=last && p.count<=plan.inserts);
        if(p.count)CHECK(p.real-p.count*p.step>=arrival+.0035-1e-6);
        if(i>=hz){
            total+=1+p.count;add+=p.count;three+=p.count==2;
            worst=fmax(worst,p.real-arrival);
        }
        last=p.real;
    }
    double average=total/14.;
    printf("rate %2d jitter=%d average=%.2f generated=%d with_two=%d max_lead_ms=%.1f\n",hz,jitter,average,add,three,worst*1e3);
    CHECK(average>=58.5&&average<=60.5);
    if(hz<30)CHECK(three>0);
    if(hz==60)CHECK(!add&&worst<=.01401);
}
int main(void){
    setbuf(stdout,NULL);
    for(int j=0;j<=1;j++)for(NSNumber *hz in @[@20,@22,@24,@25,@27,@28,@29,@30,@40,@48,@50,@60])rateTest(hz.intValue,j);
    PSCadence c={0};
    double t=1.;
    for(int i=0;i<100;i++)PSObserve(&c,t+=1./24.,false);
    CHECK(c.filling);
    for(int i=0;i<20;i++){
        PSFramePlan p=PSObserve(&c,t+=1./60.,false);
        if(i>=3)CHECK(!p.inserts&&!p.filling);
    }
    for(int i=0;i<50;i++)PSObserve(&c,t+=1./20.,false);
    CHECK(c.filling);
    PSFramePlan loss=PSObserve(&c,t+=.05,true);
    CHECK(loss.reset && !loss.inserts);
    PSFramePlan outage=PSObserve(&c,t+=.300,false);
    CHECK(outage.reset && !outage.filling && !outage.inserts);
    for(int i=0;i<8;i++)CHECK(!PSObserve(&c,t+=.001,false).inserts);
    PSFramePlan slow={.period=.05,.inserts=2,.filling=true};
    PSPresentation q=PSPace(slow,1.,1.024,.985,2);
    CHECK(!q.count && q.real==1.024);
    CHECK(PSObserve(&c,t-.1,false).reset);
    printf("PASS rate transition, clock regression, burst, loss, outage, late GPU\n");
    PSCadence train={0};
    double arrival=10,last=0,maxHold=0,ordinary=0,withMargin=0;
    for(int cycle=0;cycle<15;cycle++) {
        double start=arrival;
        for(int i=0;i<26;i++){
            double time=start+i/60.;
            PSFramePlan plan=PSObserve(&train,time,false);
            PSPresentation next=PSPace(plan,time,time+.003,last,0);
            if(cycle<4)CHECK(!plan.reserve);
            if(cycle>=5 && i==0)CHECK(plan.reset&&!plan.reserve);
            if(i==25){
                if(cycle==1)ordinary=next.real-time;
                if(cycle==12)withMargin=next.real-time;
            }
            CHECK(!plan.inserts && next.real-time<=(plan.reserve>0?PSPreGapLimit:.005)+1e-6);
            CHECK(next.real-time<PSMaxFrameAge);
            if(i<18 || cycle<4)CHECK(!next.reserved);
            maxHold=fmax(maxHold,plan.reserve);last=next.real;
        }
        arrival+=.518+.004*(cycle%3);
    }
    CHECK(maxHold>=.006 && maxHold<=.009 && withMargin-ordinary>=.012);
    for(int i=0;i<120;i++){
        PSFramePlan plan=PSObserve(&train,arrival+i/60.,false);
        if(i>37)CHECK(!plan.reserve&&!plan.inserts);
    }
    CHECK(!PSObserve(&train,arrival+3.,false).reserve&&!train.bursts.matches);
    printf("PASS periodic gaps learned, pre-gap lead %.2f ms vs %.2f ms, automatic release\n",withMargin*1e3,ordinary*1e3);
    int fd=socket(AF_INET,SOCK_DGRAM,0);CHECK(fd>=0);
    int n=0;socklen_t length=sizeof(n);
    CHECK(!getsockopt(fd,SOL_SOCKET,SO_RCVBUF,&n,&length));
    int actual=PSConfigureVideoSocket(fd);CHECK(actual>=n&&actual<=MAX(n,512*1024));
    close(fd);CHECK(!PSConfigureVideoSocket(-1));
    PSRecovery recovery={0};
    CHECK(!PSNeedKeyframe(&recovery,1,true,false));
    CHECK(!PSNeedKeyframe(&recovery,1.1,false,false));
    CHECK(PSNeedKeyframe(&recovery,1.13,false,false));
    CHECK(!PSNeedKeyframe(&recovery,1.17,true,true));
    CHECK(!PSNeedKeyframe(&recovery,1.52,false,false));
    CHECK(!PSNeedKeyframe(&recovery,1.82,true,false));
    atomic_store(&recovery.decoderError,true);
    CHECK(PSNeedKeyframe(&recovery,1.84,true,false));
    CHECK(!PSNeedKeyframe(&recovery,1.86,true,false));
    atomic_store(&recovery.decoderError,true);
    CHECK(!PSNeedKeyframe(&recovery,2.18,true,false));
    CHECK(atomic_load(&recovery.decoderError));
    CHECK(PSNeedKeyframe(&recovery,2.51,true,false));
    CHECK(!atomic_load(&recovery.decoderError));
    CHECK(!PSNeedKeyframe(&recovery,2.55,true,true));
    CHECK(PSNeedKeyframe(&recovery,3.20,true,true));
    printf("PASS UDP buffer %d -> %d, bounded recovery, decoder error\n",n,actual);
    return 0;
}
