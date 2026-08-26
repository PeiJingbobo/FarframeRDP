# README 内容基线清理人工验证手册

## 1. 元数据

- 任务 ID：readme-content-baseline
- 任务标题：恢复 README 产品与安装内容并移除任务管理内容
- 手册状态：不适用（确定性文本检查已通过）
- 最近更新日期：2026-08-26

## 2. 验证目标

确认项目根目录 README 承担产品介绍、下载安装、能力边界、工程结构、构建和发布说明，不包含任务编号、
任务队列、阶段推进状态、任务看板入口或任务交付要求；安装步骤必须与发布产物和应用内实际入口一致。

## 3. 前置条件与安全测试数据

- 在待验证提交的项目根目录执行检查。
- 不需要启动应用、连接 Windows 主机或提供任何端点、账号、证书与凭据。

## 4. 验证步骤

1. 阅读 README 的全部标题和段落。
   - 预期结果：内容仅涉及产品、宣传图、架构、能力、构建、发布和通用验证边界。
2. 搜索 `TangoForge`、`docs/task`、`任务`、`Phase`、`阶段`、`行动计划`、`工作顺序` 和 `manual-verification`。
   - 预期结果：README 中无匹配。
3. 检查 README 中的相对 Markdown 链接。
   - 预期结果：每个链接目标均存在。
4. 对照发布脚本、Release workflow、部署目标和应用内 Tools 菜单检查安装说明。
   - 预期结果：DMG/MSI 名称、支持系统、架构、校验方式、签名限制、`xattr` 目标和菜单路径均与实现一致。
5. 对照构建与测试脚本检查 README 的源码命令。
   - 预期结果：依赖、配置变量、Derived Data、App 产物路径、测试入口和打包前置条件均与脚本一致。
6. 查看 README 的 Git 差异。
   - 预期结果：产品、构建和发布信息保留；删除项只属于任务管理或阶段记录语境。

## 5. 证据与当前结果

- 执行环境：macOS，项目根目录；未使用网络、账号、端点或凭据。
- 关键词扫描：通过，README 中无 `TangoForge`、`docs/task`、`任务`、`Phase`、`阶段`、
  `行动计划`、`工作顺序`、`manual-verification` 或 `backlog`。
- 相对链接检查：通过，README 的 7 个相对链接目标均存在且受 Git 管理。
- 外部安装链接检查：通过；GitHub Releases 与 Apple 安全打开说明均返回 HTTP 200。
- 宣传图检查：通过；`docs/album/Group.png` 为 1279×824 RGBA PNG，README 使用相对路径引用。
- 安装内容核对：通过；已对照 `Configurations/Base.xcconfig`、`scripts/package-release.sh`、
  `.github/workflows/release.yml`、应用内 Tools 菜单实现及历史 README 的发布说明。
- 未签名启动说明：通过；`xattr` 仅删除 `/Applications/FarframeRDP.app` 的
  `com.apple.quarantine`，并明确警告不得扩大路径或关闭 Gatekeeper。
- 源码命令核对：通过；相关脚本及示例配置均存在，4 个直接引用的 shell 脚本通过 `/bin/sh -n`。
- 空白与补丁格式检查：`git diff --check` 通过。
- 差异审阅：README 保留并补全产品、安装、能力、工程、构建和发布说明，删除任务管理与阶段记录内容。

## 6. 清理与恢复

本验证只读取文本，不产生应用数据或外部状态，无需清理。若发现误删，可依据 README 的 Git 历史
逐段恢复产品或构建说明，不应整体回退工作树或覆盖其他文件。

## 7. 已知限制与不适用说明

- 人工运行应用不适用：本改动不改变可执行代码、构建设置、协议行为或用户界面。
- 自动化替代证据：确定性关键词扫描、相对链接存在性检查及 Git 差异审阅。
