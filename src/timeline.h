#pragma once
#include "PSContentCadence.h"

// PSFlowMac 0.7.0: PSReadContent.inc, PSPipeline.m, PSPlayer.m.
// Both input adapters supply packed NV12 and a monotonic arrival timestamp.
// The detector looks at every delivered picture, even when a repeated image
// is left out of the GPU queue. The cut guard tracks retained images only.
namespace ps {
struct Plan {
    PSFramePlan frame{};
    bool omit{}, moving{}, cut{}, black{};
};
class Timeline {
    PSContentCadence content{};
    PSTargetClock clock{};
    PSVisual last{};
    bool valid=false, wasBlack=true;
    uint8_t luma[32*18]{};
    float recent=0;
    double lastChange=0, prior=0;
    int width=0,height=0;
    unsigned target=0,screen=0;

    static bool sample(PSVisual &out,const uint8_t *y,int w,int h) {
        int step=w/PSVisWidth;
        if(step<4 || w!=step*PSVisWidth || h!=step*PSVisHeight || (step&1))return false;
        const uint8_t *uv=y+w*h;
        int a=step/8,b=3*step/8,c=5*step/8,d=7*step/8;
        int left=(step/4)&~1,right=(step*3/4)&~1;
        for(int j=0;j<PSVisHeight;j++){
            const uint8_t *line=y+w*j*step;
            const uint8_t *top=uv+w*((j*step+left)/2),*bottom=uv+w*((j*step+right)/2);
            const uint8_t *r0=line+w*a,*r1=line+w*b,*r2=line+w*c,*r3=line+w*d;
            for(int i=0;i<PSVisWidth;i++){
                int x=i*step;
                int sum=r0[x+a]+r0[x+b]+r0[x+c]+r0[x+d]+r1[x+a]+r1[x+b]+r1[x+c]+r1[x+d]+
                        r2[x+a]+r2[x+b]+r2[x+c]+r2[x+d]+r3[x+a]+r3[x+b]+r3[x+c]+r3[x+d];
                int u=top[x+left]+top[x+right]+bottom[x+left]+bottom[x+right];
                int v=top[x+left+1]+top[x+right+1]+bottom[x+left+1]+bottom[x+right+1];
                out.cell[j*PSVisWidth+i]={uint16_t(sum),uint8_t((u+2)/4),uint8_t((v+2)/4)};
            }
        }
        return true;
    }
public:
    // hz == 0 is a hard bypass, including signature calculation.
    Plan decide(PSFramePlan delivery,const uint8_t *pixels,int w,int h,double t,
                unsigned hz,unsigned refresh,bool replaced,double age){
        Plan result;
        bool reset = replaced || width!=w || height!=h || target!=hz || screen!=refresh;
        if(reset || !hz) {
            width=w; height=h; target=hz; screen=refresh;
            valid=false; wasBlack=true; prior=0; lastChange=0;
            content={}; clock={}; recent=0;
            delivery.reset=true;
            delivery.inserts=0;
        }
        if(!hz){result.frame=delivery;return result;}
        PSVisual current;
        bool read=sample(current,pixels,w,h);
        bool measured=valid&&read;
        if(!measured || t-content.lastTime>.165)recent=0;
        bool changed=!measured || PSChangedRelative(PSCompare(&current,&last),&recent,false);
        if(read)last=current;
        valid=read;
        bool urgent=age>.012 || delivery.urgent;
        auto held=PSContentObserve(&content,t,delivery,measured,changed,urgent);
        result.omit=held.omit;
        if(held.omit)return result;
        result.moving=changed && (measured || !read);
        auto &p=result.frame;
        p=PSAtTarget(&clock,held.frame,hz,result.moving,urgent);
        p.screen=refresh;
        if(!result.moving)p.filling=false;
        PSLatency empty{};
        p.budget=PSDeadline(&empty,hz,t);
        int sum=0,bright=0,widespread=0;
        constexpr int count=32*18;
        for(int j=0;j<18;j++)for(int i=0;i<32;i++){
            uint8_t value=pixels[((2*j+1)*h/36)*w+(2*i+1)*w/64];
            auto &old=luma[j*32+i];
            int diff=abs(int(value)-old);
            sum+=diff; bright+=value>27; widespread+=diff>=12; old=value;
        }
        double change=prior?sum/double(count):0;
        result.cut=change>=48 || (change>=28 && change-lastChange>=20 && widespread*5>=count*4);
        result.black=bright<2;
        if(!prior || t<=prior || t-prior>=.075 || t-prior<=.012 ||
           result.cut || result.black || wasBlack || p.reset)p.inserts=0;
        lastChange=change; wasBlack=result.black; prior=t;
        return result;
    }
};
}
