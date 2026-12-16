import AppKit

final class UsagePanel {
    let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 364, height: 310),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let title = NSTextField(labelWithString: "")
    private let hint = NSTextField(wrappingLabelWithString: "")
    private var timer: Timer?
    private var modifierTimer: Timer?
    private var removalTimer: Timer?
    private var protectedRow: Int?
    private let pointer: (NSWindow) -> NSPoint
    private var clickMonitors = [Any]()
    private var forceShown: Bool?
    private var targets = [NSRunningApplication]()
    private var buttons = [NSButton]()
    private var sizes = [NSTextField]()

    private var quitButtons = [NSButton]()
    private var level: PressureLevel?
    private let modifiers: () -> NSEvent.ModifierFlags
    private let rankingProvider: () -> [(NSRunningApplication, UsageTotal)]

    init(pointer: @escaping (NSWindow) -> NSPoint = { $0.mouseLocationOutsideOfEventStream },
         modifiers: @escaping () -> NSEvent.ModifierFlags = {
        NSEvent.modifierFlags
    }, rankingProvider: @escaping () -> [(NSRunningApplication, UsageTotal)] = UsagePanel.ranking) {
        self.pointer = pointer
        self.modifiers = modifiers
        self.rankingProvider = rankingProvider
        window.level = .popUpMenu
        window.collectionBehavior = [.transient, .moveToActiveSpace, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        let view = NSVisualEffectView(frame: window.contentView!.bounds)
        view.material = .popover
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 14
        view.layer?.masksToBounds = true
        window.contentView = view
        title.frame = NSRect(x: 16, y: 268, width: 332, height: 25)
        title.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        view.addSubview(title)
        hint.frame = NSRect(x: 16, y: 267, width: 332, height: 20)
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 13)
        view.addSubview(hint)
        for i in 0..<7 {
            let y = 228 - i * 36
            let button = NSButton(title: "", target: self, action: #selector(selectApp))
            button.frame = NSRect(x: 16, y: y, width: 199, height: 32)
            button.tag = i
            button.isBordered = false
            button.alignment = .left
            button.imagePosition = .imageLeading
            button.lineBreakMode = .byTruncatingTail
            button.font = .systemFont(ofSize: 14)
            view.addSubview(button)
            buttons.append(button)
            let size = NSTextField(labelWithString: "")
            size.frame = NSRect(x: 215, y: y + 6, width: 100, height: 20)
            size.alignment = .right
            size.font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
            view.addSubview(size)
            sizes.append(size)
            let quit = NSButton(image: NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: "Завершить")!,
                                target: self, action: #selector(quitApp))
            quit.frame = NSRect(x: 318, y: y, width: 32, height: 32)
            quit.isBordered = false
            quit.contentTintColor = .secondaryLabelColor
            quit.tag = i
            view.addSubview(quit)
            quitButtons.append(quit)
        }
        hint.isHidden = true
    }

    func update(_ text: String, level: PressureLevel?) {
        title.toolTip = text
        title.setAccessibilityLabel("Свободно памяти. " + text)
        switch level {
        case .warning: title.textColor = .systemYellow
        case .critical: title.textColor = .systemRed
        default: title.textColor = .labelColor
        }
        self.level = level
        updateHeader()
    }

    static func memoryTitle(free: UInt64, total: UInt64) -> String {
        let gib = Double(1 << 30)
        let amount = free < 1 << 30
            ? "\(free >> 20) MB"
            : String(format: "%.1f GB", locale: Locale(identifier: "ru_RU"), Double(free) / gib)
        return "\(amount) / \(total >> 30) GB"
    }

    private func updateHeader() {
        let sample = RecoveryEstimate.current()
        if let free = sample?.freeBytes {
            title.stringValue = Self.memoryTitle(free: free, total: ProcessInfo.processInfo.physicalMemory)
        } else {
            title.stringValue = "Память"
        }
        guard level == .warning || level == .critical else {
            showHint("")
            return
        }
        guard let gap = sample?.gapBytes else {
            showHint("Оценка недоступна")
            return
        }
        let amount = gap >= 1 << 30
            ? String(format: "%.1f GB", locale: Locale(identifier: "ru_RU"), Double(gap) / 1073741824)
            : "\((gap + 1048575) / 1048576) MB"
        showHint(gap == 0 ? "Расчётный порог достигнут" : "До нормы нужно освободить ≈ \(amount)")
    }

    private func showHint(_ text: String) {
        hint.stringValue = text
        hint.isHidden = text.isEmpty
        let height: CGFloat = text.isEmpty ? 310 : 332
        guard window.frame.height != height else { return }
        let frame = window.frame
        window.setFrame(NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height),
                        display: true)
        title.frame.origin.y = height - 42
    }

    func toggle(at point: NSPoint, on screen: NSScreen, anchor: NSRect = .zero) {
        if window.isVisible { hide(); return }
        let bounds = screen.visibleFrame
        let x = max(bounds.minX, min(point.x - 182, bounds.maxX - 364))
        window.setFrameTopLeftPoint(NSPoint(x: x, y: min(point.y, bounds.maxY) - 5))
        refresh()
        window.orderFrontRegardless()
        observeClicks(anchor: anchor)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appExited(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil
        )
        // The panel does not take focus. Read only modifier state while visible.
        let poll = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.updateQuitStyle()
            if let i = self.protectedRow, self.hoveredQuitRow != i {
                self.protectedRow = nil
                self.quitButtons[i].isEnabled = self.sizes[i].stringValue != "—"
            }
        }
        modifierTimer = poll
        RunLoop.main.add(poll, forMode: .common)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    private func observeClicks(anchor: NSRect) {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handleClick(at: event.locationInWindow, type: event.type, anchor: anchor)
        }) {
            clickMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
            self?.handleClick(at: point, type: event.type, anchor: anchor)
            return event
        }) {
            clickMonitors.append(local)
        }
    }

    func handleClick(at point: NSPoint, type: NSEvent.EventType, anchor: NSRect) {
        // The status button toggles on mouse-up, so leave that click to it.
        if window.frame.contains(point) || (type == .leftMouseDown && anchor.contains(point)) { return }
        hide()
    }

    private func updateQuitStyle(reset: Bool = false) {
        let force = modifiers().contains(.option)
        guard reset || forceShown != force else { return }
        forceShown = force
        let action = force ? "Завершить принудительно" : "Завершить"
        let image = NSImage(systemSymbolName: force ? "xmark.circle.fill" : "xmark.circle",
                            accessibilityDescription: action)
        for (i, app) in targets.enumerated() {
            let button = quitButtons[i]
            button.image = image
            button.contentTintColor = force ? .systemRed : .secondaryLabelColor
            let label = "\(action) «\(app.localizedName ?? "PID \(app.processIdentifier)")»"
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
    }

    @objc private func appExited(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              targets.contains(app) else { return }
        refresh()
    }

    func hide() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        removalTimer?.invalidate()
        removalTimer = nil
        protectedRow = nil
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
        modifierTimer?.invalidate()
        modifierTimer = nil
        timer?.invalidate()
        timer = nil
        window.orderOut(nil)
    }

    @objc private func selectApp(_ sender: NSButton) {
        guard targets.indices.contains(sender.tag) else { return }
        let app = targets[sender.tag]
        hide()
        app.activate(options: [])
    }

    @objc private func quitApp(_ sender: NSButton) {
        guard targets.indices.contains(sender.tag) else { return }
        let app = targets[sender.tag]
        let force = modifiers().contains(.option)
        let sent = app.isTerminated || (force ? app.forceTerminate() : app.terminate())
        refresh()
        let name = app.localizedName ?? "PID \(app.processIdentifier)"
        if !sent {
            showHint("Не удалось завершить «\(name)»")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if self?.window.isVisible == true { self?.refresh() }
        }
    }

    static func ranking() -> [(NSRunningApplication, UsageTotal)] {
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleIdentifier != "com.apple.finder"
        }
        let byID = Dictionary(uniqueKeysWithValues: apps.map { ($0.processIdentifier, $0) })
        return Usage.ranked(Usage.sample(), apps: Set(byID.keys)).compactMap { total in
            byID[total.pid].map { ($0, total) }
        }
    }

    private var hoveredQuitRow: Int? {
        guard window.isVisible else { return nil }
        let point = pointer(window)
        return quitButtons.firstIndex { !$0.isHidden && $0.bounds.contains($0.convert(point, from: nil)) }
    }

    private func refresh(compact: Bool = false) {
        updateHeader()
        let rows = rankingProvider()
        let hovered = hoveredQuitRow
        if hovered != nil && !compact {
            var missing = false
            for (i, app) in targets.enumerated() {
                if let row = rows.first(where: { $0.0 == app }) {
                    sizes[i].stringValue = row.1.formatted
                    quitButtons[i].isEnabled = protectedRow != i
                } else {
                    missing = true
                    sizes[i].stringValue = "—"
                    quitButtons[i].isEnabled = false
                }
            }
            if missing && removalTimer == nil {
                removalTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
                    self?.refresh(compact: true)
                }
            } else if !missing {
                removalTimer?.invalidate()
                removalTimer = nil
            }
            return
        }
        removalTimer?.invalidate()
        removalTimer = nil
        // When a row slides under the pointer, require leaving its cross before quitting it.
        if let i = hovered, targets.indices.contains(i), rows.indices.contains(i), targets[i] != rows[i].0 {
            protectedRow = i
        } else if hovered == nil {
            protectedRow = nil
        }
        targets = rows.prefix(buttons.count).map { $0.0 }
        for i in buttons.indices {
            let button = buttons[i]
            button.isHidden = i >= targets.count
            quitButtons[i].isEnabled = protectedRow != i
            quitButtons[i].isHidden = button.isHidden
            sizes[i].isHidden = button.isHidden
            guard !button.isHidden else { continue }
            let (app, total) = rows[i]
            let icon = app.icon?.copy() as? NSImage
            icon?.size = NSSize(width: 24, height: 24)
            button.image = icon
            button.title = "  " + (app.localizedName ?? "PID \(total.pid)")
            button.toolTip = "Перейти в приложение · Процессов: \(total.count)"
            sizes[i].stringValue = total.formatted
        }
        updateQuitStyle(reset: true)
        if rows.isEmpty && hint.isHidden { showHint("Нет данных о приложениях") }
    }
}
