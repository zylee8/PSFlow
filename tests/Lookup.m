#import <AppKit/AppKit.h>
#import "PSLookup.h"
#import "PSConsole.h"
#ifndef PSFLOW_LOOKUP_TEST
#error Compile with PSFLOW_LOOKUP_TEST
#endif
#define VERIFY(x) do{ if(!(x)){fprintf(stderr,"FAIL at line %d: %s\n",__LINE__,#x);exit(1);} }while(0)
static NSString *page(NSString *action){
    return [NSString stringWithFormat:@"<!doctype html><meta charset=utf-8><main id='psn-account-id-tool'>"
        "<form><input type='text' id='psn-tool-username'><button type=submit>Lookup</button></form>"
        "<div id=psn-tool-status></div><code data-value=accountId></code><code data-value=base64AccountId></code>"
        "</main><script>document.querySelector('form').addEventListener('submit',e=>{e.preventDefault();"
        "const input=document.querySelector('input'),statusDiv=document.querySelector('div'),"
        "num=document.querySelector('code'),b64=document.querySelectorAll('code')[1];"
        "if(input.value==='Example_01'){%@} });</script>",action];
}
static void test(NSWindow *w,NSString *fixture,NSString *name,int expected){
    PSLookup *client=[PSLookup new];client.testPage=fixture;
    // Match the native onboarding sheet. The lookup site is not an editable view.
    __block int calls=0;
    __block NSString *issue=nil;__block NSData *ident=nil;
    [client start:name completion:^(NSData *d,NSString *problem){calls++;ident=d;issue=problem;}];
    if(expected==2)[client cancel];
    NSTimeInterval start=NSProcessInfo.processInfo.systemUptime;
    while(!calls&&NSProcessInfo.processInfo.systemUptime-start<26){
        @autoreleasepool{[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.025]];}
    }
    [client cancel];VERIFY(calls==1);
    printf("Lookup %s, match=%d, message=%s\n",fixture?"fixture":"live",ident.length==8,issue.UTF8String?:"none");fflush(stdout);
    if(expected==0)VERIFY(ident.length==8 && !issue);
    if(expected==1)VERIFY(!ident && issue && ![issue containsString:@"超时"]);
    if(expected==2)VERIFY(!ident&&!issue);
    if(expected==3)VERIFY(!ident&&[issue containsString:@"找不到"]);
}
int main(int argc,const char **argv){@autoreleasepool{
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSWindow *w=[[NSWindow alloc]initWithContentRect:NSMakeRect(100,110,540,355) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.title=@"PSFlow · 账号获取测试";w.ignoresMouseEvents=YES;[w orderBack:nil];
    if(argc>1&&strcmp(argv[1],"--live-negative")==0){test(w,nil,@"F1owTest_2Zx8F11",3);return 0;}
    for(NSString *s in @[@"",@"12345678",@"00P",@"a+b@bb.com",@"名字",@"Bad&user",@"an-overlong-name-1123",@"A-1?b",@"A c",@"'test'"])VERIFY(!PSValidOnlineName(s));
    VERIFY(PSValidOnlineName(@"ABC") && PSValidOnlineName(@"Example_User-123"));
    VERIFY([PSValidatedID(@"18446744073709551615",@"//////////8=") isEqual:PSAccountBytes(@"//////////8=")]);
    VERIFY(!PSValidatedID(@"1",@"AgAAAAAAAAA=")&& !PSValidatedID(@"0",@"AAAAAAAAAAA="));
    test(w,page(@"num.innerText='18446744073709551615';b64.innerText='//////////8=';"),@"Example_01",0);
    test(w,page(@"num.innerText='12345';b64.innerText='AQAAAAAAAAA=';"),@"Example_01",1);
    test(w,page(@"statusDiv.innerText='No exact PSN account was found';"),@"Example_01",3);
    test(w,page(@"input.value='AnotherName';num.innerText='1';b64.innerText='AQAAAAAAAAA=';"),@"Example_01",1);
    test(w,page(@""),@"Example_01",2);
    puts("PASS public lookup validation, isolated WebKit autofill, mismatch rejection, cancellation");
    return 0;
}}
