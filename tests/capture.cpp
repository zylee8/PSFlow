// Offline, synthetic sample and audio checks. No device access.
#include "../src/capture_math.h"
#include <cstdio>
#include <cstdlib>
#define CHECK(value) do { if (!(value)) { std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #value); std::exit(1); } } while (0)
using namespace ps::media;

static void pixels() {
    std::vector<uint8_t> scratch;
    const uint8_t *y, *uv;
    int stride;
    uint8_t packed[] = {16,85,30,100, 64,145,100,140, 0,0,0,0,
                        20,86,35,102, 75,150,120,148, 0,0,0,0};
    Format format{4,2,12,true};
    auto convert = [&](const uint8_t* p, size_t n) {
        return normalize(format,p,n,scratch,y,uv,stride);
    };
    CHECK(!convert(packed,sizeof(packed)-1) && !convert(nullptr,sizeof(packed)));
    CHECK(convert(packed,sizeof(packed)));
    const uint8_t expected[] = {16,30,64,100,20,35,75,120,86,101,148,144};
    CHECK(stride == 4 && uv == y+8 && std::equal(y,y+12,expected));
    format.stride = 6;
    CHECK(!convert(packed,sizeof(packed)));
    format = {4,2,6};
    uint8_t nv12[] = {0,255,0,255,0,0, 0,255,0,255,0,0, 128,128,128,128,0,0};
    CHECK(convert(nv12,sizeof(nv12)));
    CHECK(y == nv12 && uv == nv12+12 && stride == 6);
    format.full = true;
    CHECK(convert(nv12,sizeof(nv12)));
    CHECK(y[0] == 16 && y[1] == 235 && uv[0] == 128 && uv[1] == 128 && stride == 4);
    uint8_t red[] = {81,81,81,81,90,240};
    format = {2,2,2,false,false,true};
    CHECK(convert(red,sizeof(red)));
    CHECK(y[0] >= 61 && y[0] <= 64 && uv[0] >= 101 && uv[0] <= 104 && uv[1] == 240);
    format.height = 3;
    CHECK(!convert(red,sizeof(red)));
    for (unsigned w : {1280u,1920u}) {
        const unsigned h = w*9/16, pitch = w*2+64;
        format = {w,h,pitch,true};
        std::vector<uint8_t> image(h*pitch,128);
        image[(h-1)*pitch+2*w-2] = 200;
        CHECK(convert(image.data(),image.size()));
        CHECK(stride == int(w) && y[w*h-1] == 200 && uv[w*h/2-1] == 128);
    }
}
static void sound() {
    AudioRing q;
    std::vector<int16_t> stereo(480*2), mono(480,10000), output(480*2);
    auto pull = [&] { return q.pull(output.data(),480,48000); };
    for (size_t i=0;i<480;i++) { stereo[i*2] = -10000; stereo[i*2+1] = 20000; }
    CHECK(!q.push(nullptr,480,1,100) && !q.push(mono.data(),480,0,100));
    CHECK(!q.push(stereo.data(),16385,2,100));
    CHECK(q.push(mono.data(),480,1,50) && !pull());
    CHECK(q.push(mono.data(),480,1,50) && !pull());
    CHECK(q.push(stereo.data(),480,2,50) && pull() == 480);
    CHECK(output[0] > 0 && output[0] < 5000 && output[958] == 5000 && output[959] == 5000);
    CHECK(pull() == 480 && pull() == 480);
    CHECK(output[0] == -5000 && output[1] == 10000);
    CHECK(!pull() && std::all_of(output.begin(),output.end(),[](auto v){return v==0;}));
    // A burst over the 120 ms threshold must immediately catch up to the newest 30 ms.
    for (int i=0;i<12;i++) CHECK(q.push(mono.data(),480,1,100));
    for (int i=0;i<3;i++) CHECK(q.push(stereo.data(),480,2,100));
    CHECK(pull() == 480 && output[958] == -10000 && output[959] == 20000);
    for (int i=0;i<700;i++) {
        CHECK(q.push(stereo.data(),480,2,100));
        CHECK(pull() == 480 && output[0] == -10000 && output[1] == 20000);
    }
    CHECK(q.push(stereo.data(),120,2,0));
    CHECK(pull() == 480 && output[1] == 0 && pull() == 480);
    CHECK(pull() == 120 && !pull());

    AudioRing demo;
    std::vector<int16_t> tone(1600*2, 1000);
    for (int tick = 0; tick < 300; ++tick) {
        if (tick == 0 || tick*3/10 != (tick-1)*3/10)
            CHECK(demo.push(tone.data(),1600,2,100));
        const auto rendered = demo.pull(output.data(),480,48000);
        CHECK(tick < 4 ? rendered == 0 : rendered == 480);
    }
}
int main() {
    pixels();
    sound();
    puts("PASS USB NV12/YUY2, stride, BT.601 and full range, PCM startup, channels, wrap, mute and catch-up");
}
