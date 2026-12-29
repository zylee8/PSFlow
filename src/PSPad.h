#pragma once
#import <Foundation/Foundation.h>
#import <chiaki/controller.h>

@interface PSPad : NSObject
@property(nonatomic,copy) void (^send)(ChiakiControllerState pad);
@property(nonatomic,readonly) NSString *deviceName;
- (BOOL)key:(unsigned short)key pressed:(BOOL)pressed;
- (void)poll;
- (void)releaseAll;
- (void)pressHome;
@end

