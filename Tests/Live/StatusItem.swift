import AppKit

// Run in a temporary app bundle so the new item has a real owner. The test
// uses window IDs and geometry only. It never drags items or edits preferences.
struct StatusWindow {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let visible: Bool

    static func scan() -> [StatusWindow] {
        let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String:Any]] ?? []
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.statusWindow)),
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation:bounds), !frame.isEmpty else { return nil }
            return StatusWindow(id:id, pid:pid, frame:frame,
                                visible:window[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
// Provide a menu that is safe to hide, open and restore in an interactive run.
let neighbor = CommandLine.arguments.contains("--neighbor")
if neighbor || CommandLine.arguments.contains("--fixture") {
    let label = ProcessInfo.processInfo.processName
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: neighbor ? "diamond" : "checkmark.circle", accessibilityDescription: label)
    item.button?.toolTip = label
    let menu = NSMenu()
    menu.addItem(withTitle: neighbor ? "BarZen neighbor menu" : "BarZen test menu", action: nil, keyEquivalent: "")
    menu.addItem(withTitle: "Quit Probe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = app
    item.menu = menu
    DispatchQueue.main.asyncAfter(deadline: .now() + 600) { app.terminate(nil) }
    withExtendedLifetime(item) { app.run() }
    exit(0)
}

let bundleID = "io.github.chanjeon-dev.BarZen"
let baseline = StatusWindow.scan()
guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier:bundleID).first?.processIdentifier,
      let divider = baseline.filter({ $0.pid == pid && $0.frame.width > 500 }).max(by: { $0.id < $1.id })
else {
    print("Start BarZen and wait until it has folded at least one item.")
    exit(2)
}
let bar = baseline.filter { abs($0.frame.midY - divider.frame.midY) < 5 }
let hidden = Set(bar.filter {
    $0.pid != pid && !$0.visible && $0.frame.maxX <= divider.frame.minX + 1
}.map(\.id))
let visible = Set(bar.filter(\.visible).map(\.id))
guard !hidden.isEmpty, !visible.isEmpty else {
    print("No folded menu bar found. Check Accessibility and resume hiding.")
    exit(2)
}

var probe: NSStatusItem?
var appeared = false
var samples = 0
var cycles = 0

func finish(_ reason: String, code: Int32) -> Never {
    if let probe { NSStatusBar.system.removeStatusItem(probe) }
    print("\(reason) (\(cycles) cycles, \(samples) samples, \(hidden.count) hidden, \(visible.count) visible)")
    exit(code)
}

func insertProbe() {
    appeared = false
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName:"checkmark.circle", accessibilityDescription:"BarZen test")
    item.button?.toolTip = "BarZen test"
    probe = item
    DispatchQueue.main.asyncAfter(deadline:.now() + 4) {
        NSStatusBar.system.removeStatusItem(item)
        probe = nil
        guard appeared else { finish("The new icon was never visible", code:1) }
        DispatchQueue.main.asyncAfter(deadline:.now() + 2.5) {
            guard !StatusWindow.scan().contains(where:{ $0.pid == getpid() && $0.visible })
            else { finish("The temporary icon did not disappear", code:1) }
            cycles += 1
            if cycles == 3 { finish("Passed", code:0) }
            insertProbe()
        }
    }
}

let timer = Timer(timeInterval:0.05, repeats:true) { _ in
    let rows = StatusWindow.scan()
    let shown = Set(rows.filter(\.visible).map(\.id))
    samples += 1
    if !hidden.isDisjoint(with:shown) { finish("A hidden icon became visible", code:1) }
    if !visible.isSubset(of:shown) { finish("A visible icon disappeared", code:1) }
    if !hidden.isSubset(of:Set(rows.map(\.id))) { finish("A baseline app disappeared", code:1) }
    if let number = probe?.button?.window?.windowNumber, shown.contains(CGWindowID(clamping:number)) {
        appeared = true
    }
}
RunLoop.main.add(timer, forMode:.common)
DispatchQueue.main.async { insertProbe() }
app.run()
