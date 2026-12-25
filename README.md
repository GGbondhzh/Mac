# Pulse

一个只住在菜单栏里的轻量 macOS 工具，支持系统性能监控、显示器控制、保持唤醒和鼠标增强。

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

**高占用 App**（面板「应用」页）

- 按 App 聚合 CPU 和内存（Helper、Renderer 等子进程合并到主 App），可按 CPU 或内存排序
- 数据来自 `proc_listallpids` + `proc_pid_rusage`，内存口径同活动监视器（phys_footprint）
- 只在「应用」页打开时采样；root 进程读不到，不在列表中

**干净卸载**（面板「卸载」页）

- 列出 /Applications 和 ~/Applications 里的第三方 App（不允许卸载 com.apple.* 系统 App）
- 按 Bundle ID（以及部分目录按 App 名精确匹配）查找残留：~/Library 下的 Application Support、Caches、Containers、Group Containers、Preferences、Saved Application State、LaunchAgents、Logs、HTTPStorages、WebKit、Cookies、Application Scripts、崩溃报告，以及 /Library 下的 Application Support、LaunchAgents/Daemons、PrivilegedHelperTools 等
- 先列出预览（含大小，可逐项取消勾选），确认后统一**移到废纸篓**（可恢复）；App 在运行时会先退出
- 权限：系统级文件或 App Store 安装的 App 会弹出管理员密码框；若提示无权限，在「系统设置 › 隐私与安全性」给 Pulse「完全磁盘访问权限」和「App 管理」

**显示器**

- 一键关闭 / 恢复内建屏（SkyLight 私有 API `CGSConfigureDisplayEnabled`，真正从显示配置中移除，不是调暗）
- 可选：连接外接屏时自动关闭内建屏
- 锁屏熄屏期间暂停切屏，唤醒后重新检测外接屏，保留熄屏前的内建屏开关选择
- 安全兜底：外接屏全部断开时自动恢复内建屏；退出 Pulse 时恢复（可关）；配置只对当前登录会话生效，注销/重启后一定恢复
- 外接屏 DDC 亮度滑块（Apple Silicon `IOAVService`，显示器需支持 DDC/CI）

**保持唤醒**

- 在「显示器 › 保持唤醒」选择模式和持续时间，再打开开关。默认关闭，开启后菜单栏会显示咖啡杯。
- 「防锁屏和睡眠」让当前屏幕常亮，避免因空闲熄屏而自动锁定，同时阻止 Mac 空闲睡眠。「仅防睡眠」允许屏幕照常关闭和锁定，适合长时间下载或运行任务。
- 默认持续 1 小时，可选 15 分钟至 8 小时，或「直到关闭」。切换模式保留原结束时间，修改时长会重新计时。关闭、到期或退出 Pulse 都会释放电源请求，重新启动时保持关闭。
- 使用 macOS 原生电源管理接口，不修改锁屏设置，不主动点亮已关闭的内建屏。仍可手动锁屏或睡眠，独立屏保、设备管理策略、合盖和低电量限制仍可能生效。

**鼠标增强**（「设置 › 通用 › 鼠标」）

- 「鼠标」一行显示当前状态，点进去设置滚轮和侧键。点左上角「设置」或按 `⌘[` 返回。
- 默认关闭。开启后，按提示在「系统设置 › 隐私与安全性 › 辅助功能」中允许 Pulse。若未自动生效，返回面板点「重新检查」。更换安装路径或重新签名后可能需要重新授权。
- 「平滑滚动」将普通鼠标的竖向滚轮输入分成短暂的平滑动画，可选慢、标准、快三档。反向滚动会立即取消原方向的剩余位移。
- 「反转滚动方向」可单独开启，相对系统方向反转鼠标滚轮，不改系统的自然滚动设置。触控板、连续滚动的高精度鼠标、横向滚动和带修饰键的操作保持原样。
- 单击侧键 4 后退、侧键 5 前进，可互换。Pulse 向前台应用发送 `⌘[` 和 `⌘]`，实际行为取决于应用的快捷键和键盘布局。若鼠标驱动已接管侧键，请先让驱动恢复标准鼠标按键输出。
- 「按住拖动」默认支持两个侧键，可只选侧键 4、侧键 5 或关闭。按住选定的侧键，上滑打开调度中心，下滑显示当前应用的窗口。左滑切到右侧桌面，右滑切到左侧桌面，可单独反转左右方向。
- 每次按住最多触发一次手势，松开不会再翻页。轻微移动仍按单击处理。手势通过系统的 `Control + 方向键` 快捷键触发，不提供跟手动画。左右切换需要相邻的桌面或全屏应用。如果修改过快捷键，请检查「系统设置 › 键盘 › 键盘快捷键 › 调度中心」。
- 关闭总开关或退出即停止处理鼠标事件。下次启动会沿用上次的设置。建议避免同时开启其他工具的同类功能。

## 低开销设计

- 面板首次打开时再加载。打开后每秒只采集当前页和菜单栏显示的指标，关闭后按设置的 1/2/3/5 秒间隔更新菜单栏
- 屏幕休眠或没有可见指标时暂停性能采样。内建屏的拔线保护独立运行
- 采样在后台 utility 队列执行，定时器带 10% 容差让系统合并唤醒
- 菜单栏文字用 Core Text 排版，内容不变时不重绘
- 「设置 › 采样 › 合并菜单栏小幅波动」默认开启。面板关闭且未显示网速、功耗时，CPU 变化不足 8 个百分点、内存变化不足 3 个百分点且温度变化不足 3°C，可合并一次菜单栏重绘。采样间隔不变，关闭此选项可逐次显示
- 优先读取 CPU 温度传感器，读不到时再查备用传感器。功耗优先订阅 CPU、GPU 和 ANE 通道，精简订阅失败时回退到完整组
- 私有框架全部用 `dlopen`/`dlsym` 运行时加载，加载失败时对应项显示 “–”，不会崩溃

## 构建与运行

需要：macOS 26、Xcode 26（或对应的 Command Line Tools）。

```bash
git clone https://github.com/GGbondhzh/Mac.git
cd Mac
./scripts/build.sh --install   # 构建、安装并启动 /Applications/Pulse.app
```

**一键更新**会在「设置 › 更新」中对比运行中的 App 与 GitHub 上的提交。选择「更新并重启」后，Pulse 在构建时记录的源码目录（默认 `~/Pulse`）运行 `scripts/update.sh`，拉取代码、重新构建并替换正在运行的副本。源码目录有未提交修改时会停止更新。

开发调试可用 `./scripts/build.sh --run` 启动 `build/Pulse.app`，它不会更新「应用程序」里的副本。将指针停在「设置」底部的版本号上，可查看当前运行路径。

开发时也可以直接用 Xcode 打开 `Package.swift`，或者 `swift run`（不打包成 .app 时「登录时启动」不可用）。

## 目录结构

```
Sources/Pulse/
  App/       入口、AppDelegate、设置（UserDefaults）
  Metrics/   各项采集器 + 按需采样调度（Sampler / Monitor）
  Display/   内建屏开关（SkyLight）、DDC 亮度
  Mouse/     鼠标授权、滚轮平滑与反向、侧键映射
  UI/        菜单栏控制器、SwiftUI 面板与组件
Resources/Info.plist   LSUIElement = YES（无 Dock 图标）
scripts/build.sh       打包 .app 并 ad-hoc 签名
```

## 已知限制

- 依赖私有 API，大版本系统更新后可能需要调整
- DDC 只写不读：亮度滑块显示的是 Pulse 记住的值，不是显示器当前值
- 内建 HDMI 口（部分机型）不支持 DDC
