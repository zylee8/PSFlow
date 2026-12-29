// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Windows-only MFT test. No Winsock startup, credentials, devices or network.
#include "../src/ps5_decoder.h"
#include "ps5_fixture.h"
#include <cstdio>
#include <cstdlib>

struct Check : ps::Sink {
    unsigned count = 0;
    bool valid = true;
    void status(const std::wstring &) override {}
    void audio(const int16_t *,size_t,int,int) override {}
    void video(int width, int height, const uint8_t *y, int ys, const uint8_t *uv, int cs) override {
        if (width != 1280 || height != 720 || ys < width || cs < width || !y || !uv) {
            valid = false;
            return;
        }
        y += 360*ys;
        uv += 180*cs;
        auto closeEnough = [](int val, int target){return std::abs(val-target) <= 8;};
        valid &= closeEnough(y[320], count < 6 ? 48 : 176) && closeEnough(y[960], count < 6 ? 176 : 48) &&
                 closeEnough(uv[320],80) && closeEnough(uv[321],176) && closeEnough(uv[960],192) && closeEnough(uv[961],96);
        ++count;
    }
};

static int checkStream() {
    Check sink;
    std::atomic<bool> restricted{false};
    ps::lan::Decoder decoder;
    ps::lan::H264 parser;
    if (!decoder.open(1280)) {
        std::puts("FAIL H.264 decoder initialization (Windows Media Foundation)");
        return 3;
    }
    size_t offset = 0;
    for (unsigned size : packetSizes) {
        ps::lan::Picture frame;
        if (size > sizeof(streamBytes)-offset || !parser.unpack(frame,streamBytes+offset,size)) {
            std::printf("FAIL parser at byte %zu\n", offset);
            return 4;
        }
        if (offset && (frame.bytes.empty() || !decoder.push(frame,sink,restricted))) {
            std::printf("FAIL H.264 MFT input/output at byte %zu\n", offset);
            return 5;
        }
        offset += size;
    }
    if (!decoder.drain(sink,restricted) || !sink.valid || sink.count != 12) {
        std::printf("FAIL NV12 dimensions, pixels or drain. Frames: %u / 12\n", sink.count);
        return 6;
    }
    std::puts("PASS Windows H.264 MFT -> NV12: 12 synthetic 1280x720 frames, Y/UV checks");
    return 0;
}

int main() {
    if (FAILED(CoInitializeEx(nullptr,COINIT_MULTITHREADED))) {
        std::puts("FAIL COM initialization");
        return 1;
    }
    if (FAILED(MFStartup(MF_VERSION))) {
        CoUninitialize();
        std::puts("FAIL Media Foundation initialization");
        return 2;
    }
    const int result = checkStream();
    MFShutdown();
    CoUninitialize();
    return result;
}
