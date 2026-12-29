// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
#include "../src/ps5_packets.h"
#include "ps5_fixture.h"
#include <cstdio>
#include <cstdlib>
#define CHECK(condition) do { if (!(condition)) { std::fprintf(stderr,"FAIL at line %d\n", __LINE__); std::exit(1); } } while (0)
int main() {
    using namespace ps::lan;
    for (auto ip : {L"10.0.0.1",L"172.16.8.9",L"172.31.1.1",L"192.168.1.8",L"169.254.1.2"})
        CHECK(privateHost(ip));
    for (auto ip : {L"172.15.3.2",L"172.32.1.1",L"127.0.0.1",L"0.0.0.0",L"192.168.01.1",L"10.256.3.4",
                    L"10.0.1",L"10.-1.4.2",L"example.org",L"192.168.4.1:80",L"１０.0.0.1",L"10.0.0.1."})
        CHECK(!privateHost(ip));
    CHECK(!privateHost(std::wstring(L"10.0.0.1\0abc",12)));
    CHECK(digits(L"00000001",8) && !digits(L"１２３４",4) && !digits(L"12345",4));
    // Synthetic integers and byte patterns, no user inputs or network calls.
    uint8_t out[8]{};
    CHECK(accountBytes(L"1",out) && out[0] == 1 && out[1] == 0 && out[7] == 0);
    CHECK(accountBytes(L"18446744073709551615",out) && out[0] == 255 && out[7] == 255);
    for (auto id : {L"0",L"18446744073709551616",L"AAAAAAAAAAA=",L"AQIDBAUGBwj=",L"!QIDBAUGBwg=",L"invalid"})
        CHECK(!accountBytes(id,out));
    for (auto id : {L"AQIDBAUGBwg",L"AQIDBAUGBwg="}) {
        CHECK(accountBytes(id,out));
        for (int i = 0; i < 8; ++i) CHECK(out[i] == i+1);
    }
    H264 parser;
    Picture frame;
    const uint8_t sets[] = {0,0,1,0x67,1,2,0,0,0,1,0x68,3};
    const uint8_t idr[] = {0,0,1,0x65,4,5,0,0,1,0x65,6,7};
    const uint8_t pred[] = {0,0,0,2,0x41,2};
    const uint8_t bad[] = {0,0,0,1,0x67,6,7,0,0,1,0x80};
    const std::vector<uint8_t> annexB = {0,0,0,1,0x67,1,2,0,0,0,1,0x68,3,0,0,0,1,0x65,4,5,0,0,0,1,0x65,6,7};
    CHECK(!parser.unpack(frame,idr,sizeof(idr)));
    CHECK(parser.unpack(frame,sets,sizeof(sets)) && frame.bytes.empty());
    CHECK(parser.unpack(frame,idr,sizeof(idr)) && frame.key && frame.bytes == annexB);
    CHECK(parser.unpack(frame,pred,sizeof(pred)) && !frame.key && frame.bytes.size()==6 && frame.bytes[3]==1);
    CHECK(!parser.unpack(frame,bad,sizeof(bad)));
    CHECK(!parser.unpack(frame,pred,sizeof(pred)-1));
    CHECK(!parser.unpack(frame,idr,PSAccessMax+1));
    CHECK(parser.unpack(frame,idr,sizeof(idr)) && frame.bytes == annexB);
    H264 generated;
    size_t input = 0, output = 0;
    int pictures = 0;
    for (unsigned size : packetSizes) {
        CHECK(size <= sizeof(streamBytes)-input);
        CHECK(generated.unpack(frame,streamBytes+input,size));
        input += size;
        if (frame.bytes.empty()) continue;
        CHECK(frame.key == (pictures == 0));
        CHECK(frame.bytes.size() <= sizeof(streamBytes)-output);
        CHECK(memcmp(frame.bytes.data(),streamBytes+output,frame.bytes.size()) == 0);
        output += frame.bytes.size();
        ++pictures;
    }
    CHECK(input == sizeof(streamBytes) && output == input && pictures == 12);
    Recovery recovery;
    CHECK(!recovery.request(0,true,false));
    CHECK(!recovery.request(124,false,false));
    CHECK(recovery.request(125,false,false));
    CHECK(!recovery.request(774,true,true));
    CHECK(recovery.request(775,true,true));
    CHECK(!recovery.request(1425,true,false));
    std::puts("PASS LAN IPv4, synthetic account IDs, PINs, H.264 access units, 12-frame fixture and IDR cooldown");
}
