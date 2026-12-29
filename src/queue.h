#pragma once
#include "timeline.h"
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <vector>

namespace ps {
inline double seconds() {
    return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
struct Frame {
    int w=0,h=0;
    std::vector<uint8_t> data;
    double received=0;
    PSFramePlan plan{};
    bool replaced=false;
};
// Retain at most the newest waiting picture. Swap storage with the renderer.
// A replacement invalidates the optical-flow reference, never the input clock.
class Queue {
    PSCadence cadence{};
    Frame next;
    std::mutex lock;
    std::condition_variable cv;
    bool pending=false;
public:
    std::atomic<unsigned> delivered{0},discarded{0};
    bool push(int w,int h,const uint8_t *y,int ys,const uint8_t *uv,int cs,double time){
        if(!y||!uv||w<64||h<64||w>3840||h>2160||((w|h)&1)||ys<w||cs<w)return false;
        std::lock_guard<std::mutex> hold(lock);
        next.replaced=pending;
        if(pending)discarded++;
        next.received=time; next.w=w; next.h=h;
        next.plan=PSObserve(&cadence,time,false);
        next.data.resize(size_t(w)*h*3/2);
        auto copy=[&](uint8_t *dst,const uint8_t *src,int stride,int rows){
            if(stride==w)memcpy(dst,src,w*rows);
            else for(int i=0;i<rows;i++)memcpy(dst+i*w,src+size_t(i)*stride,w);
        };
        copy(next.data.data(),y,ys,h);
        copy(next.data.data()+w*h,uv,cs,h/2);
        delivered++; pending=true;
        cv.notify_one();
        return true;
    }
    bool take(Frame &out){
        std::unique_lock<std::mutex> hold(lock);
        if(!cv.wait_for(hold,std::chrono::milliseconds(20),[&]{return pending;}))return false;
        std::swap(out,next);
        pending=false;
        return true;
    }
};
}
