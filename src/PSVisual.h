#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// A transient, downsampled image of the video only. Luma is stored in
// sixteenths to retain slow fades. Chroma is centred at 128.
enum { PSVisWidth=160, PSVisHeight=90, PSVisCells=PSVisWidth*PSVisHeight };
typedef struct { uint16_t y; uint8_t u,v; } PSCell;
typedef struct { PSCell cell[PSVisCells]; } PSVisual;
typedef struct {
    float mean,energy;
    unsigned soft,medium,hard,cluster,chroma;
} PSDelta;

static inline PSDelta PSCompare(const PSVisual *a,const PSVisual *b){
    unsigned long total=0,energy=0;
    unsigned soft=0,medium=0,hard=0,cluster=0,chroma=0;
    for(int y=0;y<PSVisHeight;y+=3)for(int x=0;x<PSVisWidth;x+=4){
        unsigned local=0;
        for(int dy=0;dy<3;dy++)for(int dx=0;dx<4;dx++){
            int i=x+dx+(y+dy)*PSVisWidth;
            PSCell p=a->cell[i],q=b->cell[i];
            int v=abs((int)p.y-q.y);
            int c=abs((int)p.u-q.u)+abs((int)p.v-q.v);
            int d=v>8*(c-1)?v:8*(c-1);
            total+=d;
            if(d>16)energy+=d-16;
            soft+=d>=24;medium+=d>=48;hard+=d>=96;
            local+=d>=64;chroma+=c>=7;
        }
        if(local>cluster)cluster=local;
    }
    return (PSDelta){(float)total/(16*PSVisCells),(float)energy/(16*PSVisCells),soft,medium,hard,cluster,chroma};
}

// Reject single-code flicker, isolated pixels and mild block quantisation.
// Coherent local motion can be real even when most of the picture is static.
// A second, slightly more sensitive test is used for fractional motion.
static inline bool PSVisibleChange(PSDelta d){
    return (d.mean>=.55f && d.soft>=360) ||
           (d.energy>=.025f && d.medium>=48 && d.hard>=6) ||
           (d.cluster>=4 && d.hard>=6) ||
           (d.hard>=20 && d.medium>=25) || (d.chroma>=36 && d.hard>=5 && d.energy>=.018f);
}
static inline bool PSSmallMotion(PSDelta d){
    return PSVisibleChange(d) || (d.cluster>=3 && d.medium>=15 && d.hard>=3) ||
           (d.soft>=110 && d.medium>=28 && d.energy>=.014f);
}

// Quantisation after a large change can touch hundreds of edge cells in a
// held picture. Compare the residual with recent motion for a few samples,
// then decay the threshold so a slow scene after a pan is still detected.
static inline bool PSChangedRelative(PSDelta d,float *recent,bool sensitive){
    float typical=*recent;
    *recent=fmaxf(typical*.74f,d.mean);
    if(typical>.72f && d.mean<fminf(.52f,typical*.17f) &&
       d.energy<fminf(.27f,typical*.115f) && d.hard<250)return false;
    return sensitive?PSSmallMotion(d):PSVisibleChange(d);
}

// Only a successful presentation may enter the counter. Keep one accepted
// picture across report boundaries: slow fades eventually cross the threshold
// and a static scene is not counted afresh at the start of each second.
// One event per distinct Metal presentation. Both readouts use the exact
// same trailing second, even if the reporting timer runs early or late.
enum { PSVisHistory=256 };
typedef struct {
    PSVisual reference;
    double time[PSVisHistory],last;
    int8_t outcome[PSVisHistory];
    unsigned next;
    float motion;
    bool ready;
} PSVisMeter;
typedef enum {PSVisInvalid=-1,PSVisSame=0,PSVisChanged=1} PSVisOutcome;
typedef struct {int presented,changed;} PSFrameCounts;
static inline void PSRecordPresentation(PSVisMeter *s,double time){
    if(!(time>0.)||!isfinite(time)||time<=s->last)return;
    unsigned index=s->next++%PSVisHistory;
    s->time[index]=s->last=time;
    s->outcome[index]=PSVisInvalid;
}
static inline PSVisOutcome PSPresentVisual(PSVisMeter *s,const PSVisual *frame,double time){
    if(!(time>0) || !isfinite(time))return PSVisInvalid;
    if(time<=s->last)return PSVisSame;
    s->last=time;
    unsigned index=s->next++%PSVisHistory;
    s->time[index]=time;
    PSVisOutcome result=PSVisInvalid;
    if(frame){
        if(s->ready && !PSChangedRelative(PSCompare(&s->reference,frame),&s->motion,true)){
            result=PSVisSame;
        }else{
            s->reference=*frame;s->ready=true;
            result=PSVisChanged;
        }
    }
    s->outcome[index]=(int8_t)result;
    return result;
}
static inline PSFrameCounts PSLastSecond(const PSVisMeter *s,double now){
    PSFrameCounts counts={0};
    bool missing=false;
    for(int i=0;i<PSVisHistory;i++){
        double t=s->time[i];
        if(!(t>0 && t>now-1. && t<=now))continue;
        counts.presented++;
        counts.changed+=s->outcome[i]==PSVisChanged;
        missing|=s->outcome[i]==PSVisInvalid;
    }
    // Missing image samples don't invalidate actual presentation times.
    if(!counts.presented)return (PSFrameCounts){-1,-1};
    if(missing)counts.changed=-1;
    return counts;
}
static inline int PSVisibleRate(const PSVisMeter *s,double now){
    return PSLastSecond(s,now).changed;
}
