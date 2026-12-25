import SwiftUI

struct MouseSettingsView: View {
    @Bindable var mouse: MouseController
    let goBack: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("鼠标")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 26)
                .overlay(alignment: .leading) {
                    Button("设置", systemImage: "chevron.left", action: goBack)
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .accessibilityLabel("返回设置")
                        .keyboardShortcut("[", modifiers: .command)
                }

            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $mouse.options.enabled) {
                    Label("鼠标增强", systemImage: "computermouse")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                statusView
                    .font(.caption)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(Color.accentColor.opacity(0.08)), in: .rect(cornerRadius: 18))

            GlassCard(title: "滚轮", symbol: "arrow.up.arrow.down", tint: .teal) {
                option("平滑滚动", isOn: $mouse.options.smooth)
                HStack {
                    Text("滚动速度").accessibilityHidden(true)
                    Spacer()
                    Picker("滚动速度", selection: $mouse.options.speed) {
                        Text("慢").tag(MouseOptions.Speed.slow)
                        Text("标准").tag(MouseOptions.Speed.normal)
                        Text("快").tag(MouseOptions.Speed.fast)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                .disabled(!mouse.options.smooth)
                option("反转滚动方向", isOn: $mouse.options.reverse)
                Text("仅调整普通鼠标的竖向滚动，不影响触控板。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            GlassCard(title: "侧键", symbol: "arrow.left.arrow.right", tint: .indigo) {
                option("启用侧键", isOn: $mouse.options.sideButtons)
                option("互换单击功能", isOn: $mouse.options.swapButtons)
                    .disabled(!mouse.options.sideButtons)
                Text(mouse.options.swapButtons
                     ? "侧键 4 前进（⌘]） · 侧键 5 后退（⌘[）"
                     : "侧键 4 后退（⌘[） · 侧键 5 前进（⌘]）")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("向当前应用发送快捷键，实际操作取决于应用的快捷键设置。")

                if mouse.options.sideButtons {
                    Divider().opacity(0.4)
                    gestureSettings
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    @ViewBuilder
    private var gestureSettings: some View {
        HStack {
            Text("按住拖动").accessibilityHidden(true)
            Spacer()
            Picker("按住拖动的侧键", selection: $mouse.options.gestureButtons) {
                Text("关闭").tag(MouseOptions.GestureButtons.off)
                Text("侧键 4").tag(MouseOptions.GestureButtons.button4)
                Text("侧键 5").tag(MouseOptions.GestureButtons.button5)
                Text("两个").tag(MouseOptions.GestureButtons.both)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        if mouse.options.gestureButtons != .off {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    direction("上滑", "arrow.up", "调度中心")
                    direction("下滑", "arrow.down", "当前应用窗口")
                }
                GridRow {
                    direction("左滑", "arrow.left", mouse.options.reverseSpaces ? "左侧桌面" : "右侧桌面")
                    direction("右滑", "arrow.right", mouse.options.reverseSpaces ? "右侧桌面" : "左侧桌面")
                }
            }
            .padding(.vertical, 3)
            option("反转左右手势", isOn: $mouse.options.reverseSpaces)
            Text("按住侧键移动鼠标，每次触发一次。需启用系统的 ⌃ + 方向键快捷键。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func direction(_ name: String, _ symbol: String, _ action: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(.indigo)
                .fontWeight(.semibold)
                .frame(width: 16)
            Text(action)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name)，\(action)")
    }

    private func option(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch mouse.status {
        case .off:
            Text("可先调整下方选项，开启时需要「辅助功能」权限。")
                .foregroundStyle(.secondary)
        case .idle:
            Text("请至少开启一项滚轮或侧键功能。").foregroundStyle(.secondary)
        case .running:
            Label("已生效", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .needsPermission:
            Text("请在「辅助功能」中允许 Pulse 控制这台 Mac。")
            HStack {
                Button("打开辅助功能设置") { mouse.openAccessibilitySettings() }
                    .buttonStyle(.glassProminent)
                Button("重新检查") { mouse.refresh() }.buttonStyle(.glass)
            }
        case .failed:
            HStack {
                Label("无法启用鼠标增强", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Spacer()
                Button("重试") { mouse.refresh() }.buttonStyle(.glass)
            }
        }
    }
}
