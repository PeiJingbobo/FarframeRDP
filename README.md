# Farframe RDP

Farframe RDP 是一个原生 macOS RDP 客户端，核心目标是可靠的标准 RDP 兼容性、安全的一键凭据，
以及远程画布聚焦时可控的 macOS 快捷键处理。

项目使用 FreeRDP/WinPR 实现协议层，通过窄 C Bridge 隔离原生指针所有权，以 Metal 显示远程画面，
并由 SwiftUI 与 AppKit 分别负责应用界面和远程窗口、焦点及低层输入行为。

![Farframe RDP 在 macOS 上连接 Windows 桌面](docs/album/Group.png)

## 下载安装

Farframe RDP 支持 macOS 14 及更高版本，发布包同时包含 Apple Silicon 和 Intel 架构。

1. 从 [GitHub Releases](https://github.com/PeiJingbobo/FarframeRDP/releases) 下载最新版本的
   `FarframeRDP-<版本>-universal.dmg` 及对应的 `.dmg.sha256` 文件。
2. 将两个文件放在同一目录并校验下载内容：

   ~~~sh
   cd ~/Downloads
   DMG_CHECKSUM=FarframeRDP-X.Y.Z-universal.dmg.sha256
   shasum -a 256 -c "$DMG_CHECKSUM"
   ~~~

   终端应显示 `OK`。校验失败时不要打开 DMG，请删除文件并重新下载。
3. 打开 DMG，将 `FarframeRDP.app` 拖入其中的 `Applications` 快捷方式，然后从“应用程序”启动。

当前公开 DMG 使用 ad-hoc 签名且尚未公证，因此从网络下载后可能被 Gatekeeper 拦截。确认文件来自本项目
Release 且 SHA-256 校验通过后，可先尝试打开一次，再按照 Apple 的
[安全打开说明](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unidentified-developer-mh40616/mac)，
在“系统设置 → 隐私与安全性”中选择“仍要打开”。

如果图形界面仍然阻止启动，也可以在终端中只移除这个 App Bundle 的下载隔离属性，然后启动：

~~~sh
xattr -dr com.apple.quarantine /Applications/FarframeRDP.app
open /Applications/FarframeRDP.app
~~~

`xattr` 命令会绕过这个副本的首次下载隔离检查。仅在确认下载地址并完成 SHA-256 校验后执行；不要把
目标扩大到 `/Applications`、`~/Downloads` 或其他目录，也不要全局关闭 Gatekeeper。重新下载 App 后，
新副本会再次携带隔离属性。

### 可选：安装 Farframe Tools

Farframe Tools 用于向远端 Windows 11 提供捏合、旋转等增强触控板能力；普通 RDP 连接、鼠标和滚动
不依赖它。安装时必须选择与 Windows 系统架构匹配的 x64 或 ARM64 MSI：

- 可以直接从同一 GitHub Release 下载对应 MSI，并先使用旁边的 `.sha256` 文件校验。
- 也可以连接远端 Windows 后，在远程窗口选择“工具 → 安装 Tools 工具 → 复制到 Windows”，
  再在 Windows 资源管理器中按 `Ctrl+V`，双击匹配架构的 MSI。此路径要求该连接已启用
  Mac 到 Windows 的文件剪贴板。

MSI 按当前用户安装，不要求管理员权限，但目前没有 Authenticode 签名；安装前应核对来源、架构和
SHA-256。安装完成后 Farframe Tools 会出现在开始菜单、桌面和系统托盘中，也可从 Windows 的
“已安装的应用”中卸载。

## 文档入口

- 产品与工程计划：[`docs/Farframe-RDP-Development-Plan.md`](docs/Farframe-RDP-Development-Plan.md)
- 构建与发布脚本：[`scripts/README.md`](scripts/README.md)
- Farframe Tools 开发说明：[`tools/windows/README.md`](tools/windows/README.md)
- 第三方组件与许可证：[`third-party/README.md`](third-party/README.md)

## 工程结构

- **FarframeRDP**：SwiftUI 应用外壳与 AppKit 远程窗口装配。
- **FarframeCore**：稳定标识、错误类型、日志分类和诊断脱敏；以静态框架链接进主程序，避免未签名分发中的动态库签名边界。
- **FarframeRDPBridge**：唯一拥有 FreeRDP instance/context 的窄 C ABI；Swift 只接触不透明句柄。
- **FarframeCoreTests**、**FarframeRDPTests**、**FarframeRDPBridgeTests**：对应模块测试。

## RDP 能力与边界

下表描述 Farframe 已经集成的范围和已知限制。FreeRDP 上游具备某项能力，不等于 Farframe 已经完成集成。

| 能力 | 已集成范围 | 当前边界 |
|---|---|---|
| 连接、安全与生命周期 | IPv4/DNS/自定义端口、TLS/NLA、证书显式决策、会话 UUID 隔离、取消与完整清理 | Windows/Server/域、IPv6、高延迟和丢包环境仍需扩大兼容覆盖 |
| 普通桌面图形 | BGRA 更新、Metal/CAMetalLayer、脏区、缩放、光标；普通桌面可协商 RDPGFX Progressive 和 AVC420/AVC444 | RDPGFX/AVC 的真实高动态画面、性能与更多服务端组合仍需验证 |
| 键盘、鼠标与快捷键 | scan code 键盘、鼠标/滚轮、锁定键、远端输入法策略、焦点/断线释放、应用内快捷键策略 | 非美式物理键盘、扩展鼠标键和增强 CGEventTap 捕获仍需完整环境验证 |
| Profile、凭据与信任 | SwiftData 非秘密配置、Keychain 密码、目标/网关证书信任、一键连接与删除清理 | Keychain/TCC 异常和证书轮换场景需要持续覆盖 |
| 剪贴板 | 双向文本；HTML/RTF、PNG/DIB、普通文件对象和按需文件流 | 文件对象暂不支持目录、Package、符号链接、alias 或路径文本 |
| 音频播放 | `rdpsnd`/Core Audio、会话开关、跟随系统输出切换和断线释放 | Profile 暂不能指定首选本机输出设备 |
| 动态分辨率与多显示器 | `disp` 通道、窗口 resize、当前窗口/全部显示器、布局、DPI 与主屏映射 | 不同 macOS、Retina/非 Retina 组合仍需扩大覆盖 |
| 本地目录重定向 | 每个 Profile 可显式授权一个本地目录；路径规范化和越界检查已接入 | 暂不支持多个独立映射目录 |
| RD Gateway | 独立网关配置、凭据、证书信任，以及网关/目标连接和认证错误分层 | 更多网关产品、代理和企业策略组合仍需验证 |
| RemoteApp | RAIL 启动、参数/工作目录、错误恢复、窗口和会话生命周期 | 暂未接入 RDPGFX Progressive/AVC 图形路径，使用兼容回退路径 |
| 麦克风重定向 | `audin`、TCC 权限、设备选择、不可用设备降级及断线清理 | 更多输入设备与服务端应用组合仍需验证 |
| 自动重连 | 网络类失败后有限、可取消、有状态提示地重建 FreeRDP 会话；认证/证书错误不循环重试 | 尚未实现 RDP Auto-Reconnect Cookie 驱动的协议级会话续接 |
| 设备重定向 | 打印机、智能卡、USB、串口、并口和摄像头保持关闭 | URBDRC、serial、parallel、RDPECAM 及触控/笔输入的 RDPEI 路径尚未集成 |

## 从源码编译运行

### 环境要求

- 一台运行 macOS 14 或更高版本的 Mac；Windows 不能编译或运行 macOS App。
- 完整 Xcode、Xcode Command Line Tools、Git、CMake、Perl，以及 Ninja 或 Make。
- 当前发布工具链为 Xcode 26.2（17C52）和 macOS SDK 26.2；其他版本可用于开发尝试，但不属于已验证的
  发布工具链。
- 首次构建需要网络，以获取清单中固定提交的 FreeRDP、WinPR、OpenSSL 和 OpenH264 源码。

开始前可检查实际工具链：

~~~sh
xcodebuild -version
xcrun --sdk macosx --show-sdk-version
cmake --version
command -v ninja >/dev/null && ninja --version || make --version
git --version
~~~

如果 CMake 或 Ninja 不在 `PATH`，可以分别通过 `FARFRAME_CMAKE`、`FARFRAME_NINJA` 指向可执行文件。
没有显式选择生成器且 Ninja 不可用时，原生依赖脚本会回退到系统 `make`。

### 获取代码与 Debug 运行

~~~sh
git clone https://github.com/PeiJingbobo/FarframeRDP.git
cd FarframeRDP
xcodebuild -list -project FarframeRDP.xcodeproj
/bin/sh scripts/build.sh
open .derivedData/Build/Products/Debug/FarframeRDP.app
~~~

首次执行 `scripts/build.sh` 会按锁定清单构建 arm64 和 x86_64 静态原生依赖，再构建 FarframeRDP scheme。
默认配置为 `Debug`，Derived Data 写入仓库内已忽略的 `.derivedData`，命令行构建使用
`CODE_SIGNING_ALLOWED=NO`。也可以在 Xcode 中打开 `FarframeRDP.xcodeproj`，选择 `FarframeRDP` scheme
与 `My Mac` 后运行；Xcode 自己的 Derived Data 路径可能与上面的命令行路径不同。

### Release、Sanitizer 与自定义输出目录

~~~sh
FARFRAME_CONFIGURATION=Release \
FARFRAME_DERIVED_DATA_PATH=.derivedData-release \
/bin/sh scripts/build.sh

open .derivedData-release/Build/Products/Release/FarframeRDP.app

FARFRAME_CONFIGURATION=Sanitizer \
FARFRAME_DERIVED_DATA_PATH=.derivedData-sanitizer \
/bin/sh scripts/build.sh
~~~

`FARFRAME_CONFIGURATION` 支持 `Debug`、`Release` 和 `Sanitizer`；`FARFRAME_DERIVED_DATA_PATH` 用于隔离
不同配置的构建产物。直接运行 Derived Data 中的 App 只适合开发验证，不等同于安装后或正式 DMG 行为。

### 运行测试

~~~sh
/bin/sh scripts/test.sh
/bin/sh scripts/test-native-bridge.sh

FARFRAME_CONFIGURATION=Release \
FARFRAME_DERIVED_DATA_PATH=.derivedData-release \
/bin/sh scripts/check-app-static-addins.sh .derivedData-release Release
~~~

`scripts/test.sh` 运行 Core、App 和 Bridge 三个 XCTest target，并检查最终 App 保留必需的 FreeRDP 静态
channel add-in；`scripts/test-native-bridge.sh` 使用 ASan/UBSan 验证 Bridge 所有权、线程和内存边界。
真实 RDP 集成测试只从 Git 忽略的本地配置读取端点和临时凭据，具体格式见
[`config/integration.example.json`](config/integration.example.json) 与 [`scripts/README.md`](scripts/README.md)。

## 打包与发布

在没有 Developer ID 证书时，可生成 ad-hoc 签名、未公证的 Universal DMG。当前 ad-hoc 发布配置关闭
Hardened Runtime；本机对比验证表明，相同 Release 优化下启用它会导致 FreeRDP NLA 在认证期间以
`0x2000D` 失败。取得 Developer ID 后，必须恢复 Hardened Runtime、审计所需 runtime exception，
并重新执行真实 Windows 主机验证后才能公证。打包前，x64 与 ARM64 两套 Farframe Tools 发布包必须
已经生成，并分别包含 MSI、`manifest.json` 和 SHA-256 文件：

~~~sh
FARFRAME_TOOLS_X64_PACKAGE_DIR=/path/to/windows-x64 \
FARFRAME_TOOLS_ARM64_PACKAGE_DIR=/path/to/windows-arm64 \
/bin/sh scripts/package-release.sh vX.Y.Z
~~~

发布脚本固定使用 Xcode 26.2（17C52）和 macOS SDK 26.2，这是当前通过真实 NLA 连接验证的工具链。
`vX.Y.Z` 必须与 `Configurations/Base.xcconfig` 中的 `MARKETING_VERSION` 完全一致。产物写入 `.release/`，
包括 `FarframeRDP-X.Y.Z-universal.dmg` 及其 SHA-256 文件。GitHub Action 会显式选择固定 Xcode，
不依赖 runner 随时间变化的默认版本。

推送 `vX.Y.Z` 标签会触发 GitHub Action；标签版本必须与 App 的 `MARKETING_VERSION` 完全一致。
Windows Job 会分别构建 x64 与 ARM64 Farframe Tools MSI，macOS Job 校验清单与 SHA-256 后把两套安装包
嵌入 App，再生成 DMG。成功后 GitHub Release 同时包含 DMG、两套 MSI 及各自的 SHA-256 校验文件。
当前 MSI 明确标记为发布态未签名，并不代表已通过 Authenticode 签名。

## 开发与验证边界

- Windows 电脑可用于浏览和修改共享项目文件；macOS 应用的构建和测试必须在 Mac 上执行。
- 每次构建前应从仓库现状探测真实的 Xcode project/workspace、scheme、SDK、架构和 destination。
- 命令行构建成功不代表 GUI、Keychain、Accessibility、Input Monitoring、Metal、全屏或物理键盘验证通过。
- 真实 Windows 端点和凭据只放在本地未跟踪配置中，不得写入仓库、日志、截图或命令参数。
