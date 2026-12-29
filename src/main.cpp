// PSFlow Windows preview, based on PSFlowMac 0.7.0
// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
#include <winsock2.h>
#include <windows.h>
#include <commctrl.h>
#include <mfapi.h>
#include <cmath>
#include <string>
#include "session.h"
#include "ps5_packets.h"

namespace ps {
namespace {
constexpr COLORREF paper=RGB(247,248,251),ink=RGB(24,34,52),sub=RGB(76,92,116),
    blue=RGB(26,89,220),navy=RGB(11,21,39),faint=RGB(229,235,244),white=RGB(255,255,255);
enum Control {
    TabLAN=101,TabCard,TabDemo,Host,Account,PairPin,Login,Pair,Forget,
    Camera,Microphone,Refresh,Tone,Width,Target,Volume,Start,Stop,Full
};
struct Item {HWND handle;int mode;int id;};
std::wstring read(HWND control){
    wchar_t s[256]{};
    GetWindowTextW(control,s,256);
    return s;
}
void label(HWND control,const std::wstring &s){if(read(control)!=s)SetWindowTextW(control,s.c_str());}
void fill(HDC dc,RECT r,COLORREF color){
    SetDCBrushColor(dc,color);FillRect(dc,&r,(HBRUSH)GetStockObject(DC_BRUSH));
}
void text(HDC dc,RECT r,const wchar_t *s,HFONT font,COLORREF color,UINT flags=DT_SINGLELINE|DT_VCENTER|DT_LEFT){
    SelectObject(dc,font);SetTextColor(dc,color);SetBkMode(dc,TRANSPARENT);
    DrawTextW(dc,s,-1,&r,flags|DT_NOPREFIX);
}
int index(HWND h){return int(SendMessageW(h,CB_GETCURSEL,0,0));}
void add(HWND box,const wchar_t *s){SendMessageW(box,CB_ADDSTRING,0,LPARAM(s));}
void selectIndex(HWND h,int i){SendMessageW(h,CB_SETCURSEL,i,0);}
unsigned refreshRate(HWND hwnd){
    MONITORINFOEXW info{};info.cbSize=sizeof(info);
    DEVMODEW dm{};dm.dmSize=sizeof(dm);
    if(GetMonitorInfoW(MonitorFromWindow(hwnd,MONITOR_DEFAULTTONEAREST),&info)&&
        EnumDisplaySettingsW(info.szDevice,ENUM_CURRENT_SETTINGS,&dm)&&dm.dmDisplayFrequency>=24){
        unsigned n=dm.dmDisplayFrequency;
        if(n==59||n==89||n==119)n++;
        return std::min(n,240u);
    }
    return 60;
}
struct Window {
    HWND root=nullptr,surface=nullptr,status=nullptr,metrics=nullptr;
    HINSTANCE app{};
    std::vector<Item> controls;
    std::vector<Device> cams,mics;
    std::unique_ptr<Session> active;
    Source page=Demo;
    bool full=false,closing=false,cancel=false,playing=false;
    WINDOWPLACEMENT position{sizeof(position)};
    double scale=1,previous=0;
    unsigned lastIn=0,lastOut=0,lastGen=0;
    HFONT normal{},small{},bold{},title{},hero{};
    HBRUSH background=CreateSolidBrush(paper);
    int px(double n) const{return int(std::lround(n*scale));}
    HWND ctrl(int id) const{return GetDlgItem(root,id);}
    ~Window(){
        for(auto f:{normal,small,bold,title,hero})if(f)DeleteObject(f);
        DeleteObject(background);
    }
    HFONT font(int height,int weight,const wchar_t *name=L"Microsoft YaHei UI"){
        return CreateFontW(-px(height),0,0,0,weight,FALSE,FALSE,FALSE,DEFAULT_CHARSET,OUT_DEFAULT_PRECIS,
                           CLIP_DEFAULT_PRECIS,CLEARTYPE_QUALITY,DEFAULT_PITCH,name);
    }
    HWND make(const wchar_t *type,int id,const wchar_t *s,DWORD style,int x,int y,int w,int h,
              int mode=-1,HFONT face=nullptr,DWORD ex=0){
        HWND obj=CreateWindowExW(ex,type,s,WS_CHILD|style,px(x),px(y),px(w),px(h),
                          root,HMENU(INT_PTR(id)),app,nullptr);
        SendMessageW(obj,WM_SETFONT,WPARAM(face?face:normal),TRUE);
        controls.push_back({obj,mode,id});
        return obj;
    }
    HWND caption(const wchar_t *s,int x,int y,int w,int h,int mode=-1,HFONT f=nullptr){
        return make(L"STATIC",-1,s,SS_LEFT|SS_NOPREFIX,x,y,w,h,mode,f?f:small);
    }
    HWND button(int id,const wchar_t *s,int x,int y,int w,int h,int mode=-1){
        return make(L"BUTTON",id,s,BS_OWNERDRAW|WS_TABSTOP,x,y,w,h,mode,bold);
    }
    HWND combo(int id,int x,int y,int w,int mode=-1){
        HWND c=make(L"COMBOBOX",id,L"",CBS_DROPDOWNLIST|WS_TABSTOP|WS_VSCROLL|CBS_HASSTRINGS,
                    x,y,w,230,mode);
        SendMessageW(c,CB_SETITEMHEIGHT,WPARAM(-1),px(23));
        return c;
    }
    void entry(int id,int x,int y,int w,int length,bool masked,bool numeric=false){
        auto c=make(L"EDIT",id,L"",WS_TABSTOP|ES_AUTOHSCROLL|WS_BORDER|
                (masked?ES_PASSWORD:0)|(numeric?ES_NUMBER:0),x,y,w,28,Lan);
        SendMessageW(c,EM_SETLIMITTEXT,length,0);
        SendMessageW(c,EM_SETMARGINS,EC_LEFTMARGIN|EC_RIGHTMARGIN,MAKELPARAM(px(5),px(5)));
    }
    void create(){
        normal=font(15,400);small=font(13,400);bold=font(14,600);
        title=font(27,700,L"Segoe UI");hero=font(23,600);
        caption(L"PSFlow",20,13,138,42,-1,title);
        caption(L"WINDOWS   /   0.7.0",164,28,146,25);
        button(TabLAN,L"PS5 串流",20,68,97,36);
        button(TabCard,L"采集卡",121,68,93,36);
        button(TabDemo,L"离线演示",218,68,94,36);
        caption(L"PS5 局域网 IPv4 地址",20,120,288,21,Lan);
        entry(Host,20,141,292,15,false);
        caption(L"账号 ID  ·  数字或 Base64",20,181,292,21,Lan);
        entry(Account,20,202,292,20,true);
        caption(L"8 位配对码",20,242,137,21,Lan);
        caption(L"4 位登录码（可选）",171,242,145,21,Lan);
        entry(PairPin,20,263,140,8,true,true);entry(Login,171,263,141,4,true,true);
        button(Pair,L"配对 PS5",20,304,140,33,Lan);
        button(Forget,L"清除配对",171,304,141,33,Lan);
        caption(L"仅本次运行保留配对。无需输入 PSN 密码。",20,350,295,44,Lan);
        caption(L"视频设备",20,120,292,21,Card);
        combo(Camera,20,142,292,Card);
        caption(L"音频输入  ·  选择采集卡对应的 USB 音频",20,185,298,21,Card);
        combo(Microphone,20,208,292,Card);
        button(Refresh,L"刷新设备",20,258,292,36,Card);
        caption(L"请确认 HDMI 线接到采集卡的 IN 接口。\r\n优先选择 60 Hz，支持 720p 和 1080p。",20,315,296,74,Card);
        caption(L"先试试看",20,126,292,38,Demo,hero);
        caption(L"演示画面以每秒 30 帧生成。\r\n切换「插帧目标」，观察圆点边缘和\r\n移动轨迹的变化。",20,179,291,86,Demo,normal);
        make(L"BUTTON",Tone,L"每两秒播放一声提示音",BS_AUTOCHECKBOX|WS_TABSTOP,20,278,292,30,Demo);
        caption(L"演示无需连接主机或打开采集设备。\r\n播放时可调整音量，按 F11 切换全屏。",20,328,292,60,Demo);
        caption(L"输入分辨率",20,409,141,22);
        caption(L"插帧目标",171,409,142,22);
        auto width=combo(Width,20,432,140);
        add(width,L"1080p");add(width,L"720p");selectIndex(width,0);
        auto rate=combo(Target,171,432,141);
        for(auto s:{L"关闭",L"60 fps",L"90 fps",L"120 fps"})add(rate,s);
        selectIndex(rate,1);
        caption(L"音量",20,485,54,26);
        auto volume=make(TRACKBAR_CLASSW,Volume,L"",TBS_HORZ|TBS_NOTICKS|WS_TABSTOP,68,480,244,36);
        SendMessageW(volume,TBM_SETRANGE,TRUE,MAKELPARAM(0,100));
        SendMessageW(volume,TBM_SETPOS,TRUE,65);
        button(Start,L"开始演示",20,533,185,45);
        button(Stop,L"停止",215,533,97,45);
        caption(L"画面按屏幕刷新率和可用时间自动调整。",20,595,294,42);
        button(Full,L"全屏   F11",332,15,112,35);
        metrics=caption(L"",350,23,440,24,-1,bold);
        status=caption(L"",350,550,500,50,-1,normal);
        surface=CreateWindowExW(0,L"PSFlow.Video",L"",WS_CHILD|WS_VISIBLE,
            0,0,1,1,root,nullptr,app,this);
        SetTimer(root,1,150,nullptr);
        select(Demo);
    }
    void devices(){
        auto video=ctrl(Camera),audio=ctrl(Microphone);
        SendMessageW(video,CB_RESETCONTENT,0,0);
        SendMessageW(audio,CB_RESETCONTENT,0,0);
        cams=cameras();mics=microphones();
        add(video,cams.empty()?L"未发现视频设备":L"请选择 USB 采集卡");
        add(audio,L"关闭音频输入");
        for(auto &item:cams)add(video,item.name.c_str());
        for(auto &item:mics)add(audio,item.name.c_str());
        for(auto h:{video,audio}){
            selectIndex(h,0);
            SendMessageW(h,CB_SETDROPPEDWIDTH,px(420),0);
        }
    }
    void select(Source src){
        if(active)return;
        page=src;
        if(page==Card)devices();
        label(ctrl(Start),page==Lan?L"连接 PS5":page==Card?L"开始采集":L"开始演示");
        label(status,page==Lan?L"在 PS5 的「远程游玩」里选择「关联设备」，输入账号 ID 和配对码，先配对再连接。":
            page==Card?L"请选择视频设备。为避免误开麦克风，音频输入默认关闭。":
            L"点击「开始演示」检查画面。连接真实设备前，可以先试试不同的插帧目标。");
        update();
    }
    void update(){
        for(auto c:controls){
            bool visible=!full&&(c.mode==-1||c.mode==int(page));
            ShowWindow(c.handle,visible?SW_SHOWNA:SW_HIDE);
            bool enabled=true;
            if(c.id==Stop)enabled=active&&!cancel;
            else if(c.id==Full)enabled=active&&!active->pairing;
            else if(c.id!=-1&&c.id!=Target&&c.id!=Volume)enabled=!active;
            EnableWindow(c.handle,enabled);
            if(c.id>=TabLAN&&c.id<=TabDemo)InvalidateRect(c.handle,nullptr,TRUE);
        }
        if(!playing)InvalidateRect(surface,nullptr,TRUE);
        layout();
    }
    void layout(){
        if(!surface)return;
        RECT r{};GetClientRect(root,&r);
        if(full){MoveWindow(surface,0,0,r.right,r.bottom,TRUE);return;}
        int x=px(332),w=r.right-x-px(20);
        MoveWindow(surface,x,px(68),w,std::max(1,int(r.bottom)-px(152)),TRUE);
        MoveWindow(status,x,r.bottom-px(65),w,px(60),TRUE);
        MoveWindow(metrics,x,px(23),w-px(124),px(35),TRUE);
        MoveWindow(ctrl(Full),r.right-px(132),px(15),px(112),px(35),TRUE);
        InvalidateRect(root,nullptr,FALSE);
    }
    void toggle(){
        if(!full&&(!active||active->pairing))return;
        if(!full){
            GetWindowPlacement(root,&position);
            MONITORINFO info{sizeof(info)};
            GetMonitorInfoW(MonitorFromWindow(root,MONITOR_DEFAULTTONEAREST),&info);
            RECT r=info.rcMonitor;full=true;
            SetWindowLongPtrW(root,GWL_STYLE,WS_POPUP|WS_VISIBLE|WS_CLIPCHILDREN);
            SetWindowPos(root,HWND_TOP,r.left,r.top,r.right-r.left,r.bottom-r.top,SWP_FRAMECHANGED);
        } else {
            full=false;
            SetWindowLongPtrW(root,GWL_STYLE,WS_OVERLAPPEDWINDOW|WS_VISIBLE|WS_CLIPCHILDREN);
            SetWindowPlacement(root,&position);
            SetWindowPos(root,nullptr,0,0,0,0,SWP_FRAMECHANGED|SWP_NOMOVE|SWP_NOSIZE|SWP_NOZORDER);
        }
        update();SetFocus(root);
    }
    void settings(){
        if(!active)return;
        unsigned rates[]={0,60,90,120};
        active->stats.target=rates[std::clamp(index(ctrl(Target)),0,3)];
        active->stats.volume=int(SendMessageW(ctrl(Volume),TBM_GETPOS,0,0));
        active->stats.screen=refreshRate(surface);
    }
    void start(bool pair){
        if(active)return;
        Settings s;
        if(page==Lan){
            s.host=read(ctrl(Host));
            if(!lan::privateHost(s.host)){label(status,L"请输入 PS5 的局域网 IPv4 地址。");return;}
            if(pair){
                s.account=read(ctrl(Account));s.pin=read(ctrl(PairPin));
                uint8_t id[8]{};
                if(!lan::accountBytes(s.account,id)||!lan::digits(s.pin,8)){
                    label(status,L"请填写数字或 Base64 账号 ID 和 8 位配对码。");return;
                }
                label(ctrl(PairPin),L"");label(ctrl(Account),L"");
            }else{
                if(!paired(s.host)){label(status,L"请先配对此地址的 PS5。");return;}
                s.login=read(ctrl(Login));
                if(!s.login.empty()&&!lan::digits(s.login,4)){
                    label(status,L"登录码应为 4 位数字，没有可留空。");return;
                }
                label(ctrl(Login),L"");
            }
        }else if(page==Card){
            int v=index(ctrl(Camera))-1,a=index(ctrl(Microphone))-1;
            if(v<0||size_t(v)>=cams.size()){label(status,L"请先选择要打开的视频采集卡。");return;}
            s.camera=cams[v].id;
            if(a>=0&&size_t(a)<mics.size())s.microphone=mics[a].id;
        }
        s.width=index(ctrl(Width))==1?1280:1920;
        bool tone=page==Demo&&SendMessageW(ctrl(Tone),BM_GETCHECK,0,0)==BST_CHECKED;
        cancel=false;previous=seconds();lastIn=lastOut=lastGen=0;
        try {
            active=std::make_unique<Session>();
            settings();
            active->start(surface,page,std::move(s),pair,tone);
            label(status,active->message());
        }catch(...){active.reset();label(status,L"无法创建播放线程。");}
        update();
    }
    void halt(){
        if(!active||cancel)return;
        cancel=true;active->stop=true;
        label(status,L"正在停止…");update();
    }
    void tick(){
        if(active&&active->done){
            auto note=active->message();
            active.reset();playing=false;
            if(closing){DestroyWindow(root);return;}
            if(full)toggle();
            label(status,cancel?L"已停止。":note);
            update();
        }
        if(!active||active->pairing){
            auto msg=L"屏幕  "+std::to_wstring(refreshRate(surface))+L" Hz     /     ";
            label(metrics,msg+(active?L"正在配对":page==Lan&&paired(read(ctrl(Host)))?L"已配对":L"待机"));
            if(active&&!cancel)label(status,active->message());
            return;
        }
        if(!cancel)label(status,active->message());
        auto &m=active->stats;
        if(!playing && m.submitted>0)playing=true;
        double now=seconds(),dt=now-previous;
        if(dt<1.)return;
        m.screen=refreshRate(surface);
        unsigned in=active->input.delivered,out=m.submitted,gen=m.generated;
        auto rate=[dt](unsigned n){return std::to_wstring(std::lround(n/dt));};
        std::wstring line=std::to_wstring(m.screen.load())+L" Hz   /   输入 "+rate(in-lastIn)+
            L"    提交 "+rate(out-lastOut)+L"    其中插帧 "+rate(gen-lastGen)+L" 帧/秒";
        label(metrics,line);
        previous=now;lastIn=in;lastOut=out;lastGen=gen;
    }
    void draw(const DRAWITEMSTRUCT &item){
        int id=item.CtlID;
        bool tab=id>=TabLAN&&id<=TabDemo;
        bool chosen=tab&&id-TabLAN==page;
        bool off=(item.itemState&ODS_DISABLED)&&!chosen;
        bool primary=id==Start||chosen;
        COLORREF bg=off?faint:primary?blue:faint;
        if(item.itemState&ODS_SELECTED)bg=primary?RGB(15,59,181):RGB(208,221,241);
        auto dc=item.hDC;RECT r=item.rcItem;
        fill(dc,r,paper);
        SetDCBrushColor(dc,bg);
        SelectObject(dc,GetStockObject(DC_BRUSH));SelectObject(dc,GetStockObject(NULL_PEN));
        RoundRect(dc,r.left,r.top,r.right,r.bottom,px(12),px(12));
        text(dc,r,read(item.hwndItem).c_str(),bold,off?RGB(138,150,170):primary?white:ink,
             DT_CENTER|DT_VCENTER|DT_SINGLELINE);
        if(item.itemState&ODS_FOCUS){InflateRect(&r,-4,-4);DrawFocusRect(dc,&r);}
    }
    void standby(HWND hwnd,HDC dc){
        RECT bounds{};GetClientRect(hwnd,&bounds);
        fill(dc,bounds,navy);
        int x=bounds.right/2,y=bounds.bottom/2;
        for(int j=0;j<5;j++){
            int top=px(14+std::sin(j*.85)*18);
            int l=x+px(15*(j-2));
            fill(dc,{l-px(4),y-px(57)-top,l+px(4),y-px(57)+top},
                 RGB(73+27*j,140+20*j,250));
        }
        text(dc,{0,y-px(6),bounds.right,y+px(38)},page==Lan?L"PS5 局域网串流":page==Card?L"USB 采集卡":L"插帧演示",
            hero,white,DT_SINGLELINE|DT_CENTER|DT_VCENTER);
        text(dc,{0,y+px(46),bounds.right,y+px(75)},page==Lan?L"配对后连接主机   /   H.264 + Opus":
            page==Card?L"选择 HDMI 视频与音频设备":L"合成画面   /   30 fps   /   本地生成",
            normal,RGB(155,180,209),DT_SINGLELINE|DT_CENTER|DT_VCENTER);
    }
    LRESULT handle(UINT msg,WPARAM wp,LPARAM lp){
        switch(msg){
        case WM_CREATE:create();return 0;
        case WM_SIZE:layout();return 0;
        case WM_GETMINMAXINFO:{
            if(!full){
                RECT r{0,0,px(885),px(625)};
                AdjustWindowRect(&r,WS_OVERLAPPEDWINDOW,FALSE);
                reinterpret_cast<MINMAXINFO*>(lp)->ptMinTrackSize={r.right-r.left,r.bottom-r.top};
            }
            return 0;
        }
        case WM_ERASEBKGND:{
            RECT r{};GetClientRect(root,&r);
            fill(HDC(wp),r,paper);
            if(!full)fill(HDC(wp),{px(20),px(392),px(312),px(393)},RGB(212,221,233));
            return 1;
        }
        case WM_CTLCOLORSTATIC:case WM_CTLCOLORBTN:{
            HDC dc=HDC(wp);SetBkColor(dc,paper);
            SetTextColor(dc,HWND(lp)==metrics||HWND(lp)==status?ink:sub);
            return LRESULT(background);
        }
        case WM_DRAWITEM:{
            auto &item=*reinterpret_cast<DRAWITEMSTRUCT*>(lp);
            if(item.CtlType==ODT_BUTTON){draw(item);return TRUE;}
            break;
        }
        case WM_HSCROLL:settings();return 0;
        case WM_COMMAND:{
            int id=LOWORD(wp);
            if(id==Target&&HIWORD(wp)==CBN_SELCHANGE)settings();
            if(HIWORD(wp)!=BN_CLICKED)return 0;
            if(id>=TabLAN&&id<=TabDemo)select(Source(id-TabLAN));
            if(id==Refresh&&!active)devices();
            if(id==Start||id==Pair)start(id==Pair);
            if(id==Stop)halt();
            if(id==Full)toggle();
            if(id==Forget&&!active){
                forget();
                for(auto control:{Account,PairPin,Login})label(ctrl(control),L"");
                label(status,L"已清除本次运行的配对信息。");
            }
            return 0;
        }
        case WM_TIMER:tick();return 0;
        case WM_CLOSE:
            if(active){closing=true;halt();return 0;}
            DestroyWindow(root);return 0;
        case WM_DESTROY:
            KillTimer(root,1);forget();PostQuitMessage(0);return 0;
        }
        return DefWindowProcW(root,msg,wp,lp);
    }
    static LRESULT CALLBACK proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp){
        auto *s=reinterpret_cast<Window*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
        if(msg==WM_NCCREATE){
            s=static_cast<Window*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            s->root=hwnd;
            SetWindowLongPtrW(hwnd,GWLP_USERDATA,LONG_PTR(s));
        }
        return s?s->handle(msg,wp,lp):DefWindowProcW(hwnd,msg,wp,lp);
    }
    static LRESULT CALLBACK canvas(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp){
        auto *s=reinterpret_cast<Window*>(GetWindowLongPtrW(hwnd,GWLP_USERDATA));
        if(msg==WM_NCCREATE){
            s=static_cast<Window*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            SetWindowLongPtrW(hwnd,GWLP_USERDATA,LONG_PTR(s));
        }
        if(msg==WM_ERASEBKGND)return 1;
        if(s&&msg==WM_PAINT){
            PAINTSTRUCT paint{};auto dc=BeginPaint(hwnd,&paint);
            if(!s->playing)s->standby(hwnd,dc);
            EndPaint(hwnd,&paint);return 0;
        }
        if(s&&msg==WM_LBUTTONDBLCLK){s->toggle();return 0;}
        return DefWindowProcW(hwnd,msg,wp,lp);
    }
    int run(HINSTANCE instance,int show){
        app=instance;
        INITCOMMONCONTROLSEX common{sizeof(common),ICC_BAR_CLASSES|ICC_STANDARD_CLASSES};
        InitCommonControlsEx(&common);
        RECT work{};SystemParametersInfoW(SPI_GETWORKAREA,0,&work,0);
        int w=work.right-work.left,h=work.bottom-work.top;
        scale=std::min({GetDpiForSystem()/96.,(w-28)/890.,(h-84)/630.});
        scale=std::max(.73,scale);
        WNDCLASSW wc{};
        wc.hInstance=app;wc.hCursor=LoadCursorW(nullptr,IDC_ARROW);
        wc.hIcon=LoadIconW(nullptr,IDI_APPLICATION);wc.lpfnWndProc=proc;
        wc.lpszClassName=L"PSFlow.Player";wc.style=CS_HREDRAW|CS_VREDRAW;
        if(!RegisterClassW(&wc))return 2;
        wc.lpszClassName=L"PSFlow.Video";wc.lpfnWndProc=canvas;wc.style=CS_DBLCLKS;
        if(!RegisterClassW(&wc))return 3;
        RECT area{0,0,std::min(px(1160),w-36),std::min(px(675),h-84)};
        AdjustWindowRect(&area,WS_OVERLAPPEDWINDOW,FALSE);
        int ww=area.right-area.left,hh=area.bottom-area.top;
        if(!CreateWindowExW(WS_EX_CONTROLPARENT,L"PSFlow.Player",L"PSFlow    /    Windows 预览版",
            WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN,work.left+(w-ww)/2,work.top+(h-hh)/2,
            ww,hh,nullptr,nullptr,app,this))return 4;
        ShowWindow(root,show);UpdateWindow(root);
        MSG msg{};
        while(GetMessageW(&msg,nullptr,0,0)>0){
            if(msg.message==WM_KEYDOWN){
                if(msg.wParam==VK_F11||(msg.wParam==VK_ESCAPE&&full)){
                    if(!(msg.lParam&(1LL<<30)))toggle();
                    continue;
                }
                if(msg.wParam==VK_TAB){
                    auto next=GetNextDlgTabItem(root,GetFocus(),GetKeyState(VK_SHIFT)<0);
                    if(next)SetFocus(next);
                    continue;
                }
            }
            TranslateMessage(&msg);DispatchMessageW(&msg);
        }
        return int(msg.wParam);
    }
};
}
}
int WINAPI wWinMain(HINSTANCE app,HINSTANCE,LPWSTR cmd,int show){
    ps::ComScope com;
    if(FAILED(com.hr))return 10;
    if(!wcscmp(cmd,L"--self-test")){
        try {return ps::Display::probe();}
        catch(const std::wstring &s){OutputDebugStringW(s.c_str());return 20;}
        catch(...){return 23;}
    }
    WSADATA ws{};
    if(WSAStartup(MAKEWORD(2,2),&ws))return 11;
    if(FAILED(MFStartup(MF_VERSION))){
        MessageBoxW(nullptr,L"Media Foundation 不可用，请检查 Windows 媒体功能。",L"PSFlow",MB_ICONERROR);
        WSACleanup();return 12;
    }
    int rc=ps::Window{}.run(app,show);
    MFShutdown();WSACleanup();return rc;
}
