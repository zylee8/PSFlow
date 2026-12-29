// Read only the final colour texture, after conversion and optional MetalFX.
// The 16 bilinear taps are distributed across each cell, not on a single line.
static NSString *const summarySource =
@"#include <metal_stdlib>\n"
"using namespace metal;\n"
"struct Cell { ushort y; uchar u; uchar v; };\n"
"kernel void videoSummary(texture2d<float,access::sample> src [[texture(0)]],\n"
"                         device Cell* out [[buffer(0)]], uint2 i [[thread_position_in_grid]]) {\n"
"  constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);\n"
"  if(i.x>=160||i.y>=90)return;\n"
"  float3 sum=0;\n"
"  for(uint y=0;y<4;y++)for(uint x=0;x<4;x++){\n"
"    float2 uv=(float2(i)*4.f+float2(x,y)+.5f)/float2(640,360);\n"
"    sum+=src.sample(s,uv).rgb;\n"
"  }\n"
"  sum*=255.f;\n"
"  float l=dot(sum,float3(.2126f,.7152f,.0722f));\n"
"  Cell c; c.y=ushort(round(l));\n"
"  c.u=uchar(round(clamp(128.f+(sum.b-l)/32.f,0.f,255.f)));\n"
"  c.v=uchar(round(clamp(128.f+(sum.r-l)/32.f,0.f,255.f)));\n"
"  out[i.y*160+i.x]=c;\n"
"}\n";

enum {PSVisSlots=8};
_Static_assert(sizeof(PSCell)==4 && PSVisWidth==160 && PSVisHeight==90, "match videoSummary");
// Metal can keep the presentation handler long after GPU completion, even if
// the compositor discards a drawable. Return its GPU slot on completion and
// keep only the immutable signature until presentation. Either callback can
// run first. No wait for the GPU or the display on the player queue.
@interface PSVisSample:NSObject
@property(nonatomic,strong) NSData *lease;
- (NSData *)read;
@end
@implementation PSVisSample {
    NSData *_signature;
}
- (NSData *)read{
    @synchronized(self){
        if(_lease){
            _signature=[NSData dataWithBytes:_lease.bytes length:_lease.length];
            _lease=nil;
        }
        return _signature;
    }
}
@end
@interface PSVisPool:NSObject
- (instancetype)initWithDevice:(id<MTLDevice>)device;
- (PSVisSample *)encode:(id<MTLTexture>)texture command:(id<MTLCommandBuffer>)cb;
@end
@implementation PSVisPool {
    id<MTLBuffer> _cells[PSVisSlots];
    id<MTLComputePipelineState> _kernel;
    atomic_uint _used;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if(!(self=[super init]))return nil;
    NSError *err=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:summarySource options:nil error:&err];
    if(lib)_kernel=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"videoSummary"] error:&err];
    if(!_kernel){NSLog(@"Frame comparison unavailable: %@",err);return nil;}
    atomic_init(&_used,0);
    for(int i=0;i<PSVisSlots;i++){
        _cells[i]=[device newBufferWithLength:sizeof(PSVisual) options:MTLResourceStorageModeShared];
        if(!_cells[i])return nil;
    }
    return self;
}
- (PSVisSample *)encode:(id<MTLTexture>)texture command:(id<MTLCommandBuffer>)cb {
    // One rendering queue acquires slots. Completion, presentation and the
    // player queue can all release a reference. Never block rendering for data.
    unsigned freeBits=~atomic_load(&_used)&((1u<<PSVisSlots)-1u);
    if(!freeBits)return nil;
    unsigned slot=__builtin_ctz(freeBits),mask=1u<<slot;
    atomic_fetch_or(&_used,mask);
    id<MTLBuffer> buf=_cells[slot];
    PSVisSample *frame=[PSVisSample new];
    frame.lease=[[NSData alloc]initWithBytesNoCopy:buf.contents length:sizeof(PSVisual)
        deallocator:^(void *p,NSUInteger n){atomic_fetch_and(&self->_used,~mask);}];
    id<MTLComputeCommandEncoder> encoder=[cb computeCommandEncoder];
    if(!encoder)return nil;
    [encoder setComputePipelineState:_kernel];
    [encoder setTexture:texture atIndex:0];
    [encoder setBuffer:buf offset:0 atIndex:0];
    [encoder dispatchThreads:MTLSizeMake(PSVisWidth,PSVisHeight,1) threadsPerThreadgroup:MTLSizeMake(16,8,1)];
    [encoder endEncoding];
    [cb addCompletedHandler:^(id<MTLCommandBuffer> command){[frame read];}];
    return frame;
}
@end
