// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
#pragma once
#include "app.h"
#include "ps5_packets.h"
#include <windows.h>
#include <wrl/client.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mferror.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include <algorithm>

namespace ps::lan {
using Microsoft::WRL::ComPtr;

// A single session worker owns this synchronous H.264 MFT. The network
// callback never calls COM or waits for decode / render completion.
class Decoder {
    ComPtr<IMFTransform> mft;
    MFT_OUTPUT_STREAM_INFO output{};
    MFT_INPUT_STREAM_INFO input{};
    UINT32 pitch = 0, rows = 0;
    UINT32 left = 0, top = 0, width = 0, height = 0;
    LONGLONG ticks = 0;
    unsigned decoded = 0;

    static bool allocate(ComPtr<IMFSample> &sample, DWORD size, DWORD align, const Picture *source) {
        ComPtr<IMFMediaBuffer> buffer;
        // MFCreateAlignedMemoryBuffer takes a mask, not a byte count.
        DWORD alignment = 64;
        while (alignment < align && alignment < 512) alignment *= 2;
        if (align > alignment ||
            FAILED(MFCreateAlignedMemoryBuffer(size,alignment-1,&buffer)) ||
            FAILED(MFCreateSample(&sample)) || FAILED(sample->AddBuffer(buffer.Get()))) return false;
        if (source) {
            BYTE *p = nullptr;
            if (FAILED(buffer->Lock(&p,nullptr,nullptr))) return false;
            memcpy(p,source->bytes.data(),source->bytes.size());
            buffer->Unlock();
            if (FAILED(buffer->SetCurrentLength(DWORD(source->bytes.size())))) return false;
        }
        return true;
    }

    bool chooseOutput() {
        for (DWORD i = 0; i < 64; ++i) {
            ComPtr<IMFMediaType> type;
            GUID subtype{};
            if (FAILED(mft->GetOutputAvailableType(0,i,&type))) return false;
            if (FAILED(type->GetGUID(MF_MT_SUBTYPE,&subtype)) || subtype != MFVideoFormat_NV12) continue;
            if (FAILED(mft->SetOutputType(0,type.Get(),0))) continue;
            if (FAILED(MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &width, &rows)) ||
                width < 48 || rows < 48 || width > 4096 || rows > 2304 || ((width|rows)&1)) return false;
            pitch = MFGetAttributeUINT32(type.Get(),MF_MT_DEFAULT_STRIDE,width);
            if (pitch < width || pitch > 16384) return false;
            // Prefer the advertised display rectangle. The H.264 decoder
            // may expose 1088 allocated rows for a 1080-line picture.
            left = top = 0;
            height = width == 1920 && rows == 1088 ? 1080 : rows;
            for (const auto &attr : {MF_MT_MINIMUM_DISPLAY_APERTURE, MF_MT_GEOMETRIC_APERTURE}) {
                MFVideoArea rect{};
                UINT32 size = 0;
                if (FAILED(type->GetBlob(attr,reinterpret_cast<BYTE*>(&rect),sizeof(rect),&size))
                    || size != sizeof(rect)) continue;
                const UINT32 x = rect.OffsetX.value, y = rect.OffsetY.value;
                const UINT32 w = rect.Area.cx, h = rect.Area.cy;
                if (x >= width || y >= rows || w < 48 || h < 48 ||
                    w > width-x || h > rows-y || ((x|y|w|h)&1)) continue;
                left = x;
                top = y;
                width = w;
                height = h;
                break;
            }
            return SUCCEEDED(mft->GetInputStreamInfo(0,&input)) &&
                   SUCCEEDED(mft->GetOutputStreamInfo(0,&output));
        }
        return false;
    }

    bool deliver(IMFSample *sample, Sink &sink, const std::atomic<bool> &restricted) {
        ComPtr<IMFMediaBuffer> buffer;
        if (!sample || FAILED(sample->ConvertToContiguousBuffer(&buffer))) return false;
        BYTE *p = nullptr;
        DWORD used = 0;
        if (FAILED(buffer->Lock(&p,nullptr,&used))) return false;
        struct UnlockOnExit {
            IMFMediaBuffer *p;
            ~UnlockOnExit() { p->Unlock(); }
        } unlock{buffer.Get()};
        const bool valid = used >= pitch*rows*3/2;
        if (valid && !restricted && !sink.stop) {
            const BYTE *y = p + pitch*top + left;
            const BYTE *uv = p + pitch*(rows+top/2) + left;
            sink.video(int(width),int(height),y,int(pitch),uv,int(pitch));
            ++decoded;
        }
        return valid;
    }

    bool pull(Sink &sink, const std::atomic<bool> &restricted) {
        for (unsigned i = 0; i < 32; ++i) {
            ComPtr<IMFSample> sample;
            MFT_OUTPUT_DATA_BUFFER out{};
            DWORD status = 0;
            if (!(output.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES)) {
                const DWORD capacity = std::max<DWORD>(output.cbSize,pitch*rows*3/2);
                if (!allocate(sample,capacity,output.cbAlignment,nullptr)) return false;
                out.pSample = sample.Get();
            }
            const HRESULT hr = mft->ProcessOutput(0,1,&out,&status);
            if (out.pEvents) out.pEvents->Release();
            if (out.pSample && out.pSample != sample.Get()) sample.Attach(out.pSample);
            if (hr == MF_E_TRANSFORM_NEED_MORE_INPUT) return true;
            if (hr == MF_E_TRANSFORM_STREAM_CHANGE) {
                if (!chooseOutput()) return false;
                continue;
            }
            if (FAILED(hr)) return false;
            if ((out.dwStatus & MFT_OUTPUT_DATA_BUFFER_NO_SAMPLE) == MFT_OUTPUT_DATA_BUFFER_NO_SAMPLE) continue;
            if (!deliver(out.pSample,sink,restricted)) return false;
        }
        return false;
    }

public:
    bool open(int requestedWidth) {
        if (FAILED(CoCreateInstance(CLSID_CMSH264DecoderMFT,nullptr,CLSCTX_INPROC_SERVER,
                                     IID_PPV_ARGS(&mft)))) return false;
        // MF_LOW_LATENCY aliases CODECAPI_AVLowLatencyMode and the Windows
        // H.264 decoder expects UINT32 here. Continue on older implementations.
        ComPtr<IMFAttributes> attributes;
        if (SUCCEEDED(mft->GetAttributes(&attributes))) attributes->SetUINT32(MF_LOW_LATENCY,TRUE);
        ComPtr<IMFMediaType> type;
        if (FAILED(MFCreateMediaType(&type)) ||
            FAILED(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) ||
            FAILED(type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264)) ||
            FAILED(type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_MixedInterlaceOrProgressive)) ||
            FAILED(MFSetAttributeSize(type.Get(),MF_MT_FRAME_SIZE,requestedWidth,requestedWidth==1280?720:1080)) ||
            FAILED(MFSetAttributeRatio(type.Get(), MF_MT_PIXEL_ASPECT_RATIO,1,1)) ||
            FAILED(MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE,60,1)) ||
            FAILED(mft->SetInputType(0,type.Get(),0)) || !chooseOutput()) return false;
        mft->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING,0);
        mft->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0);
        return true;
    }

    bool push(const Picture &frame, Sink &sink, const std::atomic<bool> &restricted) {
        ComPtr<IMFSample> sample;
        const DWORD size = std::max<DWORD>(input.cbSize, DWORD(frame.bytes.size()));
        if (!allocate(sample,size,input.cbAlignment,&frame)) return false;
        ticks += std::clamp(frame.skipped,0,30);
        sample->SetSampleTime(ticks*10000000/60);
        sample->SetSampleDuration((ticks+1)*10000000/60 - ticks*10000000/60);
        if (frame.key) sample->SetUINT32(MFSampleExtension_CleanPoint,TRUE);
        if (!ticks || frame.skipped) sample->SetUINT32(MFSampleExtension_Discontinuity,TRUE);
        ++ticks;
        HRESULT hr = mft->ProcessInput(0,sample.Get(),0);
        if (hr == MF_E_NOTACCEPTING && pull(sink,restricted)) hr = mft->ProcessInput(0,sample.Get(),0);
        return SUCCEEDED(hr) && pull(sink,restricted);
    }

    unsigned delivered() const { return decoded; }

    // For finite offline samples only. Live playback drops the tail on stop.
    bool drain(Sink &sink, const std::atomic<bool> &restricted) {
        return SUCCEEDED(mft->ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM,0)) &&
               SUCCEEDED(mft->ProcessMessage(MFT_MESSAGE_COMMAND_DRAIN,0)) &&
               pull(sink,restricted);
    }

    void flush() {
        mft->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH,0);
        mft->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM,0);
        ticks = 0;
    }

    ~Decoder() {
        if (!mft) return;
        mft->ProcessMessage(MFT_MESSAGE_COMMAND_FLUSH,0);
        mft->ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING,0);
    }
};
}
