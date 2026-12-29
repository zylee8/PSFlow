// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
#include "gpu.h"
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi1_3.h>
#include <wrl/client.h>
#include <algorithm>
#include <array>
#include <string>
#include <thread>
#include "motion.inc"

namespace ps {
using Microsoft::WRL::ComPtr;
namespace {
void check(HRESULT hr,const wchar_t *stage){
    if(FAILED(hr)){
        wchar_t code[32]{};
        swprintf(code,32,L" (0x%08lX)",static_cast<unsigned long>(hr));
        throw std::wstring(stage)+code;
    }
}
struct Surface {
    UINT w=0,h=0;
    ComPtr<ID3D11Texture2D> texture;
    ComPtr<ID3D11ShaderResourceView> view;
    ComPtr<ID3D11RenderTargetView> target;
    void make(ID3D11Device *dev,UINT width,UINT height,DXGI_FORMAT fmt,bool render=true) {
        *this=Surface{}; w=width; h=height;
        D3D11_TEXTURE2D_DESC d{};
        d.Width=w;d.Height=h;d.MipLevels=d.ArraySize=1;
        d.Format=fmt; d.SampleDesc.Count=1;
        d.BindFlags=D3D11_BIND_SHADER_RESOURCE|(render?D3D11_BIND_RENDER_TARGET:0);
        check(dev->CreateTexture2D(&d,nullptr,&texture),L"创建纹理失败");
        check(dev->CreateShaderResourceView(texture.Get(),nullptr,&view),L"无法读取纹理");
        if(render)check(dev->CreateRenderTargetView(texture.Get(),nullptr,&target),L"无法创建渲染目标");
    }
};
struct Params {float w,h,gw,gh,phase,coarse,pad[2];};
struct Level { Surface pair,left,right,field; };
struct Picture {Surface y,uv;};
struct Handle {
    HANDLE value=nullptr;
    ~Handle(){if(value)CloseHandle(value);}
};
enum Pass { Pair,Shrink,Pack,Estimate,Original,Warp,Total };
ComPtr<ID3DBlob> compile(const char *entry,const char *profile) {
    ComPtr<ID3DBlob> blob,error;
    HRESULT rc=D3DCompile(shaderSource,sizeof(shaderSource)-1,"motion.hlsl",nullptr,nullptr,entry,
        profile,D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_OPTIMIZATION_LEVEL3,0,&blob,&error);
    if(FAILED(rc) && error){
        const char *s=static_cast<const char*>(error->GetBufferPointer());
        std::string msg(s,std::min<size_t>(error->GetBufferSize(),300));
        throw std::wstring(L"HLSL 编译失败  ")+std::wstring(msg.begin(),msg.end());
    }
    check(rc,L"无法编译着色器");
    return blob;
}
}
struct Display::Impl {
    HWND window;
    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> ctx;
    ComPtr<IDXGISwapChain2> swap;
    ComPtr<ID3D11RenderTargetView> back;
    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11PixelShader> ps[Total];
    ComPtr<ID3D11SamplerState> sampler;
    ComPtr<ID3D11Buffer> constants;
    ComPtr<ID3D11Query> fence;
    Handle timer,ready;
    UINT outW=0,outH=0;
    Picture frame[2];
    Level levels[4];
    int current=0;
    bool busy=false, acquired=false;
    double cost=.002, prior=0;
    Timeline cadence;

    explicit Impl(HWND hwnd):window(hwnd){
        D3D_FEATURE_LEVEL feature=D3D_FEATURE_LEVEL_11_0;
        check(D3D11CreateDevice(nullptr,hwnd?D3D_DRIVER_TYPE_HARDWARE:D3D_DRIVER_TYPE_WARP,
            nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,&feature,1,D3D11_SDK_VERSION,
            &device,nullptr,&ctx),L"无法启动 Direct3D 11，请检查显卡与驱动");
        auto b=compile("quad","vs_5_0");
        check(device->CreateVertexShader(b->GetBufferPointer(),b->GetBufferSize(),nullptr,&vs),L"创建顶点着色器失败");
        const char *names[]={"pairLuma","shrink","packRows","estimate","original","warp"};
        for(int i=0;i<Total;i++){
            b=compile(names[i],"ps_5_0");
            check(device->CreatePixelShader(b->GetBufferPointer(),b->GetBufferSize(),nullptr,&ps[i]),L"创建像素着色器失败");
        }
        D3D11_SAMPLER_DESC s{};
        s.Filter=D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
        s.AddressU=s.AddressV=s.AddressW=D3D11_TEXTURE_ADDRESS_CLAMP;
        s.MaxAnisotropy=1;s.ComparisonFunc=D3D11_COMPARISON_NEVER;
        check(device->CreateSamplerState(&s,&sampler),L"创建采样器失败");
        D3D11_BUFFER_DESC cb{};
        cb.ByteWidth=sizeof(Params);cb.BindFlags=D3D11_BIND_CONSTANT_BUFFER;
        check(device->CreateBuffer(&cb,nullptr,&constants),L"无法初始化 GPU 参数");
        D3D11_QUERY_DESC q{D3D11_QUERY_EVENT,0};
        check(device->CreateQuery(&q,&fence),L"无法创建 GPU 完成查询");
        ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        ctx->VSSetShader(vs.Get(),nullptr,0);
        ctx->PSSetSamplers(0,1,sampler.GetAddressOf());
        ctx->PSSetConstantBuffers(0,1,constants.GetAddressOf());
        if(!hwnd)return;
        ComPtr<IDXGIDevice> dx;
        ComPtr<IDXGIAdapter> adapter;
        ComPtr<IDXGIFactory2> factory;
        check(device.As(&dx),L"DXGI 不可用");
        check(dx->GetAdapter(&adapter),L"找不到显卡");
        check(adapter->GetParent(IID_PPV_ARGS(&factory)),L"无法创建交换链");
        DXGI_SWAP_CHAIN_DESC1 desc{};
        desc.Width=desc.Height=2;
        desc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;desc.SampleDesc.Count=1;
        desc.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount=2;desc.SwapEffect=DXGI_SWAP_EFFECT_FLIP_DISCARD;
        desc.Flags=DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT;
        ComPtr<IDXGISwapChain1> sc;
        check(factory->CreateSwapChainForHwnd(device.Get(),hwnd,&desc,nullptr,nullptr,&sc),L"无法创建低延迟交换链");
        factory->MakeWindowAssociation(GetAncestor(hwnd,GA_ROOT),DXGI_MWA_NO_ALT_ENTER);
        check(sc.As(&swap),L"DXGI 1.3 不可用");
        check(swap->SetMaximumFrameLatency(1),L"无法限制渲染队列");
        ready.value=swap->GetFrameLatencyWaitableObject();
        timer.value=CreateWaitableTimerExW(nullptr,nullptr,0x2,TIMER_ALL_ACCESS); // high resolution
        if(!timer.value)timer.value=CreateWaitableTimerW(nullptr,FALSE,nullptr);
    }
    ~Impl(){
        // Release every flip-model reference before flushing the old HWND.
        back.Reset();
        swap.Reset();
        if(ctx){ctx->ClearState();ctx->Flush();}
    }
    void until(double t) {
        double wait=t-seconds();
        if(wait<=.00008)return;
        LARGE_INTEGER due{};
        due.QuadPart=-static_cast<LONGLONG>(wait*1e7);
        if(timer.value && SetWaitableTimer(timer.value,&due,0,nullptr,nullptr,FALSE))
            WaitForSingleObject(timer.value,30);
        else std::this_thread::sleep_for(std::chrono::duration<double>(wait));
    }
    bool resize(){
        RECT rect{};
        if(!GetClientRect(window,&rect)||rect.right<2||rect.bottom<2||IsIconic(GetAncestor(window,GA_ROOT)))return false;
        if(UINT(rect.right)==outW&&UINT(rect.bottom)==outH)return true;
        outW=rect.right;outH=rect.bottom;
        ctx->OMSetRenderTargets(0,nullptr,nullptr);back.Reset();
        check(swap->ResizeBuffers(0,outW,outH,DXGI_FORMAT_UNKNOWN,
               DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT),L"调整画面大小失败");
        ComPtr<ID3D11Texture2D> buffer;
        check(swap->GetBuffer(0,IID_PPV_ARGS(&buffer)),L"无法获取显示缓冲区");
        check(device->CreateRenderTargetView(buffer.Get(),nullptr,&back),L"初始化显示缓冲区失败");
        return true;
    }
    void upload(const Frame &f){
        current^=1;
        UINT w=f.w,h=f.h;
        if(frame[current].y.w!=w||frame[current].y.h!=h){
            for(auto &pic:frame){
                pic.y.make(device.Get(),w,h,DXGI_FORMAT_R8_UNORM,false);
                pic.uv.make(device.Get(),w/2,h/2,DXGI_FORMAT_R8G8_UNORM,false);
            }
            for(auto &l:levels){
                w=(w+1)/2; h=(h+1)/2;
                l.pair.make(device.Get(),w,h,DXGI_FORMAT_R8G8_UNORM);
                l.left.make(device.Get(),w+6,h,DXGI_FORMAT_R8G8B8A8_UNORM);
                l.right.make(device.Get(),w+6,h,DXGI_FORMAT_R8G8B8A8_UNORM);
                l.field.make(device.Get(),(w+3)/4,(h+3)/4,DXGI_FORMAT_R16G16_FLOAT);
            }
        }
        auto &pic=frame[current];
        ctx->UpdateSubresource(pic.y.texture.Get(),0,nullptr,f.data.data(),f.w,0);
        ctx->UpdateSubresource(pic.uv.texture.Get(),0,nullptr,f.data.data()+f.w*f.h,f.w,0);
    }
    void draw(Pass pass,ID3D11RenderTargetView *dst,UINT w,UINT h,Surface &a,
              Surface *b=nullptr,Surface *field=nullptr,ID3D11RenderTargetView *second=nullptr,float phase=0){
        ID3D11ShaderResourceView *in[]={a.view.Get(),b?b->view.Get():nullptr,
            pass>=Original?frame[current^1].uv.view.Get():nullptr,
            pass>=Original?frame[current].uv.view.Get():nullptr,field?field->view.Get():nullptr};
        Params c{float(a.w),float(a.h),field?float(field->w):1.f,field?float(field->h):1.f,phase,field?0.f:1.f,{}};
        ctx->UpdateSubresource(constants.Get(),0,nullptr,&c,0,0);
        D3D11_VIEWPORT vp{0,0,float(w),float(h),0,1};
        if(pass>=Original) {
            float scale=std::min(float(w)/a.w,float(h)/a.h);
            vp.Width=scale*a.w; vp.Height=scale*a.h;
            vp.TopLeftX=std::max(0.f,(w-vp.Width)*.5f);vp.TopLeftY=std::max(0.f,(h-vp.Height)*.5f);
            const float black[]={0,0,0,1};
            ctx->ClearRenderTargetView(dst,black);
        }
        ID3D11RenderTargetView *targets[]={dst,second};
        ctx->OMSetRenderTargets(second?2:1,targets,nullptr);
        ctx->RSSetViewports(1,&vp);
        ctx->PSSetShader(ps[pass].Get(),nullptr,0);
        ctx->PSSetShaderResources(0,5,in);
        ctx->Draw(3,0);
        ID3D11ShaderResourceView *empty[5]{};
        ctx->PSSetShaderResources(0,5,empty);
        ctx->OMSetRenderTargets(0,nullptr,nullptr);
    }
    void motion(){
        for(int i=0;i<4;i++){
            auto &l=levels[i];
            draw(i?Shrink:Pair,l.pair.target.Get(),l.pair.w,l.pair.h,
                 i?levels[i-1].pair:frame[current^1].y,i?nullptr:&frame[current].y);
            draw(Pack,l.left.target.Get(),l.left.w,l.left.h,l.pair,nullptr,nullptr,l.right.target.Get());
        }
        for(int i=3;i>=0;i--){
            auto &l=levels[i];
            draw(Estimate,l.field.target.Get(),l.field.w,l.field.h,l.left,&l.right,i==3?nullptr:&levels[i+1].field);
        }
    }
    void render(ID3D11RenderTargetView *dst,UINT w,UINT h,float phase){
        draw(phase<1?Warp:Original,dst,w,h,frame[current^1].y,&frame[current].y,
            phase<1?&levels[0].field:nullptr,nullptr,phase);
    }
    bool complete() {
        if(busy){
            HRESULT hr=ctx->GetData(fence.Get(),nullptr,0,D3D11_ASYNC_GETDATA_DONOTFLUSH);
            check(hr,L"GPU 任务查询失败");busy=hr==S_FALSE;
        }
        return !busy;
    }
    bool show(float phase,double due,double arrival,double spacing,Monitor &meter){
        bool real=phase>=1;
        double latest=arrival+PSMaxFrameAge;
        if(!real)latest=std::min(due+.0045,latest-spacing);
        if(seconds()>latest)return false;
        if(ready.value&&!acquired){
            auto timeout=DWORD(std::max(0.,(latest-seconds())*1000.));
            DWORD r=WaitForSingleObject(ready.value,timeout);
            if(r!=WAIT_OBJECT_0)return false;
            acquired=true;
        }
        until(due);
        if(seconds()>latest)return false;
        render(back.Get(),outW,outH,phase);
        HRESULT hr=swap->Present(1,0);
        acquired=false;
        check(hr,L"显卡未能提交画面，请停止后重试");
        if(hr!=S_OK)return false;
        meter.submitted++;
        if(!real)meter.generated++;
        return true;
    }
    void play(Queue &queue,Monitor &meter,const std::atomic<bool> &stop){
        Frame f;
        bool invalid=true;
        double resume=0, backoff=.25;
        while(!stop){
            if(!queue.take(f))continue;
            if(!resize()||seconds()-f.received>PSMaxFrameAge){
                meter.rejected++; invalid=true;continue;
            }
            unsigned screen=meter.screen.load();
            unsigned hz=screen<60?0:std::min(screen,meter.target.load());
            auto decision=cadence.decide(f.plan,f.data.data(),f.w,f.h,f.received,
                hz,screen,invalid||f.replaced,seconds()-f.received);
            if(decision.omit)continue;
            invalid=false;
            auto plan=decision.frame;
            if(plan.reset)prior=0;
            meter.width=f.w;meter.height=f.h;
            upload(f);
            unsigned fit=hz&&seconds()>=resume&&complete()?PSFit(plan,seconds()-f.received,cost):0;
            if(fit){
                double start=seconds(),expiry=f.received+PSWorkLimit(plan);
                if(start<expiry){
                    motion();
                    ctx->End(fence.Get());ctx->Flush();busy=true;
                    while(!complete() && seconds()<expiry && !stop)until(seconds()+.00025);
                    double elapsed=seconds()-start;
                    cost=cost*.85+.15*std::min(.006,elapsed);
                }
                if(busy || seconds()>=expiry){
                    // A queued D3D11 pass cannot be pre-empted. Let subsequent
                    // originals through directly before trying flow again.
                    fit=0;plan.urgent=true;
                    resume=seconds()+backoff;backoff=std::min(2.,backoff*2.);
                }else backoff=.25;
            }
            double now=seconds();
            auto timing=fit?PSPace(plan,f.received,now,prior,fit):PSPresentation{now,0,0,false};
            for(unsigned j=0;j<timing.count&&!stop;j++){
                double due=timing.real-(timing.count-j)*timing.step;
                float phase=float(j+1)/(timing.count+1);
                if(!show(phase,due,f.received,1./screen,meter))meter.rejected++;
            }
            if(!stop){
                if(show(1,timing.real,f.received,0,meter))prior=timing.real;
                else {meter.rejected++;prior=0;invalid=true;}
            }
        }
    }
    // A deterministic, offscreen WARP probe: two translated synthetic luma
    // patterns. The original and midpoint must differ and retain contrast.
    int test(){
        Frame f; f.w=320;f.h=180;
        f.data.resize(f.w*f.h*3/2,128);
        auto fill=[&](int shift){
            for(int y=0;y<f.h;y++)for(int x=0;x<f.w;x++){
                int u=std::max(0,x-shift);
                f.data[y*f.w+x]=uint8_t(40+((u/9*31+y/7*17+u/37*19)%156));
            }
            upload(f);
        };
        fill(0); fill(8); motion();
        Surface target;
        target.make(device.Get(),f.w,f.h,DXGI_FORMAT_B8G8R8A8_UNORM);
        D3D11_TEXTURE2D_DESC desc{};
        target.texture->GetDesc(&desc);
        desc.Usage=D3D11_USAGE_STAGING;desc.BindFlags=0;desc.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
        ComPtr<ID3D11Texture2D> cpu;
        check(device->CreateTexture2D(&desc,nullptr,&cpu),L"无法创建自检缓冲区");
        std::vector<uint8_t> direct(f.w*f.h);
        int mismatch=0,different=0,nearMid=0,tooDark=0;
        for(int n=0;n<2;n++){
            render(target.target.Get(),f.w,f.h,n?.5f:1.f);
            ctx->CopyResource(cpu.Get(),target.texture.Get());
            D3D11_MAPPED_SUBRESOURCE m{};
            check(ctx->Map(cpu.Get(),0,D3D11_MAP_READ,0,&m),L"GPU 自检读回失败");
            for(int y=0;y<f.h;y++)for(int x=0;x<f.w;x++){
                int i=y*f.w+x;
                auto v=static_cast<uint8_t*>(m.pData)[y*m.RowPitch+4*x];
                if(!n){
                    direct[i]=v;
                    mismatch+=abs(int(v)-int((f.data[i]-16)*255/219))>2;
                }else{
                    different+=abs(int(v)-direct[i])>4;
                    tooDark+=v<12;
                    // A +8-pixel pan places the middle at x+4 relative to B.
                    if(x+4<f.w&&abs(int(v)-direct[i+4])<=6)nearMid++;
                }
            }
            ctx->Unmap(cpu.Get(),0);
        }
        return mismatch>40?21:(different<100||tooDark>80||nearMid<f.w*f.h/2)?22:0;
    }
};
Display::Display(HWND w):p(std::make_unique<Impl>(w)){}
Display::~Display()=default;
void Display::present(Queue &q,Monitor &m,const std::atomic<bool> &s){p->play(q,m,s);}
int Display::probe(){Display d(nullptr);return d.p->test();}
}
