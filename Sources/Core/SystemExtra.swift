import Foundation
import CoreGraphics

public struct SystemExtra: Equatable {
    public let key: String
    public let name: String

    // Only the Control Center process owns these keys. Unknown modules with
    // a standard identifier work without adding a new display name or symbol.
    public init?(identifier: String, label: String?) {
        let prefix = "com.apple.menuextra."
        guard identifier.hasPrefix(prefix) else { return nil }
        let suffix = String(identifier.dropFirst(prefix.count))
        guard !suffix.isEmpty, !["clock","controlcenter","bentobox","audiovideomodule",
            "privacy","recordingindicator","screenrecording"].contains(suffix.lowercased()) else { return nil }
        key = identifier
        let title = label?.components(separatedBy:CharacterSet(charactersIn:",，\n")).first?
            .trimmingCharacters(in:.whitespaces) ?? ""
        name = title.isEmpty ? suffix : title
    }

    public static func matches(_ button: CGRect, _ window: CGRect) -> Bool {
        !button.isEmpty && abs(button.midX-window.midX) <= 2 && abs(button.midY-window.midY) <= 2
    }
}

extension SystemExtra {
    // A larger display can leave still-allocated Control Center windows in the
    // empty space before the first actual status item. Only discard detached
    // windows if the two APIs agree about *all* current buttons, including
    // reserved items like the clock. Missing or ambiguous AX data is not proof.
    public static func detachedWindows(frames: [UInt32:CGRect], visible: Set<UInt32>,
                                       buttons: [CGRect?], placed: [CGRect]) -> Set<UInt32> {
        guard !visible.isEmpty, !buttons.isEmpty else { return [] }
        var active = Set<UInt32>()
        for button in buttons {
            guard let button, !button.isEmpty else { return [] }
            let hits = frames.compactMap { matches(button, $0.value) ? $0.key : nil }
            let onscreen = hits.filter(visible.contains)
            let candidates = onscreen.isEmpty ? hits : onscreen
            guard candidates.count == 1, let id = candidates.first,
                  active.insert(id).inserted else { return [] }
        }
        guard visible.isSubset(of: active) else { return [] }

        let anchors = placed + active.compactMap { frames[$0] }
        return Set(frames.compactMap { id, frame in
            guard !active.contains(id),
                  let edge = anchors.filter({ abs($0.midY - frame.midY) < 5 }).map(\.minX).min(),
                  frame.maxX < edge - 2 else { return nil }
            return id
        })
    }
}
