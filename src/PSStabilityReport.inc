// Sample the ordinary signed player once per reporting interval. The CLI
// emits only operational counters. Each gap meter observes every callback.
- (void)sampleStability:(PSReport *)s elapsed:(double)t{
    PSDecoder *video=_client.video;
    PSAudioStats a=_client.audio.stats;
    PSGapStats input=video.inputGaps,decode=video.decodeGaps,render=s.submitGaps,sound=a.arrival;
    _checkSent+=s.submitted;_checkShown+=s.shown;_checkSkipped+=s.missed;
    if(s.warning.length)_checkWarnings++;
    mach_task_basic_info_data_t taskInfo={0};
    mach_msg_type_number_t size=MACH_TASK_BASIC_INFO_COUNT;
    kern_return_t status=task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&taskInfo,&size);
    double memory=status==KERN_SUCCESS?taskInfo.resident_size/1048576.:0;
    struct rusage usage={0};getrusage(RUSAGE_SELF,&usage);
    double cpu=usage.ru_utime.tv_sec+usage.ru_stime.tv_sec+(usage.ru_utime.tv_usec+usage.ru_stime.tv_usec)*1e-6;
    printf("PSFlow sample t=%.3f decoded=%lu missing=%lu recovered=%lu errors=%lu bytes=%lu "
           "low=%lu height=%d output=%d hw=%d hevc=%d fx=%d interp=%d "
           "submitted=%lu skipped=%lu presented=%lu callbacks=%lu delay=%.2f visible=%d warn=%lu restricted=%d "
           "pcm=%llu rate=%u played=%llu underflows=%llu silence=%llu longsilence=%llu discarded=%llu overflow=%llu "
           "queued=%llu resampled=%llu refplay=%llu refpad=%llu refinvalid=%d "
           "outcalls=%llu outstamps=%llu outbreaks=%llu muted=%d rss=%.2f cpu=%.3f",
           t,(unsigned long)_checkVideo,(unsigned long)_client.missingFrames,
           (unsigned long)_client.recoveredFrames,(unsigned long)_checkErrors,(unsigned long)_client.inputBytes,
           (unsigned long)video.below1080,s.inputHeight,s.outputHeight,video.hardware,video.hevc,
           s.submitted>0&&s.metalFX,s.interpolating,(unsigned long)_checkSent,(unsigned long)_checkSkipped,
           (unsigned long)_checkShown,(unsigned long)s.originalsShown,s.localMS,
           !!(_win.occlusionState&NSWindowOcclusionStateVisible),(unsigned long)_checkWarnings,_restricted,
           (unsigned long long)_checkAudio,a.rate,(unsigned long long)a.played,(unsigned long long)a.underruns,
           (unsigned long long)a.silence,(unsigned long long)a.longestSilence,(unsigned long long)a.discarded,
           (unsigned long long)a.overruns,(unsigned long long)a.queued,(unsigned long long)a.resampled,
           (unsigned long long)a.referencePlayed,(unsigned long long)a.referencePadded,a.referenceInvalid,
           (unsigned long long)a.outputCallbacks,(unsigned long long)a.outputStamps,(unsigned long long)a.outputBreaks,
           _client.audio.volume==0,memory,cpu);
    const char *names[]={"in","dec","gpu","audio"};
    PSGapStats meters[]={input,decode,render,sound};
    for(unsigned i=0;i<4;++i){
        PSGapStats m=meters[i];const char *n=names[i];
        printf(" %s_max=%.3f %s_age=%.3f %s50=%llu %s100=%llu %s250=%llu %s500=%llu %s1000=%llu",
               n,m.maxUS/1e3,n,m.ageUS/1e3,n,(unsigned long long)m.n50,n,(unsigned long long)m.n100,
               n,(unsigned long long)m.n250,n,(unsigned long long)m.n500,n,(unsigned long long)m.n1000);
    }
    printf("\n");
    _badge.stringValue=[NSString stringWithFormat:@"稳定性测试  %02d:%02d",(int)t/60,(int)t%60];
    if(t>=self.checkSeconds){
        BOOL active=_client.connected&&_displayReady&&_checkVideo&&_checkSent&&a.played&&
                    !_restricted&&input.ageUS<1000000&&decode.ageUS<1000000&&render.ageUS<1000000&&sound.ageUS<1000000;
        [self completeLiveCheck:active?@"completed":@"incomplete"];
    }
}
