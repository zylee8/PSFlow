// PSFlow Windows — CPU-side capture normalization and playout buffer.
// Derived from PSFlowMac 0.7.0 PSCard / PSAudio. See licenses/00-说明.txt.
#pragma once
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstddef>
#include <vector>

namespace ps::media {

struct Format {
    unsigned width = 0, height = 0, stride = 0;
    bool packed = false, full = false, bt601 = false;
};

// NV12 and YUY2 are top down. A tight NV12 result is borrowed for the
// duration of the caller's sample lock. Only convert when necessary.
inline bool normalize(Format f, const uint8_t* src, size_t size,
                      std::vector<uint8_t>& scratch,
                      const uint8_t*& y, const uint8_t*& uv, int& pitch) {
    const unsigned w = f.width, h = f.height, s = f.stride;
    if (!src || w == 0 || h == 0 || ((w | h) & 1) || w > 3840 || h > 2160 ||
        s < w * (f.packed ? 2u : 1u) || s > 65536 ||
        size < size_t(s) * (f.packed ? h : h + h/2)) return false;
    if (!f.packed && !f.full && !f.bt601) {
        y = src; uv = src + s*h; pitch = int(s);
        return true;
    }
    scratch.resize(w*h*3/2);
    auto* luma = scratch.data();
    auto* chroma = luma + w*h;
    for (unsigned r = 0; r < h; r += 2) {
        auto* top = src + s*r;
        auto* bottom = top + s;
        auto* out = luma + w*r;
        auto* outUV = chroma + w*(r/2);
        for (unsigned x = 0; x < w; x += 2) {
            const unsigned i = f.packed ? x*2 : x;
            const unsigned j = i + (f.packed ? 2 : 1);
            int u, v;
            if (f.packed) {
                u = (top[i+1] + bottom[i+1] + 1)/2;
                v = (top[i+3] + bottom[i+3] + 1)/2;
            } else {
                auto* in = src + s*(h+r/2);
                u = in[x]; v = in[x+1];
            }
            if (!f.bt601 && !f.full) {
                out[x] = top[i]; out[x+1] = top[j];
                out[x+w] = bottom[i]; out[x+1+w] = bottom[j];
                outUV[x] = uint8_t(u); outUV[x+1] = uint8_t(v);
                continue;
            }
            // Fixed point BT.601 -> BT.709, plus full to video range.
            u -= 128; v -= 128;
            const int k = f.full ? 880 : 1001; // 1024 * 219 / chroma span
            const int bias = f.bt601 ? ((-121*u - 218*v) * k + 512)/1024 : 0;
            auto convert = [&](int l) {
                const int base = f.full ? 16*1024 + 879*l : 1024*l;
                return uint8_t(std::clamp((base + bias + 512)/1024, 16, 235));
            };
            out[x] = convert(top[i]); out[x+1] = convert(top[j]);
            out[x+w] = convert(bottom[i]); out[x+w+1] = convert(bottom[j]);
            auto center = [&](int value) {
                if (f.full) value = value * 224 / 255;
                return uint8_t(std::clamp((128*1024 + value + 512)/1024, 16, 240));
            };
            outUV[x] = center(f.bt601 ? 1043*u + 117*v : 1024*u);
            outUV[x+1] = center(f.bt601 ? 77*u + 1050*v : 1024*v);
        }
    }
    y = luma; uv = chroma; pitch = int(w);
    return true;
}

// Single producer (UAC or Opus), single consumer (WASAPI). The producer
// never waits for an audio device. During jitter bursts the playout side
// resynchronizes and fades in, rather than accumulating unbounded delay.
class AudioRing {
    static constexpr size_t capacity = 16384, mask = capacity-1;
    int16_t samples[capacity*2]{};
    alignas(64) std::atomic<uint64_t> head{0};
    alignas(64) std::atomic<uint64_t> tail{0};
    std::atomic<int> gain{80};
    std::atomic<size_t> packet{0};
    int fade = 0;
    bool playing = false;
    size_t window = 0, minimum = 0, credit = 0;
    bool recover = false;
public:
    bool push(const int16_t *pcm, size_t count, int channels, int volume) {
        if (!pcm || (channels != 1 && channels != 2) || count > capacity) return false;
        gain.store(std::clamp(volume, 0, 100), std::memory_order_relaxed);
        const auto h = head.load(std::memory_order_relaxed);
        if (h - tail.load(std::memory_order_acquire) + count > capacity) return false;
        for (size_t i = 0; i < count; ++i) {
            const size_t p = ((h+i) & mask)*2;
            samples[p] = pcm[i*channels];
            samples[p+1] = pcm[(i+1)*channels-1];
        }
        packet.store(count, std::memory_order_relaxed);
        head.store(h + count, std::memory_order_release);
        return true;
    }
    size_t pull(int16_t *out, size_t count, unsigned rate) {
        std::fill_n(out, count*2, int16_t(0));
        auto t = tail.load(std::memory_order_relaxed);
        const auto h = head.load(std::memory_order_acquire);
        size_t available = size_t(h-t);
        // A packet can span more than 30 ms (e.g. the demonstration tone).
        // Do not drain it into the endpoint before the next packet can arrive.
        const size_t lead = std::min<size_t>(packet.load(std::memory_order_relaxed) + count,
                                             rate*90/1000);
        const size_t goal = std::min<size_t>(capacity, std::max<size_t>({count, rate*30/1000, lead}));
        if (!playing && available < goal) return 0;
        const bool stale = available > std::min<size_t>(capacity-1, rate*120/1000);
        if (!playing || stale) {
            if (stale && available > goal) { t = h-goal; available = goal; }
            playing = true; fade = 48;
            window = credit = 0; recover = false;
        }
        const auto n = std::min(count, available);
        const auto low = available-n;
        minimum = window ? std::min(minimum, low) : low;
        window += n;
        if (window >= rate*2) {
            window = credit = 0;
            recover = minimum > goal;
        }
        // Like PSRingRender, remove sustained excess at at most 0.625%.
        size_t extra = 0;
        if (recover && low > goal) {
            credit += n; extra = std::min(low-goal, credit/160); credit %= 160;
        }
        const auto scale = gain.load(std::memory_order_relaxed)/100.f;
        for (size_t i = 0; i < n; ++i) {
            size_t p = (t+i) & mask;
            auto v = scale;
            if (fade) { v *= (49-fade)/48.f; --fade; }
            if (n < count && n-i <= 48) v *= (n-1-i)/48.f;
            if (!extra) {
                out[2*i] = int16_t(v*samples[2*p]);
                out[2*i+1] = int16_t(v*samples[2*p+1]);
            } else {
                const size_t phase = i*extra;
                p = (p + phase/n) & mask;
                const auto q = (p+1) & mask;
                const float mix = float(phase%n)/float(n);
                for (size_t c = 0; c < 2; ++c) {
                    const int a = samples[2*p+c], b = samples[2*q+c];
                    out[2*i+c] = int16_t(v*(a + (b-a)*mix));
                }
            }
        }
        tail.store(t+n+extra, std::memory_order_release);
        if (n < count) playing = false;
        return n;
    }
};
}
