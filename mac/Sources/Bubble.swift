import AppKit
import QuartzCore

/// 设备悬浮球的样子和动效（风格 C“设备图标”，规格见 docs/bubble-style.md）：半透明圆球里是设备类型图标，
/// 右下角在线小圆点，下面两行：名字（或简称）和走哪条网。用 Core Animation 画，所有状态变化都带动画。
/// - 鼠标移上去微微变大，按下缩一下，东西拖上来弹大并变绿，放下回弹
/// - 传输时外圈进度环平滑走动；发完闪一个对勾，失败摇一摇
/// - 有等你点的请求：红色光圈一圈圈往外扩；有新收到的：红色数字角标弹出来
final class BubbleView: NSView {
    /// 窗口不是当前窗口时，第一下按下也直接生效（不然第一下只用来激活窗口，拖不动、点不动）
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    weak var bubble: DeviceBubble?
    var alias = ""
    /// 自己设的简称；空就从名字自动取
    var short = ""
    /// 设备类型图标（SF Symbols 名字）
    var iconName = "iphone"
    /// 名字下面那行：局域网 / tailnet / 离线，传输时是“等待接收…”“正在发送 62%”“已发送”
    var subtitle = ""
    /// 那行的颜色：nil 是普通灰
    var subtitleColor: NSColor?
    /// 在等对方接收：蓝色波纹一直扩散（像隔空投送）
    var waiting = false
    var online = false
    var alert = false
    var badge = 0
    var progress: Double?

    static let orbSize: CGFloat = 62

    private let orb = CALayer()
    private let fill = CAGradientLayer()
    private let gloss = CAGradientLayer()
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let initials = CATextLayer()
    private let check = CAShapeLayer()
    private let pulse = CAShapeLayer()
    private let pulse2 = CAShapeLayer()
    private var rippleMode = ""
    private let badgeLayer = CALayer()
    private let badgeText = CATextLayer()
    private let namePill = CALayer()
    private let nameText = CATextLayer()
    private let dot = CALayer()
    private let icon = CALayer()
    private let subText = CATextLayer()
    private var iconKey = ""

    private var hovering = false
    private var dragOver = false
    private var pressed = false
    private var flashing = false
    private var shownBadge = ""
    private var pulsing = false
    private var downPoint: NSPoint?
    private var startOrigin = NSPoint.zero
    private var moved = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        registerForDraggedTypes(dropTypes)
        buildLayers()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    private var orbCenter: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    private func buildLayers() {
        guard let root = layer else { return }
        let d = BubbleView.orbSize
        let circle = CGRect(x: 0, y: 0, width: d, height: d)

        // 两圈波纹，错开半拍往外扩
        for p in [pulse, pulse2] {
            p.path = CGPath(ellipseIn: circle, transform: nil)
            p.bounds = circle
            p.position = orbCenter
            p.fillColor = nil
            p.lineWidth = 2
            p.opacity = 0
            root.addSublayer(p)
        }

        orb.bounds = circle
        orb.position = orbCenter
        orb.shadowColor = NSColor.black.cgColor
        orb.shadowOpacity = 0.22
        orb.shadowRadius = 10
        orb.shadowOffset = CGSize(width: 0, height: -3)
        orb.shadowPath = CGPath(ellipseIn: circle, transform: nil)
        root.addSublayer(orb)

        fill.frame = circle
        fill.cornerRadius = d / 2
        fill.masksToBounds = true
        fill.startPoint = CGPoint(x: 0.5, y: 1)
        fill.endPoint = CGPoint(x: 0.5, y: 0)
        fill.borderWidth = 1
        orb.addSublayer(fill)

        // 顶上一层淡淡的高光，看起来有点立体
        gloss.frame = circle.insetBy(dx: 5, dy: 3).offsetBy(dx: 0, dy: d * 0.22)
        gloss.frame.size.height = d * 0.5
        gloss.cornerRadius = gloss.frame.height / 2
        gloss.colors = [NSColor.white.withAlphaComponent(0.12).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        gloss.startPoint = CGPoint(x: 0.5, y: 1)
        gloss.endPoint = CGPoint(x: 0.5, y: 0)
        gloss.isHidden = true
        orb.addSublayer(gloss)

        let ringPath = CGMutablePath()
        ringPath.addArc(center: CGPoint(x: d / 2, y: d / 2), radius: d / 2 + 4, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for l in [track, ring] {
            l.path = ringPath
            l.frame = circle
            l.fillColor = nil
            l.lineWidth = 3
            l.lineCap = .round
            l.opacity = 0
            orb.addSublayer(l)
        }
        track.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor
        ring.strokeColor = NSColor.white.cgColor
        ring.strokeEnd = 0

        initials.frame = CGRect(x: 0, y: d / 2 - 12, width: d, height: 24)
        initials.alignmentMode = .center
        initials.font = BubbleView.rounded(18, .bold)
        initials.fontSize = 18
        initials.foregroundColor = NSColor.white.cgColor
        initials.isHidden = true
        orb.addSublayer(initials)
        icon.contentsGravity = .center
        orb.addSublayer(icon)

        let checkPath = CGMutablePath()
        checkPath.move(to: CGPoint(x: d * 0.3, y: d * 0.5))
        checkPath.addLine(to: CGPoint(x: d * 0.44, y: d * 0.36))
        checkPath.addLine(to: CGPoint(x: d * 0.72, y: d * 0.64))
        check.path = checkPath
        check.frame = circle
        check.fillColor = nil
        check.strokeColor = NSColor.white.cgColor
        check.lineWidth = 4
        check.lineCap = .round
        check.lineJoin = .round
        check.strokeEnd = 0
        orb.addSublayer(check)

        dot.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        dot.position = CGPoint(x: d - 9, y: 9)
        dot.cornerRadius = 6
        dot.borderWidth = 2
        dot.isHidden = true
        orb.addSublayer(dot)

        // 角标就是个小圆点，不写字：有新收到的是蓝点，有请求等你点是红点（还有红色波纹）
        badgeLayer.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
        badgeLayer.position = CGPoint(x: d - 11, y: d - 11)
        badgeLayer.cornerRadius = 4
        badgeLayer.backgroundColor = NSColor.systemBlue.cgColor
        badgeLayer.borderColor = NSColor.white.cgColor
        badgeLayer.borderWidth = 1
        badgeLayer.opacity = 0
        badgeText.isHidden = true
        badgeText.frame = CGRect(x: 0, y: 2.5, width: 16, height: 12)
        badgeText.alignmentMode = .center
        badgeText.font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        badgeText.fontSize = 9
        badgeText.foregroundColor = NSColor.white.cgColor
        badgeLayer.addSublayer(badgeText)
        orb.addSublayer(badgeLayer)

        // 圆外不放字：名字（简称）放在圆里图标下面；状态只靠波纹 / 进度环 / 对勾 / 角标
        nameText.alignmentMode = .center
        nameText.truncationMode = .end
        nameText.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        nameText.fontSize = 10
        nameText.frame = CGRect(x: 7, y: 9, width: d - 14, height: 13)
        orb.insertSublayer(nameText, below: badgeLayer)
        namePill.isHidden = true
        subText.isHidden = true
        updateScale()
    }

    static func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    /// SF Symbols 图标画成位图（给 CALayer 用）
    static func symbol(_ name: String, size: CGFloat, color: NSColor, scale: CGFloat) -> (CGImage, CGSize)? {
        guard let base = (NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "iphone", accessibilityDescription: nil))?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular).applying(.init(paletteColors: [color, color.withAlphaComponent(0.18)]))) else { return nil }
        let s = base.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(s.width * scale)), pixelsHigh: Int(ceil(s.height * scale)),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = s
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        base.draw(in: NSRect(origin: .zero, size: s))
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = rep.cgImage else { return nil }
        return (cg, s)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        update()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    private func updateScale() {
        let s = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for l in [initials, badgeText, nameText, subText] { l.contentsScale = s }
        icon.contentsScale = s
        iconKey = ""
    }

    private var shortName: String {
        let custom = short.trimmingCharacters(in: .whitespaces)
        if !custom.isEmpty { return custom }
        let trimmed = alias.trimmingCharacters(in: .whitespaces)
        if trimmed.unicodeScalars.contains(where: { $0.value > 0x2E80 }) { return String(trimmed.prefix(2)) }
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "'" }).filter { !$0.isEmpty }
        if words.count >= 2 { return words.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased() }
        return String(trimmed.prefix(2)).uppercased()
    }

    // MARK: 状态 → 样子

    func update() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.3)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let top = dark ? NSColor(white: 0.30, alpha: 0.96) : NSColor(white: 0.99, alpha: 0.97)
            let bottom = dark ? NSColor(white: 0.18, alpha: 0.96) : NSColor(white: 0.88, alpha: 0.97)
            let blue = NSColor.systemBlue
            fill.colors = [top.cgColor, bottom.cgColor]
            fill.borderWidth = dragOver ? 3 : 0.5
            fill.borderColor = (dragOver ? blue : (dark ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.10))).cgColor
            orb.shadowOpacity = dark ? 0.35 : 0.18
            ring.strokeColor = blue.cgColor
            track.strokeColor = (dark ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.10)).cgColor
            check.strokeColor = blue.cgColor
            namePill.backgroundColor = NSColor.clear.cgColor
            namePill.borderWidth = 0
            // 深色：白字 + 黑影；浅色：黑字 + 白晕
            let textColor = dark ? NSColor.white : NSColor(white: 0.11, alpha: 1)
            nameText.foregroundColor = (dragOver ? blue : (dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.30, alpha: 1))).cgColor
            subText.foregroundColor = (subtitleColor ?? textColor.withAlphaComponent(0.62)).cgColor
            for t in [subText] {
                t.shadowColor = (dark ? NSColor.black : NSColor.white).cgColor
                t.shadowOpacity = dark ? 0.75 : 0.95
                t.shadowRadius = dark ? 2.5 : 2
            }
            // 图标：颜色变了才重画
            let iconColor = dragOver ? blue : (dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.30, alpha: 1))
            let key = "\(iconName)|\(dragOver)|\(dark)"
            if key != iconKey, let img = BubbleView.symbol(iconName, size: 22, color: iconColor, scale: window?.backingScaleFactor ?? 2) {
                iconKey = key
                icon.contents = img.0
                let d = BubbleView.orbSize
                icon.bounds = CGRect(origin: .zero, size: img.1)
                icon.position = CGPoint(x: d / 2, y: d / 2 + 6)
            }
        }
        orb.opacity = online || dragOver ? 1 : 0.5
        let shown = short.trimmingCharacters(in: .whitespaces).isEmpty ? alias : short
        nameText.string = shown
        subText.string = subtitle


        if let p = progress {
            track.opacity = 1
            ring.opacity = 1
            ring.strokeEnd = CGFloat(max(0.03, min(1, p)))
        } else {
            track.opacity = 0
            ring.opacity = 0
        }
        CATransaction.commit()

        updateBadge()
        updatePulse()
    }

    private func updateBadge() {
        // 只区分三种：没有 / 蓝点 / 红点
        let text = alert ? "red" : (badge > 0 ? "blue" : "")
        guard text != shownBadge else { return }
        let wasHidden = shownBadge.isEmpty
        shownBadge = text
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badgeLayer.backgroundColor = (alert ? NSColor.systemRed : NSColor.systemBlue).cgColor
        CATransaction.commit()
        if text.isEmpty {
            badgeLayer.opacity = 0
        } else {
            badgeLayer.opacity = 1
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = wasHidden ? 0.2 : 0.7
            pop.toValue = 1
            pop.damping = 9
            pop.stiffness = 260
            pop.duration = pop.settlingDuration
            badgeLayer.add(pop, forKey: "pop")
        }
    }

    private func updatePulse() {
        let mode = alert ? "red" : (dragOver || waiting ? "blue" : "")
        guard mode != rippleMode else { return }
        rippleMode = mode
        for (n, p) in [pulse, pulse2].enumerated() {
            p.removeAnimation(forKey: "pulse")
            guard !mode.isEmpty else { continue }
            p.strokeColor = (mode == "red" ? NSColor.systemRed : NSColor.systemBlue).cgColor
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1
            grow.toValue = 1.5
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.7
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [grow, fade]
            group.duration = 1.6
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.repeatCount = .infinity
            group.beginTime = CACurrentMediaTime() + Double(n) * 0.8
            group.fillMode = .backwards
            p.add(group, forKey: "pulse")
        }
    }

    /// 弹簧式缩放到目标大小
    private func spring(to scale: CGFloat, damping: CGFloat = 13, stiffness: CGFloat = 240) {
        let current = (orb.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1
        let a = CASpringAnimation(keyPath: "transform.scale")
        a.fromValue = current
        a.toValue = scale
        a.damping = damping
        a.stiffness = stiffness
        a.duration = a.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        orb.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
        orb.add(a, forKey: "scale")
    }

    private func restingScale() -> CGFloat {
        if dragOver { return 1.12 }
        if pressed { return 0.92 }
        if hovering { return 1.08 }
        return 1
    }

    /// 第一次出现：从小弹出来
    func appear() {
        update()
        orb.transform = CATransform3DMakeScale(0.3, 0.3, 1)
        spring(to: 1, damping: 10, stiffness: 200)
    }

    /// 发完了：数字换成对勾画出来，停一会儿再换回来
    func flashDone() {
        flashing = true
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        icon.opacity = 0; nameText.opacity = 0
        CATransaction.commit()
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.35
        draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        check.strokeEnd = 1
        check.opacity = 1
        CATransaction.commit()
        check.add(draw, forKey: "draw")
        spring(to: 1.12, damping: 8)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.spring(to: self.restingScale())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self else { return }
            self.flashing = false
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            self.check.opacity = 0
            self.icon.opacity = 1; self.nameText.opacity = 1
            CATransaction.commit()
        }
    }

    /// 没发出去：左右摇一摇
    func shake() {
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, -7, 7, -5, 5, -2, 0]
        a.duration = 0.45
        orb.add(a, forKey: "shake")
    }

    // MARK: 鼠标：悬停、按下、拖着走、点开面板

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        spring(to: restingScale())
        bubble?.hoverChanged(true)
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        spring(to: restingScale())
        bubble?.hoverChanged(false)
    }

    override func mouseDown(with event: NSEvent) {
        bubble?.hoverChanged(false)
        downPoint = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        moved = false
        pressed = true
        spring(to: restingScale(), damping: 18, stiffness: 400)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downPoint, let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - down.x, dy = now.y - down.y
        if !moved && hypot(dx, dy) < 3 { return }
        if !moved {
            moved = true
            pressed = false
            spring(to: 1.05)
            bubble?.moveStarted()
        }
        window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        pressed = false
        spring(to: restingScale(), damping: 9)
        if moved { bubble?.moved() } else { bubble?.togglePanel() }
        downPoint = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let bubble else { return }
        let m = NSMenu()
        m.addItem(ClosureMenuItem(title: "发送剪贴板") { sendClipboard(to: bubble.key) })
        m.addItem(ClosureMenuItem(title: "选择文件发送…") { pickAndSend(to: bubble.key) })
        m.addItem(ClosureMenuItem(title: "截图发送…") { screenshotAndSend(to: bubble.key) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: "改名…") { bubble.rename() })
        m.addItem(ClosureMenuItem(title: "隐藏这个球") { Bubbles.shared.hide(bubble.key) })
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    /// 放下：先压一下再弹回来，像把东西“吞”进去
    func swallow() {
        spring(to: 0.85, damping: 20, stiffness: 500)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            self.spring(to: self.restingScale(), damping: 8)
        }
    }

    // MARK: 拖放

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        dragOver = true
        update()
        updatePulse()
        spring(to: restingScale(), damping: 10)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragOver = false
        update()
        spring(to: restingScale())
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dragOver = false
        update()
        swallow()
        readDrop(sender.draggingPasteboard) { [weak self] payload in
            guard let payload else { Toast.show("无法识别"); return }
            self?.bubble?.dropped(payload)
        }
        return true
    }
}
