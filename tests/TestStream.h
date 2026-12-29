#pragma once
static NSArray *split(NSData *data,BOOL hevc) {
    const uint8_t *p=data.bytes;
    NSMutableArray *frames=[NSMutableArray array];
    NSUInteger start=0;
    for (NSUInteger i=0;i+5<data.length;i++) {
        if(p[i] || p[i+1] || p[i+2]!=1)continue;
        uint8_t type=hevc?(p[i+3]>>1)&63:p[i+3]&31;
        if(type==(hevc?35:9)){
            NSUInteger at=i&&p[i-1]==0?i-1:i;
            if(at>start)[frames addObject:[data subdataWithRange:NSMakeRange(start,at-start)]];
            start=at;
        }
    }
    [frames addObject:[data subdataWithRange:NSMakeRange(start,data.length-start)]];
    return frames;
}

