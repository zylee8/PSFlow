// A live card can stand alone or replace only the picture of a LAN session.
// Only one source may feed the player at a time. PSPlayer versions its
// consumers, so a callback already held by the old input cannot come back.
- (PSProfile *)pictureProfile{
    if(!_usingCard)return _config;
    PSProfile *p=[_config copy];p.width=1920;
    return p;
}
- (void)refreshCardControls{
    BOOL solo=_usingCard&&!_client;
    BOOL waiting=_card&&!_usingCard;
    _cardButton.hidden=_liveCheck||_state!=Live||solo;
    _cardButton.enabled=!_terminating&&(!_restricted||_card);
    textAction(_cardButton,waiting?@"取消采集":(_usingCard?@"切回串流":@"采集卡直连"),
               waiting?@"xmark":(_usingCard?@"wifi":@"cable.connector"));
    _cardButton.toolTip=_usingCard?@"恢复 PS5 串流画面，保持手柄连接。⌘I":
        @"读取 UGREEN 25173 的 1080p60 画面。已连接时保留串流的声音与手柄。⌘I";
    [_cardButton style:_usingCard?0x193c39:0x242932 text:_usingCard?0x87efda:0xe6ebf5];
    _cardAudio.hidden=!solo;
    _level.hidden=_mute.hidden=_state!=Live||_liveCheck||(solo&&!_soundOn);
    _home.hidden=_state!=Live||_liveCheck||solo;
    if(solo){
        _badge.stringValue=@"采集卡直连  ·  UGREEN 25173";
        BOOL denied=!_cardSound&&([self audioAccess]==AVAuthorizationStatusDenied||
                                [self audioAccess]==AVAuthorizationStatusRestricted);
        textAction(_cardAudio,_soundOn?@"关闭声音":(_cardSound?@"取消音频":(denied?@"声音权限":@"启用声音")),
                   _soundOn?@"speaker.wave.2":@"speaker.slash");
        [_cardAudio style:_soundOn?0x242932:0x24443f text:_soundOn?0xe6ebf5:0x92f1de];
        _cardAudio.toolTip=@"只读取 UGREEN 的 HDMI 声音，记住本次选择。⌘U 启用或静音，⌘↑ / ⌘↓ 调音量。";
        textAction(_exit,@"停止采集",@"xmark");
    }else if(_state==Live){
        _badge.stringValue=_usingCard?@"采集卡画面  ·  串流声音与手柄":@"局域网直连";
    }
}
- (void)releaseCard{
    _card.output=nil;
    [_card stop];_card=nil;_usingCard=NO;
    [_cardSound stop];_cardSound=nil;_soundOn=NO;_cardIntent=PSCardResume;
}
- (void)cardNotice:(NSString *)message error:(BOOL)error{
    if(_state==Ready){[self setMessage:message issue:error];return;}
    _lastWarnAt=CACurrentMediaTime();_warn=message;_noticeIsInfo=!error;
    _substats.stringValue=message;
    _substats.textColor=hex(error?0xffbd89:0x9aaec0);
    [self layout];
}
- (void)endCard:(NSString *)message error:(BOOL)error{
    if(!_card)return;
    BOOL active=_usingCard;
    [self releaseCard];
    if(active){
        _recent=(PSRecentPlayback){0};_displayReady=NO;
        if(_client&&_state==Live){
            _connectedAt=CACurrentMediaTime();
            _client.video.output=[_player startStream:_config];
            if(_comparing)[_player setComparisonEnabled:YES];
        }else{
            _restricted=NO;[_player idle];[self setState:Ready];
        }
    }
    [self refreshCardControls];
    [self cardNotice:message error:error];
    if(_state==Ready){[self probeUSB:NO];[self refreshStart];}
}
- (void)toggleCard:(id)sender{
    if(_win.attachedSheet||_liveCheck||_terminating||(_state>Preview&&_state!=Live))return;
    if(_card){[self endCard:_usingCard?(_client?@"已切回局域网串流":@"已停止采集"):@"已取消采集" error:NO];return;}
    if(_restricted||_searching)return;
    if(_state==Preview)[self demo:nil];
    if(_state==Ready){
        [self useRoute:PSRouteUSB];
        if(sender!=_connect)_cardIntent=PSCardResume;
    }
#ifdef PSFLOW_UI_TEST
    _testUSBOpens++;
    _card=[PSFixtureCard new];
#else
    _card=[PSCard new];
#endif
    [self refreshCardControls];
    [self cardNotice:@"正在打开 UGREEN 25173…" error:NO];
    if(_state==Ready)[self refreshStart];
    __weak PSApp *weak=self;
    __weak PSCard *source=_card;
    [_card start:^{
        PSApp *s=weak;
        if(!s||!source||s->_card!=source||s->_terminating)return;
        if((s->_state!=Ready&&s->_state!=Live)||s->_restricted||s->_win.attachedSheet){
            [s endCard:@"已取消采集" error:NO];return;
        }
        s->_usingCard=YES;s->_displayReady=NO;s->_warn=nil;s->_recent=(PSRecentPlayback){0};
        s->_connectedAt=CACurrentMediaTime();
        if(s->_client){
            // Keep receiving compressed video to preserve the reference chain
            // and allow a prompt return to LAN. No second presentation path.
            s->_client.video.output=nil;
        }else{
            [s setState:Live];
        }
        s->_card.output=[s->_player startStream:[s pictureProfile]];
        if(s->_comparing)[s->_player setComparisonEnabled:YES];
        // Only the labeled audio action can request microphone permission.
        // A keyboard or hybrid switch cannot silently start a new source.
        if(!s->_client){
            if(s->_cardIntent==PSCardPictureOnly){
                PSRememberVideoOnly(YES);s->_config.cardAudioEnabled=NO;[s->_config save];
            }else if(s->_cardIntent==PSCardWithSound||
                     (s->_config.cardAudioEnabled&&s->_config.volume>0&&
                      [s audioAccess]==AVAuthorizationStatusAuthorized)){
                [s cardAudio:nil];
            }
        }
        [s refreshCardControls];[s layout];[s tick];
    } failed:^(NSString *message){
        PSApp *s=weak;
        if(s&&source&&s->_card==source)[s endCard:message error:YES];
    }];
}
- (void)cardAudio:(id)sender{
    if(!_usingCard||_state!=Live||_client||_terminating||_liveCheck)return;
    if(_cardSound){
        [_cardSound stop];_cardSound=nil;_soundOn=NO;
        _cardIntent=PSCardPictureOnly;PSRememberVideoOnly(YES);
        _config.cardAudioEnabled=NO;[_config save];
        [self refreshCardControls];[self cardNotice:@"采集卡声音已关闭" error:NO];return;
    }
    if([self audioAccess]==AVAuthorizationStatusDenied||[self audioAccess]==AVAuthorizationStatusRestricted){
        if(sender)[self openPrivacy:@"Microphone" title:@"麦克风"];
        else [self cardNotice:@"画面继续播放。点「声音权限」允许麦克风访问。" error:YES];
        return;
    }
    BOOL restoreVolume=sender||_cardIntent==PSCardWithSound;
#ifdef PSFLOW_UI_TEST
    _testHDMIOpens++;
    _cardSound=[PSFixtureCardSound new];
#else
    _cardSound=[PSCardSound new];
#endif
    _cardSound.audio.volume=_config.volume;
    [self refreshCardControls];
    __weak PSApp *weak=self;
    __weak PSCardSound *source=_cardSound;
    [_cardSound start:^{
        PSApp *s=weak;if(!s||!source||s->_cardSound!=source)return;
        s->_soundOn=YES;
        if(restoreVolume&&s->_config.volume<=0){
            s->_level.doubleValue=s->_volumeBeforeMute>0?s->_volumeBeforeMute:.8;
            [s volume:nil];
        }
        PSRememberVideoOnly(NO);
        if(!s->_config.cardAudioEnabled){s->_config.cardAudioEnabled=YES;[s->_config save];}
        [s refreshCardControls];
        [s cardNotice:s->_config.volume>0?@"正在播放采集卡声音":@"已静音，按 ⌘U 恢复声音" error:NO];
    } failed:^(NSString *message){
        PSApp *s=weak;if(!s||!source||s->_cardSound!=source)return;
        s->_cardSound=nil;s->_soundOn=NO;[s refreshCardControls];[s cardNotice:message error:YES];
    }];
}
- (void)watchCard{
    if(!_usingCard)return;
    PSCardStats c=_card.stats;
    if(c.gaps.ageUS>1800000 || (!_displayReady && CACurrentMediaTime()-_connectedAt>5. && !_player.suspended)){
        [self endCard:_client?@"采集卡画面中断，已切回串流。":@"采集卡画面中断，请检查连接。" error:YES];
    }
}
