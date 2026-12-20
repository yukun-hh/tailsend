import AppKit

/// 能拖出去的一样东西：文件（图片也是文件）或一段文字。
struct DragThing {
    var url: URL?
    var text: String?

    /// 拖出去时给的内容：文件给文件链接（大部分应用都认），文字给字符串。
    func writer() -> NSPasteboardWriting {
        if let url { return url as NSURL }
        return (text ?? "") as NSString
    }
}

/// 一个方块：图片显示缩略图，文件显示图标和名字，文字显示开头几行。可以点、可以拖出去。
final class ItemTile: NSView, NSDraggingSource {
    /// 窗口不是当前窗口时，第一下按下也直接生效（不然第一下只用来激活窗口，拖不动、点不动）
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    let thing: DragThing
    var selected = false { didSet { needsDisplay = true } }
    var onClick: ((NSEvent) -> Void)?
    var onDoubleClick: (() -> Void)?
    var menuItems: (() -> NSMenu?)?
    /// 开始拖时要拖哪些（选中了多个就一起拖）
    var dragThings: (() -> [DragThing])?
    /// 设了就在鼠标移上去时右上角显示 ×，点了调它
    var onDelete: (() -> Void)? { didSet { updateTracking() } }
    private var closeButton: NSButton?

    private var downEvent: NSEvent?
    private static let cache = NSCache<NSString, NSImage>()

    init(_ thing: DragThing, size: CGFloat = 76) {
        self.thing = thing
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        toolTip = thing.url?.lastPathComponent ?? thing.text
        build(size)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build(_ size: CGFloat) {
        if let url = thing.url {
            let image = NSImageView(frame: bounds)
            image.imageScaling = isImageFile(url) ? .scaleProportionallyUpOrDown : .scaleProportionallyDown
            image.autoresizingMask = [.width, .height]
            if isImageFile(url) {
                image.frame = bounds
                image.imageScaling = .scaleAxesIndependently
                image.image = ItemTile.thumbnail(url, size: size)
            } else {
                image.frame = NSRect(x: size * 0.22, y: size * 0.3, width: size * 0.56, height: size * 0.56)
                image.image = NSWorkspace.shared.icon(forFile: url.path)
                let name = NSTextField(labelWithString: url.lastPathComponent)
                name.font = .systemFont(ofSize: 9)
                name.alignment = .center
                name.lineBreakMode = .byTruncatingMiddle
                name.frame = NSRect(x: 3, y: 3, width: size - 6, height: 14)
                addSubview(name)
            }
            addSubview(image)
        } else {
            let label = NSTextField(wrappingLabelWithString: thing.text ?? "")
            label.font = .systemFont(ofSize: 10)
            label.maximumNumberOfLines = 5
            label.frame = NSRect(x: 5, y: 5, width: size - 10, height: size - 10)
            addSubview(label)
        }
    }

    /// 图片缩略图：按方块填满（裁中间），缓存起来。
    static func thumbnail(_ url: URL, size: CGFloat) -> NSImage? {
        let key = "\(url.path)#\(size)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: size * 3,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        let side = min(cg.width, cg.height)
        let crop = cg.cropping(to: CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)) ?? cg
        let image = NSImage(cgImage: crop, size: NSSize(width: size, height: size))
        cache.setObject(image, forKey: key)
        return image
    }

    private func updateTracking() {
        trackingAreas.forEach(removeTrackingArea)
        guard onDelete != nil else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard onDelete != nil else { return }
        if closeButton == nil {
            let b = ClosureButton(frame: NSRect(x: bounds.width - 24, y: bounds.height - 24, width: 20, height: 20))
            b.isBordered = false
            b.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "删除")?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold).applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.65)])))
            b.imageScaling = .scaleProportionallyUpOrDown
            b.toolTip = "从这里移除（不删原文件）"
            b.handler = { [weak self] in self?.onDelete?() }
            b.target = b
            b.action = #selector(ClosureButton.fire)
            b.autoresizingMask = [.minXMargin, .minYMargin]
            addSubview(b)
            closeButton = b
        }
        closeButton?.isHidden = false
        closeButton?.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            closeButton?.animator().alphaValue = 1
        }
        hovered = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            closeButton?.animator().alphaValue = 0
        }
    }

    private var hovered = false {
        didSet {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.15)
            layer?.borderWidth = selected ? 3 : (hovered ? 1.5 : 0.5)
            layer?.borderColor = (selected || hovered ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            CATransaction.commit()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        (thing.url != nil && isImageFile(thing.url!) ? NSColor.clear : NSColor.quaternaryLabelColor.withAlphaComponent(0.25)).setFill()
        bounds.fill()
    }

    override func layout() {
        super.layout()
        layer?.borderWidth = selected ? 3 : 0.5
        layer?.borderColor = selected ? NSColor.controlAccentColor.cgColor : NSColor.separatorColor.cgColor
    }

    override var needsDisplay: Bool {
        didSet { if needsDisplay { needsLayout = true } }
    }

    override func mouseDown(with event: NSEvent) {
        downEvent = event
        if event.clickCount == 2 { onDoubleClick?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 4 else { return }
        downEvent = nil
        let things = dragThings?() ?? [thing]
        var items: [NSDraggingItem] = []
        for (i, t) in things.enumerated() {
            let item = NSDraggingItem(pasteboardWriter: t.writer())
            let shadow = bounds.offsetBy(dx: CGFloat(i) * 6, dy: -CGFloat(i) * 6)
            item.setDraggingFrame(shadow, contents: snapshot())
            items.append(item)
        }
        beginDraggingSession(with: items, event: down, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if downEvent != nil { onClick?(event) }
        downEvent = nil
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuItems?() }

    private func snapshot() -> NSImage {
        let image = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            image.addRepresentation(rep)
        }
        return image
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

/// 一排排放方块的容器（从左上往右下流式排）。
final class TileGrid: NSView {
    var tiles: [NSView] = [] { didSet { oldValue.forEach { $0.removeFromSuperview() }; tiles.forEach(addSubview); needsLayout = true; invalidateIntrinsicContentSize() } }
    var tileSize: CGFloat = 76
    var gap: CGFloat = 8
    override var isFlipped: Bool { true }

    private func columns(for width: CGFloat) -> Int { max(1, Int((width + gap) / (tileSize + gap))) }

    override var intrinsicContentSize: NSSize {
        let cols = columns(for: bounds.width > 0 ? bounds.width : 260)
        let rows = (tiles.count + cols - 1) / cols
        return NSSize(width: NSView.noIntrinsicMetric, height: CGFloat(rows) * (tileSize + gap))
    }

    override func layout() {
        super.layout()
        let cols = columns(for: bounds.width)
        for (i, t) in tiles.enumerated() {
            t.translatesAutoresizingMaskIntoConstraints = true
            t.frame = NSRect(x: CGFloat(i % cols) * (tileSize + gap), y: CGFloat(i / cols) * (tileSize + gap), width: tileSize, height: tileSize)
        }
        invalidateIntrinsicContentSize()
    }
}

/// 普通按钮的小工具。
func makeButton(_ title: String, _ action: @escaping () -> Void) -> NSButton {
    let b = ClosureButton(title: title, target: nil, action: nil)
    b.bezelStyle = .rounded
    b.controlSize = .small
    b.handler = action
    b.target = b
    b.action = #selector(ClosureButton.fire)
    return b
}

final class ClosureButton: NSButton {
    /// 窗口不是当前窗口时，第一下按下也直接生效（不然第一下只用来激活窗口，拖不动、点不动）
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var handler: (() -> Void)?
    @objc func fire() { handler?() }
}

func label(_ text: String, size: CGFloat = 12, bold: Bool = false, color: NSColor = .labelColor) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: text)
    l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    l.textColor = color
    l.isSelectable = false
    return l
}

/// 半透明的圆角底板（悬浮窗的背景）。
func backdrop() -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.material = .hudWindow
    v.blendingMode = .behindWindow
    v.state = .active
    v.wantsLayer = true
    v.layer?.cornerRadius = 14
    v.layer?.masksToBounds = true
    return v
}

final class ClosureMenuItem: NSMenuItem {
    private var handler: (() -> Void)?
    init(title: String, checked: Bool = false, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler?() }
}

/// 面板上的胶囊按钮：图标 + 短字，淡底色，鼠标移上去加深。primary 是强调色实心的。
final class PillButton: NSButton {
    /// 窗口不是当前窗口时，第一下按下也直接生效（不然第一下只用来激活窗口，拖不动、点不动）
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var handler: (() -> Void)?
    private let primary: Bool
    private var hover = false { didSet { restyle() } }

    init(_ title: String, symbol: String? = nil, primary: Bool = false, _ handler: @escaping () -> Void) {
        self.primary = primary
        super.init(frame: .zero)
        self.handler = handler
        self.title = title
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        font = .systemFont(ofSize: 11.5, weight: .medium)
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            image = img.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            imagePosition = .imageLeading
            imageHugsTitle = true
        }
        target = self
        action = #selector(fire)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + 18, height: 26)
    }

    @objc private func fire() { handler?() }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); restyle() }

    private func restyle() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let bg: NSColor
            if primary {
                bg = hover ? (NSColor.systemBlue.blended(withFraction: 0.15, of: .white) ?? .systemBlue) : .systemBlue
                contentTintColor = .white
            } else {
                bg = NSColor.labelColor.withAlphaComponent(hover ? 0.16 : 0.08)
                contentTintColor = .labelColor
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.allowsImplicitAnimation = true
                layer?.backgroundColor = bg.cgColor
            }
            attributedTitle = NSAttributedString(string: title, attributes: [
                .font: font ?? .systemFont(ofSize: 11.5), .foregroundColor: primary ? NSColor.white : NSColor.labelColor,
            ])
        }
    }
}
