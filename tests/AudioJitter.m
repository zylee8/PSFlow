#import "PSAudio.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

// Deterministic model. 10 ms source blocks, real render callback sizes, no
// audio device or network access. During a hold the producer catches up in a
// short burst afterwards. This is synthetic traffic, not a recording.
#define ENSURE(x) do{if(!(x)){fprintf(stderr,"FAIL audio timing check line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
enum {Hz=48000,Packet=480};
typedef struct {
    double silent,tailMs,avgQueue,peakMs,steadyMs,lagAfter;
    unsigned gaps;
    unsigned long long dropped;
} Result;
static bool blocked(uint64_t samples,int profile){
    uint64_t tick=samples/48;
    unsigned ms=tick%1000,block=tick/1000;
    if(profile==0)return false;
    if(profile==1 && block<90){
        unsigned first=83+((block*37+5)%51);
        unsigned second=45+((block*71+3)%52);
        return (ms>=102 && ms<102+first) || (ms>=592 && ms<592+second);
    }
    if(profile==2)return tick>=3250 && tick<3820;
    if(profile==3 && block<45)return ms>=50 && ms<100;
    return false;
}
static Result simulate(int profile, unsigned quantum){
    PSRing *r=calloc(1,sizeof(*r));ENSURE(r);
    atomic_store(&r->compare,true);
    atomic_store(&r->targetFrames,1440);atomic_store(&r->gain,1000);
    float left[2048],right[2048];int16_t wave[Packet*2];
    ENSURE(quantum<=2048);
    for(int j=0;j<Packet;j++){
        wave[j*2]=(int16_t)lrint(16000*sin(2.*M_PI*800*j/Hz));
        wave[j*2+1]=-wave[j*2];
    }
    uint64_t next=0,samples=0,ticks=0;
    unsigned seconds=profile==1?135:(profile==3?75:30);
    uint64_t lastQueue=0,peak=0,tail=0,windows=0,steady=0,recoveryCount=0;
    double maxJump=0; float prev=0;
    while(samples<(uint64_t)seconds*Hz){
        if(!blocked(samples,profile))while(next<=samples){
            PSRingWrite(r,wave,Packet,2);next+=Packet;
        }
        PSRingRender(r,left,right,quantum);
        for(unsigned k=0;k<quantum;k++){
            ENSURE(isfinite(left[k]) && isfinite(right[k]));
            ENSURE(fabs(left[k]+right[k])<.0001 && fabs(left[k])<.50);
            maxJump=fmax(maxJump,fabs(left[k]-prev));prev=left[k];
        }
        lastQueue=atomic_load(&r->head)-atomic_load(&r->tail);
        ENSURE(lastQueue<=PS_AUDIO_CAPACITY);
        if(lastQueue>peak)peak=lastQueue;
        if(profile==1 && samples<90*Hz && samples>=2*Hz){tail+=lastQueue;windows++;}
        if(samples>(seconds-4)*Hz){steady+=lastQueue;recoveryCount++;}
        samples+=quantum;ticks++;
    }
    Result out={.silent=100.*atomic_load(&r->silence)/samples,.gaps=(unsigned)atomic_load(&r->underruns),
         .tailMs=atomic_load(&r->longestSilence)/48.,.peakMs=peak/48.,.avgQueue=windows?tail/(48.*windows):0,
         .steadyMs=steady/(48.*recoveryCount),.lagAfter=lastQueue/48.,.dropped=atomic_load(&r->discarded)};
    printf("profile=%d callback=%u padded=%.4f%% underflows=%u max_gap_ms=%.1f peak_queue_ms=%.1f burst_mean_ms=%.1f end_mean_ms=%.1f trimmed=%llu max_step=%.3f\n",
           profile,quantum,out.silent,out.gaps,out.tailMs,out.peakMs,out.avgQueue,out.steadyMs,out.dropped,maxJump);
    ENSURE(atomic_load(&r->played)+atomic_load(&r->silence)<=ticks*quantum);
    uint64_t refSilence=atomic_load(&r->reference.padded);
    uint64_t refPlayed=atomic_load(&r->reference.played);
    // 570 ms arrives all at once in profile 2, larger than the physical ring.
    // That intentionally invalidates a same-input comparison.
    ENSURE((atomic_load(&r->reference.invalid)||atomic_load(&r->overruns)>0)==(profile==2));
    ENSURE(refPlayed+refSilence==atomic_load(&r->played)+atomic_load(&r->silence));
    if(profile==0)ENSURE(!refSilence&&refPlayed==atomic_load(&r->played));
    if(profile==1){
        printf("reference callback=%u padded=%.4f%%\n",quantum,100.*refSilence/samples);
        ENSURE(refSilence>10*atomic_load(&r->silence));
    }
    if(profile==0){ENSURE(!out.gaps && !out.dropped && maxJump<.08 && out.steadyMs<=40);}
    free(r);return out;
}
int main(void){@autoreleasepool{
    const unsigned quanta[]={128,256,512,1024};
    for(unsigned i=0;i<sizeof(quanta)/sizeof(quanta[0]);i++){
        unsigned q=quanta[i];
        simulate(0,q);
        Result spike=simulate(1,q),outage=simulate(2,q),small=simulate(3,q);
        ENSURE(spike.silent<.8 && spike.peakMs<180 && spike.steadyMs<50);
        ENSURE(outage.gaps==1 && outage.tailMs>=400 && outage.peakMs<180 && outage.steadyMs<55);
        ENSURE(small.silent<.2 && small.peakMs<110 && small.steadyMs<50);
    }
    puts("PASS 48 kHz steady, burst arrivals, long outage and recovery at four callback sizes");
}return 0;}
