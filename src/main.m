#import <AppKit/AppKit.h>
#import <poll.h>
#import <unistd.h>
#import <sys/stat.h>
#import <sys/resource.h>
#import <mach/mach.h>
#import <MetalFX/MetalFX.h>
#import "PSPlayer.h"
#import "PSCard.h"
#import "PSRecentPlayback.h"
#import "PSRemote.h"
#import "PSLookup.h"
#import "PSPad.h"
#import "PSStart.h"
#import "PSViews.inc"
#import "PSStartViews.inc"
#ifdef PSFLOW_UI_TEST
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import "../tests/TestStream.h"
#import "../tests/FixtureSession.h"
#endif

enum {PSCheckStability=4};
typedef NS_ENUM(NSInteger, Stage){Ready,Preview,Pairing,Reading,Linking,Live,Retrying,Stopping,Finding};
@interface PSApp:NSObject <NSApplicationDelegate,NSWindowDelegate,NSTextFieldDelegate,NSMenuDelegate>
@property(nonatomic) int liveCheck,checkSeconds,measureSeconds;
@property(nonatomic) FILE *measureLog;
@end
@implementation PSApp{
    NSWindow *_win;
    TopLeftView *_root,*_bar,*_footer,*_side,*_stage,*_dot,*_pairedCard,*_cover;
    NSTextField *_brand,*_badge,*_padStatus,*_title,*_detail,*_guide,*_message,*_device,*_remembered;
    NSTextField *_stats,*_substats,*_coverText,*_optionsText,*_status,*_statusDetail;
    NSTextField *_originalLabel,*_autoLabel,*_comparisonNote,*_overlayStats;
    PSRateOverlay *_rateOverlay;
    PillButton *_compare,*_cardButton,*_cardAudio;
    PSCard *_card;
    PSCardSound *_cardSound;
    BOOL _usingCard,_soundOn;
    PSRoute _route;
    PSSetupStep _step;
    NSInteger _detectedCards;
    BOOL _routeChosen,_discoveryFailed,_standbyHint,_probeBusy,_deniedVideo,_deniedAudio;
    PSCardIntent _cardIntent;
    TopLeftView *_routeBar;
    PSConnectionMap *_routeMap;
    PSSetupSteps *_steps;
    PSGuideRow *_firstTip,*_secondTip;
    PillButton *_toLAN,*_toUSB,*_secondary,*_back,*_manual,*_networkHelp;
    NSProgressIndicator *_spinner;
    BOOL _wakePending,_couldNotSave,_noticeIsInfo;
    BOOL _comparing;
    NSImageView *_padIcon,*_pairedIcon,*_logo;
    PSField *_online,*_account,*_pin;
    NSTextField *_accountHint,*_notice;
    PSLookup *_lookupClient;
    PSConsole *_selection;
    NSData *_verifiedID;
    NSString *_verifiedName,*_overrideHost;
    double _selectionTime;
    BOOL _directID;
    NSButton *_save;
    PillButton *_help,*_more,*_connect,*_lookup,*_forget,*_wake,*_full,*_demo,*_home,*_mute,*_exit,*_cancelPreview;
    Choices *_resolution,*_frameRate,*_quality;
    NSSlider *_level;
    VideoView *_video;
    PSPlayer *_player;
    NSMenu *_performanceMenu;
    PSRecentPlayback _recent;
    PSPad *_pad;
    PSProfile *_config;
    PSRemote *_client;
    PSPairing *_pending;
    PSConsole *_deviceInfo;
    NSData *_registration;
    Stage _state;
    NSTimer *_statsClock,*_padClock;
    NSUInteger _operation,_tryIndex,_searchID;
    BOOL _fullScreen,_searching,_restricted,_displayReady,_loginSheet,_terminating,_cancelPair,_interrupting;
    double _metricStart,_connectedAt,_lastWarnAt;
    NSString *_warn;
    NSAlert *_loginAlert;
    id _keyMonitor,_activity;
    double _volumeBeforeMute;
    BOOL _checkDone;
    NSUInteger _checkVideo,_checkErrors,_checkSent,_checkShown,_checkSkipped,_checkWarnings;
    uint64_t _checkAudio;
#ifdef PSFLOW_UI_TEST
    NSString *_testDirectory;
    BOOL _fixtureAudioPermission;
    AVAuthorizationStatus _testVideoAccess,_testAudioAccess;
    BOOL _testFirstRun,_testSaveOK,_testPairFail,_testWakeSuccess;
    NSData *_testSaved;
    NSInteger _testUSBCount;
    NSUInteger _testUSBOpens,_testHDMIOpens,_testDiscoveryCount,_testWakeCount,_testPairCount;
    int _testFailure;
    NSArray<PSConsole *> *_fixtureHosts;
    void (^_testResolve)(NSString *);

#endif
}

- (void)menu{
    NSMenu *menu=[NSMenu new];
    for(NSArray *group in @[
        @[@"PSFlow",@[@"关于 PSFlow",@"orderFrontStandardAboutPanel:",@""],@[@"串流设置…",@"settings:",@","],@[],
          @[@"隐藏 PSFlow",@"hide:",@"h"],@[@"退出 PSFlow",@"terminate:",@"q"]],
        @[@"编辑",@[@"撤销",@"undo:",@"z"],@[@"重做",@"redo:",@"Z"],@[],@[@"剪切",@"cut:",@"x"],@[@"复制",@"copy:",@"c"],@[@"粘贴",@"paste:",@"v"],@[@"全选",@"selectAll:",@"a"]],
        @[@"主机",@[@"查找 PS5",@"search:",@"r"],@[@"指定地址…",@"manualAddress:",@""],@[@"连接或断开",@"connect:",@"o"],@[@"唤醒并连接",@"wake:",@""],@[],
          @[@"采集卡直连",@"toggleCard:",@"i"],@[@"发送 PS 键",@"home:",@"p"],@[],
          @[@"静音或恢复",@"mute:",@"u"],
          @[@"调高 PSFlow 音量",@"stepVolume:",[NSString stringWithFormat:@"%C",(unichar)NSUpArrowFunctionKey]],
          @[@"调低 PSFlow 音量",@"stepVolume:",[NSString stringWithFormat:@"%C",(unichar)NSDownArrowFunctionKey]]],
        @[@"显示",@[@"播放或停止演示",@"demo:",@"d"],@[@"插帧对照",@"compare:",@"b"],@[],
          @[@"目标 60 fps",@"selectTarget:",@"1"],@[@"目标 90 fps",@"selectTarget:",@"2"],@[@"目标 120 fps",@"selectTarget:",@"3"],@[],
          @[@"最近一分钟播放统计"],@[],
          @[@"切换全屏",@"fullscreen:",@"f"],@[@"最小化",@"performMiniaturize:",@"m"],@[@"关闭窗口",@"performClose:",@"w"]],
        @[@"帮助",@[@"使用说明与按键表",@"guide:",@"?"],@[@"开源许可",@"licenses:",@""]]
    ]){
        NSMenuItem *root=[NSMenuItem new];root.title=group[0];[menu addItem:root];
        NSMenu *sub=[[NSMenu alloc]initWithTitle:group[0]];root.submenu=sub;
        for(NSUInteger i=1;i<group.count;i++){
            NSArray *row=group[i];
            if(!row.count){[sub addItem:NSMenuItem.separatorItem];continue;}
            if(row.count==1){
                NSMenuItem *parent=[sub addItemWithTitle:row[0] action:NULL keyEquivalent:@""];
                _performanceMenu=[[NSMenu alloc]initWithTitle:row[0]];
                _performanceMenu.delegate=self;_performanceMenu.autoenablesItems=NO;
                [_performanceMenu addItemWithTitle:@"串流或播放离线演示时可查看" action:NULL keyEquivalent:@""].enabled=NO;
                parent.submenu=_performanceMenu;continue;
            }
            SEL action=NSSelectorFromString(row[1]);
            NSMenuItem *mi=[sub addItemWithTitle:row[0] action:action keyEquivalent:row[2]];
            if(action==@selector(selectTarget:))mi.tag=[row[2] integerValue]-1;
            if(action==@selector(stepVolume:))mi.tag=[row[2] characterAtIndex:0]==NSUpArrowFunctionKey?1:-1;
            if([self respondsToSelector:action])mi.target=self;
        }
    }
    NSApp.mainMenu=menu;
}
- (void)menuNeedsUpdate:(NSMenu *)menu{
    if(menu!=_performanceMenu)return;
    [menu removeAllItems];
    BOOL live=_state==Live,playing=live || _state==Preview;
    PSRecentTotals t=PSRecentSummary(&_recent,CACurrentMediaTime());
    NSArray<NSString *> *lines=playing?PSRecentSourceLines(t,live,_usingCard):@[@"串流、采集或播放离线演示时可查看"];
    for(NSString *line in lines){
        NSMenuItem *item=[menu addItemWithTitle:line action:NULL keyEquivalent:@""];
        item.enabled=NO;
    }
    if(!playing || t.seconds<=0)return;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *copy=[menu addItemWithTitle:@"复制本次统计" action:@selector(copyPerformance:) keyEquivalent:@""];
    copy.target=self;copy.representedObject=[lines componentsJoinedByString:@"\n"];
}
- (void)copyPerformance:(NSMenuItem *)sender{
    if(![sender.representedObject isKindOfClass:NSString.class])return;
    NSPasteboard *board=NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:sender.representedObject forType:NSPasteboardTypeString];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item{
    SEL a=item.action;
    if(a==@selector(licenses:)||a==@selector(guide:))return YES;
    if(_win.attachedSheet)return NO;
    if(a==@selector(search:))return _state<=Preview&&!_searching&&!_card;
    if(a==@selector(manualAddress:)||a==@selector(settings:))return _state<=Preview&&!_card&&!_searching;
    if(a==@selector(connect:)){
        item.title=_state==Live?_exit.title:(_connect.title.length?_connect.title:@"连接或断开");
        return !_liveCheck&&!_terminating&&_state!=Stopping;
    }
    if(a==@selector(toggleCard:)){
        item.state=_usingCard?NSControlStateValueOn:NSControlStateValueOff;
        item.title=_card?(_usingCard?(_client?@"切回串流画面":@"停止采集"):@"取消采集"):@"采集卡直连";
        return !_liveCheck&&!_terminating&&!_searching&&(!_restricted||_card)&&(_state<=Preview||_state==Live);
    }
    if(a==@selector(home:))return _state==Live&&_client&&!_liveCheck;
    if(a==@selector(mute:)){
        BOOL solo=_usingCard&&!_client;
        item.title=solo&&!_soundOn?(_cardSound?@"取消采集卡音频":@"启用采集卡声音"):
                     (_config.volume>0?@"静音":@"恢复声音");
        return _state==Live&&(_client||solo)&&!_liveCheck&&!_terminating;
    }
    if(a==@selector(stepVolume:))return _state==Live&&(_client||_soundOn)&&!_liveCheck&&!_terminating;
    if(a==@selector(wake:))return _state<=Preview && _deviceInfo && !_card&&!_searching;
    if(a==@selector(demo:))return _state<=Preview&&!_card&&!_searching;
    if(a==@selector(selectTarget:)){
        item.state=_frameRate.selected==item.tag?NSControlStateValueOn:NSControlStateValueOff;
        return !_liveCheck&&!_terminating&&(_state<=Preview||_state==Live);
    }
    if(a==@selector(compare:)){
        item.state=_comparing?NSControlStateValueOn:NSControlStateValueOff;
        return !_liveCheck&&(_state==Live||_state==Preview);
    }
    if(a==@selector(fullscreen:))return _state==Preview||_state==Live||_fullScreen;
    return YES;
}
- (void)applicationDidFinishLaunching:(NSNotification *)n{
    [self menu];NSApp.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _config=[PSProfile readSettings];

#ifndef PSFLOW_UI_TEST
    _deviceInfo=PSLoadConsole();
    _detectedCards=_liveCheck?0:PSCardUSBCount();
#else
    _testFirstRun=NSProcessInfo.processInfo.environment[@"PSFLOW_FIRST_RUN_TEST"]!=nil;
    _testUSBCount=_detectedCards=_testFirstRun?1:0;
#endif
    _route=_liveCheck?PSRouteLAN:PSInitialRoute(PSLastRoute(),_detectedCards,_deviceInfo!=nil);
    _pad=[PSPad new];
    NSRect visible=NSScreen.mainScreen.visibleFrame;
    CGFloat w=MIN(1256,MAX(974,visible.size.width-50));
    CGFloat fitted=137+round((w-61-MIN(406,MAX(352,floor(w*.324))))*9./16.);
    CGFloat h=MAX(612,MIN(MAX(652,fitted),visible.size.height-46));
    _win=[[NSWindow alloc]initWithContentRect:r(0,0,w,h) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|
           NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable|NSWindowStyleMaskFullSizeContentView
           backing:NSBackingStoreBuffered defer:NO];
    _win.delegate=self;_win.releasedWhenClosed=NO;_win.restorable=NO;
    _win.title=@"PSFlow";_win.titleVisibility=NSWindowTitleHidden;
    _win.titlebarAppearsTransparent=YES;_win.titlebarSeparatorStyle=NSTitlebarSeparatorStyleNone;
    _win.backgroundColor=hex(0x11151c);_win.movableByWindowBackground=YES;
    _win.collectionBehavior=NSWindowCollectionBehaviorFullScreenPrimary;
    _win.minSize=NSMakeSize(974,612);
    _root=[[TopLeftView alloc]initWithFrame:r(0,0,w,h)];_root.wantsLayer=YES;
    _win.contentView=_root;
    [self setupBar];[self setupSurface];[self setupSide];[self setupFooter];
    _player=[[PSPlayer alloc]initWithLayer:(CAMetalLayer *)_video.layer];
    if(!_player || !PSInitializeCore()){
        NSAlert *a=[NSAlert new];a.messageText=@"无法启动 PSFlow";
        a.informativeText=@"请在支持 Metal 的 Apple 芯片 Mac 上运行完整应用。";
        [a runModal];[NSApp terminate:nil];return;
    }
    __weak PSApp *weak=self;
    _pad.send=^(ChiakiControllerState s){PSApp *a=weak; if(a)[a->_client sendState:s];};
    _player.firstFrame=^{[weak firstFrame];};
    _player.report=^(PSReport *s){[weak report:s];};
    _keyMonitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown|NSEventMaskKeyUp handler:^NSEvent *(NSEvent *event){
        return [weak keyboard:event]?nil:event;
    }];
    _statsClock=[NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t){[weak tick];}];
    [self resetConnectionFields];[self setState:Ready];[self refreshChoices];
    [self layout];[_win center];[self updateScreenRate];
    _win.initialFirstResponder=_connect;
#ifdef PSFLOW_UI_TEST
    [self runUITest];
#else
    if(!_liveCheck)[_win makeKeyAndOrderFront:nil];
#endif
    [_player idle];
    [self tick];
    if(_liveCheck)[self startLiveCheck];
}
- (void)setupBar {
    _bar=surface(_root,0x11151c,0);
    _logo=[[NSImageView alloc]initWithFrame:r(77,11,39,39)];
    _logo.image=NSApp.applicationIconImage;
#ifdef PSFLOW_UI_TEST
    _logo.image=[[NSImage alloc]initWithContentsOfFile:@"build/AppIcon.icns"];
#endif
    [_bar addSubview:_logo];
    _brand=label(_bar,@"PSFlow",21,NSFontWeightBold,0xf4f7fc);
    _dot=surface(_bar,0x8894a4,3.5);
    _badge=label(_bar,@"未连接",13,NSFontWeightMedium,0xb7c1cf);
    _padIcon=symbolView(_bar,@"gamecontroller.fill",0x8396a9);
    _padStatus=label(_bar,@"",12,NSFontWeightMedium,0x9fabbc);
    _help=button(_bar,@"使用说明",@"questionmark.circle",self,@selector(guide:));
    _help.toolTip=@"接线、配对、声音和权限问题，以及手柄、键盘按键表";
    _more=button(_bar,@"串流设置",@"slider.horizontal.3",self,@selector(settings:));
    _more.toolTip=@"视频编码、目标码率、断线重连  ⌘,";
    _home=button(_bar,@"PS 键",@"gamecontroller",self,@selector(home:));
    _cardButton=button(_bar,@"采集卡直连",@"cable.connector",self,@selector(toggleCard:));
    _cardAudio=button(_bar,@"启用声音",@"speaker.slash",self,@selector(cardAudio:));
    _exit=button(_bar,@"断开连接",@"xmark",self,@selector(connect:));
    [_exit style:0x3a252c text:0xffadab];
}
- (void)setupSurface {
    _stage=surface(_root,0x07090d,14);
    _video=[VideoView new];_video.wantsLayer=YES;_video.layer.contentsGravity=kCAGravityResizeAspect;
    [_stage addSubview:_video];
    _routeMap=[PSConnectionMap new];[_stage addSubview:_routeMap];
    __weak PSApp *weak=self;_video.onDoubleClick=^{[weak fullscreen:nil];};
    _originalLabel=label(_stage,@"A   未插帧",15,NSFontWeightSemibold,0xd0d8e5);
    _autoLabel=label(_stage,@"B   自动插帧",15,NSFontWeightSemibold,0x76e4d0);
    _comparisonNote=label(_stage,@"",12,NSFontWeightMedium,0xa2b1c3);
    _originalLabel.alignment=_autoLabel.alignment=_comparisonNote.alignment=NSTextAlignmentCenter;
    _rateOverlay=[PSRateOverlay new];_rateOverlay.wantsLayer=YES;
    _rateOverlay.layer.cornerRadius=8;
    _rateOverlay.layer.backgroundColor=[hex(0x101722) colorWithAlphaComponent:.79].CGColor;
    [_stage addSubview:_rateOverlay];
    _overlayStats=label(_rateOverlay,@"",13,NSFontWeightSemibold,0xe7eef7);
    _overlayStats.font=[NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightSemibold];
    _overlayStats.alignment=NSTextAlignmentCenter;
    _cover=surface(_stage,0x101720,0);
    _coverText=bodyLabel(_cover,@"正在连接主机…",16,0xd2dce8);
    _coverText.alignment=NSTextAlignmentCenter;
    _demo=button(_bar,@"离线演示",@"play.circle",self,@selector(demo:));
    [_demo style:0x242932 text:0xe6ebf5];
    _demo.toolTip=@"用本地原创动画体验插帧与超分，不连接主机。⌘D";
}
- (void)setupSide{
    _side=surface(_root,0x1b212b,15);
    _side.layer.borderColor=hex(0x2a323f).CGColor;_side.layer.borderWidth=1;
    _title=label(_side,@"连接 PS5",23,NSFontWeightSemibold,0xf1f5fa);
    _detail=bodyLabel(_side,@"让 Mac 和主机连上同一路由器，在 PS5 上开启远程游玩。",13,0xa7b4c5);
    _online=[[PSField alloc]initIn:_side title:@"PSN 在线 ID" hint:@"输入 PSN 公开昵称" secret:NO];
    _account=[[PSField alloc]initIn:_side title:@"PSN 账号 ID" hint:@"Encoded ID 或数字账号 ID" secret:NO];
    _lookup=button(_side,@"已有账号 ID",@"arrow.left.arrow.right",self,@selector(switchAccount:));linkStyle(_lookup);
    _accountHint=bodyLabel(_side,@"",12,0xa2b2c6);
    _notice=bodyLabel(_side,@"",12,0xa2b2c6);
    _pin=[[PSField alloc]initIn:_side title:@"8 位配对码" hint:@"输入主机上显示的数字" secret:YES];
    for(PSField *f in @[_online,_account,_pin]){f.text.delegate=self;f.text.target=self;f.text.action=@selector(fieldEnter:);}
    _online.text.nextKeyView=_account.text.nextKeyView=_pin.text;
    _guide=bodyLabel(_side,@"PS5 设定 → 系统 → 远程游玩 → 配对设备",12,0x9eacbd);
    _save=[NSButton checkboxWithTitle:@"在 Mac 钥匙串中记住配对" target:nil action:NULL];_save.font=font(12.5,NSFontWeightRegular);
    _save.state=NSControlStateValueOn;[_side addSubview:_save];
    _connect=button(_side,@"配对并连接",@"arrow.right",self,@selector(connect:));primary(_connect);
    _message=bodyLabel(_side,@"",12.5,0xa4b3c0);_message.alignment=NSTextAlignmentCenter;
    _pairedCard=surface(_side,0x111923,11);_pairedIcon=symbolView(_pairedCard,@"gamecontroller.fill",0x74dece);
    _device=label(_pairedCard,@"PlayStation 5",16,NSFontWeightSemibold,0xe8f5f5);
    _remembered=label(_pairedCard,@"已配对",12,NSFontWeightRegular,0x91a4b9);
    _wake=button(_side,@"唤醒待机主机",@"power",self,@selector(wake:));
    _forget=button(_side,@"移除此配对",nil,self,@selector(forget:));[_forget style:0x1b212b text:0xf8a5a2];
    _status=label(_side,@"",17,NSFontWeightSemibold,0x79e4d4);
    _statusDetail=bodyLabel(_side,@"",13,0xadbaca);
    [self setupConnections];
}
- (void)setupFooter{
    _footer=surface(_root,0x11151c,0);
    _stats=label(_footer,@"",14,NSFontWeightSemibold,0xe7eef7);
    _stats.font=[NSFont monospacedDigitSystemFontOfSize:14 weight:NSFontWeightSemibold];
    _substats=label(_footer,@"",12,NSFontWeightRegular,0x96a5b6);
    _stats.toolTip=@"最近一秒实际显示的画面数，包含补帧和重复画面。";
    _compare=button(_footer,@"插帧对照",@"rectangle.split.2x1",self,@selector(compare:));
    _compare.toolTip=@"左侧保留原帧，右侧自动补帧。帧率只统计右侧。  ⌘B";
    // The advanced controls live only in the settings sheet, never under
    // the video, including when switching sources or entering comparison.
    _resolution=[[Choices alloc]initWithParent:nil title:@"串流分辨率" values:@[@"720p",@"1080p"]];
    _frameRate=[[Choices alloc]initWithParent:_footer title:@"目标帧率" values:@[@"60",@"90",@"120"]];
    _frameRate.horizontal=YES;
    _quality=[[Choices alloc]initWithParent:nil title:@"MetalFX 空间超分" values:@[@"关闭",@"1440p",@"4K"]];
    __weak PSApp *weak=self;
    _frameRate.changed=^{[weak choiceChanged:1];};
    _resolution.toolTip=@"主机请求的输入分辨率，连接前可设置。";
    _quality.toolTip=@"在本机按目标分辨率放大。4K 表示渲染尺寸，屏幕实际清晰度取决于显示器。";
    _full=button(_footer,@"",@"arrow.up.left.and.arrow.down.right",self,@selector(fullscreen:));
    _full.accessibilityLabel=@"全屏";_full.toolTip=@"双击画面或 ⌘F 进入全屏，Esc 退出";
    _mute=button(_footer,@"",_config.volume>0?@"speaker.wave.2":@"speaker.slash",self,@selector(mute:));_mute.accessibilityLabel=@"静音";
    _mute.toolTip=@"切换声音  ⌘U";
    _level=[NSSlider sliderWithValue:_config.volume minValue:0 maxValue:1 target:self action:@selector(volume:)];
    _level.accessibilityLabel=@"PSFlow 音量";_level.toolTip=@"调节 PSFlow 音量  ⌘↑ / ⌘↓";[_footer addSubview:_level];
    _optionsText=label(_footer,@"",12,NSFontWeightMedium,0x8395aa);
    _optionsText.alignment=NSTextAlignmentRight;
    _cancelPreview=button(_footer,@"停止演示",@"stop.fill",self,@selector(demo:));
}


- (void)layout{
    if(!_footer)return;
    CGFloat w=_root.bounds.size.width,h=_root.bounds.size.height;
    BOOL live=(_state==Live);
    _bar.hidden=_footer.hidden=_fullScreen;_side.hidden=live||_fullScreen||_comparing;
    BOOL canEnter=!_side.hidden&&_state<=Preview&&!_searching&&!_card;
    NSString *equivalent=canEnter?@"\r":@"";
    if(![_connect.keyEquivalent isEqual:equivalent])_connect.keyEquivalent=equivalent;
    if(_win.defaultButtonCell!=(canEnter?_connect.cell:nil))_win.defaultButtonCell=canEnter?_connect.cell:nil;
    _root.layer.backgroundColor=hex(_fullScreen?0:0x11151c).CGColor;
    CGFloat top=_fullScreen?0:65,foot=_fullScreen?0:72;
    CGFloat side=MIN(406,MAX(352,floor(w*.324)));
    CGFloat margin=_fullScreen?0:21;
    CGFloat areaW=w-2*margin-(_side.hidden?0:side+19),areaH=h-top-foot;
    _bar.frame=r(0,0,w,64);
    _brand.frame=r(119,16,84,31);_dot.frame=r(211,27,7,7);
    _home.frame=r(w-242,14,106,34);_more.frame=_exit.frame=r(w-127,14,106,34);
    BOOL simpleUSB=_route==PSRouteUSB&&_state==Ready;
    _help.frame=simpleUSB?_more.frame:_home.frame;
    CGFloat nameW=MIN(116,MAX(40,ceil(_padStatus.intrinsicContentSize.width)+8));
    _padStatus.frame=r(w-264-nameW,21,nameW,23);_padIcon.frame=r(w-290-nameW,22,20,18);
    _cardButton.frame=r(NSMinX(_padIcon.frame)-131,14,117,34);_cardAudio.frame=_home.frame;
    _badge.frame=r(228,20,NSMinX(_cardButton.frame)-240,25);
    if(_cardButton.hidden)_badge.frame=r(228,20,NSMinX(_padIcon.frame)-240,25);
    _demo.frame=r(w-(simpleUSB?242:357),14,106,34);
    if(_state==Ready)_badge.frame=r(228,20,w-604,25);
    _stage.frame=r(margin,top,areaW,areaH);_stage.layer.cornerRadius=_fullScreen?0:14;
    CGFloat aspect=_comparing?32./9.:16./9.;
    CGFloat vw=_state==Ready?MAX(areaW,areaH*aspect):MIN(areaW,MAX(1,areaH-(_comparing?84:0))*aspect);
    if(_comparing)vw=2*floor(vw/2);
    CGFloat vh=vw/aspect, vy=(areaH-vh)/2;
    _video.frame=r((areaW-vw)/2,vy,vw,vh);
    _originalLabel.hidden=_autoLabel.hidden=_comparisonNote.hidden=!_comparing;
    if(_comparing){
        CGFloat start=NSMinX(_video.frame),mid=NSMidX(_video.frame);
        _originalLabel.frame=r(start,vy-35,vw/2,24);
        _autoLabel.frame=r(mid,vy-35,vw/2,24);
        _comparisonNote.frame=r(start,NSMaxY(_video.frame)+11,vw,21);
    }
    _rateOverlay.hidden=!_fullScreen||!(live||_state==Preview);
    // In A/B mode use the black band between the two headings. In single
    // view prefer the letterbox if there is enough room.
    _rateOverlay.frame=_comparing?r((areaW-92)/2,vy-39,92,30):
        r(areaW-106,vy>=35?(vy-30)/2:12,92,30);
    _overlayStats.frame=r(4,4,84,22);
    _cover.frame=_stage.bounds;_coverText.frame=r(18,areaH/2-14,areaW-36,64);
    _routeMap.hidden=_state!=Ready;
    _routeMap.frame=r(0,areaH-202,areaW,202);
    _footer.frame=r(margin,h-foot,areaW,foot);
    _full.frame=r(areaW-38,20,38,32); _cancelPreview.frame=r(areaW-152,20,106,32);
    _mute.frame=r(areaW-208,20,36,32);_level.frame=r(areaW-164,25,112,22);
    _compare.hidden=_liveCheck||!(live||_state==Preview);
    _compare.frame=r(areaW-(live?326:270),20,108,32);
    BOOL playing=live||_state==Preview;
    CGFloat width=playing?MIN(286,NSMinX(_compare.frame)-110):288;
    CGFloat xRate=playing?MIN(round((areaW-width)/2),NSMinX(_compare.frame)-width-16):0;
    _frameRate.hidden=!playing&&_state!=Ready;
    _frameRate.frame=r(xRate,17,width,38);
    _stats.hidden=_substats.hidden=_state==Ready;
    BOOL compact=playing&&!_substats.stringValue.length;
    CGFloat statusWidth=playing?xRate-9:areaW-54;
    _stats.frame=r(1,compact?23:12,statusWidth,26);
    _substats.frame=r(1,39,statusWidth,21);
    _optionsText.frame=r(areaW-234,24,232,23);
    _optionsText.hidden=_state!=Ready||areaW<540;
    _full.hidden=_state==Ready;
    CGFloat sh=h-65-20,sw=side-44, x=22;
    _side.frame=r(w-21-side,65,side,sh);
    [self layoutConnections:sw x:x height:sh];
}
- (void)windowDidResize:(NSNotification *)notification{[self layout];}
- (void)updateScreenRate{
    int hz=(int)(_win.screen?:NSScreen.mainScreen).maximumFramesPerSecond;
    [_player setDisplayLimit:hz];
    _frameRate.toolTip=[NSString stringWithFormat:@"自动补到所选目标，当前屏幕最高 %d Hz。可在播放中按 ⌘1、⌘2、⌘3 切换。",hz?:60];
}
- (void)windowDidChangeScreen:(NSNotification *)n{[self updateScreenRate];}
- (void)applicationDidChangeScreenParameters:(NSNotification *)n{[self updateScreenRate];}
- (void)windowDidEndLiveResize:(NSNotification *)notification{if(_state==Ready)[_player repaint];}
- (void)windowDidMiniaturize:(NSNotification *)notification{_player.suspended=YES;[_pad releaseAll];}
- (void)windowDidDeminiaturize:(NSNotification *)notification{_player.suspended=NO;[_player repaint];}
- (void)windowWillEnterFullScreen:(NSNotification *)n{_fullScreen=YES;[self layout];}
- (void)windowDidEnterFullScreen:(NSNotification *)n{
    [self layout];[NSCursor setHiddenUntilMouseMoves:YES];
    if(_state!=Preview&&_state!=Live)[_win toggleFullScreen:nil];
}
- (void)windowDidExitFullScreen:(NSNotification *)n{_fullScreen=NO;[self layout];[_player repaint];}
- (void)windowDidFailToEnterFullScreen:(NSWindow *)w{_fullScreen=NO;[self layout];}
- (void)windowDidResignKey:(NSNotification *)n{[_pad releaseAll];}
- (void)applicationDidResignActive:(NSNotification *)n{[_pad releaseAll];}
- (void)applicationDidBecomeActive:(NSNotification *)n{
    if(_side&&_state<=Preview&&!_liveCheck&&!_terminating){
        [self probeUSB:NO];
        if(_route==PSRouteUSB&&!_card)[self refreshStart];
    }else if(_usingCard&&!_client)[self refreshCardControls];
}
- (void)showComparison:(BOOL)enabled {
    if(_comparing==enabled)return;
    _recent=(PSRecentPlayback){0};
    _comparing=enabled;
    [_player setComparisonEnabled:enabled];
    textAction(_compare,enabled?@"退出对照":@"插帧对照",@"rectangle.split.2x1");
    if(enabled)[_compare style:0x193c39 text:0x87efda];
    else [_compare style:0x242932 text:0xe6ebf5];
    _comparisonNote.stringValue=@"两侧共用同一路画面";
    [self layout];
}
- (void)compare:(id)sender{
    if(_win.attachedSheet||_liveCheck||(_state!=Live&&_state!=Preview))return;
    [self showComparison:!_comparing];
}
- (void)fullscreen:(id)sender{
    if(_win.attachedSheet)return;
    if(_fullScreen||_state==Preview||_state==Live)[_win toggleFullScreen:nil];
}
- (BOOL)keyboard:(NSEvent *)e{
    if(!_win.isKeyWindow||_win.attachedSheet||_win!=e.window)return NO;
    BOOL down=e.type==NSEventTypeKeyDown;
    if(e.keyCode==53&&down){
        if(_fullScreen)[self fullscreen:nil];
        else if(_state<=Preview&&_card)[self toggleCard:nil];
        else if(_state<=Preview&&_searching)[self cancelStartSearch];
        else if(_state==Preview)[self demo:nil];
        else if(_state==Ready&&_route==PSRouteLAN&&!_deviceInfo&&_step!=PSSetupFind)[self backStep:nil];
        else if(_state==Finding||_state==Linking||_state==Retrying||_state==Pairing||_state==Reading)[self cancel];
        else return NO;
        return YES;
    }
    if(_state!=Live||!_client||!NSApp.active||_liveCheck)return NO;
    if(down&&(e.modifierFlags&(NSEventModifierFlagCommand|NSEventModifierFlagControl|NSEventModifierFlagOption)))return NO;
    return [_pad key:e.keyCode pressed:down];
}
- (void)startPolling{
    if(_padClock||_liveCheck||!_client)return;
    __weak PSApp *weak=self;
    _padClock=[NSTimer timerWithTimeInterval:1./120. repeats:YES block:^(NSTimer *timer){
        PSApp *s=weak;if(s && s->_win.isKeyWindow && NSApp.active && !s->_win.attachedSheet && s->_state==Live)[s->_pad poll];
    }];
    [[NSRunLoop mainRunLoop]addTimer:_padClock forMode:NSRunLoopCommonModes];
}
- (void)home:(id)sender{if(_state==Live&&_client&&!_liveCheck)[_pad pressHome];}
- (void)volume:(id)sender{
    if(_liveCheck)return;
    _config.volume=(float)_level.doubleValue;_client.audio.volume=_config.volume;
    _cardSound.audio.volume=_config.volume;[_config save];
    textAction(_mute,@"",_config.volume>0?@"speaker.wave.2":@"speaker.slash");
}
- (void)stepVolume:(NSMenuItem *)item{
    if(_state!=Live||_liveCheck||_terminating||(!_client&&!_soundOn)||_win.attachedSheet)return;
    _level.doubleValue=fmin(1.,fmax(0.,_level.doubleValue+(item.tag>0?.05:-.05)));
    [self volume:nil];
}
- (void)mute:(id)sender{
    if(_state!=Live||_liveCheck||_terminating||_win.attachedSheet)return;
    if(_usingCard&&!_client&&!_soundOn){[self cardAudio:sender];return;}
    if(!_client&&!_soundOn)return;
    if(_level.doubleValue>0){_volumeBeforeMute=_level.doubleValue;_level.doubleValue=0;}
    else _level.doubleValue=_volumeBeforeMute>0?_volumeBeforeMute:.8;
    [self volume:nil];
}
- (void)setMessage:(NSString *)message issue:(BOOL)issue{
    _message.stringValue=message?:@"";_message.toolTip=_message.stringValue;
    _message.textColor=hex(issue?0xffbc89:0x98adb9);
}
- (void)resetConnectionFields{
    _online.text.stringValue=_account.text.stringValue=_pin.text.stringValue=@"";
    _verifiedID=nil;_verifiedName=nil;_directID=NO;_overrideHost=nil;_selection=nil;
    _step=PSSetupFind;_discoveryFailed=NO;_standbyHint=NO;
    _device.stringValue=_deviceInfo.name?:@"PS5";
    _remembered.stringValue=_deviceInfo.keyID.length?@"已保存到本机钥匙串":@"本次运行有效";
    [self setMessage:@"" issue:NO];
}
- (void)refreshChoices{
    _resolution.selected=_config.width==1280?0:1;
    _frameRate.selected=(_config.targetFPS-60)/30;
    _quality.selected=_config.output==3840?2:(_config.output==2560?1:0);
    BOOL enabled=(_state<=Preview);
    [_resolution enable:enabled&&!_liveCheck];[_quality enable:(enabled||_state==Live)&&!_liveCheck];
    [_frameRate enable:(enabled||_state==Live)&&!_liveCheck];
    _optionsText.stringValue=@"自动补帧  ·  优先降低操作延迟";
    if(_state==Ready){
        _stats.stringValue=_substats.stringValue=@"";
        _substats.toolTip=nil;
    }
}
- (void)setState:(Stage)next{
    if(_card && next!=_state && !(next==Live&&_usingCard))[self releaseCard];
    BOOL leftLive=_state==Live && next!=Live;
    if(_state!=next)_recent=(PSRecentPlayback){0};
    if(next!=_state&&_comparing)[self showComparison:NO];
    if(_state!=next)_overlayStats.stringValue=@"— FPS";
    _state=next;
    if(leftLive){
        [_padClock invalidate];_padClock=nil;[_pad releaseAll];
        if(_activity){[NSProcessInfo.processInfo endActivity:_activity];_activity=nil;}
    }
    if(next==Live){
        [_win makeFirstResponder:nil];[self startPolling];
        if(!_activity)_activity=[NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated|(_liveCheck?0:NSActivityIdleDisplaySleepDisabled)
                               reason:@"正在显示 PS5 画面"];
    }
    BOOL live=next==Live, ready=next<=Preview, paired=_deviceInfo!=nil;
    BOOL playing=live||next==Preview;
    _stats.font=[NSFont monospacedDigitSystemFontOfSize:playing?17:14 weight:NSFontWeightSemibold];
    _stats.textColor=hex(playing?0x8be5d3:0xe7eef7);
    _status.hidden=_statusDetail.hidden=ready;
    _home.hidden=_level.hidden=_mute.hidden=!live;
    _exit.hidden=!live;_more.hidden=_help.hidden=live;
    textAction(_exit,@"断开连接",@"xmark");
    if(_liveCheck)_home.hidden=_mute.hidden=_level.hidden=YES;
    _more.enabled=ready;_demo.hidden=next!=Ready;_cancelPreview.hidden=next!=Preview;
    _optionsText.hidden=next!=Ready;_full.enabled=ready||live;
    _cover.hidden=(!_restricted && (next==Ready||next==Preview||(live&&_displayReady)));
    _connect.enabled=next!=Stopping;_connect.needsDisplay=YES;
    _badge.stringValue=(@[@"未连接",@"离线演示",@"配对中",@"准备连接",@"连接中",@"局域网直连",@"准备重连",@"正在断开",@"正在查找 PS5"])[next];
    _dot.layer.backgroundColor=hex(live?0x7de9cd:(next==Ready?0x8091a4:0xeeb776)).CGColor;
    if(ready){
        _substats.textColor=hex(0x96a5b6);
        textAction(_connect,paired?@"连接 PS5":@"配对并连接",@"arrow.right");primary(_connect);
        if(next==Preview){_stats.stringValue=@"— FPS";_substats.stringValue=@"";}
    }else{
        textAction(_connect,next==Stopping?@"正在断开":@"取消",nil);
        [_connect style:0x303a47 text:0xe3ebf3];
        _message.stringValue=@"";
        _status.stringValue=(@[@"",@"",@"正在与主机配对",@"正在准备连接",@"正在建立串流",@"已连接",@"正在重新连接",@"正在断开",@"正在查找 PS5"])[next];
        _statusDetail.stringValue=next==Pairing?@"请保持主机的配对页面开启。":(next==Stopping?@"只会结束本次串流。":@"连接完成后将自动显示游戏画面。");
        if(next==Finding)_statusDetail.stringValue=@"正在自动查找局域网里的主机，无需输入地址。";
        _coverText.stringValue=_restricted?@"此内容暂时无法通过远程游玩显示。":(live?@"等待第一帧…":_status.stringValue);
        _stats.stringValue=live?@"— FPS":_status.stringValue;
        _substats.stringValue=live?@"等待主机视频…":@"PS5  ·  局域网";
    }
    if(_fullScreen && !(live||next==Preview))[_win toggleFullScreen:nil];
    [self refreshChoices];[self refreshCardControls];[self refreshStart];[self layout];
}
#include "PSStartUI.inc"
#include "PSCardUI.inc"
- (void)selectTarget:(NSMenuItem *)sender{
    if(sender.tag<0||sender.tag>2||sender.tag==_frameRate.selected||![self validateMenuItem:sender])return;
    _frameRate.selected=sender.tag;[self choiceChanged:1];
}
- (void)choiceChanged:(int)kind{
    if(_liveCheck||_terminating||(_state>Preview&&_state!=Live)||(_state==Live&&kind==0)||kind<0||kind>2){
        [self refreshChoices];return;
    }
    _recent=(PSRecentPlayback){0};
    if(kind==0)_config.width=_resolution.selected?1920:1280;
    else if(kind==1)_config.targetFPS=60+(int)_frameRate.selected*30;
    else _config.output=_quality.selected==2?3840:(_quality.selected==1?2560:0);
    [_config save];
    [self refreshChoices];
    if(_state==Live||_state==Preview)[_player adjust:[self pictureProfile]];
}
- (void)demo:(id)sender{
    if(_state>Preview||_card||_searching||_lookupClient||_win.attachedSheet)return;
    if(_state==Preview){
        [_player idle];[self setState:Ready];return;
    }
    [self setState:Preview];[_player playDemo:_config];
    
}
- (void)firstFrame{
    if(_state!=Live&&_state!=Linking)return;
    if(!_displayReady&&_state==Live&&!_liveCheck&&!_restricted&&(_client||_usingCard)){
        PSRememberRoute(_client?PSRouteLAN:PSRouteUSB);
    }
    _displayReady=YES;_cover.hidden=!_restricted;
}
#include "PSPlaybackMetrics.inc"
- (void)report:(PSReport *)report{
    if(_state!=Live && _state!=Preview)return;
    if(!_liveCheck){
        PSReading r={
            .end=report.endedAt,
            .visible=!!(_win.occlusionState&NSWindowOcclusionStateVisible) && !_restricted &&
                     (_state==Preview || _displayReady),
            .target=report.targetFPS,.cap=report.displayFPS,.height=report.inputHeight,
            .receiveGaps=_usingCard?_card.stats.gaps.n100:(_state==Live?_client.video.inputGaps.n100:0),
            .displayGaps=report.displayGaps.n100,
            .shown=report.shown,.generated=report.generatedShown,.originals=report.originalsShown,.missed=report.missed,
            .originalMS=report.localMS,.detail=report.detail
        };
        PSRecordReading(&_recent,r);
    }
    if(_liveCheck)[self reportLiveCheck:report];
    else if(self.measureSeconds)[self recordPlayback:report];
    NSString *text=!report.submittedOnly&&report.presentedFPS>=0?
        [NSString stringWithFormat:@"%d FPS",report.presentedFPS]:@"— FPS";
    _stats.stringValue=text;_overlayStats.stringValue=text;
    if(_comparing){
        NSString *status=@"两侧共用同一路画面";
        if(report.shown&&!report.submittedOnly){
            status=report.generatedShown?@"右侧已补帧":@"当前直出，两侧相同";
        }
        _comparisonNote.stringValue=[status stringByAppendingString:_fullScreen?@"    ·    ⌘B 退出对照":@""];
    }
    NSString *warning=report.warning;
    BOOL showNotice=_warn.length&&CACurrentMediaTime()-_lastWarnAt<4&&
                    !_restricted&&(!warning.length||!_noticeIsInfo);
    if(showNotice)warning=_warn;
    if( _restricted )warning=@"主机已暂停共享当前内容。";
    if(_state==Live)_client.audio.interpolating=report.interpolating;
    BOOL layoutNeeded=!!_substats.stringValue.length!=!!warning.length;
    _substats.stringValue=warning?:@"";
    _substats.textColor=hex(warning.length&&!(showNotice&&_noticeIsInfo)?0xffbd89:0x9aaec0);
    _substats.toolTip=warning;
    if(layoutNeeded)[self layout];
}
- (void)tick{
    [_player tick];
    [self watchCard];
    if(_state==Ready&&!_liveCheck&&!_card&&!_searching&&!_terminating&&
       (_win.occlusionState&NSWindowOcclusionStateVisible))[self probeUSB:NO];
    NSString *gamepad=(_usingCard&&!_client)?@"手柄连主机":_pad.deviceName;
    if(![_padStatus.stringValue isEqualToString:gamepad]){
        _padStatus.stringValue=gamepad;
        _padIcon.image=[NSImage imageWithSystemSymbolName:[gamepad isEqualToString:@"键盘"]?@"keyboard":@"gamecontroller.fill" accessibilityDescription:nil];
        [self layout];
    }
    if(_state==Live){
        double now=CACurrentMediaTime();
        if(!_displayReady && !_restricted && !_usingCard && now-_connectedAt>8){
            _coverText.stringValue=@"已连接，但尚未显示画面。可断开后切换视频编码再试。";
        }
        if(now-_connectedAt>30)_tryIndex=0;
    }
}


#include "PSStabilityReport.inc"
#include "PSLiveCheck.inc"
#include "PSAccountUI.inc"
#include "PSConnectUI.inc"
- (void)cancel{
    if(_usingCard&&!_client){[self endCard:@"已停止采集" error:NO];return;}
    [self endSearch];_wakePending=NO;_tryIndex=0;_interrupting=YES;
    if(_state==Stopping)return;
    if(_state==Pairing){
        _cancelPair=YES;[_pending cancel];[self setState:Stopping];return;
    }
    if(_client){
        if(_loginSheet&&_win.attachedSheet)[_win endSheet:_win.attachedSheet returnCode:NSAlertSecondButtonReturn];
        [_client stop];[_pad releaseAll];[self setState:Stopping];return;
    }
    _operation++;
    [self finish:@"已取消连接" issue:NO];
}
- (void)finish:(NSString *)reason issue:(BOOL)issue {
    if(_liveCheck&&!_checkDone){
        printf("PSFlow stopped at stage=%ld issue=%d\n",(long)_state,issue);
        [self completeLiveCheck:issue?@"failed":@"cancelled"];
    }
    [self endSearch];_wakePending=NO;
    if(_deviceInfo&&issue&&_route==PSRouteLAN&&(_state==Linking||_state==Live||_state==Finding))_discoveryFailed=YES;
    _restricted=_displayReady=NO;
    _client=nil;_pending=nil;_warn=nil;
    [_player idle];[self setState:Ready];
    if(!_deviceInfo)_pin.text.stringValue=@"";
    [self setMessage:reason issue:issue];
    _substats.textColor=hex(0x96a5b6);
    if(_terminating)[NSApp replyToApplicationShouldTerminate:YES];
}
- (void)registerAt:(NSString *)host account:(NSData *)account pin:(NSString *)pin token:(NSUInteger)token{
    [self setState:Pairing];
    BOOL remember=_save.state==NSControlStateValueOn;
#ifdef PSFLOW_UI_TEST
    _testPairCount++;
    PSFixturePairing *fixture=[PSFixturePairing new];fixture.fail=_testPairFail;_pending=fixture;
#else
    _pending=[PSPairing new];
#endif
    [_pending pairHost:host account:account pin:pin completion:^(PSConsole *device,NSData *reg,NSString *problem){
        if(token!=self->_operation)return;
        self->_pending=nil;
        if(self->_cancelPair||!device||reg.length!=32){
            [self finish:self->_cancelPair?@"已取消配对":(problem?:@"配对失败") issue:!self->_cancelPair];return;
        }
        self->_account.text.stringValue=self->_online.text.stringValue=@"";
        self->_verifiedID=nil;self->_verifiedName=nil;
        self->_registration=reg;self->_deviceInfo=device;self->_couldNotSave=NO;
        if(!remember){
            device.keyID=nil;[self resetConnectionFields];[self start:host token:token];return;
        }
        [self setState:Reading];
        self->_status.stringValue=self->_coverText.stringValue=@"已配对，正在保存";
        self->_statusDetail.stringValue=@"如有提示，请允许 PSFlow 在本机钥匙串保存配对。";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
#ifdef PSFLOW_UI_TEST
            BOOL saved=self->_testSaveOK;
#else
            NSString *err=nil;BOOL saved=PSSaveRegistration(device.keyID,reg,&err);
#endif
            dispatch_async(dispatch_get_main_queue(),^{
                if(self->_deviceInfo!=device){
#ifndef PSFLOW_UI_TEST
                    if(saved)dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{PSDeleteRegistration(device.keyID,NULL);});
#endif
                    return;
                }
#ifdef PSFLOW_UI_TEST
                if(saved)self->_testSaved=[reg copy];
#else
                if(saved)PSRememberConsole(device);
#endif
                if(!saved)device.keyID=nil;
                self->_couldNotSave=!saved;
                [self resetConnectionFields];
                if(token!=self->_operation){[self refreshStart];return;}
                if(!saved&&self->_liveCheck){[self finish:@"配对未写入钥匙串。" issue:YES];return;}
                [self start:host token:token];
            });
        });
    }];
}
- (void)getRegistration:(NSString *)host token:(NSUInteger)token wake:(BOOL)wake{
    [self setState:Reading];
    NSData *cached=_registration;NSString *key=_deviceInfo.keyID;
    if(wake)_status.stringValue=_coverText.stringValue=@"正在唤醒主机";
    if(!cached)_statusDetail.stringValue=@"如有提示，请允许 PSFlow 读取钥匙串中的配对。无需重新输入配对码。";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSString *err=nil;
#ifdef PSFLOW_UI_TEST
        NSData *data=cached?:(key.length?self->_testSaved:nil);
#else
        NSData *data=cached?:PSFetchRegistration(key,&err);
#endif
        dispatch_async(dispatch_get_main_queue(),^{
            if(token!=self->_operation)return;
            if(data.length!=32){[self finish:err?:@"配对信息不可用。请重新配对。" issue:YES];return;}
            self->_registration=data;
            if(wake){
                self->_wakePending=YES;
#ifdef PSFLOW_UI_TEST
                self->_testWakeCount++;
#endif
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
#ifdef PSFLOW_UI_TEST
                    BOOL sent=self->_testWakeSuccess;
#else
                    BOOL sent=PSWake(host,data);
#endif
                    dispatch_async(dispatch_get_main_queue(),^{
                        if(token!=self->_operation||!self->_wakePending||self->_terminating)return;
                        if(!sent){[self finish:@"未能发送唤醒请求。请在 PS5 开机后重试。" issue:YES];return;}
                        self->_status.stringValue=self->_coverText.stringValue=@"正在等待 PS5 开机";
                        self->_statusDetail.stringValue=@"已发送一次唤醒请求。找到这台主机后会自动连接，也可以取消等待。";
                        [self waitForWake:token rounds:18];
                    });
                });
            }else [self start:host token:token];
        });
    });
}
- (void)waitForWake:(NSUInteger)token rounds:(NSUInteger)remaining{
    if(!_wakePending||token!=_operation||_state!=Reading||_terminating||_interrupting)return;
    NSUInteger search=++_searchID;
    PSConsole *expected=_deviceInfo;
    [self discoveryRound:1 token:search paired:expected completion:^(NSArray<PSConsole *> *hosts,NSString *error){
        if(search!=self->_searchID||token!=self->_operation||self->_state!=Reading||
           !self->_wakePending||self->_deviceInfo!=expected||self->_terminating||self->_interrupting)return;
        for(PSConsole *h in PSConsoleCandidates(hosts,expected)){
            if(h.standby)continue;
            self->_wakePending=NO;self->_standbyHint=NO;
            [self start:h.host token:token];return;
        }
        if(remaining<=1||error){
            self->_standbyHint=YES;
            [self finish:error?:@"未等到主机开机。请手动开机后重新检查，或确认待机时允许从网络启动。" issue:YES];return;
        }
#ifdef PSFLOW_UI_TEST
        double pause=.08;
#else
        double pause=.5;
#endif
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(pause*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self waitForWake:token rounds:remaining-1];
        });
    }];
}
- (void)forget:(id)sender{
    if(!_deviceInfo||_state>Preview||_win.attachedSheet)return;
    NSAlert *a=[NSAlert new];a.messageText=@"从这台 Mac 移除配对？";
    a.informativeText=@"将清除 PSFlow 在本机保存的配对信息。再次连接需要新的 8 位配对码。主机上的用户和存档会保留。";
    [a addButtonWithTitle:@"取消"];[a addButtonWithTitle:@"移除"];
    [a beginSheetModalForWindow:_win completionHandler:^(NSModalResponse answer){
        if(answer!=NSAlertSecondButtonReturn)return;
#ifdef PSFLOW_UI_TEST
        self->_testSaved=nil;
#else
        NSString *err=nil;
        if(!PSDeleteRegistration(self->_deviceInfo.keyID,&err)){[self setMessage:err issue:YES];return;}
        PSRememberConsole(nil);
#endif
        self->_registration=nil;self->_deviceInfo=nil;self->_couldNotSave=NO;
        [self resetConnectionFields];[self setState:self->_state];
    }];
}
- (void)reconnect:(NSString *)host token:(NSUInteger)token after:(double)delay detail:(NSString *)detail{
    [self setState:Retrying];
    if(detail.length){
        _statusDetail.stringValue=detail;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if(token==self->_operation&&self->_state==Retrying&&!self->_terminating&&!self->_interrupting)
            [self start:host token:token];
    });
}
- (void)start:(NSString *)host token:(NSUInteger)token{
    if(token!=_operation||_terminating||_interrupting)return;
    _displayReady=NO;_restricted=NO;_warn=nil;_standbyHint=NO;_discoveryFailed=NO;
    if(_liveCheck==PSCheckStability)printf("PSFlow stability connecting saved=%d has_record=%d\n",_deviceInfo.keyID.length>0,_registration.length==32);
    [self setState:Linking];
#ifdef PSFLOW_UI_TEST
    PSRemote *session=[[PSFixtureSession alloc]initWithProfile:_config];
#else
    PSRemote *session=[[PSRemote alloc]initWithProfile:_config];
#endif
    _client=session;
    if(_liveCheck==PSCheckStability)[session.audio enablePlayoutComparison];
    session.video.output=[_player startStream:_config];
    __weak PSRemote *weak=session;
    __weak PSApp *w=self;
    session.event=^(PSConnectionEvent type,NSString *text){
        PSApp *s=w; if(!s||token!=s->_operation||s->_client!=weak||s->_interrupting||s->_state==Stopping)return;
        if(type==PSConnected){
            s->_deviceInfo.host=host;
#ifndef PSFLOW_UI_TEST
            PSRememberConsole(s->_deviceInfo);
#endif
            s->_connectedAt=CACurrentMediaTime();[s setState:Live];
            if(s->_displayReady&&!s->_liveCheck&&!s->_restricted)PSRememberRoute(PSRouteLAN);
            if(s->_couldNotSave)[s cardNotice:@"钥匙串未保存配对，仅本次运行有效。" error:YES];
            if(s->_liveCheck==PSCheckStability){
                printf("PSFlow stability started seconds=%d width=1920 fps=60 bitrate_kbps=%d reconnect=0 mute=1\n",s.checkSeconds,s->_config.effectiveRate);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(s.checkSeconds+15)*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                    PSApp *app=w;
                    if(app&&!app->_checkDone)[app completeLiveCheck:@"report_timeout"];
                });
            }
        }else if(type==PSLoginRequired){
            if(s->_liveCheck){[s completeLiveCheck:@"local_login_required"];return;}
            [s askLogin:text];
        }else if(type==PSRestricted||type==PSResumed){
            s->_restricted=type==PSRestricted;
            s->_coverText.stringValue=text;
            s->_cover.hidden=!s->_restricted && s->_displayReady;
        }else{s->_warn=text;s->_noticeIsInfo=NO;s->_lastWarnAt=CACurrentMediaTime();}
    };
    session.ended=^(NSString *reason,BOOL retry){
        PSApp *s=w;if(!s||token!=s->_operation||s->_client!=weak)return;
        if(s->_loginSheet&&s->_win.attachedSheet)[s->_win endSheet:s->_win.attachedSheet returnCode:NSAlertSecondButtonReturn];
        if(s->_liveCheck==PSCheckStability&&!s->_checkDone){
            printf("PSFlow stability end elapsed=%.3f by_request=%d can_retry=%d state=%ld quit_code=%d\n",
                s->_connectedAt>0?CACurrentMediaTime()-s->_connectedAt:0,s->_interrupting,retry,(long)s->_state,s->_client.quitReasonCode);
        }
        int delay=PSRetryDelay(s->_client.quitReasonCode,s->_state==Linking,retry,s->_tryIndex);
        BOOL canRetry=delay>0&&!s->_loginSheet&&!s->_liveCheck&&!s->_interrupting&&
                      !s->_terminating&&s->_config.reconnect&&s->_registration.length==32;
        s->_client=nil;s->_loginSheet=NO;
        if(s->_usingCard&&!s->_terminating&&!s->_interrupting&&s->_state==Live){
            [s->_padClock invalidate];s->_padClock=nil;[s->_pad releaseAll];
            s->_restricted=NO;s->_cover.hidden=s->_displayReady;
            [s refreshCardControls];
            [s cardNotice:@"串流已断开，采集卡继续显示。手柄需连主机，可单独启用 HDMI 声音。" error:YES];
            return;
        }
        if(canRetry){
            NSUInteger attempt=++s->_tryIndex;
            [s->_player idle];
            NSString *detail=[NSString stringWithFormat:@"%@ %d 秒后将进行第 %lu 次重连，可随时取消。",reason,delay,(unsigned long)attempt];
            [s reconnect:host token:token after:delay detail:detail];return;
        }
        [s finish:reason issue:!s->_interrupting];
    };
    [session connect:host registration:_registration];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,25*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        PSApp *s=w;
        if(s&&s->_client==weak&&s->_state==Linking&&!s->_loginSheet&&token==s->_operation) {
            s->_statusDetail.stringValue=@"主机尚未响应。可取消后检查 PS5 是否已打开，或重新选择主机。";
        }
    });
}
- (void)askLogin:(NSString *)text{
    if(_loginSheet||!_client)return;
    NSAlert *a=[NSAlert new];_loginAlert=a;_loginSheet=YES;
    a.messageText=@"PS5 用户登录码";
    a.informativeText=[text stringByAppendingString:@"\n这是选择玩家时用的 4 位登录码，与 8 位配对码不同。PSFlow 不保存登录码。"];
    NSSecureTextField *field=[[NSSecureTextField alloc]initWithFrame:r(0,0,270,28)];
    field.placeholderString=@"4 位主机登录码";field.font=font(16,NSFontWeightRegular);a.accessoryView=field;
    [a addButtonWithTitle:@"继续"];[a addButtonWithTitle:@"取消"];
    a.window.initialFirstResponder=field;
    __weak PSRemote *user=_client;
    [a beginSheetModalForWindow:_win completionHandler:^(NSModalResponse code){
        self->_loginSheet=NO;self->_loginAlert=nil;
        if(!self->_client||self->_client!=user||self->_interrupting)return;
        if(code!=NSAlertFirstButtonReturn){[self cancel];return;}
        NSString *s=field.stringValue;field.stringValue=@"";
        if(PSPINValid(s,4))[self->_client login:s];else [self askLogin:@"登录码应为 4 位数字。"];
    }];
}


- (void)settings:(id)sender{
    if(_state>Preview||_win.attachedSheet)return;
    NSAlert *a=[NSAlert new];a.messageText=@"串流设置";
    a.informativeText=@"连接参数在下次连接时生效。播放时可以随时切换目标帧率。";
    NSTabView *tabs=[[NSTabView alloc]initWithFrame:r(0,0,410,219)];
    NSTabViewItem *standard=[[NSTabViewItem alloc]initWithIdentifier:@"connection"];
    standard.label=@"连接";
    NSTabViewItem *advanced=[[NSTabViewItem alloc]initWithIdentifier:@"advanced"];
    advanced.label=@"高级";
    TopLeftView *pane=[[TopLeftView alloc]initWithFrame:r(0,0,370,158)];
    label(pane,@"视频编码",13,NSFontWeightMedium,0xd4dfea).frame=r(0,6,100,24);
    NSPopUpButton *encoder=[[NSPopUpButton alloc]initWithFrame:r(106,0,260,31) pullsDown:NO];
    [encoder addItemsWithTitles:@[@"HEVC  /  H.265",@"AVC  /  H.264"]];[encoder selectItemAtIndex:_config.hevc?0:1];[pane addSubview:encoder];
    label(pane,@"目标码率",13,NSFontWeightMedium,0xd4dfea).frame=r(0,47,100,24);
    NSPopUpButton *quality=[[NSPopUpButton alloc]initWithFrame:r(106,41,260,31) pullsDown:NO];
    NSArray *rates=@[@0,@5000,@8000,@10000,@12000,@15000,@20000,@25000,@30000,@40000,@50000];
    for(NSNumber *v in rates) [quality addItemWithTitle:v.intValue?[NSString stringWithFormat:@"%d Mbps",v.intValue/1000]:@"自动  ·  根据分辨率选择"];
    NSUInteger sel=[rates indexOfObject:@(_config.bitrate)];[quality selectItemAtIndex:sel==NSNotFound?0:sel];[pane addSubview:quality];
    NSButton *retry=[NSButton checkboxWithTitle:@"连接暂时失败或中断时自动重试，最多两次" target:nil action:NULL];
    retry.state=_config.reconnect?NSControlStateValueOn:NSControlStateValueOff;
    retry.frame=r(0,84,363,24);[pane addSubview:retry];
    bodyLabel(pane,@"自动档会根据输入尺寸选择码率。主机实际输出会随串流情况变化。",12,0xa1b1c3).frame=r(2,114,366,41);
    TopLeftView *extra=[[TopLeftView alloc]initWithFrame:pane.frame];
    [extra addSubview:_resolution];[extra addSubview:_quality];
    _resolution.frame=r(0,2,362,63);_quality.frame=r(0,77,362,63);
    standard.view=pane;advanced.view=extra;
    [tabs addTabViewItem:standard];[tabs addTabViewItem:advanced];
    [tabs selectTabViewItem:standard];
    a.accessoryView=tabs;[a addButtonWithTitle:@"保存"];[a addButtonWithTitle:@"取消"];
    [a beginSheetModalForWindow:_win completionHandler:^(NSModalResponse answer){
        [self->_resolution removeFromSuperview];[self->_quality removeFromSuperview];
        if(answer!=NSAlertFirstButtonReturn){[self refreshChoices];return;}
        self->_config.width=self->_resolution.selected?1920:1280;
        self->_config.output=self->_quality.selected==2?3840:(self->_quality.selected==1?2560:0);
        self->_config.hevc=encoder.indexOfSelectedItem==0;self->_config.bitrate=[rates[quality.indexOfSelectedItem] intValue];
        self->_config.reconnect=retry.state==NSControlStateValueOn;[self->_config save];[self refreshChoices];
        if(self->_state==Preview){self->_recent=(PSRecentPlayback){0};[self->_player adjust:self->_config];}
    }];
}
- (void)guide:(id)sender{openManual();}
- (void)licenses:(id)sender{
    NSURL *url=[NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"licenses" isDirectory:YES];
    [NSWorkspace.sharedWorkspace openURL:url];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a{return YES;}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender{
    if(_terminating)return NSTerminateNow;
    if(_pending||_client){
        _terminating=YES;[self cancel];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,4*NSEC_PER_SEC),dispatch_get_main_queue(),^{
            if(self->_terminating)[NSApp replyToApplicationShouldTerminate:YES];
        });
        return NSTerminateLater;
    }
    return NSTerminateNow;
}
- (void)applicationWillTerminate:(NSNotification *)n{
    [self releaseCard];
    if(self.measureLog){fclose(self.measureLog);self.measureLog=NULL;}
    if(_activity)[NSProcessInfo.processInfo endActivity:_activity];
    [_lookupClient cancel];[self endSearch];
    if(_keyMonitor)[NSEvent removeMonitor:_keyMonitor];[_statsClock invalidate];[_padClock invalidate];
    _player.suspended=YES;
}
#ifdef PSFLOW_UI_TEST
#include "../tests/UI.inc"
#endif
@end
int main(int argc,const char **argv){
    @autoreleasepool{
        NSApplication *app=[NSApplication sharedApplication];__attribute__((objc_precise_lifetime)) PSApp *controller=[PSApp new];
#ifdef PSFLOW_UI_TEST
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
#else
        if(argc==2 && strcmp(argv[1],"--verify-pair-and-save")==0)controller.liveCheck=1;
        if(argc==2 && strcmp(argv[1],"--verify-saved-connection")==0)controller.liveCheck=2;
        if(argc==2 && strcmp(argv[1],"--verify-saved-native")==0)controller.liveCheck=3;
        if(argc==3 && (!strcmp(argv[1],"--play-metrics")||!strcmp(argv[1],"--play-metrics-local"))){
            controller.measureSeconds=PSStabilityDuration(argv[2]);
            if(!controller.measureSeconds){fprintf(stderr,"Usage: PSFlow --play-metrics 10..10800\n");return 64;}
            if(!strcmp(argv[1],"--play-metrics-local")){
                // LaunchServices does not always forward stdout. Require an
                // explicit opt-in and create a new, owner-only temporary file.
                NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:@"PSFlow-metrics.XXXXXX"];
                char *name=strdup(path.fileSystemRepresentation);
                int fd=name?mkstemp(name):-1;
                free(name);
                if(fd<0)return 73;
                controller.measureLog=fdopen(fd,"w");
                if(!controller.measureLog){close(fd);return 73;}
            }
        }
        if(argc>=2 && strcmp(argv[1],"--verify-stability")==0){
            controller.checkSeconds=argc>3?0:PSStabilityDuration(argc==3?argv[2]:NULL);
            if(!controller.checkSeconds){fprintf(stderr,"Usage: PSFlow --verify-stability [10..10800]\n");return 64;}
            controller.liveCheck=PSCheckStability;
        }
        [app setActivationPolicy:controller.liveCheck?NSApplicationActivationPolicyAccessory:NSApplicationActivationPolicyRegular];
#endif
        app.delegate=controller;[app run];
        (void)controller;
    }
    return 0;
}
