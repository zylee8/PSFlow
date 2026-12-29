#pragma once
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

// Only successful playback and an explicit sound choice are remembered.
// Presence on USB is not evidence of a working HDMI signal.
typedef NS_ENUM(NSInteger, PSRoute) { PSRouteUnset, PSRouteLAN, PSRouteUSB };
typedef NS_ENUM(NSInteger, PSSetupStep) { PSSetupFind, PSSetupAccount, PSSetupCode };
typedef NS_ENUM(NSInteger, PSCardIntent) { PSCardResume, PSCardWithSound, PSCardPictureOnly };
typedef NS_ENUM(NSInteger, PSStartAction) {
    PSStartVideoAndAudio, PSStartVideo, PSStartCameraSettings, PSStartAudioSettings,
    PSStartProbe, PSStartNoAction
};
typedef struct {
    PSStartAction primary, secondary;
} PSStartActions;
NSInteger PSCardUSBCount(void);
PSRoute PSInitialRoute(PSRoute last,NSInteger detected,BOOL paired);
PSStartActions PSCardActions(NSInteger detected,AVAuthorizationStatus video,AVAuthorizationStatus audio,
                             BOOL preferSilent,BOOL muted);
NSString *PSPairingDigits(NSString *text);
PSRoute PSLastRoute(void);
void PSRememberRoute(PSRoute route);
BOOL PSChosenVideoOnly(void);
void PSRememberVideoOnly(BOOL silent);

