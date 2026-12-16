import AppKit
import OSLog
import ServiceManagement

final class MemoryPressureApp: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: 24)
    private let pressureEvents = DispatchSource.makeMemoryPressureSource(eventMask: .all, queue: .main)
    private let snapshotQueue = DispatchQueue(label: "me.samat.memory-pressure.snapshot", qos: .utility)
    private let loginService = SMAppService.mainApp
    private let logger = Logger(subsystem: "me.samat.memory-pressure", category: "monitor")
    private let panel = UsagePanel()
    private var state = PressureState()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        render()

        pressureEvents.setRegistrationHandler { [weak self] in
            if let level = PressureLevel.current() {
                self?.update(level)
            }
        }
        pressureEvents.setEventHandler { [weak self] in
            guard let self,
                  let level = PressureLevel(flags: pressureEvents.data, current: PressureLevel.current) else {
                return
            }
            update(level)
        }
        pressureEvents.activate()

        if CommandLine.arguments.contains("--enable-login"),
           loginService.status == .notRegistered || loginService.status == .notFound {
            changeLoginItem { try loginService.register() }
        }
    }

    private func update(_ level: PressureLevel) {
        let changed = state.level != level
        if state.update(level) {
            let date = Date()
            snapshotQueue.async { [logger] in
                do {
                    try PressureSnapshot.capture(level, at: date, in: PressureSnapshot.directory)
                } catch {
                    logger.error("Could not save pressure snapshot: \(error.localizedDescription)")
                }
            }
        }
        if changed {
            render()
        }
    }

    private var statusText: String {
        switch state.level {
        case .normal: return "Память в норме"
        case .warning: return "Высокое давление на память"
        case .critical: return "Критическое давление на память"
        case nil: return "Давление на память неизвестно"
        }
    }

    private func render() {
        let color: NSColor?
        switch state.level {
        case .warning: color = NSColor(srgbRed: 1, green: 0.77, blue: 0.08, alpha: 1)
        case .critical: color = NSColor(srgbRed: 0.96, green: 0.26, blue: 0.26, alpha: 1)
        default: color = nil
        }

        panel.update(statusText, level: state.level)
        let label = statusText
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            let dot = NSBezierPath(ovalIn: NSRect(x: 3, y: 3, width: 10, height: 10))
            dot.lineWidth = 1.25
            if let color {
                color.setFill()
                dot.fill()
                NSColor.black.withAlphaComponent(0.28).setStroke()
            } else {
                NSColor.black.withAlphaComponent(0.55).setStroke()
            }
            dot.stroke()
            return true
        }
        image.isTemplate = color == nil
        image.accessibilityDescription = label
        statusItem.button?.image = image
        statusItem.button?.toolTip = label
        statusItem.button?.setAccessibilityLabel(label)
    }

    @objc private func statusItemClicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp else {
            guard let button = statusItem.button, let window = button.window,
                  let screen = window.screen else { return }
            let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
            panel.toggle(at: NSPoint(x: frame.midX, y: frame.minY), on: screen, anchor: frame)
            return
        }
        panel.hide()
        statusItem.menu = makeMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: statusText, action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        let action = visibleMonitor == nil ? "Открыть" : "Скрыть"
        menu.addItem(menuItem("\(action) «Мониторинг системы»", #selector(toggleActivityMonitor)))
        let hasSnapshot = FileManager.default.fileExists(atPath: PressureSnapshot.latest.path)
        menu.addItem(menuItem("Последний снимок…", hasSnapshot ? #selector(openSnapshot) : nil))
        let needsApproval = loginService.status == .requiresApproval
        let login = menuItem(needsApproval ? "Настроить запуск при входе…" : "Запускать при входе",
                             #selector(toggleLoginItem))
        login.state = loginService.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(menuItem("Выйти", #selector(quit)))
        return menu
    }

    private func menuItem(_ title: String, _ action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private var visibleMonitor: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ActivityMonitor")
            .first { !$0.isHidden }
    }

    @objc private func toggleActivityMonitor() {
        if let monitor = visibleMonitor {
            monitor.hide()
            return
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSnapshot() {
        NSWorkspace.shared.open(PressureSnapshot.latest)
    }

    @objc private func toggleLoginItem() {
        switch loginService.status {
        case .enabled: changeLoginItem { try loginService.unregister() }
        case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
        default: changeLoginItem { try loginService.register() }
        }
    }

    private func changeLoginItem(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            logger.error("Could not change login item: \(error.localizedDescription)")
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = MemoryPressureApp()
app.delegate = delegate
app.run()
