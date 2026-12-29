#pragma once
#import <AVFoundation/AVFoundation.h>
#import <CoreMediaIO/CMIOHardware.h>

// Some UVC devices report AVCaptureDevice.inUseByAnotherApplication as
// false even during capture. Query only this device, without retaining its UID.
static inline BOOL PSCardAlreadyRunning(AVCaptureDevice *device){
    if(device.inUseByAnotherApplication)return YES;
    CFStringRef uid=(__bridge CFStringRef)device.uniqueID;
    if(!uid)return NO;
    CMIODeviceID found=kCMIODeviceUnknown;
    CMIOObjectPropertyAddress lookup={kCMIOHardwarePropertyDeviceForUID,kCMIOObjectPropertyScopeGlobal,kCMIOObjectPropertyElementMain};
    AudioValueTranslation request={&uid,sizeof(uid),&found,sizeof(found)};
    UInt32 used=0;
    if(CMIOObjectGetPropertyData(kCMIOObjectSystemObject,&lookup,0,NULL,sizeof(request),&used,&request) ||
        found==kCMIODeviceUnknown)return NO;
    CMIOObjectPropertyAddress active={kCMIODevicePropertyDeviceIsRunningSomewhere,kCMIOObjectPropertyScopeGlobal,kCMIOObjectPropertyElementMain};
    UInt32 busy=0;
    return !CMIOObjectGetPropertyData(found,&active,0,NULL,sizeof(busy),&used,&busy) && busy;
}
