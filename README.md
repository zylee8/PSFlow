# PSFlow for Mac

在 Mac 上玩 PS5，给原生 30 帧的游戏实时插帧。可以走局域网串流，也可以直读 HDMI 采集卡。两种模式都能在同一个窗口对照原画和补帧效果。

**开源免费** · Apple 芯片 Mac · macOS 15.5 或更高版本 · 非官方客户端

[下载 Mac 版](https://github.com/zylee8/PSFlow/releases/latest/download/PSFlow-Mac.zip) · [版本说明和完整源码](https://github.com/zylee8/PSFlow/releases/latest) · [使用指南](GUIDE.md) · [测试说明](VERIFICATION.md)

![PSFlow 内置离线演示，左侧原画，右侧实时插帧。界面中的 FPS 是上屏计数。](docs/comparison.png)

*图中的风景是内置的离线演示。接好主机后，按 ⌘B 就能用同样的方式看游戏画面。*

## 选一种接法

| | 局域网串流 | 采集卡直连 |
| --- | --- | --- |
| 适合谁 | 没有采集卡，希望无线连接 | 已有采集卡，想让画面少受局域网波动影响 |
| 准备 | Mac 与 PS5 接入同一路由器，在 PS5 上启用远程游玩并选好玩家 | PS5 的 HDMI 接采集卡输入，采集卡 USB 接 Mac。当前支持绿联 UGREEN 25173 |
| 开始 | 选「局域网串流」→「查找 PS5」，按提示完成首次配对 | 选「采集卡直连」→「播放画面和声音」，或选「仅播放画面」 |
| 手柄 | 连到 Mac | 直接连到 PS5 |
| 限制 | 到帧不稳会卡顿，补帧无法弥补长时间断流 | 需要采集卡，设备内部也会引入延迟 |

两种接法都不需要启动 OBS 或官方串流应用。暂时没有主机时，可以先试「离线演示」。

<details>
<summary>查看两种模式的首次使用界面</summary>

![局域网串流的查找界面](docs/stream.png)

![采集卡直连的画面和声音入口](docs/capture.png)

</details>

## 第一次打开

1. 在 [Releases](https://github.com/zylee8/PSFlow/releases/latest) 下载 `PSFlow-Mac.zip`，解压后保留完整的 `PSFlow.app`。同一页有校验文件 `SHA256SUMS` 和完整源码包 `PSFlow-Source.zip`。
2. 当前版本使用本机临时签名，未经过 Apple 公证。macOS 可能阻止首次启动。请先核对下载来源和校验值，阅读 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)，也可以直接从源码构建。
3. 串流需要本地网络权限。采集卡的视频和音频分别使用 macOS 的相机、麦克风权限。只看画面可以不授权声音。独立采集无需 PSN 账号。
4. 串流第一次配对可以手动填写账号 ID。点「查询账号」会把公开在线 ID 发送到第三方 [psnaccountid.com](https://psnaccountid.com/)。记住配对后，配对凭据存放在 Mac 钥匙串。请勿在公开问题或截图里留下账号、配对码、主机地址和设备标识。

## 画面会有什么变化

遇到游戏每秒渲染约 30 帧、视频每秒传来约 60 帧的情况，输入可能是 `A A B B`。PSFlow 识别重复节奏，等到 B 到达后，在 Mac 上用 Metal 估计运动，尝试显示 `A → 中间帧 → B`。两种来源共用同一套处理。

- **看效果**　按 ⌘B，左侧保留原帧，右侧自动插帧。沿着栏杆或窗框匀速转动镜头。两边共用时间线，这个对照只能比较画面变化。
- **选目标**　⌘1、⌘2、⌘3 对应 60、90、120 fps。来不及生成就少补，优先显示新原帧。目标档位没有锁帧保证，屏幕刷新率也会影响结果。
- **看数据**　FPS 是最近一秒 Metal 确认上屏的画面数，包含重复画面和生成画面。它不能代表游戏引擎的渲染速度。按「显示 → 最近一分钟播放统计」可检查收帧和显示间隔。

插帧不改变主机的渲染、游戏逻辑或手柄采样。快速转身、遮挡和细线处可能出现重影或变形。对操作延迟敏感时建议先试 60 档。

## 在本机构建

安装含 macOS 15.5 或更新 SDK 的 Xcode 命令行工具，在本项目目录运行

```sh
bash build.sh
open build/PSFlow.app
```

默认构建静态链接仓库中的 arm64 依赖，支持离线编译。第三方源码快照、许可证和重建步骤均随项目提供。测试还需要 Python 3 和带 libx264、libx265 的 FFmpeg。

```sh
bash tests/run.sh
bash tools/package.sh
```

详见 [构建和测试指南](GUIDE.md)、[测试范围](VERIFICATION.md) 与 [依赖清单](licenses/00-说明.txt)。

## 许可与致谢

PSFlow 采用 [GNU AGPL v3 及 OpenSSL 附加许可](LICENSE)。局域网串流基于 [chiaki-ng 的 libchiaki](https://github.com/chiaki-ng/chiaki-ng/tree/f30da0aaeb96fc0026cc03683153f682352e7d7c)。各依赖保留自己的版权和授权条款。

这是独立开发的非官方客户端，与 Sony Interactive Entertainment、PlayStation 和 chiaki-ng 项目没有隶属关系。
