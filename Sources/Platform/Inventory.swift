import ZenCompatibility
import AppKit
import Policy

// Check physical input as well as session state. Never suppress user events.
func dragInputIsIdle() -> Bool {
    let keys: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
    let modifiers = CGEventSource.flagsState(.combinedSessionState).intersection(keys)
    let events: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                 .otherMouseDragged, .scrollWheel, .keyDown]
    let idle = events.map {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType:$0)
    }.min() ?? 0
    return canStartDrag(buttonsDown:NSEvent.pressedMouseButtons != 0,
                        modifiersDown:!modifiers.isEmpty, idle:idle)
}

// Quartz changes cursor position when a synthetic mouse event enters the session.
// Restore each sample before yielding, never the point from the start of a drag.
private func postInPlace(_ events: [CGEvent]) {
    let display = CGMainDisplayID()
    let concealed = CGDisplayHideCursor(display) == .success
    defer { if concealed { CGDisplayShowCursor(display) } }
    // A down/up pair shares one origin. The down event can be processed
    // asynchronously, so sampling between the two can capture the button.
    let origin = CGEvent(source:nil)?.location
    let moved = CGEventSource.counterForEventType(.hidSystemState, eventType:.mouseMoved)
    for event in events { event.post(tap: .cgSessionEventTap) }
    guard let origin, moved == CGEventSource.counterForEventType(.hidSystemState, eventType:.mouseMoved) else { return }
    CGWarpMouseCursorPosition(origin)
    // A late WindowServer event may race the warp. Only correct a location
    // that still matches our event, never an intervening user movement.
    if let point = events.last?.location {
        usleep(2000)
        if let live = CGEvent(source:nil)?.location,
           abs(live.x - point.x) < 1, abs(live.y - point.y) < 1 {
            CGWarpMouseCursorPosition(origin)
        }
    }
}

struct Item {
    let id: CGWindowID
    let pid: pid_t
    let app: NSRunningApplication?
    let frame: CGRect
    let visible: Bool
    var extra: SystemExtra?
    var element: AXUIElement?
    var name: String {
        if let extra { return extra.name }
        guard let key else { return app?.localizedName ?? "Unknown" }
        return BundleMigration.displayName(for: key, live: app?.localizedName, saved: nil)
    }
    var key: String? {
        if let extra { return extra.key }
        guard let app, let bundle = app.bundleIdentifier, !bundle.hasPrefix("com.apple."),
              pid != getpid(), bundle != Bundle.main.bundleIdentifier else { return nil }
        return bundle
    }
    var point: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    static func scan() -> [Item] {
        let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return rows.compactMap { r -> Item? in
            guard r[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.statusWindow)),
                  let id = r[kCGWindowNumber as String] as? CGWindowID,
                  let pid = r[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = r[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 0 else { return nil }
            return Item(id: id, pid: pid, app: NSRunningApplication(processIdentifier: pid),
                        frame: frame, visible: r[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }.sorted { $0.frame.minX < $1.frame.minX }
    }
}

// Status items need the same drag at the session and in the owner app,
// including a window number (Quartz field 51) for a button behind the notch.
// Route the down event away from unrelated visible controls.
func drag(_ source: Item, beside target: Item, left: Bool, dividerID: CGWindowID? = nil) async -> Bool {
    let ownDivider = source.id == dividerID && source.pid == getpid() && target.key != nil && target.visible
    guard source.key != nil || ownDivider, source.id != target.id, ZenPermissions.live.isTrusted,
          abs(source.frame.midY - target.frame.midY) < 5, dragInputIsIdle() else { return false }
    let end = CGPoint(x: left ? target.frame.minX : target.frame.maxX, y: target.point.y)
    let es = CGEventSource(stateID: .privateState)
    func make(_ down: Bool) -> CGEvent? {
        let p = down ? CGPoint(x: 20000,y: 20000) : end
        let e = CGEvent(mouseEventSource: es, mouseType: down ? .leftMouseDown : .leftMouseUp,
                        mouseCursorPosition: p, mouseButton: .left)
        e?.flags = down ? .maskCommand : []
        e?.setIntegerValueField(.eventTargetUnixProcessID,value:Int64(source.pid))
        for field in [CGEventField.mouseEventWindowUnderMousePointer,
                      .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, CGEventField(rawValue:51)!] {
            e?.setIntegerValueField(field,value:Int64(down ? source.id : target.id))
        }
        return e
    }
    // Accessibility reads may have taken long enough for either window to
    // move or disappear. Revalidate both ends without another AX round trip.
    let current = Item.scan()
    func unchanged(_ item: Item) -> Bool {
        current.contains { $0.id == item.id && $0.pid == item.pid &&
            $0.frame == item.frame && $0.visible == item.visible }
    }
    guard unchanged(source), unchanged(target),
          let press = make(true), let release = make(false),
          ZenPermissions.live.isTrusted, dragInputIsIdle() else { return false }
    // Once down has been posted, always balance it with up.
    for event in [press, release] {
        event.setIntegerValueField(.eventSourceUserData,value:0x425A454E)
        postInPlace([event])
        try? await Task.sleep(for: .milliseconds(10))
        event.postToPid(source.pid)
        try? await Task.sleep(for: .milliseconds(38))
    }
    return true
}

extension Item {
    // Ignore unplaced windows at the origin (e.g. inactive status items).
    static func bar() -> [Item] {
        var rows = scan().filter { $0.visible || $0.frame.origin != .zero }
        identifyExtras(&rows)
        return rows
    }

    func press(right: Bool) -> Bool {
        guard visible, ZenPermissions.live.isTrusted, !CGEventSource.buttonState(.combinedSessionState, button: .left),
              let fresh = Item.bar().first(where: { $0.id == id && $0.pid == pid && $0.visible }),
              fresh.frame == frame else { return false }
        let button: CGMouseButton = right ? .right : .left
        let types: [CGEventType] = right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        let events = types.compactMap { type -> CGEvent? in
            guard let e = CGEvent(mouseEventSource: nil, mouseType: type,
                                   mouseCursorPosition: point, mouseButton: button) else { return nil }
            e.flags = []
            e.setIntegerValueField(.mouseEventClickState, value: 1)
            for field in [CGEventField.mouseEventWindowUnderMousePointer,
                          .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, CGEventField(rawValue: 51)!] {
                e.setIntegerValueField(field, value: Int64(id))
            }
            e.setIntegerValueField(.eventSourceUserData,value:0x425A454E)
            return e
        }
        guard events.count == 2, ZenPermissions.live.isTrusted, dragInputIsIdle() else { return false }
        postInPlace(events)
        return true
    }

    // Match the exact status item, including apps with several menu extras.
    // A timeout after dispatch is ambiguous. Never send a second click in that case.
    func pressAccessible() -> Bool {
        guard ZenPermissions.live.isTrusted else { return false }
        if let element {
            let result = AXUIElementPerformAction(element,kAXPressAction as CFString)
            return result == .success || result == .cannotComplete
        }
        let root = AXUIElementCreateApplication(pid)
        ZenAX.setTimeout(0.15, on: root)
        guard let bar = ZenAX.element(root, kAXExtrasMenuBarAttribute) else { return false }
        ZenAX.setTimeout(0.15, on: bar)
        guard let children = ZenAX.attribute(bar, kAXChildrenAttribute) as? [AXUIElement] else { return false }
        for element in children {
            ZenAX.setTimeout(0.06, on: element)
            var origin = CGPoint.zero
            guard let position = ZenAX.attribute(element, kAXPositionAttribute),
                  CFGetTypeID(position) == AXValueGetTypeID(),
                  AXValueGetValue(position as! AXValue,.cgPoint,&origin),
                  abs(origin.x - frame.minX) <= 2, abs(origin.y - frame.minY) <= 2 else { continue }
            guard ZenPermissions.live.isTrusted else { return false }
            let result = AXUIElementPerformAction(element,kAXPressAction as CFString)
            return result == .success || result == .cannotComplete
        }
        return false
    }

    func openWindows() -> Set<UInt32> {
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(rows.compactMap { row -> UInt32? in
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let layer = row[kCGWindowLayer as String] as? Int, layer != 25, layer > 0 else { return nil }
            return row[kCGWindowNumber as String] as? UInt32
        })
    }
}

extension Item {
    @MainActor
    func reachable(beside handle: Item) -> Bool {
        guard visible, handle.visible, let top = NSScreen.screens.first?.frame.maxY else { return false }
        return NSScreen.screens.contains { screen in
            BarDisplay(frame: screen.frame, right: screen.auxiliaryTopRightArea, desktopTop: top)
                .canOpen(frame, beside: handle.frame)
        }
    }
}
