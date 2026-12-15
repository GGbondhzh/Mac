# Pulse

一个只住在菜单栏里的轻量 macOS 工具：系统性能监控 + 内建屏开关（类似 BetterDisplay 的「外接屏时关闭 MacBook 屏幕」）。

- 无 Dock 图标、无主窗口，所有功能（包括设置）都在菜单栏面板里
- Swift 原生（AppKit 外壳 + SwiftUI 面板），macOS 26 液态玻璃风格
- 只为本机（Apple Silicon + macOS 26）编写，不做兼容

## 功能

**性能监控**

| 指标 | 数据来源 | 说明 |
| --- | --- | --- |
| CPU 总占用 / 每核占用 | `host_processor_info` | 60 秒曲线 + 核心柱状图 |
| 内存 | `host_statistics64` + `vm.swapusage` | 口径同活动监视器（App + 联动 + 压缩），含内存压力 |
| 网络 | `sysctl NET_RT_IFLIST2` | 64 位计数器，仅统计 `en*` 接口 |
| 磁盘 | IOKit `IOBlockStorageDriver` | 读写速率 + 启动盘可用空间 |
| GPU 占用 | IOKit `IOAccelerator` | |
| CPU / GPU 温度 | `IOHIDEventSystemClient`（私有） | PMU 温度传感器 |
| CPU / GPU / ANE 功耗 | `IOReport` Energy Model（私有） | 无需 sudo |

全部直接调用系统 API，不调用 `top`、`powermetrics` 等外部命令。

**显示器**

- 一键关闭 / 恢复内建屏（SkyLight 私有 API `CGSConfigureDisplayEnabled`，真正从显示配置中移除，不是调暗）
- 可选：连接外接屏时自动关闭内建屏
- 安全兜底：外接屏全部断开时自动恢复内建屏；退出 Pulse 时恢复（可关）；配置只对当前登录会话生效，注销/重启后一定恢复
- 外接屏 DDC 亮度滑块（Apple Silicon `IOAVService`，显示器需支持 DDC/CI）

## 低开销设计

- 面板关闭时只采集菜单栏上显示的指标；菜单栏只显示图标时**定时器完全停止**
- 面板打开时每秒全量采样，关闭后自动降频（可设 1/2/3/5 秒）
- 采样在后台 utility 队列执行，定时器带 10% 容差让系统合并唤醒
- 菜单栏文字用 AppKit 直接绘制，内容不变时不重绘；温度、功耗、GPU、磁盘等较重的读取只在需要时进行
- 私有框架全部用 `dlopen`/`dlsym` 运行时加载，加载失败时对应项显示 “–”，不会崩溃

## 构建与运行

需要：macOS 26、Xcode 26（或对应的 Command Line Tools）。

```bash
git clone https://github.com/zihaohe1206-cloud/Mac.git
cd Mac
./scripts/build.sh --run       # 构建 build/Pulse.app 并启动
./scripts/build.sh --install   # 构建并安装到 /Applications
```

开发时也可以直接用 Xcode 打开 `Package.swift`，或者 `swift run`（不打包成 .app 时「登录时启动」不可用）。

## 目录结构

```
Sources/Pulse/
  App/       入口、AppDelegate、设置（UserDefaults）
  Metrics/   各项采集器 + 按需采样调度（Sampler / Monitor）
  Display/   内建屏开关（SkyLight）、DDC 亮度
  UI/        菜单栏控制器、SwiftUI 面板与组件
Resources/Info.plist   LSUIElement = YES（无 Dock 图标）
scripts/build.sh       打包 .app 并 ad-hoc 签名
```

## 已知限制

- 依赖私有 API，大版本系统更新后可能需要调整
- DDC 只写不读：亮度滑块显示的是 Pulse 记住的值，不是显示器当前值
- 内建 HDMI 口（部分机型）不支持 DDC
