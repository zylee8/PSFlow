// Explicit, opt-in verification mode for the local, signed application. The
// separate test runner supplies one record via an inherited pipe, never argv,
// a URL, the clipboard or an on-disk file. Normal launches do not read stdin.
- (void)completeLiveCheck:(NSString *)outcome{
    if(!_liveCheck || _checkDone)return;
    _checkDone=YES;
    printf("PSFlow check: %s saved=%d video=%lu audio_frames=%llu decoder_errors=%lu\n",
           outcome.UTF8String,_deviceInfo.keyID.length>0,(unsigned long)_checkVideo,
           (unsigned long long)_checkAudio,(unsigned long)_checkErrors);
    fflush(stdout);
    // NSTerminateLater can enter a nested AppKit run loop. Never initiate
    // that wait within a main-queue callback which is itself needed by the
    // session completion. Drain the client first, then quit from a run-loop timer.
    [self performSelector:@selector(exitLiveCheck:) withObject:nil afterDelay:0];
}
- (void)exitLiveCheck:(id)sender{
    if(!_liveCheck||!_checkDone||_terminating)return;
    if(_client||_pending){
        if(_state!=Stopping)[self cancel];
        [self performSelector:@selector(exitLiveCheck:) withObject:nil afterDelay:.1];
        return;
    }
    [NSApp terminate:nil];
}
- (void)startLiveCheck{
    setbuf(stdout,NULL);
    _win.title=@"PSFlow · 局域网验证";
    _win.ignoresMouseEvents=(_liveCheck!=PSCheckStability);
    if(_liveCheck==PSCheckStability){
        _win.title=@"PSFlow · 1080p 稳定性测试";
        [_win standardWindowButton:NSWindowMiniaturizeButton].enabled=NO;
    }
    [_win orderBack:nil];
    _config.volume=0;_level.doubleValue=0;
    _config.reconnect=NO;
    _config.width=1920;_config.hevc=YES;_config.bitrate=0;
    _config.output=(_liveCheck>=3?0:2560);
    [self refreshChoices];
    if(_liveCheck>=2){
        if(!_deviceInfo||!_deviceInfo.keyID.length){[self completeLiveCheck:@"no_saved_console"];return;}
        puts("PSFlow check: fresh launch, using the standard saved-console path");
        [self connect:nil];
    }else{
        if(_deviceInfo){[self completeLiveCheck:@"already_registered"];return;}
        struct stat info={0};
        struct pollfd f={.fd=STDIN_FILENO,.events=POLLIN};
        uint8_t input[16]={0};
        if(fstat(STDIN_FILENO,&info)!=0||!S_ISFIFO(info.st_mode)||
           poll(&f,1,1200)<=0||!(f.revents&POLLIN)||read(STDIN_FILENO,input,sizeof(input))!=sizeof(input)){
            memset_s(input,sizeof(input),0,sizeof(input));
            [self completeLiveCheck:@"missing_private_pipe"];return;
        }
        NSData *account=[NSData dataWithBytes:input length:8];
        NSString *pin=[[NSString alloc]initWithBytes:input+8 length:8 encoding:NSASCIIStringEncoding];
        memset_s(input,sizeof(input),0,sizeof(input));
        if(!PSPINValid(pin,8)||!PSAccountBytes([account base64EncodedStringWithOptions:0])){
            [self completeLiveCheck:@"invalid_local_input"];return;
        }
        _save.state=NSControlStateValueOn;
        puts("PSFlow check: starting normal discovery and pairing");
        [self routeWithAccount:account pin:pin wake:NO];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(_liveCheck==PSCheckStability?300LL:110LL)*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(!self->_checkDone && (self->_liveCheck!=PSCheckStability || self->_state!=Live))[self completeLiveCheck:@"timeout"];
    });
}
- (void)reportLiveCheck:(PSReport *)s{
    if(!_liveCheck||_state!=Live||_checkDone)return;
    _checkVideo=_client.video.decoded;_checkAudio=_client.audio.receivedFrames;_checkErrors=_client.video.failures;
    if(_liveCheck==PSCheckStability){[self sampleStability:s elapsed:CACurrentMediaTime()-_connectedAt];return;}
    printf("PSFlow player in=%d/%.1f out=%d/%.1f submit_only=%d delay=%.1f mid=%.1f fx=%d hw=%d missing=%lu video=%lu pcm=%llu warn=%d skipped=%lu\n",
           s.inputHeight,s.sampleFPS,s.outputHeight,s.outputFPS,s.submittedOnly,s.localMS,s.midMS,s.metalFX,
           _client.video.hardware,(unsigned long)_client.missingFrames,(unsigned long)_checkVideo,
           (unsigned long long)_checkAudio,s.warning.length>0,(unsigned long)s.missed);
    if(CACurrentMediaTime()-_connectedAt>=(_liveCheck==1?18:(_liveCheck==3?20:65))){
        [self completeLiveCheck:(_checkVideo>10&&_displayReady&&_deviceInfo.keyID.length&&_checkAudio>0&&!_checkErrors)?@"ok":@"incomplete"];
    }
}
