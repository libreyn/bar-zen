import Foundation
import Policy

/// A local rollback point. Never persist window IDs, permissions or pause state here.
struct SavedLayout: Codable, Equatable {
    let hidden: [String: String]
    let order: [String]
    let custom: Bool

    static func load(_ defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: "verifiedLayout"),
              let layout = try? JSONDecoder().decode(Self.self, from: data),
              Set(layout.order).count == layout.order.count,
              layout.hidden["barzen:handle"] == nil else { return nil }
        return layout
    }

    func acceptsUpdateBoundary(_ slots: [Slot]) -> Bool {
        slots.allSatisfy { slot in
            guard slot.left else { return true }
            guard let owner = slot.owner else { return false }
            return hidden[owner] != nil
        }
    }

    // Require every sibling of a hidden app to be behind the folded boundary.
    // Ignore only saved owners that have never appeared in this session.
    func matches(_ slots: [Slot], visible: Set<UInt32>, folded: Bool,
                 dormant: Set<String> = []) -> Bool {
        let owners = Set(slots.compactMap(\.owner))
        let aliases = BundleMigration.dormantAliases(hidden: hidden, live: owners)
        var required = Set(hidden.keys)
        if custom { required.formUnion(order.filter { $0 != "barzen:handle" }) }
        guard required.allSatisfy({ owners.contains(aliases[$0] ?? $0) || dormant.contains($0) }),
              folded == !hidden.isEmpty else { return false }
        for slot in slots {
            guard let owner = slot.owner else {
                if slot.left { return false }
                continue
            }
            let hide = hidden[owner] != nil
            if slot.left != hide || visible.contains(slot.id) == hide { return false }
        }
        return true
    }
}

enum PlacementIssue: String {
    case visible = "Still visible"
    case order = "Couldn’t reorder"
    case unavailable = "Unavailable"
}

struct MenuFailure {
    let owner: String
    let window: UInt32
    let secondary: Bool
    let reason: String
}

extension Manager {
    var currentLayout: SavedLayout {
        SavedLayout(hidden: hidden, order: order, custom: customLayout)
    }

    var canRestore: Bool {
        guard let verifiedLayout else { return false }
        return supported && verifiedLayout != currentLayout
    }

    func rememberVerified(_ slots: [Slot], visible: Set<UInt32>, ordered: Bool) {
        guard canManage, !paused, !busy, !activeMenu, failedOwners.isEmpty, ordered,
              currentLayout != verifiedLayout,
              currentLayout.matches(slots, visible: visible, folded: folded,
                                    dormant: absentAtLaunch ?? []),
              let data = try? JSONEncoder().encode(currentLayout) else { return }
        verifiedLayout = currentLayout
        defaults.set(data, forKey: "verifiedLayout")
    }

    func issue(for tile: Tile) -> PlacementIssue? {
        guard canManage, !paused else { return nil }
        if !tile.running { return .unavailable }
        guard tile.keys.contains(where: { failedOwners[$0] == tile.id }) else { return nil }
        return hidden[tile.id] == nil ? .order : .visible
    }
}

// Only timer scans count. Scans within one arrangement must never replenish
// the retry budget while its window is temporarily absent from failedOwners.
struct HiddenRetry {
    struct Candidate: Equatable {
        let id: UInt32
        let owner: String
        let pid: Int32
        let frame: CGRect
        let divider: CGRect
    }

    private var previous = [Candidate]()
    private var attempted = [UInt32:Candidate]()

    mutating func reconcile(_ failures: [UInt32:String]) {
        attempted = attempted.filter { failures[$0.key] == $0.value.owner }
        previous.removeAll { failures[$0.id] != $0.owner }
    }

    @discardableResult
    mutating func next(_ candidates: [Candidate]) -> UInt32? {
        defer { previous = candidates }
        for item in candidates where previous.contains(item) {
            if let last = attempted[item.id], last.pid == item.pid, last.owner == item.owner { continue }
            attempted[item.id] = item
            return item.id
        }
        return nil
    }
}
