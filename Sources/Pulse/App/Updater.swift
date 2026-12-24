import AppKit
import Observation

/// 一键更新：在本地源码目录执行 scripts/update.sh（git 拉取 → 构建 → 覆盖安装），然后重启 Pulse。
@MainActor
@Observable
final class Updater {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(count: Int, summary: [String])
        case updating(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    @ObservationIgnored private var lastCheck: Date?

    /// 构建时写入 Info.plist 的源码目录，缺省为 ~/Pulse
    var sourceDir: URL {
        if let path = Bundle.main.object(forInfoDictionaryKey: "PulseSourceDir") as? String {
            return URL(fileURLWithPath: path)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pulse")
    }

    private var script: URL { sourceDir.appendingPathComponent("scripts/update.sh") }

    var isBusy: Bool {
        switch state {
        case .checking, .updating: true
        default: false
        }
    }

    /// 打开设置页时调用；10 分钟内不重复检查
    func checkIfStale() {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 600 { return }
        check()
    }

    func check() {
        guard !isBusy else { return }
        guard FileManager.default.isExecutableFile(atPath: script.path) else {
            state = .failed("找不到源码目录：\(sourceDir.path)")
            return
        }
        state = .checking
        lastCheck = Date()
        // 源码可能已在本机更新，但「应用程序」中的运行版本还未重新构建。
        let revision = Bundle.main.object(forInfoDictionaryKey: "PulseSourceRevision") as? String
        run(["--check", revision ?? ""], onLine: nil) { [weak self] status, output in
            guard let self else { return }
            let lines = output.split(separator: "\n").map(String.init)
            if status == 0, let first = lines.first, let count = Int(first.trimmingCharacters(in: .whitespaces)) {
                self.state = count > 0 ? .available(count: count, summary: Array(lines.dropFirst())) : .upToDate
            } else {
                self.state = .failed(Self.tail(output, fallback: "检查更新失败"))
            }
        }
    }

    func update() {
        guard !isBusy else { return }
        let target = Bundle.main.bundlePath
        state = .updating("准备中…")
        run(["--apply", target], onLine: { [weak self] line in
            if line.hasPrefix("▸") { self?.state = .updating(String(line.dropFirst(2))) }
        }) { [weak self] status, output in
            guard let self else { return }
            if status == 0 {
                self.relaunch(target)
            } else {
                self.state = .failed(Self.tail(output, fallback: "更新失败"))
            }
        }
    }

    private func relaunch(_ path: String) {
        state = .updating("重启中…")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: - 运行脚本

    private func run(_ args: [String],
                     onLine: ((String) -> Void)?,
                     completion: @escaping (Int32, String) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path] + args
        process.currentDirectoryURL = sourceDir
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let buffer = OutputBuffer()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            buffer.append(text)
            guard let onLine else { return }
            for line in text.split(separator: "\n") {
                let s = String(line)
                DispatchQueue.main.async { MainActor.assumeIsolated { onLine(s) } }
            }
        }
        process.terminationHandler = { proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            if let rest = try? pipe.fileHandleForReading.readToEnd(), let text = String(data: rest, encoding: .utf8) {
                buffer.append(text)
            }
            let status = proc.terminationStatus
            let output = buffer.value
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(status, output) } }
        }
        do {
            try process.run()
        } catch {
            completion(-1, error.localizedDescription)
        }
    }

    private static func tail(_ output: String, fallback: String) -> String {
        let lines = output.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let errors = lines.filter { $0.contains("error") || $0.contains("fatal") }
        let pick = (errors.isEmpty ? lines.suffix(2) : errors.suffix(2)).joined(separator: "\n")
        return pick.isEmpty ? fallback : pick
    }
}

/// 线程安全的输出缓冲
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    func append(_ s: String) { lock.lock(); text += s; lock.unlock() }
    var value: String { lock.lock(); defer { lock.unlock() }; return text }
}
