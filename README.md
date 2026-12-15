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

**一键更新**：面板「设置 › 更新」会检查 GitHub 上的新提交，点「更新并重启」即在本机源码目录（构建时记录，默认 `~/Pulse`）执行 `scripts/update.sh`：`git pull` → 重新构建 → 覆盖当前运行的 Pulse.app → 自动重启。PR 合并后会自动从功能分支切到 `main`。源码目录有未提交修改时会停止更新。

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
