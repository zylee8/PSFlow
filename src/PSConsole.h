#pragma once
#import <Foundation/Foundation.h>

// The native client deliberately uses LAN sessions only. All device pairing,
// transport and session authentication are delegated to unmodified libchiaki.
BOOL PSInitializeCore(void);
BOOL PSPrivateAddress(NSString *address);
NSString *PSTrim(NSString *s);
NSData *PSAccountBytes(NSString *text);
BOOL PSPINValid(NSString *pin, NSUInteger digits);

@interface PSConsole : NSObject
@property(nonatomic,copy) NSString *host;
@property(nonatomic,copy) NSString *name;
@property(nonatomic,copy) NSString *identifier;
@property(nonatomic,copy) NSString *keyID;
@property(nonatomic) BOOL standby;
@end

NSArray<PSConsole *> *PSConsoleCandidates(NSArray<PSConsole *> *list,PSConsole *paired);
BOOL PSCanReuseAddress(NSArray<PSConsole *> *list,PSConsole *paired);

// These functions run only on explicit user actions. They may block.
NSArray<PSConsole *> *PSDiscover(NSString **errorMessage);
BOOL PSWake(NSString *host, NSData *registration);
NSData *PSFetchRegistration(NSString *keyID, NSString **failure);
BOOL PSSaveRegistration(NSString *keyID, NSData *registration, NSString **failure);
BOOL PSDeleteRegistration(NSString *keyID, NSString **failure);
PSConsole *PSLoadConsole(void);
void PSRememberConsole(PSConsole *console);

@interface PSPairing : NSObject
// The completion runs on the main queue. Do not log the last parameter.
- (void)pairHost:(NSString *)host account:(NSData *)account pin:(NSString *)pin
      completion:(void(^)(PSConsole *, NSData *, NSString *))completion;
- (void)cancel;
@end

@interface PSProfile : NSObject <NSCopying>
@property(nonatomic) int width;
@property(nonatomic) int bitrate;  // Kbit/s, or 0 for the library preset
@property(nonatomic) BOOL hevc;
@property(nonatomic) int output;   // 0, 2560 or 3840
@property(nonatomic) int targetFPS; // Local display only. PS5 always streams at up to 60.
@property(nonatomic) BOOL reconnect;
@property(nonatomic) float volume;
@property(nonatomic) BOOL cardAudioEnabled;
@property(nonatomic,readonly) int effectiveRate;
+ (instancetype)readSettings;
- (void)save;
- (void)normalize;
@end

