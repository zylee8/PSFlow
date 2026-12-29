#pragma once
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <math.h>

// Monotonic inter-arrival measurements. Values are cumulative for a single
// connection. No payload, network address, wall-clock time or user identifier.
typedef struct {
    atomic_uint_fast64_t last, peak, n50, n100, n250, n500, n1000;
} PSGapMeter;
typedef struct {
    uint64_t maxUS, ageUS, n50, n100, n250, n500, n1000;
} PSGapStats;

static inline void PSMaxCounter(atomic_uint_fast64_t *counter,uint64_t value) {
    uint_fast64_t old=atomic_load_explicit(counter,memory_order_relaxed);
    while(value>old && !atomic_compare_exchange_weak_explicit(counter,&old,value,
          memory_order_relaxed,memory_order_relaxed)){}
}
static inline void PSMarkTime(PSGapMeter *meter,double seconds) {
    if(!(seconds>0) || seconds>=1e12)return;
    uint64_t now=(uint64_t)(seconds*1e6+.5);
    uint_fast64_t prev=atomic_load_explicit(&meter->last,memory_order_relaxed);
    do { if(prev>=now)return; }
    while(!atomic_compare_exchange_weak_explicit(&meter->last,&prev,now,
           memory_order_relaxed,memory_order_relaxed));
    if(!prev)return;
    uint64_t gap=now-prev;
    PSMaxCounter(&meter->peak,gap);
    if(gap>=50000)atomic_fetch_add_explicit(&meter->n50,1,memory_order_relaxed);
    if(gap>=100000)atomic_fetch_add_explicit(&meter->n100,1,memory_order_relaxed);
    if(gap>=250000)atomic_fetch_add_explicit(&meter->n250,1,memory_order_relaxed);
    if(gap>=500000)atomic_fetch_add_explicit(&meter->n500,1,memory_order_relaxed);
    if(gap>=1000000)atomic_fetch_add_explicit(&meter->n1000,1,memory_order_relaxed);
}
static inline PSGapStats PSGaps(const PSGapMeter *meter,double seconds) {
    uint64_t last=atomic_load(&meter->last);
    uint64_t now=(uint64_t)(seconds*1e6+.5);
    return (PSGapStats){atomic_load(&meter->peak),last&&now>last?now-last:0,
        atomic_load(&meter->n50),atomic_load(&meter->n100),atomic_load(&meter->n250),
        atomic_load(&meter->n500),atomic_load(&meter->n1000)};
}

// AudioUnit reports a sample clock for the buffer it requests. Track jumps
// independently of any zero fill on our input side. No timestamps are logged.
typedef struct {
    bool valid;
    double expected;
    atomic_uint_fast64_t callbacks,stamped,discontinuities;
} PSOutputClock;
static inline void PSMarkOutputClock(PSOutputClock *m,bool valid,double start,unsigned count){
    atomic_fetch_add_explicit(&m->callbacks,1,memory_order_relaxed);
    if(!valid || !isfinite(start) || !count){m->valid=false;return;}
    atomic_fetch_add_explicit(&m->stamped,1,memory_order_relaxed);
    if(m->valid && fabs(start-m->expected)>.5)
        atomic_fetch_add_explicit(&m->discontinuities,1,memory_order_relaxed);
    m->valid=true;m->expected=start+count;
}

// Verification only. Replay the 0.3.3 buffer policy against the very same
// producer head observed by each AudioUnit callback. No audio is copied here.
// If the counterfactual queue could have overrun, suppress the comparison.
typedef struct {
    uint64_t tail;
    unsigned reserve;
    bool started,ready;
    atomic_bool invalid;
    atomic_uint_fast64_t played,padded;
} PSPlayoutReference;
static inline void PSReferenceRender(PSPlayoutReference *r,uint64_t head,
        unsigned frames,unsigned target,bool suppress,unsigned capacity){
    if(suppress){
        r->tail=head;r->ready=r->started=false;r->reserve=0;
        return;
    }
    uint64_t available=head-r->tail;
    if(available>capacity)atomic_store(&r->invalid,true);
    unsigned goal=target>r->reserve?target:r->reserve;
    unsigned refill=frames>goal?frames:goal;
    if(!r->ready&&available<refill){
        if(r->started)atomic_fetch_add_explicit(&r->padded,frames,memory_order_relaxed);
        return;
    }
    r->ready=true;
    if(available>refill+2400U){
        r->tail=head-refill;available=refill;
    }
    unsigned taken=available<frames?(unsigned)available:frames;
    r->tail+=taken;
    if(taken){
        r->started=true;
        atomic_fetch_add_explicit(&r->played,taken,memory_order_relaxed);
    }
    if(taken<frames){
        if(r->started)atomic_fetch_add_explicit(&r->padded,frames-taken,memory_order_relaxed);
        r->reserve=goal>=1920U?2400U:goal+480U;
        r->ready=false;
    }
}

// Out-of-range, empty or signed strings never start a real connection.
static inline int PSStabilityDuration(const char *s){
    if(!s)return 1800;
    unsigned n=0;
    for(const char *p=s;*p;++p){
        if(*p<'0'||*p>'9'||p-s>=5)return 0;
        n=10*n+(unsigned)(*p-'0');
    }
    return n>=10&&n<=10800?(int)n:0;
}
