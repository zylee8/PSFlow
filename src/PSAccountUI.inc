// The nickname and verified identifier live only in memory until pairing.
- (void)refreshAccount{
    if(_state>Preview||_deviceInfo||_route!=PSRouteLAN||_step!=PSSetupAccount)return;
    _online.hidden=_directID;_account.hidden=!_directID;
    _lookup.hidden=_accountHint.hidden=_notice.hidden=NO;
    _online.text.nextKeyView=_account.text.nextKeyView=_connect;
    textAction(_lookup,_directID?@"用公开昵称":@"已有账号 ID",@"arrow.left.arrow.right");
    _title.stringValue=_directID?@"使用已有账号 ID":@"确认玩家账号";
    NSString *host=_selection.name.length?_selection.name:@"指定的 PS5";
    NSString *shortName=host.length>22?[[host substringWithRange:[host rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,20)]]stringByAppendingString:@"…"]:host;
    _detail.stringValue=[NSString stringWithFormat:@"%@%@\n%@",_selection?@"已找到 ":@"已选择",shortName,
        _directID?@"请使用当前玩家的账号 ID。":@"请填写 PS5 当前玩家的公开昵称。"];
    _detail.toolTip=[NSString stringWithFormat:@"%@\n%@",host,_directID?@"请使用当前玩家的账号 ID。":@"请填写 PS5 当前玩家的公开昵称。"];
    _accountHint.textColor=hex(0xaabacb);
    _accountHint.stringValue=_directID?@"支持数字账号 ID 或 Chiaki 的 Encoded ID。":
        @"PS5 设定 → 用户和账号 → 账号 → 简介 → 在线 ID";
    _notice.stringValue=_directID?@"手动填写不会使用第三方查询服务。":
        @"点「查询账号」会将公开昵称提交给第三方 psnaccountid.com，网站可能暂存昵称。";
    textAction(_connect,_directID?@"下一步":@"查询账号",@"arrow.right");
    if(!_message.stringValue.length)[self setMessage:_directID?@"请勿输入邮箱或密码。":@"配对需要用账号 ID 确认玩家身份。无需密码。" issue:NO];
}
- (void)switchAccount:(id)sender{
    if(_deviceInfo||_state>Preview||_win.attachedSheet||_route!=PSRouteLAN||_step!=PSSetupAccount)return;
    _directID=!_directID;_verifiedID=nil;_verifiedName=nil;_pin.text.stringValue=@"";
    [self setMessage:@"" issue:NO];[self refreshAccount];
    [_win makeFirstResponder:_directID?_account.text:_online.text];
}
- (void)showPairingCode{
    [_win makeFirstResponder:nil];_pin.text.stringValue=@"";
    _step=PSSetupCode;[self setMessage:@"" issue:NO];[self refreshStart];
    _pin.text.nextKeyView=_save;
    [_win makeFirstResponder:_pin.text];
}
- (void)controlTextDidChange:(NSNotification *)note{
    if(note.object==_online.text){
        if(![_verifiedName isEqual:PSTrim(_online.text.stringValue)]){
            _verifiedName=nil;_verifiedID=nil;
            if(_step==PSSetupCode){_pin.text.stringValue=@"";_step=PSSetupAccount;[self refreshStart];}
        }
        [self setMessage:@"只需公开昵称，请勿输入邮箱或密码。" issue:NO];
    }else if(note.object==_pin.text||note.object==_account.text){
        [self setMessage:@"" issue:NO];
    }
}
- (void)cancelLookup:(id)sender{[_lookupClient cancel];}
- (void)fetchAccount{
    if(_deviceInfo||_state>Preview||_win.attachedSheet||_lookupClient||_directID||
       _route!=PSRouteLAN||_step!=PSSetupAccount||_searching||_card)return;
    NSString *online=PSTrim(_online.text.stringValue);
    if(!PSValidOnlineName(online)){
        [self setMessage:@"请输入以字母开头的 3–16 位 PSN 在线 ID，请勿输入邮箱或密码。" issue:YES];
        [_win makeFirstResponder:_online.text];return;
    }
    [_win makeFirstResponder:nil];[self endSearch];
    _lookupClient=[PSLookup new];
#if defined(PSFLOW_UI_TEST) && defined(PSFLOW_LOOKUP_TEST)
    _lookupClient.testPage=@"<main id='psn-account-id-tool'><form><input type='text' id='psn-tool-username'><button type='submit'>Lookup</button></form><code data-value='accountId'></code><code data-value='base64AccountId'></code></main>"
    "<script>document.querySelector('form').addEventListener('submit',e=>{e.preventDefault();let tags=document.querySelectorAll('code');tags[0].innerText='1';tags[1].innerText='AQAAAAAAAAA=';});</script>";
#endif
    // Keep the external lookup in a non-persistent WebKit instance. The only
    // editable controls shown during setup are native PSFlow controls.
    NSWindow *sheet=[[NSWindow alloc]initWithContentRect:r(0,0,462,161) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    sheet.restorable=NO;sheet.releasedWhenClosed=NO;sheet.titleVisibility=NSWindowTitleHidden;
    sheet.titlebarAppearsTransparent=YES;
    TopLeftView *root=[[TopLeftView alloc]initWithFrame:r(0,0,462,161)];sheet.contentView=root;
    [root setWantsLayer:YES];root.layer.backgroundColor=hex(0x171e29).CGColor;
    NSProgressIndicator *busy=[[NSProgressIndicator alloc]initWithFrame:r(22,22,21,21)];
    busy.style=NSProgressIndicatorStyleSpinning;[root addSubview:busy];[busy startAnimation:nil];
    label(root,@"正在查询账号 ID",17,NSFontWeightSemibold,0xf0f5fc).frame=r(54,18,364,26);
    bodyLabel(root,@"正在通过 psnaccountid.com 查询公开昵称。\n完成后会自动进入配对步骤，不需要登录。",13,0xb4c4d5).frame=r(22,57,420,45);
    PillButton *stop=button(root,@"取消查询",nil,self,@selector(cancelLookup:));stop.frame=r(339,108,102,34);stop.keyEquivalent=@"\e";
    sheet.initialFirstResponder=stop;
    [_win beginSheet:sheet completionHandler:nil];
    __weak PSApp *owner=self;
    __weak PSLookup *current=_lookupClient;
    [_lookupClient start:online completion:^(NSData *account,NSString *issue){
        PSApp *s=owner;if(!s||s->_lookupClient!=current)return;
        [busy stopAnimation:nil];
        if(s->_win.attachedSheet==sheet)[s->_win endSheet:sheet];
        s->_lookupClient=nil;
        if(s->_deviceInfo||s->_directID||s->_state>Preview||s->_step!=PSSetupAccount||s->_route!=PSRouteLAN||
           ![online isEqual:PSTrim(s->_online.text.stringValue)])return;
        if(account.length==8){
            s->_verifiedID=[account copy];s->_verifiedName=online;[s showPairingCode];
        }else{
            [s setMessage:issue?:@"已取消账号查询。" issue:issue.length!=0];
            [s->_win makeFirstResponder:s->_online.text];
        }
    }];
}
- (void)controlTextDidBeginEditing:(NSNotification *)note{
    for(PSField *f in @[_online,_account,_pin])[f highlight:f.text==note.object];
}
- (void)controlTextDidEndEditing:(NSNotification *)note{
    for(PSField *f in @[_online,_account,_pin])[f highlight:NO];
}
- (void)fieldEnter:(NSTextField *)sender{
    if((sender==_pin.text&&_step!=PSSetupCode)||(sender!=_pin.text&&_step!=PSSetupAccount))return;
    [self connect:sender];
}
