import AppKit

let appVersion = "0.1.2"

// `foxbrush --doctor` reports what works on this Mac, without changing anything.
if CommandLine.arguments.contains("--doctor") {
    func show(_ v: Float?) -> String { v.map { "\(Int(($0 * 100).rounded()))%" } ?? "not available" }
    print("Foxbrush \(appVersion)")
    print("Trackpads:           \(Trackpad.start())")
    print("Volume:              \(show(Volume.level))")
    print("Screen brightness:   \(show(Screen.level))")
    print("Keyboard brightness: \(show(Keyboard.level))")
    print("Accessibility:       \(AXIsProcessTrusted() ? "allowed" : "not allowed for this process")")
    exit(0)
}

// MARK: - On-screen level indicator

final class HUD {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 240, height: 44),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let icon = NSImageView(frame: NSRect(x: 14, y: 12, width: 20, height: 20))
    private let label = NSTextField(labelWithString: "")
    private let track = CALayer(), fill = CALayer()
    private var hide: DispatchWorkItem?

    init() {
        let view = NSVisualEffectView(frame: panel.contentLayoutRect)
        view.material = .hudWindow
        view.state = .active
        view.appearance = NSAppearance(named: .vibrantDark)
        view.wantsLayer = true
        view.layer?.cornerRadius = 22
        view.layer?.masksToBounds = true
        track.frame = CGRect(x: 44, y: 19, width: 138, height: 6)
        track.cornerRadius = 3
        track.backgroundColor = NSColor.white.withAlphaComponent(0.15).cgColor
        fill.cornerRadius = 3
        fill.backgroundColor = NSColor.systemGreen.cgColor
        track.addSublayer(fill)
        view.layer?.addSublayer(track)
        label.frame = NSRect(x: 188, y: 13, width: 42, height: 17)
        label.alignment = .right
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        icon.contentTintColor = .white
        view.addSubview(icon)
        view.addSubview(label)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func show(_ symbol: String, level: Float?, text: String? = nil) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        label.stringValue = text ?? "\(Int(((level ?? 0) * 100).rounded()))%"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.isHidden = level == nil
        fill.frame = CGRect(x: 0, y: 0, width: CGFloat(level ?? 0) * track.bounds.width, height: 6)
        CATransaction.commit()
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.frame.midX - 120, y: screen.visibleFrame.minY + 40))
        }
        panel.orderFrontRegardless()
        hide?.cancel()
        let work = DispatchWorkItem { [panel] in panel.orderOut(nil) }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var gesture = Gesture()
    private let hud = HUD()
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!
    private var tap: CFMachPort?
    private var cursor: CGPoint?    // where the pointer is pinned during a slide
    private var swallowUp = false
    private var trackpads = 0

    private let edgeNames: [(Edge, String)] = [(.right, "Right edge: volume"), (.left, "Left edge: screen brightness"),
                                               (.top, "Top edge: keyboard light"), (.bottom, "Bottom edge: skip and play")]

    func applicationDidFinishLaunching(_ note: Notification) {
        defaults.register(defaults: ["on": true, "width": 0.12, "speed": 1.5])
        load()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let mark = Bundle.main.image(forResource: "menubar")
        mark?.size = NSSize(width: 18, height: 18)
        mark?.isTemplate = true   // macOS recolours it for light and dark menu bars
        statusItem.button?.image = mark
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self

        Trackpad.onFrame = { [weak self] fingers, time in self?.frame(fingers, time) }
        trackpads = Trackpad.start()

        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        watchClicks()
    }

    private func load() {
        gesture.edgeWidth = defaults.double(forKey: "width")
        gesture.sensitivity = defaults.double(forKey: "speed")
        gesture.enabled = Set(edgeNames.filter { !defaults.bool(forKey: "off:\($0.1)") }.map { $0.0 })
    }

    private func frame(_ fingers: [Finger], _ time: Double) {
        guard defaults.bool(forKey: "on") else { return }
        let actions = gesture.update(fingers, time: time)
        if gesture.active == nil { cursor = nil }
        else if cursor == nil { cursor = CGEvent(source: nil)?.location }
        actions.forEach(perform)
    }

    private func perform(_ action: Action) {
        switch action {
        case .slide(.right, let d):
            guard let old = Volume.level else { return }
            let new = clamp(old + Float(d))
            if d > 0 { Volume.muted = false }
            Volume.level = new
            feedback(old, new)
            hud.show(new == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", level: new)
        case .slide(.left, let d):
            guard let old = Screen.level else { return }
            let new = clamp(old + Float(d))
            Screen.level = new
            feedback(old, new)
            hud.show("sun.max.fill", level: new)
        case .slide(.top, let d):
            guard let old = Keyboard.level else { return }
            let new = clamp(old + Float(d))
            Keyboard.level = new
            feedback(old, new)
            hud.show("keyboard", level: new)
        case .slide(.bottom, _): break
        case .skip(let direction):
            Keys.seek(direction)
            tick()
            hud.show(direction > 0 ? "forward.fill" : "backward.fill", level: nil, text: "Skip")
        case .mute:
            if defaults.bool(forKey: "off:mute") { return }
            Volume.muted.toggle()
            tick()
            hud.show(Volume.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                     level: Volume.muted ? 0 : Volume.level)
        }
    }

    private func clamp(_ v: Float) -> Float { min(1, max(0, v)) }
    private func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    /// One haptic tick for every 10% crossed.
    private func feedback(_ old: Float, _ new: Float) { if Int(old * 10) != Int(new * 10) { tick() } }

    /// Keeps the pointer still during a slide and turns a press on the bottom edge into play/pause.
    private func watchClicks() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .scrollWheel, .leftMouseDown, .leftMouseUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, ref in
            let app = Unmanaged<App>.fromOpaque(ref!).takeUnretainedValue()
            return app.filter(type, event) ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())

        guard let tap else {   // no permission yet: try again shortly
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.watchClicks() }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    }

    /// Returns false to swallow the event.
    private func filter(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .mouseMoved, .leftMouseDragged, .scrollWheel:
            if let cursor { CGWarpMouseCursorPosition(cursor); return false }
        case .leftMouseDown where defaults.bool(forKey: "on") && gesture.overPlayZone:
            swallowUp = true
            Keys.playPause()
            hud.show("playpause.fill", level: nil, text: "Play")
            return false
        case .leftMouseUp where swallowUp:
            swallowUp = false
            return false
        default: break
        }
        return true
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false, value: Any? = nil, into target: NSMenu? = nil) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            item.representedObject = value
            (target ?? menu).addItem(item)
        }
        func submenu(_ title: String, _ key: String, _ options: [(String, Double)]) {
            let sub = NSMenu()
            for (name, v) in options {
                add(name, #selector(choose), on: defaults.double(forKey: key) == v, value: [key, v] as [Any], into: sub)
            }
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            item.submenu = sub
        }
        if trackpads == 0 { add("No trackpad found", nil) }
        if !AXIsProcessTrusted() { add("Allow Accessibility access…", #selector(openSettings)) }
        add("Enabled", #selector(toggle), on: defaults.bool(forKey: "on"), value: "on")
        menu.addItem(.separator())
        for (_, name) in edgeNames {
            add(name, #selector(toggle), on: !defaults.bool(forKey: "off:\(name)"), value: "off:\(name)")
        }
        add("Double tap top right: mute", #selector(toggle), on: !defaults.bool(forKey: "off:mute"), value: "off:mute")
        menu.addItem(.separator())
        submenu("Sensitivity", "speed", [("Low", 1), ("Medium", 1.5), ("High", 2), ("Very high", 3)])
        submenu("Edge width", "width", [("Narrow", 0.08), ("Medium", 0.12), ("Wide", 0.18)])
        menu.addItem(.separator())
        add("Quit Foxbrush \(appVersion)", #selector(quit))
    }

    @objc private func toggle(_ item: NSMenuItem) {
        let key = item.representedObject as! String
        defaults.set(!defaults.bool(forKey: key), forKey: key)
        cursor = nil
        load()
    }
    @objc private func choose(_ item: NSMenuItem) {
        let pair = item.representedObject as! [Any]
        defaults.set(pair[1] as! Double, forKey: pair[0] as! String)
        load()
    }
    @objc private func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

let id = "com.cipherleaf.foxbrush"
if NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) { exit(0) }

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
