import CoreGraphics
import Foundation

// Posting mouse coordinates at the session entrance moves the system pointer.
// Only a null marker enters there. A short-lived tap forwards each half of
// the drag downstream, then the owner receives its window-specific copy.
final class DragRelay {
    struct Marker {
        let tag = Int64.random(in: 1...Int64.max)
        let signal: CGEvent
        let mouse: CGEvent

        init?(_ mouse: CGEvent, source: CGEventSource) {
            guard let signal = CGEvent(source: source), signal.type == .null else { return nil }
            signal.setIntegerValueField(.eventSourceUserData, value: tag)
            self.signal = signal
            self.mouse = mouse
        }
    }

    var pending: Marker?
    private static let queue = DispatchQueue(label: "BarZen.StatusDrag", qos: .userInitiated)

    static func send(press: CGEvent, release: CGEvent, to pid: pid_t,
                     ready: @escaping () -> Bool) async -> Bool {
        await withCheckedContinuation { result in
            queue.async {
                let relay = DragRelay()
                result.resume(returning: relay.run(press, release, pid, ready))
            }
        }
    }

    // The callback and the entire transaction run on the same private run loop.
    // Never subscribe to physical mouse or keyboard events.
    private func run(_ press: CGEvent, _ release: CGEvent, _ pid: pid_t, _ ready: () -> Bool) -> Bool {
        let mask = CGEventMask(1) << CGEventType.null.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { proxy, type, event, context in
                guard type == .null, let context else { return Unmanaged.passUnretained(event) }
                let relay = Unmanaged<DragRelay>.fromOpaque(context).takeUnretainedValue()
                guard let mouse = relay.take(marker: event) else { return Unmanaged.passUnretained(event) }
                mouse.tapPostEvent(proxy)
                return nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        defer { CFMachPortInvalidate(tap) }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0),
              let es = CGEventSource(stateID: .privateState) else { return false }
        es.localEventsSuppressionInterval = 0
        guard let down = Marker(press, source: es), let up = Marker(release, source: es) else { return false }
        let loop = CFRunLoopGetCurrent()
        let mode = CFRunLoopMode("BarZen.StatusDrag" as CFString)
        CFRunLoopAddSource(loop, source, mode)
        defer { CFRunLoopRemoveSource(loop, source, mode) }

        func forward(_ marker: Marker) -> Bool {
            pending = marker
            defer { pending = nil }
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            marker.signal.post(tap: .cgSessionEventTap)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.08
            while pending != nil {
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0, CFRunLoopRunInMode(mode, remaining, true) == .handledSource else {
                    return false
                }
            }
            return true
        }

        guard ready() else { return false }
        return Self.deliver(down, up, forward: forward, owner: { marker in
            // Allow WindowServer to process each phase before the owner and
            // before the next phase. Posting both in one callback loses moves.
            usleep(10_000)
            marker.mouse.postToPid(pid)
            usleep(40_000)
        })
    }

    // Once pressed, always finish even during shutdown. A lost marker can
    // retry the release only. Never fall back to a global mouse post.
    static func deliver(_ down: Marker, _ up: Marker, forward: (Marker) -> Bool,
                        owner: (Marker) -> Void) -> Bool {
        guard forward(down) else { return false }
        owner(down)
        if !forward(up) { _ = forward(up) }
        owner(up)
        return true
    }

    func take(marker: CGEvent) -> CGEvent? {
        guard marker.type == .null, marker.getIntegerValueField(.eventSourceUnixProcessID) == getpid(),
              let pending, marker.getIntegerValueField(.eventSourceUserData) == pending.tag else { return nil }
        self.pending = nil
        return pending.mouse
    }
}
