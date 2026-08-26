# Farframe RDP v0.1.12 UI 整改发布验证

## 范围

验证 v0.1.12 发布包含本轮 macOS 窗口、远程工具栏、沉浸式全屏、设置与关于窗口、单会话主窗口生命周期及无窗口重新激活行为，并确认正式 Universal DMG 保持既有安全与运行时约束。

## 前置条件

- 发布标签必须为 `v0.1.12`，并与 Release `MARKETING_VERSION` 完全一致。
- 使用仓库固定的 Xcode 26.2（17C52）和 macOS SDK 26.2。
- Windows/RDP 人工验收只使用操作者提供的本地未跟踪配置；不得在命令、日志或本文档中记录地址、账号、密码或证书材料。
- 正式产物仍是 ad-hoc 签名、未公证版本，不得描述为 Developer ID 签名或已公证。

## 自动化与打包验证

1. 在标签对应的干净源码 worktree 中运行完整 Xcode 测试。
   - 预期：Core、App 与 Bridge 测试全部通过。
2. 校验 `v0.1.12` 与 Release 构建设置版本一致。
   - 预期：`scripts/validate-release-version.sh v0.1.12` 通过。
3. 使用固定工具链与 x64/ARM64 release-unsigned Tools 包执行本地 Universal 打包。
   - 预期：DMG 包含 arm64 与 x86_64，严格 ad-hoc 签名通过，无非系统动态依赖或构建机路径，DMG 与 SHA-256 校验通过。
4. 推送不可变标签并等待 `Package Universal Release` 工作流。
   - 预期：两个 Windows Tools Job 与 macOS 打包 Job 全部成功，Release 为非草稿、非预发布。
5. 从 GitHub Release 重新下载 DMG、两个 MSI 和三份校验文件。
   - 预期：所有 SHA-256 匹配；DMG 可校验和挂载；App 版本为 0.1.12 且包含 arm64、x86_64；内嵌 Tools 与独立 MSI 一致。

## GUI 与真实连接验证

1. 从下载的正式 DMG 安装到 DerivedData 之外的位置并启动。
   - 预期：应用正常启动，主窗口材质、圆角和标题栏无白色断层。
2. 检查设置与关于窗口。
   - 预期：两者采用与主窗口一致的 SwiftUI 视觉范式、材质和圆角。
3. 建立真实 RDP 会话并检查窗口模式与沉浸式全屏工具栏。
   - 预期：工具栏布局、液态玻璃控件、Hover 安全区和全屏退出行为符合对应任务手册。
4. 在窗口与全屏模式分别主动断开，并执行一次被动断开。
   - 预期：远程会话结束后以普通窗口恢复主页面；全屏先退出再恢复，不遗留空白 Space。
5. 关闭主窗口和设置窗口后从 Dock 重新激活应用。
   - 预期：进程保持运行并重新创建主窗口；`Command-Q` 仍可明确退出。

## 证据记录

- 本地与 CI 命令结果、GitHub Actions run URL、Release URL 和资产名称。
- 下载后校验值、Bundle 版本、架构、签名与动态依赖检查结果。
- GUI 与真实 RDP 步骤的通过、失败或未执行状态；截图不得包含真实连接信息。

## 清理与恢复

- 卸载 DMG，删除临时下载、挂载点、独立安装副本和临时 worktree。
- 断开测试会话并恢复测试网络；不要删除用户原有 Profile、Keychain 凭据或证书信任。
- 发布标签一旦公开不得移动或覆盖；发现问题时创建新的补丁版本。

## 当前执行状态

- UI 实现提交：`fc9e398`。
- 发布提交与标签目标：`5dcbd31` / `v0.1.12`。
- 本地干净 worktree 验证：通过。
  - `scripts/validate-release-version.sh v0.1.12`、固定工具链检查与发布安全检查通过。
  - 从固定清单重新构建 arm64、x86_64 与 Universal 原生依赖成功。
  - 完整 Xcode 测试共 176 项通过、0 失败（Core 14、App 152、Bridge 10）。
  - 本地 Universal Release 构建、严格 ad-hoc 签名、自包含运行时、DMG 与内嵌 Tools 校验通过。
  - 从本地 DMG 复制到 DerivedData 外后启动冒烟检查通过，进程正常运行 5 秒。
- GitHub Actions：通过，运行记录为 <https://github.com/PeiJingbobo/FarframeRDP/actions/runs/32998704008>。
  - Windows Tools arm64、Windows Tools x64、Universal DMG 与 Release 发布任务全部成功。
- GitHub Release：<https://github.com/PeiJingbobo/FarframeRDP/releases/tag/v0.1.12>，非草稿、非预发布。
  - `FarframeRDP-0.1.12-universal.dmg`：SHA-256 `a4fc144f795b6c1a02c561fada2d361f7af1d65fe973f0691ddec9a194e3c992`。
  - `FarframeTools-0.1.4-windows-x64.msi`：SHA-256 `4033763d8f2dae26e20044eb746918bc800fdacadac5efcd64ed1278a7fae73f`。
  - `FarframeTools-0.1.4-windows-arm64.msi`：SHA-256 `fd5a8fcbb465ab12ba68c4a63b21a151dd1b975fb2a142615737e1aab3b2ea77`。
- 下载后正式产物验证：通过。
  - 三份发布校验文件均匹配，DMG 校验与挂载通过。
  - Bundle 版本为 0.1.12，可执行文件包含 x86_64 与 arm64，严格签名和自包含运行时检查通过。
  - DMG 内嵌的 x64/arm64 Tools MSI 与对应独立 Release 资产逐字节一致。
  - 从下载版 DMG 复制到 DerivedData 外后启动冒烟检查通过，进程正常运行 5 秒。
- 正式下载版的视觉 GUI 检查与真实 Windows TLS/NLA RDP 连接人工验收：未执行；需要具备安全测试配置的操作者完成上述 GUI 与真实连接步骤。
