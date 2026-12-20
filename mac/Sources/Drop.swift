import AppKit
import UniformTypeIdentifiers

/// 拖进来的东西，整理成“一组文件”或“一段文字”。
enum Payload {
    case files([URL])
    case text(String)
}

/// 悬浮球接受的拖放类型。
let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff,
    NSPasteboard.PasteboardType(UTType.jpeg.identifier), NSPasteboard.PasteboardType(UTType.image.identifier)]
    + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

/// 临时放拖到球上的图片数据、文件承诺、压缩的文件夹；启动时清理一天以前的。
let dropsDir: URL = {
    let dir = Store.shared.support.appendingPathComponent("drops")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}()

func cleanDrops() {
    let fm = FileManager.default
    let old = Date().addingTimeInterval(-86400)
    for url in (try? fm.contentsOfDirectory(at: dropsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        if date < old { try? fm.removeItem(at: url) }
    }
}

private func freshDir() -> URL {
    let dir = dropsDir.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// 读拖放剪贴板。文件承诺是异步的，所以用回调（主线程）。
func readDrop(_ pb: NSPasteboard, done: @escaping (Payload?) -> Void) {
    if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
        done(.files(urls))
        return
    }
    if let promises = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty {
        let dir = freshDir()
        var got: [URL] = []
        var left = promises.count
        for p in promises {
            p.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: .main) { url, error in
                if error == nil { got.append(url) }
                left -= 1
                if left == 0 { done(got.isEmpty ? nil : .files(got)) }
            }
        }
        return
    }
    if let image = NSImage(pasteboard: pb), let tiff = image.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let url = freshDir().appendingPathComponent("图片-\(f.string(from: Date())).png")
        if (try? png.write(to: url)) != nil {
            done(.files([url]))
            return
        }
    }
    if let s = pb.string(forType: .string), !s.isEmpty {
        done(.text(s))
        return
    }
    if let url = pb.readObjects(forClasses: [NSURL.self])?.first as? URL {
        done(.text(url.absoluteString))
        return
    }
    done(nil)
}

/// 文件夹先压成 zip（LocalSend 对文件夹的支持各家不一样，zip 最稳）。
func prepareForSending(_ urls: [URL]) -> [URL] {
    urls.map { url in
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return url }
        let zip = freshDir().appendingPathComponent(url.lastPathComponent + ".zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", url.path, zip.path]
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? zip : url
    }
}

/// 把载荷发给某台设备，出错时提示。
func send(_ payload: Payload, to key: String) {
    switch payload {
    case .files(let urls):
        DispatchQueue.global().async {
            let ready = prepareForSending(urls)
            let err = Core.shared.send(to: key, paths: ready)
            if let err { DispatchQueue.main.async { Toast.show("发送失败：\(err)") } }
        }
    case .text(let text):
        if let err = Core.shared.sendText(to: key, text: text) { Toast.show("发送失败：\(err)") }
    }
}

/// 屏幕角落的一句提示，几秒后消失。
enum Toast {
    private static var panel: NSPanel?

    static func show(_ text: String) {
        panel?.fadeOut()
        let label = NSTextField(labelWithString: text)
        label.textColor = .white
        label.font = .systemFont(ofSize: 13)
        label.maximumNumberOfLines = 3
        label.preferredMaxLayoutWidth = 360
        let size = label.fittingSize
        let box = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 28, height: size.height + 18))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        box.layer?.cornerRadius = 10
        label.frame = NSRect(x: 14, y: 9, width: size.width, height: size.height)
        box.addSubview(label)
        let p = FloatingPanel(size: box.frame.size)
        p.contentView = box
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - box.frame.width / 2, y: f.maxY - box.frame.height - 24))
        }
        p.ignoresMouseEvents = true
        p.fadeIn(rise: 12, duration: 0.25)
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if panel === p { p.fadeOut(duration: 0.3); panel = nil } }
    }
}

/// 所有悬浮窗的基础：不抢焦点、浮在最上面、跟着到每个桌面（包括全屏应用的桌面）。
class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { true }
}

// MARK: 动效小工具

extension NSWindow {
    /// 淡入并往上浮一点点出现。
    func fadeIn(rise: CGFloat = 8, duration: TimeInterval = 0.2) {
        let target = frame
        alphaValue = 0
        setFrame(target.offsetBy(dx: 0, dy: -rise), display: false)
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            animator().setFrame(target, display: true)
        }
    }

    /// 淡出后收起。中途又被 fadeIn 的不会被收起。
    func fadeOut(duration: TimeInterval = 0.15, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if let self, self.alphaValue == 0 { self.orderOut(nil) }
            then?()
        })
    }

    /// 看得见而且不是正在淡出
    var isShown: Bool { isVisible && alphaValue > 0 }
}

/// 以 view 里的某一点为中心缩放（AppKit 给视图的图层锚点在左下角，所以要自己补位移）。
func scaleTransform(_ s: CGFloat, around c: CGPoint) -> CATransform3D {
    CATransform3DScale(CATransform3DMakeTranslation(c.x * (1 - s), c.y * (1 - s), 0), s, s, 1)
}

/// 图层动画：缩放 + 透明度，从 from 到 to。结束后保持终点样子，completion 里再收拾。
func animateLayer(_ layer: CALayer?, around c: CGPoint, scale: (CGFloat, CGFloat), opacity: (Float, Float),
                  duration: CFTimeInterval = 0.22, spring: Bool = false, completion: (() -> Void)? = nil) {
    guard let layer else { completion?(); return }
    CATransaction.begin()
    CATransaction.setCompletionBlock(completion)
    let t: CABasicAnimation
    if spring {
        let s = CASpringAnimation(keyPath: "transform")
        s.damping = 14
        s.stiffness = 260
        s.duration = s.settlingDuration
        t = s
    } else {
        t = CABasicAnimation(keyPath: "transform")
        t.duration = duration
        t.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
    }
    t.fromValue = NSValue(caTransform3D: scaleTransform(scale.0, around: c))
    t.toValue = NSValue(caTransform3D: scaleTransform(scale.1, around: c))
    let o = CABasicAnimation(keyPath: "opacity")
    o.fromValue = opacity.0
    o.toValue = opacity.1
    o.duration = min(duration, t.duration)
    for a in [t, o] as [CAAnimation] {
        a.fillMode = .forwards
        a.isRemovedOnCompletion = false
    }
    layer.add(t, forKey: "zoom")
    layer.add(o, forKey: "fade")
    CATransaction.commit()
}

func clearLayerAnimation(_ layer: CALayer?) {
    layer?.removeAnimation(forKey: "zoom")
    layer?.removeAnimation(forKey: "fade")
}
