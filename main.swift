import AppKit
import Carbon
import SwiftUI

final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Screen points per drawing unit.
    var unit = PetView.unit
    /// Bubbles sit on the cat, not on the empty headroom above it.
    var catFrame: NSRect {
        NSRect(x: frame.minX - PetView.canvas.minX*unit, y: frame.minY, width: 268*unit, height: 228*unit)
    }
    /// The saved origin is the corner of the original 268 × 228 drawing, so 0.1 positions still work.
    func saveOrigin() { UserDefaults.standard.set(NSStringFromPoint(catFrame.origin), forKey: "origin") }
    func place(_ origin: NSPoint) { setFrameOrigin(NSPoint(x: origin.x + PetView.canvas.minX*unit, y: origin.y)) }
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let pet = PetView(frame: CGRect(x: 0, y: 0, width: PetView.canvas.width*PetView.unit, height: PetView.canvas.height*PetView.unit))
    let sizes: [(String, Double)] = [("Small", 1), ("Medium", 1.4), ("Large", 2)]
    let sounds = NSMenuItem(title: "Purr and Key Sounds", action: #selector(toggleSounds), keyEquivalent: "")
    var pointerMonitor: Any?
    lazy var panel = PetPanel(contentRect: pet.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let keys = NSMenuItem(title: "Mimic Typing", action: #selector(toggleKeys), keyEquivalent: "")
    let receiver = AgentReceiver()
    let agentStatus = AgentStatus()
    let replyBubble = ReplyBubble()
    var settings: NSWindow?
    var permissionCheck: Timer?
    var tap: CFMachPort?
    var source: CFRunLoopSource?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = pet
        let size = UserDefaults.standard.double(forKey: "size")
        resize(size == 0 ? 1 : size)
        restorePosition()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(self, selector: #selector(restorePosition), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        status.button?.image = NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: "Sneakpaw")
        let menu = NSMenu()
        let cats = NSMenu(title: "Cat")
        for style in CatStyle.allCases {
            let item = cats.addItem(withTitle: style.title, action: #selector(selectCat(_:)), keyEquivalent: "")
            item.representedObject = style.rawValue
            item.target = self
            item.state = style == pet.catStyle ? .on : .off
        }
        pet.showCatPicker = { [weak self] point in
            guard let self else { return }
            cats.popUp(positioning:nil, at:point, in:pet)
        }
        let keyboards = NSMenu(title: "Keyboard")
        for style in KeyboardStyle.allCases {
            let item = keyboards.addItem(withTitle: style.rawValue.capitalized, action: #selector(selectKeyboard(_:)), keyEquivalent: "")
            item.representedObject = style.rawValue
            item.target = self
            item.state = style == pet.keyboardStyle ? .on : .off
        }
        let scales = NSMenu(title: "Size")
        for (title, scale) in sizes {
            let item = scales.addItem(withTitle: title, action: #selector(selectSize(_:)), keyEquivalent: "")
            item.representedObject = scale
            item.target = self
            item.state = scale == panel.unit/PetView.unit ? .on : .off
        }
        for submenu in [cats, keyboards, scales] {
            menu.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "").submenu = submenu
        }
        menu.addItem(.separator())
        keys.target = self
        menu.addItem(keys)
        sounds.target = self
        sounds.state = pet.sound.enabled ? .on : .off
        menu.addItem(sounds)
        let reset = menu.addItem(withTitle: "Move to Bottom Right of Current Display", action: #selector(resetPosition), keyEquivalent: "")
        reset.target = self
        menu.addItem(.separator())
        let preferences = menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        preferences.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        preferences.target = self
        receiver.availability = { [weak self] ready in self?.agentStatus.available = ready }
        receiver.received = { [weak self] event in
            guard let self else { return }
            if event.source == "codex" && event.type == "turn.completed" { agentStatus.confirm() }
            pet.mind.hear()
            replyBubble.show(event.preview.isEmpty ? "Reply ready" : event.preview, source:event.source == "codex" ? "Codex" : event.source, context:event.chat_name, on:panel)
        }
        receiver.start()
        // Clicks and scrolls in other apps move the cat's own mouse. This needs no permission.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .scrollWheel]
        pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let mind = self?.pet.mind else { return }
            switch event.type {
            case .leftMouseDown: mind.click(0, down: true)
            case .leftMouseUp: mind.click(0, down: false)
            case .rightMouseDown: mind.click(1, down: true)
            case .rightMouseUp: mind.click(1, down: false)
            default: mind.scroll(Float(event.scrollingDeltaY))
            }
        }
        if CommandLine.arguments.contains("--agent-settings") { showSettings() }
        menu.addItem(withTitle: "Quit Sneakpaw", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = menu
        if CommandLine.arguments.contains("--enable-mimic-typing") {
            enableKeys(requestAccess: true)
        } else if UserDefaults.standard.bool(forKey: "watchKeys") {
            enableKeys(requestAccess: false)
        }
    }

    @objc func showSettings() {
        if settings == nil {
            let installer = Bundle.main.url(forResource:"install-codex",withExtension:"py")!.path
            func quoted(_ path:String) -> String { "'" + path.replacingOccurrences(of:"'",with:"'\\''") + "'" }
            let instructions = """
            Connect Sneakpaw to my local Codex Stop hook. Run this bundled installer:

            python3 \(quoted(installer)) \(quoted(receiver.pairingURL.path))

            Preserve my notify setting and existing hooks. Show me how to review and trust the new hook. Then verify the first bubble with a real Codex reply.
            """
            let view = AgentSettings(status:agentStatus,instructions:instructions) { [weak self] in
                guard let self else { return }; pet.mind.hear(); replyBubble.show("This is how a Codex reply will appear.",context:"Sneakpaw",on:panel)
            }
            let window = NSWindow(contentViewController:NSHostingController(rootView:view))
            window.title = "Sneakpaw Settings"
            window.styleMask = [.titled,.closable]
            window.isReleasedWhenClosed = false
            window.center(); settings = window
        }
        NSApp.activate(ignoringOtherApps:true)
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc func selectCat(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let style = CatStyle(rawValue: id) else { return }
        pet.catStyle = style
        markSelected(item)
    }

    @objc func selectKeyboard(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let style = KeyboardStyle(rawValue: id) else { return }
        pet.keyboardStyle = style
        markSelected(item)
    }

    @objc func selectSize(_ item: NSMenuItem) {
        guard let scale = item.representedObject as? Double else { return }
        UserDefaults.standard.set(scale, forKey: "size")
        // Grow from the desk up, keeping the cat's feet where they are.
        let old = panel.catFrame
        resize(scale)
        panel.place(NSPoint(x: old.midX - panel.catFrame.width/2, y: old.minY))
        keepVisible()
        pet.savePosition()
        markSelected(item)
    }

    private func resize(_ scale: Double) {
        panel.unit = PetView.unit*scale
        panel.setContentSize(CGSize(width: PetView.canvas.width*panel.unit, height: PetView.canvas.height*panel.unit))
    }

    private func keepVisible() {
        guard let area = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let cat = panel.catFrame
        panel.place(NSPoint(x: max(area.minX, min(cat.minX, area.maxX - cat.width)), y: max(area.minY, min(cat.minY, area.maxY - cat.height))))
    }

    @objc func toggleSounds() {
        pet.sound.enabled.toggle()
        sounds.state = pet.sound.enabled ? .on : .off
    }

    private func markSelected(_ item: NSMenuItem) {
        for option in item.menu?.items ?? [] { option.state = option === item ? .on : .off }
    }

    @objc func resetPosition() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        panel.place(CGPoint(x: screen.visibleFrame.maxX - panel.catFrame.width - 20, y: screen.visibleFrame.minY + 18))
        pet.savePosition()
    }

    @objc func restorePosition() {
        if let saved = UserDefaults.standard.string(forKey: "origin") {
            let origin = NSPointFromString(saved)
            let unit = panel.unit
            let body = CGRect(x: origin.x + 90*unit, y: origin.y + 70*unit, width: 72*unit, height: 90*unit)
            if NSScreen.screens.contains(where: { $0.visibleFrame.contains(body) }) {
                panel.place(origin)
                return
            }
        }
        resetPosition()
    }

    @objc func toggleKeys() {
        if tap != nil || permissionCheck != nil {
            UserDefaults.standard.set(false, forKey: "watchKeys")
            permissionCheck?.invalidate()
            permissionCheck = nil
            if let tap { CFMachPortInvalidate(tap) }
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            tap = nil
            source = nil
            keys.state = .off
            keys.title = "Mimic Typing"
            pet.hearsKeys = false
            pet.clearKeys()
        } else {
            enableKeys(requestAccess: true)
        }
    }

    private func enableKeys(requestAccess: Bool) {
        // System Settings may quit us while applying the grant.
        UserDefaults.standard.set(true, forKey: "watchKeys")
        UserDefaults.standard.synchronize()
        if CGPreflightListenEventAccess() {
            startKeys()
        } else if requestAccess && CGRequestListenEventAccess() {
            startKeys()
        }
        if tap != nil { return }
        keys.title = "Mimic Typing (Waiting for Access)"
        keys.state = .mixed
        permissionCheck = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if CGPreflightListenEventAccess() { self.startKeys() }
            if self.tap != nil {
                timer.invalidate()
                self.permissionCheck = nil
            }
        }
        if requestAccess {
            let alert = NSAlert()
            alert.messageText = "Allow This Copy of Sneakpaw"
            alert.informativeText = "In Input Monitoring, use + to add this running copy. If an older Sneakpaw entry is already enabled, remove it first. Reopen Sneakpaw if macOS requests it."
            alert.addButton(withTitle: "Show App and Open Settings")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    func startKeys() {
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let app = Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout, let tap = app.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            } else if type == .keyDown, !IsSecureEventInputEnabled(), let key = NSEvent(cgEvent: event) {
                app.pet.strike(key)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            keys.toolTip = "Check Input Monitoring in System Settings, then reopen Sneakpaw."
            return
        }
        tap = port
        pet.hearsKeys = true
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        keys.title = "Mimic Typing"
        keys.toolTip = nil
        keys.state = .on
    }
}

let app = NSApplication.shared
let controller = Controller()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
