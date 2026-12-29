// PSFlow Windows — USB capture and common audio output.
// Port of the PSFlowMac PSCard/PSAudio paths. See licenses/00-说明.txt.
#include "app.h"
#include "capture_math.h"
#include <windows.h>
#include <audioclient.h>
#include <mmdeviceapi.h>
#include <functiondiscoverykeys_devpkey.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>
#include <cmath>
#include <mutex>
#include <thread>

namespace ps {
using Microsoft::WRL::ComPtr;
namespace {
struct MTA {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~MTA() { if (SUCCEEDED(hr)) CoUninitialize(); }
};
struct Event {
    HANDLE handle = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    ~Event() { if (handle) CloseHandle(handle); }
};
ComPtr<IMMDeviceEnumerator> endpoints() {
    ComPtr<IMMDeviceEnumerator> devices;
    CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_INPROC_SERVER,
                     IID_PPV_ARGS(devices.GetAddressOf()));
    return devices;
}
struct AudioClient {
    Event event;
    ComPtr<IAudioClient> client;
    bool started = false;
    bool open(const std::wstring* input, unsigned hz) {
        ComPtr<IMMDevice> device;
        auto list = endpoints();
        if (!list || !event.handle) return false;
        // Never silently replace a missing HDMI audio input with a microphone.
        if (input) {
            if (input->empty() || FAILED(list->GetDevice(input->c_str(), &device))) return false;
        } else if (FAILED(list->GetDefaultAudioEndpoint(eRender, eConsole, &device))) return false;
        if (FAILED(device->Activate(__uuidof(IAudioClient), CLSCTX_INPROC_SERVER, nullptr,
                                    reinterpret_cast<void**>(client.GetAddressOf())))) return false;
        WAVEFORMATEX pcm{WAVE_FORMAT_PCM, 2, hz, hz*4, 4, 16, 0};
        DWORD flags = AUDCLNT_STREAMFLAGS_EVENTCALLBACK |
                      AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
        if (!input) flags |= AUDCLNT_STREAMFLAGS_NOPERSIST;
        return SUCCEEDED(client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, &pcm, nullptr)) &&
               SUCCEEDED(client->SetEventHandle(event.handle));
    }
    bool start() { started = SUCCEEDED(client->Start()); return started; }
    ~AudioClient() { if (started) client->Stop(); }
};

bool captureAudio(const std::wstring &id, Sink &sink, std::atomic<bool> &done) {
    MTA com;
    AudioClient device;
    ComPtr<IAudioCaptureClient> input;
    if (FAILED(com.hr) || !device.open(&id, 48000) ||
        FAILED(device.client->GetService(IID_PPV_ARGS(input.GetAddressOf()))) ||
        !device.start()) return false;
    std::vector<int16_t> quiet;
    ULONGLONG last = GetTickCount64();
    while (!done && !sink.stop) {
        const DWORD result = WaitForSingleObject(device.event.handle, 40);
        if (GetTickCount64() - last > 4000) return false;
        if (result == WAIT_TIMEOUT) continue;
        if (result != WAIT_OBJECT_0) return false;
        while (!done && !sink.stop) {
            BYTE* data = nullptr;
            DWORD flags = 0;
            UINT32 frames = 0;
            const HRESULT hr = input->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
            if (hr == AUDCLNT_S_BUFFER_EMPTY) break;
            if (FAILED(hr)) return false;
            if (frames && frames <= 16384) {
                last = GetTickCount64();
                if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
                    quiet.resize(frames*2);
                    sink.audio(quiet.data(), frames, 2, 48000);
                } else if (data) sink.audio(reinterpret_cast<int16_t*>(data), frames, 2, 48000);
            }
            if (FAILED(input->ReleaseBuffer(frames))) return false;
        }
    }
    return true;
}
}

std::vector<Device> microphones() {
    std::vector<Device> result;
    auto devices = endpoints();
    ComPtr<IMMDeviceCollection> items;
    UINT count = 0;
    if (!devices || FAILED(devices->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, &items)) ||
        FAILED(items->GetCount(&count))) return result;
    for (UINT i = 0; i < count; ++i) {
        ComPtr<IMMDevice> item;
        ComPtr<IPropertyStore> store;
        LPWSTR id = nullptr;
        PROPVARIANT name{};
        if (SUCCEEDED(items->Item(i, &item)) && SUCCEEDED(item->GetId(&id)) &&
            SUCCEEDED(item->OpenPropertyStore(STGM_READ, &store)) &&
            SUCCEEDED(store->GetValue(PKEY_Device_FriendlyName, &name)) &&
            name.vt == VT_LPWSTR && name.pwszVal && *name.pwszVal && id && *id)
            result.push_back({name.pwszVal, id});
        PropVariantClear(&name);
        CoTaskMemFree(id);
    }
    return result;
}

struct Sound::Impl {
    media::AudioRing ring;
    std::atomic<bool> failed{false}, stop{false};
    std::thread worker;
    int rate = 0;
    bool render() {
        MTA com;
        AudioClient device;
        ComPtr<IAudioRenderClient> output;
        UINT32 capacity = 0;
        if (FAILED(com.hr) || !device.open(nullptr, rate) ||
            FAILED(device.client->GetBufferSize(&capacity)) || capacity == 0 || capacity > 16384 ||
            FAILED(device.client->GetService(IID_PPV_ARGS(output.GetAddressOf())))) return false;
        // Preload the endpoint before starting it, then write only its free space.
        ULONGLONG last = GetTickCount64();
        while (!stop) {
            if (device.started) {
                const auto result = WaitForSingleObject(device.event.handle, 40);
                if (GetTickCount64() - last > 3000) return false;
                if (result == WAIT_TIMEOUT) continue;
                if (result != WAIT_OBJECT_0) return false;
            }
            last = GetTickCount64();
            UINT32 padding = 0;
            if (FAILED(device.client->GetCurrentPadding(&padding)) || padding > capacity) return false;
            const UINT32 count = capacity-padding;
            if (!count) continue;
            BYTE* data = nullptr;
            if (FAILED(output->GetBuffer(count, &data))) return false;
            const auto written = ring.pull(reinterpret_cast<int16_t*>(data), count, rate);
            if (FAILED(output->ReleaseBuffer(count, written ? 0 : AUDCLNT_BUFFERFLAGS_SILENT)))
                return false;
            if (!device.started && !device.start()) return false;
        }
        return true;
    }
    ~Impl() {
        stop = true;
        if (worker.joinable()) worker.join();
    }
};
Sound::Sound() : impl(new Impl) {}
Sound::~Sound() { delete impl; }
bool Sound::play(const int16_t *pcm, size_t frames, int channels, int rate, int volume) {
    auto &state = *impl;
    if (state.failed || rate < 8000 || rate > 96000 || (state.rate && state.rate != rate) ||
        !pcm || frames > 16384 || (channels != 1 && channels != 2)) return false;
    if (!frames) return true;
    // Full ring = a late packet, not an output-device failure.
    state.ring.push(pcm, frames, channels, volume);
    if (!state.rate) {
        state.rate = rate;
        try {
            state.worker = std::thread([p = impl] { if (!p->render()) p->failed = true; });
        } catch (...) { state.failed = true; }
    }
    return !state.failed;
}

namespace {
std::wstring attr(IMFAttributes* attrs, REFGUID key) {
    LPWSTR value = nullptr;
    UINT32 n = 0;
    if (FAILED(attrs->GetAllocatedString(key, &value, &n))) return {};
    std::wstring result(value, n);
    CoTaskMemFree(value);
    return result;
}
ComPtr<IMFAttributes> cameraFilter() {
    ComPtr<IMFAttributes> attrs;
    if (FAILED(MFCreateAttributes(&attrs, 2)) ||
        FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                              MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) return {};
    return attrs;
}
}
std::vector<Device> cameras() {
    std::vector<Device> result;
    auto filter = cameraFilter();
    IMFActivate** items = nullptr;
    UINT32 count = 0;
    if (!filter || FAILED(MFEnumDeviceSources(filter.Get(), &items, &count))) return result;
    for (UINT32 i = 0; i < count; ++i) {
        auto name = attr(items[i], MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME);
        auto id = attr(items[i], MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK);
        if (!name.empty() && !id.empty()) result.push_back({name, id});
        items[i]->Release();
    }
    CoTaskMemFree(items);
    return result;
}

namespace {
constexpr DWORD videoStream = MF_SOURCE_READER_FIRST_VIDEO_STREAM;

// One outstanding read. MF can still finish a callback after Flush. The callback
// holds only its own COM references and never retains the player or a UI pointer.
struct Delivery {
    HRESULT hr = S_OK;
    DWORD flags = 0;
    ComPtr<IMFSample> sample;
};
class Receiver final : public IMFSourceReaderCallback {
    std::atomic<ULONG> refs{1};
    std::mutex mutex;
    Delivery next;
public:
    Event ready;
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** obj) override {
        if (!obj) return E_POINTER;
        *obj = nullptr;
        if (iid != __uuidof(IUnknown) && iid != __uuidof(IMFSourceReaderCallback))
            return E_NOINTERFACE;
        *obj = static_cast<IMFSourceReaderCallback*>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        ULONG n = --refs;
        if (!n) delete this;
        return n;
    }
    HRESULT STDMETHODCALLTYPE OnReadSample(HRESULT hr, DWORD, DWORD flags,
                                           LONGLONG, IMFSample* sample) override {
        std::lock_guard<std::mutex> lock(mutex);
        next = {hr, flags, sample};
        SetEvent(ready.handle);
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OnEvent(DWORD, IMFMediaEvent*) override { return S_OK; }
    HRESULT STDMETHODCALLTYPE OnFlush(DWORD) override { return S_OK; }
    Delivery take() {
        std::lock_guard<std::mutex> lock(mutex);
        return std::move(next);
    }
};

struct Mode {
    ComPtr<IMFMediaType> native;
    GUID subtype{};
    UINT32 width = 0, height = 0, numerator = 0, denominator = 0;
    unsigned priority = 0;
};
bool describe(IMFMediaType *type, Mode& m) {
    const auto scan = MFGetAttributeUINT32(type, MF_MT_INTERLACE_MODE, MFVideoInterlace_Unknown);
    return (scan == MFVideoInterlace_Progressive || scan == MFVideoInterlace_Unknown) &&
           SUCCEEDED(type->GetGUID(MF_MT_SUBTYPE, &m.subtype)) &&
           SUCCEEDED(MFGetAttributeSize(type, MF_MT_FRAME_SIZE, &m.width, &m.height)) &&
           ((m.width == 1920 && m.height == 1080) || (m.width == 1280 && m.height == 720)) &&
           SUCCEEDED(MFGetAttributeRatio(type, MF_MT_FRAME_RATE, &m.numerator, &m.denominator)) &&
           m.denominator && m.numerator;
}
bool readFormat(IMFSourceReader* reader, media::Format& format) {
    ComPtr<IMFMediaType> type;
    Mode m;
    if (FAILED(reader->GetCurrentMediaType(videoStream, &type)) || !describe(type.Get(), m) ||
        (m.subtype != MFVideoFormat_NV12 && m.subtype != MFVideoFormat_YUY2)) return false;
    const auto matrix = MFGetAttributeUINT32(type.Get(), MF_MT_YUV_MATRIX, MFVideoTransferMatrix_Unknown);
    const auto range = MFGetAttributeUINT32(type.Get(), MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_Unknown);
    if (matrix != MFVideoTransferMatrix_Unknown && matrix != MFVideoTransferMatrix_BT709 &&
        matrix != MFVideoTransferMatrix_BT601) return false;
    format.width = m.width;
    format.height = m.height;
    format.packed = m.subtype == MFVideoFormat_YUY2;
    format.stride = MFGetAttributeUINT32(type.Get(), MF_MT_DEFAULT_STRIDE, m.width*(format.packed ? 2 : 1));
    format.full = range == MFNominalRange_0_255;
    format.bt601 = matrix == MFVideoTransferMatrix_BT601;
    return true;
}
bool configure(IMFSourceReader* reader, unsigned preferred, media::Format& format,
               std::wstring& label) {
    std::vector<Mode> modes;
    for (DWORD i = 0; i < 2048; ++i) {
        Mode m;
        if (FAILED(reader->GetNativeMediaType(videoStream, i, &m.native))) break;
        if (!describe(m.native.Get(), m)) continue;
        const double fps = m.numerator/double(m.denominator);
        if (fps < 23.9 || fps > 60.1) continue;
        // Favor 60 Hz over resolution. Preserve the exact driver rational
        // (e.g. 60000/1001), then prefer the requested size and native NV12.
        m.priority = unsigned(std::lround(fps))*100 + (m.width == preferred ? 10 : 0);
        if (m.subtype == MFVideoFormat_NV12) m.priority += 3;
        else if (m.subtype == MFVideoFormat_YUY2) m.priority += 2;
        else if (m.subtype != MFVideoFormat_MJPG) continue;
        modes.push_back(std::move(m));
    }
    std::stable_sort(modes.begin(), modes.end(), [](const Mode &a, const Mode &b) {
        return a.priority > b.priority;
    });
    ComPtr<IMFSourceReaderEx> ex;
    reader->QueryInterface(IID_PPV_ARGS(ex.GetAddressOf()));
    for (auto& m : modes) {
        DWORD flags = 0;
        const bool setNative = ex && SUCCEEDED(ex->SetNativeMediaType(videoStream, m.native.Get(), &flags));
        if ((!setNative || m.subtype != MFVideoFormat_MJPG) &&
            FAILED(reader->SetCurrentMediaType(videoStream, nullptr, m.native.Get()))) continue;
        if (m.subtype == MFVideoFormat_MJPG) {
            // Source Reader inserts the OS Motion JPEG decoder if installed.
            bool decoded = false;
            for (GUID subtype : {MFVideoFormat_NV12, MFVideoFormat_YUY2}) {
                ComPtr<IMFMediaType> request;
                if (FAILED(MFCreateMediaType(&request))) continue;
                request->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
                request->SetGUID(MF_MT_SUBTYPE, subtype);
                MFSetAttributeSize(request.Get(), MF_MT_FRAME_SIZE, m.width, m.height);
                MFSetAttributeRatio(request.Get(), MF_MT_FRAME_RATE, m.numerator, m.denominator);
                if (SUCCEEDED(reader->SetCurrentMediaType(videoStream, nullptr, request.Get()))) {
                    decoded = true;
                    break;
                }
            }
            if (!decoded) continue;
        }
        if (!readFormat(reader, format) || format.width != m.width) continue;
        const wchar_t* name = m.subtype == MFVideoFormat_MJPG ? L"MJPEG" :
                              m.subtype == MFVideoFormat_YUY2 ? L"YUY2" : L"NV12";
        label = std::to_wstring(m.height) + L"p" +
                std::to_wstring(std::lround(m.numerator/double(m.denominator))) + L" " + name;
        return true;
    }
    return false;
}

bool submit(IMFSample* sample, media::Format format, Sink& sink, std::vector<uint8_t>& scratch) {
    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(sample->ConvertToContiguousBuffer(&buffer))) return false;
    ComPtr<IMF2DBuffer2> image;
    BYTE *row = nullptr, *base = nullptr;
    DWORD length = 0;
    LONG stride = 0;
    const bool locked2D = SUCCEEDED(buffer.As(&image)) &&
        SUCCEEDED(image->Lock2DSize(MF2DBuffer_LockFlags_Read, &row, &stride, &base, &length));
    if (locked2D) {
        const auto offset = uintptr_t(row) - uintptr_t(base);
        if (stride <= 0 || offset >= length) { image->Unlock2D(); return false; }
        length -= DWORD(offset);
        format.stride = unsigned(stride);
    } else {
        if (FAILED(buffer->Lock(&row, nullptr, &length))) return false;
        // IMFMediaBuffer::Lock may provide a tight staging copy of a 2-D buffer.
        const unsigned tight = format.width * (format.packed ? 2 : 1);
        if (length == tight * (format.packed ? format.height : format.height*3/2))
            format.stride = tight;
    }
    const uint8_t *y = nullptr, *uv = nullptr;
    int pitch = 0;
    const bool ok = media::normalize(format, row, length, scratch, y, uv, pitch);
    if (ok) sink.video(format.width, format.height, y, pitch, uv, pitch);
    if (locked2D) image->Unlock2D();
    else buffer->Unlock();
    return ok;
}
struct Camera {
    ComPtr<IMFMediaSource> source;
    ComPtr<Receiver> receiver;
    ComPtr<IMFSourceReader> reader;
    bool open(const std::wstring& id) {
        auto options = cameraFilter();
        if (id.empty() || !options ||
            FAILED(options->SetString(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK, id.c_str())) ||
            FAILED(MFCreateDeviceSource(options.Get(), &source))) return false;
        ComPtr<IMFAttributes> attrs;
        receiver.Attach(new Receiver);
        if (!receiver->ready.handle || FAILED(MFCreateAttributes(&attrs, 3)) ||
            FAILED(attrs->SetUnknown(MF_SOURCE_READER_ASYNC_CALLBACK, receiver.Get()))) return false;
        attrs->SetUINT32(MF_LOW_LATENCY, TRUE);
        attrs->SetUINT32(MF_SOURCE_READER_DISCONNECT_MEDIASOURCE_ON_SHUTDOWN, TRUE);
        return SUCCEEDED(MFCreateSourceReaderFromMediaSource(source.Get(), attrs.Get(), &reader)) &&
               SUCCEEDED(reader->SetStreamSelection(videoStream, TRUE));
    }
    bool request() {
        return SUCCEEDED(reader->ReadSample(videoStream, 0, nullptr, nullptr, nullptr, nullptr));
    }
    ~Camera() {
        if (reader) {
            reader->Flush(videoStream);
            reader.Reset();
        }
        if (source) source->Shutdown();
    }
};
}

void capture(const Settings &cfg, Sink &sink) {
    if (cfg.camera.empty()) { sink.status(L"请先选择采集卡的视频设备。"); return; }
    Camera camera;
    if (!camera.open(cfg.camera)) {
        sink.status(L"无法打开视频设备，请检查 USB、相机权限和其他采集程序。");
        return;
    }
    std::wstring mode;
    media::Format format;
    if (!configure(camera.reader.Get(), cfg.width, format, mode)) {
        sink.status(L"没有可用的 720p / 1080p NV12、YUY2 或 MJPEG 模式。");
        return;
    }
    sink.status(L"采集卡 · " + mode + (cfg.microphone.empty() ? L" · 无声" : L" · 已选择音频输入"));
    struct AudioWorker {
        std::atomic<bool> done{false};
        std::thread worker;
        void finish() {
            done = true;
            if (worker.joinable()) worker.join();
        }
        ~AudioWorker() { finish(); }
    } audio;
    std::vector<uint8_t> scratch;
    unsigned bad = 0;
    ULONGLONG last = GetTickCount64();
    bool pending = camera.request();
    const wchar_t* failure = L"采集已中断，请检查 USB 与 HDMI 连接。";
    while (!sink.stop && pending) {
        DWORD result = WaitForSingleObject(camera.receiver->ready.handle, 40);
        if (GetTickCount64() - last > 4000) {
            failure = L"未收到有效画面，请检查主机输出、HDMI IN 和 USB 带宽。";
            break;
        }
        if (result == WAIT_TIMEOUT) continue;
        if (result != WAIT_OBJECT_0) break;
        auto delivery = camera.receiver->take();
        if (FAILED(delivery.hr) || (delivery.flags & (MF_SOURCE_READERF_ERROR |
                                                      MF_SOURCE_READERF_ENDOFSTREAM))) break;
        if (delivery.flags & (MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED |
                              MF_SOURCE_READERF_NATIVEMEDIATYPECHANGED)) {
            if (!readFormat(camera.reader.Get(), format)) {
                failure = L"采集卡格式已改变，请重新打开采集。";
                break;
            }
        }
        pending = camera.request();
        if (!delivery.sample) continue;
        if (!submit(delivery.sample.Get(), format, sink, scratch)) {
            if (++bad < 6) continue;
            failure = L"采集卡帧格式不兼容，请尝试另一分辨率。";
            break;
        }
        last = GetTickCount64();
        bad = 0;
        if (!sink.stop && !cfg.microphone.empty() && !audio.worker.joinable()) {
            audio.worker = std::thread([&] {
                bool ok = false;
                try { ok = captureAudio(cfg.microphone, sink, audio.done); } catch (...) {}
                if (!ok && !audio.done && !sink.stop)
                    sink.status(L"画面继续播放。请检查采集卡音频输入、麦克风权限和 48 kHz 立体声。");
            });
        }
    }
    audio.finish();
    if (!sink.stop) sink.status(failure);
}
} // namespace ps
