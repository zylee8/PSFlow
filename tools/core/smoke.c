// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Offline core linkage and Opus smoke test. No console, credentials, sockets or AV devices.
#include <stdio.h>
#include <stdlib.h>
#include <chiaki/session.h>
#include <chiaki/regist.h>
#include <chiaki/opusdecoder.h>
#include <opus/opus.h>

struct AudioResult { int configured, decoded; };
static void on_settings(uint32_t channels, uint32_t rate, void *user) {
    ((struct AudioResult *)user)->configured = channels == 2 && rate == 48000;
}
static void on_frame(int16_t *pcm, size_t frames, void *user) {
    ((struct AudioResult *)user)->decoded = pcm != NULL && frames == 960;
}
int main(void) {
    ChiakiLog log;
    chiaki_log_init(&log, 0, NULL, NULL);
    ChiakiSession session;
    ChiakiConnectInfo connect_info = {0};
    ChiakiRegist regist;
    ChiakiRegistInfo regist_info = {0};
    // The Windows LAN overlay must reject missing hosts before any network calls.
    if(chiaki_session_init(&session, &connect_info, &log) != CHIAKI_ERR_INVALID_DATA) return 1;
    if(chiaki_regist_start(&regist, &log, &regist_info, NULL, NULL) != CHIAKI_ERR_INVALID_DATA) return 2;
    int err;
    OpusEncoder *enc = opus_encoder_create(48000, 2, OPUS_APPLICATION_AUDIO, &err);
    if(!enc || err != OPUS_OK) return 3;
    int16_t pcm[960*2] = {0};
    uint8_t buf[1500];
    const int bytes = opus_encode(enc, pcm, 960, buf, sizeof(buf));
    opus_encoder_destroy(enc);
    if(bytes < 1) return 4;
    struct AudioResult result = {0};
    ChiakiOpusDecoder decoder;
    ChiakiAudioSink sink;
    ChiakiAudioHeader header;
    chiaki_audio_header_set(&header, 2, 16, 48000, 960);
    chiaki_opus_decoder_init(&decoder, &log);
    chiaki_opus_decoder_set_cb(&decoder, on_settings, on_frame, &result);
    chiaki_opus_decoder_get_sink(&decoder, &sink);
    sink.header_cb(&header, sink.user);
    sink.frame_cb(buf, (size_t)bytes, sink.user);
    chiaki_opus_decoder_fini(&decoder);
    if(!result.configured || !result.decoded) return 5;
    puts("LAN guard and 20 ms stereo Opus round trip OK");
    return 0;
}
