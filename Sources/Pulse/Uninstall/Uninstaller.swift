import AppKit
import Observation

/// 干净卸载：找出 App 本体 + 按 Bundle ID / App 名称匹配的残留文件，
/// 预览后通过 NSWorkspace.recycle 移到废纸篓（需要权限时系统会弹出密码框，可从废纸篓恢复）。
@MainActor
@Observable
final class Uninstaller {
    struct AppInfo: Identifiable, Hashable, Sendable {
        var id: String { url.path }
        let url: URL
        let name: String
        let bundleID: String?
    }

    struct Item: Identifiable, Sendable {
        var id: String { url.path }
        let url: URL
        let size: UInt64
        let isApp: Bool
        var selected = true
    }

    private(set) var apps: [AppInfo] = []
    private(set) var loadingApps = false
    var query = ""
    private(set) var selected: AppInfo?
    var items: [Item] = []
    private(set) var scanning = false
    private(set) var working = false
    var confirming = false
    private(set) var status: String?

    @ObservationIgnored private var iconCache: [String: NSImage] = [:]

    var filteredApps: [AppInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return apps }
        return apps.filter { $0.name.lowercased().contains(q) || ($0.bundleID?.lowercased().contains(q) ?? false) }
    }

    var selectedSize: UInt64 { items.filter(\.selected).reduce(0) { $0 + $1.size } }
    var selectedCount: Int { items.filter(\.selected).count }

    func icon(for url: URL) -> NSImage {
        if let cached = iconCache[url.path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 32, height: 32)
        iconCache[url.path] = image
        return image
    }

    // MARK: - 列出 App

    func loadAppsIfNeeded() {
        guard apps.isEmpty, !loadingApps else { return }
        reloadApps()
    }

    func reloadApps() {
        loadingApps = true
        Task.detached(priority: .userInitiated) {
            let found = Self.scanApplications()
            await MainActor.run {
                self.apps = found
                self.loadingApps = false
            }
        }
    }

    nonisolated private static func scanApplications() -> [AppInfo] {
        let fm = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"),
                     fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        var result: [AppInfo] = []
        var seen = Set<String>()

        func add(_ url: URL) {
            guard !seen.contains(url.path) else { return }
            let bundle = Bundle(url: url)
            let bundleID = bundle?.bundleIdentifier
            // 不允许卸载系统 App
            if let bundleID, bundleID.hasPrefix("com.apple.") { return }
            seen.insert(url.path)
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            result.append(AppInfo(url: url, name: name, bundleID: bundleID))
        }

        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                if entry.pathExtension == "app" {
                    add(entry)
                } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let sub = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil,
                                                                options: [.skipsHiddenFiles]) {
                    // 如 /Applications/Adobe xxx/xxx.app
                    for s in sub where s.pathExtension == "app" { add(s) }
                }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - 扫描残留

    func select(_ app: AppInfo?) {
        selected = app
        items = []
        confirming = false
        status = nil
        guard let app else { return }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let found = Self.findItems(for: app)
            await MainActor.run {
                guard self.selected == app else { return }
                self.items = found
                self.scanning = false
            }
        }
    }

    nonisolated private static func findItems(for app: AppInfo) -> [Item] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let userLib = home.appendingPathComponent("Library")
        let sysLib = URL(fileURLWithPath: "/Library")

        let bid = app.bundleID?.lowercased()
        let name = app.name.lowercased()
        let bundleName = app.url.deletingPathExtension().lastPathComponent.lowercased()
        // 名称太短或太通用时不按名称匹配，避免误删
        let names = Set([name, bundleName]).filter { $0.count >= 3 }

        // (目录, 是否允许按 App 名称精确匹配, 是否按「包含」匹配 Bundle ID)
        let userDirs: [(String, Bool, Bool)] = [
            ("Application Support", true, false),
            ("Caches", true, false),
            ("Containers", false, false),
            ("Group Containers", false, true),
            ("Preferences", false, false),
            ("Preferences/ByHost", false, false),
            ("Saved Application State", false, false),
            ("LaunchAgents", false, false),
            ("Logs", true, false),
            ("HTTPStorages", false, false),
            ("WebKit", false, false),
            ("Cookies", false, false),
            ("Application Scripts", false, true),
            ("Logs/DiagnosticReports", false, false),
        ]
        let systemDirs: [(String, Bool, Bool)] = [
            ("Application Support", true, false),
            ("Caches", false, false),
            ("Preferences", false, false),
            ("LaunchAgents", false, false),
            ("LaunchDaemons", false, false),
            ("PrivilegedHelperTools", false, false),
            ("Logs", true, false),
        ]

        func matches(_ entry: String, byName: Bool, containsID: Bool) -> Bool {
            let e = entry.lowercased()
            if let bid {
                if e == bid || e.hasPrefix(bid + ".") || e.hasPrefix(bid + "_") || e.hasPrefix(bid + "-") { return true }
                if containsID, e.contains(bid) { return true }
            }
            if byName {
                if names.contains(e) { return true }
            }
            return false
        }

        var urls: [URL] = [app.url]
        for (base, dirs) in [(userLib, userDirs), (sysLib, systemDirs)] {
            for (dir, byName, containsID) in dirs {
                let folder = base.appendingPathComponent(dir)
                guard let entries = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
                for entry in entries where matches(entry, byName: byName, containsID: containsID) {
                    urls.append(folder.appendingPathComponent(entry))
                }
            }
        }
        // 崩溃报告文件名形如 AppName-2026-...ips
        let reports = userLib.appendingPathComponent("Logs/DiagnosticReports")
        if let entries = try? fm.contentsOfDirectory(atPath: reports.path) {
            for entry in entries {
                let e = entry.lowercased()
                if names.contains(where: { e.hasPrefix($0 + "-") || e.hasPrefix($0 + "_") }) {
                    urls.append(reports.appendingPathComponent(entry))
                }
            }
        }

        var seen = Set<String>()
        return urls.compactMap { url in
            guard seen.insert(url.path).inserted else { return nil }
            return Item(url: url, size: allocatedSize(of: url), isApp: url == app.url)
        }
    }

    nonisolated private static func allocatedSize(of url: URL) -> UInt64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true { return UInt64(values.totalFileAllocatedSize ?? 0) }
        var total: UInt64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                                  options: [], errorHandler: { _, _ in true }) {
            for case let file as URL in e {
                total += UInt64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    // MARK: - 移到废纸篓

    func toggle(_ item: Item) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].selected.toggle()
        confirming = false
    }

    func trashSelected() {
        guard let app = selected else { return }
        let targets = items.filter(\.selected).map(\.url)
        guard !targets.isEmpty else { return }
        working = true
        confirming = false
        status = nil

        // 先退出正在运行的 App
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.bundleURL?.standardizedFileURL == app.url.standardizedFileURL
                || (app.bundleID != nil && $0.bundleIdentifier == app.bundleID)
        }
        running.forEach { $0.terminate() }
        let delay: Double = running.isEmpty ? 0 : 1.5

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            NSWorkspace.shared.recycle(targets) { trashed, error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.finish(app: app, requested: targets, trashed: trashed, error: error)
                    }
                }
            }
        }
    }

    private func finish(app: AppInfo, requested: [URL], trashed: [URL: URL], error: Error?) {
        working = false
        let ok = trashed.count
        let failed = requested.count - ok
        if failed == 0 {
            status = "已将 \(ok) 项移到废纸篓"
            apps.removeAll { $0 == app }
            items = []
            selected = nil
        } else {
            let names = requested.filter { trashed[$0] == nil }.map(\.lastPathComponent).prefix(3).joined(separator: "、")
            status = "\(ok) 项已移到废纸篓，\(failed) 项失败（\(names)）。可能需要在「系统设置 › 隐私与安全性」中给 Pulse「完全磁盘访问权限」或「App 管理」权限。"
            items.removeAll { trashed[$0.url] != nil }
        }
        if error != nil, ok == 0 {
            status = "移到废纸篓失败：\(error!.localizedDescription)"
        }
    }

    static func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
