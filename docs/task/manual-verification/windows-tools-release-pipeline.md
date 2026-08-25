# Windows Tools 双架构发布流水线人工验证

## 范围

验证标签触发的 GitHub Actions 能构建 Farframe Tools x64 与 ARM64 MSI，把两套经清单和 SHA-256
校验的安装包嵌入 macOS App，并在同一 GitHub Release 中发布 DMG、两个 MSI 和三个校验文件。

## 前置条件

1. 使用无真实端点、账号、证书或签名身份的发布标签。
2. 标签去掉 `v` 后与 `Configurations/Base.xcconfig` 的 `MARKETING_VERSION` 一致。
3. GitHub hosted `windows-2025` 与 `macos-26` runner 可用。
4. 准备一台 Windows 11 x64 和一台 Windows 11 ARM64 测试机；只使用一次性本地测试账号。
5. 当前流水线没有 Authenticode、Developer ID 或公证凭据，所有验证必须保留“未签名/未公证”边界。

## 操作与预期结果

1. 推送测试发布标签并打开 `Package Universal Release` workflow。
   - 预期：`Build Windows Tools (x64)` 与 `(arm64)` 并行运行，任一失败都会阻止 macOS Job。
2. 检查两个 Windows Job 日志。
   - 预期：Rust 1.98.0、x64/ARM64 MSVC targets、WiX 4.0.6 和 UI extension 4.0.6 被固定；
     Cargo 测试通过；Rust Agent、C++ touchpad client 和单文件 MSI 均按矩阵架构生成。
3. 检查 macOS Job 的 artifact 下载与打包日志。
   - 预期：两个清单分别声明 `x64`、`arm64` 和 `release-unsigned`；能力列表、MSI 路径与
     SHA-256 校验通过，然后才开始 Universal App 构建。
4. 下载 GitHub Release 中的 DMG、两个 MSI 和三个 `.sha256` 文件。
   - 预期：DMG、x64 MSI、ARM64 MSI 文件名互不冲突；对每个文件执行 SHA-256 校验均通过。
5. 挂载 DMG，复制 App 到 `/Applications`，检查
   `FarframeRDP.app/Contents/Resources/FarframeTools/`。
   - 预期：存在 `windows-x64` 与 `windows-arm64`；每个目录包含 MSI、`manifest.json` 和校验文件；
     App 严格签名校验通过，但签名仍如实为 ad-hoc，DMG 未公证。
6. 启动安装后的 App，打开“设置 → 触控板与手势”。
   - 预期：Tools 安装包显示同一 Tools 版本及 `x64、ARM64`；“在访达中打开”进入包含两套目录的
     `FarframeTools` 目录。
7. 建立启用了 Mac 到 Windows 文件剪贴板的测试 RDP 会话，选择“工具 → 安装 Tools 工具 →
   复制到 Windows 剪贴板”，然后在 Windows 资源管理器中粘贴。
   - 预期：一次粘贴得到 x64 与 ARM64 两个 MSI，Toast 提示选择匹配架构，远程窗口不中断。
8. 在 Windows 11 x64 上安装 x64 MSI，在 Windows 11 ARM64 上安装 ARM64 MSI。
   - 预期：安装、开始菜单/桌面快捷方式、托盘启动、Tools 通道连接、触控板启停及卸载均正常；
     不把 x64 运行结果当作 ARM64 运行结果。

## 证据记录

- workflow URL、提交 SHA、标签、runner image 版本和各 Job 结论；
- Release 资产列表及本地 SHA-256 校验结果；
- App 内两套资源路径、清单架构/签名字段和 `codesign --verify --deep --strict` 结果；
- x64 与 ARM64 分别安装、连接、触控板手势、重连和卸载的截图或脱敏日志。

## 清理与恢复

1. 从两台 Windows 测试机卸载 Farframe Tools，确认托盘进程、启动项、计划任务和快捷方式消失。
2. 删除本地下载的 Release 资产和测试 App。
3. 若使用临时测试标签/Release，按项目发布策略创建后续修复版本；不要移动或覆盖已公开标签。

## 当前执行状态（2026-08-25）

- macOS 全量 Xcode 测试：已通过，Core 14、App 134、Bridge 10，共 158/158；其中 Tools 清单
  策略测试 8/8。
- macOS Release 配置编译：已通过。
- shell 语法、workflow YAML 解析、真实 x64 开发包校验及错误架构拒绝：已通过。
- GitHub hosted runner 完整候选流水线：已通过，run
  [32817210456](https://github.com/PeiJingbobo/FarframeRDP/actions/runs/32817210456)，提交
  `ccf6ecdd6e60f491074cc98514fc544994da6caa`。x64、ARM64 和 Universal DMG 三个 Job 均成功；
  手动分支运行按设计跳过正式 GitHub Release 写入。
- 从成功 run 重新下载的候选 artifact：已通过。DMG 为 14,309,757 字节，SHA-256
  `201e94c2b4fec42b7f51f207b8c1e68be47978142a50102943b7fd0f1b1755a0`；x64 MSI 为
  499,712 字节，SHA-256 `dd9bcf75e2cd65beff91cd402060a139f77e32ec878b64fbf7d5362801ff66ab`；
  ARM64 MSI 为 491,520 字节，SHA-256
  `9d1188060eab908306879a1c8bcfce2d6a9a85aafdf8cfd98be6887f3d3ec783`。
- 下载后 DMG 验证：已通过。DMG 校验并只读挂载成功；App 版本为 `0.1.10`、主程序包含
  `x86_64 arm64`、严格代码签名校验通过；App 内两套 MSI/manifest/校验文件齐全，均通过
  `release-unsigned` 清单策略，且内嵌 MSI 与流水线原始 MSI 逐字节一致。
- `v0.1.11` 本地发布候选：已通过。先清理并重新构建 arm64、x86_64 两套固定原生依赖，随后
  完成 Universal 合并、Release 构建、自包含运行时检查和 DMG 校验；从 DMG 复制到独立临时目录的
  App 版本为 `0.1.11`，主程序包含 `x86_64 arm64`，严格代码签名校验通过。App 内含 Tools
  `0.1.4` 的 x64 与 ARM64 MSI、对应清单和 SHA-256 文件，两套 MSI 校验均通过。
- 当前代码的真实 Windows NLA 集成：已通过。连接已完成 NLA 协商，非文本输入已发送，并安全消费
  7 次帧更新。该结果验证协议集成，但不能替代从正式 Release 下载的 GUI App 验收。
- 正式 `v0.1.11` 流水线与 GitHub Release：已通过，run
  [32823246210](https://github.com/PeiJingbobo/FarframeRDP/actions/runs/32823246210)，提交
  `4642ad2f85f40417a1a358b9696fce5a087acedc`。x64 MSI、ARM64 MSI、Universal DMG 和正式
  Release 创建均成功；Release 为非草稿、非预发布，共包含 DMG、两个 MSI 和三份校验文件。
- 从正式 Release 重新下载的资产：已通过。DMG SHA-256 为
  `415ab27efcde5a7c1df80773b3710d3092a70c32b2db7f6eae7729d50c409206`，x64 MSI 为
  `6cf86d280c58ae146890f346f78649b0a628ff3717e5c8581d6541023fa4ae9d`，ARM64 MSI 为
  `06b7e879972747815a6536a2b8eaf0df7b75eb0c0d6ecb7c2d8c9b5c9d45e8de`。三份发布校验文件
  均验证通过。
- 正式 DMG 安装后检查：已通过。App 已复制到 DerivedData 外的独立目录；版本为 `0.1.11`，
  主程序包含 `x86_64 arm64`，最低系统版本为 macOS 14.0，Xcode/SDK 构建元数据存在，严格
  代码签名和自包含运行时检查通过。内嵌的两套 MSI 均通过架构/签名清单策略和 SHA-256 校验，
  并与 Release 中的独立 MSI 逐字节一致。
- 正式 Release 的 Windows x64/ARM64 两种实机安装与运行、下载后 GUI App 的真实 RDP 连接：
  尚未执行；发布与包内完整性已经闭环，但不能据此宣称 ARM64 运行验收完成。

## 已知限制

- MSI 为 `release-unsigned`，没有 Authenticode 签名；DMG 为 ad-hoc 签名且未公证。
- ARM64 由 x64 Windows hosted runner 交叉编译，编译成功不能替代 Windows ARM64 实机运行验收。
