#import "PSRenderer.h"
#import <MetalFX/MetalFX.h>
#include <stdatomic.h>
#include "PSVisual.h"
#ifdef PSFLOW_VISUAL_AUDIT
#include "PSVisualSamples.inc"
#endif

// Input is bi-planar 4:2:0 video-range Rec.709. Keep values perceptually encoded
// for MetalFX. Sample at pixel centres, including for the unenhanced fallback.
static NSString * const yuvSource =
@"#include <metal_stdlib>\n"
"using namespace metal;\n"
"kernel void nv12(texture2d<float, access::sample> y [[texture(0)]],\n"
"                 texture2d<float, access::sample> uv [[texture(1)]],\n"
"                 texture2d<float, access::write> dst [[texture(2)]],\n"
"                 uint2 p [[thread_position_in_grid]]) {\n"
"  if (p.x>=dst.get_width() || p.y>=dst.get_height()) return;\n"
"  constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);\n"
"  float2 st=(float2(p)+.5f)/float2(dst.get_width(),dst.get_height());\n"
"  float l=(255.f*y.sample(s,st).x-16.f)/219.f;\n"
"  float2 c=(255.f*uv.sample(s,st).xy-128.f)/224.f;\n"
"  float3 rgb=l+float3(1.5748*c.y,-.187324*c.x-.468124*c.y,1.8556*c.x);\n"
"  dst.write(float4(saturate(rgb),1),p);\n"
"}\n";

@interface PSSize : NSObject
@property(nonatomic,strong) id<MTLFXSpatialScaler> scaler;
@property(nonatomic,strong) id<MTLTexture> rgb;
@property(nonatomic,strong) id<MTLTexture> up;
@end
@implementation PSSize
@end

@implementation PSRenderer {
    CAMetalLayer *_layer;
    dispatch_queue_t _acquire;
#ifdef PSFLOW_VISUAL_AUDIT
    PSVisPool *_summaries;
#endif
    id<MTLCommandQueue> _queue;
    id<MTLComputePipelineState> _conversion;
    CVMetalTextureCacheRef _cache;
    int _w,_h;
    BOOL _useFX,_comparison;
    // One cached original and one reusable intermediate on the same GPU queue.
    // Never retain decoder buffers or drawables from the previous presentation.
    id<MTLTexture> _reference,_middle;
    NSMutableDictionary<NSNumber *,PSSize *> *_sizes;
}
- (instancetype)initWithLayer:(CAMetalLayer *)layer {
    if (!(self=[super init])) return nil;
    _device=MTLCreateSystemDefaultDevice();
    _supportsFX = [MTLFXSpatialScalerDescriptor supportsDevice:_device];
    _layer=layer;
    _acquire=dispatch_queue_create("local.psflow.drawable",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0));
    _layer.device=_device;
    _layer.pixelFormat=MTLPixelFormatBGRA8Unorm;
    _layer.framebufferOnly=NO;
    _layer.opaque=YES;
    _layer.maximumDrawableCount=3;
    _layer.displaySyncEnabled=YES;
    _layer.presentsWithTransaction=NO;
    CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _layer.colorspace=cs;
    CGColorSpaceRelease(cs);
    _queue=[_device newCommandQueue];
    NSError *err=nil;
    id<MTLLibrary> lib=[_device newLibraryWithSource:yuvSource options:nil error:&err];
    if(lib) _conversion=[_device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"nv12"] error:&err];
    if(!_conversion||CVMetalTextureCacheCreate(NULL,NULL,_device,NULL,&_cache)!=kCVReturnSuccess) {
        NSLog(@"Metal init: %@",err); return nil;
    }
#ifdef PSFLOW_VISUAL_AUDIT
    if(layer)_summaries=[[PSVisPool alloc]initWithDevice:_device];
#endif
    _sizes=[NSMutableDictionary dictionary];
    return self;
}
- (void)dealloc { if (_cache) CFRelease(_cache); }
- (int)canvasWidth { return _comparison ? 2*_w : _w; }
- (void)resetCanvas {
    _reference=nil;_middle=nil;
    if(_w && _h)_layer.drawableSize=CGSizeMake(self.canvasWidth,_h);
}
- (void)setComparisonEnabled:(BOOL)enabled {
    if(_comparison==enabled)return;
    _comparison=enabled;
    [self resetCanvas];
}
- (void)setOutputWidth:(int)width height:(int)height useFX:(BOOL)useFX {
    if (_w==width && _h==height && _useFX==useFX) return;
    _w=width;_h=height;_useFX=useFX;
    _problem=nil;
    [_sizes removeAllObjects];
    [self resetCanvas];
}
- (id<MTLTexture>)texWidth:(int)w height:(int)h usage:(MTLTextureUsage)usage {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
    desc.storageMode=MTLStorageModePrivate;
    desc.usage=usage;
    return [_device newTextureWithDescriptor:desc];
}
- (PSSize *)sizeFor:(int)w height:(int)h {
    NSNumber *key=@(w*65536L+h);
    PSSize *size=_sizes[key]; if (size) return size;
    size=[PSSize new];
    if(_useFX && _w>w && _h>h) {
        if(_supportsFX){
            MTLFXSpatialScalerDescriptor *s=[MTLFXSpatialScalerDescriptor new];
            s.colorTextureFormat=s.outputTextureFormat=MTLPixelFormatBGRA8Unorm;
            s.inputWidth=w;s.inputHeight=h;s.outputWidth=_w;s.outputHeight=_h;
            s.colorProcessingMode=MTLFXSpatialScalerColorProcessingModePerceptual;
            size.scaler=[s newSpatialScalerWithDevice:_device];
            if(size.scaler){
                size.rgb=[self texWidth:w height:h usage:MTLTextureUsageShaderWrite|MTLTextureUsageShaderRead|size.scaler.colorTextureUsage];
                size.up=[self texWidth:_w height:_h usage:MTLTextureUsageShaderRead|size.scaler.outputTextureUsage];
                if(!size.rgb || !size.up) size.scaler=nil;
            }
        }
        if(!size.scaler) _problem=@"MetalFX 不可用，已切换为普通缩放";
    }
    _sizes[key]=size;
    return size;
}
- (BOOL)encode:(CVPixelBufferRef)buf into:(id<MTLTexture>)dest command:(id<MTLCommandBuffer>)cb {
    if (!buf || CVPixelBufferGetPixelFormatType(buf)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
        dest.width!=(NSUInteger)_w || dest.height!=(NSUInteger)_h) return NO;
    int w=(int)CVPixelBufferGetWidth(buf), h=(int)CVPixelBufferGetHeight(buf);
    PSSize *size=[self sizeFor:w height:h];
    CVMetalTextureRef y=NULL,uv=NULL;
    CVReturn r1=CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,buf,NULL,MTLPixelFormatR8Unorm,w,h,0,&y);
    CVReturn r2=CVMetalTextureCacheCreateTextureFromImage(NULL,_cache,buf,NULL,MTLPixelFormatRG8Unorm,w/2,h/2,1,&uv);
    if (r1 || r2 || !y || !uv) {
        if(y)CFRelease(y); if(uv)CFRelease(uv);
        _problem=@"输入画面无法映射到 GPU"; return NO;
    }
    CFRetain(buf);
    [cb addCompletedHandler:^(id<MTLCommandBuffer> cmd){
        CFRelease(y); CFRelease(uv); CFRelease(buf);
        if(cmd.error) NSLog(@"Metal failed: %@",cmd.error);
    }];
    id<MTLTexture> rgb=size.scaler ? size.rgb : dest;
    id<MTLComputeCommandEncoder> enc=[cb computeCommandEncoder];
    [enc setComputePipelineState:_conversion];
    [enc setTexture:CVMetalTextureGetTexture(y) atIndex:0];
    [enc setTexture:CVMetalTextureGetTexture(uv) atIndex:1];
    [enc setTexture:rgb atIndex:2];
    [enc dispatchThreads:MTLSizeMake(rgb.width,rgb.height,1) threadsPerThreadgroup:MTLSizeMake(16,16,1)];
    [enc endEncoding];
    _lastUsedFX=(size.scaler!=nil);
    if (size.scaler) {
        size.scaler.colorTexture=size.rgb;
        size.scaler.outputTexture=size.up;
        [size.scaler encodeToCommandBuffer:cb];
        id<MTLBlitCommandEncoder> blit=[cb blitCommandEncoder];
        [blit copyFromTexture:size.up toTexture:dest];
        [blit endEncoding];
    }
    return YES;
}
// A real frame updates both panels. For each generated frame only the right
// image changes. Return the exact right-hand texture for the ordinary HUD.
- (id<MTLTexture>)compose:(CVPixelBufferRef)buffer original:(BOOL)original
                     into:(id<MTLTexture>)dest command:(id<MTLCommandBuffer>)cb {
    if(!dest || !cb || dest.width!=(NSUInteger)self.canvasWidth || dest.height!=(NSUInteger)_h)return nil;
    if(!_comparison)return [self encode:buffer into:dest command:cb] ? dest : nil;
    if(!original && !_reference)return nil;
    id<MTLTexture> right=original?_reference:_middle;
    if(!right)right=[self texWidth:_w height:_h usage:MTLTextureUsageShaderWrite|MTLTextureUsageShaderRead];
    if(!right||![self encode:buffer into:right command:cb])return nil;
    id<MTLBlitCommandEncoder> blit=[cb blitCommandEncoder];
    if(!blit)return nil;
    if(original)_reference=right;else _middle=right;
    for(int pane=0;pane<2;pane++){
        [blit copyFromTexture:pane?right:_reference sourceSlice:0 sourceLevel:0
                 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(_w,_h,1)
                    toTexture:dest destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(pane*_w,0,0)];
    }
    [blit endEncoding];
    return right;
}
- (void)syncSize {
    CGSize size=CGSizeMake(self.canvasWidth,_h);
    if(!CGSizeEqualToSize(_layer.drawableSize,size))_layer.drawableSize=size;
}
- (void)requestDrawable:(dispatch_queue_t)queue ready:(void(^)(id<CAMetalDrawable>))ready {
    [self syncSize];
    CAMetalLayer *layer=_layer;
    dispatch_async(_acquire,^{@autoreleasepool{
        id<CAMetalDrawable> d=[layer nextDrawable];
        dispatch_async(queue,^{@autoreleasepool{ready(d);}});
    }});
}
- (BOOL)render:(CVPixelBufferRef)buffer original:(BOOL)original atTime:(double)time presented:(void(^)(double,NSData *))presented {
    [self syncSize];
    return [self render:buffer original:original drawable:[_layer nextDrawable] atTime:time presented:presented];
}
- (BOOL)render:(CVPixelBufferRef)buffer original:(BOOL)original drawable:(id<CAMetalDrawable>)d
        atTime:(double)time presented:(void(^)(double,NSData *))presented {
    if(!d)return NO;
    id<MTLCommandBuffer> cb=[_queue commandBuffer];
    id<MTLTexture> right=[self compose:buffer original:original into:d.texture command:cb];
    if(!right)return NO;
#ifdef PSFLOW_VISUAL_AUDIT
    PSVisSample *summary=presented?[_summaries encode:right command:cb]:nil;
#endif
    if(presented)[d addPresentedHandler:^(id<MTLDrawable> shown){
        if(shown.presentedTime<=0)return;
#ifdef PSFLOW_VISUAL_AUDIT
        presented(shown.presentedTime,[summary read]);
#else
        // The player's FPS is a count of actual presentation timestamps.
        // No texture readback, output fingerprint or comparison is needed.
        presented(shown.presentedTime,nil);
#endif
    }];
    if(time>CACurrentMediaTime()) [cb presentDrawable:d atTime:time];
    else [cb presentDrawable:d];
    [cb commit];
    return YES;
}
- (NSData *)snapshot:(CVPixelBufferRef)buffer {
    return [self snapshot:buffer original:YES];
}
- (NSData *)snapshot:(CVPixelBufferRef)buffer original:(BOOL)original {
    int width=self.canvasWidth;
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:width height:_h mipmapped:NO];
    td.storageMode=MTLStorageModeShared; td.usage=MTLTextureUsageShaderWrite|MTLTextureUsageShaderRead;
    id<MTLTexture> t=[_device newTextureWithDescriptor:td];
    id<MTLCommandBuffer> cb=[_queue commandBuffer];
    if(![self compose:buffer original:original into:t command:cb])return nil;
    [cb commit]; [cb waitUntilCompleted];
    if(cb.status!=MTLCommandBufferStatusCompleted)return nil;
    NSMutableData *d=[NSMutableData dataWithLength:(NSUInteger)width*_h*4];
    [t getBytes:d.mutableBytes bytesPerRow:width*4 fromRegion:MTLRegionMake2D(0,0,width,_h) mipmapLevel:0];
    return d;
}
@end
