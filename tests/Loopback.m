// This target is compiled with local-only addressing. It never transmits to
// a PS5, looks up accounts, stores credentials or plays audible samples.
#import "PSRemote.h"
#import <chiaki/discovery.h>
#import <arpa/inet.h>
#import <sys/socket.h>
#import <unistd.h>
#import <QuartzCore/QuartzCore.h>
#ifndef PSFLOW_LOOPBACK_TEST
#error Only build using tests/run.sh with the loopback-only definition
#endif
#define REQUIRE(x) do{if(!(x)){fprintf(stderr,"FAIL loopback line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
static BOOL waitUntil(BOOL (^predicate)(void),double seconds){
    double deadline=CACurrentMediaTime()+seconds;
    while(!predicate() && CACurrentMediaTime()<deadline)@autoreleasepool{
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    }
    return predicate();
}
uint16_t PSDiscoveryFixturePort;
static void discover(void){
    // An ephemeral loopback-only endpoint sends simulated console announcements.
    int sock=socket(AF_INET,SOCK_DGRAM,0);REQUIRE(sock>=0);
    struct sockaddr_in local={.sin_len=sizeof(local),.sin_family=AF_INET,.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    REQUIRE(bind(sock,(struct sockaddr *)&local,sizeof(local))==0);
    socklen_t n=sizeof(local);
    REQUIRE(getsockname(sock,(struct sockaddr *)&local,&n)==0);
    PSDiscoveryFixturePort=ntohs(local.sin_port);REQUIRE(PSDiscoveryFixturePort);
    struct timeval timeout={.tv_sec=4};
    REQUIRE(setsockopt(sock,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout))==0);
    dispatch_group_t group=dispatch_group_create();
    dispatch_group_async(group,dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        for(int i=0;i<6;i++){
            char buf[1024]={0};struct sockaddr_in client={0};socklen_t size=sizeof(client);
            ssize_t count=recvfrom(sock,buf,sizeof(buf)-1,0,(struct sockaddr *)&client,&size);
            REQUIRE(count>0 && client.sin_addr.s_addr==htonl(INADDR_LOOPBACK));
            REQUIRE(strstr(buf,"SRCH * HTTP/1.1") && strstr(buf,CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5));
            char ad[360]={0};
            snprintf(ad,sizeof(ad),"HTTP/1.1 %s\n"
                     "device-discovery-protocol-version:%s\n"
                     "host-id:AABBCCDDEEFF\nhost-name:Player Test\nhost-type:PS5\n\n",
                     i<2?"200 OK":"620 Standby",
                     i<4?CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5:CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS4);
            size_t len=strlen(ad)+1;
            REQUIRE(sendto(sock,ad,len,0,(struct sockaddr *)&client,size)==(ssize_t)len);
        }
    });
    for(int step=0;step<3;step++){
        NSString *error=nil;NSArray<PSConsole *> *hosts=PSDiscover(&error);
        REQUIRE(!error);
        if(step==2){REQUIRE(!hosts.count);continue;}
        REQUIRE(hosts.count==1);
        PSConsole *host=hosts.firstObject;
        REQUIRE(host.standby==(step==1) && [host.name isEqual:@"Player Test"]);
        REQUIRE([host.identifier isEqual:@"aabbccddeeff"] && [host.host isEqual:@"127.0.0.1"]);
    }
    REQUIRE(!dispatch_group_wait(group,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC)));
    close(sock);
    puts("PASS isolated discovery round trips, duplicate suppression, ready / standby and PS4 exclusion");
}
static void pairCancel(void){
    for(int i=0;i<5;i++)@autoreleasepool{
        __block int answers=0;
        PSPairing *attempt=[PSPairing new];
        [attempt pairHost:@"127.0.0.1" account:PSAccountBytes(@"1") pin:@"01234567"
               completion:^(PSConsole *device,NSData *record,NSString *text){
            REQUIRE([NSThread isMainThread] && !device && !record && [text containsString:@"取消"]);
            answers++;
        }];
        [attempt cancel];[attempt cancel];
        REQUIRE(waitUntil(^{return (BOOL)(answers==1);},3));
    }
    puts("PASS 5 cancelled pairing operations, one completion each");
}
static void sessionStop(void){
    for(int i=0;i<8;i++)@autoreleasepool{
        __block int answers=0;
        PSProfile *cfg=[PSProfile new];cfg.width=i%2?1280:1920;cfg.hevc=(i%2)==0;
        PSRemote *session=[[PSRemote alloc]initWithProfile:cfg];
        session.event=^(PSConnectionEvent type,NSString *text){ REQUIRE(type!=PSConnected); };
        session.ended=^(NSString *reason,BOOL retry){
            REQUIRE([NSThread isMainThread] && reason.length>0 && !retry);
            answers++;
        };
        [session connect:@"127.0.0.1" registration:[NSMutableData dataWithLength:32]];
        if(i%2==0){[session stop];[session stop];}
        REQUIRE(waitUntil(^{return (BOOL)(answers==1);},6));
        REQUIRE(!session.connected);
    }
    puts("PASS 8 app sessions, cancel / connection refusal, no spurious retry");
}
static void silentOutput(void){
    PSAudio *audio=[PSAudio new];audio.volume=0;audio.interpolating=YES;
    __block int32_t failed=0;
    audio.failure=^(OSStatus status){@synchronized(NSProcessInfo.processInfo){failed=status;}};
    [audio prepareChannels:2 rate:48000];
    int16_t silence[9600]={0};
    [audio append:silence frames:4800];
    BOOL consumed=waitUntil(^{
        @synchronized(NSProcessInfo.processInfo){ return (BOOL)(audio.testConsumedFrames>=1920 || failed!=0); }
    },3);
    [audio stop];REQUIRE(consumed && !failed && audio.testConsumedFrames>=1920);
    REQUIRE(audio.stats.played>0 && audio.stats.rate==48000 && audio.stats.overruns==0);
    puts("PASS AudioUnit default output consumed silent stereo frames at gain 0");
}
int main(void){
    @autoreleasepool{
        REQUIRE(PSInitializeCore());
        REQUIRE(PSPrivateAddress(@"127.0.0.1") && !PSPrivateAddress(@"192.168.1.1"));
        discover();pairCancel();sessionStop();silentOutput();
    }
    return 0;
}
