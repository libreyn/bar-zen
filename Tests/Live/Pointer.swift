import CoreGraphics
import Foundation

// Observe only. Do not record positions, install event taps or post input.
// Start just before triggering a move via Accessibility or a keyboard action.
let activity: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged,
    .otherMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
func inputCount() -> UInt32 {
    activity.reduce(0) { $0 &+ CGEventSource.counterForEventType(.hidSystemState, eventType: $1) }
}

let before = inputCount()
guard let origin = CGEvent(source: nil)?.location else { exit(2) }
let deadline = ProcessInfo.processInfo.systemUptime + 5
var samples = 0
var changes = 0
print("Sampling for five seconds. Keep the pointer still.")
while ProcessInfo.processInfo.systemUptime < deadline {
    guard let point = CGEvent(source: nil)?.location else { exit(2) }
    samples += 1
    if point != origin { changes += 1 }
    usleep(100)
}
print("Samples: \(samples), away from start: \(changes)")
guard inputCount() == before else {
    print("Pointer input detected. Inspect any unexpected movement, then repeat.")
    exit(2)
}
exit(changes == 0 ? 0 : 1)
