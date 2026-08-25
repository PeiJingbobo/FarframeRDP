# 剪贴板默认值与 Tools 安装菜单人工验证手册

## 1. 元数据

- 任务 ID：clipboard-defaults-and-tools-menu
- 任务标题：新建 Profile 剪贴板默认值与 Tools 安装菜单禁用态
- 手册状态：部分通过
- 最近更新日期：2026-08-25

## 2. 验证目标

验证新建 Profile 默认开启文本、格式化文本、图像和文件剪贴板，默认允许双向传输且不在每次传输文件前询问；同时验证未启用文件剪贴板的远程会话会禁用复制 Tools 安装包操作并在菜单中说明原因。

## 3. 前置条件

- 使用包含本任务修改的本地 Debug 或 Release 构建。
- Mac 处于已解锁的图形会话。
- 准备一个可连接的测试 Windows RDP 环境；连接信息与凭据仅从本地未跟踪配置提供。
- App 安装包中包含可验证的 Farframe Tools MSI。

## 4. 验证步骤

| 编号 | 操作 | 预期结果 | 证据 | 状态 |
|---|---|---|---|---|
| 1 | 新建一个远程会话 Profile，打开剪贴板设置但不保存。 | 总开关、文本、格式化文本、图像、文件均默认开启，方向为双向；“每次传输文件前询问”默认关闭。 | 设置页截图，不包含真实主机或账号信息。 | 未执行 |
| 2 | 保存 Profile，再次进入编辑。 | 第 1 步中的默认值均被正确持久化。 | 脱敏后的设置页截图。 | 未执行 |
| 3 | 创建或编辑另一个 Profile，关闭文件剪贴板后连接 Windows，反复打开远程窗口的 Tools 安装菜单，并尝试点击复制项。 | “复制到 Windows 剪贴板（未启用文件剪贴板）”始终显示为禁用且无法点击；“在“访达”中打开安装包目录”仍可用。 | 操作者确认问题已解决。 | 通过 |
| 4 | 为同一 Profile 开启文件剪贴板并重新连接，再次打开菜单。 | 菜单恢复为“复制到 Windows 剪贴板”并可执行；复制后可在 Windows 资源管理器粘贴 MSI。 | 菜单截图及不含路径隐私的粘贴结果。 | 未执行 |

## 5. 失败与边界场景

| 编号 | 操作 | 预期安全行为 | 状态 |
|---|---|---|---|
| F1 | 打开一个由旧版本创建、仅启用文本剪贴板的 Profile。 | 旧 Profile 不被静默改成全部剪贴板能力开启。 | 未执行 |
| F2 | App 构建中不包含 Tools MSI。 | Tools 安装父菜单保持不可用，不触发复制或崩溃。 | 未执行 |

## 6. 清理与恢复

1. 删除本次创建的测试 Profile，不改动操作者原有 Profile。
2. 删除测试中粘贴到 Windows 的 MSI 副本。
3. 关闭测试远程会话，确认无遗留文件传输。

## 7. 本次执行记录

- 执行日期：2026-08-25
- 执行人：操作者（步骤 3）；Codex（自动化）
- 环境摘要：macOS，arm64，Xcode 17，禁用代码签名的 Debug 测试构建
- 结果：自动化测试通过；人工步骤 3 通过，其余人工步骤待执行
- 失败项与脱敏证据：无
- 尚未验证项：人工步骤 1、2、4、F1、F2
- 残余风险/兼容限制：真实 RDP 文件剪贴板能力与 MSI 粘贴仍需在 Windows 环境人工验证。

补充修复：关闭安装包子菜单自身的 AppKit 自动菜单校验，避免子菜单展开时重新启用复制操作。

自动化验证命令：

```sh
xcodebuild -project FarframeRDP.xcodeproj -scheme FarframeRDP -configuration Debug -destination 'platform=macOS' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO -only-testing:FarframeRDPTests/Phase7Tests -only-testing:FarframeRDPTests/FarframeRDPTests/testToolsInstallerMenuOffersClipboardAndFinderActions test
xcodebuild -project FarframeRDP.xcodeproj -scheme FarframeRDP -configuration Debug -destination 'platform=macOS' -derivedDataPath .derivedData CODE_SIGNING_ALLOWED=NO test
```

结果：定向测试 19 项通过；完整测试共 158 项通过（FarframeCore 14、FarframeRDP 134、Bridge 10），无失败。
