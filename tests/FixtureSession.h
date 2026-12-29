#pragma once
#ifndef PSFLOW_UI_TEST
#error Fake stream sessions are only available to the isolated UI tests
#endif

#import <chiaki/session.h>
#import "PSCard.h"
typedef BOOL (^PSFirstUseStep)(void);
@interface PSFixturePairing : PSPairing
@property BOOL fail;
@property BOOL cancelled;
@end
@implementation PSFixturePairing
- (void)pairHost:(NSString *)host account:(NSData *)account pin:(NSString *)pin
      completion:(void(^)(PSConsole *, NSData *, NSString *))completion{
    BOOL ok=!self.fail&&account.length==8&&PSPINValid(pin,8)&&PSPrivateAddress(host);
    dispatch_async(dispatch_get_main_queue(),^{
        if(self.cancelled||!ok){completion(nil,nil,@"配对未成功。请确认选对主机和账号，并用 PS5 当前显示的 8 位码重试。");return;}
        PSConsole *device=[PSConsole new];device.host=host;device.name=@"客厅的 PS5";
        device.identifier=@"010203040506";device.keyID=@"test";
        completion(device,[NSMutableData dataWithLength:32],nil);
    });
}
- (void)cancel{self.cancelled=YES;}
@end
// No hardware enumeration, sessions or camera prompts in window tests.
@interface PSFixtureCard : PSCard
@property(copy) void (^accept)(void);
@property(copy) void (^interrupt)(NSString *);
@property BOOL stopped;
@end
@implementation PSFixtureCard
- (void)start:(void(^)(void))ready failed:(void(^)(NSString *))failure{
    self.accept=ready;self.interrupt=failure;
}
- (void)stop{self.stopped=YES;self.output=nil;}
@end
@interface PSFixtureCardSound : PSCardSound
@property(copy) void (^accept)(void);
@property(copy) void (^interrupt)(NSString *);
@property BOOL stopped;
@end
@implementation PSFixtureCardSound
- (void)start:(void(^)(void))ready failed:(void(^)(NSString *))failure{
    self.accept=ready;self.interrupt=failure;
}
- (void)stop{self.stopped=YES;}
@end
// No network, Keychain or gamepad access. Keep stop and completion separate
// so clicks can be tested while the previous session is still draining.
@interface PSFixtureSession : PSRemote
@property(nonatomic) PSProfile *profile;
@property(nonatomic) NSUInteger stops;
@property(nonatomic) NSUInteger logins;
@property(nonatomic,copy) NSString *address;
@property(nonatomic) NSData *record;
@property(nonatomic) BOOL online;
@property(nonatomic) int reason;
@end
static NSUInteger sessionStarts;
@implementation PSFixtureSession
- (instancetype)initWithProfile:(PSProfile *)p{
    if((self=[super initWithProfile:p]))_profile=[p copy];
    return self;
}
- (void)connect:(NSString *)address registration:(NSData *)record{
    ++sessionStarts;self.address=address;self.record=record;
}
- (BOOL)connected{return _online;}
- (int)quitReasonCode{return _reason;}
- (void)sendState:(ChiakiControllerState)pad{}
- (void)login:(NSString *)digits{if(PSPINValid(digits,4))_logins++;}
- (void)accept{
    _online=YES;self.event(PSConnected,@"");
}
- (void)stop{_stops++;_online=NO;}
- (void)end{
    _online=NO;
    void (^callback)(NSString *,BOOL)=self.ended;
    self.ended=nil;self.event=nil;
    if(callback)callback(_reason?@"模拟连接失败":@"已断开连接",NO);
}
@end
#import "FirstUseMedia.h"
