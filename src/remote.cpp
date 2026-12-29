// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Windows LAN client adapted from PSFlowMac PSConsole / PSRemote / PSPad.
// Uses the public chiaki-ng 1.10.1 API. No discovery, wake, PSN login,
// cloud traversal, registration files or session logs.
#include "ps5_decoder.h"
#include <xinput.h>
#include <chiaki/session.h>
#include <chiaki/opusdecoder.h>
#include <condition_variable>
#include <chrono>
#include <deque>
#include <mutex>

namespace ps {
namespace {
using namespace lan;
using namespace std::chrono_literals;

struct Registration {
    char key[CHIAKI_SESSION_AUTH_SIZE]{};
    uint8_t morning[16]{};
    void erase() { SecureZeroMemory(this,sizeof(*this)); }
    ~Registration() { erase(); }
};
Registration saved;
std::wstring savedHost;
std::mutex savedMutex;

struct Core {
    const bool ready = chiaki_lib_init() == CHIAKI_ERR_SUCCESS;
    // chiaki_lib_init takes a separate Winsock reference on Windows.
    ~Core() { if (ready) WSACleanup(); }
};

struct PairResult {
    Registration registration;
    bool success = false;
    std::atomic<bool> done{false};
    static void callback(ChiakiRegistEvent *event, void *context) {
        auto &r = *static_cast<PairResult*>(context);
        const auto *h = event->registered_host;
        if (event->type == CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS && h && chiaki_target_is_ps5(h->target)) {
            memcpy(r.registration.key,h->rp_regist_key,sizeof(r.registration.key));
            memcpy(r.registration.morning,h->rp_key,sizeof(r.registration.morning));
            r.success = true;
        }
        r.done = true;
    }
};

void pairConsole(const Settings &cfg, Sink &sink, const std::string &host, ChiakiLog &log) {
    ChiakiRegistInfo info{};
    if (!digits(cfg.pin,8) || !accountBytes(cfg.account,info.psn_account_id)) {
        sink.status(L"请输入数字或 Base64 格式的账号 ID 和 PS5 显示的 8 位配对码");
        return;
    }
    info.target = CHIAKI_TARGET_PS5_1;
    info.host = host.c_str();
    info.broadcast = false;
    for (auto c : cfg.pin) info.pin = info.pin*10 + (c-L'0');
    ChiakiRegist reg{};
    PairResult result;
    sink.status(L"正在与局域网内的 PS5 配对…");
    const auto rc = chiaki_regist_start(&reg,&log,&info,PairResult::callback,&result);
    SecureZeroMemory(&info,sizeof(info));
    if (rc != CHIAKI_ERR_SUCCESS) {
        SecureZeroMemory(&reg,sizeof(reg));
        sink.status(L"无法启动 PS5 配对服务");
        return;
    }
    while (!result.done && !sink.stop) Sleep(15);
    if (!result.done) chiaki_regist_stop(&reg);
    chiaki_regist_fini(&reg); // joins outside the callback
    SecureZeroMemory(&reg,sizeof(reg));
    if (sink.stop) return;
    if (!result.success) {
        sink.status(L"配对失败，请检查账号、主机地址和 8 位配对码");
        return;
    }
    {
        std::lock_guard<std::mutex> guard(savedMutex);
        savedHost = cfg.host;
        saved = result.registration;
    }
    sink.status(L"本次运行已配对，可以连接 PS5");
}

const wchar_t *quitText(ChiakiQuitReason reason) {
    switch (reason) {
        case CHIAKI_QUIT_REASON_STOPPED: return L"已断开连接";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_IN_USE: return L"远程游玩已被占用";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_VERSION_MISMATCH: return L"主机和客户端的串流协议版本不兼容";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_CONNECTION_REFUSED:
        case CHIAKI_QUIT_REASON_CTRL_CONNECTION_REFUSED: return L"主机拒绝连接，请开启远程游玩并进入主界面";
        case CHIAKI_QUIT_REASON_PSN_REGIST_FAILED: return L"需要重新配对 PS5";
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_SHUTDOWN: return L"主机已关机或待机";
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_DISCONNECTED: return L"主机已结束串流";
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_UNKNOWN: return L"视频连接中断，请检查局域网连接";
        default: return L"无法连接，请检查 PS5 是否开机、地址和配对状态是否正确";
    }
}

// The four face buttons follow their physical PlayStation positions.
// Poll only while this process owns the foreground window. Switching away
// releases held controls even if the user keeps the physical button down.
class Pad {
    ChiakiControllerState last{};
    std::chrono::steady_clock::time_point pollAfter{};
    static int16_t axis(int n) {
        return (n > -1802 && n < 1802) ? 0 : int16_t(std::clamp(n,-32767,32767));
    }
    static ChiakiControllerState read() {
        ChiakiControllerState s{};
        chiaki_controller_state_set_idle(&s);
        DWORD foreground = 0;
        const HWND window = GetForegroundWindow();
        if (!window || !GetWindowThreadProcessId(window,&foreground) || foreground != GetCurrentProcessId())
            return s;
        XINPUT_STATE pad{};
        if (XInputGetState(0,&pad) == ERROR_SUCCESS) {
            const auto &p = pad.Gamepad;
            static constexpr struct { WORD button; ChiakiControllerButton action; } map[] = {
                {XINPUT_GAMEPAD_A,CHIAKI_CONTROLLER_BUTTON_CROSS},
                {XINPUT_GAMEPAD_B,CHIAKI_CONTROLLER_BUTTON_MOON},
                {XINPUT_GAMEPAD_X,CHIAKI_CONTROLLER_BUTTON_BOX},
                {XINPUT_GAMEPAD_Y,CHIAKI_CONTROLLER_BUTTON_PYRAMID},
                {XINPUT_GAMEPAD_DPAD_UP,CHIAKI_CONTROLLER_BUTTON_DPAD_UP},
                {XINPUT_GAMEPAD_DPAD_DOWN,CHIAKI_CONTROLLER_BUTTON_DPAD_DOWN},
                {XINPUT_GAMEPAD_DPAD_LEFT,CHIAKI_CONTROLLER_BUTTON_DPAD_LEFT},
                {XINPUT_GAMEPAD_DPAD_RIGHT,CHIAKI_CONTROLLER_BUTTON_DPAD_RIGHT},
                {XINPUT_GAMEPAD_START,CHIAKI_CONTROLLER_BUTTON_OPTIONS},
                {XINPUT_GAMEPAD_BACK,CHIAKI_CONTROLLER_BUTTON_SHARE},
                {XINPUT_GAMEPAD_LEFT_SHOULDER,CHIAKI_CONTROLLER_BUTTON_L1},
                {XINPUT_GAMEPAD_RIGHT_SHOULDER,CHIAKI_CONTROLLER_BUTTON_R1},
                {XINPUT_GAMEPAD_LEFT_THUMB,CHIAKI_CONTROLLER_BUTTON_L3},
                {XINPUT_GAMEPAD_RIGHT_THUMB,CHIAKI_CONTROLLER_BUTTON_R3}
            };
            for (const auto &pair : map) if (p.wButtons & pair.button) s.buttons |= pair.action;
            s.l2_state = p.bLeftTrigger;
            s.r2_state = p.bRightTrigger;
            s.left_x = axis(p.sThumbLX);
            s.left_y = axis(-p.sThumbLY);
            s.right_x = axis(p.sThumbRX);
            s.right_y = axis(-p.sThumbRY);
        }
        if (GetAsyncKeyState(VK_F1) & 0x8000) s.buttons |= CHIAKI_CONTROLLER_BUTTON_PS;
        if (GetAsyncKeyState(VK_F2) & 0x8000) s.buttons |= CHIAKI_CONTROLLER_BUTTON_TOUCHPAD;
        return s;
    }
public:
    Pad() { chiaki_controller_state_set_idle(&last); }
    void update(ChiakiSession &session) {
        auto now = std::chrono::steady_clock::now();
        if (now < pollAfter) return;
        pollAfter = now + 4ms;
        auto current = read();
        if (!chiaki_controller_state_equals(&current,&last)) {
            chiaki_session_set_controller_state(&session,&current);
            last = current;
        }
    }
    void release(ChiakiSession &session) {
        chiaki_controller_state_set_idle(&last);
        chiaki_session_set_controller_state(&session,&last);
    }
};

struct RemoteSession {
    Sink &sink;
    ChiakiSession api{};
    ChiakiOpusDecoder opus{};
    H264 parser;
    Recovery recovery;
    Decoder decoder;
    Pad pad;
    std::atomic<bool> connected{false}, quit{false}, stopping{false}, restricted{false};
    std::atomic<int> pinRequest{0};
    std::atomic<bool> failed{false};
    ChiakiQuitReason reason = CHIAKI_QUIT_REASON_NONE;
    int channels = 0, rate = 0;

    // Keep timing-critical callbacks short. Cap the queue and wait for a
    // fresh IDR after overflow rather than feeding a chain of missing refs.
    std::mutex mutex;
    std::condition_variable wake;
    std::deque<Picture> queued;
    bool flushRequested = false;
    std::atomic<bool> needKey{false};

    explicit RemoteSession(Sink &out) : sink(out) {}

    // Nothing may unwind through a C callback or release the context while
    // Chiaki still owns worker threads, including on allocation failure.
    void abortCallback() noexcept {
        failed = true;
        wake.notify_one();
    }
    static void onEvent(ChiakiEvent *e, void *user) noexcept try {
        auto &s = *static_cast<RemoteSession*>(user);
        switch(e->type) {
            case CHIAKI_EVENT_CONNECTED: {
                const SOCKET fd = s.api.stream_connection.takion.sock;
                int bytes = 0, n = sizeof(bytes);
                if (!getsockopt(fd,SOL_SOCKET,SO_RCVBUF,reinterpret_cast<char*>(&bytes),&n)) {
                    for (int request = 512*1024; request > bytes; request /= 2)
                        if (!setsockopt(fd,SOL_SOCKET,SO_RCVBUF,reinterpret_cast<const char*>(&request),sizeof(request))) break;
                }
                s.connected = true;
                s.sink.status(L"已连接 PS5 · H.264 / Opus");
                break;
            }
            case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
                // chiaki holds its session mutex inside this callback.
                // The worker will submit the code after the callback returns.
                s.pinRequest = e->login_pin_request.pin_incorrect ? 2 : 1;
                break;
            case CHIAKI_EVENT_QUIT:
                s.reason = e->quit.reason;
                s.connected = false;
                s.quit = true;
                break;
            default: return;
        }
        s.wake.notify_one();
    } catch (...) { static_cast<RemoteSession*>(user)->abortCallback(); }

    void resetQueue() {
        queued.clear();
        flushRequested = true;
        needKey = true;
    }

    static void onDisplay(void *user, bool blocked) noexcept try {
        auto &s = *static_cast<RemoteSession*>(user);
        {
            std::lock_guard<std::mutex> guard(s.mutex);
            if (s.restricted.exchange(blocked) == blocked) return;
            s.resetQueue();
        }
        s.wake.notify_one();
        s.sink.status(blocked ? L"主机暂停分享当前内容" : L"正在恢复远程游玩画面…");
    } catch (...) { static_cast<RemoteSession*>(user)->abortCallback(); }

    void checkRecovery(bool picture, bool damaged) {
        if (connected && !stopping && !restricted && !sink.stop &&
            recovery.request(int64_t(GetTickCount64()),picture,damaged || needKey))
            chiaki_session_request_idr(&api);
    }
    static void audioFormat(uint32_t channels, uint32_t rate, void *user) {
        auto &s = *static_cast<RemoteSession*>(user);
        s.channels = int(channels);
        s.rate = int(rate);
    }
    static void audio(int16_t *pcm, size_t frames, void *user) noexcept try {
        auto &s = *static_cast<RemoteSession*>(user);
        if (s.stopping || s.sink.stop || s.restricted) return;
        if (s.channels >= 1 && s.channels <= 2 && s.rate >= 8000 && s.rate <= 96000 && frames <= 16384)
            s.sink.audio(pcm,frames,s.channels,s.rate);
        s.checkRecovery(false,false);
    } catch (...) { static_cast<RemoteSession*>(user)->abortCallback(); }
    static bool video(uint8_t *p, size_t n, int32_t lost, bool recovered, void *user) noexcept try {
        auto &s = *static_cast<RemoteSession*>(user);
        if (s.stopping || s.sink.stop) return true;
        Picture frame;
        if (!s.parser.unpack(frame,p,n)) {
            s.checkRecovery(false,true);
            return false;
        }
        if (frame.bytes.empty() || s.restricted) return true;
        frame.skipped = lost;
        bool accepted = false;
        {
            std::lock_guard<std::mutex> guard(s.mutex);
            if (s.restricted) return true;
            if (s.queued.size() >= 4) s.resetQueue();
            if (frame.key) s.needKey = false;
            if (!s.needKey) {
                s.queued.emplace_back(std::move(frame));
                accepted = true;
            }
        }
        s.wake.notify_one();
        s.checkRecovery(true,recovered || !accepted);
        return accepted;
    } catch (...) {
        static_cast<RemoteSession*>(user)->abortCallback();
        return false;
    }

    const wchar_t *run(const std::wstring &login) {
        unsigned decodeErrors = 0, delayed = 0;
        bool announce = true;
        while (!quit && !sink.stop && !failed) {
            if (const int request = pinRequest.exchange(0)) {
                if (request == 2) return L"登录码不正确，请检查后重新连接";
                if (!digits(login,4)) return L"主机要求 4 位用户登录码，请填写后重新连接";
                uint8_t digits[4];
                for (int i = 0; i < 4; ++i) digits[i] = uint8_t(login[i]);
                auto rc = chiaki_session_set_login_pin(&api,digits,sizeof(digits));
                SecureZeroMemory(digits,sizeof(digits));
                if (rc != CHIAKI_ERR_SUCCESS) return L"无法提交用户登录码";
            }
            if (connected) pad.update(api);
            Picture frame;
            bool flush = false;
            {
                std::unique_lock<std::mutex> lock(mutex);
                wake.wait_for(lock,5ms,[&] { return !queued.empty() || flushRequested || pinRequest || quit || sink.stop || failed; });
                if (quit || sink.stop || failed) break;
                flush = flushRequested;
                flushRequested = false;
                if (!queued.empty()) {
                    frame = std::move(queued.front());
                    queued.pop_front();
                }
            }
            if (flush) {
                decoder.flush();
                delayed = 0;
                announce = true;
            }
            if (restricted || frame.bytes.empty()) continue;
            const auto before = decoder.delivered();
            if (decoder.push(frame,sink,restricted) &&
                (decoder.delivered() != before || ++delayed < 60)) {
                if (decoder.delivered() == before) continue;
                delayed = decodeErrors = 0;
                if (announce && !restricted) {
                    sink.status(L"PS5 局域网 · H.264 / Opus · F1 主界面 · F2 触控板按键");
                    announce = false;
                }
            } else {
                {
                    std::lock_guard<std::mutex> guard(mutex);
                    resetQueue();
                }
                if (++decodeErrors >= 6) return L"持续解码失败，请尝试 720p 或检查系统媒体组件";
                sink.status(L"H.264 解码遇到错误，等待完整关键帧…");
            }
        }
        return failed ? L"串流线程异常，已断开连接" : nullptr;
    }

    void stream(const Settings &cfg, const std::string &host, ChiakiLog &log) {
        if (!cfg.login.empty() && !digits(cfg.login,4)) {
            sink.status(L"用户登录码须为 4 位数字，无需登录码时留空");
            return;
        }
        const int width = cfg.width == 1280 ? 1280 : 1920;
        if (!decoder.open(width)) {
            sink.status(L"系统 H.264 解码器不可用，请检查 Windows 媒体功能");
            return;
        }
        ChiakiConnectInfo info{};
        info.ps5 = true;
        info.host = host.c_str();
        info.video_profile_auto_downgrade = true;
        info.enable_idr_on_fec_failure = false;
        info.audio_video_disabled = CHIAKI_NONE_DISABLED;
        info.packet_loss_max = 0.05;
        chiaki_connect_video_profile_preset(&info.video_profile,
            width == 1280 ? CHIAKI_VIDEO_RESOLUTION_PRESET_720p : CHIAKI_VIDEO_RESOLUTION_PRESET_1080p,
            CHIAKI_VIDEO_FPS_PRESET_60);
        info.video_profile.codec = CHIAKI_CODEC_H264;
        {
            std::lock_guard<std::mutex> guard(savedMutex);
            if (savedHost != cfg.host) {
                sink.status(L"请先配对此局域网地址的 PS5");
                return;
            }
            memcpy(info.regist_key,saved.key,sizeof(info.regist_key));
            memcpy(info.morning,saved.morning,sizeof(info.morning));
        }
        sink.status(L"正在连接局域网 PS5…");
        const auto initialized = chiaki_session_init(&api,&info,&log);
        SecureZeroMemory(&info,sizeof(info));
        if (initialized != CHIAKI_ERR_SUCCESS) {
            SecureZeroMemory(&api,sizeof(api));
            sink.status(L"无法初始化串流会话");
            return;
        }
        chiaki_opus_decoder_init(&opus,&log);
        chiaki_opus_decoder_set_cb(&opus,audioFormat,audio,this);
        ChiakiAudioSink pcm{};
        chiaki_opus_decoder_get_sink(&opus,&pcm);
        chiaki_session_set_audio_sink(&api,&pcm);
        ChiakiCtrlDisplaySink display{this,onDisplay};
        chiaki_session_ctrl_set_display_sink(&api,&display);
        chiaki_session_set_event_cb(&api,onEvent,this);
        chiaki_session_set_video_sample_cb(&api,video,this);
        const wchar_t *message = L"无法启动串流线程";
        if (!sink.stop && chiaki_session_start(&api) == CHIAKI_ERR_SUCCESS) {
            try { message = run(cfg.login); }
            catch (...) { message = L"视频处理异常，已断开连接"; }
            stopping = true;
            if (!quit) {
                if (connected) pad.release(api);
                chiaki_session_stop(&api);
            }
            chiaki_session_join(&api);
            if (!message) message = quitText(reason);
        }
        chiaki_session_fini(&api);
        chiaki_opus_decoder_fini(&opus);
        SecureZeroMemory(&api,sizeof(api));
        if (!sink.stop) sink.status(message);
    }
};
} // namespace

bool paired(const std::wstring &host) {
    std::lock_guard<std::mutex> guard(savedMutex);
    return !host.empty() && savedHost == host;
}
void forget() {
    std::lock_guard<std::mutex> guard(savedMutex);
    savedHost.clear();
    saved.erase();
}

void remote(const Settings &cfg, Sink &sink, bool pairOnly) {
    if (!lan::privateHost(cfg.host)) {
        sink.status(L"请输入 PS5 的局域网 IPv4 地址");
        return;
    }
    if (!pairOnly && !paired(cfg.host)) {
        sink.status(L"请先配对此局域网地址的 PS5");
        return;
    }
    if (sink.stop) return;
    static Core core;
    if (!core.ready) {
        sink.status(L"无法初始化 chiaki-ng 串流核心");
        return;
    }
    const std::string host(cfg.host.begin(),cfg.host.end());
    ChiakiLog log{};
    chiaki_log_init(&log,0,nullptr,nullptr);
    if (pairOnly) pairConsole(cfg,sink,host,log);
    else RemoteSession(sink).stream(cfg,host,log);
}
} // namespace ps
