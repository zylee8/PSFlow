#include <stdio.h>
#include <stdlib.h>
// Ported from PSFlowMac tests/Targets.m, Foundation removed.
#include "PSContentCadence.h"
#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL target line %d: %s\n",__LINE__,#x);exit(1);}}while(0)

// Independent of display callbacks. Verify both the requested phases and
// the schedulable ones, including a held-picture 60 Hz transport.
static void targets(int source,int hz,bool held,bool jitter){
    PSCadence raw={0};PSContentCadence content={0};PSTargetClock clock={0};
    int receive=held?60:source,total=0,available=0,originals=0;
    double prior=0,peak=0;
    for(int i=0;i<receive*11;i++){
        const double noise[]={.1,-2.1,1.2,-1.2,2.1,.1,-.3,.2};
        double t=1+i/(double)receive+(jitter?.001*noise[i%8]:0);
        bool different=!held || i*source/receive!=(i-1)*source/receive;
        PSFramePlan sample=PSObserve(&raw,t,false);
        PSContentPlan c=PSContentObserve(&content,t,sample,i!=0,different,false);
        if(c.omit)continue;
        PSFramePlan plan=PSAtTarget(&clock,c.frame,hz,different,false);
        plan.screen=120;
        CHECK(plan.inserts<=PSMaxInserts);
        if(plan.reset||!different)CHECK(!plan.inserts);
        plan.budget=PSDeadline(&(PSLatency){0},hz,t);
        unsigned fit=PSFit(plan,.002,.002);
        PSPresentation p=PSPace(plan,t,t+(fit?.004:.002),prior,fit);
        CHECK(p.real-t<=plan.budget+1e-8 && p.count<=fit);
        CHECK(p.real-t<=PSMaxFrameAge+1e-8 && p.real>=t && p.count<=plan.inserts);
        CHECK(p.real>=prior && p.step>0);
        if(i>=receive){
            total+=1+plan.inserts;available+=1+p.count;originals++;
            peak=fmax(peak,p.real-t);
        }
        prior=p.real;
    }
    printf("%s source=%d target=%d jitter=%d planned=%.1f scheduled=%.1f maxLead=%.2f ms\n",
           held?"held":"direct",source,hz,jitter,total/10.,available/10.,peak*1e3);
    CHECK(originals==10*source);
    CHECK(fabs(total/10.-hz)<=1.2);
    CHECK(available/10.>=fmin(hz,(hz==120?4:3)*source)*(jitter?.90:.97));
    if(source==60&&hz==60)CHECK(total==originals);
}
int main(void){
    setbuf(stdout,NULL);
    CHECK(PSPhaseIndex(3,1,0)==1 && PSPhaseIndex(5,1,0)==2);
    for(unsigned made=1;made<=PSMaxInserts;made++)for(unsigned count=1;count<=made;count++){
        unsigned last=0;
        for(unsigned i=0;i<count;i++){
            unsigned idx=PSPhaseIndex(made,count,i);
            CHECK(idx<made && (!i || idx>last));
            if(made==count)CHECK(idx==i);
            last=idx;
        }
    }
    CHECK(PSRoomAfter(1.,1.015,.007,.005,2)==1);
    CHECK(PSRoomAfter(1.,1.008,.007,.005,2)==0);
    CHECK(PSFreshPair(1.007,1.,1.005,120));
    CHECK(!PSFreshPair(1.014,1.,1.010,120) && !PSFreshPair(1.002,1.,1.001,60));
    CHECK(!PSFreshPair(1.007,1.,1.,120) && !PSFreshPair(1.007,1.,1.010,120));
    PSFramePlan job={.inserts=2,.screen=120,.hz=90,.filling=true,.period=1./30.,.budget=.0165};
    CHECK(PSWorkLimit(job)<=.010 && PSFit(job,.002,.002)==2);
    CHECK(PSPace(job,5.,5.003,4.990,0).real<=5.006001);
    job.screen=60;CHECK(PSWorkLimit(job)<.007);
    job.budget=.009;CHECK(PSWorkLimit(job)==0 && PSFit(job,.001,.001)==0);
    PSContentCadence held={.lastTime=4.,.previousChange=3.997,.period=1./30.,
        .bits=0xaaaaaa,.used=24,.active=true};
    PSContentPlan collision=PSContentObserve(&held,4.003,(PSFramePlan){.period=1./60.},true,true,false);
    PSTargetClock rush={0};
    CHECK(collision.folding && collision.frame.urgent && !PSAtTarget(&rush,collision.frame,120,true,false).inserts);
    puts("PASS evenly selected phases, original priority, freshness, direct release and burst credit");
    PSLatency compositor={.submitted=6};
    PSVisibleOriginal(&compositor,1,1);
    CHECK(PSProtectOriginals(&compositor,3,.033,1.01)==0);
    PSVisibleOriginal(&compositor,5,1.1);
    CHECK(PSProtectOriginals(&compositor,3,.033,1.2)==1);
    CHECK(PSProtectOriginals(&compositor,1,.016,1.2)==0);
    CHECK(PSProtectOriginals(&compositor,3,.033,1.6)==3);
    for(int hz=60;hz<=120;hz+=30){
        PSLatency display={0};
        PSFramePlan measured={.screen=120,.filling=true,.inserts=5};
        measured.budget=PSDeadline(&display,hz,1.);
        unsigned baseline=PSFit(measured,.002,.002);
        CHECK(baseline>=2 && baseline<=3);
        PSFeedback(&display,1.,1.055);
        measured.budget=PSDeadline(&display,hz,1.06);
        CHECK(measured.budget<=.010 && PSFit(measured,.002,.002)<baseline);
        CHECK(!PSFit(measured,.011,.002));
        CHECK(PSDeadline(&display,hz,1.5)>measured.budget);
        for(int i=0;i<80;i++)PSFeedback(&display,2+i/60.,2.012+i/60.);
        measured.budget=PSDeadline(&display,hz,3.36);
        CHECK(PSFit(measured,.002,.002)==baseline);
        measured.screen=60;
        CHECK(PSFit(measured,.002,.002)==1);
        for(int j=0;j<=1;j++)for(int k=0;k<5;k++){
            targets(((int[]){20,24,27,30,60})[k],hz,false,j);
            if(((int[]){20,24,27,30,60})[k]!=60)targets(((int[]){20,24,27,30,60})[k],hz,true,j);
        }
        PSTargetClock c={0};
        for(int i=0;i<50;i++){
            PSFramePlan plan=PSAtTarget(&c,(PSFramePlan){.period=.05,.filling=true},hz,false,false);
            CHECK(!plan.inserts);
        }
        PSFramePlan urgent=PSAtTarget(&c,(PSFramePlan){.period=.05,.filling=true},hz,true,true);
        urgent.reserve=PSReserveSignal;
        PSPresentation latest=PSPace(urgent,5,5.014,5.022,5);
        CHECK(!latest.count && latest.real==5.014 && !latest.reserved);
        PSFramePlan margin={.period=1./30.,.screen=120,.hz=hz,.filling=true,
                            .budget=.0165,.reserve=PSReserveSignal};
        PSPresentation extended=PSPace(margin,10,10.004,9.973,1);
        CHECK(extended.reserved==(hz<=90));
        CHECK(extended.real-10<=PSPreGapLimit+1e-6 && extended.real-extended.step>=10.002);
        margin.budget=.010;
        CHECK(!PSPace(margin,10,10.004,9.973,1).reserved);
        PSFramePlan loss=PSAtTarget(&c,(PSFramePlan){.period=.05,.filling=true,.reset=true},hz,true,false);
        CHECK(loss.reset&&loss.inserts==0);
        PSCadence recovery={0};
        for(int i=0;i<60;i++)PSObserve(&recovery,1+i/60.,false);
        CHECK(PSObserve(&recovery,2.10,false).reset);
        for(int i=1;i<7;i++){
            PSFramePlan b=PSAtTarget(&c,PSObserve(&recovery,2.10+i*.003,false),hz,true,false);
            CHECK(!b.inserts && b.urgent);
        }
        CHECK(!PSObserve(&recovery,2.135,false).urgent);
    }
    printf("PASS 60/90/120 output budget, 60 Hz promotion, age bound, static, burst and loss\n");
}
