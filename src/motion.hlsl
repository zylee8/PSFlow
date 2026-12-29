// Port of PSFlowMac 0.7.0 PSMotionKernels.inc. Pixel coordinates have
// half-integer centres. All normalized samples clamp at texture edges.
// Passes use the same fixed resource slots to avoid aliasing RTV and SRV.
Texture2D<float4> tA : register(t0);
Texture2D<float4> tB : register(t1);
Texture2D<float4> uvA : register(t2);
Texture2D<float4> uvB : register(t3);
Texture2D<float4> flow : register(t4);
SamplerState bilinear : register(s0);
cbuffer Params : register(b0) {
    float2 extent;  // tA dimensions
    float2 grid;    // parent field dimensions for search, finest for display
    float phase;
    float coarse;
    float2 padding;
};
struct Vertex { float4 pos : SV_POSITION; float2 uv : TEXCOORD0; };
Vertex quad(uint id : SV_VertexID) {
    Vertex o;
    float2 uv=float2((id<<1)&2, id&2);
    o.uv=uv;
    o.pos=float4(uv*float2(2,-2)+float2(-1,1),0,1);
    return o;
}
float2 pairLuma(Vertex i) : SV_Target {
    float2 p=i.pos.xy*2.0/extent;
    return float2(tA.SampleLevel(bilinear,p,0).x,tB.SampleLevel(bilinear,p,0).x);
}
float2 shrink(Vertex i) : SV_Target {
    return tA.SampleLevel(bilinear,i.pos.xy*2.0/extent,0).xy;
}
struct Rows {float4 a:SV_Target0; float4 b:SV_Target1;};
Rows packRows(Vertex i) {
    Rows rows;
    int2 xy=int2(i.pos.xy);
    [unroll] for(int k=0;k<4;k++) {
        int x=clamp(xy.x-6+2*k,0,int(extent.x)-1);
        float2 v=tA.Load(int3(x,xy.y,0)).xy;
        rows.a[k]=v.x;
        rows.b[k]=v.y;
    }
    return rows;
}
float matchCost(float2 p,float2 v) {
    float4 total=0;
    [unroll] for(int y=-3;y<=3;y+=2) {
        float2 q=p+float2(3,y);
        float4 a=tA.SampleLevel(bilinear,(q-v*.5)/extent,0);
        float4 b=tB.SampleLevel(bilinear,(q+v*.5)/extent,0);
        total+=min(abs(a-b),.24);
    }
    return dot(total,float4(.0625,.0625,.0625,.0625));
}
float2 estimate(Vertex i) : SV_Target {
    float2 p=i.pos.xy*4.0;
    float2 base=coarse>0 ? float2(0,0) : round(flow.SampleLevel(bilinear,p/(8*grid),0).xy*2.0);
    float2 best=0;
    float bestCost=matchCost(p,best);
    [branch] if(bestCost>.001) {
        int radius=coarse>0 ? 5 : 2;
        [loop] for(int y=-radius;y<=radius;y++)[loop] for(int x=-radius;x<=radius;x++) {
            float2 v=base+float2(x,y);
            float displace=dot(v,v);
            if(displace==0)continue;
            float cost=matchCost(p,v)+.00045*float(abs(x)+abs(y))+.00004*sqrt(displace);
            if(cost<bestCost){bestCost=cost;best=v;}
        }
    }
    // A repeated texture can give a distant but incorrect parent vector.
    // Check short axial displacements when the local patch still disagrees.
    [branch] if(coarse==0 && bestCost>.004) {
        [unroll] for(int k=0;k<8;k++){
            float mag=k<4?2.0:3.0;
            float s=(k&1)?mag:-mag;
            float2 v=(k&2)==0?float2(s,0):float2(0,s);
            float cost=matchCost(p,v)+.00049*mag;
            if(cost<bestCost){bestCost=cost;best=v;}
        }
    }
    return best;
}
float2 motion(float2 p) {
    float2 v=2*flow.SampleLevel(bilinear,p/(8*grid),0).xy;
    if(phase!=.5)v=2*flow.SampleLevel(bilinear,(p+(.5-phase)*v)/(8*grid),0).xy;
    return v;
}
float4 rgb709(float l,float2 c) {
    float y=(255*l-16)/219;
    float2 uv=(255*c-128)/224;
    return float4(saturate(y+float3(1.5748*uv.y,-.187324*uv.x-.468124*uv.y,1.8556*uv.x)),1);
}
float4 original(Vertex i) : SV_Target {
    return rgb709(tB.SampleLevel(bilinear,i.uv,0).x,uvB.SampleLevel(bilinear,i.uv,0).xy);
}
// Combine the warp and display conversion. Chroma is reconstructed at the
// output coordinate, using the same normalized displacement as the luma.
float4 warp(Vertex i) : SV_Target {
    float2 v=motion(i.uv*extent)/extent;
    float a=tA.SampleLevel(bilinear,i.uv-phase*v,0).x;
    float b=tB.SampleLevel(bilinear,i.uv+(1-phase)*v,0).x;
    float origA=tA.SampleLevel(bilinear,i.uv,0).x;
    float origB=tB.SampleLevel(bilinear,i.uv,0).x;
    float err=abs(a-b),still=abs(origA-origB);
    float keep=smoothstep(.006,.045,err-still);
    float bias=lerp(phase,phase<.5?0.0:1.0,smoothstep(.06,.24,err)*.85);
    float l=lerp(lerp(a,b,bias),lerp(origA,origB,phase),keep);
    v*=1-keep;
    float2 c=lerp(uvA.SampleLevel(bilinear,i.uv-phase*v,0).xy,
                  uvB.SampleLevel(bilinear,i.uv+(1-phase)*v,0).xy,bias);
    return rgb709(l,c);
}
