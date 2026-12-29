- (void)testAutomaticSession{
    _config.reconnect=NO;_config.output=2560;_config.volume=0;_config.width=1920;
    _level.doubleValue=0;_interrupting=NO;_tryIndex=0;
    _registration=[NSMutableData dataWithLength:32];
    NSString *host=@"192.168.0.8";
    [self start:host token:++_operation];
    PSFixtureSession *original=(PSFixtureSession *)_client;
    [original accept];[self firstFrame];
    int groups=0;
    for(NSView *v in _footer.subviews)if([v isKindOfClass:Choices.class])groups++;
    [self testAssert:groups==1 && !_resolution.superview && !_quality.superview && _frameRate.horizontal && _state==Live && _cover.hidden && _padClock!=nil
         name:@"only frame target remains during playback"];
    NSTimer *polling=_padClock;
    NSMenuItem *shortcut=nil;
    for(NSMenuItem *group in NSApp.mainMenu.itemArray){
        NSMenuItem *entry=[group.submenu itemWithTitle:@"插帧对照"];
        if(entry){shortcut=entry;break;}
    }
    [self testAssert:[shortcut.keyEquivalent isEqual:@"b"] && shortcut.action==@selector(compare:) &&
         shortcut.target==self && shortcut.keyEquivalentModifierMask==NSEventModifierFlagCommand &&
         [self validateMenuItem:shortcut] name:@"Command-B is a viewing shortcut"];
    [_compare performClick:nil];
    [self testAssert:_comparing && [_compare.title isEqual:@"退出对照"] &&
         !_originalLabel.hidden && !_autoLabel.hidden && _client==original && sessionStarts==1 &&
         _padClock==polling && !original.stops name:@"A/B uses original controller and connection"];
    NSMenu *display=[NSApp.mainMenu itemWithTitle:@"显示"].submenu;
    for(NSNumber *rate in @[@60,@120,@90]){
        NSInteger index=(rate.intValue-60)/30;
        NSMenuItem *entry=[display itemWithTitle:[NSString stringWithFormat:@"目标 %@ fps",rate]];
        [self testAssert:entry && entry.action==@selector(selectTarget:) && [self validateMenuItem:entry] &&
             entry.tag==index && entry.target==self && entry.keyEquivalent.integerValue==index+1 &&
             entry.keyEquivalentModifierMask==NSEventModifierFlagCommand name:@"target shortcut available"];
        if(index==0){
            NSButton *button=nil;
            for(NSView *v in _frameRate.subviews)for(NSView *c in v.subviews){
                if([c isKindOfClass:NSButton.class] && c.tag==index)button=(NSButton *)c;
            }
            [self testAssert:button.enabled name:@"local target clickable during live play"];
            [button performClick:nil];
        }else{
            NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                modifierFlags:NSEventModifierFlagCommand timestamp:NSProcessInfo.processInfo.systemUptime
                windowNumber:_win.windowNumber context:nil characters:entry.keyEquivalent
                charactersIgnoringModifiers:entry.keyEquivalent isARepeat:NO keyCode:index==1?19:20];
            [self testAssert:![self keyboard:event] && [NSApp.mainMenu performKeyEquivalent:event]
                name:@"target shortcut routed to display only"];
        }
        [self testAssert:_frameRate.selected==index && _config.targetFPS==rate.intValue &&
            [self validateMenuItem:entry] && entry.state==NSControlStateValueOn &&
            _client==original && sessionStarts==1 && !original.stops && _comparing && _padClock==polling
            name:@"target changes preserve controller, A/B and session"];
    }
    _resolution.selected=0;[self choiceChanged:0];
    _quality.selected=2;[self choiceChanged:2];
    [self testAssert:_config.width==1920 && _config.output==3840 && _client==original &&
          !original.stops && _padClock && sessionStarts==1 && !original.audio.volume
          name:@"quality stays local, input resolution stays locked during play"];
    PSReport *report=[PSReport new];report.inputHeight=1080;report.outputHeight=2160;
    report.presentedFPS=60;report.shown=68;
    report.hasVisualRate=YES;report.visualFPS=51;report.sampleFPS=24;report.outputFPS=59;report.interpolating=YES;report.generated=35;report.midMS=2.1;
    [self report:report];
    [self testAssert:[_stats.stringValue isEqual:@"60 FPS"] && !_substats.stringValue.length && original.audio.interpolating
         name:@"HUD reports one presentation count, independent of decoded, submitted or interval counts"];
    _fullScreen=YES;[self layout];
    [self testAssert:!_rateOverlay.hidden && _footer.hidden && [_overlayStats.stringValue isEqual:_stats.stringValue] &&
        NSMaxY(_rateOverlay.frame)<=NSMinY(_video.frame) && [_rateOverlay hitTest:NSZeroPoint]==nil
        name:@"fullscreen A/B shows the same count outside the video and passes mouse input"];
    report.presentedFPS=120;report.visualFPS=119;[self report:report];
    [self testAssert:[_overlayStats.stringValue isEqual:@"120 FPS"] &&
        _overlayStats.intrinsicContentSize.width<=NSWidth(_overlayStats.frame) name:@"three digit rates fit in fullscreen"];
    _fullScreen=NO;[self layout];report.presentedFPS=60;
    report.visualFPS=0;[self report:report];
    [self testAssert:_rateOverlay.hidden && [_stats.stringValue isEqual:@"60 FPS"] name:@"repeated images remain counted at distinct presentation times"];
    report.hasVisualRate=NO;[self report:report];
    [self testAssert:[_stats.stringValue isEqual:@"60 FPS"] name:@"missing image summaries still have valid presentation times"];
    report.hasVisualRate=YES;report.visualFPS=60;
    report.sampleFPS=60;report.outputFPS=60;report.interpolating=NO;report.generated=0;report.midMS=0;
    [self report:report];
    [self testAssert:[_stats.stringValue isEqual:@"60 FPS"] && !_substats.stringValue.length && !original.audio.interpolating &&
          _client==original && !original.stops && sessionStarts==1 && _padClock
          name:@"adaptive changes keep session and input active"];
    report.shown=60;[self report:report];
    [self testAssert:[_comparisonNote.stringValue containsString:@"当前直出"] name:@"A/B identifies direct display"];
    report.freshGenerated=0;report.generated=20;report.generatedShown=20;[self report:report];
    [self testAssert:[_comparisonNote.stringValue containsString:@"右侧已补帧"] name:@"A/B identifies presented interpolated pictures without image comparison"];
    NSEvent *key=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:_win.windowNumber context:nil characters:@"b" charactersIgnoringModifiers:@"b"
        isARepeat:NO keyCode:11];
    [self testAssert:[NSApp.mainMenu performKeyEquivalent:key] name:@"AppKit handles Command-B in a live session"];
    [self testAssert:!_comparing && _originalLabel.hidden && _autoLabel.hidden && _client==original &&
         !original.stops && _padClock==polling && sessionStarts==1 name:@"leaving A/B preserves live session"];
    _fullScreen=YES;[self layout];
    [self testAssert:!_rateOverlay.hidden && [_overlayStats.stringValue isEqual:_stats.stringValue] &&
          NSContainsRect(_stage.bounds,_rateOverlay.frame) name:@"single view fullscreen counters remain visible"];
    _fullScreen=NO;[self layout];
    report.submittedOnly=YES;[self report:report];
    [self testAssert:[_stats.stringValue isEqual:@"— FPS"] name:@"no submitted FPS shown as presented"];
    [self toggleCard:nil];
    PSFixtureCard *a=(PSFixtureCard *)_card;
    [self testAssert:a&&!_usingCard && original.video.output && _client==original && _padClock==polling
        name:@"warm-up keeps the remote picture, audio and controller"];
    [self toggleCard:nil];a.accept();
    [self testAssert:!_card && a.stopped && !_usingCard && original.video.output
        name:@"late USB readiness cannot take over after cancellation"];
    [self toggleCard:nil];
    PSFixtureCard *b=(PSFixtureCard *)_card;b.accept();
    [self testAssert:_usingCard && _card.output && !original.video.output && _client==original &&
          _padClock==polling && !original.stops && _cardAudio.hidden && !_home.hidden &&
          NSMaxX(_badge.frame)<NSMinX(_cardButton.frame) && NSMaxX(_cardButton.frame)<NSMinX(_padIcon.frame)
          name:@"USB replaces only video and keeps toolbar controls separate"];
    [self compare:nil];[self firstFrame];b.interrupt(@"采集卡已断开");
    [self testAssert:!_usingCard && b.stopped && _comparing && original.video.output && _client==original &&
          _state==Live && _padClock==polling && !original.stops name:@"USB failure falls back with A/B, controller and sound"];
    [self compare:nil];
    [self toggleCard:nil];PSFixtureCard *c=(PSFixtureCard *)_card;c.accept();
    [self toggleCard:nil];
    [self testAssert:!_card && !_usingCard && c.stopped && original.video.output &&
           _client==original && _padClock==polling name:@"manual return restores LAN without reconnecting"];
    [self cancel];[original end];
    [self testAssert:_state==Ready&&!_client&&!_padClock&&original.stops==1 name:@"cancel drains exactly once"];
    int savedWidth=_config.width;_config.width=1280;
    _config.volume=.88;_level.doubleValue=.88;
    _fixtureAudioPermission=YES;
    [self toggleCard:nil];PSFixtureCard *standalone=(PSFixtureCard *)_card;standalone.accept();
    [self testAssert:_state==Live && _usingCard && _card.output && !_client && !_padClock &&
          _cardSound==nil && !_cardAudio.hidden && _home.hidden && _level.hidden &&
          self.pictureProfile.width==1920 && _config.width==1280 && sessionStarts==1
          name:@"standalone card uses no PS5, controller, default camera or automatic audio"];
    NSMenuItem *mute=nil,*raise=nil,*lower=nil;
    for(NSMenuItem *item in [NSApp.mainMenu itemWithTitle:@"主机"].submenu.itemArray){
        if(item.action==@selector(mute:))mute=item;
        if(item.action==@selector(stepVolume:)){
            if(item.tag==1)raise=item;else if(item.tag==-1)lower=item;
        }
    }
    _fullScreen=YES;[self layout];
    [self testAssert:mute && raise && lower && [self validateMenuItem:mute] && ![self validateMenuItem:raise] &&
        [mute.title containsString:@"启用"] && [mute.keyEquivalent isEqual:@"u"]
        name:@"fullscreen can enable HDMI audio without exposing volume before it is available"];
    [self mute:mute];PSFixtureCardSound *pending=(PSFixtureCardSound *)_cardSound;
    [self mute:mute];pending.accept();
    [self testAssert:pending.stopped && !_soundOn && !_cardSound && !_config.cardAudioEnabled
        name:@"late success after cancelled HDMI authorization cannot start playback"];
    [self mute:mute];PSFixtureCardSound *sound=(PSFixtureCardSound *)_cardSound;
    sound.accept();
    [self testAssert:_soundOn && _config.cardAudioEnabled && !_level.hidden &&
        [self validateMenuItem:raise] && [self validateMenuItem:lower] && fabs(sound.audio.volume-.88)<.001
        name:@"explicit successful audio opt-in remembers app volume"];
    NSEvent *(^arrow)(unichar,unsigned short)=^NSEvent *(unichar code,unsigned short physical){
        NSString *characters=[NSString stringWithFormat:@"%C",code];
        return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:NSEventModifierFlagCommand|NSEventModifierFlagFunction|NSEventModifierFlagNumericPad
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:self->_win.windowNumber context:nil
            characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:physical];
    };
    NSEvent *volumeDown=arrow(NSDownArrowFunctionKey,125),*volumeUp=arrow(NSUpArrowFunctionKey,126);
    [self testAssert:![self keyboard:volumeDown] && [NSApp.mainMenu performKeyEquivalent:volumeDown] &&
        fabs(_config.volume-.83)<.001 && fabs(sound.audio.volume-.83)<.001 && _fullScreen
       name:@"volume decrease reaches HDMI without leaving fullscreen"];
    [self testAssert:![self keyboard:volumeUp] && [NSApp.mainMenu performKeyEquivalent:volumeUp] &&
        fabs(_config.volume-.88)<.001 && fabs(sound.audio.volume-.88)<.001 && _fullScreen
        name:@"Command-Up restores previous level and stays local"];
    [self mute:mute];
    [self testAssert:_soundOn && !sound.audio.volume && _config.cardAudioEnabled
        name:@"mute keeps the authorized card and video active"];
    [self mute:mute];
    [self testAssert:fabs(sound.audio.volume-.88)<.001 && _usingCard && _card==standalone
        name:@"unmute restores exact gain without changing picture source"];
    _fullScreen=NO;[self layout];
    [self connect:nil];_config.width=savedWidth;
    [self testAssert:_state==Ready && standalone.stopped && sound.stopped && !_card && !_usingCard && !_client
          name:@"standalone exit releases input without remote action"];
    _fixtureAudioPermission=NO;
    [self toggleCard:nil];((PSFixtureCard *)_card).accept();
    [self testAssert:!_cardSound && _usingCard && _config.cardAudioEnabled
        name:@"no automatic audio request after system permission is revoked"];
    [self toggleCard:nil];_fixtureAudioPermission=YES;
    [self toggleCard:nil];((PSFixtureCard *)_card).accept();
    PSFixtureCardSound *resumed=(PSFixtureCardSound *)_cardSound;
    if(resumed)resumed.accept();
    [self testAssert:_soundOn && _usingCard && !_client && resumed!=sound
        name:@"authorized standalone reopen restores the selected audio source"];
    [self cardAudio:nil];[self toggleCard:nil];[self toggleCard:nil];((PSFixtureCard *)_card).accept();
    [self testAssert:resumed.stopped && !_config.cardAudioEnabled && !_cardSound && _usingCard
        name:@"explicitly disabled HDMI stays off on reopen"];
    [self toggleCard:nil];
    _config.reconnect=YES;_interrupting=NO;
    [self start:host token:++_operation];
    PSFixtureSession *failed=(PSFixtureSession *)_client;
    failed.reason=CHIAKI_QUIT_REASON_CTRL_CONNECT_FAILED;
    [failed end];
    [self testAssert:_state==Retrying && !_client name:@"transient opening error retries"];
    [self cancel];
    [self settings:nil];
    NSWindow *sheet=_win.attachedSheet;
    [self testAssert:sheet && _resolution.superview && _quality.superview==_resolution.superview &&
        ![_resolution isDescendantOf:_footer] && ![_quality isDescendantOf:_footer]
        name:@"advanced settings live only in the settings sheet"];
    _resolution.selected=_config.width==1920?0:1;
    _quality.selected=_config.output==3840?0:2;
    if(sheet)[_win endSheet:sheet returnCode:NSAlertSecondButtonReturn];
    [self after:2.3 do:^{
        [self testAssert:!self->_win.attachedSheet && !self->_resolution.superview && !self->_quality.superview &&
            self->_resolution.selected==(self->_config.width==1920?1:0) &&
            self->_quality.selected==(self->_config.output==3840?2:(self->_config.output==2560?1:0))
            name:@"cancel restores and detaches both advanced settings"];
        [self testAssert:sessionStarts==2&&!self->_client&&self->_state==Ready
              name:@"no late reconnect after cancel"];
        NSLog(@"Window tests: %d failure(s)",self->_testFailure);
        [self->_win orderOut:nil];exit(self->_testFailure?1:0);
    }];
}
