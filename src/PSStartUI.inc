// The connection panel is also the first-run experience. No modal tour.
// Only the focused route exposes fields or requests permissions.
- (void)setupConnections{
    _routeBar=surface(_side,0x10151d,11);
    _toLAN=button(_routeBar,@"局域网串流",@"wifi",self,@selector(changeRoute:));
    _toUSB=button(_routeBar,@"采集卡直连",@"cable.connector",self,@selector(changeRoute:));
    _toLAN.toolTip=@"让 Mac 与 PS5 连接同一路由器，使用远程游玩。";
    _toUSB.toolTip=@"直接读取 HDMI 采集卡，无需打开 OBS。";
    _steps=[PSSetupSteps new];[_side addSubview:_steps];
    _firstTip=[PSGuideRow new];_secondTip=[PSGuideRow new];
    [_side addSubview:_firstTip];[_side addSubview:_secondTip];
    _back=button(_side,@"上一步",@"chevron.left",self,@selector(backStep:));
    _secondary=button(_side,@"仅播放画面",nil,self,@selector(secondAction:));linkStyle(_secondary);
    _manual=button(_side,@"指定地址",nil,self,@selector(manualAddress:));linkStyle(_manual);
    _networkHelp=button(_side,@"本地网络权限",@"arrow.up.forward.square",self,@selector(networkPrivacy:));linkStyle(_networkHelp);
    _spinner=[[NSProgressIndicator alloc]initWithFrame:NSZeroRect];
    _spinner.style=NSProgressIndicatorStyleSpinning;_spinner.controlSize=NSControlSizeSmall;
    _spinner.displayedWhenStopped=NO;[_side addSubview:_spinner];
    _save.title=@"在钥匙串记住配对，下次直接连接";
    _save.toolTip=@"在这台 Mac 的钥匙串保存配对凭据。不会保存账号 ID 或配对码。";
    _message.font=font(12.5,NSFontWeightRegular);
}
- (void)layoutConnections:(CGFloat)sw x:(CGFloat)x height:(CGFloat)sh{
    BOOL usb=_route==PSRouteUSB, known=_deviceInfo!=nil;
    CGFloat air=fmax(0,sh-527),lift=MIN(48,round(air*.19));
    _routeBar.frame=r(x,20,sw,44);
    CGFloat half=floor((sw-12)/2.);
    _toLAN.frame=r(4,4,half,36);_toUSB.frame=r(8+half,4,sw-12-half,36);
    _steps.frame=r(x,83+lift*.4,sw,26);
    CGFloat titleY=(usb||known?86:127)+lift;
    _title.frame=r(x,titleY,sw,34);
    _detail.frame=r(x,titleY+42,sw,44);
    _firstTip.frame=r(x,(usb?245:222)+lift,sw,62);
    _secondTip.frame=r(x,(usb?307:293)+lift+MIN(8,air*.06),sw,62);
    _pairedCard.frame=r(x,172+lift,sw,usb?60:80);
    _pairedIcon.frame=r(15,usb?16:23,31,32);
    _device.frame=r(59,usb?8:16,sw-69,22);_remembered.frame=r(59,usb?31:43,sw-69,20);
    _wake.frame=r(x,273+lift,sw,38);_forget.frame=r(x,323+lift,sw,30);
    CGFloat field=221+lift;
    _account.frame=_online.frame=r(x,field,sw,66);_lookup.frame=r(x+sw-112,field-4,112,24);
    _accountHint.frame=r(x,field+73,sw,39);
    _notice.frame=r(x,field+115,sw,50);
    _pin.frame=r(x,field,sw,66);
    _guide.frame=r(x,field+74,sw,43);
    _save.frame=r(x-2,field+128,sw+4,23);
    _networkHelp.frame=r(x,353+lift,139,32);_manual.frame=r(x+sw-109,353+lift,109,32);
    CGFloat bottom=sh-69;
    if(!_secondary.hidden)bottom-=37;
    _secondary.frame=r(x,bottom+51,sw,31);
    _connect.frame=_back.hidden?r(x,bottom,sw,47):r(x+98,bottom,sw-98,47);
    _back.frame=r(x,bottom,88,47);
    CGFloat messageHeight=usb?50:59;
    _message.frame=r(x,bottom-messageHeight-4,sw,messageHeight);
    _spinner.frame=r(x+3,sh/2-94,18,18);
    _status.frame=r(x,sh/2-63,sw,32);_statusDetail.frame=r(x,sh/2-20,sw,139);
    if(_state>Preview){
        _title.frame=r(x,21,sw,36);_detail.frame=r(x,65,sw,59);
    }else if(_searching||(_card&&!_usingCard)){
        _spinner.frame=r(x+3,86,19,19);
        _title.frame=r(x,129,sw,36);_detail.frame=r(x,177,sw,100);
    }
}
- (AVAuthorizationStatus)videoAccess{
#ifdef PSFLOW_UI_TEST
    return _testVideoAccess;
#else
    return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
#endif
}
- (AVAuthorizationStatus)audioAccess{
#ifdef PSFLOW_UI_TEST
    return _fixtureAudioPermission?AVAuthorizationStatusAuthorized:_testAudioAccess;
#else
    return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
#endif
}
- (PSStartActions)usbActions{
    return PSCardActions(_detectedCards,[self videoAccess],[self audioAccess],PSChosenVideoOnly(),_config.volume<=0);
}
- (void)probeUSB:(BOOL)manual{
    if(_liveCheck||_terminating||_state>Preview||_probeBusy||_card)return;
    _probeBusy=YES;
#ifndef PSFLOW_UI_TEST
    NSInteger count=PSCardUSBCount();
#else
    NSInteger count=_testUSBCount;
#endif
    _probeBusy=NO;
    if(count==_detectedCards&&!manual)return;
    BOOL appeared=_detectedCards!=1&&count==1;
    _detectedCards=count;
    // An attachment may recommend USB only while the user has not made
    // a choice or begun setup. Never steal focus from an account or code.
    if(appeared&&!_routeChosen&&_step==PSSetupFind&&!_searching&&!_lookupClient&&
       !_win.attachedSheet&&_state==Ready&&PSLastRoute()==PSRouteUnset){
        _route=PSRouteUSB;
    }
    if(_route==PSRouteUSB&&!_card){
        [self setMessage:manual&&count==0?@"仍未检测到设备，请检查 USB 数据线和接口。":@"" issue:manual&&count==0];
    }
    if(_route==PSRouteUSB)[self refreshStart];
}
- (void)useRoute:(PSRoute)route{
    if(_state>Preview||_win.attachedSheet||_liveCheck||_terminating)return;
    _routeChosen=YES;
    if(_route==route)return;
    if(_searching)[self endSearch];
    if(_card&&!_usingCard)[self releaseCard];
    [_win makeFirstResponder:nil];
    _route=route;_cardIntent=PSCardResume;
    [self resetConnectionFields];
    [self refreshCardControls];[self refreshStart];
}
- (void)changeRoute:(PillButton *)sender{
    [self useRoute:sender==_toUSB?PSRouteUSB:PSRouteLAN];
}
- (void)backStep:(id)sender{
    if(_deviceInfo||_route!=PSRouteLAN||_state>Preview||_win.attachedSheet||_lookupClient)return;
    if(_searching){[self cancelStartSearch];return;}
    [_win makeFirstResponder:nil];_pin.text.stringValue=@"";
    if(_step==PSSetupCode){
        _step=PSSetupAccount;_verifiedID=nil;_verifiedName=nil;
        [self setMessage:@"" issue:NO];[self refreshStart];
        [_win makeFirstResponder:_directID?_account.text:_online.text];
    }else{
        [self resetConnectionFields];[self refreshStart];
    }
}
- (void)cancelStartSearch{
    if(_state>Preview||!_searching)return;
    [self endSearch];[self setMessage:@"已取消查找。" issue:NO];[self refreshStart];
}
- (void)openPrivacy:(NSString *)key title:(NSString *)title{
    NSString *hint=[NSString stringWithFormat:@"系统设置 → 隐私与安全性 → %@\n允许 PSFlow 后返回重试。",title];
    if(_state==Live)[self cardNotice:@"允许麦克风后，点「启用声音」。" error:NO];
    else [self setMessage:hint issue:NO];
#ifndef PSFLOW_UI_TEST
    NSURL *url=[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?Privacy_" stringByAppendingString:key]];
    if(![NSWorkspace.sharedWorkspace openURL:url]){
        NSURL *fallback=[NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.systempreferences"];
        if(fallback)[NSWorkspace.sharedWorkspace openApplicationAtURL:fallback configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    }
#endif
}
- (void)networkPrivacy:(id)sender{[self openPrivacy:@"LocalNetwork" title:@"本地网络"];}
- (NSString *)labelForUSBAction:(PSStartAction)action{
    switch(action){
        case PSStartVideoAndAudio:return _config.volume>0?@"播放画面和声音":@"恢复声音并播放";
        case PSStartVideo:return @"仅播放画面";
        case PSStartProbe:return @"重新检测采集卡";
        case PSStartCameraSettings:return @"打开相机权限设置";
        case PSStartAudioSettings:return @"打开麦克风权限设置";
        case PSStartNoAction:return @"";
    }
}
- (void)performUSBAction:(PSStartAction)action{
    if(_state>Preview||_route!=PSRouteUSB||_card||_searching||_win.attachedSheet||_terminating)return;
    _routeChosen=YES;
    switch(action){
        case PSStartCameraSettings:[self openPrivacy:@"Camera" title:@"相机"];return;
        case PSStartAudioSettings:[self openPrivacy:@"Microphone" title:@"麦克风"];return;
        case PSStartProbe:[self probeUSB:YES];return;
        case PSStartNoAction:return;
        case PSStartVideo:
        case PSStartVideoAndAudio:
            _cardIntent=action==PSStartVideo?PSCardPictureOnly:PSCardWithSound;
            [self toggleCard:_connect];return;
    }
}
- (void)secondAction:(id)sender{[self performUSBAction:[self usbActions].secondary];}
- (void)refreshUSB{
    PSStartActions actions=[self usbActions];
    BOOL attached=_detectedCards==1;
    BOOL missing=_detectedCards==0,multiple=_detectedCards>1;
    BOOL denied=actions.primary==PSStartCameraSettings;
    BOOL silent=actions.secondary==PSStartAudioSettings;
    if(attached&&((_deniedVideo&&!denied)||(_deniedAudio&&!silent&&!denied)))
        [self setMessage:@"" issue:NO];
    _deniedVideo=denied;_deniedAudio=silent;
    _title.stringValue=denied?@"允许读取画面":(attached?@"采集卡已接入":@"连接采集卡");
    _detail.stringValue=@"无需打开 OBS 或配对账号。手柄直接连到 PS5。";
    _pairedCard.hidden=NO;
    _pairedIcon.image=[NSImage imageWithSystemSymbolName:@"cable.connector" accessibilityDescription:nil];
    _pairedIcon.contentTintColor=hex(attached?0x86ebd4:0xb3c1d1);
    _device.stringValue=@"UGREEN 25173";
    _remembered.stringValue=multiple?@"检测到多张同型号设备":(missing?@"等待 USB 接入":(attached?@"已通过 USB 连接到 Mac":@"开始播放时检查 USB"));
    if(missing||multiple){
        [_firstTip showSymbol:@"cable.connector" title:@"连接 HDMI" note:@"用 HDMI 线连接 PS5 和采集卡的 HDMI IN。"];
        [_secondTip showSymbol:@"laptopcomputer" title:@"用 USB 数据线接入 Mac"
                          note:multiple?@"请只保留要使用的那一张。":@"接好后会自动检测。当前支持绿联 UGREEN 25173。"];
    }else{
        [_firstTip showSymbol:@"video" title:denied?@"需要打开相机权限":@"相机权限用于显示画面"
                         note:denied?@"在「隐私与安全性 → 相机」中允许 PSFlow。":@"只读取采集卡，不会开启 Mac 摄像头。"];
        [_secondTip showSymbol:@"speaker.wave.2" title:silent?@"声音权限已关闭":@"麦克风权限用于播放声音"
                          note:silent?@"可以先看画面，或在设置中允许麦克风权限。":@"只播放 HDMI 声音，不使用 Mac 麦克风。"];
    }
    NSString *icon=denied?@"arrow.up.forward.square":(missing||multiple?@"arrow.clockwise":@"play.fill");
    textAction(_connect,[self labelForUSBAction:actions.primary],icon);
    _secondary.hidden=actions.secondary==PSStartNoAction;
    textAction(_secondary,[self labelForUSBAction:actions.secondary],nil);
    if(!_message.stringValue.length&&attached&&!denied&&!silent)
        [self setMessage:@"若 OBS 正在播放声音，可选「仅播放画面」。" issue:NO];
}
- (void)refreshLAN{
    BOOL known=_deviceInfo!=nil;
    _steps.hidden=known;_steps.step=_step;
    if(known){
        _title.stringValue=_standbyHint?@"PS5 正在待机":@"我的 PS5";
        _detail.stringValue=@"无需再输入配对码。手柄接 Mac，或用键盘。";
        _pairedCard.hidden=_wake.hidden=_forget.hidden=NO;
        _networkHelp.hidden=_manual.hidden=!_discoveryFailed;
        _pairedIcon.image=[NSImage imageWithSystemSymbolName:@"gamecontroller.fill" accessibilityDescription:nil];
        _pairedIcon.contentTintColor=hex(0x81e4d1);
        _device.stringValue=_deviceInfo.name.length?_deviceInfo.name:@"PS5";
        _remembered.stringValue=_deviceInfo.keyID.length?@"配对已保存到本机钥匙串":@"仅在本次运行中有效";
        textAction(_wake,_standbyHint?@"重新检查主机":@"唤醒并连接",_standbyHint?@"arrow.clockwise":@"power");
        textAction(_connect,_standbyHint?@"唤醒并连接":@"连接 PS5",_standbyHint?@"power":@"arrow.right");
        if(!_message.stringValue.length)[self setMessage:@"连接时自动查找已配对的主机。" issue:NO];
        return;
    }
    _back.hidden=_step==PSSetupFind;
    if(_step==PSSetupFind){
        _title.stringValue=_discoveryFailed?@"检查主机连接":@"准备好你的 PS5";
        _detail.stringValue=@"无需采集卡。先在 PS5 上选择玩家，进入主界面。";
        [_firstTip showSymbol:@"wifi" title:@"连接同一个路由器" note:@"Mac 和 PS5 都可以使用网线或 Wi-Fi。"];
        [_secondTip showSymbol:@"gamecontroller" title:@"在 PS5 上开启远程游玩"
                          note:@"设定 → 系统 → 远程游玩 → 启动远程游玩"];
        _networkHelp.hidden=_manual.hidden=!_discoveryFailed;
        textAction(_connect,_discoveryFailed?@"重新查找 PS5":@"查找 PS5",_discoveryFailed?@"arrow.clockwise":@"magnifyingglass");
        if(!_message.stringValue.length)[self setMessage:@"首次查找时，请允许访问「本地网络」。" issue:NO];
    }else if(_step==PSSetupAccount){
        [self refreshAccount];
    }else{
        _title.stringValue=@"输入配对码";
        _detail.stringValue=@"在 PS5 上打开\n设定 → 系统 → 远程游玩 → 配对设备";
        _pin.hidden=_guide.hidden=_save.hidden=NO;
        _guide.stringValue=@"保持配对页面开启。倒计时结束后，\n重新打开「配对设备」即可获取新码。";
        NSString *who=_directID?@"已手动填写账号":_verifiedName;
        NSString *host=_selection.name.length?_selection.name:@"PS5";
        _notice.hidden=YES;
        _save.accessibilityLabel=@"在这台 Mac 的钥匙串记住配对，下次直接连接";
        textAction(_connect,@"配对并连接",@"arrow.right");
        if(!_message.stringValue.length)[self setMessage:[NSString stringWithFormat:@"%@  ·  %@",host,who?:@"账号已确认"] issue:NO];
    }
}
- (void)refreshStart{
    if(!_side)return;
    BOOL ready=_state<=Preview,usb=_route==PSRouteUSB;
    BOOL loading=ready&&(_searching||(_card&&!_usingCard));
    _routeBar.hidden=!ready;
    _padStatus.hidden=_padIcon.hidden=_state==Ready;
    _routeMap.wired=usb;
    [_toUSB style:usb?0x24443f:0x10151d text:usb?0x93f3dd:0xa8b6c7];
    [_toLAN style:usb?0x10151d:0x24443f text:usb?0xa8b6c7:0x93f3dd];
    _toUSB.accessibilityLabel=usb?@"采集卡直连，已选":@"采集卡直连";
    _toLAN.accessibilityLabel=usb?@"局域网串流":@"局域网串流，已选";
    for(NSView *view in @[_steps,_firstTip,_secondTip,_online,_account,_lookup,_accountHint,
                          _notice,_pin,_guide,_save,_pairedCard,_wake,_forget,_manual,_networkHelp,_secondary,_back])
        view.hidden=YES;
    _message.hidden=!ready||loading;
    _demo.enabled=!loading;_more.enabled=ready&&!loading;_more.hidden=_state==Live||(usb&&_state==Ready);
    _spinner.hidden=!loading&&(ready||_state==Live);
    if(_spinner.hidden)[_spinner stopAnimation:nil];else [_spinner startAnimation:nil];
    if(ready){
        _connect.enabled=YES;
        primary(_connect);
        if(loading){
            _title.stringValue=_card?@"正在打开采集卡":@"正在查找 PS5";
            _detail.stringValue=_card?(_cardIntent==PSCardWithSound?
                @"如有提示，请允许访问「相机」。画面准备好后，再按提示启用 HDMI 声音。":
                @"如有提示，请允许访问「相机」。正在等待采集卡传入画面。"):
                @"如有提示，请允许访问「本地网络」。PS5 回复后会自动进入下一步。";
            textAction(_connect,_card?@"取消采集":@"取消查找",@"xmark");
            [_connect style:0x303a47 text:0xe3ebf3];
        }else if(usb)[self refreshUSB];else [self refreshLAN];
        if(_state==Ready)_badge.stringValue=loading?_title.stringValue:(usb?@"HDMI 采集":@"局域网串流");
    }else{
        _title.stringValue=@"连接 PS5";
        _detail.stringValue=@"手柄连到 Mac 即可操作。串流中请保持 PSFlow 窗口在前台。";
    }
    [self layout];
}

