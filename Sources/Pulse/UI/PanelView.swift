import AppKit
import Observation
import SwiftUI

/// 面板 UI 状态。不用 @State：只装了 Command Line Tools（无 Xcode）时，
/// 新版 SDK 的 SwiftUI 宏插件不可用，@State 会编译失败；@Observable 宏插件则随 CLT 提供。
@MainActor
@Observable
final class PanelUIState {
    var tab: PanelView.Tab = .monitor {
        didSet { if tab != .settings { showingMouseSettings = false } }
    }
    var showingMouseSettings = false
    var sortAppsByMemory = false
}

struct PanelView: View {
    let monitor: Monitor
    let displays: DisplayManager
    let keepAwake: KeepAwakeController
    let mouse: MouseController
    let uninstaller: Uninstaller
    let updater: Updater
    @Bindable var settings: Settings
    @Bindable var ui: PanelUIState

    enum Tab: String, CaseIterable, Identifiable {
        case monitor = "监控", apps = "应用", display = "显示器", uninstall = "卸载", settings = "设置"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .monitor: "waveform.path.ecg"
            case .apps: "list.bullet.rectangle"
            case .display: "display.2"
            case .uninstall: "trash"
            case .settings: "gearshape"
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $ui.tab) {
                ForEach(Tab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            GlassEffectContainer(spacing: 10) {
                switch ui.tab {
                case .monitor: MonitorTab(snapshot: monitor.snapshot)
                case .apps: AppsTab(snapshot: monitor.snapshot, ui: ui, uninstaller: uninstaller)
                case .uninstall: UninstallTab(model: uninstaller)
                case .display: DisplayTab(displays: displays, keepAwake: keepAwake, settings: settings)
                case .settings:
                    if ui.showingMouseSettings {
                        MouseSettingsView(mouse: mouse) { ui.showingMouseSettings = false }
                    } else {
                        SettingsTab(settings: settings, updater: updater, mouse: mouse) {
                            ui.showingMouseSettings = true
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 360)
        .onChange(of: ui.tab, initial: true) { _, tab in
            switch tab {
            case .monitor: monitor.panelNeeds = .all
            case .apps: monitor.panelNeeds = .processes
            case .display, .settings, .uninstall: monitor.panelNeeds = []
            }
            if tab == .uninstall { uninstaller.loadAppsIfNeeded() }
            if tab == .settings { updater.checkIfStale() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 监控

private struct MonitorTab: View {
    let snapshot: Snapshot

    var body: some View {
        VStack(spacing: 10) {
            GlassCard(title: "CPU", symbol: "cpu", value: Fmt.percent(snapshot.cpu), tint: .blue) {
                Sparkline(series: [snapshot.cpuHistory], colors: [.blue], maxValue: 1)
                if !snapshot.cores.isEmpty { CoreBars(cores: snapshot.cores) }
                HStack(spacing: 16) {
                    StatRow(label: "温度", value: Fmt.temperature(snapshot.cpuTemp))
                    StatRow(label: "功耗", value: Fmt.watts(snapshot.power?.cpu))
                }
            }

            GlassCard(title: "GPU", symbol: "square.stack.3d.up", value: Fmt.percent(snapshot.gpu), tint: .purple) {
                Sparkline(series: [snapshot.gpuHistory], colors: [.purple], maxValue: 1, height: 26)
                HStack(spacing: 16) {
                    StatRow(label: "温度", value: Fmt.temperature(snapshot.gpuTemp))
                    StatRow(label: "功耗", value: Fmt.watts(snapshot.power?.gpu))
                }
            }

            if let m = snapshot.memory {
                let ratio = Double(m.used) / Double(max(m.total, 1))
                GlassCard(title: "内存", symbol: "memorychip", value: Fmt.percent(ratio), tint: pressureColor(m.pressure)) {
                    UsageBar(value: ratio, tint: pressureColor(m.pressure))
                    HStack(spacing: 16) {
                        StatRow(label: "已用", value: "\(Fmt.bytes(m.used)) / \(Fmt.bytes(m.total))")
                    }
                    HStack(spacing: 16) {
                        StatRow(label: "App", value: Fmt.bytes(m.app))
                        StatRow(label: "联动", value: Fmt.bytes(m.wired))
                    }
                    HStack(spacing: 16) {
                        StatRow(label: "压缩", value: Fmt.bytes(m.compressed))
                        StatRow(label: "交换", value: Fmt.bytes(m.swapUsed))
                    }
                }
            }

            GlassCard(title: "网络", symbol: "network", tint: .green) {
                Sparkline(series: [snapshot.netInHistory, snapshot.netOutHistory], colors: [.green, .orange])
                HStack(spacing: 16) {
                    StatRow(label: "↓ 下载", value: Fmt.rate(snapshot.netIn))
                    StatRow(label: "↑ 上传", value: Fmt.rate(snapshot.netOut))
                }
            }

            if let d = snapshot.disk {
                let used = d.total > d.free ? d.total - d.free : 0
                GlassCard(title: "磁盘", symbol: "internaldrive", value: "\(Fmt.bytes(d.free)) 可用", tint: .teal) {
                    UsageBar(value: Double(used) / Double(max(d.total, 1)), tint: .teal)
                    HStack(spacing: 16) {
                        StatRow(label: "读", value: Fmt.rate(d.readRate))
                        StatRow(label: "写", value: Fmt.rate(d.writeRate))
                    }
                }
            }

            if let p = snapshot.power {
                HStack {
                    Label("SoC 功耗", systemImage: "bolt.fill").foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Fmt.watts(p.total))  ·  ANE \(Fmt.watts(p.ane))").monospacedDigit()
                }
                .font(.caption)
                .padding(.horizontal, 4)
            }
        }
    }

    private func pressureColor(_ level: Int32) -> Color {
        switch level {
        case 4: .red
        case 2: .yellow
        default: .green
        }
    }
}

// MARK: - 显示器

private struct DisplayTab: View {
    let displays: DisplayManager
    let keepAwake: KeepAwakeController
    @Bindable var settings: Settings

    var body: some View {
        VStack(spacing: 10) {
            KeepAwakeCard(controller: keepAwake)

            GlassCard(title: "显示器", symbol: "display.2") {
                ForEach(displays.displays) { d in
                    HStack {
                        Image(systemName: d.isBuiltin ? "laptopcomputer" : "display")
                            .frame(width: 20)
                        Text(d.name).lineLimit(1)
                        if d.isMain {
                            Text("主屏").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        }
                        Spacer()
                        Text(d.isActive ? "开启" : "已关闭")
                            .font(.caption)
                            .foregroundStyle(d.isActive ? Color.green : Color.secondary)
                    }
                    .font(.callout)
                }
            }

            GlassCard(title: "内建屏幕", symbol: "laptopcomputer") {
                Toggle(isOn: Binding(
                    get: { displays.builtinActive },
                    set: { _ = displays.setBuiltin(enabled: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("内建显示器")
                        Text(displays.hasExternal ? "关闭后外接屏成为唯一屏幕" : "需要先连接外接显示器")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!displays.canControlBuiltin || (!displays.hasExternal && displays.builtinActive))

                Divider().opacity(0.4)

                Toggle("连接外接屏时自动关闭", isOn: $settings.autoDisableBuiltin)
                    .onChange(of: settings.autoDisableBuiltin) { _, on in
                        if on { displays.applyAutomationNow() }
                    }
                Toggle("退出 Pulse 时恢复内建屏", isOn: $settings.restoreBuiltinOnQuit)

                Text("黑屏时按 ⌃⌥⌘B 强制打开内建屏")
                    .font(.caption).foregroundStyle(.secondary)

                if let err = displays.lastError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if displays.ddcAvailable {
                GlassCard(title: "外接屏亮度 (DDC)", symbol: "sun.max", value: "\(Int(settings.externalBrightness))") {
                    HStack {
                        Image(systemName: "sun.min").foregroundStyle(.secondary)
                        Slider(value: $settings.externalBrightness, in: 0...100)
                            .onChange(of: settings.externalBrightness) { _, v in
                                displays.setExternalBrightness(v)
                            }
                        Image(systemName: "sun.max.fill").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - 设置

private struct SettingsTab: View {
    @Bindable var settings: Settings
    let updater: Updater
    let mouse: MouseController
    let openMouseSettings: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            GlassCard(title: "通用", symbol: "gearshape") {
                Button(action: openMouseSettings) {
                    HStack(spacing: 6) {
                        Label("鼠标", systemImage: "computermouse")
                        Spacer()
                        Text(mouseStatus).font(.caption).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("设置滚轮、侧键和拖动手势")
                Divider().opacity(0.4)
                Toggle(isOn: $settings.launchAtLogin) {
                    Text("登录时启动").frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            GlassCard(title: "菜单栏显示", symbol: "menubar.rectangle") {
                Toggle("CPU 占用", isOn: $settings.showCPU)
                Toggle("内存占用", isOn: $settings.showMemory)
                Toggle("网络速率", isOn: $settings.showNetwork)
                Toggle("CPU 温度", isOn: $settings.showTemperature)
                Toggle("SoC 功耗", isOn: $settings.showPower)
                Text("全部关闭时只显示图标，后台采样完全停止。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            GlassCard(title: "采样", symbol: "timer") {
                Picker("面板关闭时刷新间隔", selection: $settings.interval) {
                    Text("1 秒").tag(1.0)
                    Text("2 秒").tag(2.0)
                    Text("3 秒").tag(3.0)
                    Text("5 秒").tag(5.0)
                }
                .pickerStyle(.segmented)
                Toggle("合并菜单栏小幅波动", isOn: $settings.coalesceMenuUpdates)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                Text("面板关闭时，小幅变化最多延后一次显示。面板打开时每秒刷新。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            UpdateCard(updater: updater)

            HStack {
                Text("Pulse \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .font(.caption).foregroundStyle(.secondary)
                    .help(Bundle.main.bundlePath)
                Spacer()
                Button("退出 Pulse") { NSApp.terminate(nil) }
                    .buttonStyle(.glass)
                    .keyboardShortcut("q")
            }
            .padding(.horizontal, 4)
        }
    }

    private var mouseStatus: String {
        switch mouse.status {
        case .off: "已关闭"
        case .idle: "未选择功能"
        case .needsPermission: "待授权"
        case .running: "已开启"
        case .failed: "未生效"
        }
    }
}

// MARK: - 更新

private struct UpdateCard: View {
    let updater: Updater

    var body: some View {
        GlassCard(title: "更新", symbol: "arrow.triangle.2.circlepath") {
            HStack(alignment: .center, spacing: 8) {
                statusView
                Spacer(minLength: 6)
                if case .available = updater.state {
                    Button("更新并重启") { updater.update() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                } else {
                    Button("检查更新") { updater.check() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(updater.isBusy)
                }
            }
            if case .available(_, let summary) = updater.state, !summary.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(summary.indices, id: \.self) { i in
                        Text("• " + summary[i]).lineLimit(1)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch updater.state {
        case .idle:
            Text("从 GitHub 拉取源码并在本机重新构建").font(.caption).foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("检查中…").font(.caption) }
        case .upToDate:
            Label("已是最新", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .available(let count, _):
            Label("有 \(count) 个更新", systemImage: "arrow.down.circle.fill").font(.caption).foregroundStyle(.blue)
        case .updating(let step):
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text(step).font(.caption).lineLimit(1) }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).lineLimit(3)
        }
    }
}
