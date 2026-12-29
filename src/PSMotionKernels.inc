// MSL embedded at build time for installations with only Command Line Tools.
#define PS_MSL(...) #__VA_ARGS__
static NSString *const PSFlowMotionSource=@"#include <metal_stdlib>\n" PS_MSL(
using namespace metal;
constexpr sampler bilinear(coord::pixel,address::clamp_to_edge,filter::linear);
constexpr sampler unit(coord::normalized,address::clamp_to_edge,filter::linear);

kernel void pairLuma(texture2d<half,access::sample> a [[texture(0)]],
                     texture2d<half,access::sample> b [[texture(1)]],
                     texture2d<half,access::write> dest [[texture(2)]],
                     uint2 xy [[thread_position_in_grid]]) {
    float2 p=float2(xy)*2.f+1.f;
    dest.write(half4(a.sample(bilinear,p).r,b.sample(bilinear,p).r,0.h,1.h),xy);
}
kernel void shrink(texture2d<half,access::sample> src [[texture(0)]],
                   texture2d<half,access::write> dest [[texture(1)]],
                   uint2 xy [[thread_position_in_grid]]) {
    dest.write(src.sample(bilinear,float2(xy)*2.f+1.f),xy);
}

// Each motion candidate samples the same four horizontal taps. Pre-pack
// them into channels once per level. The three-pixel border on each side
// makes bilinear sampling match the original clamped taps at both edges.
kernel void packRows(texture2d<half,access::read> image [[texture(0)]],
                     texture2d<half,access::write> left [[texture(1)]],
                     texture2d<half,access::write> right [[texture(2)]],
                     uint2 xy [[thread_position_in_grid]]) {
    half4 a,b;
    for(int i=0;i<4;i++){
        uint x=uint(clamp(int(xy.x)-6+2*i,0,int(image.get_width())-1));
        half2 values=image.read(uint2(x,xy.y)).xy;
        a[i]=values.x;b[i]=values.y;
    }
    left.write(a,xy);right.write(b,xy);
}

// Match patches symmetrically around the destination. A coarse estimate
// can cover large pans; an explicit stationary candidate protects the HUD.
inline float matchCost(texture2d<half,access::sample> left,texture2d<half,access::sample> right,
                       float2 p,float2 v) {
    half4 total=0.h;
    for(int y=-3;y<=3;y+=2) {
        float2 q=p+float2(3,y);
        half4 a=left.sample(bilinear,q-v*.5f);
        half4 b=right.sample(bilinear,q+v*.5f);
        total+=min(abs(a-b),half4(.24h));
    }
    return float(dot(total,half4(.0625h)));
}
kernel void estimate(texture2d<half,access::sample> left [[texture(0)]],
                     texture2d<half,access::sample> parent [[texture(1)]],
                     texture2d<half,access::write> field [[texture(2)]],
                     texture2d<half,access::sample> right [[texture(3)]],
                     constant uint &coarse [[buffer(0)]],
                     uint2 xy [[thread_position_in_grid]]) {
    float2 p=float2(xy)*4.f+2.f;
    float2 base=coarse?float2(0):round(float2(parent.sample(bilinear,p/8.f).xy)*2.f);
    float2 best=0.f;
    float bestCost=matchCost(left,right,p,best);
    if(bestCost>.001f) {
        int radius=coarse?5:2;
        for(int y=-radius;y<=radius;y++)for(int x=-radius;x<=radius;x++) {
            float2 v=base+float2(x,y);
            float displace=dot(v,v);
            if(displace==0.f)continue;
            float cost=matchCost(left,right,p,v)+.00045f*float(abs(x)+abs(y))+.00004f*sqrt(displace);
            if(cost<bestCost){bestCost=cost;best=v;}
        }
    }
    field.write(half4(half2(best),half(bestCost),1.h),xy);
}

inline float2 motion(texture2d<half,access::sample> field,float2 p,float phase) {
    float2 v=2.f*float2(field.sample(bilinear,p/8.f).xy);
    if(phase!=.5f)v=2.f*float2(field.sample(bilinear,(p+(.5f-phase)*v)/8.f).xy);
    return v;
}
kernel void warp(texture2d<half,access::sample> ay [[texture(0)]],
                 texture2d<half,access::sample> by [[texture(1)]],
                 texture2d<half,access::sample> ac [[texture(2)]],
                 texture2d<half,access::sample> bc [[texture(3)]],
                 texture2d<half,access::sample> field [[texture(4)]],
                 texture2d<half,access::write> dy [[texture(5)]],
                 texture2d<half,access::write> dc [[texture(6)]],
                 constant float &phase [[buffer(0)]],
                 uint2 xy [[thread_position_in_grid]]) {
    float2 p=float2(xy)+.5f;
    float2 v=motion(field,p,phase);
    half t=half(phase);
    half a=ay.sample(bilinear,p-phase*v).x;
    half b=by.sample(bilinear,p+(1.f-phase)*v).x;
    half origA=ay.sample(bilinear,p).x,origB=by.sample(bilinear,p).x;
    half err=abs(a-b),still=abs(origA-origB);
    half keep=smoothstep(.006h,.045h,err-still);
    half bias=mix(t,t<.5h?0.h:1.h,smoothstep(.06h,.24h,err)*.85h);
    half l=mix(mix(a,b,bias),mix(origA,origB,t),keep);
    dy.write(half4(l,0.h,0.h,1.h),xy);
    if(((xy.x|xy.y)&1u)==0u) {
        float2 uv=float2(xy/2u)+.5f;
        v*=.5f*(1.f-float(keep));
        half2 c=mix(ac.sample(bilinear,uv-phase*v).xy,bc.sample(bilinear,uv+(1.f-phase)*v).xy,bias);
        dc.write(half4(c,0.h,1.h),xy/2u);
    }
}
);
#undef PS_MSL
