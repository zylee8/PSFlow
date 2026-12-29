#import "PSMotion.h"
#import "PSMotionKernels.inc"
#import "PSCadence.h"

enum { Levels=4 };
@implementation PSMotion {
    id<MTLDevice> _device;
    id<MTLCommandQueue> _queue;
    id<MTLComputePipelineState> _pair,_shrink,_pack,_estimate,_warp;
    id<MTLTexture> _pyramid[Levels],_fields[Levels],_rows[Levels][2];
    CVMetalTextureCacheRef _cache;
    CVPixelBufferPoolRef _pool;
    int _width,_height;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device{
    if(!(self=[super init]))return nil;
    _device=device; _queue=[device newCommandQueue];
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:PSFlowMotionSource options:nil error:&error];
    if(!lib){NSLog(@"Motion kernels: %@",error.localizedDescription);return nil;}
    _pair=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"pairLuma"] error:&error];
    _shrink=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"shrink"] error:&error];
    _pack=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"packRows"] error:&error];
    _estimate=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"estimate"] error:&error];
    _warp=[device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"warp"] error:&error];
    if(!_queue||!_pair||!_shrink||!_pack||!_estimate||!_warp||
       CVMetalTextureCacheCreate(NULL,NULL,device,NULL,&_cache)!=kCVReturnSuccess)return nil;
    return self;
}
- (void)dealloc {
    if(_pool)CFRelease(_pool);
    if(_cache)CFRelease(_cache);
}
- (void)discardSurfaces{
    if(_pool){CFRelease(_pool);_pool=NULL;}
    for(int i=0;i<Levels;i++){_pyramid[i]=nil;_fields[i]=nil;_rows[i][0]=nil;_rows[i][1]=nil;}
    if(_cache)CVMetalTextureCacheFlush(_cache,0);
    _width=_height=0;
}
- (id<MTLTexture>)texture:(int)w height:(int)h format:(MTLPixelFormat)format{
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
    d.storageMode=MTLStorageModePrivate;d.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
    return [_device newTextureWithDescriptor:d];
}
- (BOOL)prepare:(int)w height:(int)h{
    if(w==_width&&h==_height&&_pool)return YES;
    [self discardSurfaces];
    if(w<64||w>1920||h!=w*9/16||((w|h)&1))return NO;
    NSDictionary *attrs=@{(id)kCVPixelBufferWidthKey:@(w),(id)kCVPixelBufferHeightKey:@(h),
        (id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        (id)kCVPixelBufferMetalCompatibilityKey:@YES,(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    if(CVPixelBufferPoolCreate(NULL,NULL,(__bridge CFDictionaryRef)attrs,&_pool))return NO;
    _width=w;_height=h;
    for(int i=0;i<Levels;i++){
        w=(w+1)/2;h=(h+1)/2;
        _pyramid[i]=[self texture:w height:h format:MTLPixelFormatRG8Unorm];
        _fields[i]=[self texture:(w+3)/4 height:(h+3)/4 format:MTLPixelFormatRG16Float];
        for(int side=0;side<2;side++)
            _rows[i][side]=[self texture:w+6 height:h format:MTLPixelFormatRGBA8Unorm];
        if(!_pyramid[i]||!_fields[i]||!_rows[i][0]||!_rows[i][1]){[self discardSurfaces];return NO;}
    }
    return YES;
}
- (id<MTLTexture>)plane:(int)n pixel:(CVPixelBufferRef)b destination:(BOOL)dst retain:(NSMutableArray *)refs{
    CVMetalTextureRef t=NULL;
    NSDictionary *attrs=@{(id)kCVMetalTextureUsage:@(dst?MTLTextureUsageShaderWrite:MTLTextureUsageShaderRead)};
    CVReturn rc=CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,b,(__bridge CFDictionaryRef)attrs,
        n?MTLPixelFormatRG8Unorm:MTLPixelFormatR8Unorm,CVPixelBufferGetWidthOfPlane(b,n),CVPixelBufferGetHeightOfPlane(b,n),n,&t);
    if(rc||!t)return nil;
    id<MTLTexture> result=CVMetalTextureGetTexture(t);[refs addObject:CFBridgingRelease(t)];
    return result;
}
static void dispatchGrid(id<MTLComputeCommandEncoder> e,id<MTLComputePipelineState> state,id<MTLTexture> target){
    [e setComputePipelineState:state];
    [e dispatchThreads:MTLSizeMake(target.width,target.height,1) threadsPerThreadgroup:MTLSizeMake(16,8,1)];
}
- (NSArray *)intermediatesFrom:(CVPixelBufferRef)a to:(CVPixelBufferRef)b count:(int)count
                        ready:(void (^)(BOOL,double))ready{
    if(!a||!b||count<1||count>PSMaxInserts||CVPixelBufferGetPixelFormatType(a)!='420v'||CVPixelBufferGetPixelFormatType(b)!='420v'||
       CVPixelBufferGetWidth(a)!=CVPixelBufferGetWidth(b)||CVPixelBufferGetHeight(a)!=CVPixelBufferGetHeight(b)||
       ![self prepare:(int)CVPixelBufferGetWidth(b) height:(int)CVPixelBufferGetHeight(b)])return nil;
    __attribute__((objc_precise_lifetime)) NSMutableArray *refs=[NSMutableArray array];
    NSMutableArray *output=[NSMutableArray array];
    id<MTLTexture> planes[2*(PSMaxInserts+2)];
    for(int i=0;i<count+2;i++){
        CVPixelBufferRef buffer=i?b:a;
        if(i>=2){
            buffer=NULL;
            NSDictionary *limit=@{(id)kCVPixelBufferPoolAllocationThresholdKey:@(2*PSMaxInserts+2)};
            if(CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(NULL,_pool,(__bridge CFDictionaryRef)limit,&buffer))return nil;
            CVBufferRemoveAllAttachments(buffer);CVBufferPropagateAttachments(b,buffer);
            [output addObject:CFBridgingRelease(buffer)];
        }
        for(int j=0;j<2;j++){
            planes[2*i+j]=[self plane:j pixel:buffer destination:i>=2 retain:refs];
            if(!planes[2*i+j])return nil;
        }
    }
    id<MTLCommandBuffer> cb=[_queue commandBuffer];
    id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder];
    if(!e)return nil;
    [e setTexture:planes[0] atIndex:0];[e setTexture:planes[2] atIndex:1];[e setTexture:_pyramid[0] atIndex:2];
    dispatchGrid(e,_pair,_pyramid[0]);
    for(int i=1;i<Levels;i++){
        [e setTexture:_pyramid[i-1] atIndex:0];[e setTexture:_pyramid[i] atIndex:1];
        dispatchGrid(e,_shrink,_pyramid[i]);
    }
    for(int i=0;i<Levels;i++){
        [e setTexture:_pyramid[i] atIndex:0];
        [e setTexture:_rows[i][0] atIndex:1];[e setTexture:_rows[i][1] atIndex:2];
        dispatchGrid(e,_pack,_rows[i][0]);
    }
    for(int i=Levels-1;i>=0;i--){
        unsigned coarse=(i==Levels-1);
        [e setBytes:&coarse length:sizeof(coarse) atIndex:0];
        [e setTexture:_rows[i][0] atIndex:0];[e setTexture:_rows[i][1] atIndex:3];
        [e setTexture:coarse?_pyramid[i]:_fields[i+1] atIndex:1];
        [e setTexture:_fields[i] atIndex:2];dispatchGrid(e,_estimate,_fields[i]);
    }
    [e setTexture:planes[0] atIndex:0];[e setTexture:planes[2] atIndex:1];
    [e setTexture:planes[1] atIndex:2];[e setTexture:planes[3] atIndex:3];
    [e setTexture:_fields[0] atIndex:4];
    for(int k=0;k<count;k++){
        float phase=(float)(k+1)/(count+1);
        [e setBytes:&phase length:sizeof(phase) atIndex:0];
        [e setTexture:planes[4+2*k] atIndex:5];[e setTexture:planes[5+2*k] atIndex:6];
        dispatchGrid(e,_warp,planes[4+2*k]);
    }
    [e endEncoding];
    if(ready){
        // The renderer uses a different Metal queue. Retain *both* input
        // surfaces, the pool leases and the CVMetalTexture wrappers until
        // completion, including when the player has bypassed this job.
        [refs addObject:(__bridge id)a];[refs addObject:(__bridge id)b];
        [refs addObject:output];
        [cb addCompletedHandler:^(id<MTLCommandBuffer> cmd){
            (void)refs;
            double start=cmd.GPUStartTime,end=cmd.GPUEndTime;
            ready(cmd.status==MTLCommandBufferStatusCompleted,start>0 && end>=start?end-start:0);
        }];
        [cb commit];
        return output;
    }
    // Offline image export and synchronous pixel verification only.
    [cb commit];[cb waitUntilCompleted];
    return cb.status==MTLCommandBufferStatusCompleted ? output:nil;
}
@end
