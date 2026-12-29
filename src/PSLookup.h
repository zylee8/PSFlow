#pragma once
#import <AppKit/AppKit.h>

// Public Online ID only. Never pass a login email, password, IP address,
// console PIN or pairing record to the lookup helper.
BOOL PSValidOnlineName(NSString *name);
NSData *PSValidatedID(NSString *numeric,NSString *encoded);
typedef void (^PSLookupResult)(NSData *account,NSString *message);

@interface PSLookup:NSObject
@property(nonatomic,readonly) NSView *view;
- (void)start:(NSString *)name completion:(PSLookupResult)completion;
- (void)cancel;
#ifdef PSFLOW_LOOKUP_TEST
@property(nonatomic,copy) NSString *testPage;
#endif
@end
