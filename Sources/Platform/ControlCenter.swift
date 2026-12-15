import ZenCompatibility
import AppKit
import Policy

extension SystemExtra {
    static func image(for key:String) -> NSImage? {
        let symbols = ["wifi":"wifi", "battery":"battery.100", "airdrop":"airplayaudio",
                       "stagemanager":"rectangle.3.group", "screen-mirroring":"rectangle.on.rectangle",
                       "bluetooth":"antenna.radiowaves.left.and.right","sound":"speaker.wave.2",
                       "focusmodes":"moon.fill","focus":"moon.fill","display":"sun.max"]
        let suffix = String(key.split(separator:".").last ?? "").lowercased()
        return NSImage(systemSymbolName:symbols[suffix] ?? suffix,accessibilityDescription:nil)
            ?? NSImage(systemSymbolName:"switch.2",accessibilityDescription:nil)
    }
}

extension Item {
    // AX describes the glyph inside a padded status window. Check both centers
    // and reject ambiguity, including inactive windows at stale positions.
    static func identifyExtras(_ rows: inout [Item]) {
        guard ZenPermissions.live.isTrusted else { return }
        let candidates = rows.indices.filter { rows[$0].app?.bundleIdentifier == "com.apple.controlcenter" }
        var detached = Set<CGWindowID>()
        for (pid, indices) in Dictionary(grouping:candidates,by:{ rows[$0].pid }) {
            let root = AXUIElementCreateApplication(pid)
            ZenAX.setTimeout(0.1, on: root)
            guard let bar = ZenAX.element(root, kAXExtrasMenuBarAttribute) else { continue }
            ZenAX.setTimeout(0.1, on: bar)
            guard let children = ZenAX.attribute(bar, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            var seen = Set<String>()
            var matches = [Int:(SystemExtra,AXUIElement)]()
            var buttons = [CGRect?]()
            for element in children {
                ZenAX.setTimeout(0.05, on: element)
                let frame = ZenAX.frame(element)
                buttons.append(frame)
                guard let rect = frame,
                      let key = ZenAX.attribute(element,kAXIdentifierAttribute) as? String,
                      let info = SystemExtra(identifier:key,label:ZenAX.attribute(element,kAXDescriptionAttribute) as? String)
                else { continue }
                // Inactive Control Center windows can overlap the active one.
                let candidates = indices.filter { SystemExtra.matches(rect,rows[$0].frame) }
                let visible = candidates.filter { rows[$0].visible }
                let hits = visible.isEmpty ? candidates : visible
                guard hits.count == 1, let index = hits.first else { continue }
                guard seen.insert(key).inserted, matches[index] == nil else { return }
                matches[index] = (info,element)
            }
            let frames = Dictionary(uniqueKeysWithValues: indices.map { (rows[$0].id, rows[$0].frame) })
            let visible = Set(indices.filter { rows[$0].visible }.map { rows[$0].id })
            let placed = rows.filter { $0.visible || $0.key != nil }.map(\.frame)
            detached.formUnion(SystemExtra.detachedWindows(frames:frames, visible:visible,
                                                          buttons:buttons, placed:placed))
            for (index,(info,element)) in matches {
                rows[index].extra = info
                rows[index].element = element
            }
        }
        if !detached.isEmpty { rows.removeAll { detached.contains($0.id) } }
    }
}
