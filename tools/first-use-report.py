#!/usr/bin/env python3
"""Build the self-contained 0.7.0 QA walkthrough from isolated window captures."""
import argparse
import base64
import html
import re
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--before", required=True, type=Path, help="Previous synthetic first-launch window")
parser.add_argument("--screenshots", required=True, type=Path, help="PSFLOW_CHECK_DIR from the two UI suites")
parser.add_argument("--suite", required=True, type=Path, help="Complete PSFLOW_WINDOW_TEST=1 tests/run.sh log")
parser.add_argument("--output", type=Path, default=Path("reports/first-run.html"))
args = parser.parse_args()
log = args.suite.read_text()
assert not re.search(r"\bFAIL\b|error:|warning:", log), "Only use a clean run"
assert log.count("UI test, local synthetic video only. Image export 1") == 2
assert "Window tests: 0 failure(s)" in log and "First use tests: 0 failure(s)" in log
assert "All integration checks passed." in log and "PASS one live-style" in log
assert "NV12 sample delegate reaches" in log and "actual HEVC hardware decoding" in log
_, old, new = log.split("UI test, local synthetic video only. Image export 1")
windows = old.count(" PASS ")
first = new.count(" PASS ")
rules = re.search(r"Start policies: (\d+) checks passed", log)[1]

panels = [
    ("usb-start", "采集卡", "接好线，点「播放画面和声音」",
     "手柄留在 PS5。绿联 UGREEN 25173 已接入时，首次打开会优先推荐这条路。首次使用需允许相机和麦克风，也可以只播放画面。"),
    ("usb-play", "直连播放", "画面来自采集卡，手柄连主机",
     "窗口上方可以开关声音或停止采集。这里使用本地生成的 1080p 场景测试视频回调和显示。音频设备由测试程序模拟。"),
    ("idle", "找主机", "先进入 PS5 主界面，再点「查找 PS5」",
     "两台设备连同一路由器，打开远程游玩。首次查找时允许本地网络。这里无需输入地址，也无需提前生成倒计时配对码。"),
    ("lan-account", "确认账号", "找到主机后，再确认当前玩家",
     "按页面指引找到 PSN 在线 ID。点击查询会向第三方发送公开昵称。已有账号 ID 可以手动填，跳过外部查询。"),
    ("lan-code", "输入配对码", "最后再打开「配对设备」",
     "输入 PS5 当前显示的 8 位数字。记住配对后下次直接连。登录玩家用的 4 位码单独询问。图中仅有虚构昵称。"),
    ("lan-play", "串流播放", "收到画面后进入播放器",
     "手柄连 Mac，键盘也能用。这里展示的是本地 HEVC 测试片经过硬件解码的画面。截图中的 FPS 不代表实际游戏性能。"),
    ("lan-paired", "再次连接", "已配对，点「连接 PS5」",
     "系统可能要求允许读取钥匙串。若 PS5 处于待机，点「唤醒并连接」后自动等待同一台主机上线。等待可以取消。"),
    ("usb-empty", "没插卡", "没检测到设备时，先看接线图",
     "HDMI 线接采集卡的 HDMI IN，USB 数据线接 Mac。页面会自动复查，也可手动重新检测。只显示已接入，无法保证 HDMI 有信号。"),
    ("usb-microphone", "没声音", "拒绝声音权限后仍可播放画面",
     "点击麦克风权限按钮，或在系统设置的隐私与安全性中允许 PSFlow。恢复后在播放页点「启用声音」。"),
    ("lan-retry", "找不到 PS5", "可以重试，也可检查本地网络权限",
     "页面给出操作入口。默认自动寻找主机。在阻止广播发现的网络中，可以临时指定 PS5 的局域网地址。"),
    ("lan-expired", "配对失败", "过期后换码，无需重填账号",
     "失败后只清空配对码。确认账号、主机无误，再打开配对设备页取新码。也能退回上一步切换账号。"),
    ("old", "旧版首页", "0.6.2 首次打开就显示账号和配对码",
     "采集卡入口位于顶部。使用采集卡的新人容易误以为也要配对，HDMI 声音还要单独打开。可点「采集卡」查看改版结果。"),
]
head = '''<!doctype html>
<html lang="zh-Hans"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>PSFlow 0.7.0 · 首次使用验收</title>
<style>
:root{color-scheme:dark;--ink:#f1f5fb;--muted:#b1c1d5;--accent:#8ae7d1;--line:#324052;--card:#18222f}
*{box-sizing:border-box}
body{margin:0;background:#0d131c;color:var(--ink);font:16px/1.72 -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;-webkit-font-smoothing:antialiased}
main{width:min(1144px,92%);margin:0 auto 68px}
header,footer{display:flex;align-items:center;justify-content:space-between;gap:10px;flex-wrap:wrap}
header{border-bottom:1px solid var(--line);padding:24px 0 20px}
header b{font-size:21px;letter-spacing:-.5px}header b span,a,.sub,summary{color:var(--accent)}
small{font-size:13px;color:#aab9c9}
h1{font-size:clamp(27px,4vw,42px);letter-spacing:-1px;line-height:1.35;margin:32px 0 10px}
p,h2,h3,figure{margin:0}
p,li{color:var(--muted)}
h2{margin:40px 0 16px;font-size:23px}
h3{font-size:20px;line-height:1.45;margin:2px 0 5px}
a{text-underline-offset:4px}
.lead{max-width:920px}
.walk{display:grid;grid-template-columns:172px minmax(0,1fr);gap:22px;padding:30px 0 8px;align-items:start}
.walk input{position:absolute;opacity:0;pointer-events:none;width:1px;height:1px}
.labels{display:grid;gap:4px}
.labels label{cursor:pointer;display:block;padding:8px 14px;color:#bccada;border-radius:9px;font-size:15px;line-height:1.5}
.labels label:hover{background:#243245;color:white}
.labels label:nth-child(3),.labels label:nth-child(8),.labels label:last-child{margin-top:11px}
.stage{min-width:0}
figure{display:none}
figure img{width:100%;max-width:100%;display:block;object-fit:contain}
.screen{border-radius:14px;overflow:hidden;border:1px solid #354251;background:#0a1019}
figcaption{padding:17px 2px 0}
figcaption p{font-size:15px}
.tests{display:grid;grid-template-columns:repeat(3,1fr);border-block:1px solid var(--line);margin:0 0 25px;gap:22px;padding:18px 0}
.tests div{display:flex;gap:15px;align-items:center}
.tests b{color:var(--accent);font-size:32px;line-height:1.2;font-variant-numeric:tabular-nums}
.tests span{color:var(--muted);font-size:14px}
.note{background:var(--card);border-radius:13px;padding:20px 24px}
.note p+p{margin-top:12px}
.note strong{color:var(--ink)}
footer{margin-top:30px;padding-top:20px;border-top:1px solid var(--line);font-size:14px;gap:12px}
footer small{margin-right:auto}
@media(max-width:1030px){.walk{grid-template-columns:minmax(0,1fr);gap:14px}.labels{display:flex;gap:6px;flex-wrap:wrap}.labels label{background:var(--card);margin:0!important;padding:7px 12px;font-size:14px}}
@media(max-width:600px){main{width:91%}header{padding:15px 0}h1{margin-top:22px}.lead{font-size:15px}.walk{padding-top:19px}.labels label{font-size:13px;padding:6px 9px}.tests{grid-template-columns:1fr;gap:9px}.tests b{font-size:24px;min-width:54px}.note{padding:16px}.note p{font-size:15px}figure:not(.play) .screen img{width:100%;height:420px;object-fit:cover;object-position:right center}footer small{width:100%}}
@media print{body{background:#fff;color:#101a25}p,li,.tests span,small{color:#314052}.labels,.walk input,footer{display:none}.walk{display:block}.walk figure{display:block;break-inside:avoid;margin-bottom:1cm}.screen{max-width:82%}.note{background:#f3f6f8}.note strong,.tests b{color:#104d4b}}
'''
parts=[head]
for i in range(len(panels)):
    parts.append(f'#p{i}:checked~.labels label[for="p{i}"]{{background:#244840;color:#99f5df;font-weight:620}}')
    parts.append(f'#p{i}:focus-visible~.labels label[for="p{i}"]{{outline:2px solid #89efda}}')
    parts.append(f'#p{i}:checked~.stage .pic{i}{{display:block}}\n')
parts.append('''</style></head><body><main>
<header><b><span>»</span> PSFlow</b><small>0.7.0　/　首次使用验收　/　2026.12.29</small></header>
<h1>有采集卡，还是用局域网？</h1>
<p class="lead">旧版一打开就让人填账号。现在先选连接方式，按当前步骤操作。选择下方各个页面，可以对照新旧界面，查看失败时如何继续。</p>
<section class="walk" aria-label="切换界面截图">''')
for i in range(len(panels)):
    parts.append(f'<input type="radio" name="screen" id="p{i}" {"checked" if i==0 else ""}>')
parts.append('<div class="labels">')
for i,(_,title,_,_) in enumerate(panels):
    parts.append(f'<label for="p{i}">{html.escape(title)}</label>')
parts.append('</div><div class="stage" aria-live="polite">')
for i,(stem,title,hint,summary) in enumerate(panels):
    path=args.before if stem=="old" else args.screenshots/(stem+'.png')
    png=path.read_bytes()
    assert png.startswith(b'\x89PNG\r\n\x1a\n') and len(png)>10000
    data=base64.b64encode(png).decode('ascii')
    cls="play" if stem.endswith("-play") else "setup"
    parts.append(f'<figure class="pic{i} {cls}"><div class="screen"><img alt="PSFlow · {html.escape(title)}" src="data:image/png;base64,{data}"></div>')
    parts.append(f'<figcaption><h3>{html.escape(hint)}</h3><p>{html.escape(summary)}</p></figcaption></figure>')
parts.append('''</div></section>
<section><h2>这次验证了什么</h2>
<div class="tests">''')
for total,caption in [(first,"项首次使用检查通过"),(windows,"项原生窗口回归通过"),(rules,"项入口、权限和配对码规则通过")]:
    parts.append(f'<div><b>{total}</b><span>{caption}</span></div>')
parts.append('''</div><div class="note">
<p><strong>实际运行</strong>　Apple M1 Pro、macOS 26.5.2。只读检测到一张 UGREEN 25173。通过 PSFlow 原生窗口操作按钮、输入框和菜单，测试视频走真实的 NV12 回调或 HEVC 硬件解码，并经 Metal 呈现。公开昵称查询用虚构昵称验证了未找到时的处理。</p>
<p><strong>隔离测试</strong>　配对成功、钥匙串、主机发现与唤醒、插拔、系统授权和 HDMI 音频设备采用模拟数据。测试程序没有连接用户的主机或接管正在播放的采集卡。画面均为测试窗口，未使用个人账号截图。</p>
<p><strong>仍需实机确认</strong>　新 Mac 上的首次系统授权、真实配对与声音听感，以及没有引导人员时的新用户完成率。当前为本机签名开发版，未经过 Apple 公证。系统设置链接已确认有对应 App 处理，具体页面随系统版本而异。</p>
</div></section>
<footer><small>本页截图已内嵌，可离线查看</small>
<a href="https://www.playstation.com/zh-hans-hk/support/games/playstation-remote-play-on-pc-and-mac/" rel="noreferrer">远程游玩设置</a>
<a href="https://www.playstation.com/zh-hans-hk/support/account/change-online-id/" rel="noreferrer">在线 ID 位置</a>
<a href="https://psnaccountid.com/" rel="noreferrer">第三方查询服务</a>
</footer></main></body></html>''')
args.output.write_text(''.join(parts))
print(f"{args.output}: {len(panels)} local windows. Passed {first} first-use, {windows} UI regression, {rules} policy checks.")
