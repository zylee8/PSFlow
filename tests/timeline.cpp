#include "timeline.h"
#include <cstdio>
#include <cstdlib>
#include <vector>
#include <algorithm>
#define REQUIRE(x) do {if(!(x)){std::fprintf(stderr,"line %d: %s\n",__LINE__,#x);std::exit(1);}}while(0)
int main(){
    constexpr int w=640,h=360;
    std::vector<uint8_t> data(w*h*3/2,128);
    for(int mode=0;mode<4;mode++) {
        ps::Timeline pipe;
        PSCadence input{};
        int omitted=0,requested=0;
        for(int i=0;i<180;i++){
            double t=1+i/60.;
            int index=mode==1?i/2:mode==2?0:i;
            std::fill_n(data.data(),w*h,50);
            for(int y=32;y<288;y++)std::fill_n(data.data()+y*w+index*4%500,120,180);
            auto p=pipe.decide(PSObserve(&input,t,false),data.data(),w,h,t,mode==3?0:120,120,false,.001);
            if(i>30){omitted+=p.omit;requested+=p.frame.inserts;}
        }
        if(mode==0)REQUIRE(requested==149&&omitted==0);
        if(mode==1)REQUIRE(omitted>=73&&requested>=210);
        if(mode>1)REQUIRE(!requested&&!omitted);
        std::printf("NV12 mode %d: omitted %d, requested %d\n",mode,omitted,requested);
        std::fill_n(data.data(),w*h,235);
        auto cut=pipe.decide(PSObserve(&input,4,false),data.data(),w,h,4,120,120,false,.001);
        REQUIRE(!cut.frame.inserts && (mode==3 || cut.cut));
        std::fill_n(data.data(),w*h,16);
        auto black=pipe.decide(PSObserve(&input,4.017,false),data.data(),w,h,4.017,120,120,false,.001);
        REQUIRE(!black.frame.inserts && black.black);
        auto reset=pipe.decide(PSObserve(&input,4.034,false),data.data(),w,h,4.034,120,120,true,.001);
        REQUIRE(reset.frame.reset && !reset.frame.inserts);
    }
    puts("PASS shared NV12 timeline: native, held, static, bypass, cut, black and overwrite");
}
