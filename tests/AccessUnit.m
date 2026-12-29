#include "PSAccessUnit.h"
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL access unit line %d: %s\n",__LINE__,#x);exit(1);} }while(0)

static void pictures(void){
    // AUD, SPS, PPS, two slices, mixed 3/4 byte start codes and tail padding.
    const uint8_t avc[]={0,0,0,1,9,16, 0,0,1,0x67,1,2, 0,0,0,1,0x68,3,
                         0,0,1,0x65,1,2,3, 0,0,0,1,0x41,0,0,3,1, 0,0};
    const uint8_t expected[]={0,0,0,4,0x65,1,2,3, 0,0,0,5,0x41,0,0,3,1};
    PSNALList list;PSAccessUnit unit;
    CHECK(PSParseNALs(&list,avc,sizeof(avc)) && list.count==5);
    CHECK(PSClassifyNALs(&unit,&list,avc,true,true) && !unit.hevc);
    CHECK(unit.sets[0].size==3 && unit.sets[1].size==2 && list.count==2);
    CHECK(unit.bytes==sizeof(expected));
    uint8_t packed[sizeof(expected)];
    PSPackSlices(packed,avc,&list);
    CHECK(!memcmp(packed,expected,unit.bytes));
    CHECK(PSParseNALs(&list,packed,sizeof(packed)) && list.count==2);
    CHECK(PSClassifyNALs(&unit,&list,packed,false,false) && unit.bytes==sizeof(expected));
    const uint8_t h265[]={0,0,0,1,64,1,9, 0,0,1,66,1,1, 0,0,1,68,1,8,
                          0,0,1,78,1,3, 0,0,0,1,38,1,2, 0,0,1,2,1,2};
    CHECK(PSParseNALs(&list,h265,sizeof(h265)) && list.count==6);
    CHECK(PSClassifyNALs(&unit,&list,h265,false,true) && unit.hevc);
    CHECK(unit.sets[2].size==3 && list.count==2 && unit.bytes==14);
    CHECK(PSParseNALs(&list,h265,19) && list.count==3);
    CHECK(PSClassifyNALs(&unit,&list,h265,true,false) && !list.count && !unit.bytes);
    // 00 00 01 02 could also encode a 258-byte length. PS5 is Annex B.
    uint8_t three[262]={0,0,1,2,1,128};
    three[261]=128;
    CHECK(PSParseNALs(&list,three,sizeof(three)) && list.count==1 && list.items[0].offset==3);
    CHECK(PSClassifyNALs(&unit,&list,three,true,false) && unit.bytes==263);
}
static void malformed(void){
    PSNALList list;PSAccessUnit unit;
    const uint8_t incomplete[]={0,0,0,2,0x41,3, 0,0,0,3,2};
    const uint8_t forbidden[]={0,0,0,1,0x67,1,1,0,0,1,0x80};
    const uint8_t truncated[]={0,0,1,2};
    CHECK(!PSParseNALs(&list,NULL,0));
    CHECK(!PSParseNALs(&list,incomplete,PSAccessMax+1));
    CHECK(!PSParseNALs(&list,incomplete,sizeof(incomplete)));
    CHECK(!PSParseNALs(&list,truncated,3));
    CHECK(PSParseNALs(&list,truncated,sizeof(truncated)));
    CHECK(!PSClassifyNALs(&unit,&list,truncated,true,false));
    CHECK(PSParseNALs(&list,forbidden,sizeof(forbidden)));
    CHECK(!PSClassifyNALs(&unit,&list,forbidden,false,false));
    uint8_t many[4*(PSNALMax+1)];
    for(unsigned i=0;i<sizeof(many);i+=4)memcpy(many+i,truncated,4);
    CHECK(PSParseNALs(&list,many,sizeof(many)-4) && list.count==PSNALMax);
    CHECK(!PSParseNALs(&list,many,sizeof(many)));
}
// Deterministic scanner stress, including unaligned and truncated prefixes.
static void prefixes(void){
    uint32_t seed=1234;
    uint8_t bytes[600],result[sizeof(bytes)+PSNALMax];
    PSNALList list;PSAccessUnit unit;
    for(int i=0;i<20000;i++){
        size_t n=4+(seed%(sizeof(bytes)-4));
        for(size_t j=0;j<n;j++){
            seed=1664525u*seed+1013904223u;
            bytes[j]=(seed>>28)<5?0:(seed>>28)<7?1:seed>>24;
        }
        if(i&1)memcpy(bytes,"\0\0\1",3);
        if(!PSParseNALs(&list,bytes,n))continue;
        for(unsigned j=0;j<list.count;j++){
            CHECK(list.items[j].size && list.items[j].offset+list.items[j].size<=n);
        }
        if(!PSClassifyNALs(&unit,&list,bytes,i&2,false))continue;
        CHECK(unit.bytes<=sizeof(result));PSPackSlices(result,bytes,&list);
        if(unit.bytes){
            unsigned count=list.count;
            CHECK(PSLengthNALs(&list,result,unit.bytes) && list.count==count);
        }
    }
}
// Heap instrumentation alone cannot check the stack arrays above. Position
// the first or last byte of each probe directly against a protected page.
static void boundaries(void){
    size_t page=(size_t)getpagesize();
    uint8_t *map=mmap(NULL,page*5,PROT_NONE,MAP_ANON|MAP_PRIVATE,-1,0);
    CHECK(map!=MAP_FAILED);
    uint8_t *source=map+page,*dest=map+3*page;
    CHECK(!mprotect(source,page,PROT_READ|PROT_WRITE));
    CHECK(!mprotect(dest,page,PROT_READ|PROT_WRITE));
    PSNALList list;PSAccessUnit unit;
    for(unsigned end=0;end<2;end++)for(size_t n=1;n<=512;n++){
        uint8_t *p=end?source+page-n:source;
        memset(p,0,n);
        if(n>=3)p[2]=1;
        if(n>=4)p[3]=2;
        if(n>=5)p[4]=1;
        if(n>=6)p[n-1]=n%3;
        if(!PSParseNALs(&list,p,n) || !PSClassifyNALs(&unit,&list,p,true,false))continue;
        CHECK(unit.bytes<=page);
        if(!unit.bytes)continue;
        uint8_t *out=end?dest+page-unit.bytes:dest;
        PSPackSlices(out,p,&list);
        CHECK(PSLengthNALs(&list,out,unit.bytes));
    }
    CHECK(!munmap(map,5*page));
}
int main(void){
    pictures();malformed();prefixes();boundaries();
    puts("PASS mixed NAL prefixes, AVC/HEVC, header-only, multi-slice, truncation and 20k parser probes");
    return 0;
}
