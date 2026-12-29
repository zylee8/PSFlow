// Offline hardware integration checks. No windows, screen capture or network.
#import "PSPipeline.h"
#import "PSDemo.h"

// This is PSRenderer's own encoding method shared by render: and snapshot:.
// Use it here to measure GPU completion without a window or BGRA readback.
@interface PSRenderer (OfflineTests)
- (BOOL)encode:(CVPixelBufferRef)buf into:(id<MTLTexture>)dest command:(id<MTLCommandBuffer>)cb;
@end

#define CHECK(condition, ...) do { \
    if (!(condition)) { \
        fprintf(stderr, "FAIL line %d: %s\n", __LINE__, \
                [NSString stringWithFormat:__VA_ARGS__].UTF8String); \
        exit(1); \
    } \
} while (0)

static CVPixelBufferRef pixel(id object) {
    return (__bridge CVPixelBufferRef)object;
}

// Flat neutral field with an optional bright object spanning [x, x + 80).
static id target(int width, uint8_t luma, int x) {
    CVPixelBufferRef p = NULL;
    NSDictionary *attrs = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{},
                            (id)kCVPixelBufferMetalCompatibilityKey: @YES};
    CHECK(!CVPixelBufferCreate(NULL, width, width * 9 / 16,
                               kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                               (__bridge CFDictionaryRef)attrs, &p), @"CVPixelBufferCreate");
    CHECK(!CVPixelBufferLockBaseAddress(p, 0), @"CVPixelBufferLockBaseAddress");
    for (size_t plane = 0; plane < 2; ++plane) {
        uint8_t *base = CVPixelBufferGetBaseAddressOfPlane(p, plane);
        size_t stride = CVPixelBufferGetBytesPerRowOfPlane(p, plane);
        memset(base, plane ? 128 : luma, stride * CVPixelBufferGetHeightOfPlane(p, plane));
        if (!plane && x >= 0) {
            for (size_t y = 100; y < 300; y++) memset(base + stride * y + x, 215, 80);
        }
    }
    CVPixelBufferUnlockBaseAddress(p, 0);
    return CFBridgingRelease(p);
}

static double centroid(CVPixelBufferRef p) {
    CHECK(!CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly), @"centroid lock");
    size_t n = 0, sum = 0;
    for (size_t y = 0; y < CVPixelBufferGetHeight(p); y += 2) {
        uint8_t *line = CVPixelBufferGetBaseAddressOfPlane(p, 0);
        line += y * CVPixelBufferGetBytesPerRowOfPlane(p, 0);
        for (size_t x = 0; x < CVPixelBufferGetWidth(p); x++) {
            if (line[x] > 128) { sum += x; n++; }
        }
    }
    CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    CHECK(n > 0, @"test object not found");
    return (double)sum / n;
}

static void checkAsyncMotion(PSPipeline *p) {
    [p configureWidth:1280 output:0 interpolate:YES];
    id a=target(1280,50,164),b=target(1280,50,180);
    id flash=target(1280,84,180),after=target(1280,84,196);
    CHECK([p process:pixel(a) time:1].count==1,@"bad reference");
    PSLumaGrid samples;
    CHECK(!CVPixelBufferLockBaseAddress(pixel(b),kCVPixelBufferLock_ReadOnly),@"read lock");
    PSReadLuma(&samples,CVPixelBufferGetBaseAddressOfPlane(pixel(b),0),
               CVPixelBufferGetBytesPerRowOfPlane(pixel(b),0),1280,720);
    CVPixelBufferUnlockBaseAddress(pixel(b),kCVPixelBufferLock_ReadOnly);
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    __block BOOL success=NO;
    NSArray *work=[p process:pixel(b) time:1.033 inserts:1 luma:&samples ready:^(BOOL ok,double duration){
        success=ok && isfinite(duration) && duration>=0;
        dispatch_semaphore_signal(done);
    }];
    CHECK(work.count==2 && work.lastObject==b,@"original unavailable during motion");
    [p reset];a=nil;b=nil;
    CHECK(!dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC)) && success,@"GPU completion");
    CHECK(fabs(centroid(pixel(work.firstObject))-211.5)<2,@"stale surface during async completion");
    CHECK([p process:pixel(work.lastObject) time:2].count==1,@"reset did not invalidate reference");
    CHECK([p process:pixel(flash) time:2.033 inserts:2].count==1 && p.lastChange>28 && p.lastChange<48,
          @"unexpected synthetic frame across a whole-scene flash");
    CHECK([p process:pixel(after) time:2.066].count==2,@"did not recover after a scene change");
    printf("PASS asynchronous motion, independent original, shared luma, flash bypass and recovery\n");
}

static void checkMotionAndCuts(PSPipeline *p, PSRenderer *r) {
    [p configureWidth:1280 output:0 interpolate:YES];
    CHECK(p.interpolating, @"interpolation unavailable: %@", p.warning);
    id a = target(1280, 38, 160), b = target(1280, 38, 176);
    id white = target(1280, 235, -1), black = target(1280, 16, -1);
    CHECK([p process:pixel(a) time:0].count == 1, @"first frame");
    NSArray *pair = [p process:pixel(b) time:1./30];
    CHECK(pair.count == 2 && pair.lastObject == b, @"wrong frame order");
    double left = centroid(pixel(a)), mid = centroid(pixel(pair.firstObject)), right = centroid(pixel(b));
    CHECK(fabs(mid - (left + right) / 2) < 2, @"wrong midpoint %.3f", mid);
    CHECK([p process:pixel(white) time:2./30].count == 1 && p.lastChange >= 48, @"cut not skipped");
    CHECK([p process:pixel(black) time:3./30].count == 1 && p.black, @"black frame not detected");
    CHECK([p process:pixel(black) time:4./30].count == 1 && p.black, @"interpolated black");
    CHECK([p process:pixel(a) time:1].count == 1, @"interpolated through time gap");
    CHECK([p process:pixel(b) time:1].count == 1, @"interpolated repeated timestamp");
    CHECK([p process:pixel(a) time:0.99].count == 1, @"interpolated backwards");
    CHECK([p process:pixel(b) time:1.02].count == 2, @"did not recover");
    [p reset];
    CHECK([p process:pixel(a) time:2].count == 1, @"reset did not discard history");
    id c=target(1280,38,184);
    NSArray *triple=[p process:pixel(c) time:2.05 inserts:2];
    CHECK(triple.count==3 && triple.lastObject==c,@"missing two-phase motion output");
    CHECK(fabs(centroid(pixel(triple[0]))-207.5)<2 && fabs(centroid(pixel(triple[1]))-215.5)<2,
          @"incorrect 1/3 or 2/3 phase");
    CHECK([p process:pixel(white) time:2.1 inserts:2].count==1,@"two-phase crossed cut");
    CHECK([p process:pixel(a) time:2.15 inserts:-1].count==1 && p.lastCost==0,@"direct path");
    CHECK([p process:pixel(c) time:2.20 inserts:2].count==1,@"direct path kept stale reference");
    CHECK(fabs(centroid(pixel(triple[0]))-207.5)<2,@"retained motion frame was overwritten");
    [p reset];
    [p process:pixel(a) time:0 inserts:0];
    NSArray *six=[p process:pixel(c) time:.050 inserts:5];
    CHECK(six.count==6 && six.lastObject==c,@"20 to 120 sequence incomplete");
    for(int i=0;i<5;i++){
        CHECK(fabs(centroid(pixel(six[i]))-(199.5+(i+1)*4))<2,@"incorrect 1/6 phase %d",i);
    }
    CHECK([p process:pixel(a) time:.050+1./60 inserts:1].count==2,@"60 to 120 continuity");
    CHECK([p process:pixel(white) time:.050+2./60 inserts:5].count==1,@"high target crossed cut");
    printf("PASS 20 to 120 five measured motion phases and 60 to 120 continuity\n");
    printf("PASS distinct 1/3, 2/3 positions, cut and direct bypass\n");
    id mismatch = target(1920, 38, 160);
    CHECK([p process:pixel(mismatch) time:3].count == 0, @"accepted mismatched dimensions");
    CHECK([p process:NULL time:3].count == 0, @"accepted NULL");
    for (id field in @[black, white]) {
        NSData *data = [r snapshot:pixel(field)];
        CHECK(data.length == 1280 * 720 * 4 && !r.lastUsedFX, @"native resolution path");
        const uint8_t *bgra = data.bytes;
        for (int c = 0; c < 3; c++)
            CHECK(abs((int)bgra[c] - (field == black ? 0 : 255)) <= 1, @"incorrect video range");
    }
    CHECK(fabs(centroid(pixel(pair.firstObject)) - mid) < .01, @"returned buffer was overwritten");
    printf("PASS motion %.2f -> %.2f -> %.2f, retention, black, scene cut, timestamps, reset, range\n",
           left, mid, right);
}

static void checkPanes(NSData *pair, NSData *left, NSData *right, int width) {
    size_t row=4*width, height=width*9/16;
    CHECK(pair.length==row*2*height && left.length==row*height && right.length==row*height,
          @"incorrect A/B dimensions");
    const uint8_t *dst=pair.bytes,*a=left.bytes,*b=right.bytes;
    for(size_t y=0;y<height;y++){
        CHECK(!memcmp(dst+2*row*y,a+row*y,row),@"left original changed on row %zu",y);
        CHECK(!memcmp(dst+2*row*y+row,b+row*y,row),@"right differs from single view on row %zu",y);
    }
}
static void checkComparison(PSPipeline *p,PSRenderer *r) {
    PSRenderer *single=[[PSRenderer alloc]initWithLayer:nil];
    id a=target(1920,38,160),b=target(1920,38,184),c=target(1920,38,202);
    [r setComparisonEnabled:YES];
    for(NSNumber *size in @[@1920,@2560,@3840])@autoreleasepool{
        int w=size.intValue;
        [p configureWidth:1920 output:w interpolate:YES];
        [single setOutputWidth:w height:w*9/16 useFX:w>1920];
        CHECK(![r snapshot:pixel(b) original:NO],@"stale reference on format change");
        [p process:pixel(a) time:0 inserts:2];
        NSData *left=[single snapshot:pixel(a)];
        checkPanes([r snapshot:pixel(a)],left,left,w);
        NSArray *triple=[p process:pixel(b) time:1./20 inserts:2];
        CHECK(triple.count==3,@"expected two motion phases");
        NSData *previous=left;
        for(int i=0;i<2;i++){
            NSData *right=[single snapshot:pixel(triple[i])];
            CHECK(![previous isEqual:right],@"duplicated intermediate");
            checkPanes([r snapshot:pixel(triple[i]) original:NO],left,right,w);
            previous=right;
        }
        NSData *next=[single snapshot:pixel(b)];
        checkPanes([r snapshot:pixel(triple.lastObject)],next,next,w);
        NSArray *direct=[p process:pixel(c) time:1./20+1./60 inserts:-1];
        CHECK(direct.count==1,@"60 Hz input must bypass");
        NSData *native=[single snapshot:pixel(c)];
        checkPanes([r snapshot:pixel(direct.firstObject)],native,native,w);
        CHECK(r.lastUsedFX==(w>1920),@"unexpected FX");
        printf("PASS A/B %dp full-frame byte equality, two motion phases, 60 Hz direct, reset\n",w*9/16);
    }
    [r setComparisonEnabled:NO];
    [p configureWidth:1920 output:0 interpolate:YES];
    [single setOutputWidth:1920 height:1080 useFX:NO];
    CHECK([[r snapshot:pixel(a)] isEqual:[single snapshot:pixel(a)]],@"single view not restored");
    [r setComparisonEnabled:YES];
    CHECK(![r snapshot:pixel(b) original:NO],@"stale reference on second toggle");
    [r setComparisonEnabled:NO];
    printf("PASS A/B off restores single image and clears original\n");
}

// Validate actual output pixels as well as MetalFX usage. The original demo
// has dark trees, a bright sun and colored skies, with moving silhouettes.
static uint64_t sampleImage(NSData *data, int width) {
    size_t height = width * 9 / 16;
    CHECK(data.length == (NSUInteger)width * height * 4, @"wrong BGRA size for width %d", width);
    uint64_t hash = 14695981039346656037ULL;
    int darkest = 255, brightest = 0, saturation = 0;
    const uint8_t *bgra = data.bytes;
    for (size_t y = 0; y < height; y += 13) {
        for (int x = 0; x < width; x += 13) {
            const uint8_t *v = bgra + 4 * (y * width + x);
            darkest = MIN(darkest, v[1]);
            brightest = MAX(brightest, v[1]);
            saturation = MAX(saturation, abs((int)v[2] - v[0]));
            hash = (hash ^ v[1]) * 1099511628211ULL;
        }
    }
    CHECK(brightest - darkest > 100 && saturation > 50, @"blank or monochrome output");
    return hash;
}

enum { warmup = 5, samples = 30 };
static int compareDouble(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
static void report(const char *key, double *values) {
    double sum = 0;
    for (int i = 0; i < samples; i++) sum += values[i];
    qsort(values, samples, sizeof(double), compareDouble);
    printf("  %-31s mean=%6.2f ms  p95=%6.2f ms\n", key, sum / samples, values[28]);
}

static void runMode(PSPipeline *p, PSRenderer *r, PSDemo *demo, int input, int output, BOOL interpolate) {
    [p configureWidth:input output:output interpolate:interpolate];
    CHECK(p.interpolating == interpolate && !p.warning, @"configuration failed: %@", p.warning);
    int width = output ?: input;
    CHECK(p.width == input && p.output == width, @"unexpected pipeline resolution");
    int emitted = 0, fx = 0;
    double process[samples], snapshot[samples], total[samples];
    NSMutableSet *hashes = [NSMutableSet set];
    for (int i = -warmup; i < samples; ++i) @autoreleasepool {
        int frame = i + warmup;
        id source = CFBridgingRelease([demo newFrameAtIndex:frame]);
        CHECK(source != nil, @"demo allocation");
        double t0 = CACurrentMediaTime();
        NSArray *out = [p process:pixel(source) time:frame / 30.0];
        double t1 = CACurrentMediaTime();
        BOOL expectPair = interpolate && frame > 0;
        CHECK(out.count == (expectPair ? 2 : 1) && out.lastObject == source,
              @"frame %d count %lu warning %@ delta %.2f", frame, out.count, p.warning, p.lastChange);
        CHECK(!p.black && !p.warning && (!expectPair || p.lastCost > 0), @"unexpected pipeline state");
        double renderTime = 0;
        for (id image in out) {
            CVPixelBufferRef b = pixel(image);
            size_t expectedWidth = input;
            CHECK(CVPixelBufferGetWidth(b) == expectedWidth &&
                  CVPixelBufferGetHeight(b) == expectedWidth * 9 / 16, @"wrong reference size");
            double rt = CACurrentMediaTime();
            NSData *data = [r snapshot:b];
            renderTime += CACurrentMediaTime() - rt;
            CHECK(data && !r.problem && r.lastUsedFX == (output > input),
                  @"snapshot failed or MetalFX fallback: %@", r.problem);
            uint64_t current = sampleImage(data, width);
            CHECK(![hashes containsObject:@(current)], @"duplicate output at frame %d", frame);
            [hashes addObject:@(current)];
            if (i >= 0) { emitted++; fx += r.lastUsedFX; }
        }
        if (i >= 0) {
            process[i] = 1000 * (t1 - t0);
            snapshot[i] = 1000 * renderTime;
            total[i] = process[i] + snapshot[i];
        }
    }
    CHECK(emitted == (interpolate ? 2 : 1) * samples, @"unexpected output count");
    printf("PASS %dp -> %dp, %d inputs -> %d outputs, %d MetalFX\n",
           input * 9 / 16, width * 9 / 16, samples, emitted, fx);
    report("pipeline per input", process);
    report("all snapshots per input", snapshot);
    report("pipeline + snapshots per input", total);
}

// Time a second pass using only GPU-resident output. Each input is followed by
// a barrier after both command buffers, so asynchronous work cannot be missed.
// The timings are per 30 Hz input, and exclude source construction and vsync.
static void gpuPass(PSPipeline *p, PSRenderer *r, PSDemo *demo, int input, int output) {
    [p configureWidth:input output:output interpolate:YES];
    CHECK(p.interpolating && !p.warning, @"configuration failed: %@", p.warning);
    id<MTLCommandQueue> queue = [r.device newCommandQueue];
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:output height:output*9/16 mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    id<MTLTexture> mid = [r.device newTextureWithDescriptor:desc];
    id<MTLTexture> real = [r.device newTextureWithDescriptor:desc];
    CHECK(queue && mid && real, @"GPU texture allocation");
    double total[samples], proc[samples], draw[samples];
    for (int i = -warmup; i < samples; ++i) @autoreleasepool {
        int frame = i + warmup;
        id source = CFBridgingRelease([demo newFrameAtIndex:frame]);
        double t0 = CACurrentMediaTime();
        NSArray *pair = [p process:pixel(source) time:frame / 30.0];
        double t1 = CACurrentMediaTime();
        CHECK(pair.count == (frame ? 2 : 1), @"invalid frame count in GPU pass");
        id<MTLCommandBuffer> a = nil, b = [queue commandBuffer];
        if (frame) {
            a = [queue commandBuffer];
            CHECK([r encode:pixel(pair[0]) into:mid command:a] && r.lastUsedFX, @"midpoint FX");
            [a commit];
        }
        CHECK([r encode:pixel(pair.lastObject) into:real command:b] && r.lastUsedFX, @"real frame FX");
        [b commit];
        [b waitUntilCompleted];
        double t2 = CACurrentMediaTime();
        CHECK((!a || a.status == MTLCommandBufferStatusCompleted) &&
              b.status == MTLCommandBufferStatusCompleted, @"GPU error %@ %@", a.error, b.error);
        if (i >= 0) {
            proc[i] = 1000 * (t1 - t0);
            draw[i] = 1000 * (t2 - t1);
            total[i] = 1000 * (t2 - t0);
        }
    }
    printf("PASS %dp -> %dp, no readback, %d pairs\n", input * 9 / 16, output * 9 / 16, samples);
    report("pipeline per input", proc);
    report("both MetalFX outputs + wait", draw);
    report("pipeline + both outputs + wait", total);
}

int main(void) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        PSRenderer *r = [[PSRenderer alloc] initWithLayer:nil];
        CHECK(r.device && r.supportsFX, @"Metal and MetalFX are required for this test.");
        PSPipeline *p = [[PSPipeline alloc] initWithRenderer:r];
        printf("Device %s, %s\n", r.device.name.UTF8String,
               NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
        printf("Offline 30 Hz timestamps, %d warmups. Snapshot includes synchronous BGRA readback.\n", warmup);
        printf("These counts are NOT measured display FPS or PS5 input latency.\n");
        checkMotionAndCuts(p, r);
        checkAsyncMotion(p);
        checkComparison(p,r);
        PSDemo *fullHD = [[PSDemo alloc] initWithWidth:1920 height:1080];
        PSDemo *hd = [[PSDemo alloc] initWithWidth:1280 height:720];
        runMode(p, r, fullHD, 1920, 2560, YES);
        runMode(p, r, fullHD, 1920, 3840, YES);
        runMode(p, r, hd, 1280, 2560, YES);
        runMode(p, r, fullHD, 1920, 2560, NO);
        runMode(p, r, hd, 1280, 0, NO);
        gpuPass(p, r, fullHD, 1920, 2560);
        gpuPass(p, r, fullHD, 1920, 3840);
        gpuPass(p, r, hd, 1280, 2560);
        printf("All integration checks passed.\n");
    }
    return 0;
}
