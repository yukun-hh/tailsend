import Foundation

// Go 核心（build/libtailsend.a）的 Swift 外壳。Go 那边任意线程回调事件，这里转到主线程。

private func withC<T>(_ s: String, _ body: (UnsafeMutablePointer<CChar>) -> T) -> T {
    var bytes = Array(s.utf8CString)
    return bytes.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
}

/// 取回 Go 给的字符串并释放。
private func take(_ p: UnsafeMutablePointer<CChar>?) -> String {
    guard let p else { return "" }
    let s = String(cString: p)
    ts_free(p)
    return s
}

func parseJSON(_ s: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(s.utf8)) }
func toJSON(_ v: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: v) else { return "null" }
    return String(decoding: data, as: UTF8.self)
}

private let eventCallback: ts_event_cb = { p in
    guard let p else { return }
    let text = String(cString: p)
    DispatchQueue.main.async {
        if let ev = parseJSON(text) as? [String: Any] { Core.shared.onEvent?(ev) }
    }
}

final class Core {
    static let shared = Core()
    var onEvent: (([String: Any]) -> Void)?

    func start(dir: String, downloads: String) -> String? {
        let res = withC(dir) { d in withC(downloads) { dl in take(ts_start(d, dl, eventCallback)) } }
        if let o = parseJSON(res) as? [String: Any], let err = o["error"] as? String { return err }
        return nil
    }

    func setConfig(_ cfg: [String: Any]) { _ = withC(toJSON(cfg)) { take(ts_set_config($0)) } }
    func setSaveDir(_ dir: String) { withC(dir) { ts_set_save_dir($0) } }
    func status() -> [String: Any] { parseJSON(take(ts_status())) as? [String: Any] ?? [:] }
    func devices() -> [Device] { ((parseJSON(take(ts_devices())) as? [[String: Any]]) ?? []).map(Device.init) }
    func fingerprint() -> String { take(ts_fingerprint()) }
    func refresh() { DispatchQueue.global().async { ts_refresh() } }

    /// 发文件：返回错误文字，成功是 nil。
    @discardableResult
    func send(to key: String, paths: [URL], pin: String = "") -> String? {
        let files = paths.map { ["name": $0.lastPathComponent, "mime": mimeType(of: $0), "path": $0.path] }
        let res = withC(key) { k in withC(toJSON(files)) { f in withC(pin) { p in take(ts_send(k, f, p)) } } }
        return (parseJSON(res) as? [String: Any])?["error"] as? String
    }

    @discardableResult
    func sendText(to key: String, text: String, pin: String = "") -> String? {
        let res = withC(key) { k in withC(text) { t in withC(pin) { p in take(ts_send_text(k, t, p)) } } }
        return (parseJSON(res) as? [String: Any])?["error"] as? String
    }

    func cancelSend(_ id: String) { withC(id) { ts_cancel_send($0) } }
    func respond(_ id: String, accept: Bool) { withC(id) { ts_respond($0, accept ? 1 : 0) } }
}

struct Device: Equatable {
    let key: String
    let alias: String
    let model: String
    let type: String
    let online: Bool
    let favorite: Bool
    let favHost: String
    let vias: [String]

    init(_ o: [String: Any]) {
        key = o["key"] as? String ?? ""
        alias = o["alias"] as? String ?? ""
        model = o["deviceModel"] as? String ?? ""
        type = o["deviceType"] as? String ?? ""
        online = o["online"] as? Bool ?? false
        favorite = o["favorite"] as? Bool ?? false
        favHost = o["favHost"] as? String ?? ""
        let addrs = o["addresses"] as? [[String: Any]] ?? []
        var seen: [String] = []
        for a in addrs { if let v = a["via"] as? String, !seen.contains(v) { seen.append(v) } }
        vias = seen
    }

    var name: String { alias.isEmpty ? favHost : alias }
}

import UniformTypeIdentifiers

func mimeType(of url: URL) -> String {
    UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
}

func isImageFile(_ url: URL) -> Bool {
    UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
}

func humanSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func viaLabel(_ via: String) -> String {
    switch via {
    case "lan": return "局域网"
    case "tailnet": return "tailnet"
    case "manual": return "手动"
    default: return via
    }
}

/// 设备类型图标（SF Symbols 名字）：按 LocalSend 的 deviceType 和型号猜。
func autoIcon(type: String, model: String) -> String {
    let m = model.lowercased()
    switch type {
    case "web": return "globe"
    case "server", "headless": return "server.rack"
    default: break
    }
    if m.contains("mac") || m.contains("book") { return "laptopcomputer" }
    if type == "desktop" { return "desktopcomputer" }
    if ["pad", "tab", "mro-", "mrx-", "ipad"].contains(where: m.contains) { return "ipad" }
    return "iphone"
}

/// 改名对话框里可选的图标
let deviceIcons: [(String, String)] = [("ipad", "平板"), ("iphone", "手机"), ("laptopcomputer", "笔记本"),
                                       ("desktopcomputer", "台式机"), ("server.rack", "服务器"), ("globe", "网页")]
