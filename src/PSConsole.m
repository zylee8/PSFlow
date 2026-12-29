#import "PSConsole.h"
#import <Security/Security.h>
#import <chiaki/session.h>
#import <chiaki/discovery.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <errno.h>
#import <pthread/qos.h>

// Chiaki invokes this on entry to its own worker threads. Match the QoS
// of the player for the two interactive paths only. No other process,
// discovery thread or system network setting is modified.
static void PSInteractiveWorker(ChiakiThreadName thread,void *unused){
    if(thread==CHIAKI_THREAD_NAME_TAKION || thread==CHIAKI_THREAD_NAME_FEEDBACK)
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);
}

BOOL PSInitializeCore(void) {
    static dispatch_once_t once;
    static BOOL ok;
    dispatch_once(&once, ^{
        ok = chiaki_lib_init() == CHIAKI_ERR_SUCCESS;
        if(ok)chiaki_thread_set_affinity_cb(PSInteractiveWorker,NULL);
    });
    return ok;
}
NSString *PSTrim(NSString *s) { return [s?:@"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
BOOL PSPrivateAddress(NSString *s) {
#ifdef PSFLOW_LOOPBACK_TEST
    return [s isEqualToString:@"127.0.0.1"];
#else
    struct in_addr address;
    if (!s.length || s.length > 15 || [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding]!=s.length ||
        strlen(s.UTF8String)!=s.length || inet_pton(AF_INET,s.UTF8String,&address)!=1) return NO;
    uint32_t x=ntohl(address.s_addr);
    return (x>>24)==10 || (x>>20)==0xac1 || (x>>16)==0xc0a8 || (x>>16)==0xa9fe;
#endif
}
BOOL PSPINValid(NSString *s, NSUInteger n) {
    if(!n || s.length!=n)return NO;
    for (NSUInteger i=0;i<n;i++) {
        unichar c=[s characterAtIndex:i];
        if(c<'0'||c>'9')return NO;
    }
    return YES;
}
NSData *PSAccountBytes(NSString *text) {
    NSString *s=PSTrim(text);
    if(!s.length || s.length>20)return nil;
    if (PSPINValid(s,s.length)) {
        // Public PSN account IDs are unsigned 64-bit values, serialized little-endian.
        errno=0;char *end=NULL;unsigned long long n=strtoull(s.UTF8String,&end,10);
        if(errno==ERANGE || !end || *end!='\0' || !n)return nil;
        uint64_t value=CFSwapInt64HostToLittle(n);
        return [NSData dataWithBytes:&value length:sizeof(value)];
    }
    if(s.length==11)s=[s stringByAppendingString:@"="];
    if(s.length!=12)return nil;
    NSData *d=[[NSData alloc]initWithBase64EncodedString:s options:0];
    if(d.length!=8 || ![[d base64EncodedStringWithOptions:0]isEqualToString:s])return nil;
    uint64_t nonzero=0; [d getBytes:&nonzero length:8]; return nonzero?d:nil;
}

@implementation PSConsole @end
static NSString *SafeString(const char *s, size_t max) {
    if(!s)return @"";
    NSString *raw=[[NSString alloc]initWithBytes:s length:strnlen(s,max) encoding:NSUTF8StringEncoding];
    return raw ? [[raw componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@""] : @"";
}
static void Found(ChiakiDiscoveryHost *h,void *context) {
    @autoreleasepool {
        if(!h||!chiaki_discovery_host_is_ps5(h))return;
        NSString *ip=SafeString(h->host_addr,32);
        if(!PSPrivateAddress(ip))return;
        PSConsole *item=[PSConsole new];
        item.host=ip; item.name=SafeString(h->host_name,64);
        if(!item.name.length)item.name=@"PlayStation 5";
        item.identifier=SafeString(h->host_id,32).lowercaseString;
        item.standby=h->state==CHIAKI_DISCOVERY_HOST_STATE_STANDBY;
        NSMutableDictionary *found=(__bridge NSMutableDictionary *)context;
        @synchronized(found){ found[ip]=item; }
    }
}
NSArray<PSConsole *> *PSDiscover(NSString **errorMessage) {
    if(!PSInitializeCore()){ if(errorMessage)*errorMessage=@"串流核心初始化失败";return @[]; }
    ChiakiLog log; chiaki_log_init(&log,0,NULL,NULL);
    ChiakiDiscovery discovery={0}; ChiakiDiscoveryThread thread={0};
    NSMutableDictionary *found=[NSMutableDictionary dictionary];
    if(chiaki_discovery_init(&discovery,&log,AF_INET)!=CHIAKI_ERR_SUCCESS){
        if(errorMessage)*errorMessage=@"无法启动本地网络发现，请检查局域网访问权限。";return @[];
    }
    if(chiaki_discovery_thread_start(&thread,&discovery,Found,(__bridge void *)found)!=CHIAKI_ERR_SUCCESS){
        chiaki_discovery_fini(&discovery); if(errorMessage)*errorMessage=@"无法监听 PS5 回复";return @[];
    }
#ifdef PSFLOW_LOOPBACK_TEST
    extern uint16_t PSDiscoveryFixturePort;
    NSArray<NSNumber *> *destinations=@[@(htonl(INADDR_LOOPBACK))];
    uint16_t port=PSDiscoveryFixturePort;
#else
    const uint16_t port=CHIAKI_DISCOVERY_PORT_PS5;
    NSMutableOrderedSet<NSNumber *> *destinations=[NSMutableOrderedSet orderedSetWithObject:@(INADDR_BROADCAST)];
    struct ifaddrs *all=NULL;
    if(getifaddrs(&all)==0){
        for(struct ifaddrs *i=all;i;i=i->ifa_next){
            if(!i->ifa_addr || i->ifa_addr->sa_family!=AF_INET || !i->ifa_dstaddr ||
               (i->ifa_flags&(IFF_UP|IFF_BROADCAST))!=(IFF_UP|IFF_BROADCAST) ||
               (i->ifa_flags&(IFF_LOOPBACK|IFF_POINTOPOINT)) || strncmp(i->ifa_name,"en",2)) continue;
            struct in_addr a=((struct sockaddr_in *)i->ifa_dstaddr)->sin_addr;
            char ip[INET_ADDRSTRLEN]={0};
            if(inet_ntop(AF_INET,&a,ip,sizeof(ip)) && PSPrivateAddress(@(ip))) [destinations addObject:@(a.s_addr)];
        }
        freeifaddrs(all);
    }
#endif
    ChiakiDiscoveryPacket query={.cmd=CHIAKI_DISCOVERY_CMD_SRCH,.protocol_version=CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5};
    BOOL sent=NO;
    for(int pass=0;pass<2;pass++){
        for(NSNumber *ip in destinations) {
            struct sockaddr_in addr={.sin_len=sizeof(addr),.sin_family=AF_INET,.sin_port=htons(port)};
            addr.sin_addr.s_addr=ip.unsignedIntValue;
            if(chiaki_discovery_send(&discovery,&query,(struct sockaddr *)&addr,sizeof(addr))==CHIAKI_ERR_SUCCESS)sent=YES;
        }
        [NSThread sleepForTimeInterval:0.82];
    }
    chiaki_discovery_thread_stop(&thread); chiaki_discovery_fini(&discovery);
    if(!sent && errorMessage)*errorMessage=@"发送发现请求失败。请允许本地网络访问，或手动填写地址。";
    return [found.allValues sortedArrayUsingComparator:^NSComparisonResult(PSConsole *a, PSConsole *b){
        return [a.host compare:b.host options:NSNumericSearch];
    }];
}
BOOL PSWake(NSString *host, NSData *registration) {
    if(!PSPrivateAddress(host)||registration.length!=32||!PSInitializeCore())return NO;
    // The public Chiaki wake API takes the paired console's hexadecimal registration field.
    char field[CHIAKI_SESSION_AUTH_SIZE+1]={0};
    [registration getBytes:field length:CHIAKI_SESSION_AUTH_SIZE];
    char *end=NULL;errno=0;uint64_t value=strtoull(field,&end,16);
    if(errno || !end || end==field || *end)return NO;
    ChiakiLog log; chiaki_log_init(&log,0,NULL,NULL);
    return chiaki_discovery_wakeup(&log,NULL,host.UTF8String,value,true)==CHIAKI_ERR_SUCCESS;
}

// Only session fields go to Keychain. Never persist account IDs, user passwords or PINs.
static NSMutableDictionary *Query(NSString *keyID) {
    return [@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService:@"local.psflow.lan.console.v1",
              (__bridge id)kSecAttrAccount:keyID} mutableCopy];
}
static NSString *KCMessage(OSStatus s) {
    if(s==errSecItemNotFound)return @"钥匙串中没有这台主机的配对信息。请点「移除此配对」后重新配对。";
    if(s==errSecUserCanceled || s==errSecAuthFailed)return @"未获准访问钥匙串，可重新尝试。";
    return [NSString stringWithFormat:@"钥匙串暂时不可用（%d）。",(int)s];
}
NSData *PSFetchRegistration(NSString *keyID, NSString **failure){
    if(!keyID.length)return nil;
    NSMutableDictionary *q=Query(keyID);q[(__bridge id)kSecReturnData]=@YES;
    CFTypeRef value=NULL; OSStatus rc=SecItemCopyMatching((__bridge CFDictionaryRef)q,&value);
    NSData *d=CFBridgingRelease(value);
    if(rc!=errSecSuccess || ![d isKindOfClass:NSData.class] || d.length!=32) {
        if(failure)*failure=KCMessage(rc==errSecSuccess?errSecItemNotFound:rc);return nil;
    }
    return d;
}
BOOL PSSaveRegistration(NSString *keyID,NSData *registration, NSString **failure) {
    if(!keyID.length||registration.length!=32)return NO;
    NSMutableDictionary *q=Query(keyID);
    q[(__bridge id)kSecAttrLabel]=@"PSFlow · PS5 局域网配对";
    q[(__bridge id)kSecValueData]=registration;
    OSStatus rc=SecItemAdd((__bridge CFDictionaryRef)q,NULL);
    if(rc!=errSecSuccess && failure)*failure=KCMessage(rc);
    return rc==errSecSuccess;
}
BOOL PSDeleteRegistration(NSString *keyID,NSString **failure) {
    if(!keyID.length)return YES;
    OSStatus rc=SecItemDelete((__bridge CFDictionaryRef)Query(keyID));
    BOOL ok=rc==errSecSuccess||rc==errSecItemNotFound;
    if(!ok && failure)*failure=KCMessage(rc);return ok;
}
static NSString *const kDevice=@"PSFlow.SavedDevice";
PSConsole *PSLoadConsole(void) {
    NSDictionary *dict=[NSUserDefaults.standardUserDefaults dictionaryForKey:kDevice];
    if(![dict[@"key"] isKindOfClass:NSString.class] || ![[NSUUID alloc]initWithUUIDString:dict[@"key"]] ||
       ![dict[@"ip"] isKindOfClass:NSString.class] || !PSPrivateAddress(dict[@"ip"]))return nil;
    PSConsole *c=[PSConsole new];c.host=dict[@"ip"];c.keyID=dict[@"key"];
    c.name=[dict[@"label"] isKindOfClass:NSString.class]?dict[@"label"]:@"PS5";
    c.identifier=[dict[@"id"] isKindOfClass:NSString.class]?dict[@"id"]:@"";
    return c;
}
void PSRememberConsole(PSConsole *c) {
    if(!c){[NSUserDefaults.standardUserDefaults removeObjectForKey:kDevice];return;}
    if(!c.keyID.length || !PSPrivateAddress(c.host))return;
    [NSUserDefaults.standardUserDefaults setObject:@{@"key":c.keyID,@"ip":c.host,@"label":c.name?:@"PS5",@"id":c.identifier?:@""}
                                           forKey:kDevice];
}

@implementation PSPairing {
    ChiakiRegist _reg;
    ChiakiLog _log;
    BOOL _pending, _cancelled;
    NSString *_host;
    void (^_done)(PSConsole *,NSData *,NSString *);
}
static void PairingFinished(ChiakiRegistEvent *event,void *user) {
    @autoreleasepool {
        PSPairing *s=(__bridge PSPairing *)user;
        PSConsole *device=nil;
        NSData *registration=nil;
        if(event->type==CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS && event->registered_host && chiaki_target_is_ps5(event->registered_host->target)){
            ChiakiRegisteredHost *h=event->registered_host;
            device=[PSConsole new]; device.host=s->_host;
            device.name=SafeString(h->server_nickname,sizeof(h->server_nickname));
            if(!device.name.length)device.name=@"PlayStation 5";
            NSMutableString *identifier=[NSMutableString string];
            for(int i=0;i<6;i++)[identifier appendFormat:@"%02x",h->server_mac[i]];
            device.identifier=identifier;device.keyID=NSUUID.UUID.UUIDString;
            NSMutableData *record=[NSMutableData dataWithBytes:h->rp_regist_key length:sizeof(h->rp_regist_key)];
            [record appendBytes:h->rp_key length:sizeof(h->rp_key)];registration=[record copy];
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(!s->_pending)return;
            s->_pending=NO;
            chiaki_regist_fini(&s->_reg); // Join on the main queue, outside the callback.
            memset(&s->_reg,0,sizeof(s->_reg));
            void (^done)(PSConsole *,NSData *,NSString *)=s->_done;s->_done=nil;
            if(done){
                if(s->_cancelled)done(nil,nil,@"已取消配对");
                else if(device)done(device,registration,nil);
                else done(nil,nil,@"配对未成功。请确认选对主机和账号，并用 PS5 当前显示的 8 位码重试。");
            }
            CFRelease((CFTypeRef)user);
        });
    }
}
- (void)pairHost:(NSString *)host account:(NSData *)account pin:(NSString *)pin completion:(void(^)(PSConsole *, NSData *, NSString *))completion {
    NSAssert(NSThread.isMainThread,@"Main queue only");
    if(_pending||!PSPrivateAddress(host)||account.length!=8||!PSPINValid(pin,8)||!PSInitializeCore()){
        completion(nil,nil,@"请检查主机地址、账号 ID 和 8 位配对码。");return;
    }
    _host=[host copy];_done=[completion copy];_pending=YES;_cancelled=NO;
    ChiakiRegistInfo info={0};info.host=_host.UTF8String;info.target=CHIAKI_TARGET_PS5_1;
    info.broadcast=false;info.pin=pin.intValue;
    [account getBytes:info.psn_account_id length:sizeof(info.psn_account_id)];
    chiaki_log_init(&_log,0,NULL,NULL);
    void *owner=(__bridge_retained void *)self;
    if(chiaki_regist_start(&_reg,&_log,&info,PairingFinished,owner)!=CHIAKI_ERR_SUCCESS) {
        _pending=NO;_done=nil;CFRelease((CFTypeRef)owner);
        completion(nil,nil,@"无法启动配对服务，请稍后重试。");
    }
}
- (void)cancel {
    NSAssert(NSThread.isMainThread,@"Main queue only");
    if(_pending && !_cancelled){_cancelled=YES; chiaki_regist_stop(&_reg);}
}
@end

@implementation PSProfile
- (instancetype)init {
    if((self=[super init]))_targetFPS=90;
    return self;
}
+ (instancetype)readSettings {
    PSProfile *p=[self new];
    NSDictionary *d=nil;
#ifndef PSFLOW_UI_TEST
    d=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"PSFlow.Playback.1"];
#endif
    // Old profiles used a manual fps/interpolate pair. The transport
    // now always requests 60 Hz and the presenter follows actual arrivals.
    p.width=d[@"width"]?[d[@"width"] intValue]:1920;
    p.bitrate=[d[@"rate"] intValue];p.hevc=d[@"hevc"]?[d[@"hevc"] boolValue]:YES;
    p.output=[d[@"output"] intValue];
    if([d[@"targetFPS"] isKindOfClass:NSNumber.class])p.targetFPS=[d[@"targetFPS"] intValue];
    p.reconnect=d[@"reconnect"]?[d[@"reconnect"] boolValue]:YES;
    p.volume=d[@"volume"]?[d[@"volume"] floatValue]:0.8f;
    p.cardAudioEnabled=[d[@"cardAudioEnabled"] boolValue];
    [p normalize];
    if(d[@"fps"]||d[@"interpolate"])[p save];
    return p;
}
- (void)normalize {
    if(_width!=1280&&_width!=1920)_width=1920;
    if(_bitrate!=0 && (_bitrate<2000||_bitrate>50000))_bitrate=0;
    if(_output!=2560 && _output!=3840)_output=0;
    if(_targetFPS!=60 && _targetFPS!=120)_targetFPS=90;
    _volume=isfinite(_volume)?fmin(1.f,fmax(0.f,_volume)):0.8f;
}
- (int)effectiveRate{
    if(_bitrate)return _bitrate;
    ChiakiConnectVideoProfile p={0};chiaki_connect_video_profile_preset(&p,_width==1280?CHIAKI_VIDEO_RESOLUTION_PRESET_720p:CHIAKI_VIDEO_RESOLUTION_PRESET_1080p,CHIAKI_VIDEO_FPS_PRESET_60);
    return p.bitrate;
}
- (id)copyWithZone:(NSZone *)zone{
    PSProfile *p=[PSProfile new]; p.width=_width;p.bitrate=_bitrate;p.output=_output;
    p.targetFPS=_targetFPS;p.hevc=_hevc;p.reconnect=_reconnect;p.volume=_volume;
    p.cardAudioEnabled=_cardAudioEnabled;return p;
}
- (void)save {
    [self normalize];
#ifdef PSFLOW_UI_TEST
    return;
#endif
    [NSUserDefaults.standardUserDefaults setObject:@{@"width":@(_width),@"rate":@(_bitrate),@"hevc":@(_hevc),
       @"output":@(_output),@"targetFPS":@(_targetFPS),@"reconnect":@(_reconnect),@"volume":@(_volume),
       @"cardAudioEnabled":@(_cardAudioEnabled)} forKey:@"PSFlow.Playback.1"];
}
@end
