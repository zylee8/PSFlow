#import "PSPad.h"
#import <GameController/GameController.h>
#import <Carbon/Carbon.h>

static int16_t axis(float v){
    if(!isfinite(v)||fabsf(v)<.055f)return 0;
    return (int16_t)lroundf(fmaxf(-1,fminf(1,v))*32767.f);
}
static uint8_t pressure(float v){return (uint8_t)lroundf(fmaxf(0,fminf(1,v))*255.f);}

@implementation PSPad{
    BOOL _keys[128],_home;
    ChiakiControllerState _last,_touches;
    int8_t _touchID[2];
    BOOL _sent;
}
- (instancetype)init{
    if(!(self=[super init]))return nil;
    chiaki_controller_state_set_idle(&_last);chiaki_controller_state_set_idle(&_touches);
    _touchID[0]=_touchID[1]=-1;
    return self;
}
- (GCController *)controller {
    GCController *current=GCController.current;
    if(current.extendedGamepad)return current;
    for(GCController *c in GCController.controllers)if(c.extendedGamepad)return c;
    return nil;
}
- (NSString *)deviceName {
    GCController *c=[self controller];
    if(!c)return @"键盘";
    if([c.extendedGamepad isKindOfClass:GCDualSenseGamepad.class])return @"DualSense";
    return c.vendorName?:@"游戏手柄";
}
- (void)applyTouch:(GCControllerDirectionPad *)finger slot:(int)i{
    float x=finger.xAxis.value,y=finger.yAxis.value;
    if(!finger || (x==0 && y==0) || !isfinite(x) || !isfinite(y)){
        if(_touchID[i]>=0)chiaki_controller_state_stop_touch(&_touches,_touchID[i]);
        _touchID[i]=-1;
    } else {
        uint16_t u=lroundf(fminf(1,fmaxf(0,(x+1)*.5f))*1919.f);
        uint16_t v=lroundf(fminf(1,fmaxf(0,(1-y)*.5f))*1079.f);
        if(_touchID[i]<0)_touchID[i]=chiaki_controller_state_start_touch(&_touches,u,v);
        else chiaki_controller_state_set_touch_pos(&_touches,_touchID[i],u,v);
    }
}
- (void)dispatch:(ChiakiControllerState)s{
    if(!_sent || !chiaki_controller_state_equals(&_last,&s)){
        _last=s; _sent=YES;if(self.send)self.send(s);
    }
}
- (void)releaseAll{
    memset(_keys,0,sizeof(_keys));_home=NO;
    chiaki_controller_state_set_idle(&_touches);_touchID[0]=_touchID[1]=-1;
    [self dispatch:_touches];_sent=NO;
}
- (void)pressHome{
    _home=YES;[self poll];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
        if(self->_home){self->_home=NO;[self poll];}
    });
}
- (BOOL)key:(unsigned short)key pressed:(BOOL)pressed{
    switch(key){
        case kVK_UpArrow:case kVK_DownArrow:case kVK_LeftArrow:case kVK_RightArrow:
        case kVK_Space:case kVK_Return:case kVK_Delete:case kVK_Tab:
        case kVK_ANSI_A:case kVK_ANSI_D:case kVK_ANSI_W:case kVK_ANSI_S:
        case kVK_ANSI_I:case kVK_ANSI_K:case kVK_ANSI_J:case kVK_ANSI_L:
        case kVK_ANSI_Q:case kVK_ANSI_E:case kVK_ANSI_1:case kVK_ANSI_3:
        case kVK_ANSI_2:case kVK_ANSI_T:case kVK_ANSI_Z:case kVK_ANSI_X:
        case kVK_ANSI_O:case kVK_ANSI_C:case kVK_ANSI_P:break;
        default:return NO;
    }
    if(_keys[key]!=pressed){_keys[key]=pressed;[self poll];}
    return YES;
}
- (void)poll{
    GCExtendedGamepad *p=self.controller.extendedGamepad;
    GCControllerDirectionPad *f0=nil,*f1=nil;
    BOOL touch=NO;
    if([p isKindOfClass:GCDualSenseGamepad.class]){
        GCDualSenseGamepad *d=(GCDualSenseGamepad *)p;
        touch=d.touchpadButton.pressed;f0=d.touchpadPrimary;f1=d.touchpadSecondary;
    }else if([p isKindOfClass:GCDualShockGamepad.class]){
        GCDualShockGamepad *d=(GCDualShockGamepad *)p;
        touch=d.touchpadButton.pressed;f0=d.touchpadPrimary;f1=d.touchpadSecondary;
    }
    [self applyTouch:f0 slot:0];[self applyTouch:f1 slot:1];
    ChiakiControllerState s=_touches;
#define K(key) _keys[kVK_##key]
#define B(cond,name) if(cond)s.buttons|=CHIAKI_CONTROLLER_BUTTON_##name
    B(p.buttonA.pressed||K(Return)||K(Space),CROSS);
    B(p.buttonB.pressed||K(Delete),MOON);
    B(p.buttonX.pressed||K(ANSI_Z),BOX);B(p.buttonY.pressed||K(ANSI_X),PYRAMID);
    B(p.leftShoulder.pressed||K(ANSI_Q),L1);B(p.rightShoulder.pressed||K(ANSI_E),R1);
    B(p.leftThumbstickButton.pressed||K(ANSI_2),L3);B(p.rightThumbstickButton.pressed||K(ANSI_T),R3);
    B(p.dpad.up.pressed||K(UpArrow),DPAD_UP);B(p.dpad.down.pressed||K(DownArrow),DPAD_DOWN);
    B(p.dpad.left.pressed||K(LeftArrow),DPAD_LEFT);B(p.dpad.right.pressed||K(RightArrow),DPAD_RIGHT);
    B(p.buttonMenu.pressed||K(ANSI_O),OPTIONS);B(p.buttonOptions.pressed||K(ANSI_C),SHARE);
    B(p.buttonHome.pressed||K(ANSI_P)||_home,PS);B(touch||K(Tab),TOUCHPAD);
    s.l2_state=K(ANSI_1)?255:pressure(p.leftTrigger.value);
    s.r2_state=K(ANSI_3)?255:pressure(p.rightTrigger.value);
    s.left_x=axis(K(ANSI_A)||K(ANSI_D)?(K(ANSI_D)-K(ANSI_A)):p.leftThumbstick.xAxis.value);
    s.left_y=axis(K(ANSI_W)||K(ANSI_S)?(K(ANSI_S)-K(ANSI_W)):-p.leftThumbstick.yAxis.value);
    s.right_x=axis(K(ANSI_J)||K(ANSI_L)?(K(ANSI_L)-K(ANSI_J)):p.rightThumbstick.xAxis.value);
    s.right_y=axis(K(ANSI_I)||K(ANSI_K)?(K(ANSI_K)-K(ANSI_I)):-p.rightThumbstick.yAxis.value);
#undef K
#undef B
    [self dispatch:s];
}
@end
