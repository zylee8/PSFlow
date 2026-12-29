// Built only into a separate local test executable. Select only this process's
// windows by PID and window ID. Do not prompt for access or read other pixels.
- (void)after:(double)s do:(dispatch_block_t)block{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(s*1e9)),dispatch_get_main_queue(),block);
}
- (void)getOwn:(NSWindow *)target ready:(void(^)(SCWindow *))ready{
    CGWindowID wid=(CGWindowID)target.windowNumber;
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *list,NSError *err){
        if(err)NSLog(@"test lookup: %@",err);
        for(SCWindow *win in list.windows){
            if(win.owningApplication.processID==getpid() && win.windowID==wid) {
                dispatch_async(dispatch_get_main_queue(),^{ready(win);});return;
            }
        }
        NSLog(@"fixture missing %u",wid);
    }];
}
- (void)captureUI:(NSString *)file {
    [self getOwn:_win ready:^(SCWindow *win){
        SCContentFilter *f=[[SCContentFilter alloc]initWithDesktopIndependentWindow:win];
        SCStreamConfiguration *c=[SCStreamConfiguration new];
        c.width=round(win.frame.size.width);c.height=round(win.frame.size.height);
        c.showsCursor=NO;c.ignoreShadowsSingleWindow=YES; c.includeChildWindows=NO;
        [SCScreenshotManager captureImageWithFilter:f configuration:c completionHandler:^(CGImageRef im,NSError *e){
            if(!im){NSLog(@"screenshot failed %@",e);return;}
            NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc]initWithCGImage:im];
            NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            [png writeToFile:[self->_testDirectory stringByAppendingPathComponent:file] atomically:YES];
        }];
    }];
}

- (void)testAssert:(BOOL)ok name:(NSString *)name{
    if(!ok){_testFailure++;NSLog(@"FAIL %@",name);}
    else NSLog(@"PASS %@",name);
}
#include "AutoSession.inc"
#include "Onboarding.inc"
- (void)runUITest{
    _testDirectory=NSProcessInfo.processInfo.environment[@"PSFLOW_CHECK_DIR"]?:@"build/windows";
    BOOL capture=NSProcessInfo.processInfo.environment[@"PSFLOW_SNAPSHOTS"]&&CGPreflightScreenCaptureAccess();
    NSLog(@"UI test, local synthetic video only. Image export %d",capture);
    _win.ignoresMouseEvents=YES;
    if(NSProcessInfo.processInfo.environment[@"PSFLOW_VISIBLE_TEST"]){
        NSRect vf=NSScreen.mainScreen.visibleFrame;
        [_win setFrameOrigin:NSMakePoint(NSMaxX(vf)-48,NSMinY(vf)-_win.frame.size.height+48)];
        [_win orderFrontRegardless];
    }else [_win orderBack:nil];
    if(_testFirstRun){[self runFirstUseTest:capture];return;}
    __weak PSApp *owner=self;
    __block double bestDemo=0,best4K=0,bestVideo=0;
    _player.report=^(PSReport *s){
        PSApp *a=owner;if(!a)return;
        [a report:s];
        NSLog(@"  %@ | %@",a->_stats.stringValue,a->_substats.stringValue);
        if(a->_state==Preview){
            if(s.interpolating && s.metalFX)bestDemo=MAX(bestDemo,s.outputFPS);
            if(s.outputHeight==2160)best4K=MAX(best4K,s.outputFPS);
        }else if(a->_state==Live&&s.interpolating&&s.metalFX)bestVideo=MAX(bestVideo,s.outputFPS);
    };
    [self after:.65 do:^{
        [self testAssert:self->_state==Ready && !self->_pending && !self->_client && !self->_searching name:@"idle / no connection"];
        [self menuNeedsUpdate:self->_performanceMenu];
        [self testAssert:self->_performanceMenu.numberOfItems==1 &&
             !self->_performanceMenu.itemArray.firstObject.enabled &&
             [self->_performanceMenu.itemArray.firstObject.title containsString:@"离线演示"]
             name:@"idle performance menu has no copy action"];
        [self testAssert:self->_config.width==1920 && self->_config.output==0 &&
            self->_config.hevc && self->_stats.hidden && self->_frameRate.horizontal &&
            !self->_resolution.superview && !self->_quality.superview &&
            self->_frameRate.selected==1 && self->_config.targetFPS==90 &&
            self->_quality.selected==0 name:@"fresh install requests 1080p with a 90 fps display target"];
        if(capture)[self captureUI:@"idle.png"];
    }];
    [self after:1.15 do:^{
        self->_testUSBCount=1;[self probeUSB:NO];
        [self testAssert:self->_route==PSRouteUSB&&self->_more.hidden&&self->_testUSBOpens==0&&!self->_searching
             name:@"plugging in on a fresh idle launch suggests HDMI without starting a session"];
        [self->_toLAN performClick:nil];self->_testUSBCount=0;[self probeUSB:NO];
        self->_quality.selected=1;[self choiceChanged:2];[self->_demo performClick:nil];
    }];
    [self after:2.86 do:^{
        [self testAssert:self->_state==Preview && bestDemo>31 name:@"offline interpolation and MetalFX"];
        if(capture)[self captureUI:@"demo.png"];
    }];
    [self after:3.18 do:^{[self->_compare performClick:nil];}];
    [self after:4.12 do:^{
        [self testAssert:self->_comparing && self->_side.hidden && !self->_originalLabel.hidden &&
              !self->_autoLabel.hidden && !self->_compare.hidden &&
              fabs(NSWidth(self->_video.frame)/NSHeight(self->_video.frame)-32./9.)<.01 &&
              NSMaxY(self->_autoLabel.frame)<=NSMinY(self->_video.frame) &&
              NSMinY(self->_comparisonNote.frame)>=NSMaxY(self->_video.frame) &&
              ((CAMetalLayer *)self->_video.layer).drawableSize.width==5120
             name:@"demo A/B uses full panels, labels outside the picture and one 1440p pair"];
        if(capture)[self captureUI:@"compare.png"];
    }];
    [self after:4.42 do:^{

        self->_quality.selected=2;[self choiceChanged:2];
        [self->_win setContentSize:NSMakeSize(974,612)];
    }];
    [self after:6.23 do:^{
        [self testAssert:best4K>16 && self->_config.output==3840 name:@"automatic playback continues after MetalFX and resize"];
        PSRecentPlayback saved=self->_recent;
        self->_recent=(PSRecentPlayback){0};
        PSReading reading={.end=CACurrentMediaTime()-1.1,.visible=YES,.height=1080,.target=90,.cap=90};
        PSRecordReading(&self->_recent,reading);
        reading.end+=1;reading.shown=76;reading.changed=75;reading.generated=45;
        PSRecordReading(&self->_recent,reading);
        [self menuNeedsUpdate:self->_performanceMenu];
        NSMenuItem *copy=self->_performanceMenu.itemArray.lastObject;
        [self testAssert:copy.action==@selector(copyPerformance:) && copy.enabled &&
            [copy.representedObject containsString:@"离线演示"] && [copy.representedObject containsString:@"其中补帧"]
            name:@"visible performance summary and copy action without touching clipboard"];
        self->_recent=saved;
        [self testAssert:((CAMetalLayer *)self->_video.layer).drawableSize.width==7680 &&
            NSMaxX(self->_compare.frame)<NSMinX(self->_cancelPreview.frame) &&
            NSMaxY(self->_comparisonNote.frame)<NSHeight(self->_stage.bounds)
            name:@"4K A/B survives smallest window without clipping controls"];
        [self->_cancelPreview performClick:nil];
        [self testAssert:!self->_resolution.superview && !self->_quality.superview &&
            !self->_frameRate.hidden && NSMaxX(self->_frameRate.frame)<NSMinX(self->_optionsText.frame) &&
            NSWidth(self->_frameRate.frame)>=200 && NSHeight(self->_footer.frame)==72
            name:@"only the horizontal frame target and codec hint remain on the compact footer"];
        [self testAssert:self->_state==Ready && self->_step==PSSetupFind && self->_pin.hidden && self->_online.hidden &&
            !self->_toUSB.hidden && !self->_toLAN.hidden && [self->_connect.title isEqual:@"查找 PS5"]
            name:@"first launch exposes both routes, no credentials or address fields"];
        if(capture)[self captureUI:@"small.png"];
    }];
    [self after:6.94 do:^{
        self->_step=PSSetupAccount;[self setMessage:@"" issue:NO];[self refreshStart];[self connect:nil];
        [self testAssert:self->_state==Ready && [self->_message.stringValue containsString:@"在线 ID"] &&
            self->_account.hidden&&!self->_online.hidden name:@"missing nickname rejected / automatic address by default"];
        [self switchAccount:nil];self->_account.text.stringValue=@"bad";
        [self connect:nil];
        [self testAssert:self->_state==Ready && [self->_message.stringValue containsString:@"Encoded"] name:@"invalid account rejected"];
        self->_account.text.stringValue=@"1";[self connect:nil];self->_pin.text.stringValue=@"5";[self connect:nil];
        [self testAssert:self->_state==Ready && [self->_message.stringValue containsString:@"8 位"] name:@"invalid pairing PIN rejected"];
        self->_deviceInfo=[PSConsole new];self->_deviceInfo.name=@"本地测试";self->_deviceInfo.host=@"192.168.1.5";
        [self resetConnectionFields];[self setState:Ready];
        if(capture)[self captureUI:@"local-paired-view.png"];
    }];
    [self after:7.62 do:^{
        self->_quality.selected=1;[self choiceChanged:2];
        self->_client=[[PSRemote alloc]initWithProfile:self->_config];
        PSDecoder *decoder=self->_client.video;
        decoder.output=[self->_player startStream:self->_config];
        self->_displayReady=NO;self->_connectedAt=CACurrentMediaTime();
        [self setState:Live];
        self->_badge.stringValue=@"本地解码测试";
        [self testAssert:!self->_cover.hidden && self->_side.hidden name:@"cover visible until first decoded frame"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            NSData *all=[NSData dataWithContentsOfFile:@"build/assets/test.h265"];
            NSArray *units=split(all,YES);
            CFTimeInterval start=CACurrentMediaTime();
            for(int i=0;i<108;i++)@autoreleasepool{
                static const double offsets[]={.000,.009,-.008,.004,.007,-.005,.010,-.009,.002,.004,-.006,.000};
                BOOL jitter=NSProcessInfo.processInfo.environment[@"PSFLOW_JITTER_TEST"]!=nil;
                CFTimeInterval remaining=start+i/30.0+(jitter?offsets[i%12]:0)-CACurrentMediaTime();
                if(remaining>0)[NSThread sleepForTimeInterval:remaining];
                NSData *data=units[i%units.count];
                [decoder push:data.bytes length:data.length receivedAt:CACurrentMediaTime() missing:0];

            }
            [decoder drain];
        });
    }];
    [self after:10.28 do:^{
        [self testAssert:self->_displayReady && self->_cover.hidden && self->_client.video.decoded>25 name:@"decoded HEVC visible under player controls"];
        [self testAssert:bestVideo>31 name:@"real-time compressed test → hardware decoder → interpolation → MetalFX → layer"];
        if(capture)[self captureUI:@"local-hevc.png"];
    }];
    [self after:10.55 do:^{[self->_compare performClick:nil];}];
    [self after:11.05 do:^{
        [self testAssert:self->_comparing && ((CAMetalLayer *)self->_video.layer).drawableSize.width==5120 &&
            self->_client.video.decoded>75 && NSMaxX(self->_compare.frame)<NSMinX(self->_mute.frame)
            name:@"single compressed stream continues when A/B opens"];
        if(capture)[self captureUI:@"compare-stream.png"];
    }];
    [self after:11.93 do:^{
        [self finish:@"测试完成" issue:NO];
        [self testAssert:self->_state==Ready && !self->_padClock && self->_cover.hidden &&
              !self->_comparing && self->_originalLabel.hidden && self->_compare.hidden name:@"back to idle without A/B"];
        self->_deviceInfo=nil;[self resetConnectionFields];[self setState:Ready];
        self->_step=PSSetupAccount;[self refreshStart];
        self->_online.text.stringValue=@"Example_01";
        [self fetchAccount];
    }];
    [self after:14.1 do:^{
        [self testAssert:self->_verifiedID.length==8 && self->_lookupClient==nil && [self->_connect.title isEqual:@"配对并连接"] name:@"nickname resolves via WebKit sheet into memory"];
        if(capture)[self captureUI:@"account-ready.png"];
    }];
    [self after:14.93 do:^{
        self->_online.text.stringValue=@"Example_02";
        [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:self->_online.text]];
        [self testAssert:self->_verifiedID==nil && [self->_connect.title isEqual:@"查询账号"] name:@"changing nickname clears verified identifier"];
        [self switchAccount:nil];self->_account.text.stringValue=@"1";
        [self connect:nil];
        self->_pin.text.stringValue=@"00001111";
        PSConsole *h=[PSConsole new];h.host=@"192.168.0.4";h.name=@"Test";h.identifier=@"010203040506";self->_fixtureHosts=@[h];
        // Drive each follow-up from the actual completion. Background macOS
        // timers can be coalesced, so a second absolute timer is not a barrier.
        __weak PSApp *w=self;
        __block NSUInteger phase=0;
        self->_testResolve=^(NSString *host){
            PSApp *a=w;if(!a)return;
            NSUInteger step=phase++;
            if(step==0){
                [a testAssert:[host isEqual:@"192.168.0.4"] && !a->_pin.text.stringValue.length
                          name:@"first connection selects discovered address and clears pairing code"];
            }else if(step==1){
                [a testAssert:[host isEqual:@"192.168.0.4"] && a->_pin.hidden && a->_online.hidden
                          name:@"saved console with changed address is selected by identity"];
            }else if(step==2){
                [a testAssert:[host isEqual:@"192.168.0.8"] name:@"missing discovery reply uses the saved address"];
            }else{
                [a testAssert:NO name:@"no late connection after cancel"];
            }
            [a finish:@"测试" issue:NO];
            if(step==0){
                [a testAssert:a->_state==Ready && !a->_searching name:@"automatic discovery completes"];
                PSConsole *remembered=[PSConsole new];
                remembered.name=@"Test";remembered.identifier=@"01:02:03:04:05:06";
                remembered.host=@"192.168.0.8";remembered.keyID=NSUUID.UUID.UUIDString;
                a->_deviceInfo=remembered;[a resetConnectionFields];[a setState:Ready];
                [a connect:nil];
            }else if(step==1){
                a->_fixtureHosts=@[];[a connect:nil];
            }else if(step==2){
                [a connect:nil];[a cancel];
                [a after:.5 do:^{
                    [a testAssert:phase==3 && a->_state==Ready && !a->_searching name:@"cancel disallows stale discovery result"];
                    [a testAutomaticSession];
                }];
            }
        };
        [self connect:nil];
        [self after:5 do:^{
            if(phase==3)return;
            NSLog(@"FAIL discovery callback timed out, completed phases=%lu, state=%ld",(unsigned long)phase,(long)self->_state);
            exit(1);
        }];
    }];
}
