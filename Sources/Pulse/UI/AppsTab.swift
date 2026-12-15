import AppKit
import SwiftUI

/// 高占用 App：按 App 聚合（Helper/Renderer 等子进程合并到主 App）
struct AppsTab: View {
    let snapshot: Snapshot
    @Bindable var ui: PanelUIState
    let uninstaller: Uninstaller

    var body: some View {
        let rows = ui.sortAppsByMemory ? snapshot.topMemory : snapshot.topCPU
        VStack(spacing: 10) {
            Picker("", selection: $ui.sortAppsByMemory) {
                Text("按 CPU").tag(false)
                Text("按内存").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            GlassCard(title: ui.sortAppsByMemory ? "内存占用最高" : "CPU 占用最高",
                      symbol: ui.sortAppsByMemory ? "memorychip" : "cpu") {
                if rows.isEmpty {
                    Text("采样中…").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    ForEach(rows) { app in
                        AppRow(app: app, byMemory: ui.sortAppsByMemory, uninstaller: uninstaller)
                    }
                }
            }
            Text("CPU 100% = 占满一个核心。系统进程（root）无法读取，不在列表中。")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }
}

private struct AppRow: View {
    let app: ProcessReader.AppUsage
    let byMemory: Bool
    let uninstaller: Uninstaller

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let path = app.bundlePath {
                    Image(nsImage: uninstaller.icon(for: URL(fileURLWithPath: path)))
                        .resizable()
                } else {
                    Image(systemName: "terminal").foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 0) {
                Text(app.name).lineLimit(1)
                if app.processCount > 1 {
                    Text("\(app.processCount) 个进程").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 0) {
                Text(byMemory ? Fmt.bytes(app.memory) : String(format: "%.1f%%", app.cpu))
                    .font(.callout.weight(.semibold))
                Text(byMemory ? String(format: "CPU %.1f%%", app.cpu) : Fmt.bytes(app.memory))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .font(.callout)
        .contextMenu {
            if let path = app.bundlePath {
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
        }
    }
}
