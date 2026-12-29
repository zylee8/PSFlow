#import "PSRemote.h"
#import <chiaki/session.h>
#import <chiaki/opusdecoder.h>
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>
#import <sys/socket.h>
#import "PSReceive.h"

int PSRetryDelay(int reason,BOOL opening,BOOL lostLiveSession,NSUInteger previousAttempts){
    if(previousAttempts>=2 || (!opening && !lostLiveSession))return 0;
    switch(reason){
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_CONNECTION_REFUSED:
        case CHIAKI_QUIT_REASON_CTRL_CONNECTION_REFUSED:
            if(!opening)return 0;
            break;
        case CHIAKI_QUIT_REASON_CTRL_CONNECT_FAILED:
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_UNKNOWN:
            break;
        case CHIAKI_QUIT_REASON_CTRL_UNKNOWN:
            if(!lostLiveSession)return 0;
            break;
        default:
            // In-use, registration errors, explicit remote shutdown, stop,
            // and ambiguous session-request failures require a user decision.
            return 0;
    }
    return previousAttempts?5:2;
}

static NSString *QuitText(ChiakiQuitReason reason) {
    switch(reason) {
        case CHIAKI_QUIT_REASON_STOPPED: return @"已断开连接";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_CONNECTION_REFUSED:
        case CHIAKI_QUIT_REASON_CTRL_CONNECTION_REFUSED:
            return @"主机拒绝连接。请在 PS5 选择玩家、进入主界面，并确认已开启远程游玩。";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_IN_USE:
            return @"远程游玩已被占用，请先结束另一台设备的串流。";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_CRASH: return @"主机的远程游玩服务意外退出。";
        case CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_VERSION_MISMATCH: return @"主机和客户端的远程游玩版本不兼容。";
        case CHIAKI_QUIT_REASON_PSN_REGIST_FAILED: return @"配对已失效。请点「移除此配对」后重新配对。";
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_SHUTDOWN: return @"主机已关闭或进入待机。";
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_DISCONNECTED: return @"主机已结束串流。";
        case CHIAKI_QUIT_REASON_STREAM_CONNECTION_UNKNOWN: return @"视频连接中断。";
        case CHIAKI_QUIT_REASON_CTRL_UNKNOWN:
        case CHIAKI_QUIT_REASON_CTRL_CONNECT_FAILED: return @"未能建立控制通道，请检查主机地址和配对状态。";
        default:return @"无法建立会话。请确认主机已开机、地址正确且允许本地网络访问。";
    }
}

@implementation PSRemote{
    PSProfile *_settings;
    ChiakiSession _session;
    ChiakiLog _log;
    ChiakiOpusDecoder _opus;
    dispatch_queue_t _control;
    BOOL _live,_begun,_ending;
    BOOL _requestedStop;
    NSString *_host;
    atomic_bool _connectedFlag,_stopped,_blocked,_everConnected;
    atomic_ulong _missing,_recovered,_bytes;
    atomic_int _quitCode,_receiveCapacity;
    atomic_ulong _requests;
    PSRecovery _recovery;
}
- (instancetype)initWithProfile:(PSProfile *)profile {
    if(!(self=[super init]))return nil;
    _settings=[profile copy];[_settings normalize];
    _audio=[PSAudio new];_audio.volume=_settings.volume;
    _video=[[PSDecoder alloc]initWithHEVC:_settings.hevc fps:60];
    _control=dispatch_queue_create("local.psflow.session",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0));
    __weak PSRemote *weak=self;
    _video.onFailure=^(OSStatus status){
        PSRemote *owner=weak;
        if(!owner)return;
        atomic_store(&owner->_recovery.decoderError,true);
        NSUInteger count=owner.video.failures;
        if(count==1 || count%30==0)
            [owner notify:PSVideoWarning text:[NSString stringWithFormat:@"视频解码异常（%d），正在等待下一幅完整画面。",(int)status]];
    };
    _audio.failure=^(OSStatus status){
        [weak notify:PSAudioWarning text:[NSString stringWithFormat:@"声音输出未能启动（%d）。",(int)status]];
    };
    return self;
}
- (NSUInteger)requestedKeyframes{return atomic_load(&_requests);}
- (int)receiveBufferBytes{return atomic_load(&_receiveCapacity);}
- (NSUInteger)missingFrames{return atomic_load(&_missing);}
- (NSUInteger)recoveredFrames{return atomic_load(&_recovered);}
- (NSUInteger)inputBytes{return atomic_load(&_bytes);}
- (int)quitReasonCode{return atomic_load(&_quitCode);}
- (BOOL)connected{return atomic_load(&_connectedFlag);}
- (void)notify:(PSConnectionEvent)kind text:(NSString *)detail{
    dispatch_async(dispatch_get_main_queue(),^{
        if(!atomic_load(&self->_stopped) && self.event)self.event(kind,detail);
    });
}
static void SessionEvent(ChiakiEvent *e,void *user) {
    @autoreleasepool {
        PSRemote *client=(__bridge PSRemote *)user;
        switch(e->type) {
            case CHIAKI_EVENT_CONNECTED:
                // Only this session's connected UDP socket is touched.
                atomic_store(&client->_receiveCapacity,PSConfigureVideoSocket(client->_session.stream_connection.takion.sock));
                atomic_store(&client->_connectedFlag,true);atomic_store(&client->_everConnected,true);
                [client notify:PSConnected text:@"已连接 PS5，等待视频…"];break;
            case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
                [client notify:PSLoginRequired text:e->login_pin_request.pin_incorrect?@"主机登录码不正确。请在本机重新输入。":@"主机用户设置了登录码，请在本机输入 4 位数字。"];break;
            case CHIAKI_EVENT_QUIT:
                atomic_store(&client->_quitCode,e->quit.reason);
                atomic_store(&client->_connectedFlag,false);break;
            default: break;
        }
    }
}
static void ContentRestriction(void *user,bool restricted){
    @autoreleasepool{
        PSRemote *client=(__bridge PSRemote *)user;
        atomic_store(&client->_blocked,restricted);
        client.audio.suspended=restricted;
        [client notify:restricted?PSRestricted:PSResumed text:restricted?@"主机已暂停分享此画面。返回支持远程游玩的内容后会自动恢复。":@"正在恢复画面…"];
    }
}
static void AudioConfig(uint32_t c,uint32_t rate,void *ctx){
    @autoreleasepool{[((__bridge PSRemote *)ctx)->_audio prepareChannels:c rate:rate];}
}
// Both AV callbacks execute on the live receiver thread. Send the standard
// keyframe request there only, never from a delayed block after session_join.
static void CheckRecovery(PSRemote *client,double now,bool picture,bool damagedReference){
    if(!atomic_load(&client->_connectedFlag)||atomic_load(&client->_blocked)||atomic_load(&client->_stopped))return;
    if(PSNeedKeyframe(&client->_recovery,now,picture,damagedReference) &&
       chiaki_session_request_idr(&client->_session)==CHIAKI_ERR_SUCCESS)atomic_fetch_add(&client->_requests,1);
}
static void AudioFrame(int16_t *pcm,size_t n,void *ctx){
    PSRemote *client=(__bridge PSRemote *)ctx;
    [client->_audio append:pcm frames:n];
    CheckRecovery(client,CACurrentMediaTime(),false,false);
}
static bool VideoSample(uint8_t *bytes,size_t n,int32_t missing,bool recovered,void *user){
    @autoreleasepool {
        PSRemote *client=(__bridge PSRemote *)user;
        if(atomic_load(&client->_stopped)||atomic_load(&client->_blocked))return true;
        atomic_fetch_add(&client->_bytes,n);
        if(missing>0)atomic_fetch_add(&client->_missing,missing);
        if(recovered)atomic_fetch_add(&client->_recovered,1);
        double now=CACurrentMediaTime();
        BOOL accepted=[client->_video push:bytes length:n receivedAt:now missing:missing];
        CheckRecovery(client,now,true,recovered||!accepted);
        return accepted;
    }
}
- (void)done:(NSString *)text retry:(BOOL)retry {
    if(_ending)return;
    _ending=YES;
    atomic_store(&_connectedFlag,false);
    atomic_store(&_stopped,true);
    [_video close];[_audio stop];
    dispatch_async(dispatch_get_main_queue(),^{
        void (^finished)(NSString *,BOOL)=self.ended;
        self.ended=nil;self.event=nil;self.video.output=nil;
        if(finished)finished(text,retry);
    });
}
- (void)connect:(NSString *)address registration:(NSData *)registration {
    NSAssert(NSThread.isMainThread,@"Start the session from the main queue");
    if(_begun)return;_begun=YES;_host=[address copy];
    dispatch_async(_control,^{
        if(!PSPrivateAddress(self->_host)||registration.length!=32||!PSInitializeCore()){
            [self done:@"需要有效的局域网地址和已完成的主机配对。" retry:NO];return;
        }
        if(atomic_load(&self->_stopped)){[self done:@"已取消连接" retry:NO];return;}
        ChiakiConnectInfo info={0};
        info.host=self->_host.UTF8String; info.ps5=true;
        info.video_profile_auto_downgrade=true;
        // Allow libchiaki to use a valid older reference. Its unconditional
        // IDR gate otherwise suppresses every P frame after even one loss.
        info.enable_idr_on_fec_failure=false;
        info.enable_dualsense=true;info.audio_video_disabled=CHIAKI_NONE_DISABLED;
        info.packet_loss_max=0.05;
        [registration getBytes:info.regist_key range:NSMakeRange(0,sizeof(info.regist_key))];
        [registration getBytes:info.morning range:NSMakeRange(sizeof(info.regist_key),sizeof(info.morning))];
        PSProfile *cfg=self->_settings;
        chiaki_connect_video_profile_preset(&info.video_profile,cfg.width==1280?CHIAKI_VIDEO_RESOLUTION_PRESET_720p:CHIAKI_VIDEO_RESOLUTION_PRESET_1080p,
                                           CHIAKI_VIDEO_FPS_PRESET_60);
        info.video_profile.codec=cfg.hevc?CHIAKI_CODEC_H265:CHIAKI_CODEC_H264;
        if(cfg.bitrate>0)info.video_profile.bitrate=cfg.bitrate;
        chiaki_log_init(&self->_log,0,NULL,NULL);
        ChiakiErrorCode rc=chiaki_session_init(&self->_session,&info,&self->_log);
        if(rc!=CHIAKI_ERR_SUCCESS){[self done:@"无法初始化局域网会话。" retry:NO];return;}
        chiaki_opus_decoder_init(&self->_opus,&self->_log);
        void *context=(__bridge void *)self;
        chiaki_opus_decoder_set_cb(&self->_opus,AudioConfig,AudioFrame,context);
        ChiakiAudioSink sink={0};chiaki_opus_decoder_get_sink(&self->_opus,&sink);
        chiaki_session_set_audio_sink(&self->_session,&sink);
        ChiakiCtrlDisplaySink display={context,ContentRestriction};
        chiaki_session_ctrl_set_display_sink(&self->_session,&display);
        chiaki_session_set_event_cb(&self->_session,SessionEvent,context);
        chiaki_session_set_video_sample_cb(&self->_session,VideoSample,context);
        if(chiaki_session_start(&self->_session)!=CHIAKI_ERR_SUCCESS){
            chiaki_session_fini(&self->_session);chiaki_opus_decoder_fini(&self->_opus);
            [self done:@"无法启动串流线程。" retry:NO];return;
        }
        self->_live=YES;
        // One joiner retains this instance through the lifetime of every C callback.
        // Joining on an independent queue keeps stop, login and pad updates responsive.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
            chiaki_session_join(&self->_session);
            dispatch_async(self->_control,^{
                self->_live=NO;
                ChiakiQuitReason reason=atomic_load(&self->_quitCode);
                BOOL userStop=self->_requestedStop||atomic_load(&self->_stopped);
                BOOL retry=!userStop && atomic_load(&self->_everConnected) &&
                    (reason==CHIAKI_QUIT_REASON_STREAM_CONNECTION_UNKNOWN||reason==CHIAKI_QUIT_REASON_CTRL_UNKNOWN||
                     reason==CHIAKI_QUIT_REASON_CTRL_CONNECT_FAILED);
                chiaki_session_fini(&self->_session);chiaki_opus_decoder_fini(&self->_opus);
                memset(&self->_session,0,sizeof(self->_session));
                [self done:userStop?@"已断开连接":QuitText(reason) retry:retry];
            });
        });
    });
}
- (void)login:(NSString *)digits{
    if(!PSPINValid(digits,4))return;
    dispatch_async(_control,^{
        if(self->_live && !atomic_load(&self->_stopped))
            chiaki_session_set_login_pin(&self->_session,(const uint8_t *)digits.UTF8String,4);
    });
}
- (void)sendState:(ChiakiControllerState)pad{
    if(!self.connected || atomic_load(&_stopped))return;
    dispatch_async(_control,^{
        if(self->_live && self.connected && !atomic_load(&self->_stopped)){
            ChiakiControllerState current=pad;
            chiaki_session_set_controller_state(&self->_session,&current);
        }
    });
}
- (void)stop {
    if(atomic_exchange(&_stopped,true))return;
    _audio.suspended=YES;
    dispatch_async(_control,^{
        self->_requestedStop=YES;
        if(self->_live){
            // Queued input is suppressed once stopped. Release held controls
            // directly on this queue before closing the feedback channel.
            if(self.connected){
                ChiakiControllerState idle;
                chiaki_controller_state_set_idle(&idle);
                chiaki_session_set_controller_state(&self->_session,&idle);
            }
            chiaki_session_stop(&self->_session);
        }
    });
}
@end
