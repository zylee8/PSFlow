# 局域网串流核心

在工程根目录执行 `bash tools/core.sh`。脚本会校验随附的源包，使用本机的交叉工具链编译 Windows x64 静态库，并链接一个离线测试程序。它只写入工程的 `build/deps/`。源码包内保留的 `vendor/generated/takion.pb.*` 来自 PSFlowMac，因此构建时不需要运行协议代码生成器。

已使用 macOS ARM64、llvm-mingw 20250305 UCRT、CMake 3.31.6 和 Ninja 1.11.1 构建。请将上述工具的可执行文件目录加入当前终端的 PATH。另需要 Bash、Perl、GNU Make、patch、tar，以及 shasum 或 sha256sum。默认使用 4 个并发任务，可用 `JOBS=2 bash tools/core.sh` 调整。OpenSSL 的构建日志保存在 `build/deps/ssl.log`。切换工具链或源码版本时请使用新的构建目录。

## 源码与改动

- 继承 PSFlowMac 的 chiaki-ng 1.10.1、gf-complete、Jerasure、nanopb、Opus 1.6.1 和 OpenSSL 3.6.4 源码。原始许可及作者信息位于项目的 `licenses/` 和各源包内。
- 为 Windows 版限定局域网直连范围，`lan.patch` 在构建目录内修改 common、session、ctrl、regist 四个实现文件的副本。它拒绝缺失主机地址和 PSN 穿透模式，并移除仅服务于公网穿透的调用。局域网配对、视频接收、纠错、控制器反馈、音频解码和协议加密使用原有实现。原始压缩包保持不变。
- 此构建未包含 PSN 穿透、网页登录、UPnP、AIA 证书下载或 FFmpeg 视频解码器。核心未依赖 libcurl、libevent、json-c 或 miniupnpc。视频交给 Windows Media Foundation。

## 离线探针

`tools/core/smoke.c` 先检查缺失主机参数的注册和会话能否在联网前返回错误，再用 Opus 编码 20 毫秒的 48 kHz 双声道静音，通过 chiaki 的解码回调核对声道、采样率和每声道 960 个采样点。它不会启动串流或音视频设备。

- 在 Windows 电脑上运行 `build\deps\core-smoke.exe`。交叉编译脚本只完成链接。
- 在 Mac 上可另行运行 `bash tools/core/host-smoke.sh`。它使用相同的 LAN 源码副本、系统 Clang 和已有的 Mac 原生 OpenSSL 与 Opus 开发库。默认读取 `/opt/homebrew/opt/openssl@3`、`/opt/homebrew/opt/opus`，可通过 `OPENSSL_ROOT` 与 `OPUS_ROOT` 指定其他位置。

成功时退出码为 0 并输出 `LAN guard and 20 ms stereo Opus round trip OK`。此测试不能验证 Windows 运行环境、实际主机配对、音画同步或硬件性能。
