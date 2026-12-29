#import "PSLookup.h"
#import "PSConsole.h"
#import <WebKit/WebKit.h>

BOOL PSValidOnlineName(NSString *name) {
    if(![name isKindOfClass:NSString.class]||name.length<3||name.length>16)return NO;
    for(NSUInteger i=0;i<name.length;i++){
        unichar c=[name characterAtIndex:i];
        if((c>='a' && c<='z') || (c>='A' && c<='Z'))continue;
        if(i && ((c>='0' && c<='9')||c=='_'||c=='-'))continue;
        return NO;
    }
    return YES;
}
NSData *PSValidatedID(NSString *numeric,NSString *encoded){
    // Keep the decimal value as a string. JavaScript Number loses precision
    // when representing some of the 64-bit identifiers.
    if(![numeric isKindOfClass:NSString.class]||![encoded isKindOfClass:NSString.class])return nil;
    numeric=PSTrim(numeric);encoded=PSTrim(encoded);
    if(numeric.length>20 || !PSPINValid(numeric,numeric.length) || encoded.length!=12)return nil;
    NSData *value=PSAccountBytes(numeric);
    if(value.length!=8 || ![[value base64EncodedStringWithOptions:0]isEqual:encoded])return nil;
    return value;
}

static NSString *const PSLookupHost=@"psnaccountid.com";
static BOOL Approved(NSURL *u){
    return [u.scheme.lowercaseString isEqual:@"https"] && [u.host.lowercaseString isEqual:PSLookupHost] &&
        (!u.port||u.port.integerValue==443) && !u.user && !u.password && (!u.path.length||[u.path isEqual:@"/"]);
}
// These scripts run in an isolated content world and see only a public
// username and the two visible result fields. No session data is inspected.
static NSString *const SubmitName=
@"const root=document.querySelector('#psn-account-id-tool');"
"const input=root?.querySelector('input#psn-tool-username[type=text]');"
"if(!input?.form||root.querySelector('input[type=password]')||!root.querySelector('button[type=submit]'))return false;"
"if(root.querySelector('code[data-value=accountId]')?.innerText?.trim())return false;"
"input.value=name;input.dispatchEvent(new Event('input',{bubbles:true}));"
"input.form.requestSubmit();return true;";
static NSString *const ReadIDs=
@"const root=document.querySelector('#psn-account-id-tool');"
"if(!root||root.querySelector('input[type=password]'))return {state:'changed'};"
"const entered=root.querySelector('input#psn-tool-username[type=text]')?.value?.trim();"
"if(entered?.toLowerCase()!==name.toLowerCase())return {state:'changed'};"
"const read=k=>(root.querySelector('code[data-value='+k+']')?.innerText||'').trim().slice(0,48);"
"const status=(root.querySelector('#psn-tool-status')?.innerText||'').trim().toLowerCase();"
"if(/no exact|not found|could not find|no match|does not exist/.test(status))return {state:'missing'};"
"if(/too many|rate limit|try again|error|temporarily|unavailable|failed|unable/.test(status))return {state:'failure'};"
"const numeric=read('accountId'),encoded=read('base64AccountId');"
"if(!numeric||!encoded)return {state:'pending'};"
"return {state:'result',numeric,encoded};";

@interface PSLookup () <WKNavigationDelegate>
@end
@implementation PSLookup {
    WKWebView *_web;
    WKContentWorld *_world;
    PSLookupResult _done;
    NSString *_online;
    BOOL _sent,_busy,_used;
    NSTimer *_timer;
    NSTimeInterval _start;
}
- (instancetype)init{
    if(!(self=[super init]))return nil;
    WKWebViewConfiguration *cfg=[WKWebViewConfiguration new];
    cfg.websiteDataStore=WKWebsiteDataStore.nonPersistentDataStore;
    cfg.preferences.javaScriptCanOpenWindowsAutomatically=NO;
    cfg.mediaTypesRequiringUserActionForPlayback=WKAudiovisualMediaTypeAll;
    _world=[WKContentWorld worldWithName:@"PSFlowOnlineID"];
    _web=[[WKWebView alloc]initWithFrame:NSMakeRect(0,0,510,325) configuration:cfg];
    _web.navigationDelegate=self;
    _web.allowsBackForwardNavigationGestures=NO;_web.allowsLinkPreview=NO;
    _web.pageZoom=.86;
    return self;
}
- (NSView *)view{return _web;}
- (void)start:(NSString *)name completion:(PSLookupResult)completion{
    NSAssert(NSThread.isMainThread,@"Run on main");
    if(_used || !PSValidOnlineName(name)){completion(nil,@"请填写 PSN 公开昵称，勿输入邮箱或密码。");return;}
    _used=YES;_online=[name copy];_done=[completion copy];_start=NSProcessInfo.processInfo.systemUptime;
    __weak PSLookup *weak=self;
    _timer=[NSTimer timerWithTimeInterval:.35 repeats:YES block:^(NSTimer *t){[weak poll];}];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    NSURL *url=[NSURL URLWithString:@"https://psnaccountid.com/"];
#ifdef PSFLOW_LOOKUP_TEST
    if(self.testPage){[_web loadHTMLString:self.testPage baseURL:url];return;}
#endif
    [_web loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15]];
}
- (void)finish:(NSData *)account issue:(NSString *)issue{
    if(!_done)return;
    PSLookupResult done=_done;
    _done=nil;_online=nil;
    [_timer invalidate];_timer=nil;
    _web.navigationDelegate=nil;[_web stopLoading];
    done(account,issue);
}
- (void)dealloc{[_timer invalidate];_web.navigationDelegate=nil;[_web stopLoading];}
- (void)cancel{[self finish:nil issue:nil];}
- (void)webView:(WKWebView *)w decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void(^)(WKNavigationActionPolicy))decision{
    if(!action.targetFrame){decision(WKNavigationActionPolicyCancel);return;}
    BOOL main=action.targetFrame.isMainFrame;
    BOOL ok=Approved(action.request.URL);
#ifdef PSFLOW_LOOKUP_TEST
    if(self.testPage&&[action.request.URL.absoluteString isEqual:@"about:blank"])ok=YES;
#endif
    if(!main)ok=NO;
    decision(ok?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);
    if(main && !ok)[self finish:nil issue:@"查询页发生跳转，已停止。可以直接填写账号 ID。"];
}
- (void)webView:(WKWebView *)w didFailNavigation:(WKNavigation *)n withError:(NSError *)e{
    if(e.code!=NSURLErrorCancelled)[self finish:nil issue:@"查询页加载失败，可重试或切换为账号 ID。"];
}
- (void)webView:(WKWebView *)webView decidePolicyForNavigationResponse:(WKNavigationResponse *)response
        decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler{
    NSHTTPURLResponse *http=[response.response isKindOfClass:NSHTTPURLResponse.class]?(id)response.response:nil;
    if(response.isForMainFrame&&http.statusCode>=400){
        decisionHandler(WKNavigationResponsePolicyCancel);
        [self finish:nil issue:@"查询网站暂时不可用。请稍后重试，或点「已有账号 ID」。"];
        return;
    }
    decisionHandler(WKNavigationResponsePolicyAllow);
}
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e{
    [self webView:w didFailNavigation:n withError:e];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w{
    [self finish:nil issue:@"查询页进程已关闭，请重试。"];
}
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n{
    if(_sent){[self finish:nil issue:@"页面已更新，请重新查询。"];return;}
    [self poll];
}
- (void)poll{
    if(!_done)return;
    if(NSProcessInfo.processInfo.systemUptime-_start>24){
        [self finish:nil issue:@"查询超时。可重试，或切换到账号 ID 手动填写。"];return;
    }
    if(_busy||_web.loading||!Approved(_web.URL))return;
    _busy=YES;
    BOOL sending=!_sent;
    __weak PSLookup *weak=self;
    [_web callAsyncJavaScript:sending?SubmitName:ReadIDs arguments:@{@"name":_online} inFrame:nil inContentWorld:_world
        completionHandler:^(id result,NSError *error){
        PSLookup *s=weak;if(!s || !s->_done)return;
        s->_busy=NO;
        if(!Approved(s->_web.URL)||error){
            [s finish:nil issue:@"无法读取查询结果。可重试或手动填写账号 ID。"];return;
        }
        if(sending){
            if([result isKindOfClass:NSNumber.class]&&[result boolValue])s->_sent=YES;
            return;
        }
        NSString *state=[result isKindOfClass:NSDictionary.class]?result[@"state"]:nil;
        if([state isEqual:@"pending"])return;
        if([state isEqual:@"missing"]){
            [s finish:nil issue:@"找不到此昵称。请确认在线 ID，或手动填写账号 ID。"];return;
        }
        if([state isEqual:@"failure"]){
            [s finish:nil issue:@"查询服务暂不可用。可以稍后重试或手动填写。"];return;
        }
        if([state isEqual:@"result"]){
            NSData *verified=PSValidatedID(result[@"numeric"],result[@"encoded"]);
            [s finish:verified issue:verified?nil:@"返回的两种 ID 不一致，已停止配对。"];return;
        }
        [s finish:nil issue:@"查询信息已改变，请在 PSFlow 中重新输入昵称。"];
    }];
}
@end
