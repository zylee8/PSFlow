#pragma once
#include "PSVisual.h"
#include "PSCadence.h"

// The delivery clock is still authoritative for changing 60 Hz content.
// A stream may, however, encode A A B B ... as separate video pictures.
// Require recurring transitions *and* quiet samples. Sparse UI changes,
// stalls and isolated repeats must not enable continuous interpolation.
typedef struct {
    double lastTime,previousChange,period,credit;
    unsigned bits,used,held;
    bool active;
} PSContentCadence;
typedef struct {
    PSFramePlan frame;
    bool omit,folding;
} PSContentPlan;
static inline PSContentPlan PSContentObserve(PSContentCadence *s,double time,PSFramePlan plan,
                                             bool measured,bool different,bool urgent){
    double dt=time-s->lastTime;
    bool was=s->active;
    if(!s->lastTime || !measured || dt<=0 || dt>.165 || plan.filling){
        *s=(PSContentCadence){.lastTime=time,.previousChange=time,.credit=.5};
        if(was)plan.reset=true;
        // A slow stream may also be completely static.
        if(measured&&!different && plan.filling){plan.inserts=0;plan.filling=false;}
        return (PSContentPlan){.frame=plan};
    }
    s->lastTime=time;
    // A short transport stall invalidates the picture pair, not the learned
    // pattern. Re-arm from a fresh reference without waiting another 12 frames.
    if(was && (plan.reset || dt>=.062)){
        s->previousChange=time;s->held=0;s->credit=.5;
        plan.reset=true;plan.inserts=0;plan.reserve=0;
        plan.period=s->period;plan.filling=true;
        return (PSContentPlan){.frame=plan,.folding=true};
    }
    if(s->used<24)s->used++;
    unsigned mask=(1u<<s->used)-1u;
    s->bits=((s->bits<<1)|(unsigned)different)&mask;
    unsigned changes=__builtin_popcount(s->bits);
    unsigned edges=__builtin_popcount((s->bits^(s->bits>>1))&(mask>>1));
    double ratio=(double)changes/s->used;
    double since=time-s->previousChange;
    if(different)s->previousChange=time;
    bool continuous=(s->bits&15u)==15u;
    bool paused=since>.090 || (s->used>=7&&(s->bits&127u)==0);
    if(continuous||paused){
        s->active=false;s->used=0;s->bits=0;
    }else if(s->active){
        if(ratio<.23 || ratio>.72 || edges*3<s->used)s->active=false;
    }else if((s->used>=12 || (s->used>=8 && edges==s->used-1)) &&
             ratio>=.28 && ratio<=.60 && edges*2>=s->used && plan.period<.0197){
        s->active=true;
    }
    if(!s->active){
        if(was)plan.reset=true;
        s->held=0;
        return (PSContentPlan){.frame=plan};
    }
    if(!was){
        s->period=1./30.;s->credit=.5;
        plan.reset=true;
    }
    // Do not infer new motion during a gap. A fresh reference must be
    // submitted after a loss, a queue reset or a stalled delivery.
    if(!different && !plan.reset && since<.080){
        if(s->held<3)s->held++;
        return (PSContentPlan){.frame=plan,.omit=true,.folding=true};
    }
    unsigned held=s->held;s->held=0;
    double target=(ratio>=.45 && ratio<=.57)?1./30.:PSBound(PSFrameStep/ratio,1./33.,1./20.);
    s->period+=.28*(target-s->period);
    plan.period=s->period;
    if(fabs(plan.period-1./30.)<.00045)plan.period=1./30.;
    // A folded stream normally already has a small lead. Only borrow a
    // fraction of an approaching recurring gap within the same age limit.
    plan.reserve=fmin(.005,plan.reserve*PSHeldSignal);
    plan.inserts=0;
    plan.filling=true;
    plan.reset|=since>.074;
    // Higher output targets recompute their own insert count. Carry a
    // burst through that step too, even without a preceding long gap.
    plan.urgent|=different && !plan.reset && since<.012;
    if(!urgent&&different&&!plan.reset&&since>=.012){
        // A 24 Hz picture can occupy either two or three 60 Hz slots.
        // Match the observed hold length when its timestamp agrees. This
        // preserves phase after a reset instead of reversing the 2:3 pattern.
        if(held<=2 && fabs(since-(held+1)*PSFrameStep)<.010){
            plan.heldSlots=held+1;
            plan.inserts=held;
            if(held==2 && plan.period<.035)plan.period=.035;
            s->credit=.5;
            return (PSContentPlan){.frame=plan,.folding=true};
        }
        s->credit+=PSBound(plan.period*60.-1.,0.,2.);
        plan.inserts=(unsigned)floor(s->credit+1e-6);
        s->credit=fmax(0.,s->credit-plan.inserts);
    }else{
        s->credit=.5;
    }
    return (PSContentPlan){.frame=plan,.folding=true};
}
