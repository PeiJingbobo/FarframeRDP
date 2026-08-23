# 远程触控板输入兼容性

| 能力 | 状态 | 传输路径 | 说明 |
| --- | --- | --- | --- |
| 一指指针与点击 | 支持 | 标准 RDP mouse | 默认启用 |
| 双指纵向滚动 | 支持 | 标准 RDP vertical wheel | 保留 AppKit 精确增量和惯性；快速增量使用无状态阻尼；速度 25%–150% 实时可调 |
| 双指横向滚动 | 支持 | 标准 RDP horizontal wheel | 与纵向共用速度设置；已转换 AppKit/RDP 的符号约定 |
| 斜向滚动 | 支持 | 两个独立 RDP wheel axis | 不进入 RDPEI |
| 双指捏合 | 实验性 | AppKit magnify → RDPEI 两触点 | 默认关闭；远端应用必须支持触摸 |
| 双指旋转 | 实验性 | AppKit rotate → RDPEI 两触点 | 独立开关；取决于远端应用 |
| Windows 三/四指系统手势 | 不支持 | 无 | 不注入 Precision Touchpad |
| 原始触点透传 | 不支持 | 无 | 为避免意图误判，产品代码不读取 `NSTouch` |
| Virtual Precision Touchpad | 不支持 | 无 | 可行性路线已因生命周期恢复失败终止 |

上表中的“支持”表示实现和自动化验证已完成；真实 Windows 结果在人工验收前仍记录为待验证。实验性能力失败时必须保持标准桌面和滚轮可用。
