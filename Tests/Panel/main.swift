import AppKit

let application = NSApplication.shared
if CommandLine.arguments.contains("--fixture") {
    application.setActivationPolicy(.accessory)
    application.run()
    exit(0)
}

func exercise(force: Bool) throws {
    let child = Process()
    child.executableURL = Bundle.main.executableURL!
    child.arguments = ["--fixture"]
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    RunLoop.current.run(until: Date().addingTimeInterval(0.7))
    let instance = NSRunningApplication(processIdentifier: child.processIdentifier)!
    precondition(instance.processIdentifier == child.processIdentifier)
    var option = force
    var cursor = NSPoint(x: 334, y: 244)
    let panel = UsagePanel(pointer: { _ in cursor }, modifiers: { option ? [.option] : [] }) {
        let replacement = [(NSRunningApplication.current, UsageTotal(pid: getpid()))]
        return instance.isTerminated ? replacement : [(instance, UsageTotal(pid: child.processIdentifier))]
    }
    let screen = NSScreen.main!
    func toggle() {
        panel.toggle(at: NSPoint(x: screen.frame.midX, y: screen.frame.maxY), on: screen)
    }
    func click(_ title: String) {
        let views = panel.window.contentView!.subviews
        let buttons = (views + views.flatMap { $0.subviews }).compactMap { $0 as? NSButton }
        let match = buttons.filter { !$0.isHiddenOrHasHiddenAncestor &&
            (title == "×" ? $0.toolTip?.hasPrefix("Завершить") == true : $0.title == title) }
        precondition(match.count == 1, title)
        match[0].performClick(nil)
    }
    toggle()
    let anchor = NSRect(x: screen.frame.midX, y: screen.frame.maxY - 12, width: 10, height: 10)
    panel.handleClick(at: NSPoint(x: panel.window.frame.midX, y: panel.window.frame.midY), type: .leftMouseDown, anchor: anchor)
    precondition(panel.window.isVisible)
    panel.handleClick(at: NSPoint(x: anchor.midX, y: anchor.midY), type: .leftMouseDown, anchor: anchor)
    precondition(panel.window.isVisible)
    toggle()
    precondition(!panel.window.isVisible)
    toggle()
    panel.handleClick(at: NSPoint(x: screen.frame.minX, y: screen.frame.minY), type: .leftMouseDown, anchor: anchor)
    precondition(!panel.window.isVisible)
    toggle()
    let quit = panel.window.contentView!.subviews.compactMap { $0 as? NSButton }.first {
        $0.toolTip?.hasPrefix("Завершить") == true
    }!
    for pressed in [force, !force, force] {
        option = pressed
        RunLoop.current.run(until: Date().addingTimeInterval(0.13))
        precondition(quit.contentTintColor == (pressed ? NSColor.systemRed : NSColor.secondaryLabelColor))
        precondition(quit.toolTip!.contains("принудительно") == pressed)
    }
    panel.update("Память в норме", level: .normal)
    let compact = panel.window.frame
    precondition(compact.height == 310)
    let labels = panel.window.contentView!.subviews.compactMap { $0 as? NSTextField }
    let title = labels.first { $0.stringValue.contains(" / ") }!
    print(title.stringValue)
    precondition(UsagePanel.memoryTitle(free: 660 << 20, total: 24 << 30) == "660 MB / 24 GB")
    precondition(UsagePanel.memoryTitle(free: 2 << 30, total: 24 << 30) == "2,0 GB / 24 GB")
    precondition(UsageTotal(pid: 1, bytes: 660 << 20).formatted == "660 MB")
    precondition(UsageTotal(pid: 1, bytes: 2 << 30).formatted == "2,00 GB")
    precondition(!labels.contains { $0.stringValue == "В норме" })
    for free: UInt64 in [0, 1023 << 20, 12 << 30] {
        title.stringValue = UsagePanel.memoryTitle(free: free, total: 24 << 30)
        precondition(title.intrinsicContentSize.width <= title.frame.width, title.stringValue)
    }
    panel.update("Критическое давление на память", level: .critical)
    precondition(title.textColor == .systemRed)
    precondition(panel.window.frame.height == 332)
    panel.update("Высокое давление на память", level: .warning)
    precondition(title.textColor == .systemYellow)
    precondition(panel.window.frame.height > compact.height && panel.window.frame.maxY == compact.maxY)
    panel.update("Память в норме", level: .normal)
    precondition(title.textColor == .labelColor)
    precondition(panel.window.frame == compact)
    precondition(child.isRunning)
    click("×")
    let deadline = Date().addingTimeInterval(4)
    while child.isRunning && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    let timeout = Date().addingTimeInterval(2)
    while !labels.contains(where: { $0.stringValue == "—" }) && Date() < timeout {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    precondition(labels.contains { $0.stringValue == "—" } && !quit.isEnabled)
    RunLoop.current.run(until: Date().addingTimeInterval(2.3))
    precondition(!labels.contains { $0.stringValue == "—" } && !quit.isEnabled)
    cursor = .zero
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    precondition(quit.isEnabled)
    toggle()
    precondition(!child.isRunning, "Test app still running")
    print("Panel passed, force =", force, "status =", child.terminationStatus)
    precondition(force ? child.terminationReason == .uncaughtSignal : child.terminationStatus == 0)
}

try exercise(force: false)
try exercise(force: true)
