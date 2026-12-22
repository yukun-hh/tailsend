import AppKit
import UniformTypeIdentifiers
import Foundation

/// 收到的一样东西（文件或文字消息），带着是谁发的，设备的悬浮球按指纹筛选。
struct Received: Codable, Equatable {
    var path: String       // 文件路径；文字消息是空串
    var name: String
    var size: Int64
    var from: String
    var fingerprint: String
    var time: Date
    var text: String?
    /// 从设备面板里拿掉了（历史记录里还在）
    var hidden: Bool?

    var url: URL? { path.isEmpty ? nil : URL(fileURLWithPath: path) }
    var isImage: Bool { url.map(isImageFile) ?? false }
}

/// 整个 App 的状态：设置、设备、收发进度、收到的历史。界面订阅 changed 重画。
final class Store {
    static let shared = Store()
    let defaults = UserDefaults.standard
    let support: URL

    private(set) var devices: [Device] = []
    private(set) var status: [String: Any] = [:]
    /// 等你点“接收 / 拒绝”的请求：id → 事件
    private(set) var requests: [String: [String: Any]] = [:]
    /// 进行中的发送：id → 最近的事件
    private(set) var sends: [String: [String: Any]] = [:]
    /// 正在收：会话 id → 最近的 receive 事件
    private(set) var receiving: [String: [String: Any]] = [:]
    private(set) var history: [Received] = []
    private var sessionFiles: [String: [Received]] = [:]

    private var observers: [UUID: () -> Void] = [:]

    init() {
        support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TailSend")
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        loadHistory()
    }

    @discardableResult
    func observe(_ f: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = f
        return id
    }
    func unobserve(_ id: UUID) { observers[id] = nil }
    func changed() { observers.values.forEach { $0() } }

    // MARK: 设置
    var alias: String {
        get { defaults.string(forKey: "alias") ?? Host.current().localizedName ?? "Mac" }
        set { defaults.set(newValue, forKey: "alias"); pushConfig() }
    }
    var pin: String {
        get { defaults.string(forKey: "pin") ?? "" }
        set { defaults.set(newValue, forKey: "pin"); pushConfig() }
    }
    /// off 每次问；tailnet 只对经 tailnet 来的不问；all 谁发都收
    var autoMode: String {
        get { defaults.string(forKey: "autoMode") ?? "tailnet" }
        set { defaults.set(newValue, forKey: "autoMode"); pushConfig() }
    }
    var lan: Bool {
        get { defaults.object(forKey: "lan") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lan"); pushConfig() }
    }
    var saveDir: String {
        get { defaults.string(forKey: "saveDir") ?? (NSHomeDirectory() + "/Downloads") }
        set { defaults.set(newValue, forKey: "saveDir"); Core.shared.setSaveDir(newValue) }
    }
    var copyImages: Bool {
        get { defaults.object(forKey: "copyImages") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "copyImages") }
    }
    /// 复制到剪贴板的图片超过 1 MB 先压缩
    /// 离线设备的球先藏起来，在线了再出现
    var hideOfflineBubbles: Bool {
        get { defaults.object(forKey: "hideOfflineBubbles") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "hideOfflineBubbles") }
    }

    var compressClipImages: Bool {
        get { defaults.object(forKey: "compressClipImages") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "compressClipImages") }
    }
    /// 自己的设备（tailnet 上见过的）发来的文字直接写进剪贴板
    var copyTexts: Bool {
        get { defaults.object(forKey: "copyTexts") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "copyTexts") }
    }
    /// 设备面板只显示多久以内收到的（秒），更早的只在历史记录里
    var panelKeep: TimeInterval {
        get { defaults.object(forKey: "panelKeep") as? Double ?? 86400 }
        set { defaults.set(newValue, forKey: "panelKeep"); changed() }
    }
    var copyFiles: Bool {
        get { defaults.object(forKey: "copyFiles") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "copyFiles") }
    }
    /// 手动加的设备：[{name, host, port}]
    var favorites: [[String: Any]] {
        get { (defaults.array(forKey: "favorites") as? [[String: Any]]) ?? [] }
        set { defaults.set(newValue, forKey: "favorites"); pushConfig() }
    }
    /// 开了悬浮球的设备：key → {alias, x, y}
    var bubbles: [String: [String: Any]] {
        get { (defaults.dictionary(forKey: "bubbles") as? [String: [String: Any]]) ?? [:] }
        set { defaults.set(newValue, forKey: "bubbles") }
    }

    /// 自己给设备起的名字和简称：key → {name, short}（和悬浮球开关分开存，隐藏球不会丢）
    var deviceNames: [String: [String: String]] {
        get { (defaults.dictionary(forKey: "deviceNames") as? [String: [String: String]]) ?? [:] }
        set { defaults.set(newValue, forKey: "deviceNames"); changed() }
    }

    /// 显示用的名字：自己起的优先
    func displayName(_ key: String, fallback: String) -> String {
        let custom = (deviceNames[key]?["name"] ?? "").trimmingCharacters(in: .whitespaces)
        return custom.isEmpty ? fallback : custom
    }

    func pushConfig() {
        Core.shared.setConfig([
            "alias": alias, "deviceModel": "macOS", "deviceType": "desktop",
            "pin": pin, "autoAccept": autoMode == "all", "autoAcceptTailnet": autoMode == "tailnet",
            "lan": lan, "favorites": favorites,
        ])
    }

    func addFavorite(name: String, host: String, port: Int) {
        var list = favorites.filter { ($0["host"] as? String)?.lowercased() != host.lowercased() }
        list.append(["name": name, "host": host, "port": port])
        favorites = list
    }

    func removeFavorite(host: String) {
        favorites = favorites.filter { ($0["host"] as? String)?.lowercased() != host.lowercased() }
    }

    func device(_ key: String) -> Device? { devices.first { $0.key == key } }

    // MARK: 状态
    func refresh() {
        devices = Core.shared.devices()
        status = Core.shared.status()
        changed()
    }

    func respond(_ id: String, accept: Bool) {
        requests[id] = nil
        Core.shared.respond(id, accept: accept)
        changed()
    }

    func requests(from fingerprint: String) -> [(String, [String: Any])] {
        requests.filter { ($0.value["fingerprint"] as? String) == fingerprint }.sorted { $0.key < $1.key }
    }

    func sends(to key: String) -> [[String: Any]] { sends.values.filter { ($0["device"] as? String) == key } }
    func receiving(from fingerprint: String) -> [[String: Any]] { receiving.values.filter { ($0["fingerprint"] as? String) == fingerprint } }
    /// 设备面板里显示的：这台设备发来的、最近一段时间内、没被拿掉的
    func recent(from fingerprint: String) -> [Received] {
        let since = Date().addingTimeInterval(-panelKeep)
        return history.filter { $0.fingerprint == fingerprint && $0.time > since && $0.hidden != true }
    }

    /// 从设备面板拿掉（历史记录里还留着）
    func hideFromPanel(_ item: Received) {
        for i in history.indices where history[i] == item { history[i].hidden = true }
        saveHistory()
        changed()
    }

    /// 一键清空这台设备的“最近收到”（历史记录里还留着）
    func clearPanel(from fingerprint: String) {
        let ids = Set(recent(from: fingerprint).map { "\($0.time.timeIntervalSince1970)|\($0.fingerprint)" })
        for i in history.indices where ids.contains("\(history[i].time.timeIntervalSince1970)|\(history[i].fingerprint)") {
            history[i].hidden = true
        }
        saveHistory()
        changed()
    }

    // MARK: 事件
    func handle(_ ev: [String: Any]) {
        let type = ev["type"] as? String ?? ""
        switch type {
        case "devices":
            devices = Core.shared.devices()
        case "state":
            status = Core.shared.status()
        case "request":
            if ev["auto"] as? Bool != true, let id = ev["id"] as? String { requests[id] = ev }
        case "receive":
            let id = ev["id"] as? String ?? ""
            let state = ev["state"] as? String ?? ""
            if state == "receiving" { receiving[id] = ev } else {
                receiving[id] = nil
                requests[id] = nil
                let files = sessionFiles.removeValue(forKey: id) ?? []
                if state == "done" { afterReceive(files) }
            }
        case "received":
            let path = [ev["path"], ev["uri"]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
            let item = Received(path: path, name: ev["name"] as? String ?? "",
                                size: (ev["size"] as? NSNumber)?.int64Value ?? 0, from: ev["from"] as? String ?? "",
                                fingerprint: ev["fingerprint"] as? String ?? "", time: Date(), text: nil)
            addHistory(item)
            sessionFiles[ev["session"] as? String ?? "", default: []].append(item)
        case "message":
            let item = Received(path: "", name: "", size: 0, from: ev["from"] as? String ?? "",
                                fingerprint: ev["fingerprint"] as? String ?? "", time: Date(), text: ev["text"] as? String ?? "")
            addHistory(item)
            let text = item.text ?? ""
            let one = text.replacingOccurrences(of: "\n", with: " ")
            let preview = one.count > 30 ? String(one.prefix(30)) + "…" : one
            if copyTexts && ev["trusted"] as? Bool == true {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                Toast.show("已复制：\(preview)")
            } else {
                Toast.show("\(item.from)：\(preview)")
            }
        case "send":
            let id = ev["id"] as? String ?? ""
            sends[id] = ev
            if ["done", "failed", "canceled"].contains(ev["state"] as? String ?? "") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    self?.sends[id] = nil
                    self?.changed()
                }
            }
        default: break
        }
        changed()
    }

    /// 一次收完：按设置复制到剪贴板。
    /// 图片只放图片数据（和以前的 localsend-clipboard 一样，聊天软件里粘贴是图片）；其他文件放文件链接。
    private func afterReceive(_ files: [Received]) {
        guard !files.isEmpty else { return }
        let images = files.filter(\.isImage)
        let others = files.filter { !$0.isImage }
        var items: [NSPasteboardItem] = []
        if copyImages {
            for f in images {
                guard let url = f.url else { continue }
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if compressClipImages, size > ClipCompress.limit, let small = ClipCompress.compress(url) {
                    // 压缩过的：放压缩后的 JPEG 文件 + JPEG 数据；不放 TIFF / PNG，
                    // 不然粘贴的 App 会挑那份没压缩的位图，又变回很大
                    let item = NSPasteboardItem()
                    if let file = ClipCompress.save(small.jpeg, name: url.lastPathComponent) {
                        item.setString(file.absoluteString, forType: .fileURL)
                    }
                    item.setData(small.jpeg, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
                    items.append(item)
                    Toast.show("已复制（压缩到 \(ClipCompress.mb(small.jpeg.count))）")
                    continue
                }
                guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation else { continue }
                let item = NSPasteboardItem()
                if let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    item.setData(png, forType: .png)
                }
                item.setData(tiff, forType: .tiff)
                items.append(item)
            }
        }
        if copyFiles {
            for f in others {
                guard let url = f.url else { continue }
                let item = NSPasteboardItem()
                item.setString(url.absoluteString, forType: .fileURL)
                items.append(item)
            }
        }
        if !items.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(items)
        }
    }

    // MARK: 历史
    private var historyFile: URL { support.appendingPathComponent("history.json") }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyFile) else { return }
        history = (try? JSONDecoder().decode([Received].self, from: data)) ?? []
    }

    private func addHistory(_ item: Received) {
        history.insert(item, at: 0)
        if history.count > 1000 { history.removeLast(history.count - 1000) }
        saveHistory()
    }

    func removeHistory(where match: (Received) -> Bool) {
        history.removeAll(where: match)
        saveHistory()
        changed()
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) { try? data.write(to: historyFile) }
    }
}

/// 发送进度事件 → 一句话。
func sendLine(_ ev: [String: Any]) -> String {
    let who = ev["alias"] as? String ?? ""
    let total = (ev["total"] as? NSNumber)?.int64Value ?? 0
    let sent = (ev["sent"] as? NSNumber)?.int64Value ?? 0
    switch ev["state"] as? String ?? "" {
    case "waiting": return "等 \(who) 接收…"
    case "sending": return "发给 \(who)：\(humanSize(sent)) / \(humanSize(total))"
    case "done": return (ev["text"] as? Bool == true) ? "已发给 \(who)" : "已发给 \(who)（\(humanSize(total))）"
    case "canceled": return "已取消"
    default: return "没发出去：\(ev["error"] as? String ?? "")"
    }
}
