#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import "PSRemote.h"
#import "PSPad.h"
#import <chiaki/opusdecoder.h>
#import <chiaki/audio.h>
#import <opus/opus.h>
#import <chiaki/session.h>
#import <stdatomic.h>

#define CHECK(x) do{if(!(x)){fprintf(stderr,"FAIL %s:%d: %s\n",__FILE__,__LINE__,#x);exit(1);}}while(0)

static void Settings(void) {
    CHECK(PSInitializeCore());
    CHECK(PSStabilityDuration(NULL)==1800 && PSStabilityDuration("10")==10 && PSStabilityDuration("10800")==10800);
    CHECK(!PSStabilityDuration("9")&&!PSStabilityDuration("")&&!PSStabilityDuration("-1")&&!PSStabilityDuration("99999999999")&&!PSStabilityDuration("10.2"));
    PSGapMeter meter={0};
    for(NSNumber *n in @[@1.,@1.05,@1.15,@1.4,@1.9,@2.9,@2.85])PSMarkTime(&meter,n.doubleValue);
    PSGapStats gaps=PSGaps(&meter,3.0);
    CHECK(gaps.maxUS==1000000 && gaps.n50==5 && gaps.n100==4 && gaps.n250==3 && gaps.n500==2 && gaps.n1000==1 && gaps.ageUS==100000);
    printf("PASS frame-gap thresholds, stale timing reports and stability test duration validation\n");
    PSOutputClock outputClock={0};
    PSMarkOutputClock(&outputClock,true,0.,512);
    PSMarkOutputClock(&outputClock,true,512.,256);
    PSMarkOutputClock(&outputClock,true,768.01,128);
    PSMarkOutputClock(&outputClock,false,0.,128);
    PSMarkOutputClock(&outputClock,true,2000.,256);
    CHECK(!atomic_load(&outputClock.discontinuities));
    PSMarkOutputClock(&outputClock,true,2768.,256);
    PSMarkOutputClock(&outputClock,true,0.,512);
    CHECK(atomic_load(&outputClock.callbacks)==7 && atomic_load(&outputClock.stamped)==6 &&
          atomic_load(&outputClock.discontinuities)==2);
    printf("PASS AudioUnit clock continuity, variable quantum, missing timestamp and forward/backward jumps\n");
    CHECK(PSRetryDelay(CHIAKI_QUIT_REASON_SESSION_REQUEST_CONNECTION_REFUSED,YES,NO,0)==2);
    CHECK(PSRetryDelay(CHIAKI_QUIT_REASON_CTRL_CONNECT_FAILED,YES,NO,1)==5);
    CHECK(!PSRetryDelay(CHIAKI_QUIT_REASON_CTRL_CONNECTION_REFUSED,YES,NO,2));
    CHECK(PSRetryDelay(CHIAKI_QUIT_REASON_STREAM_CONNECTION_UNKNOWN,NO,YES,0)==2);
    CHECK(PSRetryDelay(CHIAKI_QUIT_REASON_CTRL_UNKNOWN,NO,YES,1)==5);
    CHECK(!PSRetryDelay(CHIAKI_QUIT_REASON_CTRL_UNKNOWN,YES,NO,0));
    CHECK(!PSRetryDelay(CHIAKI_QUIT_REASON_CTRL_CONNECT_FAILED,NO,NO,0));
    for(NSNumber *n in @[@(CHIAKI_QUIT_REASON_STOPPED),@(CHIAKI_QUIT_REASON_NONE),
        @(CHIAKI_QUIT_REASON_SESSION_REQUEST_UNKNOWN),@(CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_IN_USE),
        @(CHIAKI_QUIT_REASON_SESSION_REQUEST_RP_VERSION_MISMATCH),@(CHIAKI_QUIT_REASON_PSN_REGIST_FAILED),
        @(CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_SHUTDOWN),@(CHIAKI_QUIT_REASON_STREAM_CONNECTION_REMOTE_DISCONNECTED)]){
        CHECK(!PSRetryDelay(n.intValue,YES,NO,0)&&!PSRetryDelay(n.intValue,YES,NO,1));
        CHECK(!PSRetryDelay(n.intValue,NO,YES,0));
    }
    printf("PASS bounded retries on transient link failures, no retry on stop, busy, login or shutdown\n");
    CHECK(PSPrivateAddress(@"192.168.2.9") && PSPrivateAddress(@"172.31.0.12") && PSPrivateAddress(@"10.0.2.200"));
    for(NSString *s in @[@"8.8.8.8",@"ps5.example.com",@"172.32.1.60",@"192.168.4.222.12",@"172.15.1.0",@"127.0.0.1",@"",@"255.255.255.255",@"invalid"])
        CHECK(!PSPrivateAddress(s));
    CHECK(PSPINValid(@"00003333",8)&&!PSPINValid(@"12345",4)&&!PSPINValid(@"〇一二三",4));
    CHECK([PSAccountBytes(@"1") isEqual:PSAccountBytes(@"AQAAAAAAAAA=")]);
    CHECK([PSAccountBytes(@"18446744073709551615")isEqual:PSAccountBytes(@"//////////8=")]);
    CHECK(!PSAccountBytes(@"18446744073709551616")&&!PSAccountBytes(@"xyz")&&!PSAccountBytes(@"AAAAAAAAAAA="));
    PSProfile *p=[PSProfile new];p.width=1280;p.bitrate=-1;p.output=801;
    CHECK(p.targetFPS==90);
    for(NSNumber *value in @[@60,@90,@120,@0,@59,@144]){
        p.targetFPS=value.intValue;[p normalize];
        CHECK(p.targetFPS==(value.intValue==60?60:(value.intValue==120?120:90)));
        PSProfile *snapshot=[p copy];CHECK(snapshot.targetFPS==p.targetFPS);
        CHECK(snapshot.effectiveRate==10000);
    }
    [p normalize];CHECK(p.effectiveRate==10000 && p.output==0);
    p.width=1920;CHECK(p.effectiveRate==15000);p.bitrate=8000;
    PSProfile *copy=[p copy];CHECK(copy.effectiveRate==8000);copy.bitrate=0;CHECK(p.effectiveRate==8000);
    __block BOOL rejected=NO;
    [[PSPairing new]pairHost:@"0.0.0.0" account:nil pin:@"123" completion:^(PSConsole *d,NSData *r,NSString *e){rejected=!d&&!r&&e.length;}];CHECK(rejected);
    PSConsole *known=[PSConsole new];known.identifier=@"00:11:22:AA:BB:CC";known.host=@"192.168.3.5";
    PSConsole *moved=[PSConsole new];moved.identifier=@"001122aabbcc";moved.host=@"192.168.3.40";
    PSConsole *other=[PSConsole new];other.identifier=@"112233aa4455";other.host=known.host;
    CHECK(PSConsoleCandidates((@[moved,other]),nil).count==2);
    CHECK([PSConsoleCandidates((@[other,moved]),known).firstObject isEqual:moved]);
    CHECK(!PSConsoleCandidates(@[other],known).count && !PSCanReuseAddress(@[other],known));
    CHECK(PSCanReuseAddress(@[],known));
    printf("PASS paired identity with changed address, unrelated console rejection, offline fallback\n");
    printf("PASS LAN validation, ID conversions, PIN, profile and invalid registration\n");
}
static void Pad(void) {
    PSPad *controller=[PSPad new];__block ChiakiControllerState held={0};
    controller.send=^(ChiakiControllerState pad){held=pad;};
    CHECK([controller key:kVK_ANSI_W pressed:YES]);CHECK(held.left_y==-32767);
    CHECK([controller key:kVK_ANSI_D pressed:YES]);CHECK(held.left_x==32767);
    CHECK([controller key:kVK_Return pressed:YES]);CHECK(held.buttons&CHIAKI_CONTROLLER_BUTTON_CROSS);
    CHECK([controller key:kVK_Delete pressed:YES]);CHECK(held.buttons&CHIAKI_CONTROLLER_BUTTON_MOON);
    CHECK([controller key:kVK_ANSI_1 pressed:YES]);CHECK(held.l2_state==255);
    CHECK([controller key:kVK_ANSI_P pressed:YES]);CHECK(held.buttons&CHIAKI_CONTROLLER_BUTTON_PS);
    CHECK(![controller key:kVK_Escape pressed:YES]);
    [controller releaseAll];CHECK(!held.buttons&&!held.left_x&&!held.left_y&&!held.l2_state);
    printf("PASS controller state, simultaneous keyboard actions and focus-loss release\n");
}
static int framesReceived;
static void SettingsCB(uint32_t channels,uint32_t rate,void *u){CHECK(rate==48000 && channels==2);}
static void PCM(int16_t *pcm,size_t frames,void *u){
    CHECK(frames==480);PSRingWrite(u,pcm,frames,2);framesReceived++;
}
static void Audio(void){
    PSRing ring={0};atomic_store(&ring.gain,1000);atomic_store(&ring.targetFrames,960);
    ChiakiOpusDecoder d={0};ChiakiLog log;chiaki_log_init(&log,0,NULL,NULL);
    chiaki_opus_decoder_init(&d,&log);chiaki_opus_decoder_set_cb(&d,SettingsCB,PCM,&ring);
    ChiakiAudioSink sink;chiaki_opus_decoder_get_sink(&d,&sink);
    ChiakiAudioHeader header;chiaki_audio_header_set(&header,2,16,48000,480);
    sink.header_cb(&header,sink.user);
    int err;OpusEncoder *encoder=opus_encoder_create(48000,2,OPUS_APPLICATION_AUDIO,&err);CHECK(encoder&&err==OPUS_OK);
    int16_t tone[960];unsigned char compressed[4096];
    for(int n=0;n<5;n++){
        for(int i=0;i<480;i++){
            tone[i*2]=14000*sin(2*M_PI*500*i/48000);tone[i*2+1]=7000*sin(2*M_PI*900*i/48000);
        }
        int b=opus_encode(encoder,tone,480,compressed,sizeof(compressed));CHECK(b>0);
        sink.frame_cb(compressed,b,sink.user);
    }
    CHECK(framesReceived==5);
    float l[4096]={0},r[4096]={0};
    PSRingRender(&ring,l,r,2400);double a=0,b=0;
    for(int n=0;n<2400;n++){a+=l[n]*l[n];b+=r[n]*r[n];CHECK(isfinite(l[n])&&isfinite(r[n]));}
    CHECK(a>70&&b>10&&a>b*1.3);
    PSRingRender(&ring,l,r,2400);for(int n=0;n<2400;n++)CHECK(l[n]==0&&r[n]==0);
    CHECK(atomic_load(&ring.underruns)==1 && atomic_load(&ring.silence)==2400 && ring.reserve==1440);
    PSRingRender(&ring,l,r,480);
    CHECK(atomic_load(&ring.underruns)==1 && atomic_load(&ring.longestSilence)==2880);
    ring.reserve=0;
    atomic_store(&ring.head,PS_AUDIO_CAPACITY-700);atomic_store(&ring.tail,PS_AUDIO_CAPACITY-700);
    PSRingWrite(&ring,tone,480,2);PSRingWrite(&ring,tone,480,2);
    PSRingRender(&ring,l,r,960);CHECK(fabs(l[712]-tone[2*232]/32768.)<.0001);
    atomic_store(&ring.suppress,true);
    PSRingWrite(&ring,tone,480,2);PSRingRender(&ring,l,r,100);
    CHECK(atomic_load(&ring.head)==atomic_load(&ring.tail) && !ring.started);
    atomic_store(&ring.suppress,false);PSRingRender(&ring,l,r,240);
    CHECK(atomic_load(&ring.underruns)==1 && atomic_load(&ring.silence)==2880);
    printf("PASS audio starvation accounting, bounded recovery, priming and restriction exclusion\n");
    opus_encoder_destroy(encoder);chiaki_opus_decoder_fini(&d);
    printf("PASS Opus stereo decode, 48 kHz queue, underrun, wraparound, silent pause\n");
}
static void Loopback(void){
    // No console or external traffic. Start and cancel actual SDK sessions
    // using only loopback. No real account or pairing record is involved.
    for(int i=0;i<4;i++) {
        ChiakiLog quiet={0};chiaki_log_init(&quiet,0,NULL,NULL);
        ChiakiConnectInfo local={.host="127.0.0.1",.ps5=true,.packet_loss_max=.05,.enable_idr_on_fec_failure=true};
        chiaki_connect_video_profile_preset(&local.video_profile,CHIAKI_VIDEO_RESOLUTION_PRESET_1080p,CHIAKI_VIDEO_FPS_PRESET_30);
        ChiakiSession s={0};
        CHECK(chiaki_session_init(&s,&local,&quiet)==CHIAKI_ERR_SUCCESS);
        CHECK(chiaki_session_start(&s)==CHIAKI_ERR_SUCCESS);
        CHECK(chiaki_session_stop(&s)==CHIAKI_ERR_SUCCESS);
        CHECK(chiaki_session_join(&s)==CHIAKI_ERR_SUCCESS);
        chiaki_session_fini(&s);
    }
    printf("PASS 4 libchiaki loopback start / stop / join cycles\n");
}
int main(){
    @autoreleasepool{
        Settings();Pad();Audio();Loopback();
    }
    return 0;
}
