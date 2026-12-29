// Exercise the real AppKit actions in a separate process. No discovery,
// Keychain, TCC requests or access to a connected console/card. Wait on
// actual completions so a slow WebKit launch doesn't cause a false pass.
- (void)checkSetupGeometry:(NSString *)note{
    [_root layoutSubtreeIfNeeded];
    NSArray<NSView *> *parts=@[_routeBar,_steps,_title,_detail,_firstTip,_secondTip,_pairedCard,
        _online,_account,_accountHint,_notice,_pin,_guide,_save,_networkHelp,_manual,_message,
        _wake,_forget,_connect,_back,_secondary];
    BOOL ok=YES;
    for(NSView *a in parts){
        if(a.hiddenOrHasHiddenAncestor)continue;
        if(!NSContainsRect(_side.bounds,a.frame))ok=NO;
        for(NSView *b in parts){
            if(a==b||b.hiddenOrHasHiddenAncestor)continue;
            NSRect common=NSIntersectionRect(a.frame,b.frame);
            if(NSHeight(common)>2&&NSWidth(common)>2)ok=NO;
        }
    }
    for(NSButton *b in @[_toUSB,_toLAN,_connect,_secondary,_wake,_back,_manual,_networkHelp,_forget,_lookup]){
        if(b.hiddenOrHasHiddenAncestor)continue;
        CGFloat w=[b.title sizeWithAttributes:@{NSFontAttributeName:b.font}].width;
        if(w+(((PillButton *)b).symbol?22:0)>NSWidth(b.frame)+1)ok=NO;
    }
    [self testAssert:ok name:[NSString stringWithFormat:@"visible connection controls fit without overlap (%@)",note]];
}
- (void)advanceFirstUse:(NSArray<PSFirstUseStep> *)steps index:(NSUInteger)index attempt:(NSUInteger)attempt{
    if(index==steps.count||attempt>=160){
        if(attempt>=160)[self testAssert:NO name:[NSString stringWithFormat:@"timeout on first use step %lu",(unsigned long)index]];
        NSLog(@"First use tests: %d failure(s)",_testFailure);
        [_win orderOut:nil];exit(_testFailure?1:0);
    }
    BOOL done=steps[index]();
    [self after:done?.32:.06 do:^{
        [self advanceFirstUse:steps index:index+done attempt:done?0:attempt+1];
    }];
}
- (void)runFirstUseTest:(BOOL)capture{
    PSConsole *home=[PSConsole new];home.name=@"客厅的 PS5";home.host=@"192.168.1.5";home.identifier=@"010203040506";
    PSConsole *other=[PSConsole new];other.name=@"另一台 PS5";other.host=@"192.168.1.6";other.identifier=@"110203040507";
    _fixtureHosts=@[home];_testSaveOK=YES;_testWakeSuccess=YES;
    __block PSFixtureCard *abandoned=nil;
    __block NSUInteger count=0;
    void (^snap)(NSString *)=^(NSString *name){
        [self checkSetupGeometry:name];
        if(capture)[self after:.1 do:^{[self captureUI:[name stringByAppendingString:@".png"]];}];
    };
    void (^press)(NSButton *)=^(NSButton *button){
        if(!button||!button.enabled||button.hiddenOrHasHiddenAncestor){
            [self testAssert:NO name:[NSString stringWithFormat:@"expected enabled control %@",button.title]];return;
        }
        [button performClick:nil];
    };
    void (^card)(void)=^{
        PSFixtureCard *source=(PSFixtureCard *)self->_card;
        if(source.accept)source.accept();else [self testAssert:NO name:@"no pending simulated camera"];
    };
    void (^sound)(void)=^{
        PSFixtureCardSound *source=(PSFixtureCardSound *)self->_cardSound;
        if(source.accept)source.accept();else [self testAssert:NO name:@"no pending simulated HDMI audio"];
    };
    void (^leave)(void)=^{
        PSFixtureSession *session=(PSFixtureSession *)self->_client;
        press(self->_exit);
        if(session)[session end];
    };
    void (^enter)(void)=^{
        PSFixtureSession *session=(PSFixtureSession *)self->_client;
        if(!session){[self testAssert:NO name:@"expected simulated console"];return;}
        [session accept];[self firstFrame];
    };
#define VERIFY(x,n) [self testAssert:(x) name:@n]
#define WAIT_FOR(x) if(!(x))return NO
#define NEXT return YES
    NSArray<PSFirstUseStep> *steps=@[
        ^BOOL{
            VERIFY(self->_state==Ready&&self->_route==PSRouteUSB&&self->_routeMap.wired&&
                 !self->_testDiscoveryCount&&!self->_testUSBOpens&&!self->_testHDMIOpens&&
                 !self->_deviceInfo&&!self->_card&&!self->_client&&!self->_lookupClient&&
                 self->_pin.hidden&&self->_online.hidden&&self->_save.hidden,
                 "USB presence recommends HDMI without opening a device, account, discovery or network");
            VERIFY(self->_more.hidden&&!self->_help.hidden&&!self->_demo.hidden&&
               NSMaxX(self->_demo.frame)<NSMinX(self->_help.frame),"USB mode omits irrelevant stream settings without hiding help");
            NSMenuItem *action=[[NSMenuItem alloc]initWithTitle:@"" action:@selector(connect:) keyEquivalent:@"o"];
            VERIFY([self validateMenuItem:action]&&[action.title isEqual:self->_connect.title],"connection shortcut mirrors the active source action");
            VERIFY([self->_connect.title isEqual:@"播放画面和声音"]&&[self->_secondary.title isEqual:@"仅播放画面"]&&
                [self->_connect.keyEquivalent isEqual:@"\r"],"first use offers one primary action and a clear silent alternative");
            snap(@"usb-start");NEXT;
        },
        ^BOOL{
            press(self->_connect);
            VERIFY(self->_card&&!self->_cardSound&&self->_testUSBOpens==1&&[self->_connect.title isEqual:@"取消采集"]&&
                 !self->_connect.keyEquivalent.length,"only video is opened until a first sample is received");
            snap(@"usb-opening");NEXT;
        },
        ^BOOL{
            self->_testVideoAccess=AVAuthorizationStatusAuthorized;card();
            VERIFY(self->_state==Live&&self->_usingCard&&!self->_client&&!self->_padClock&&!self->_soundOn&&
                self->_testHDMIOpens==1&&!self->_testDiscoveryCount&&!self->_testPairCount,
                "one action continues to HDMI sound with no PSN, gamepad polling or LAN");
            self->_testAudioAccess=AVAuthorizationStatusAuthorized;sound();
            VERIFY(PSLastRoute()==PSRouteUnset&&!self->_displayReady,"opening devices alone does not remember a playback source");
            PSFeedTestCard((PSFixtureCard *)self->_card);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_card.stats.count>=68&&self->_displayReady);
            VERIFY(self->_cover.hidden&&self->_card.stats.invalid==0&&self->_card.stats.sourceHeight==1080&&
                 self->_card.stats.zeroCopy>=60,"real 1080p NV12 sample delegate reaches the Metal presentation callback");
            VERIFY(self->_soundOn&&self->_config.cardAudioEnabled&&!self->_level.hidden&&
                PSLastRoute()==PSRouteUSB&&!PSChosenVideoOnly()&&[self->_padStatus.stringValue isEqual:@"手柄连主机"],
                "picture plus sound succeeds, names controller destination and remembers route");
            if(capture)[self captureUI:@"usb-play.png"];
            NEXT;
        },
        ^BOOL{
            leave();
            VERIFY(!self->_card&&!self->_cardSound&&!self->_soundOn&&self->_state==Ready&&
                self->_route==PSRouteUSB,"stop releases both sources and returns to the same page");
            [self->_win setContentSize:NSMakeSize(974,612)];
            [self checkSetupGeometry:@"compact HDMI with sound"];
            [self->_win setContentSize:NSMakeSize(1256,652)];
            NEXT;
        },
        ^BOOL{
            press(self->_secondary);card();[self firstFrame];
            VERIFY(self->_usingCard&&!self->_cardSound&&self->_testHDMIOpens==1&&PSChosenVideoOnly()&&
               !self->_config.cardAudioEnabled,"explicit picture-only skips previously allowed audio");
            leave();
            VERIFY([self->_connect.title isEqual:@"仅播放画面"]&&[self->_secondary.title isEqual:@"播放画面和声音"],
                  "next launch respects the silent choice");
            press(self->_connect);abandoned=(PSFixtureCard *)self->_card;press(self->_toLAN);abandoned.accept();
            VERIFY(abandoned.stopped&&!self->_card&&self->_state==Ready&&self->_route==PSRouteLAN,
                "switching routes cancels a pending prompt and ignores its late result");
            self->_testUSBCount=0;[self probeUSB:NO];press(self->_toUSB);
            VERIFY([self->_connect.title isEqual:@"重新检测采集卡"]&&self->_secondary.hidden&&self->_pin.hidden,
                "no device shows wiring steps without attempting capture");
            snap(@"usb-empty");NEXT;
        },
        ^BOOL{
            press(self->_connect);
            VERIFY([self->_message.stringValue containsString:@"USB"]&&self->_testUSBOpens==3,"recheck gives USB advice without opening a camera");
            self->_testUSBCount=2;[self probeUSB:NO];
            VERIFY([self->_remembered.stringValue containsString:@"多张"]&&self->_secondary.hidden,
                "multiple identical cards require user selection by unplugging extras");
            self->_testUSBCount=1;self->_testVideoAccess=AVAuthorizationStatusDenied;[self probeUSB:NO];
            VERIFY([self->_connect.title isEqual:@"打开相机权限设置"]&&self->_secondary.hidden,"denied camera permission has a settings action");
            press(self->_connect);
            VERIFY(self->_testUSBOpens==3&&[self->_message.stringValue containsString:@"隐私与安全性"],
                "permission action explains the manual path and does not start capture");
            snap(@"usb-camera");NEXT;
        },
        ^BOOL{
            self->_testVideoAccess=AVAuthorizationStatusAuthorized;self->_testAudioAccess=AVAuthorizationStatusDenied;
            [self applicationDidBecomeActive:[NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:NSApp]];
            VERIFY([self->_connect.title isEqual:@"仅播放画面"]&&[self->_secondary.title containsString:@"麦克风"]&&
                 ![self->_message.stringValue containsString:@"相机"],
               "returning from Settings recomputes the next step without restarting");
            press(self->_secondary);
            VERIFY([self->_message.stringValue containsString:@"麦克风"]&&!self->_card,"audio settings are separate from camera permission");
            snap(@"usb-microphone");NEXT;
        },
        ^BOOL{
            press(self->_connect);card();[self firstFrame];
            VERIFY(!self->_cardSound&&!self->_soundOn&&[self->_cardAudio.title isEqual:@"声音权限"],
                "missing audio permission never blocks picture");
            press(self->_cardAudio);
            VERIFY([self->_warn containsString:@"麦克风"]&&self->_usingCard,"live player can open audio settings without disconnecting");
            self->_testAudioAccess=AVAuthorizationStatusAuthorized;
            [self applicationDidBecomeActive:[NSNotification notificationWithName:NSApplicationDidBecomeActiveNotification object:NSApp]];
            self->_level.doubleValue=0;[self volume:nil];press(self->_cardAudio);sound();
            VERIFY(self->_soundOn&&self->_config.volume>0&&!PSChosenVideoOnly()&&self->_usingCard,"explicit audio recovery restores an audible app volume");
            PSFixtureCardSound *audio=(PSFixtureCardSound *)self->_cardSound;audio.interrupt(@"未收到 HDMI 音频。");
            VERIFY(!self->_soundOn&&self->_usingCard&&[self->_cardAudio.title isEqual:@"启用声音"],
                "HDMI audio errors preserve the picture and a retry button");
            PSFixtureCard *active=(PSFixtureCard *)self->_card;self->_testUSBCount=0;active.interrupt(@"采集卡已断开。");
            VERIFY(self->_state==Ready&&!self->_usingCard&&self->_route==PSRouteUSB&&[self->_connect.title isEqual:@"重新检测采集卡"],
                "unplug returns to wiring guide");
            self->_testUSBCount=1;[self probeUSB:NO];
            VERIFY([self->_connect.title isEqual:@"播放画面和声音"]&&!self->_card,"hot plug recovers without opening a device automatically");
            press(self->_toLAN);
            [self->_win setContentSize:NSMakeSize(974,612)];
            self->_fixtureHosts=@[];press(self->_connect);
            VERIFY(self->_searching&&[self->_connect.title isEqual:@"取消查找"]&&!self->_lookupClient,"search is visibly cancellable before asking for an account");
            NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_searching);
            VERIFY(self->_step==PSSetupFind&&self->_discoveryFailed&&!self->_networkHelp.hidden&&!self->_manual.hidden&&
                self->_online.hidden&&self->_pin.hidden,"no reply shows network permission, retry and manual address actions");
            snap(@"lan-retry");NEXT;
        },
        ^BOOL{
            press(self->_networkHelp);
            VERIFY([self->_message.stringValue containsString:@"本地网络"],"manual local-network permission instructions");
            [self acceptManualAddress:@"203.0.113.1"];
            VERIFY(!self->_overrideHost&&self->_step==PSSetupFind,"manual fallback rejects public addresses");
            press(self->_manual);
            WAIT_FOR(self->_win.attachedSheet!=nil);
            [self->_win endSheet:self->_win.attachedSheet returnCode:NSAlertSecondButtonReturn];
            NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_win.attachedSheet);
            [self acceptManualAddress:@"192.168.1.5"];
            VERIFY(self->_step==PSSetupAccount&&self->_overrideHost.length&&!self->_online.hidden&&self->_pin.hidden,
                "private-address fallback advances only to account step");
            press(self->_back);
            VERIFY(!self->_overrideHost&&self->_step==PSSetupFind,"back clears a manual address");
            self->_fixtureHosts=@[home];press(self->_connect);[self cancelStartSearch];
            NEXT;
        },
        ^BOOL{
            VERIFY(self->_step==PSSetupFind&&!self->_selection&&!self->_searching,
                "late discovery result cannot advance a cancelled search");
            home.standby=YES;press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_searching);
            VERIFY(self->_step==PSSetupFind&&[self->_message.stringValue containsString:@"待机"]&&!self->_testWakeCount,
                   "unpaired standby host never receives a wake request");
            home.standby=NO;self->_fixtureHosts=@[home,other];press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_win.attachedSheet!=nil);
            VERIFY(self->_step==PSSetupFind&&!self->_selection,"two PS5s require explicit selection");
            [self->_win endSheet:self->_win.attachedSheet returnCode:NSAlertSecondButtonReturn];NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_win.attachedSheet&&!self->_searching);
            VERIFY(!self->_selection&&self->_step==PSSetupFind,"cancelling the choice leaves no target");
            self->_fixtureHosts=@[home];press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_searching);
            VERIFY(self->_step==PSSetupAccount&&self->_selection==home&&!self->_online.hidden&&self->_pin.hidden&&
                 self->_account.hidden&&!self->_lookupClient&&[self->_notice.stringValue containsString:@"psnaccountid.com"],
                 "one host shows nickname location, third party disclosure and no pairing code yet");
            self->_testUSBCount=0;[self probeUSB:NO];self->_testUSBCount=1;[self probeUSB:NO];
            VERIFY(self->_route==PSRouteLAN&&self->_step==PSSetupAccount&&!self->_online.hidden,"USB hot plug never interrupts account entry");
            snap(@"lan-account");NEXT;
        },
        ^BOOL{
            self->_online.text.stringValue=@"user@example.invalid";press(self->_connect);
            VERIFY(!self->_lookupClient&&[self->_message.stringValue containsString:@"邮箱"],"email rejected before any external query");
            self->_online.text.stringValue=@"Example_01";press(self->_connect);
            VERIFY(self->_lookupClient!=nil&&self->_pin.hidden&&self->_win.attachedSheet&&
                !self->_lookupClient.view.superview,"only explicit lookup shows native progress without a second editable web form");
            [self cancelLookup:nil];NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_lookupClient&&!self->_win.attachedSheet);
            VERIFY(self->_step==PSSetupAccount&&[self->_online.text.stringValue isEqual:@"Example_01"]&&!self->_verifiedID,"query cancellation preserves editable nickname");
            press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(!self->_lookupClient&&!self->_win.attachedSheet&&self->_step==PSSetupCode);
            VERIFY(self->_verifiedID.length==8&&self->_online.hidden&&!self->_pin.hidden&&!self->_save.hidden&&
                self->_save.state==NSControlStateValueOn&&[self->_detail.stringValue containsString:@"配对设备"],
                "only a verified account exposes timed 8-digit pairing and save option");
            snap(@"lan-code");NEXT;
        },
        ^BOOL{
            press(self->_back);
            VERIFY(!self->_verifiedID&&self->_step==PSSetupAccount&&self->_pin.hidden,"back invalidates verified account and pairing code");
            press(self->_lookup);self->_account.text.stringValue=@"1";press(self->_connect);
            VERIFY(!self->_lookupClient&&self->_step==PSSetupCode&&self->_directID,"offline ID mode skips WebKit");
            self->_pin.text.stringValue=@"1234";press(self->_connect);
            VERIFY(self->_testPairCount==0&&self->_step==PSSetupCode&&[self->_message.stringValue containsString:@"8 位"],
                  "local login PIN cannot be mistaken for a pairing code");
            self->_pin.text.stringValue=@"0000 1234";self->_testPairFail=YES;press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Ready&&!self->_pending);
            VERIFY(!self->_pin.text.stringValue.length&&self->_testPairCount==1&&self->_step==PSSetupCode&&
                self->_selection==home&&[self->_message.stringValue containsString:@"重试"]&&!self->_deviceInfo,
                "expired code clears only the code, preserves the chosen host and account");
            snap(@"lan-expired");NEXT;
        },
        ^BOOL{
            self->_testPairFail=NO;self->_pin.text.stringValue=@"１２３４-０００１";press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Linking&&self->_client);
            VERIFY(self->_testPairCount==2&&self->_testSaved.length==32&&self->_deviceInfo.keyID.length&&
                !self->_online.text.stringValue.length&&!self->_account.text.stringValue.length&&!self->_pin.text.stringValue.length&&
                !self->_verifiedID&&!self->_overrideHost&&!self->_selection,"retry pairs, saves fake registration, clears all entry fields and starts streaming");
            [(PSFixtureSession *)self->_client accept];
            VERIFY(PSLastRoute()==PSRouteUSB&&self->_cover.hidden==NO,"LAN link before video does not overwrite a working USB preference");
            PSFeedTestSession(self->_client.video);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_displayReady&&self->_client.video.decoded>=39);
            VERIFY(self->_cover.hidden&&self->_client.video.hardware&&!self->_client.video.failures,
                "first pairing reaches actual HEVC hardware decoding and presentation of a local test pattern");
            VERIFY(PSLastRoute()==PSRouteLAN&&self->_padClock&&self->_side.hidden&&self->_state==Live,"LAN remembered only after successful video, pad enabled");
            if(capture)[self captureUI:@"lan-play.png"];
            NEXT;
        },
        ^BOOL{
            leave();self->_registration=nil;
            VERIFY(self->_pin.hidden&&self->_online.hidden&&!self->_wake.hidden&&[self->_connect.title isEqual:@"连接 PS5"],
                "saved pairing goes directly to connect");
            snap(@"lan-paired");NEXT;
        },
        ^BOOL{
            home.host=@"192.168.1.9";self->_fixtureHosts=@[other,home];press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Linking&&self->_client);
            VERIFY([((PSFixtureSession *)self->_client).address isEqual:home.host]&&self->_testPairCount==2&&
                self->_registration.length==32&&!self->_testWakeCount,"saved pairing reconnects at changed address without PIN or wake-up");
            enter();leave();
            home.standby=YES;press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Ready&&!self->_searching);
            VERIFY(self->_standbyHint&&[self->_connect.title isEqual:@"唤醒并连接"]&&self->_testWakeCount==0,
                "a normal connect never silently wakes a sleeping PS5");
            snap(@"lan-standby");NEXT;
        },
        ^BOOL{
            press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_wakePending);
            VERIFY(self->_testWakeCount==1&&!self->_client&&self->_state==Reading,"one wake request waits only for the paired console");
            home.standby=NO;NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Linking&&self->_client);
            VERIFY(self->_testWakeCount==1&&[((PSFixtureSession *)self->_client).address isEqual:home.host],
                "wake reconnects once, ignores other consoles and needs no second click");
            enter();leave();
            VERIFY(!self->_standbyHint&&[self->_connect.title isEqual:@"连接 PS5"]&&[self->_wake.title isEqual:@"唤醒并连接"],
                "previously woken console stops showing stale standby instructions after disconnect");
            home.standby=YES;count=sessionStarts;press(self->_wake);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_wakePending);
            press(self->_connect);home.standby=NO;NEXT;
        },
        ^BOOL{
            VERIFY(self->_state==Ready&&!self->_wakePending&&!self->_client&&self->_testWakeCount==2&&count==sessionStarts,
                "cancelled wake cannot launch a late session");
            self->_registration=nil;self->_deviceInfo=nil;[self resetConnectionFields];[self setState:Ready];
            self->_fixtureHosts=@[home];press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_step==PSSetupAccount);
            press(self->_lookup);self->_account.text.stringValue=@"1";press(self->_connect);
            self->_selectionTime-=120;self->_fixtureHosts=@[other];self->_pin.text.stringValue=@"1111-1111";press(self->_connect);
            NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Ready&&!self->_searching);
            VERIFY(!self->_selection&&self->_step==PSSetupFind&&self->_testPairCount==2&&[self->_message.stringValue containsString:@"其他"],
               "re-discovery after a delay cannot pair a different console");
            self->_testSaveOK=NO;self->_testSaved=nil;[self acceptManualAddress:home.host];
            if(!self->_directID)press(self->_lookup);
            self->_account.text.stringValue=@"1";press(self->_connect);
            self->_pin.text.stringValue=@"1234-5678";press(self->_connect);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Linking&&self->_client);
            enter();
            VERIFY(self->_couldNotSave&&!self->_testSaved&&!self->_deviceInfo.keyID&&self->_registration.length==32&&
                [self->_warn containsString:@"钥匙串"],"save failure still connects and explains the temporary pairing");
            leave();
            VERIFY([self->_remembered.stringValue containsString:@"仅在本次"]&&self->_pin.hidden,"temporary pairing accurately described after stopping");
            self->_deviceInfo=nil;self->_registration=nil;self->_couldNotSave=NO;
            [self resetConnectionFields];[self setState:Ready];[self acceptManualAddress:home.host];
            press(self->_lookup);self->_account.text.stringValue=@"1";press(self->_connect);
            self->_save.state=NSControlStateValueOff;self->_testSaveOK=YES;
            self->_pin.text.stringValue=@"0000 1111";[self fieldEnter:self->_pin.text];
            [self cancel];NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Ready&&!self->_pending);
            VERIFY(!self->_deviceInfo&&!self->_testSaved&&!self->_client&&self->_overrideHost.length&&self->_step==PSSetupCode,
                "cancelled pairing cannot create a saved record and manual retry retains its chosen address");
            self->_pin.text.stringValue=@"0000 1111";[self fieldEnter:self->_pin.text];NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Linking&&self->_client);
            VERIFY(!self->_testSaved&&!self->_deviceInfo.keyID&&!self->_couldNotSave&&self->_registration.length==32,
                "unchecking save keeps registration in memory with no Keychain access");
            self->_client.event(PSLoginRequired,@"主机用户设置了登录码。");
            VERIFY(self->_loginSheet&&[self->_loginAlert.accessoryView isKindOfClass:NSSecureTextField.class]&&
                [self->_loginAlert.informativeText containsString:@"4 位"]&&[self->_loginAlert.informativeText containsString:@"8 位"],
                "separate console login has secure input and explains the difference between both codes");
            [self->_win endSheet:self->_win.attachedSheet returnCode:NSAlertSecondButtonReturn];NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Stopping);
            PSFixtureSession *session=(PSFixtureSession *)self->_client;
            VERIFY(!session.logins&&session.stops==1,"cancelled login never sends any digits");[session end];
            self->_fixtureHosts=@[home];home.standby=YES;self->_testWakeSuccess=NO;
            press(self->_wake);NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Ready&&!self->_searching);
            VERIFY(!self->_wakePending&&!self->_client&&[self->_message.stringValue containsString:@"未能发送"],
                "failed wake provides a manual power-on recovery");
            self->_testWakeSuccess=YES;count=self->_testWakeCount;
            NSMenuItem *shortcut=[[NSMenuItem alloc]initWithTitle:@"" action:@selector(connect:) keyEquivalent:@"o"];
            VERIFY([self validateMenuItem:shortcut]&&[shortcut.title isEqual:@"唤醒并连接"],"menu states that the next action will wake the console");
            [self connect:shortcut];NEXT;
        },
        ^BOOL{
            WAIT_FOR(self->_state==Ready&&!self->_searching&&!self->_wakePending);
            VERIFY(self->_testWakeCount==count+1&&!self->_client&&[self->_message.stringValue containsString:@"未等到主机开机"],
                "bounded standby timeout cannot send repeated wake packets");
            NEXT;
        }
    ];
    [self after:.60 do:^{[self advanceFirstUse:steps index:0 attempt:0];}];
#undef VERIFY
#undef WAIT_FOR
#undef NEXT
}
