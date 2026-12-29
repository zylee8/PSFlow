// A successful discovery is kept only for this process until the user pairs.
// Launching the app and editing the form do not start any network discovery.
- (void)endSearch{_searching=NO;++_searchID;}
- (void)manualAddress:(id)sender{
    if(_state>Preview||_win.attachedSheet||_searching||_card||_liveCheck)return;
    [self useRoute:PSRouteLAN];
    [self endSearch];
    NSAlert *alert=[NSAlert new];alert.messageText=@"指定主机地址";
    alert.informativeText=@"在 PS5 上打开「设定 → 网络 → 连接状态 → 查看连接状态」，填写其中的 IPv4 地址。仅用于本次连接，留空恢复自动查找。";
    NSTextField *field=[[NSTextField alloc]initWithFrame:r(0,0,326,29)];
    field.placeholderString=@"自动查找";field.stringValue=_overrideHost?:@"";
    alert.accessoryView=field;[alert addButtonWithTitle:@"完成"];[alert addButtonWithTitle:@"取消"];
    alert.window.initialFirstResponder=field;
    [alert beginSheetModalForWindow:_win completionHandler:^(NSModalResponse a){
        if(a!=NSAlertFirstButtonReturn)return;
        NSString *v=PSTrim(field.stringValue);
        if(v.length&&!PSPrivateAddress(v)){[self setMessage:@"地址无效，未更改。请输入局域网 IPv4 地址。" issue:YES];return;}
        [self acceptManualAddress:v];
    }];
}
- (void)acceptManualAddress:(NSString *)v{
    if(_state>Preview||_route!=PSRouteLAN||_searching||(v.length&&!PSPrivateAddress(v)))return;
    _overrideHost=v.length?v:nil;_selection=nil;_discoveryFailed=NO;_standbyHint=NO;
    _pin.text.stringValue=@"";_verifiedID=nil;_verifiedName=nil;
    if(!_deviceInfo)_step=v.length?PSSetupAccount:PSSetupFind;
    [self setMessage:v.length?@"本次连接使用指定地址。":@"已恢复自动查找。" issue:NO];
    [self refreshStart];
    if(v.length&&!_deviceInfo)[_win makeFirstResponder:_directID?_account.text:_online.text];
}
- (void)pickHost:(NSArray<PSConsole *> *)choices done:(void(^)(PSConsole *))done{
    if(choices.count<2){done(choices.firstObject);return;}
    if(_liveCheck){[self completeLiveCheck:@"multiple_consoles"];return;}
    NSAlert *a=[NSAlert new];a.messageText=@"选择要连接的 PS5";
    a.informativeText=@"发现了多台主机，请根据名称和主机标识的末四位确认。";
    NSPopUpButton *p=[[NSPopUpButton alloc]initWithFrame:r(0,0,326,30) pullsDown:NO];
    for(PSConsole *h in choices){
        NSString *suffix=h.identifier.length>=4?[h.identifier substringFromIndex:h.identifier.length-4]:@"";
        [p addItemWithTitle:[NSString stringWithFormat:@"%ld.  %@   %@%@",(long)p.numberOfItems+1,h.name,suffix,h.standby?@"  ·  待机":@""]];
    }
    a.accessoryView=p;[a addButtonWithTitle:@"选择"];[a addButtonWithTitle:@"取消"];
    [a beginSheetModalForWindow:_win completionHandler:^(NSModalResponse answer){
        done(answer==NSAlertFirstButtonReturn&&p.indexOfSelectedItem>=0?choices[p.indexOfSelectedItem]:nil);
    }];
}
- (void)search:(id)sender{
    if(_searching||_state>Preview||_win.attachedSheet||_card||_lookupClient||_liveCheck)return;
    if(_state==Preview)[self demo:nil];
    [self useRoute:PSRouteLAN];
    _step=PSSetupFind;_pin.text.stringValue=@"";_verifiedID=nil;_verifiedName=nil;
    _overrideHost=nil;_selection=nil;
    [self discoverForConnection:NO wake:NO account:nil pin:nil];
}
- (void)discoverForConnection:(BOOL)connecting wake:(BOOL)wake account:(NSData *)account pin:(NSString *)pin{
    _searching=YES;
    NSUInteger search=++_searchID,operation=_operation;
    PSConsole *paired=_deviceInfo;
    PSConsole *expected=paired?:(connecting?_selection:nil);
    if(connecting)[self setState:Finding];
    else {[self setMessage:@"" issue:NO];[self refreshStart];}
    // A delayed or missing broadcast reply is common after waking the console.
    // Retry in the foreground only. Skip later rounds immediately on cancellation.
    NSUInteger rounds=paired?1:6;
    [self discoveryRound:rounds token:search paired:expected completion:^(NSArray<PSConsole *> *hosts,NSString *err){
        if(self->_searchID!=search||self->_operation!=operation)return;
        self->_searching=NO;
        NSArray *choices=PSConsoleCandidates(hosts,expected);
        PSConsole *fallback=connecting&&paired&&!err&&PSCanReuseAddress(hosts,paired)?paired:nil;
        if(self->_liveCheck)printf("PSFlow check: discovery matched=%lu using_saved_address=%d\n",(unsigned long)choices.count,!choices.count&&fallback!=nil);
        if(!choices.count&&fallback)choices=@[fallback];
        if(!choices.count){
            NSString *reason=err?:(hosts.count?@"只发现了其他 PS5，未连接。":@"未找到 PS5。请确认主机已开机，并在「本地网络」中允许 PSFlow。");
            self->_discoveryFailed=YES;
            if(connecting){
                if(!paired){self->_step=PSSetupFind;self->_selection=nil;self->_verifiedID=nil;self->_verifiedName=nil;}
                [self finish:reason issue:YES];
            }else {[self setMessage:reason issue:YES];[self refreshStart];}
            return;
        }
        [self pickHost:choices done:^(PSConsole *selected){
            if(self->_searchID!=search||self->_operation!=operation)return;
            if(!selected){
                if(connecting)[self finish:@"已取消选择" issue:NO];
                else {[self setMessage:@"已取消选择" issue:NO];[self refreshStart];}
                return;
            }
            self->_discoveryFailed=NO;self->_standbyHint=selected.standby&&paired;
            if(!connecting){
                self->_selection=selected;self->_selectionTime=CACurrentMediaTime();
                if(!paired&&selected.standby){
                    self->_selection=nil;
                    [self setMessage:@"已找到待机中的 PS5。首次配对请先开机、选择玩家，再点查找。" issue:YES];
                }else if(!paired){
                    self->_step=PSSetupAccount;
                    [self setMessage:@"" issue:NO];
                }else{
                    [self setMessage:[NSString stringWithFormat:@"已找到 %@%@",selected.name,selected.standby?@"，可以唤醒并连接。":@"。"] issue:NO];
                }
                [self refreshStart];
                if(self->_step==PSSetupAccount)[self->_win makeFirstResponder:self->_directID?self->_account.text:self->_online.text];
                return;
            }
            if(selected.standby&&!wake){
                if(!paired){self->_step=PSSetupFind;self->_verifiedID=nil;self->_verifiedName=nil;}
                [self finish:paired?@"已找到主机。点「唤醒并连接」后会自动等待开机。":@"PS5 正在待机，首次配对请先开机。" issue:!paired];return;
            }
            if(!paired){self->_selection=selected;self->_selectionTime=CACurrentMediaTime();}
            [self openHost:selected.host token:operation wake:wake&&(selected.standby||selected==fallback) account:account pin:pin];
        }];
    }];
}
- (void)discoveryRound:(NSUInteger)rounds token:(NSUInteger)search paired:(PSConsole *)paired
            completion:(void(^)(NSArray<PSConsole *> *,NSString *))done{
    if(_searchID!=search)return;
#ifdef PSFLOW_UI_TEST
    _testDiscoveryCount++;
    NSArray *fixture=[_fixtureHosts copy]?:@[];
#endif
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSString *err=nil;
#ifdef PSFLOW_UI_TEST
        NSArray *hosts=fixture;
#else
        NSArray *hosts=PSDiscover(&err);
#endif
        dispatch_async(dispatch_get_main_queue(),^{
            if(self->_searchID!=search)return;
            if(rounds>1&&!err&&!hosts.count){
                if(self->_state==Finding)self->_statusDetail.stringValue=@"正在等待主机回复。若 macOS 询问权限，请允许访问本地网络。";
                [self discoveryRound:rounds-1 token:search paired:paired completion:done];
            }else done(hosts,err);
        });
    });
}
- (void)connect:(id)sender{
    if(_win.attachedSheet||_terminating)return;
    if(_state>Preview){[self cancel];return;}
    if(_card){[self toggleCard:nil];return;}
    if(_searching){[self cancelStartSearch];return;}
    if(_lookupClient)return;
    BOOL primary=sender==_connect||[sender isKindOfClass:NSMenuItem.class];
    if(primary&&_route==PSRouteUSB){
        [self performUSBAction:[self usbActions].primary];return;
    }
    if(!_liveCheck)[self useRoute:PSRouteLAN];
    if(_deviceInfo&&_standbyHint&&primary){[self wake:nil];return;}
    NSData *account=nil;NSString *pin=nil;
    if(!_deviceInfo){
        if(_step==PSSetupFind){[self search:sender];return;}
        if(_step==PSSetupAccount){
            if(!_directID){[self fetchAccount];return;}
            if(PSAccountBytes(_account.text.stringValue).length!=8){
                [self setMessage:@"请填写有效的数字账号 ID 或 Encoded ID。" issue:YES];
                [_win makeFirstResponder:_account.text];return;
            }
            [self showPairingCode];return;
        }
        account=_directID?PSAccountBytes(_account.text.stringValue):_verifiedID;
        if(account.length!=8||(!_directID&&![_verifiedName isEqual:PSTrim(_online.text.stringValue)])){
            [self backStep:nil];[self setMessage:@"账号信息已变化，请重新确认。" issue:YES];return;
        }
        pin=PSPairingDigits(_pin.text.stringValue);
        if(!PSPINValid(pin,8)){[self setMessage:@"请从主机的「配对设备」页面获取 8 位数字。" issue:YES];[_win makeFirstResponder:_pin.text];return;}
    }
    [self routeWithAccount:account pin:pin wake:NO];
}
- (void)routeWithAccount:(NSData *)account pin:(NSString *)pin wake:(BOOL)wake{
    [self endSearch];_interrupting=NO;_tryIndex=0;_cancelPair=NO;
    _wakePending=NO;_standbyHint=NO;
    [_win makeFirstResponder:nil];_pin.text.stringValue=@"";
    if(_state==Preview)[_player idle];
    NSUInteger token=++_operation;
    NSString *host=_overrideHost;
    if(!host&&_selection&&!_selection.standby&&CACurrentMediaTime()-_selectionTime<60)host=_selection.host;
    if(_deviceInfo){_selection=nil;_overrideHost=nil;}
    if(host.length){[self openHost:host token:token wake:wake account:account pin:pin];return;}
    [self discoverForConnection:YES wake:wake account:account pin:pin];
}
- (void)wake:(id)sender{
    if(!_deviceInfo||_state>Preview||_win.attachedSheet||_card||_searching||_liveCheck)return;
    [self useRoute:PSRouteLAN];
    [self routeWithAccount:nil pin:nil wake:!(_standbyHint&&sender==_wake)];
}
- (void)openHost:(NSString *)host token:(NSUInteger)token wake:(BOOL)wake account:(NSData *)account pin:(NSString *)pin{
    if(token!=_operation)return;
    if(!PSPrivateAddress(host)){[self finish:@"未获取到有效的局域网主机地址。" issue:YES];return;}
#ifdef PSFLOW_UI_TEST
    if(_testResolve){_testResolve(host);return;}
    if(!_testFirstRun){[self finish:@"本地测试完成" issue:NO];return;}
#endif
    if(_deviceInfo){[self getRegistration:host token:token wake:wake];return;}
    if(wake||account.length!=8||!PSPINValid(pin,8)){[self finish:@"缺少配对信息" issue:YES];return;}
    [self registerAt:host account:account pin:pin token:token];
}
