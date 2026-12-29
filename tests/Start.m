#import "PSStart.h"

static unsigned checks;
#define check(x) do{checks++;if(!(x)){fprintf(stderr,"Start failed line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
int main(void){@autoreleasepool{
    check(PSInitialRoute(PSRouteUnset,1,NO)==PSRouteUSB);
    check(PSInitialRoute(PSRouteUnset,0,NO)==PSRouteLAN);
    check(PSInitialRoute(PSRouteLAN,1,YES)==PSRouteLAN);
    check(PSInitialRoute(PSRouteUSB,0,YES)==PSRouteLAN);
    check(PSInitialRoute(PSRouteUSB,0,NO)==PSRouteUSB);
    check(PSInitialRoute(PSRouteLAN,1,NO)==PSRouteUSB);
    check(PSInitialRoute(PSRouteUnset,-1,NO)==PSRouteLAN);
    check(PSLastRoute()==PSRouteUnset&&!PSChosenVideoOnly());
    PSRememberRoute(PSRouteUSB);PSRememberVideoOnly(YES);
    check(PSLastRoute()==PSRouteUSB&&PSChosenVideoOnly());
    PSRememberRoute(PSRouteLAN);PSRememberRoute(PSRouteUnset);
    check(PSLastRoute()==PSRouteLAN&&PSChosenVideoOnly());
    for(NSString *sample in @[@"00001234",@" 0000 1234 ",@"００００-１２３４",@"0000\n1234",@"0000‑1234"]){
        check([PSPairingDigits(sample) isEqual:@"00001234"]);
    }
    for(NSString *bad in @[@"",@"1122334",@"one12345678",@"1.2.3.4.5.6.7.8",@"00000000A",@"123456789",@"１２３４-abcd",@"123456789012345678901234567890123"]){
        check(!PSPairingDigits(bad));
    }
    for(NSInteger count=-1;count<=2;count++)for(int v=0;v<4;v++)for(int a=0;a<4;a++)
    for(int silent=0;silent<=1;silent++)for(int mute=0;mute<=1;mute++){
        PSStartActions choice=PSCardActions(count,v,a,silent,mute);
        if(count==0||count>1)check(choice.primary==PSStartProbe&&choice.secondary==PSStartNoAction);
        else if(v==AVAuthorizationStatusDenied||v==AVAuthorizationStatusRestricted)
            check(choice.primary==PSStartCameraSettings&&choice.secondary==PSStartNoAction);
        else if(a==AVAuthorizationStatusDenied||a==AVAuthorizationStatusRestricted)
            check(choice.primary==PSStartVideo&&choice.secondary==PSStartAudioSettings);
        else if(mute||silent)check(choice.primary==PSStartVideo&&choice.secondary==PSStartVideoAndAudio);
        else check(choice.primary==PSStartVideoAndAudio&&choice.secondary==PSStartVideo);
    }
    printf("Start policies: %u checks passed (route, privacy, volume, pasted code)\n",checks);
}return 0;}
