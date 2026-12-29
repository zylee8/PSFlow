#pragma once
#include "app.h"
#include "gpu.h"
#include "demo.h"
#include <thread>
#include <utility>
namespace ps {
enum Source { Lan, Card, Demo };
struct ComScope {
    HRESULT hr=CoInitializeEx(nullptr,COINIT_MULTITHREADED);
    ~ComScope(){if(SUCCEEDED(hr))CoUninitialize();}
};
struct Session final : Sink {
    Queue input;
    Monitor stats;
    std::thread worker;
    std::atomic<bool> done{false},audioFailed{false};
    bool pairing=false;
    std::mutex mutex;
    std::wstring note;
    std::unique_ptr<Sound> sound;
    void status(const std::wstring &message) override{
        std::lock_guard<std::mutex> guard(mutex);note=message;
    }
    std::wstring message(){
        std::lock_guard<std::mutex> guard(mutex);
        return note+(audioFailed?L"   ·   无法播放音频，请检查默认输出。":L"");
    }
    void video(int w,int h,const uint8_t *y,int ys,const uint8_t *uv,int uvs) override {
        if(!stop&&!input.push(w,h,y,ys,uv,uvs,seconds()))status(L"不支持的视频尺寸或行跨度。");
    }
    void audio(const int16_t *pcm,size_t samples,int channels,int rate) override{
        if(!stop && sound && !sound->play(pcm,samples,channels,rate,stats.volume.load()))audioFailed=true;
    }
    void demo(int w,bool tone){
        status(L"离线演示  ·  30 帧/秒的合成画面。播放时可切换插帧目标，对比运动效果。");
        int h=w*9/16,n=0;
        std::vector<uint8_t> buf;
        int16_t pcm[1600*2]{};
        using namespace std::chrono;
        auto start=steady_clock::now();
        while(!stop){
            chart(buf,w,h,n);
            video(w,h,buf.data(),w,buf.data()+w*h,w);
            if(tone){
                for(int j=0;j<1600;j++){
                    int k=n%60*1600+j;
                    pcm[2*j]=pcm[2*j+1]=k<6000?int16_t(4500*std::sin(6.2831853*k*523.25/48000)*std::sin(3.14159265*k/6000)):0;
                }
                audio(pcm,1600,2,48000);
            }
            n++;
            auto next=start+microseconds(n*1000000LL/30);
            if(steady_clock::now()>next+milliseconds(35))start=steady_clock::now()-microseconds(n*1000000LL/30);
            else std::this_thread::sleep_until(next);
        }
    }
    void run(HWND surface,Source src,Settings &cfg,bool tone){
        ComScope com;
        if(FAILED(com.hr)){status(L"无法初始化 Windows 多媒体线程。");return;}
        if(pairing){remote(cfg,*this,true);return;}
        Display display(surface);
        if(stop)return;
        sound=std::make_unique<Sound>();
        std::thread producer([&]{
            ComScope mta;
            try {
                if(FAILED(mta.hr))status(L"无法启动输入线程。");
                else if(!stop){
                    if(src==Lan)remote(cfg,*this,false);
                    else if(src==Card)capture(cfg,*this);
                    else demo(cfg.width,tone);
                }
            } catch(...){ status(L"输入端无法继续。请停止后重试。"); }
            stop=true;
        });
        try {display.present(input,stats,stop);}
        catch(...){stop=true;producer.join();throw;}
        stop=true;producer.join();
    }
    void start(HWND surface,Source src,Settings cfg,bool pairOnly,bool tone){
        pairing=pairOnly;
        status(pairing?L"正在配对…":L"正在初始化 Direct3D 11 和视频输入…");
        worker=std::thread([this,surface,src,cfg=std::move(cfg),tone]() mutable {
            try {run(surface,src,cfg,tone);}
            catch(const std::wstring &s){status(s);}
            catch(...){status(L"无法启动播放，请检查系统媒体组件。");}
            for(auto s:{&cfg.pin,&cfg.login,&cfg.account})if(!s->empty())SecureZeroMemory(s->data(),s->size()*sizeof(wchar_t));
            sound.reset();
            done=true;
        });
    }
    ~Session(){stop=true;if(worker.joinable())worker.join();}
};
}
