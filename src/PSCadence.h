#pragma once
#include <stdbool.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

// Timestamps are seconds on the host media clock. The count is measured
// BEFORE the bounded decoded-frame queue, so contention in the presenter
// cannot trigger a self-sustaining "slow viewer -> add more GPU work" loop.
enum { PSRateWindow=13, PSMaxInserts=5 }; // 20 -> 120, including the original.
static const double PSReserveSignal=.009, PSHeldSignal=.55;
typedef struct {
    double end,cycle,duration;
    unsigned matches;
} PSBursts;

static inline double PSBound(double x,double lo,double hi){return fmin(hi,fmax(lo,x));}

// Learn recurring delivery gaps from *received* timestamps, never from the
// display or the wall clock. Reserve a fraction of a gap only in its lead-in.
// No timer wakes up in an outage, and an absent next gap earns no new reserve.
static inline double PSBurstReserve(PSBursts *b,double time,double dt){
    if(dt<=0||dt>.240){*b=(PSBursts){0};return 0;}
    if(dt>=.062){
        double period=time-b->end;
        if(!b->end||period>1.6){
            *b=(PSBursts){.end=time,.duration=dt};
        }else if(period>=.25){
            if(b->cycle && fabs(period-b->cycle)<.034){
                b->cycle+=.23*(period-b->cycle);
                b->matches=b->matches<8?b->matches+1:8;
            }else if(b->matches>=2 && fabs(period-2.*b->cycle)<.042){
                b->matches--;
            }else{
                b->cycle=period;b->matches=0;
            }
            b->end=time;
            b->duration+=.30*(dt-b->duration);
        }
        return 0;
    }
    if(b->matches<2 || b->cycle<.31 || b->duration>b->cycle*.42)return 0;
    double until=b->end+b->cycle-b->duration-time;
    // Confine any extra lead to the end of the cycle. If the predicted
    // gap never happens, withdraw the allowance within 30 milliseconds.
    double ramp=PSBound((.080-until)/.047,0,1);
    double release=PSBound((until+.030)/.022,0,1);
    return fmin(PSReserveSignal,b->duration*.15)*ramp*release;
}
typedef struct {
    double times[PSRateWindow],period,credit,jitter,burstUntil;
    unsigned used;
    bool filling;
    PSBursts bursts;
} PSCadence;
typedef struct {
    double period, jitter;
    unsigned inserts;
    bool reset, filling;
    double reserve;
    unsigned heldSlots; // Validated 60 Hz slots occupied by one picture, if known.
    unsigned hz,screen;
    double budget;
    bool urgent;
} PSFramePlan;

static inline PSFramePlan PSObserve(PSCadence *s,double time,bool discontinuity){
    double dt=s->used?time-s->times[s->used-1]:0;
    PSBursts bursts=s->bursts;
    double reserve=PSBurstReserve(&bursts,time,dt);
    s->bursts=bursts;
    bool gap=!s->used||dt<=0||dt>.075||(!s->filling && s->used>=6 && dt>=.062);
    if(gap){
        *s=(PSCadence){.burstUntil=dt>=.062?time+fmin(.055,dt*.55):0.,.bursts=bursts};
        s->period=1./60.;
        s->times[s->used++]=time;
        return (PSFramePlan){.period=s->period,.reset=true};
    }
    if(s->used==PSRateWindow){
        memmove(s->times,s->times+1,sizeof(double)*(PSRateWindow-1));s->used--;
    }
    s->times[s->used++]=time;
    int intervals=(int)s->used-1;
    double span=(time-s->times[0])/intervals;
    int recent=intervals<4?intervals:4;
    double fast=(time-s->times[intervals-recent])/recent;
    double base=intervals<=3?span:s->period;
    s->jitter=.85*s->jitter+.15*fmin(.018,fabs(dt-base));
    // Reject bursts and catch up to a genuine 60 Hz source promptly.
    // For intermediate rates use fractional credit (e.g. 2,3,2,3 at 24 Hz).
    bool was=s->filling;
    if(!was){
        s->filling=(intervals>=6 || (intervals>=4 && span>=.027)) &&
                   span>=.0196 && fast>=.0194 && dt>=.008;
    }else if(fast<.01845 || span<.01815){
        s->filling=false;
    }
    double period=PSBound(span,1./60.,1./20.);
    if(!s->filling||!was||intervals<=4)s->period=period;
    else s->period+=.32*(period-s->period);
    if(fabs(s->period-1./30.)<.00038)period=1./30.;
    else period=s->period;
    if(!was||!s->filling||discontinuity)s->credit=.5;
    unsigned n=0;
    if(s->filling && !discontinuity && dt>=.006){
        s->credit+=PSBound(period*60.-1.,0,2);
        n=(unsigned)floor(s->credit+1e-6);
        if(n>2)n=2;
        s->credit=fmax(0,s->credit-n);
    }
    bool burst=time<s->burstUntil && dt<.010;
    return (PSFramePlan){.period=period,.jitter=s->jitter,.inserts=burst?0:n,.reset=discontinuity||was!=s->filling,
                         .filling=s->filling,.reserve=s->filling||burst?0:reserve,.urgent=burst};
}

static const double PSFrameStep=1./60.;
static const double PSQueueFresh=.012, PSMaxFrameAge=.026;
typedef struct { double credit; } PSTargetClock;

// Output credit belongs to the display, never to the incoming stream.
// In particular 60 -> 90 alternates a half-phase and a direct original.
// A discarded interval never creates a debt of frames to be caught up later.
static inline PSFramePlan PSAtTarget(PSTargetClock *clock,PSFramePlan p,unsigned hz,bool moving,bool urgent){
    p.hz=hz;
    urgent=urgent||p.urgent;p.urgent=urgent;
    if(p.reset || urgent || !moving)clock->credit=.5;
    if(hz==60){
        if(p.reset || urgent || !moving)p.inserts=0;
        return p;
    }
    if(!p.filling && hz<60)return p;
    if(!p.filling)p.period=PSFrameStep;
    p.filling=true;p.inserts=0;
    if(!p.reset && !urgent && moving){
        double interval=p.heldSlots?p.heldSlots*PSFrameStep:p.period;
        clock->credit+=PSBound(interval*hz-1.,0.,PSMaxInserts);
        p.inserts=(unsigned)floor(clock->credit+1e-6);
        clock->credit=fmax(0.,clock->credit-p.inserts);
    }
    return p;
}

// The frame deadline includes receive-to-decode time. Do not accumulate
// fractional credit for discarded phases. Measure the display cost from
// successful original presentations only, never from the requested fps.
typedef struct {
    double overhead,last;
    double easeUntil;
    uint64_t submitted,visible;
} PSLatency;
static inline void PSVisibleOriginal(PSLatency *s,uint64_t index,double now){
    if(index<=s->visible || index>s->submitted)return;
    // A gap in the original sequence means the compositor skipped a
    // submitted original. Reduce optional work for a short recovery period.
    if(s->visible && index>s->visible+1)s->easeUntil=now+.40;
    s->visible=index;
}
static inline unsigned PSProtectOriginals(const PSLatency *s,unsigned fit,double span,double now){
    if(!s->visible)return fit;
    if(s->submitted-s->visible>=4)return 0;
    if(now>=s->easeUntil)return fit;
    return span<=.020?0:(fit>1?1:fit);
}
static inline void PSFeedback(PSLatency *s,double due,double shown){
    if(shown<=s->last || shown<due || !isfinite(shown) || !isfinite(due))return;
    double cost=PSBound(shown-due,.008,.045);
    if(!s->last || shown-s->last>.35)s->overhead=cost;
    else s->overhead+=(cost>s->overhead?.22:.075)*(cost-s->overhead);
    s->last=shown;
}
static inline double PSDeadline(const PSLatency *s,unsigned hz,double now){
    double maxLag=hz<=60?.018:hz<=90?.020:.024;
    if(!s->last || now-s->last>.35)return maxLag;
    // A single refresh can be prepared as soon as the pair is available.
    // Keep its allowance stable instead of toggling on every 8 ms of
    // compositor jitter. Sustained pressure still forces a direct path.
    double floor=hz<=60?.0135:.0165;
    floor-=PSBound((s->overhead-.026)*1.1,0.,floor-.009);
    return PSBound((hz<=60?.034:.039)-s->overhead,floor,maxLag);
}
// Metal may accept the command slightly before a physical slot. Permit
// about a two millisecond overlap per interval on a 120 Hz panel. The
// layer itself remains synchronized, and only presented results count.
static inline double PSMinSpacing(double tick){return fmax(tick*.7,tick-.0055);}
// On a fast synchronized layer the next drawable can be acquired while
// motion is running. Use a little of that overlap for the second phase,
// without increasing the original's deadline or waiting for a third phase.
static inline double PSOverlap(PSFramePlan p,unsigned phases){
    return phases==2 && p.screen>=100 && p.hz>60 && p.budget>=.015?.003:.0015;
}
// Reject optional work before running the motion kernels. Under pressure
// leave a refresh for the real frame, even at the 120 setting.
static inline unsigned PSFit(PSFramePlan p,double elapsed,double gpu){
    if(p.urgent || p.reset || !p.filling || elapsed>=.010)return 0;
    double tick=1./(p.screen?:120);
    double remaining=p.budget-elapsed-PSBound(gpu,.001,.006);
    unsigned count=p.inserts;
    while(count && count*PSMinSpacing(tick)>remaining+PSOverlap(p,count))count--;
    return count;
}
// Give even a single intermediate a chance to fit, but never spend the
// original's last display slot waiting for a GPU completion.
static inline double PSWorkLimit(PSFramePlan p){
    double tick=1./(p.screen?:120);
    return PSBound(p.budget+.0015-PSMinSpacing(tick),0.,.010);
}
// Select the closest available phases if processing reduced the group.
// In particular three generated frames reduced to one should use 1/2.
static inline unsigned PSPhaseIndex(unsigned made,unsigned use,unsigned index){
    return ((index+1)*(made+1)+(use+1)/2)/(use+1)-1;
}
// If a new group would crowd out a pending original, give up its early
// phases first. The newer original keeps its own fixed deadline. Never
// push that deadline back to make space for stale work.
static inline unsigned PSRoomAfter(double previous,double original,double step,
                                    double spacing,unsigned count){
    while(count && original-count*step<previous+spacing)count--;
    return count;
}
// While nextDrawable is pending, two freshly decoded originals may arrive
// in the same refresh. Keep both only if there is still time to submit them.
// This is an age check, never a prefill or a timer.
static inline bool PSFreshPair(double now,double first,double second,unsigned hz){
    return hz>=100 && first<second && second<=now && now-first<=1./hz;
}
typedef struct {
    double real, step;
    unsigned count;
    bool reserved;
} PSPresentation;
static const double PSPreGapLimit=.0235;
static inline PSPresentation PSPace(PSFramePlan p,double arrival,double now,double previous,unsigned available){
    unsigned hz=p.hz?:60;
    double tick=1./(p.screen?:120);
    double interval=p.heldSlots?p.heldSlots*PSFrameStep:p.period;
    bool interpolate=p.filling&&!p.reset&&!p.urgent;
    unsigned n=interpolate?(available>PSMaxInserts?PSMaxInserts:available):0;
    PSLatency empty={0};
    double budget=p.budget?:PSDeadline(&empty,hz,now);
    double cap=interpolate?budget:fmin(.012,.006+p.reserve);
    if(interpolate && hz==90 && n==1 && interval>.020)cap=fmin(.0135,cap);
    if(!interpolate && hz==60)cap=fmin(.005,cap);
    // No useful intermediate to show. Don't carry the previous group's
    // interpolation lead into a direct frame (e.g. 60 -> 90 alternation).
    if(!n && !p.reserve && hz>60 && p.screen>=100)cap=fmin(cap,.006);
    double ceiling=arrival+cap;
    if(p.urgent||p.reset||now>=ceiling)return (PSPresentation){.real=now,.step=tick};
    double spacing=PSMinSpacing(tick);
    while(n && now+n*spacing>ceiling+PSOverlap(p,n))n--;
    double allowance=PSOverlap(p,n);
    double span=interpolate?interval:PSFrameStep;
    double slack=PSBound(.002+.5*p.jitter,.002,.005);
    // Evenly space the remaining phases within the time actually left.
    // Never retain an obsolete deadline after a slow decode or GPU pass.
    double step=n?PSBound((ceiling-now+.0006)/n,spacing,fmax(tick,span/(n+1))):tick;
    double lead=n?step*n+(now-arrival)+.0005:slack;
    if(!n && interpolate && interval<=PSFrameStep+.0001)lead=fmin(.008,cap);
    double target=fmin(ceiling,arrival+lead+p.reserve);
    if(previous>0 && now-previous<=.065 && previous<ceiling){
        double steady=previous+span;
        target=steady+PSBound((target-steady)*.28,-.002,.002);
    }
    target=fmax(now,fmin(ceiling,fmax(target,now+n*step-allowance)));
    // Only the last one or two input pictures before a learned outage
    // get full allowance. Never retain an additional picture for it, and
    // never delay an urgent original or a display already under pressure.
    bool reserved=false;
    if(p.reserve>0 && budget>=.013 && hz<=90 && (p.filling||interval<.021)){
        double full=PSReserveSignal*(p.heldSlots?PSHeldSignal:1.);
        double extra=fmax(0.,arrival+PSPreGapLimit-target)*PSBound(p.reserve/full,0,1);
        if(n && interval>.022)step+=fmin(extra/n,.005);
        target+=extra;
        reserved=extra>0 && target-arrival>.020;
    }
    if(previous)n=PSRoomAfter(previous,target,step,tick*.55,n);
    return (PSPresentation){target,step,n,reserved};
}
