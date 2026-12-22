import AppKit
import Carbon
import QuartzCore

/// Hosts the cat: turns AppKit events into senses and puts each frame on screen.
final class PetView: NSView {
    static let canvas = CGRect(x: CGFloat(CatRenderer.canvas.x), y: CGFloat(CatRenderer.canvas.y),
                               width: CGFloat(CatRenderer.canvas.z), height: CGFloat(CatRenderer.canvas.w))
    /// Screen points per drawing unit at the smallest size.
    static let unit: CGFloat = 0.75

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var catStyle = CatStyle(rawValue: UserDefaults.standard.string(forKey: "catStyle") ?? "") ?? .ragdoll {
        didSet {
            UserDefaults.standard.set(catStyle.rawValue, forKey: "catStyle")
            mind.rig = CatRig.all[catStyle]!
        }
    }
    var keyboardStyle = KeyboardStyle(rawValue: UserDefaults.standard.string(forKey: "keyboardStyle") ?? "") ?? .buttermilk {
        didSet {
            UserDefaults.standard.set(keyboardStyle.rawValue, forKey: "keyboardStyle")
            sound.finish = keyboardStyle
        }
    }
    var showCatPicker: ((CGPoint) -> Void)?
    let sound = CatSound()
    /// True while the event tap reports real keys.
    var hearsKeys = false
    private var keyCount = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
    private(set) lazy var mind = CatMind(rig: CatRig.all[catStyle]!)
    private let renderer = CatRenderer()
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var pendingPicker: DispatchWorkItem?
    private var dragAnchor: CGPoint?
    private var dragStart = CGPoint.zero
    private var dragging = false
    private var dragged = Point.zero
    private var previousDrag = CGPoint.zero
    private var previous = CACurrentMediaTime()
    private var lastActivity = CACurrentMediaTime()
    private var lastCursor = CGPoint.zero
    private var pace: Float = 0
    /// Frames the GPU still owes us. Waiting for one would hold up the keyboard tap on this thread.
    private let inFlight = DispatchSemaphore(value: 2)
    private let catHitArea = NSBezierPath(ovalIn: CGRect(x: 84, y: 29, width: 84, height: 157))
    private let deckRect: CGRect = {
        let origin = CatMind.deckPoint(Point(50, 166)), size = Point(197, 52)*CatMind.deckScale
        return CGRect(x: CGFloat(origin.x), y: CGFloat(origin.y), width: CGFloat(size.x), height: CGFloat(size.y))
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        sound.finish = keyboardStyle
        mind.tapped = { [sound] code, force in sound.tap(code, force) }
    }
    required init?(coder: NSCoder) { nil }

    override func makeBackingLayer() -> CALayer {
        metal.device = renderer?.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.framebufferOnly = true
        metal.maximumDrawableCount = 3
        metal.allowsNextDrawableTimeout = true
        return metal
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        // Work in the cat's own coordinates whatever its size on screen.
        bounds = Self.canvas
        resizeDrawable()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resizeDrawable() }
    private func resizeDrawable() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: (frame.width*scale).rounded(), height: (frame.height*scale).rounded())
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pendingPicker?.cancel()
        pendingPicker = nil
        link?.invalidate()
        if window != nil {
            resizeDrawable()
            link = displayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
    }

    func savePosition() { (window as? PetPanel)?.saveOrigin() }

    // MARK: Pointer

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let p = window.convertPoint(toScreen: event.locationInWindow)
        pendingPicker?.cancel()
        pendingPicker = nil
        dragStart = p
        previousDrag = p
        dragAnchor = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        wake()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let a = dragAnchor, let window else { return }
        let p = window.convertPoint(toScreen: event.locationInWindow)
        guard dragging || hypot(p.x - dragStart.x, p.y - dragStart.y) >= 3 else { return }
        dragging = true
        wake()
        dragged += Point(Float(p.x - previousDrag.x), Float(previousDrag.y - p.y))
        previousDrag = p
        window.setFrameOrigin(CGPoint(x: p.x - a.x, y: p.y - a.y))
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            mouseDragged(with: event)
            savePosition()
        } else if dragAnchor != nil, let window {
            let point = convert(event.locationInWindow, from: nil)
            let end = window.convertPoint(toScreen: event.locationInWindow)
            if catHitArea.contains(point), hypot(end.x - dragStart.x, end.y - dragStart.y) < 3 {
                if event.clickCount == 1 {
                    let work = DispatchWorkItem { [weak self] in
                        self?.pendingPicker = nil
                        self?.showCatPicker?(point)
                    }
                    pendingPicker = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
                } else if event.clickCount == 2 {
                    mind.bang()
                    sound.thud()
                }
            }
        }
        dragging = false
        dragAnchor = nil
    }

    // MARK: Keyboard

    func clearKeys() { mind.clearKeys() }

    func strike(_ key: NSEvent) {
        let cap = KeyCap.board.first { $0.code == key.keyCode }
        let special: [UInt16: String] = [36: "↵", 48: "⇥", 49: "␣", 51: "⌫", 53: "esc", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        let label = special[key.keyCode] ?? key.charactersIgnoringModifiers?.first.map(String.init) ?? "•"
        let at = cap?.center ?? CGPoint(x: 230, y: 188)
        mind.strike(code: key.keyCode, label: key.isARepeat ? nil : label, at: Point(Float(at.x), Float(at.y)), cursor: localCursor())
        wake()
    }

    // MARK: Frames

    private func wake() { lastActivity = CACurrentMediaTime(); setPace(0) }

    private func setPace(_ rate: Float) {
        guard rate != pace else { return }
        pace = rate
        link?.preferredFrameRateRange = rate == 0 ? .default : CAFrameRateRange(minimum: rate*0.6, maximum: rate, preferred: rate)
    }

    private func localCursor() -> Point {
        guard let window else { return .zero }
        let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        return Point(Float(p.x), Float(p.y))
    }

    @objc func step() {
        guard let window else { return }
        let now = CACurrentMediaTime(), cursor = NSEvent.mouseLocation, local = localCursor()
        let point = CGPoint(x: CGFloat(local.x), y: CGFloat(local.y))
        let over = catHitArea.contains(point)
        window.ignoresMouseEvents = dragAnchor == nil && !(over || deckRect.contains(point))
        if cursor != lastCursor { lastCursor = cursor; wake() }
        // Nobody can see a covered window. Save the battery and let time stand still.
        guard window.occlusionState.contains(.visible) else { previous = now; setPace(10); return }

        // Without Input Monitoring macOS still counts key presses. The count says when, never which.
        let count = CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
        if count != keyCount && !hearsKeys && !IsSecureEventInputEnabled()
            && UserDefaults.standard.object(forKey: "watchKeys") as? Bool != false {
            mind.strikeUnknown(cursor: local)
            wake()
        }
        keyCount = count

        let anything = CGEventType(rawValue: ~0)!
        var senses = CatMind.Senses()
        senses.cursor = local
        senses.overCat = over
        senses.pressed = dragAnchor != nil
        senses.dragging = dragging
        senses.idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anything)
        senses.dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        mind.step(now - previous, senses, drag: dragged)
        dragged = .zero
        previous = now
        sound.purr(mind.purr, breath: mind.pose.breath)

        // Breathing needs few frames. Everything quick gets the display's full rate.
        let lively = now - lastActivity < 1.2 || mind.seated.energy > 0.03 || mind.pose.lift > 0 || mind.mood == .content || !mind.strokes.isEmpty
        setPace(lively ? 0 : ProcessInfo.processInfo.isLowPowerModeEnabled ? 15 : mind.mood == .asleep ? 20 : 30)

        guard let renderer, inFlight.wait(timeout: .now()) == .success else { return }
        guard let drawable = metal.nextDrawable(),
              let buffer = renderer.encode(mind, Props(catStyle: catStyle, keyboardStyle: keyboardStyle), into: drawable.texture) else {
            inFlight.signal()
            return
        }
        buffer.addCompletedHandler { [inFlight] _ in inFlight.signal() }
        buffer.present(drawable)
        buffer.commit()
    }
}
