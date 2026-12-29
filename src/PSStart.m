#import "PSStart.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/IOKitKeys.h>

NSInteger PSCardUSBCount(void){
    // Match a single product in the USB registry. No cameras, serial numbers,
    // sessions, screen access or local network requests during app launch.
    CFMutableDictionaryRef matching=IOServiceMatching("IOUSBHostDevice");
    if(!matching)return -1;
    NSDictionary *wanted=@{@"USB Product Name":@"UGREEN 25173"};
    CFDictionarySetValue(matching,CFSTR(kIOPropertyMatchKey),(__bridge CFDictionaryRef)wanted);
    io_iterator_t it=IO_OBJECT_NULL;
    if(IOServiceGetMatchingServices(kIOMainPortDefault,matching,&it)!=KERN_SUCCESS)return -1;
    NSInteger count=0;io_object_t object;
    while((object=IOIteratorNext(it))){
        ++count;IOObjectRelease(object);
    }
    IOObjectRelease(it);
    return count;
}
PSRoute PSInitialRoute(PSRoute last,NSInteger detected,BOOL paired){
    if(last==PSRouteLAN && paired)return PSRouteLAN;
    if(detected==1)return PSRouteUSB;
    if(last==PSRouteUSB&&!paired)return PSRouteUSB;
    return PSRouteLAN;
}
PSStartActions PSCardActions(NSInteger detected,AVAuthorizationStatus video,AVAuthorizationStatus audio,
                             BOOL preferSilent,BOOL muted){
    if(detected==0||detected>1)return (PSStartActions){PSStartProbe,PSStartNoAction};
    if(video==AVAuthorizationStatusDenied||video==AVAuthorizationStatusRestricted)
        return (PSStartActions){PSStartCameraSettings,PSStartNoAction};
    if(audio==AVAuthorizationStatusDenied||audio==AVAuthorizationStatusRestricted)
        return (PSStartActions){PSStartVideo,PSStartAudioSettings};
    if(preferSilent||muted)return (PSStartActions){PSStartVideo,PSStartVideoAndAudio};
    return (PSStartActions){PSStartVideoAndAudio,PSStartVideo};
}
// Accept a pasted 1234 5678, common separators and full-width numerals.
// Reject mixed prose rather than silently extracting a code from a message.
NSString *PSPairingDigits(NSString *text){
    if(!text.length||text.length>32)return nil;
    NSMutableString *digits=[NSMutableString stringWithCapacity:8];
    for(NSUInteger i=0;i<text.length;i++){
        unichar c=[text characterAtIndex:i];
        if(c=='-'||c==0x2011||c==0x2013||[NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:c])continue;
        if(c>=0xff10&&c<=0xff19)c-=0xff10-'0';
        if(c<'0'||c>'9'||digits.length==8)return nil;
        [digits appendFormat:@"%C",c];
    }
    return digits.length==8?[digits copy]:nil;
}
#ifndef PSFLOW_UI_TEST
static NSString *const lastRouteKey=@"PSFlow.LastRoute.1";
static NSString *const videoOnlyKey=@"PSFlow.VideoOnly.1";
#else
static PSRoute ephemeralRoute;
static BOOL ephemeralSilent;
#endif
PSRoute PSLastRoute(void){
#ifdef PSFLOW_UI_TEST
    return ephemeralRoute;
#else
    NSInteger raw=[NSUserDefaults.standardUserDefaults integerForKey:lastRouteKey];
    return raw==PSRouteLAN||raw==PSRouteUSB?raw:PSRouteUnset;
#endif
}
void PSRememberRoute(PSRoute route){
    if(route!=PSRouteLAN&&route!=PSRouteUSB)return;
#ifdef PSFLOW_UI_TEST
    ephemeralRoute=route;
#else
    [NSUserDefaults.standardUserDefaults setInteger:route forKey:lastRouteKey];
#endif
}
BOOL PSChosenVideoOnly(void){
#ifdef PSFLOW_UI_TEST
    return ephemeralSilent;
#else
    return [NSUserDefaults.standardUserDefaults boolForKey:videoOnlyKey];
#endif
}
void PSRememberVideoOnly(BOOL silent){
#ifdef PSFLOW_UI_TEST
    ephemeralSilent=silent;
#else
    [NSUserDefaults.standardUserDefaults setBool:silent forKey:videoOnlyKey];
#endif
}

