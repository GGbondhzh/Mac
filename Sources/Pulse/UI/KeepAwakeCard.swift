import SwiftUI

struct KeepAwakeCard: View {
    let controller: KeepAwakeController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("保持唤醒", systemImage: controller.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                if controller.isActive {
                    Text(endLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                }
                Toggle("保持唤醒", isOn: Binding(
                    get: { controller.isActive },
                    set: { controller.setEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }

            HStack {
                Text("唤醒模式").font(.callout)
                    .accessibilityHidden(true)
                Spacer()
                Picker("唤醒模式", selection: Binding(
                    get: { controller.mode },
                    set: { controller.setMode($0) }
                )) {
                    Text("防锁屏和睡眠").tag(KeepAwakeController.Mode.displayAndSystem)
                    Text("仅防睡眠").tag(KeepAwakeController.Mode.systemOnly)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("仅防睡眠时，屏幕仍可自动关闭和锁定。")
            }

            HStack {
                Text("持续时间").font(.callout)
                    .accessibilityHidden(true)
                Spacer()
                Picker("持续时间", selection: Binding(
                    get: { controller.duration },
                    set: { controller.setDuration($0) }
                )) {
                    ForEach(KeepAwakeController.Duration.allCases, id: \.self) { duration in
                        Text(duration.label).tag(duration)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .help("更改时长后从现在开始计时。")
                .accessibilityHint("更改时长后从现在开始计时。")
            }

            if let error = controller.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlSize(.small)
        .padding(12)
        .glassEffect(.regular.tint(Color.accentColor.opacity(0.08)), in: .rect(cornerRadius: 18))
    }

    private var endLabel: String {
        guard let end = controller.endDate else { return "持续至关闭" }
        let time = end.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(end) { return "\(time) 结束" }
        return "\(end.formatted(.dateTime.month().day())) \(time) 结束"
    }
}
