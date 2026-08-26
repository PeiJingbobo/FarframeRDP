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
- 本地完整测试、干净 worktree Release 打包、正式标签工作流、下载后产物验证：待执行。
- 正式下载版 GUI 与真实 RDP 人工验收：待执行。
