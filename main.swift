import Cocoa
import Foundation

// MARK: - rclone RC API Models

struct CoreStats: Decodable {
    let bytes: Int64?
    let speed: Double?
    let eta: Double?
    let errors: Int?
    let transfers: Int?
    let transferring: [TransferItem]?
}

struct TransferItem: Decodable {
    let name: String?
    let size: Int64?
    let bytes: Int64?
    let percentage: Int?
    let speed: Double?
    let speedAvg: Double?
    let eta: Double?
}

struct VfsStats: Decodable {
    let diskCache: DiskCacheStats?
}

struct DiskCacheStats: Decodable {
    let bytesUsed: Int64?
    let files: Int?
    let uploadsInProgress: Int?
    let uploadsQueued: Int?
    let erroredFiles: Int?
}

struct VfsQueueResponse: Decodable {
    let queue: [VfsQueueItem]?
}

struct VfsQueueItem: Decodable {
    let name: String?
    let size: Int64?
    let expiry: Double?
    let uploading: Bool?
    let tries: Int?
}

struct TransferredResponse: Decodable {
    let transferred: [TransferredItem]?
}

struct TransferredItem: Decodable {
    let name: String?
    let size: Int64?
    let error: String?
    let completed_at: String?
}

struct Snapshot {
    let connected: Bool
    let stats: CoreStats?
    let vfs: VfsStats?
    let queue: [VfsQueueItem]
    let done: [TransferredItem]
}

// MARK: - Formatting Helpers

func fmtBytes(_ n: Int64) -> String {
    let units = ["B", "KB", "MB", "GB", "TB"]
    var v = Double(abs(n))
    var i = 0
    while v >= 1024.0 && i < units.count - 1 {
        v /= 1024.0
        i += 1
    }
    let sign = n < 0 ? "-" : ""
    if i == 0 {
        return "\(sign)\(Int(v)) B"
    }
    let fmt = v >= 100 ? "%.0f" : "%.1f"
    return "\(sign)\(String(format: fmt, v)) \(units[i])"
}

func fmtSpeed(_ bps: Double) -> String {
    return fmtBytes(Int64(max(0, bps))) + "/s"
}

func truncateName(_ name: String, maxLen: Int = 36) -> String {
    if name.count <= maxLen { return name }
    let head = name.prefix(maxLen - 15)
    let tail = name.suffix(12)
    return "\(head)…\(tail)"
}

func fmtTime(_ iso: String?) -> String {
    guard let iso = iso else { return "" }
    let f1 = ISO8601DateFormatter()
    f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let f2 = ISO8601DateFormatter()
    f2.formatOptions = [.withInternetDateTime]
    guard let date = f1.date(from: iso) ?? f2.date(from: iso) else { return "" }
    let out = DateFormatter()
    out.dateFormat = "HH:mm:ss"
    return out.string(from: date)
}

// MARK: - App Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var timer: Timer?
    private let baseURL = "http://127.0.0.1:5572"
    private let mountPath = NSHomeDirectory() + "/GoogleDrive"
    private var isFetching = false
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.0
        cfg.timeoutIntervalForResource = 3.0
        return URLSession(configuration: cfg)
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu = NSMenu()
        menu.autoenablesItems = false
        statusItem.menu = menu

        applySnapshot(Snapshot(connected: false, stats: nil, vfs: nil, queue: [], done: []))

        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    private func postJSON<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        guard let url = URL(string: baseURL + path) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func poll() {
        if isFetching { return }
        isFetching = true
        Task {
            defer { self.isFetching = false }
            do {
                let stats = try await postJSON("/core/stats", as: CoreStats.self)
                let vfs = try? await postJSON("/vfs/stats", as: VfsStats.self)
                let queueResp = try? await postJSON("/vfs/queue", as: VfsQueueResponse.self)
                let doneResp = try? await postJSON("/core/transferred", as: TransferredResponse.self)
                let snap = Snapshot(
                    connected: true,
                    stats: stats,
                    vfs: vfs,
                    queue: queueResp?.queue ?? [],
                    done: doneResp?.transferred ?? []
                )
                applySnapshot(snap)
            } catch {
                applySnapshot(Snapshot(connected: false, stats: nil, vfs: nil, queue: [], done: []))
            }
        }
    }

    private func setButton(symbol: String, title: String, tooltip: String) {
        guard let btn = statusItem.button else { return }
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Google Drive")
        img?.isTemplate = true
        btn.image = img
        btn.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        if title.isEmpty {
            btn.title = ""
        } else {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            btn.attributedTitle = NSAttributedString(string: " " + title, attributes: [.font: font])
        }
        btn.toolTip = tooltip
    }

    private func infoItem(_ title: String, indent: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.indentationLevel = indent
        return item
    }

    private func applySnapshot(_ snap: Snapshot) {
        menu.removeAllItems()

        if !snap.connected {
            setButton(symbol: "exclamationmark.icloud", title: "未连接", tooltip: "rclone 未运行或无法连接 127.0.0.1:5572")
            menu.addItem(infoItem("Google Drive：未连接 rclone"))
        } else {
            let transferring = snap.stats?.transferring ?? []
            let dc = snap.vfs?.diskCache
            let inProg = dc?.uploadsInProgress ?? transferring.count
            let queued = dc?.uploadsQueued ?? snap.queue.count
            let speed = snap.stats?.speed ?? 0
            let errs = (snap.stats?.errors ?? 0) + (dc?.erroredFiles ?? 0)

            if !transferring.isEmpty || inProg > 0 {
                let barTitle: String
                if transferring.count == 1, let pct = transferring[0].percentage {
                    barTitle = "\(pct)% · \(fmtSpeed(speed))"
                } else if !transferring.isEmpty {
                    barTitle = "\(transferring.count)个 · \(fmtSpeed(speed))"
                } else {
                    barTitle = "上传中(\(inProg))"
                }
                setButton(
                    symbol: "icloud.and.arrow.up",
                    title: barTitle,
                    tooltip: "Google Drive 正在同步 · \(fmtSpeed(speed))"
                )
                menu.addItem(infoItem("Google Drive：正在同步 · \(fmtSpeed(speed))"))
            } else if queued > 0 || !snap.queue.isEmpty {
                let cnt = max(queued, snap.queue.count)
                setButton(
                    symbol: "icloud.and.arrow.up",
                    title: "待上传(\(cnt))",
                    tooltip: "Google Drive 有 \(cnt) 个文件等待上传"
                )
                menu.addItem(infoItem("Google Drive：\(cnt) 个文件等待上传"))
            } else {
                setButton(
                    symbol: "checkmark.icloud",
                    title: "",
                    tooltip: "Google Drive 已全部同步"
                )
                menu.addItem(infoItem("Google Drive：已同步 · 空闲"))
            }

            if errs > 0 {
                menu.addItem(infoItem("⚠️ 错误数：\(errs)"))
            }

            // Active transfers
            if !transferring.isEmpty {
                menu.addItem(.separator())
                menu.addItem(infoItem("正在传输 (\(transferring.count))"))
                for t in transferring.prefix(8) {
                    let name = truncateName(t.name ?? "未知文件")
                    let pct = t.percentage ?? 0
                    let spd = t.speedAvg ?? t.speed ?? 0
                    let doneB = fmtBytes(t.bytes ?? 0)
                    let totB = fmtBytes(t.size ?? 0)
                    menu.addItem(infoItem("\(name)  \(pct)% (\(doneB)/\(totB) · \(fmtSpeed(spd)))", indent: 1))
                }
            }

            // VFS queue
            if !snap.queue.isEmpty {
                menu.addItem(.separator())
                menu.addItem(infoItem("上传队列 (\(snap.queue.count))"))
                for q in snap.queue.prefix(8) {
                    let name = truncateName(q.name ?? "未知文件")
                    let sz = fmtBytes(q.size ?? 0)
                    let state: String
                    if q.uploading == true {
                        state = "上传中"
                    } else if let exp = q.expiry, exp > 0 {
                        state = "\(Int(ceil(exp)))秒后上传"
                    } else {
                        state = "排队中"
                    }
                    menu.addItem(infoItem("\(name) (\(sz) · \(state))", indent: 1))
                }
            }

            // Recent completed
            let recent = Array(snap.done.reversed().prefix(5))
            if !recent.isEmpty {
                menu.addItem(.separator())
                menu.addItem(infoItem("最近完成"))
                for item in recent {
                    let mark = (item.error?.isEmpty == false) ? "✗" : "✓"
                    let name = truncateName(item.name ?? "")
                    let sz = fmtBytes(item.size ?? 0)
                    let tm = fmtTime(item.completed_at)
                    let suffix = tm.isEmpty ? sz : "\(sz) · \(tm)"
                    menu.addItem(infoItem("\(mark) \(name) (\(suffix))", indent: 1))
                }
            }

            // Cache summary
            if let dc = dc {
                menu.addItem(.separator())
                let used = fmtBytes(dc.bytesUsed ?? 0)
                let files = dc.files ?? 0
                menu.addItem(infoItem("本地缓存：\(used) / 10 GB（\(files) 个文件）"))
            }
        }

        // Actions
        menu.addItem(.separator())

        let openFinder = NSMenuItem(title: "在 Finder 中打开 GoogleDrive", action: #selector(onOpenFinder), keyEquivalent: "o")
        openFinder.target = self
        menu.addItem(openFinder)

        let openWeb = NSMenuItem(title: "打开 Web 监控面板", action: #selector(onOpenWeb), keyEquivalent: "w")
        openWeb.target = self
        menu.addItem(openWeb)

        let restartMount = NSMenuItem(title: "重新挂载 Google Drive", action: #selector(onRestartMount), keyEquivalent: "r")
        restartMount.target = self
        menu.addItem(restartMount)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出状态栏图标", action: #selector(onQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func onOpenFinder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: mountPath))
    }

    @objc private func onOpenWeb() {
        if let url = URL(string: baseURL + "/") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func onRestartMount() {
        let uid = getuid()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = ["kickstart", "-k", "gui/\(uid)/org.rclone.gdrive"]
        try? proc.run()
    }

    @objc private func onQuit() {
        NSApp.terminate(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
