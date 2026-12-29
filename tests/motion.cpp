// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// CPU model for tests/motion.py. No D3D, driver, timing or hardware simulation.
// Pixel coordinates and pass order match gpu.cpp. R8 channels round to UNORM8,
// while field components stay in float (integer motion candidates fit in FP16).
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <vector>
using float2 = float __attribute__((ext_vector_type(2)));
using float3 = float __attribute__((ext_vector_type(3)));
using float4 = float __attribute__((ext_vector_type(4)));
using int2 = int __attribute__((ext_vector_type(2)));
using int3 = int __attribute__((ext_vector_type(3)));
using std::abs;
using std::sqrt;
using std::clamp;
static float4 abs(float4 v) { return __builtin_elementwise_abs(v); }
static float4 min(float4 v,float n) { return __builtin_elementwise_min(v,(float4)n); }
static float2 round(float2 v) { return {std::nearbyint(v.x),std::nearbyint(v.y)}; }
static float dot(float2 a,float2 b) { return a.x*b.x+a.y*b.y; }
static float dot(float4 a,float4 b) { return dot(a.xy,b.xy)+dot(a.zw,b.zw); }
static float3 saturate(float3 v) { for(int k=0;k<3;k++)v[k]=clamp(v[k],0.f,1.f); return v; }
static float smoothstep(float lo,float hi,float x) {
    float t=clamp((x-lo)/(hi-lo),0.f,1.f); return t*t*(3-2*t);
}
template<class V> static V lerp(V a,V b,float t) { return a+t*(b-a); }
static float4 join(float3 rgb,int a){return {rgb.x,rgb.y,rgb.z,float(a)};}
static float4 join(float x,float y,float z,float w){return {x,y,z,w};}
struct Image {
    int w=0,h=0;
    std::vector<float4> pixels;
    Image(int x=0,int y=0):w(x),h(y),pixels(w*h){}
    float2 size() const {return {float(w),float(h)};}
    float4 get(int x,int y) const {return pixels[clamp(x,0,w-1)+w*clamp(y,0,h-1)];}
    float4& at(int x,int y){return pixels.at(x+y*w);}
};
struct Texture {
    const Image *im=nullptr;
    float4 SampleLevel(int,float2 uv,int) const {
        float2 p=uv*im->size()-.5f;
        int x=int(std::floor(p.x)),y=int(std::floor(p.y));
        float u=p.x-x,v=p.y-y;
        return lerp(lerp(im->get(x,y),im->get(x+1,y),u),
                    lerp(im->get(x,y+1),im->get(x+1,y+1),u),v);
    }
    float4 Load(int3 xy) const {return im->get(xy.x,xy.y);}
};
static Texture tA,tB,uvA,uvB,flow;
static float2 grid,extent;
static float phase,coarse;
static const int bilinear=0;
struct Vertex {float4 pos; float2 uv;};
#define float2(x,y) (float2{float(x),float(y)})
#define float3(x,y,z) (float3{float(x),float(y),float(z)})
#define float4(...) join(__VA_ARGS__)
#define int2(v) __builtin_convertvector(v,int2)
#define int3(x,y,z) (int3{x,y,z})
#include "motion_cpu.inc"
#undef float2
#undef float3
#undef float4
#undef int2
#undef int3

static float quant(float v){return std::nearbyint(255*clamp(v,0.f,1.f))/255;}
static float4 pack(float2 v){return {quant(v.x),quant(v.y),0,1};}
template<class Fn> static void visit(Image &im,Fn evaluate){
    for(int y=0;y<im.h;++y)for(int x=0;x<im.w;++x){
        float2 p={x+.5f,y+.5f};
        Vertex i{{p.x,p.y,0,1},p/im.size()};
        im.at(x,y)=evaluate(i,x,y);
    }
}
static Image estimateField(const Image &a,const Image &b){
    struct Level{Image pair,left,right,field;} level[4];
    int w=a.w,h=a.h;
    for(int n=0;n<4;++n){
        auto &l=level[n];
        w=(w+1)/2;h=(h+1)/2;
        l={Image(w,h),Image(w+6,h),Image(w+6,h),Image((w+3)/4,(h+3)/4)};
        tA={n?&level[n-1].pair:&a}; tB={&b}; extent=tA.im->size();
        visit(l.pair,[&](Vertex i,int,int){return pack(n?shrink(i):pairLuma(i));});
        tA={&l.pair}; extent=tA.im->size();
        visit(l.left,[&](Vertex i,int x,int y){
            auto row=packRows(i); l.right.at(x,y)=row.b; return row.a;
        });
    }
    for(int n=3;n>=0;--n){
        auto &l=level[n];
        coarse=n==3; flow={n==3?nullptr:&level[n+1].field};
        grid=flow.im?flow.im->size():float2{1,1};
        tA={&l.left}; tB={&l.right}; extent=tA.im->size();
        visit(l.field,[&](Vertex i,int,int){
            float2 v=estimate(i);return float4{v.x,v.y,0,1};
        });
    }
    return std::move(level[0].field);
}
static bool test(int dx,int dy,bool repeat=false,float target=.5f){
    constexpr int w=320,h=180;
    Image a(w,h),b(w,h),chroma(w/2,h/2),output(w,h);
    auto pattern=[repeat](int x,int y){
        x=clamp(x,0,w-1); y=clamp(y,0,h-1);
        if(repeat)return (40+((x/9*31+y/7*17+x/37*19)%156))/255.f;
        return std::nearbyint(128.f+36.f*std::sin(.069f*x+.023f*y)+26.f*std::sin(.097f*y-.043f*x)
            +26.f*std::cos(.0017f*x*y)+16.f*std::cos(.23f*x+.18f*y))/255.f;
    };
    for(int y=0;y<h;++y)for(int x=0;x<w;++x){
        a.at(x,y).x=pattern(x,y);
        b.at(x,y).x=pattern(x-dx,y-dy);
    }
    for(auto &v:chroma.pixels)v={128/255.f,128/255.f,0,1};
    Image field=estimateField(a,b);
    tA={&a}; tB={&b}; uvA=uvB={&chroma}; flow={&field};
    extent=a.size(); grid=field.size(); phase=target;
    double mae=0,blend=0;
    float maxError=0,directError=0;
    visit(output,[&](Vertex i,int x,int y){
        float4 value=warp(i);
        float direct=quant((255*b.get(x,y).x-16)/219);
        directError=std::max(directError,255*abs(direct-quant(original(i).x)));
        float expected=quant((255*pattern(x-int(dx*phase),y-int(dy*phase))-16)/219);
        float baseline=quant((255*lerp(a.get(x,y).x,b.get(x,y).x,phase)-16)/219);
        float error=255*abs(expected-quant(value.x));
        maxError=std::max(maxError,error);
        mae+=error; blend+=255*abs(expected-baseline);
        return value;
    });
    mae/=w*h; blend/=w*h;
    bool still=!dx&&!dy;
    // Reject invalid direct conversion and any motion on identical inputs.
    // Require a 20% reduction in MAE on multiscale textures. Repeated
    // stripes are more ambiguous but must still beat simple blending.
    bool ok=std::isfinite(mae)&&directError<=1.01f;
    if(still){
        ok &= maxError<=1.01f;
        for(auto v:field.pixels)if(v.x!=0||v.y!=0)ok=false;
    }else ok &= mae<(repeat?1.0:.8)*blend;
    const char *state=ok?"PASS":"FAIL";
    std::printf("%s %s (%d,%d) t=%.2f MAE %.4f / blend %.4f, max %.2f (8-bit)\n",
        state,repeat?"repeated":"multiscale",dx,dy,phase,mae,blend,maxError);
    return ok;
}
int main(){
    bool ok=test(0,0);
    for(float t:{.25f,.5f,.75f})ok&=test(8,0,false,t);
    ok&=test(-8,4);
    ok&=test(8,0,true);
    return ok?0:1;
}
