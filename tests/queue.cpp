#include "queue.h"
#include "demo.h"
#include <cassert>
#include <cstdio>
#include <thread>
int main(){
    ps::Queue q;
    ps::Frame f;
    constexpr int w=640,h=360,pitch=w+32;
    std::vector<uint8_t> y(pitch*h,25),uv(pitch*h/2,128);
    assert(!q.push(w,h,y.data(),w-1,uv.data(),pitch,1));
    assert(!q.push(w+1,h,y.data(),pitch,uv.data(),pitch,1));
    assert(q.push(w,h,y.data(),pitch,uv.data(),pitch,1));
    y[(h-1)*pitch+w-1]=100;
    uv[(h/2-1)*pitch+w-1]=110;
    assert(q.push(w,h,y.data(),pitch,uv.data(),pitch,1.01));
    assert(q.take(f) && f.replaced && q.discarded==1 && q.delivered==2);
    assert(f.data[w*h-1]==100 && f.data.back()==110 && f.data.size()==w*h*3/2);
    ps::Timeline timeline;
    int added=0;
    for(int i=0;i<120;i++){
        double now=5+i/30.;
        std::vector<uint8_t> buf;
        ps::chart(buf,w,h,i);
        assert(q.push(w,h,buf.data(),w,buf.data()+w*h,w,now));
        assert(q.take(f) && !f.replaced);
        auto p=timeline.decide(f.plan,f.data.data(),w,h,now,60,60,false,.001);
        added+=PSFit(p.frame,.001,.002);
    }
    assert(added>=100);
    std::thread producer([&]{
        for(int i=0;i<200;i++)assert(q.push(w,h,y.data(),pitch,uv.data(),pitch,20+i/60.));
    });
    int read=0;
    while(q.delivered<322)if(q.take(f)){read++;assert(f.data.back()==110);}
    producer.join();
    if(q.take(f))read++;
    assert(read+int(q.discarded)==201);
    printf("PASS bounded queue, padded NV12, synthetic chart: %d eligible phases in 120 frames\n",added);
}
