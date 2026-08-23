# ADR 002：标准触控板输入与可选 RDPEI 应用手势

- 状态：已采用，待真实 Windows 人工验收
- 日期：2026-08-24
- 任务：T094

## 背景

Farframe 先后验证过两类更接近原生触控板的路线：Mac 原始触点分类后直接生成 RDPEI，以及通过 Windows 侧 Virtual Precision Touchpad 注入系统级触控板数据。前者在滚动、缩放和旋转之间持续产生意图误判；后者在锁屏、重新登录和重启验证后不能提供可恢复、可发布的应用级注入生命周期。因此二者都不能作为产品输入路径。

标准 RDP 指针和双轴滚轮已经具有明确协议语义，也由 AppKit 提供稳定的滚动、方向和惯性信息。AppKit 的 `NSMagnificationGestureRecognizer` 与 `NSRotationGestureRecognizer` 则能提供系统已经识别完成的应用手势，避免 Farframe 再次实现触点几何分类器。

## 决策

1. 默认且稳定的路径始终是标准 RDP 鼠标、垂直滚轮和横向滚轮。精确触控板以 `3 × 滚动速度` 为低速基准，并按双轴增量向量的幅度应用 `1 / sqrt(1 + magnitude / 8)` 阻尼；这会保持斜向方向、压低快速滑动峰值且不引入有状态滤波延迟。默认速度 100%，可在 25%–150% 之间实时调整；离散鼠标滚轮始终保持一格 120 单位。
2. 不读取 `NSTouch` 原始触点，不使用时间窗、方向优势比或自定义触点手势竞技场。
3. 不把 `Control + wheel` 冒充为通用捏合，也不向 Windows 注入 Precision Touchpad。
4. 提供默认关闭的“触摸应用手势（实验）”设置。重新连接后，协商标准 RDPEI 动态虚拟通道。
5. 仅将 AppKit 已识别的捏合和可选双指旋转合成为一条 RDPEI 双触点序列。滚动继续使用标准 RDP wheel，不进入 RDPEI。
6. 滚动与触摸应用手势互斥：直接滚动已经开始时，拦截该 recognizer 的整个生命周期；RDPEI 手势活动时，丢弃同期滚轮事件。惯性滚动不被误认为手指仍停留在触控板上。
7. 失焦、退到后台、关窗、断线、RDPEI 未就绪、显示尺寸变化和释放全部输入都必须取消活动触点。

## 数据与线程边界

```text
AppKit main actor
  scrollWheel ────────────────> RDP MouseX / MouseY wheel
  magnify / rotate recognizer
      │
      └─ two stable contacts ─> bounded Swift input queue
                                  │
                                  └─ bridge owner thread
                                      └─ FreeRDP RDPEI TouchBegin/Update/End
```

- Swift 只持有值类型触点，FreeRDP 指针由 C bridge 独占并只释放一次。
- begin、end、cancel 不可合并；高频 update 可以在有界队列中覆盖同一代的旧 update。
- 每个连接代次隔离。旧 session 的回调和触点不能改变新 session。
- RDPEI 发送失败只隔离可选触摸通道，不终止标准桌面会话。

## 范围与限制

- 该功能是 Windows 触摸应用输入，不是 Windows Precision Touchpad。
- 不承诺任务视图、桌面切换等三指或四指系统手势。
- 是否缩放或旋转由远端应用的触摸支持决定；不支持触摸的应用仍可使用标准鼠标和滚轮。
- 设置主开关改变通道协商，必须在下一次连接生效。
- 标准滚动速度只改变精确触控板 wheel 增益，不改变鼠标滚轮或 RDPEI 捏合灵敏度，并且无需重连。

## 后果

默认路径不受实验能力影响，快速滚动不会再由 Farframe 自行猜测成缩放。代价是无法提供完整 Windows 系统触控板语义；这是 PTP 生命周期验证失败后刻意接受的兼容性边界。

自动化证据和人工步骤记录在 `docs/task/manual-verification/T094.md`。
