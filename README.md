# PSFlow for Windows · 0.7.0 预览版 1

[下载 Windows x64 便携包](https://raw.githubusercontent.com/zylee8/PSFlow/windows/downloads/PSFlow-Windows-x64-preview1.zip) · [校验值](downloads/SHA256SUMS) · [完整源码](https://github.com/zylee8/PSFlow/archive/refs/heads/windows.zip) · [Mac 版](https://github.com/zylee8/PSFlow/tree/main)

这是从 PSFlowMac 0.7.0 移植的独立 Windows x64 客户端。PS5 局域网串流、USB HDMI 采集与离线演示共用同一个 Direct3D 11 插帧与显示模块。Windows 平台代码已在 Apple Silicon Mac 上交叉编译。**尚未在 Windows 电脑、真实 PS5 或采集卡上运行。**

## 在 Windows 上试用

将便携包完整解压。目标环境是 Windows 10 1803 及以上或 Windows 11 x64，具备 Windows 媒体功能、Direct3D 11 功能级别 11.0 的显卡和默认播放设备。程序未签名，不需要管理员权限。不要从第三方 DLL 下载站补系统组件。

1. 可以先双击 `check.cmd`。它依次启动 8 个控制台程序和主程序的 WARP 离屏自检，不需要联网、配对或连接设备。若中途停止，记下最后的测试名和返回值。该脚本未在 Windows 上执行。
2. 双击 `PSFlow.exe`，默认是「离线演示」。点击「开始演示」，把插帧从关闭切换到 60 fps，对比彩色圆点的移动轨迹。可在开始前勾选提示音。
3. 点击「停止」后可切换输入。播放中可调音量与插帧目标。F11 或双击画面切换全屏，Esc 退出全屏。界面显示每秒输入帧、成功提交的总帧和其中的插帧数量。屏幕实际显示可能更少。
4. 如需设备接入和错误排查，见 [QUICKSTART.txt](QUICKSTART.txt)。简测细节见 [TESTS.md](TESTS.md)。

| 输入 | 接入方式 | 范围 |
| --- | --- | --- |
| PS5 串流 | 已开启远程游玩的主机，手填局域网 IPv4、数字或 Base64 账号 ID、8 位配对码。先配对再连接。4 位用户登录码可选 | H.264，720p 或 1080p，申请 60 fps。Opus 音频。仅内存保留一个配对，退出后重新配对 |
| 采集卡 | 手选 UVC 视频设备，按需单独选 USB 音频输入。默认不打开音频输入 | 720p 或 1080p，优先 60 Hz，再按分辨率偏好选择。支持 NV12、YUY2 或系统能解码的 MJPEG |
| 离线演示 | 生成 30 fps 合成画面，可选短提示音 | 经过同一 NV12 帧队列、插帧和显示逻辑。没有调用主机或视频采集接口 |

局域网串流使用第一个 XInput 手柄，仅在程序位于前台时发送输入。F1 对应 PS 键，F2 对应触控板按下。采集模式下手柄继续直接连接主机。本版未移植公网穿透、账号查询、自动发现和唤醒、HEVC/HDR、4K 输入、MetalFX、DualSense 原生触觉或 Mac 版全部统计面板。

## 在 Mac 上从源码构建

已验证的主机是 Apple Silicon Mac，使用 Command Line Tools、Bash、Perl、GNU Make、patch、tar、shasum、[llvm-mingw 20250305 UCRT](https://github.com/mstorsjo/llvm-mingw/releases/tag/20250305)、CMake 3.31.6、Ninja 1.11.1。下方命令假设进入解压后的 PSFlow-windows 源码目录。准备工具时才需要网络。若工具已在 PATH 中，直接运行构建步骤。MinGW 需要包含 Clang、windres 和静态 C++ 运行库。本分支的 downloads 目录提供可选的便携包。构建只使用源码和指定工具链，无需 Mac 版工程。

### 可选的临时工具准备

下面的命令只在工程的 build/toolchain 下解包工具或创建虚拟环境。使用新的构建目录，避免覆盖旧文件。工具包校验值是本次构建所用文件的 SHA-256。

```bash
set -e
mkdir -p build/toolchain/llvm
tool="$PWD/build/toolchain"
curl -fL --retry 2 -o "$tool/llvm.tar.xz" \
  https://github.com/mstorsjo/llvm-mingw/releases/download/20250305/llvm-mingw-20250305-ucrt-macos-universal.tar.xz
echo "7fd0b98312f309734889dd0f24f336e8b275c5f1abec21782aaa1d9d62d6a531  $tool/llvm.tar.xz" | shasum -a 256 -c -
tar -xf "$tool/llvm.tar.xz" --strip-components=1 -C "$tool/llvm"
python3 -m venv "$tool/py"
"$tool/py/bin/python3" -m pip install --disable-pip-version-check --no-cache-dir cmake==3.31.6 ninja==1.11.1.4
export PATH="$tool/llvm/bin:$tool/py/bin:$PATH"
```

### 构建与检查

```bash
JOBS=4 bash tools/build.sh
python3 tools/verify-pe.py
```

完整便携目录是 `build/win64/`。脚本先校验 `vendor/src/SHA256SUMS`，再从本地源码编译 libcrypto、Opus、chiaki-ng 和程序。主程序内嵌 HLSL，运行时由 Windows 的 D3DCompile 编译。更改播放器后可执行 `bash tools/build.sh --app-only`。更换工具链或升级依赖时建议使用全新的源码解压目录。尚未在 Windows 本机使用 Visual Studio 构建。核心补丁及依赖版本见 [tools/core/README.md](tools/core/README.md)。

```bash
bash tools/test-host.sh
UBSAN=1 bash tools/test-host.sh
python3 tests/motion.py
UBSAN=1 python3 tests/motion.py
```

以上是宿主机离线检查。另可使用已有的 Mac 原生 OpenSSL 和 Opus 开发库运行 `bash tools/core/host-smoke.sh`。可选的 HLSL 检查需要 glslangValidator，运行 `GLSLANG=/path/to/glslangValidator bash tests/shaders.sh`。重建内置的 12 帧合成测试码流需要带 libx264 的 FFmpeg，命令为 `python3 tests/make_ps5_fixture.py`，会改写 `tests/ps5_fixture.h`。普通构建无需 FFmpeg、glslang 或 Apple 图形框架。

## 代码对应关系与边界

- `src/main.cpp` 与 `src/session.h` 管理 Win32 界面、线程、停止与退出。配对码和登录码没有持久化逻辑。程序不写播放记录、不上传数据。
- `remote.cpp`、`ps5_packets.h`、`PSAccessUnit.h` 和 `ps5_decoder.h` 承接 Mac 版 PSConsole、PSRemote、PSPad、PSDecoder。chiaki-ng 负责协议、纠错和 Opus。视频交给 Media Foundation 的 H.264 MFT，未启用 DXVA。压缩帧候解队列上限为 4，溢出后等关键帧恢复。
- `capture.cpp`、`capture_math.h` 对应 PSCard 和 PSAudio。Media Foundation 异步读取 UVC，按需做色度抽样、量程和矩阵转换。WASAPI 负责选择的输入和两路共享的默认输出，独立环形队列吸收抖动。输入设备与视频设备可能有不同的时钟，未实测长期同步。
- `PSVisual.h`、`PSContentCadence.h` 直接复用，`PSCadence.h` 作 C++ 兼容处理。`timeline.h` 使用 160×90 内容采样和 32×18 切场检查。两路视频统一为 NV12，解码后的单槽队列只保留最新等待帧。切镜、黑场、跳帧或超时减少插帧，连续超时暂时直出原帧。
- `motion.hlsl` 和 `gpu.cpp` 将 Metal 四层亮度金字塔、行打包、对称块匹配、静止候选和运动补偿改为 D3D11 像素着色器。重复纹理残差较大时增加短距离水平及垂直候选。同一对输入共享运动场，按相位变形并在显示时转换 BT.709。与 Mac 版的纹理精度、色度采样及提交机制有差异，不保证逐像素相同。
- 目标为关闭、60、90、120 fps，受当前屏幕刷新率和 GPU 时间限制。低于 60 Hz 时直出原帧。程序从解码或转换后的帧进入共享队列开始计时，按 26 ms 检查原帧是否过期。解码、驱动排队和屏幕扫描仍有耗时。这个数不能代表端到端输入延迟。已提交的 GPU 任务不能撤销，超时后会暂缓新的运动估计。

Windows 接口参考微软的 [H.264 MFT](https://learn.microsoft.com/en-us/windows/win32/medfound/h-264-video-decoder)、[DXGI 等待对象](https://learn.microsoft.com/en-us/windows/win32/api/dxgi1_3/nf-dxgi1_3-idxgiswapchain2-getframelatencywaitableobject) 与 [Present](https://learn.microsoft.com/en-us/windows/win32/api/dxgi/nf-dxgi-idxgiswapchain-present)。

## 许可与归属

PSFlowMac 0.7.0 的 Windows 移植版，沿用 GNU AGPL v3 和第 7 节 OpenSSL 附加许可。详情见 [许可说明](licenses/00-说明.txt) 及 [完整条款](licenses/chiaki-ng.txt)。第三方源码、生成的协议文件和校验值均在 vendor 目录。chiaki-ng 源包重新打包时已去除归档用户、时间戳和扩展属性。文件内容、权限和符号链接保持一致。与 Sony Interactive Entertainment、PlayStation 及 chiaki-ng 项目无隶属或认证关系。请将程序与对应源码包一同保存。
