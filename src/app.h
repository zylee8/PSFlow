#pragma once
#include <atomic>
#include <cstdint>
#include <string>
#include <vector>
namespace ps {
struct Device { std::wstring name, id; };
struct Settings {
    std::wstring host, account, pin, login;
    std::wstring camera, microphone; // empty microphone = silent
    int width = 1920;
};
struct Sink {
    std::atomic<bool> stop{false};
    virtual void status(const std::wstring &message) = 0;
    // CPU memory, 8-bit limited-range BT.709 NV12. Copy before return. Positive strides.
    virtual void video(int width, int height, const uint8_t *y, int yStride,
                       const uint8_t *uv, int uvStride) = 0;
    virtual void audio(const int16_t *pcm, size_t frames, int channels, int rate) = 0;
    virtual ~Sink() = default;
};
// All workers start in COM MTA. MFStartup and WSAStartup are process-wide.
std::vector<Device> cameras();
std::vector<Device> microphones();
void capture(const Settings &cfg, Sink &sink);
struct Sound {
    Sound();
    ~Sound();
    Sound(const Sound&)=delete;
    Sound& operator=(const Sound&)=delete;
    // Called serially by one producer per session. Return false on device error.
    bool play(const int16_t *pcm, size_t frames, int channels, int rate, int volume); // 0..100
private:
    struct Impl;
    Impl *impl;
};
// One session at a time. Pairing is in RAM only, tied to the host.
void remote(const Settings &cfg, Sink &sink, bool pairOnly);
bool paired(const std::wstring &host);
void forget();
}
