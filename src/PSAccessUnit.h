// PSFlowMac 0.7.0 PSAccessUnit.h, adapted to portable C++17 for PSFlow Windows.
// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#ifdef _WIN32
#include <winsock2.h>
#else
#include <arpa/inet.h>
#endif

// Only offsets survive parsing, and only for this call. libchiaki is free
// to reuse the access unit as soon as the video callback returns.
enum { PSNALMax = 1024, PSAccessMax = 16 * 1024 * 1024 };
typedef struct { uint32_t offset, size; } PSNAL;
typedef struct {
    PSNAL items[PSNALMax];
    unsigned count;
} PSNALList;

// Find the terminating 1 instead of examining each possible prefix twice.
// The two look-behind bytes (three for a long prefix) stay inside the span.
static inline size_t PSStartCode(const uint8_t *p,size_t n,size_t from,size_t *prefix){
    if(from>n || n-from<3)return n;
    size_t i=from+2;
    while(i<n){
        const uint8_t *one=(const uint8_t *)memchr(p+i,1,n-i);
        if(!one)break;
        i=(size_t)(one-p);
        if(!p[i-1]&&!p[i-2]){
            *prefix=i>=from+3&&!p[i-3]?4:3;
            return i+1-*prefix;
        }
        i++;
    }
    return n;
}
static inline bool PSLengthNALs(PSNALList *out,const uint8_t *src,size_t n){
    size_t cursor=0;
    out->count=0;
    while(cursor<n){
        if(n-cursor<4 || out->count==PSNALMax)return false;
        uint32_t len;
        memcpy(&len,src+cursor,4);cursor+=4;len=ntohl(len);
        if(!len || len>n-cursor)return false;
        out->items[out->count++]=PSNAL{(uint32_t)cursor,len};
        cursor+=len;
    }
    return out->count>0;
}
static inline bool PSParseNALs(PSNALList *out,const uint8_t *src,size_t n){
    out->count=0;
    if(!src || !n || n>PSAccessMax)return false;
    // No need to scan an entire length-prefixed slice looking for a prefix.
    size_t prefix=0,start=PSStartCode(src,n<7?n:7,0,&prefix);
    if(!prefix || start>3)return PSLengthNALs(out,src,n);
    for(size_t i=0;i<start;i++)if(src[i])return PSLengthNALs(out,src,n);
    // Ambiguous 00 00 01 xx belongs to the Annex B stream. A small
    // compressed PS5 slice can coincidentally be exactly 256+xx bytes.
    while(start<n){
        size_t body=start+prefix,end=PSStartCode(src,n,body,&prefix);
        if(body<end){
            size_t stop=end;
            while(stop>body+1 && !src[stop-1])stop--;
            if(out->count==PSNALMax)return false;
            out->items[out->count++]=PSNAL{(uint32_t)body,(uint32_t)(stop-body)};
        }
        start=end;
    }
    return out->count>0;
}

// Split parameter sets and VCL slices in place. Validate the whole unit
// before updating decoder state so a malformed tail cannot poison a session.
typedef struct {
    PSNAL sets[3];
    size_t bytes;
    bool hevc;
} PSAccessUnit;
static inline bool PSClassifyNALs(PSAccessUnit *unit,PSNALList *list,const uint8_t *src,
                                  bool hevc,bool detect){
    if(detect){
        for(unsigned i=0;i<list->count;i++){
            PSNAL nal=list->items[i];
            const uint8_t *b=src+nal.offset;
            if(nal.size<3)continue;
            if(b[0]==0x40 && b[1]==1)hevc=true;
            else if(b[0]==0x67 || b[0]==0x27)hevc=false;
        }
    }
    *unit=PSAccessUnit{}; unit->hevc=hevc;
    unsigned written=0;
    for(unsigned i=0;i<list->count;i++){
        PSNAL nal=list->items[i];
        uint8_t header=src[nal.offset];
        if((header&0x80) || (hevc && nal.size<2))return false;
        int type=hevc?(header>>1)&63:header&31;
        int slot=type-(hevc?32:7);
        if(slot>=0 && slot<(hevc?3:2)){
            if(nal.size>65535)return false;
            unit->sets[slot]=nal;
        }else if(hevc?type<=31:(type>0 && type<=5)){
            list->items[written++]=nal;
            unit->bytes+=4+nal.size;
        }
    }
    list->count=written;
    return true;
}
static inline void PSPackSlices(uint8_t *dst,const uint8_t *src,const PSNALList *slices){
    for(unsigned i=0;i<slices->count;i++){
        PSNAL nal=slices->items[i];
        uint32_t len=htonl(nal.size);
        memcpy(dst,&len,4);
        memcpy(dst+4,src+nal.offset,nal.size);
        dst+=4+nal.size;
    }
}
