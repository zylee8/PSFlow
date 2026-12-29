#pragma once
#import "PSConsole.h"
#import "PSDecoder.h"
#import "PSAudio.h"
#import <chiaki/controller.h>

typedef NS_ENUM(NSInteger, PSConnectionEvent){
    PSConnected,PSLoginRequired,PSRestricted,PSResumed,PSVideoWarning,PSAudioWarning
};
// A positive delay only for recoverable connection stages. Never retries pairing.
int PSRetryDelay(int reason,BOOL opening,BOOL lostLiveSession,NSUInteger previousAttempts);

@interface PSRemote : NSObject
@property(nonatomic,readonly) PSAudio *audio;
@property(nonatomic,readonly) PSDecoder *video;
@property(atomic,readonly) NSUInteger missingFrames;
@property(atomic,readonly) NSUInteger recoveredFrames;
@property(atomic,readonly) NSUInteger inputBytes;
@property(atomic,readonly) NSUInteger requestedKeyframes;
@property(atomic,readonly) int receiveBufferBytes;
@property(atomic,readonly) BOOL connected;
@property(atomic,readonly) int quitReasonCode;
// All UI event and ending callbacks execute on the main queue.
@property(nonatomic,copy) void (^event)(PSConnectionEvent type, NSString *detail);
@property(nonatomic,copy) void (^ended)(NSString *reason, BOOL canReconnect);
- (instancetype)initWithProfile:(PSProfile *)profile;
- (void)connect:(NSString *)address registration:(NSData *)registration;
- (void)login:(NSString *)digits;
- (void)sendState:(ChiakiControllerState)pad;
- (void)stop;
@end
