import AppKit
import SwiftUI

struct UninstallTab: View {
    @Bindable var model: Uninstaller

    var body: some View {
        VStack(spacing: 10) {
            if let app = model.selected {
                detail(app)
            } else {
                list
            }
            if let status = model.status {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: 列表

    private var list: some View {
        GlassCard(title: "选择要卸载的 App", symbol: "app.badge.checkmark") {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索", text: $model.query)
                    .textFieldStyle(.plain)
                if model.loadingApps { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.6), in: Capsule())

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.filteredApps) { app in
                        Button {
                            model.select(app)
                        } label: {
                            HStack(spacing: 8) {
                                Image(nsImage: model.icon(for: app.url)).resizable().frame(width: 22, height: 22)
                                Text(app.name).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 320)
        }
    }

    // MARK: 详情

    private func detail(_ app: Uninstaller.AppInfo) -> some View {
        VStack(spacing: 10) {
            GlassCard(title: app.name, symbol: "trash") {
                HStack(spacing: 10) {
                    Image(nsImage: model.icon(for: app.url)).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.bundleID ?? "无 Bundle ID").font(.caption).foregroundStyle(.secondary)
                        Text(model.scanning ? "正在扫描残留文件…" : "共 \(model.items.count) 项，已选 \(model.selectedCount) 项 · \(Fmt.bytes(model.selectedSize))")
                            .font(.caption)
                    }
                    Spacer()
                    Button("返回") { model.select(nil) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }

                if model.scanning {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(model.items) { item in
                                ItemRow(item: item) { model.toggle(item) }
                            }
                        }
                    }
                    .frame(maxHeight: 260)
                }
            }

            HStack {
                Text("文件会移到废纸篓，可恢复。")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button {
                    if model.confirming { model.trashSelected() } else { model.confirming = true }
                } label: {
                    if model.working {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(model.confirming ? "确认移到废纸篓？" : "卸载 \(model.selectedCount) 项")
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .disabled(model.scanning || model.working || model.selectedCount == 0)
            }
            .padding(.horizontal, 4)
        }
    }
}

private struct ItemRow: View {
    let item: Uninstaller.Item
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: item.selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(item.selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.isApp ? "App 本体" : item.url.lastPathComponent)
                        .font(.caption.weight(.medium)).lineLimit(1)
                    Text(Uninstaller.displayPath(item.url.deletingLastPathComponent()))
                        .font(.caption2).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(Fmt.bytes(item.size)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.url.path)
    }
}
