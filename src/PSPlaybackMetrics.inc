// Optional, time-bounded diagnostics for the ordinary, interactive player.
// Only numeric counters. No game content, account, device or network details.
- (void)recordPlayback:(PSReport *)s{
    if(!self.measureSeconds || _state!=Live || (!_client&&!_usingCard) || !_displayReady)return;
    double now=CACurrentMediaTime();
    if(!_metricStart)_metricStart=now;
    if(now-_metricStart>self.measureSeconds){
        self.measureSeconds=0;
        if(self.measureLog){fclose(self.measureLog);self.measureLog=NULL;}
        return;
    }
    FILE *stream=self.measureLog?:stdout;
    BOOL card=_usingCard;
    PSCardStats c=card?_card.stats:(PSCardStats){0};
    PSDecoder *v=card?nil:_client.video;
    PSGapStats input=card?c.gaps:v.inputGaps,decode=card?(PSGapStats){0}:v.decodeGaps,shown=s.displayGaps;
    PSAudio *sound=_client?_client.audio:_cardSound.audio;
    PSAudioStats a=sound?sound.stats:(PSAudioStats){0};
    PSPlaybackDetail m=s.detail;
    fprintf(stream,"PSFlow metrics stamp=%.3f bytes=%lu reserve=%.3f t=%.3f rx=%lu lost=%lu rec=%lu idr=%lu err=%lu sock=%d "
        "in=%.2f out=%.2f submit=%lu actual=%lu synth=%lu double=%lu originals=%lu "
        "age=%.2f maxage=%.2f wait=%.2f lead=%.2f pending=%lu skipped=%lu late=%lu cost=%.2f "
        "rxmax=%.2f rx50=%llu rx100=%llu rx250=%llu dec250=%llu "
        "showmax=%.2f show50=%llu show100=%llu show250=%llu "
        "visual=%d fresh=%lu uniqueSynth=%lu repeated=%lu unknown=%lu change100=%llu change250=%llu "
        "newInputs=%lu omitted=%lu compared=%lu folding=%lu compareMS=%.3f "
        "height=%d low=%lu hw=%d visible=%d audio=%llu silence=%llu aq=%llu ab=%d "
        "target=%d cap=%d scheduled=%d submitAge=%.2f avoided=%lu presentedFPS=%d "
        "cutBudget=%lu cutDisplay=%lu cutBusy=%lu bypass=%lu rushed=%lu resets=%lu "
        "gpuSamples=%lu gpuMS=%.3f firstChanges=%lu firstMS=%.3f submitToShowMS=%.3f "
        "card=%d native=%llu deliveryN=%llu deliveryMS=%.3f linked=%d shownGenerated=%lu outputHeight=%d fx=%d sourceHeight=%u\n",
        NSDate.date.timeIntervalSince1970,(unsigned long)(card?0:_client.inputBytes),s.reserveMS,now-_metricStart,
        (unsigned long)(card?c.count:v.decoded),(unsigned long)(card?c.discarded:_client.missingFrames),
        (unsigned long)(card?0:_client.recoveredFrames),(unsigned long)(card?0:_client.requestedKeyframes),
        (unsigned long)(card?c.invalid:v.failures),card?0:_client.receiveBufferBytes,
        s.sampleFPS,s.outputFPS,(unsigned long)s.submitted,(unsigned long)s.shown,(unsigned long)s.generated,
        (unsigned long)s.doubles,(unsigned long)s.originalsShown,s.localMS,s.maxLocalMS,s.maxWaitMS,s.maxLeadMS,
        (unsigned long)s.maxQueued,(unsigned long)s.missed,(unsigned long)s.expired,s.midMS,
        input.maxUS/1000.,input.n50,input.n100,input.n250,decode.n250,
        shown.maxUS/1000.,shown.n50,shown.n100,shown.n250,
        s.hasVisualRate?s.visualFPS:-1,(unsigned long)s.freshOriginals,(unsigned long)s.freshGenerated,
        (unsigned long)s.repeated,(unsigned long)s.unmeasured,s.changeGaps.n100,s.changeGaps.n250,
        (unsigned long)s.newInputs,(unsigned long)s.omitted,(unsigned long)s.compared,(unsigned long)s.folding,s.compareMS,
        s.inputHeight,(unsigned long)v.below1080,v.hardware,
        !!(_win.occlusionState&NSWindowOcclusionStateVisible),a.played,a.silence,a.queued,(int)_comparing,
        s.targetFPS,s.displayFPS,s.peakScheduled,s.maxSubmitAgeMS,s.avoided,s.presentedFPS,
        m.deadlineCuts,m.displayCuts,m.busyCuts,m.bypasses,m.rushed,m.resets,
        m.gpuSamples,m.gpuMS,m.firstChanges,m.firstChangeMS,m.submitToShowMS,
        card,c.zeroCopy,c.stamps,c.deliveryMS,_client!=nil,(unsigned long)s.generatedShown,s.outputHeight,s.metalFX,
        card?c.sourceHeight:(unsigned)s.inputHeight);
    fflush(stream);
}
