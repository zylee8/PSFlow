// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Local-only checks adapted from PSFlowMac PSConsole.m, plus H.264 framing.
#pragma once
#include "PSAccessUnit.h"
#include <array>
#include <string>
#include <vector>

namespace ps::lan {

inline bool digits(const std::wstring &text, size_t count) {
    return count && text.size() == count && text.find_first_not_of(L"0123456789") == std::wstring::npos;
}

// Only canonical dotted decimal IPv4 literals are passed to libchiaki.
// In particular, hostnames, octal, trailing junk and embedded NULs cannot redirect pairing.
inline bool privateHost(const std::wstring &host) {
    if(host.size() < 7 || host.size() > 15) return false;
    unsigned ip[4]{};
    size_t i = 0;
    for (int part = 0; part < 4; ++part) {
        const size_t first = i;
        while (i < host.size() && host[i] >= L'0' && host[i] <= L'9') {
            ip[part] = 10 * ip[part] + host[i++] - L'0';
            if (ip[part] > 255) return false;
        }
        if (i == first || (i-first > 1 && host[first] == L'0')) return false;
        if (part < 3 && (i == host.size() || host[i++] != L'.')) return false;
    }
    return i == host.size() && (ip[0] == 10 ||
        (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
        (ip[0] == 192 && ip[1] == 168) || (ip[0] == 169 && ip[1] == 254));
}

inline bool accountBytes(const std::wstring &s, uint8_t (&out)[8]) {
    if (s.empty() || s.size() > 20) return false;
    if (digits(s, s.size())) {
        uint64_t value = 0;
        for (wchar_t c : s) {
            unsigned d = c - L'0';
            if (value > (UINT64_MAX - d) / 10) return false;
            value = value * 10 + d;
        }
        if (!value) return false;
        for (size_t i = 0; i < 8; ++i) out[i] = uint8_t(value >> (8*i));
        return true;
    }
    if (s.size() != 11 && !(s.size() == 12 && s.back() == L'=')) return false;
    // Exactly 8 bytes in canonical standard Base64, optionally omitting the '='.
    uint32_t residual = 0;
    unsigned bits = 0, used = 0, nonzero = 0;
    for (size_t i = 0; i < 11; ++i) {
        wchar_t c = s[i];
        int d = c >= L'A' && c <= L'Z' ? int(c - L'A') :
                c >= L'a' && c <= L'z' ? int(c - L'a' + 26) :
                c >= L'0' && c <= L'9' ? int(c - L'0' + 52) :
                c == L'+' ? 62 : c == L'/' ? 63 : -1;
        if (d < 0) return false;
        residual = (residual << 6) | unsigned(d);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out[used++] = uint8_t(residual >> bits);
            nonzero |= out[used-1];
            residual &= (1u << bits) - 1;
        }
    }
    return used == 8 && residual == 0 && nonzero;
}

struct Picture {
    std::vector<uint8_t> bytes;
    bool key = false;
    int skipped = 0;
};

// Chiaki sends the profile header separately and owns each buffer only for
// the callback. Store complete SPS/PPS and give the MFT an owned Annex B AU.
class H264 {
    std::array<std::vector<uint8_t>, 2> config;
    bool changed = true;
    static void append(std::vector<uint8_t> &out, const uint8_t *p, size_t size) {
        out.insert(out.end(), {0,0,0,1});
        out.insert(out.end(), p, p+size);
    }
public:
    bool unpack(Picture &frame, const uint8_t *p, size_t size) {
        PSNALList list;
        PSAccessUnit au;
        frame = {};
        if (!PSParseNALs(&list,p,size) || !PSClassifyNALs(&au,&list,p,false,true) || au.hevc) return false;
        for (size_t i = 0; i < config.size(); ++i) {
            const auto set = au.sets[i];
            if (set.size) {
                config[i].assign(p+set.offset,p+set.offset+set.size);
                changed = true;
            }
        }
        if (!list.count) return true;
        if (config[0].empty() || config[1].empty()) return false;
        for (unsigned i = 0; i < list.count; ++i) {
            if ((p[list.items[i].offset]&31) == 5) frame.key = true;
        }
        const bool header = frame.key || changed;
        frame.bytes.reserve(au.bytes + (header ? 8 + config[0].size() + config[1].size() : 0));
        if (header) for (const auto &set : config) append(frame.bytes,set.data(),set.size());
        changed = false;
        for (unsigned i = 0; i < list.count; ++i) {
            const auto slice = list.items[i];
            append(frame.bytes,p+slice.offset,slice.size);
        }
        return true;
    }
};

// Same missing-picture and keyframe request intervals as PSFlowMac PSReceive.h.
// Called only by the serial A/V receive thread.
struct Recovery {
    int64_t lastPictureMs = -1, lastRequestMs = -1;
    bool request(int64_t now, bool picture, bool error) {
        if (lastPictureMs < 0 || picture) lastPictureMs = now;
        if (lastRequestMs >= 0 && now-lastRequestMs < 650) return false;
        if (!error && now-lastPictureMs < 125) return false;
        lastRequestMs = now;
        return true;
    }
};
}
