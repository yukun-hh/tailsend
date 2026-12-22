import AppKit

/// 管理所有设备的悬浮球：每台设备一个，各自开关；拖到哪个球就发给哪台。
final class Bubbles {
    static let shared = Bubbles()
    private var bubbles: [String: DeviceBubble] = [:]
    private var lastSeen: [String: Date] = [:]
    private let requestsPanel = RequestsPanel()

    func isOn(_ key: String) -> Bool { Store.shared.bubbles[key] != nil }

    func toggle(_ device: Device) {
        var all = Store.shared.bubbles
        if all[device.key] != nil {
            all[device.key] = nil
        } else {
            // 新球放在已有的球下面，别叠在一起
            let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let y = f.maxY - 140 - CGFloat(all.count) * 96
            all[device.key] = ["alias": device.name, "x": f.maxX - 96, "y": max(f.minY + 20, y)]
        }
        Store.shared.bubbles = all
        sync()
    }

    func hide(_ key: String) {
        Toast.show("已隐藏，可在菜单栏重新打开")
        var all = Store.shared.bubbles
        all[key] = nil
        Store.shared.bubbles = all
        sync()
    }

    func sync() {
        let want = Store.shared.bubbles
        for (key, b) in bubbles where want[key] == nil {
            b.close()
            bubbles[key] = nil
        }
        for (key, info) in want where bubbles[key] == nil {
            let b = DeviceBubble(key: key, alias: info["alias"] as? String ?? "设备")
            let x = (info["x"] as? NSNumber)?.doubleValue ?? 100
            let y = (info["y"] as? NSNumber)?.doubleValue ?? 100
            b.place(NSPoint(x: x, y: y))
            bubbles[key] = b
        }
        refresh()
    }

    func refresh() {
        for b in bubbles.values { b.refresh() }
        // 没开球的设备发来的请求，放到右上角的通用请求窗
        let orphan = Store.shared.requests.filter { bubbles[$0.value["fingerprint"] as? String ?? ""]?.isShown != true }
        requestsPanel.show(orphan)
    }

    /// 有新请求：对应的球自己展开面板。
    func requestArrived(_ ev: [String: Any]) {
        if let b = bubbles[ev["fingerprint"] as? String ?? ""], b.isShown { b.openPanel() }
    }

    /// 截图前把所有球和面板藏起来，截完再出现
    func hideAllForCapture(_ hidden: Bool) {
        for b in bubbles.values { b.setCaptureHidden(hidden) }
    }

    func pop(_ key: String) { bubbles[key]?.pastePop() }

    func markSeen(_ key: String) { lastSeen[key] = Date() }
    func unseen(_ key: String) -> Int {
        let since = lastSeen[key] ?? Date(timeIntervalSince1970: 0)
        let launch = AppStart.time
        return Store.shared.recent(from: key).filter { $0.time > since && $0.time > launch }.count
    }
}

enum AppStart { static let time = Date() }

/// 一个设备的悬浮球。
final class DeviceBubble: NSObject {
    let key: String
    private(set) var alias: String
    private let panel: FloatingPanel
    private let view: BubbleView
    private var devicePanel: DevicePanel?
    private var finished = Set<String>()
    private var hoverTimer: Timer?

    init(key: String, alias: String) {
        self.key = key
        self.alias = alias
        panel = FloatingPanel(size: NSSize(width: 100, height: 100))
        panel.hasShadow = false
        view = BubbleView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        super.init()
        view.bubble = self
        panel.contentView = view
        panel.alphaValue = 0
        // 先不显示，第一次 refresh 看在不在线再决定
    }

    func place(_ origin: NSPoint) { panel.setFrameOrigin(origin) }
    var frame: NSRect { panel.frame }

    func close() {
        offlineCheck?.invalidate()
        offlineCheck = nil
        shown = false
        devicePanel?.close()
        let p = panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            p.animator().alphaValue = 0
        }, completionHandler: { p.orderOut(nil) })
    }

    /// 截图时藏、离线时藏，两个都没有才显示
    private var captureHidden = false
    private var offlineHidden = true
    private var shown = false
    private var offlineSince: Date?
    private var offlineCheck: Timer?

    func setCaptureHidden(_ hidden: Bool) {
        if hidden { devicePanel?.close() }
        captureHidden = hidden
        // 截图要马上藏、马上回来，不做动画
        if shown { panel.alphaValue = hidden ? 0 : 1 }
    }

    /// 离线超过一会儿就藏起来（刚启动还没找到设备时直接不显示），在线了再弹出来
    private func updateOffline(online: Bool) {
        let grace: TimeInterval = 20
        if online || !Store.shared.hideOfflineBubbles {
            offlineSince = nil
            offlineCheck?.invalidate(); offlineCheck = nil
            setOfflineHidden(false)
            return
        }
        if offlineSince == nil { offlineSince = Date() }
        let justLaunched = Date().timeIntervalSince(AppStart.time) < 15 && !shown
        let gone = Date().timeIntervalSince(offlineSince!)
        if justLaunched || gone >= grace {
            setOfflineHidden(true)
        } else if offlineCheck == nil {
            offlineCheck = Timer.scheduledTimer(withTimeInterval: grace - gone + 0.5, repeats: false) { [weak self] _ in
                self?.offlineCheck = nil
                self?.refresh()
            }
        }
    }

    private func setOfflineHidden(_ hidden: Bool) {
        offlineHidden = hidden
        if hidden, shown {
            shown = false
            devicePanel?.close()
            let p = panel
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                p.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if self?.shown == false { p.orderOut(nil) }
            })
        } else if !hidden, !shown {
            shown = true
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            view.appear()
            if captureHidden { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                panel.animator().alphaValue = 1
            }
        }
    }

    /// 球是不是正显示着（离线藏起来时为 false）
    var isShown: Bool { shown }

    /// 拖着球挪位置时面板先藏起来，放手后在新位置重新出现
    private var panelHiddenForMove = false
    func moveStarted() {
        guard let p = devicePanel, p.isVisible else { return }
        panelHiddenForMove = true
        p.hideForMove()
    }

    func moved() {
        if panelHiddenForMove {
            panelHiddenForMove = false
            devicePanel?.showAfterMove(near: panel.frame)
        }
        var all = Store.shared.bubbles
        guard var info = all[key] else { return }
        info["x"] = panel.frame.origin.x
        info["y"] = panel.frame.origin.y
        all[key] = info
        Store.shared.bubbles = all
        devicePanel?.position(near: panel.frame)
    }

    func refresh() {
        let store = Store.shared
        let dev = store.device(key)
        if let dev, dev.name != alias, !dev.name.isEmpty {
            alias = dev.name
            var all = store.bubbles
            all[key]?["alias"] = alias
            store.bubbles = all
        }
        view.alias = displayName
        view.short = store.deviceNames[key]?["short"] ?? ""
        // 图标：自己选的优先，否则按设备类型猜（猜到的存起来，离线时也能用）
        if let dev {
            let auto = autoIcon(type: dev.type, model: dev.model)
            if (store.bubbles[key]?["autoIcon"] as? String) != auto {
                var all = store.bubbles
                all[key]?["autoIcon"] = auto
                store.bubbles = all
            }
        }
        view.iconName = store.deviceNames[key]?["icon"] ?? (store.bubbles[key]?["autoIcon"] as? String) ?? "iphone"
        // 名字下面那行：像隔空投送一样显示进度状态
        let idle = dev.map { $0.online ? ($0.vias.first.map(viaLabel) ?? "在线") : "离线" } ?? "离线"
        var line = idle
        var tint: NSColor? = nil
        var waiting = false
        let sends = store.sends(to: key)
        if let s = sends.first(where: { ($0["state"] as? String) == "waiting" }) {
            _ = s
            line = "等待接收…"; tint = .systemBlue; waiting = true
        } else if let s = sends.first(where: { ($0["state"] as? String) == "sending" }) {
            let total = (s["total"] as? NSNumber)?.doubleValue ?? 0
            let pct = total > 0 ? Int(((s["sent"] as? NSNumber)?.doubleValue ?? 0) / total * 100) : 0
            line = "正在发送 \(pct)%"; tint = .systemBlue
        } else if let r = store.receiving(from: key).first {
            let total = (r["total"] as? NSNumber)?.doubleValue ?? 0
            let pct = total > 0 ? Int(((r["got"] as? NSNumber)?.doubleValue ?? 0) / total * 100) : 0
            line = "正在接收 \(pct)%"; tint = .systemBlue
        } else if !store.requests(from: key).isEmpty {
            line = "想发给你"; tint = .systemRed
        } else if let s = sends.first {
            switch s["state"] as? String ?? "" {
            case "done": line = "已发送"; tint = .systemBlue
            case "failed": line = "未发送"; tint = .systemRed
            case "canceled": line = "已取消"
            default: break
            }
        }
        view.subtitle = line
        view.subtitleColor = tint
        view.waiting = waiting
        view.online = dev?.online ?? false
        // 发现列表有时比对方发来的请求慢一步：它在发东西过来就算在线
        updateOffline(online: (dev?.online ?? false) || !store.requests(from: key).isEmpty || !store.receiving(from: key).isEmpty)
        view.alert = !store.requests(from: key).isEmpty
        view.badge = Bubbles.shared.unseen(key)
        // 进度：发给它的、从它收的，取一个
        var fraction: Double?
        if let s = store.sends(to: key).first(where: { ["waiting", "sending"].contains($0["state"] as? String ?? "") }) {
            let total = (s["total"] as? NSNumber)?.doubleValue ?? 0
            fraction = total > 0 ? ((s["sent"] as? NSNumber)?.doubleValue ?? 0) / total : 0
        } else if let r = store.receiving(from: key).first {
            let total = (r["total"] as? NSNumber)?.doubleValue ?? 0
            fraction = total > 0 ? ((r["got"] as? NSNumber)?.doubleValue ?? 0) / total : 0
        }
        view.progress = fraction
        // 发完：对勾或摇一摇（每次发送只提示一次）
        for ev in store.sends(to: key) {
            let id = ev["id"] as? String ?? ""
            let state = ev["state"] as? String ?? ""
            guard ["done", "failed"].contains(state), !finished.contains(id) else { continue }
            finished.insert(id)
            if state == "done" { view.flashDone() } else { view.shake() }
        }
        view.update()
        devicePanel?.rebuild()
    }

    /// 自己起的名字优先，没有就用设备自己报的名字
    var displayName: String {
        Store.shared.displayName(key, fallback: alias)
    }

    /// 改显示名和球上的简称（留空就恢复自动）
    func rename() {
        NSApp.activate(ignoringOtherApps: true)
        let info = Store.shared.deviceNames[key] ?? [:]
        let alert = NSAlert()
        alert.messageText = "改名"
        alert.informativeText = "简称显示在球下面，留空就用名字。"
        let name = NSTextField(frame: NSRect(x: 0, y: 30, width: 240, height: 24))
        name.placeholderString = alias
        name.stringValue = info["name"] ?? ""
        let short = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        short.placeholderString = "简称，比如 平板"
        let icon = NSPopUpButton(frame: NSRect(x: 0, y: -32, width: 240, height: 26))
        icon.addItem(withTitle: "图标：自动")
        for (sym, title) in deviceIcons {
            icon.addItem(withTitle: title)
            icon.lastItem?.image = NSImage(systemSymbolName: sym, accessibilityDescription: title)
        }
        if let cur = info["icon"], let i = deviceIcons.firstIndex(where: { $0.0 == cur }) { icon.selectItem(at: i + 1) }
        short.stringValue = info["short"] ?? ""
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 88))
        for v in [name, short, icon] { v.frame.origin.y += 34; box.addSubview(v) }
        alert.accessoryView = box
        alert.window.initialFirstResponder = name
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var all = Store.shared.deviceNames
        var entry = ["name": name.stringValue.trimmingCharacters(in: .whitespaces),
                     "short": String(short.stringValue.trimmingCharacters(in: .whitespaces).prefix(6))]
        if icon.indexOfSelectedItem > 0 { entry["icon"] = deviceIcons[icon.indexOfSelectedItem - 1].0 }
        all[key] = entry
        Store.shared.deviceNames = all
    }

    /// 点球：悬停打开的面板点一下就钉住（鼠标移开也不收）；钉住的再点就收起
    func togglePanel() {
        hoverTimer?.invalidate()
        if let p = devicePanel, p.isVisible {
            if p.autoClose { p.autoClose = false } else { p.close() }
        } else {
            openPanel()
        }
    }

    /// 鼠标停在球上一小会儿就展开面板，移开球和面板就自己收起
    func hoverChanged(_ inside: Bool) {
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard inside, NSEvent.pressedMouseButtons == 0 else { return }
        if let p = devicePanel, p.isVisible { return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            guard let self, NSEvent.pressedMouseButtons == 0,
                  self.panel.frame.contains(NSEvent.mouseLocation) else { return }
            self.openPanel(hover: true)
        }
    }

    func openPanel(hover: Bool = false) {
        if devicePanel == nil { devicePanel = DevicePanel(bubble: self) }
        Bubbles.shared.markSeen(key)
        devicePanel?.show(near: panel.frame, hover: hover)
        refresh()
    }

    /// ⌘V 发送时球也“吞”一下，跟拖进去一样有反馈
    func pastePop() { view.swallow() }

    func dropped(_ payload: Payload) {
        guard let dev = Store.shared.device(key) else {
            Toast.show("\(alias) 不在线")
            return
        }
        send(payload, to: dev.key)
    }
}

/// 发剪贴板里的东西：文件就发文件，图片存成 PNG 发，其他发文字。
func sendClipboard(to key: String) {
    readDrop(NSPasteboard.general) { payload in
        guard let payload else { Toast.show("剪贴板是空的"); return }
        send(payload, to: key)
    }
}

/// 框选截图（Esc 取消），截好直接发给这台设备。截的时候所有球先藏起来。
func screenshotAndSend(to key: String) {
    guard CGPreflightScreenCaptureAccess() else {
        CGRequestScreenCaptureAccess()
        Toast.show("先在“系统设置 › 隐私与安全性 › 录屏与系统录音”里允许 TailSend，再试一次")
        return
    }
    let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TailSend/screenshots")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // 只留最近 20 张
    if let old = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) {
        let sorted = old.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for u in sorted.dropFirst(20) { try? FileManager.default.removeItem(at: u) }
    }
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH.mm.ss"
    let url = dir.appendingPathComponent("截图 \(f.string(from: Date())).png")

    Bubbles.shared.hideAllForCapture(true)
    // 等菜单和球淡出再开始框选
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-i", "-x", url.path]
        p.terminationHandler = { _ in
            DispatchQueue.main.async {
                Bubbles.shared.hideAllForCapture(false)
                // 按了 Esc 就没有文件，什么都不做
                guard FileManager.default.fileExists(atPath: url.path) else { return }
                Bubbles.shared.pop(key)
                send(.files([url]), to: key)
            }
        }
        do { try p.run() } catch {
            Bubbles.shared.hideAllForCapture(false)
            Toast.show("截图没打开：\(error.localizedDescription)")
        }
    }
}

func pickAndSend(to key: String) {
    let open = NSOpenPanel()
    open.allowsMultipleSelection = true
    open.canChooseDirectories = true
    NSApp.activate(ignoringOtherApps: true)
    if open.runModal() == .OK, !open.urls.isEmpty { send(.files(open.urls), to: key) }
}

/// 点球展开的面板：这台设备的请求、进度、它发来的东西、快捷操作。
final class DevicePanel: NSObject {
    private weak var bubble: DeviceBubble?
    private let panel = FloatingPanel(size: NSSize(width: 300, height: 200))
    private let stack = NSStackView()
    private var monitors: [Any] = []
    /// 在面板里接着看这台设备的全部历史
    private var showingHistory = false
    private var historyLimit = 24
    private var lastSignature = ""
    private weak var historyScroll: NSScrollView?
    private var scrollObserver: Any?

    init(bubble: DeviceBubble) {
        self.bubble = bubble
        super.init()
        let root = NSView()
        let bg = backdrop()
        bg.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bg)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: root.leadingAnchor), bg.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bg.topAnchor.constraint(equalTo: root.topAnchor), bg.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            root.widthAnchor.constraint(equalToConstant: 300),
        ])
        panel.contentView = root
    }

    var isVisible: Bool { panel.isShown }
    /// 悬停打开的：鼠标离开球和面板就收起
    var autoClose = false {
        didSet { autoClose ? startLeaveWatch() : stopLeaveWatch() }
    }
    private var leaveTimer: Timer?
    private var outsideSince: Date?

    private func startLeaveWatch() {
        guard leaveTimer == nil else { return }
        outsideSince = nil
        leaveTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let bubble = self.bubble else { return }
            let m = NSEvent.mouseLocation
            // 按着鼠标（比如正从面板往外拖东西）时不收
            let inside = self.panel.frame.insetBy(dx: -10, dy: -10).contains(m)
                || bubble.frame.insetBy(dx: -4, dy: -4).contains(m)
                || NSEvent.pressedMouseButtons != 0
            if inside { self.outsideSince = nil; return }
            if self.outsideSince == nil { self.outsideSince = Date() }
            if Date().timeIntervalSince(self.outsideSince!) > 0.35 { self.close() }
        }
    }

    func hideForMove() {
        stopLeaveWatch()
        panel.fadeOut(duration: 0.1)
    }

    func showAfterMove(near frame: NSRect) {
        position(near: frame)
        panel.fadeIn()
        if autoClose { startLeaveWatch() }
    }

    private func stopLeaveWatch() {
        leaveTimer?.invalidate()
        leaveTimer = nil
    }

    func show(near frame: NSRect, hover: Bool = false) {
        rebuild(force: true)
        position(near: frame)
        if !panel.isShown {
            autoClose = hover
            panel.fadeIn()
            panel.makeKey()
        } else if !hover {
            autoClose = false
        }
        // 点别处就收起
        if monitors.isEmpty {
            if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.close() }) { monitors.append(g) }
            if let k = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
                guard let self, e.window === self.panel, let key = self.bubble?.key else { return e }
                let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods == .command, e.charactersIgnoringModifiers?.lowercased() == "v" {
                    sendClipboard(to: key)
                    self.bubble?.pastePop()
                    return nil
                }
                if e.keyCode == 53 { self.close(); return nil }   // Esc
                return e
            }) { monitors.append(k) }
            if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown], handler: { [weak self] e in
                if let self, e.window !== self.panel, e.window?.contentView as? BubbleView == nil { self.close() }
                return e
            }) { monitors.append(l) }
        }
    }

    func position(near frame: NSRect) {
        let size = panel.contentView?.fittingSize ?? NSSize(width: 300, height: 200)
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame ?? NSScreen.main!.visibleFrame
        let onRight = frame.midX > screen.midX
        var x = onRight ? frame.minX - size.width - 6 : frame.maxX + 6
        var y = frame.maxY - size.height
        x = min(max(x, screen.minX + 4), screen.maxX - size.width - 4)
        y = min(max(y, screen.minY + 4), screen.maxY - size.height - 4)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    func close() {
        if showingHistory {
            showingHistory = false
            lastSignature = ""
        }
        if panel.isShown { panel.fadeOut() }
        autoClose = false
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
    }

    private func itemID(_ r: Received) -> String { "\(r.time.timeIntervalSince1970)|\(r.path)|\(r.text?.hashValue ?? 0)" }

    private func signature() -> String {
        guard let bubble else { return "" }
        let store = Store.shared
        let dev = store.device(bubble.key)
        var parts = [bubble.displayName, dev?.model ?? "", "\(dev?.online ?? false)", dev?.vias.joined() ?? "",
                     "\(showingHistory)", "\(historyLimit)"]
        parts += store.requests(from: bubble.key).map(\.0)
        parts += store.sends(to: bubble.key).map { "\($0["id"] ?? "")\($0["state"] ?? "")\($0["sent"] ?? "")" }
        parts += store.receiving(from: bubble.key).map { "\($0["id"] ?? "")\($0["got"] ?? "")" }
        let items = showingHistory ? store.history.filter { $0.fingerprint == bubble.key } : store.recent(from: bubble.key)
        parts.append("\(items.count)")
        parts += items.prefix(showingHistory ? historyLimit : 12).map(itemID)
        return parts.joined(separator: "\u{1}")
    }

    private static let tipTime: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    /// 一个收到的东西的方块：双击打开（文字是复制），能拖出去，右键菜单
    private func historyTile(_ r: Received) -> ItemTile {
        let tile = ItemTile(DragThing(url: r.url, text: r.text), size: 60)
        tile.toolTip = DevicePanel.tipTime.string(from: r.time) + " · " + (r.url == nil ? (r.text ?? "") : r.name)
        tile.onDoubleClick = {
            if let url = r.url { NSWorkspace.shared.open(url) }
            else if let t = r.text { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string); Toast.show("已复制") }
        }
        tile.menuItems = { [weak self] in
            let m = NSMenu()
            m.addItem(ClosureMenuItem(title: "复制") { copyOriginal(r) })
            if let url = r.url { m.addItem(ClosureMenuItem(title: "在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }) }
            // 从面板拿掉用右上角的 ×，菜单里不重复；历史里才有“删除这条记录”
            if self?.showingHistory == true {
                m.addItem(.separator())
                m.addItem(ClosureMenuItem(title: "删除这条记录") { Store.shared.removeHistory { $0 == r } })
            }
            return m
        }
        return tile
    }

    /// 面板收着的时候不画；内容没变也不重画。
    func rebuild(force: Bool = false) {
        guard let bubble else { return }
        if !force && !panel.isShown { lastSignature = ""; return }
        let sig = signature()
        if !force && sig == lastSignature { return }
        lastSignature = sig
        let savedScroll = historyScroll?.contentView.bounds.origin
        if let o = scrollObserver { NotificationCenter.default.removeObserver(o); scrollObserver = nil }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let store = Store.shared
        let dev = store.device(bubble.key)
        stack.addArrangedSubview(label(bubble.displayName, size: 14, bold: true))
        let sub = [dev?.model ?? "", dev.map { $0.online ? $0.vias.map(viaLabel).joined(separator: " · ") : "离线" } ?? "离线"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        stack.addArrangedSubview(label(sub, size: 11, color: .secondaryLabelColor))

        for (id, ev) in store.requests(from: bubble.key) {
            let files = ev["files"] as? [[String: Any]] ?? []
            let total = (ev["total"] as? NSNumber)?.int64Value ?? 0
            let what = files.count == 1 ? (files[0]["name"] as? String ?? "1 个文件") : "\(files.count) 个文件"
            let line = label("要发给你 \(what)，共 \(humanSize(total))", size: 12, bold: true)
            let accept = PillButton("接收", symbol: "checkmark", primary: true) { store.respond(id, accept: true) }
            let reject = PillButton("拒绝", symbol: "xmark") { store.respond(id, accept: false) }
            let row = NSStackView(views: [accept, reject])
            stack.addArrangedSubview(line)
            stack.addArrangedSubview(row)
        }
        for s in store.sends(to: bubble.key) {
            stack.addArrangedSubview(label(sendLine(s), size: 12, color: (s["state"] as? String) == "failed" ? .systemRed : .controlAccentColor))
        }
        for r in store.receiving(from: bubble.key) {
            let got = (r["got"] as? NSNumber)?.int64Value ?? 0, total = (r["total"] as? NSNumber)?.int64Value ?? 0
            stack.addArrangedSubview(label("正在收：\(humanSize(got)) / \(humanSize(total))", size: 12, color: .controlAccentColor))
        }

        if showingHistory {
            let all = store.history.filter { $0.fingerprint == bubble.key }
            let shown = Array(all.prefix(historyLimit))
            let more = all.count - shown.count
            stack.addArrangedSubview(label(all.isEmpty ? "还没收到过它的东西" : "全部 \(all.count) 条",
                                           size: 11, color: .secondaryLabelColor))
            if !shown.isEmpty {
                let grid = TileGrid()
                grid.tileSize = 60
                grid.tiles = shown.map { historyTile($0) }
                let rows = (shown.count + 3) / 4
                let height = CGFloat(rows) * 68 - 8
                grid.frame = NSRect(x: 0, y: 0, width: 272, height: height)
                let scroll = NSScrollView()
                scroll.drawsBackground = false
                scroll.hasVerticalScroller = true
                scroll.autohidesScrollers = true
                scroll.documentView = grid
                scroll.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(scroll)
                scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                scroll.heightAnchor.constraint(equalToConstant: min(height, 340)).isActive = true
                historyScroll = scroll
                if let savedScroll { scroll.contentView.scroll(to: savedScroll); scroll.reflectScrolledClipView(scroll.contentView) }
                // 滚到底附近就再加载 24 条
                if more > 0 {
                    scroll.contentView.postsBoundsChangedNotifications = true
                    scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self, weak scroll] _ in
                        guard let self, let scroll else { return }
                        let visible = scroll.contentView.bounds
                        if visible.maxY > height - 60 {
                            self.historyLimit += 24
                            self.rebuild()
                        }
                    }
                }
            }
        } else {
            historyScroll = nil
            let recent = store.recent(from: bubble.key).prefix(12)
            if !recent.isEmpty {
                // 标题行：左边“最近收到”，右边“清空”（只从面板拿掉，历史里还在）
                let title = label("最近收到", size: 11, color: .secondaryLabelColor)
                let clear = ClosureButton(title: "清空", target: nil, action: nil)
                clear.isBordered = false
                clear.attributedTitle = NSAttributedString(string: "清空", attributes: [
                    .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.systemBlue])
                let fp = bubble.key
                clear.handler = { Store.shared.clearPanel(from: fp) }
                clear.target = clear
                clear.action = #selector(ClosureButton.fire)
                clear.toolTip = "从面板拿掉，历史里还能看到"
                let gap = NSView()
                gap.setContentHuggingPriority(.init(1), for: .horizontal)
                let header = NSStackView(views: [title, gap, clear])
                stack.addArrangedSubview(header)
                header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                let grid = TileGrid()
                grid.tileSize = 60
                grid.tiles = recent.map { r in
                    let tile = historyTile(r)
                    tile.onDelete = { Store.shared.hideFromPanel(r) }
                    return tile
                }
                grid.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(grid)
                grid.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                let rows = (recent.count + 3) / 4
                grid.heightAnchor.constraint(equalToConstant: CGFloat(rows) * 68 - 8).isActive = true
            } else {
                stack.addArrangedSubview(label("没有记录", size: 11, color: .secondaryLabelColor))
            }
        }

        // 发送靠拖到球上或在面板上按 ⌘V；只放截图和历史两个按钮
        let hint = NSTextField(labelWithString: "拖到球上或按 ⌘V 发送")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [
            hint, spacer,
            PillButton("截图", symbol: "camera.viewfinder") { [weak self] in
                guard let key = self?.bubble?.key else { return }
                screenshotAndSend(to: key)
            },
            PillButton(showingHistory ? "收起" : "历史", symbol: showingHistory ? "chevron.up" : "clock.arrow.circlepath") { [weak self] in
                guard let self else { return }
                self.showingHistory.toggle()
                self.historyLimit = 24
                self.rebuild()
            },
        ])
        actions.spacing = 6
        stack.addArrangedSubview(actions)
        actions.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        if panel.isShown { position(near: bubble.frame) }
    }
}

/// 没开球的设备发来的请求：右上角一个小窗，接收 / 拒绝。
final class RequestsPanel {
    private let panel = FloatingPanel(size: NSSize(width: 320, height: 100))
    private let stack = NSStackView()

    init() {
        let root = NSView()
        let bg = backdrop()
        bg.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bg)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: root.leadingAnchor), bg.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bg.topAnchor.constraint(equalTo: root.topAnchor), bg.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            root.widthAnchor.constraint(equalToConstant: 300),
        ])
        panel.contentView = root
    }

    func show(_ requests: [String: [String: Any]]) {
        guard !requests.isEmpty else { if panel.isShown { panel.fadeOut() }; return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (id, ev) in requests.sorted(by: { $0.key < $1.key }) {
            let files = ev["files"] as? [[String: Any]] ?? []
            let total = (ev["total"] as? NSNumber)?.int64Value ?? 0
            let what = files.count == 1 ? (files[0]["name"] as? String ?? "1 个文件") : "\(files.count) 个文件"
            stack.addArrangedSubview(label("\(ev["from"] as? String ?? "有人") 要发给你 \(what)", size: 13, bold: true))
            stack.addArrangedSubview(label("共 \(humanSize(total)) · 经\(viaLabel(ev["via"] as? String ?? ""))", size: 11, color: .secondaryLabelColor))
            stack.addArrangedSubview(NSStackView(views: [
                PillButton("接收", symbol: "checkmark", primary: true) { Store.shared.respond(id, accept: true) },
                PillButton("拒绝", symbol: "xmark") { Store.shared.respond(id, accept: false) },
            ]))
        }
        let size = panel.contentView!.fittingSize
        let f = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height - 12, width: size.width, height: size.height), display: true)
        if !panel.isShown { panel.fadeIn(rise: -14, duration: 0.28) }
    }
}

/// 菜单里的“复制”：原样复制到剪贴板，图片不压缩（原图数据 + 文件），文件放文件，文字放文字
func copyOriginal(_ r: Received) {
    let pb = NSPasteboard.general
    if let text = r.text, r.url == nil {
        pb.clearContents()
        pb.setString(text, forType: .string)
        Toast.show("已复制")
        return
    }
    guard let url = r.url, FileManager.default.fileExists(atPath: url.path) else {
        Toast.show("文件已经不在了")
        return
    }
    let item = NSPasteboardItem()
    item.setString(url.absoluteString, forType: .fileURL)
    if r.isImage, let data = try? Data(contentsOf: url) {
        // 原图原格式放进去（PNG 就是 PNG，JPEG 就是 JPEG），能直接粘成图片
        let ext = url.pathExtension.lowercased()
        if ext == "png" { item.setData(data, forType: .png) }
        else if ext == "jpg" || ext == "jpeg" { item.setData(data, forType: NSPasteboard.PasteboardType("public.jpeg")) }
        else if ext == "tif" || ext == "tiff" { item.setData(data, forType: .tiff) }
        else if let img = NSImage(data: data), let tiff = img.tiffRepresentation { item.setData(tiff, forType: .tiff) }
    }
    pb.clearContents()
    pb.writeObjects([item])
    Toast.show("已复制")
}
