#pragma once
#import "PSPlayer.h"

// Main-thread numeric samples only. Do not retain frames, strings from the
// decoder, wall-clock times or console identifiers. Reports are about 1 Hz.
enum { PSRecentCapacity=64 };
typedef struct {
    double end;
    BOOL visible;
    int target,cap,height;
    uint64_t receiveGaps,displayGaps;
    NSUInteger shown,changed,generated,unknown,originals,missed;
    double originalMS;
    PSPlaybackDetail detail;
} PSReading;
typedef struct {
    PSReading entries[PSRecentCapacity];
    unsigned next,used;
} PSRecentPlayback;
typedef struct {
    double seconds,firstMS,originalMS,submitMS,gpuMS;
    NSUInteger firstN,originalN,gpuN,shown,changed,generated,unknown,missed;
    NSUInteger cutBudget,cutDisplay,cutBusy,bypass;
    uint64_t receiveGaps,displayGaps;
    int target,cap,height;
} PSRecentTotals;

static inline void PSRecordReading(PSRecentPlayback *h,PSReading r){
    if(!isfinite(r.end)||r.end<=0)return;
    if(h->used){
        PSReading prev=h->entries[(h->next+PSRecentCapacity-1)%PSRecentCapacity];
        if(r.end<=prev.end || r.end-prev.end>=60 || r.target!=prev.target || r.cap!=prev.cap ||
           r.height!=prev.height || r.receiveGaps<prev.receiveGaps || r.displayGaps<prev.displayGaps)
            h->used=h->next=0;
    }
    h->entries[h->next]=r;
    h->next=(h->next+1)%PSRecentCapacity;
    if(h->used<PSRecentCapacity)h->used++;
}
static inline PSRecentTotals PSRecentSummary(const PSRecentPlayback *h,double now){
    PSRecentTotals t={0};
    for(unsigned i=1;i<h->used;i++){
        unsigned k=(h->next+PSRecentCapacity-i)%PSRecentCapacity;
        const PSReading *r=&h->entries[k],*prev=&h->entries[(k+PSRecentCapacity-1)%PSRecentCapacity];
        if(prev->end<now-60.)break;
        // Keep zero-output periods while visible. Do not bridge a hidden
        // window or add a partial first interval with unknown counters.
        if(!prev->visible||!r->visible||r->end>now)continue;
        t.target=r->target;t.cap=r->cap;t.height=r->height;
        t.seconds+=r->end-prev->end;
        t.receiveGaps+=r->receiveGaps-prev->receiveGaps;
        t.displayGaps+=r->displayGaps-prev->displayGaps;
        t.shown+=r->shown;t.changed+=r->changed;t.generated+=r->generated;
        t.missed+=r->missed;t.unknown+=r->unknown;
        PSPlaybackDetail m=r->detail;
        t.firstMS+=m.firstChangeMS*m.firstChanges;t.firstN+=m.firstChanges;
        t.originalMS+=r->originalMS*r->originals;t.originalN+=r->originals;
        t.submitMS+=m.submitToShowMS*r->originals;
        t.gpuMS+=m.gpuMS*m.gpuSamples;t.gpuN+=m.gpuSamples;
        t.cutBudget+=m.deadlineCuts;t.cutDisplay+=m.displayCuts;
        t.cutBusy+=m.busyCuts;t.bypass+=m.bypasses;
    }
    if(t.originalN){t.originalMS/=t.originalN;t.submitMS/=t.originalN;}
    if(t.firstN)t.firstMS/=t.firstN;
    if(t.gpuN)t.gpuMS/=t.gpuN;
    return t;
}
static inline NSString *PSMillis(double value,NSUInteger n){
    return n?[NSString stringWithFormat:@"%.1f ms",value]:@"—";
}
static inline NSArray<NSString *> *PSRecentSourceLines(PSRecentTotals t,BOOL live,BOOL card){
    if(t.seconds<=0)return @[@"请保持播放窗口可见，等待两次统计更新"];
    NSMutableArray<NSString *> *lines=[NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"%@  ·  目标 %d  ·  可见 %.1f 秒",
                      card?@"采集卡直连":(live?@"PS5 串流":@"离线演示"),t.target,t.seconds]];
    if(t.cap<t.target)[lines addObject:[NSString stringWithFormat:@"当前屏幕限制到 %d fps",t.cap]];
    [lines addObject:[NSString stringWithFormat:@"平均 %.1f FPS  ·  其中补帧 %.1f 张/秒",
                     t.shown/t.seconds,t.generated/t.seconds]];
    [lines addObject:[NSString stringWithFormat:@"原帧上屏 %@",PSMillis(t.originalMS,t.originalN)]];
    [lines addObject:[NSString stringWithFormat:@"补帧 GPU %@  ·  原帧准备提交到显示 %@",
                      PSMillis(t.gpuMS,t.gpuN),PSMillis(t.submitMS,t.originalN)]];
    if(live)[lines addObject:[NSString stringWithFormat:@"间隔 ≥100 ms  ·  收帧 %llu 次  ·  上屏 %llu 次",
                              t.receiveGaps,t.displayGaps]];
    [lines addObject:[NSString stringWithFormat:@"少补的张数  ·  时间不足 %lu  ·  显示积压 %lu  ·  GPU 忙 %lu",
                      t.cutBudget,t.cutDisplay,t.cutBusy]];
    [lines addObject:[NSString stringWithFormat:@"放弃等待补帧 %lu 组  ·  跳过原帧 %lu 张",t.bypass,t.missed]];
    [lines addObject:card?@"从采集回调到上屏计时，不含采集卡内部、HDMI 和手柄延迟。":
        (live?@"原帧耗时从收到完整视频帧起算，不含网络和手柄。":@"本机演示不经过网络或视频解码。")];
    return lines;
}
static inline NSArray<NSString *> *PSRecentLines(PSRecentTotals t,BOOL live){
    return PSRecentSourceLines(t,live,NO);
}
