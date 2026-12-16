import ZenCompatibility
import AppKit
import ZenSystem
import Policy

struct Tile: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let keys: [CGWindowID]
    var system: Bool { id.hasPrefix("com.apple.menuextra.") }
    var running: Bool { !keys.isEmpty }
}

enum Scale: Int, CaseIterable {
    case small = 28, medium = 38, large = 50
    var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }
}

@MainActor
final class Manager: ObservableObject {
    let services: ZenServices
    let defaults: UserDefaults
    lazy var button = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    lazy var divider = NSStatusBar.system.statusItem(withLength: 1)
    @Published var tiles = [Tile]()
    @Published var hidden: [String:String]
    @Published var paused: Bool
    @Published var busy = false
    @Published var message: String?
    @Published var trusted: Bool
    @Published var editing = false
    @Published var size: Scale {
        didSet { defaults.set(size.rawValue, forKey: "size") }
    }
    var folded = false
    var activeMenu = false
    var generation = 0
    var order: [String]
    let handleKey = "barzen:handle"
    var customLayout = false
    var skipped = Set<UInt32>()
    private var deferredLayout = false
    private var retryAfter: TimeInterval?
    private var layoutRecovery = LayoutRecovery()
    private var arrivals = ArrivalCheck()
    var closePanel: () -> Void = {}
    // Only restore items moved by BarZen. Window IDs are transient across launches.
    struct Origin: Codable {
        let owner: String
        let window: UInt32
        let next: UInt32?
    }
    var origins: [Origin] = [] {
        didSet { defaults.set(try? JSONEncoder().encode(origins),forKey:"origins") }
    }
    var lastExtras = [UInt32:String]()
    var lastIDs = Set<UInt32>()
    var emergencyAvailable = true
    var buttonID: UInt32 { UInt32(clamping: button.button?.window?.windowNumber ?? 0) }
    var dividerID: UInt32 { UInt32(clamping: divider.button?.window?.windowNumber ?? 0) }
    private let os: ZenOSVersion
    var menuAccess: ZenCapability {
        ZenCapability.evaluate(on: os, supportedMajors: [15, 26], requiresAccessibility: true, trusted: trusted)
    }
    var supported: Bool { menuAccess != .unsupportedSystem }
    var showsHidingControls: Bool { supported && (!hidden.isEmpty || customLayout) }
    var canManage: Bool { menuAccess == .available && emergencyAvailable }

    init(preview: ZenServices? = nil, os: ZenOSVersion = .current,
         services live: ZenServices? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.os = os
        let services = preview ?? live ?? ZenServices()
        self.services = services
        trusted = services.trusted
        if preview != nil {
            hidden = [:]
            paused = false
            order = []
            size = .medium
            return
        }
        customLayout = defaults.bool(forKey:"customLayout")
        if let data = defaults.data(forKey:"origins") {
            origins = (try? JSONDecoder().decode([Origin].self,from:data)) ?? []
        }
        hidden = defaults.dictionary(forKey:"hidden") as? [String:String] ?? [:]
        paused = defaults.bool(forKey:"paused")
        order = defaults.stringArray(forKey:"order") ?? []
        size = Scale(rawValue: defaults.integer(forKey:"size")) ?? .medium
        guard supported else { return }
        // AppKit saves the divider's last folded position. On a fresh launch
        // it may put unrelated items on the hidden side before the first scan.
        // Keep the user's button position, reset only the internal divider.
        UserDefaults.standard.removeObject(forKey:"NSStatusItem Preferred Position Boundary")
        UserDefaults.standard.register(defaults: ["NSStatusItem Preferred Position BarZen": 240,
                                     "NSStatusItem Preferred Position Boundary": 10000])
        button.autosaveName = "BarZen"
        divider.autosaveName = "Boundary"
        divider.button?.isEnabled = false
    }

    private var pending: [UUID: Task<Void, Never>] = [:]

    private func schedule(_ operation: @escaping @MainActor () async -> Void) {
        let key = UUID()
        pending[key] = Task { [weak self] in
            await operation()
            self?.pending[key] = nil
        }
    }

    /// Let an in-flight drag finish before recovering the original positions.
    /// Keep the divider alive until all asynchronous work has completed.
    func shutdown() async {
        generation += 1
        for job in Array(pending.values) { await job.value }
        if supported {
            let wasPaused = paused
            if !origins.isEmpty && ZenPermissions.live.isTrusted {
                await withCheckedContinuation { continuation in
                    recover { continuation.resume() }
                }
                defaults.set(wasPaused, forKey: "paused")
            }
            expand()
            defaults.set(false, forKey: "unclean")
            NSStatusBar.system.removeStatusItem(divider)
        }
        NSStatusBar.system.removeStatusItem(button)
    }

    func refresh() {
        guard supported else { return }
        let rows = Item.bar()
        let items = rows.filter { $0.key != nil }
        let groups = Dictionary(grouping:items) { $0.key! }
        var ids = Set(groups.keys).union(hidden.keys)
        ids.insert(handleKey)
        let live = rows.compactMap { $0.id == buttonID ? handleKey : $0.key }
        // Keep hidden tiles independent of the order macOS happens to move them.
        let saved = customLayout ? order : order.filter { hidden[$0] != nil }
        let current = mergedOrder(saved,live:live + ids.sorted()).filter(ids.contains)
        if !customLayout && order.isEmpty && !hidden.isEmpty {
            order = current.filter { hidden[$0] != nil }
            defaults.set(order,forKey:"order")
        }
        tiles = current.map { key in
            if key == handleKey {
                return Tile(id:key,name:"BarZen",icon:NSApp.applicationIconImage,keys:[buttonID])
            }
            let group = groups[key] ?? []
            let icon: NSImage?
            if key.hasPrefix("com.apple.menuextra.") {
                icon = SystemExtra.image(for:key)
            } else {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:key)
                icon = group.first?.app?.icon ?? url.map { NSWorkspace.shared.icon(forFile:$0.path) }
            }
            return Tile(id:key, name:group.first?.name ?? hidden[key] ?? key,
                        icon:icon ?? NSWorkspace.shared.icon(for:.applicationBundle),
                        keys:group.map(\.id))
        }
        trusted = ZenPermissions.live.isTrusted
    }

    func reorder(_ source: String, _ target: String) {
        guard supported, tiles.contains(where: { $0.id == source }) else { return }
        order = reordered(mergedOrder(order,live:tiles.map(\.id)), moving:source, onto:target)
        defaults.set(order, forKey:"order")
        refresh()
    }

    func placeTile(_ tile:Tile, hidden hide:Bool, onto target:String?) {
        guard !busy, !activeMenu, canManage, !(tile.id == handleKey && hide),
              tiles.contains(where: { $0.id == tile.id }) else { return }
        let wasHidden = hidden[tile.id] != nil
        if wasHidden == hide && tile.id == target { return }
        let ids = mergedOrder(customLayout ? order : tiles.map(\.id), live:tiles.map(\.id))
        order = placedOrder(ids,moving:tile.id,onto:target)
        defaults.set(order,forKey:"order")
        if !hide { customLayout = true; defaults.set(true,forKey:"customLayout") }
        hidden[tile.id] = hide ? tile.name : nil
        defaults.set(hidden,forKey:"hidden")
        refresh()
        if wasHidden && hide { return }
        if paused { resume() }
        else if !wasHidden && !hide {
            // A visible-only sort does not need to flash the hidden icons.
            busy = true
            skipped.removeAll()
            message = nil
            let token = generation
            schedule { [self] in
                await sortVisible(token)
                if token == generation { busy = false; refresh() }
            }
        } else { apply() }
    }

    func screenChanged() {
        guard supported, !paused else { return }
        generation += 1
        let token = generation
        busy = true
        activeMenu = false
        // Wait for the display and status windows to settle after wake/hotplug.
        schedule { [self] in
            try? await Task.sleep(for:.milliseconds(1400))
            guard token == generation else { return }
            busy = false
            refresh()
            skipped.removeAll()
            arrivals = ArrivalCheck()
            apply(keepFolded:true)
        }
    }

    func ordering(_ rows:[Item]) -> LayoutMove? {
        guard customLayout else { return nil }
        let visible = rows.filter { item in
            if item.id == buttonID { return true }
            guard let key = item.key else { return false }
            return hidden[key] == nil && !skipped.contains(item.id)
        }
        let desired = order.flatMap { key in
            visible.filter { ($0.id == buttonID ? handleKey : $0.key) == key }.map(\.id)
        }
        return nextMove(visible.map(\.id),desired:desired,handle:buttonID)
    }

    // Yield instead of rescanning the entire bar while the user is working.
    // The regular timer can start a fresh pass after a long gesture.
    private func waitForInput(_ token: Int) async -> Bool {
        for _ in 0..<8 {
            guard token == generation else { return false }
            if dragInputIsIdle() { return true }
            try? await Task.sleep(for:.milliseconds(100))
        }
        if token == generation && !paused { deferredLayout = true }
        return false
    }

    private func sortVisible(_ token:Int) async {
        var tried = Set<String>()
        while customLayout && generation == token {
            guard await waitForInput(token) else { return }
            let rows = Item.bar()
            guard let move = ordering(rows),
                  let source = rows.first(where:{$0.id == move.source}),
                  let target = rows.first(where:{$0.id == move.target}) else { return }
            let pair = "\(move.source):\(move.target)"
            if !tried.insert(pair).inserted || tried.count > rows.count * 3 {
                skipped.insert(source.id)
                message = "\(source.name) could not be moved."
                continue
            }
            if await drag(source,beside:target,left:move.left) {
                try? await Task.sleep(for:.milliseconds(260))
            } else {
                if !dragInputIsIdle() { deferredLayout = true }
                return
            }
        }
    }

    func toggle(_ tile: Tile) {
        guard supported, !busy, !activeMenu else { return }
        let adding = hidden[tile.id] == nil
        if adding && !canManage { return }
        hidden[tile.id] = adding ? tile.name : nil
        defaults.set(hidden, forKey:"hidden")
        if adding { paused = false; defaults.set(false,forKey:"paused") }
        if paused { recover() } else { apply() }
    }

    func permissions() {
        guard supported else { return }
        closePanel()
        if !services.isPreview { ZenAccessibility.openSettings() }
    }

    private func resetDivider() {
        NSStatusBar.system.removeStatusItem(divider)
        defaults.set(10000,forKey:"NSStatusItem Preferred Position Boundary")
        divider = NSStatusBar.system.statusItem(withLength:1)
        divider.autosaveName = "Boundary"
        divider.button?.isEnabled = false
        folded = false
    }

    func expand() {
        guard supported else { return }
        divider.length = 1
        folded = false
    }

    private func restore(_ item:Item, in all:[Item], fallback:Item) async {
        let previous = origins.last { $0.owner == item.key && $0.window == item.id }
        let neighbor = all.first { $0.id == previous?.next && $0.visible && $0.id != dividerID }
        let destination = neighbor ?? fallback
        guard destination.visible, item.id != destination.id else { return }
        if await drag(item,beside:destination,left:true) {
            try? await Task.sleep(for:.milliseconds(175))
        }
    }

    func recover(_ reason: String? = nil, transientLayout: Bool = false, finished: (() -> Void)? = nil) {
        guard supported else { finished?(); return }
        // Explicit pause, emergency shortcut, crash recovery and permission
        // loss must always cancel any pending automatic resumption.
        if transientLayout { layoutRecovery.interrupted() }
        else { layoutRecovery = LayoutRecovery() }
        generation += 1
        retryAfter = nil
        deferredLayout = false
        paused = true
        defaults.set(!layoutRecovery.waiting, forKey:"paused")
        activeMenu = false
        busy = false
        expand()
        message = reason
        button.button?.toolTip = reason ?? "BarZen · Pause Hiding"
        guard !origins.isEmpty, ZenPermissions.live.isTrusted else { finished?(); return }
        busy = true
        let token = generation
        schedule { [self] in
            defer { finished?() }
            try? await Task.sleep(for:.milliseconds(320))
            for entry in origins.reversed() {
                guard await waitForInput(token) else { break }
                let all = Item.bar()
                guard let handle = all.first(where:{ $0.id == buttonID }),
                      let item = all.first(where:{ $0.key == entry.owner && $0.id == entry.window }) else { continue }
                await restore(item,in:all,fallback:handle)
            }
            guard token == generation else { return }
            let now = Item.bar()
            origins.removeAll { saved in
                !now.contains { $0.id == saved.window && $0.key == saved.owner && !$0.visible }
            }
            if !origins.isEmpty && reason == nil { message = "Some icons do not fit in the menu bar." }
            busy = false
            refresh()
        }
    }

    func resume() {
        guard canManage, !busy else { return }
        layoutRecovery = LayoutRecovery()
        arrivals = ArrivalCheck()
        beginHiding()
    }

    private func beginHiding() {
        paused = false
        defaults.set(false, forKey:"paused")
        apply()
    }

    func tick() {
        guard supported, !busy, !activeMenu else { return }
        let access = ZenPermissions.live.isTrusted
        if trusted != access {
            trusted = access
            refresh()
            if !access { recover("Check Accessibility access for BarZen.") }
            else if !paused { apply() }
            return
        }
        if !paused && canManage {
            guard dragInputIsIdle() else { return }
            if let deadline = retryAfter, ProcessInfo.processInfo.systemUptime < deadline { return }
            if deferredLayout || retryAfter != nil {
                apply(keepFolded:true)
                return
            }
        }
        if hidden.isEmpty && !customLayout && !editing { return }
        let rows = Item.bar()
        let ids = Set(rows.map(\.id))
        // A module can be enabled while its existing Quartz window is idle.
        let extras = rows.reduce(into:[UInt32:String]()) { result,item in
            if let extra = item.extra { result[item.id] = extra.key }
        }
        let membershipChanged = ids != lastIDs || extras != lastExtras
        if membershipChanged {
            lastExtras = extras
            lastIDs = ids
            if !skipped.isEmpty {
                skipped.formIntersection(ids)
                if skipped.isEmpty && !paused { message = nil }
            }
            refresh()
        }
        if paused && layoutRecovery.waiting {
            var slots: [Slot]?
            var repairable = Set<UInt32>()
            if canManage, dragInputIsIdle(),
               let boundary = rows.first(where: { $0.id == dividerID }),
               let handle = rows.first(where: { $0.id == buttonID && $0.visible }),
               boundary.frame.minX < handle.frame.minX {
                let bar = placementRows(rows, boundary:boundary)
                let left = leftArrivals(bar, boundary:boundary)
                for item in left where item.eligible && item.visible && !arrivals.exhausted(item.id)
                    && item.attached(to:boundary.frame, in:left) {
                    repairable.insert(item.id)
                }
                slots = bar.map {
                    Slot($0.id, $0.key, left:$0.frame.midX < boundary.frame.minX)
                }
            }
            if layoutRecovery.ready(slots, hiding:Set(hidden.keys), repairable:repairable) { beginHiding() }
            return
        }
        guard !paused, canManage, !hidden.isEmpty || customLayout else { return }
        guard let boundary = rows.first(where: { $0.id == dividerID }) else {
            if folded { recover("Hiding paused because the divider is missing.", transientLayout:true) }
            else if membershipChanged { apply() }
            return
        }
        let hiding = Set(hidden.keys)
        let mismatch = rows.contains { item in
            guard abs(item.frame.midY - boundary.point.y) < 5 else { return false }
            let slot = Slot(item.id, item.key, left: item.frame.midX < boundary.frame.minX)
            return placementMismatch(slot, visible: folded && item.visible,
                                     hiding: hiding, skipping: skipped)
        }
        if mismatch || (membershipChanged && (!folded || ordering(rows) != nil)) {
            apply(keepFolded:true)
        }
    }

    // Treat an uncertain placement as a reason to leave the bar expanded.
    private func apply(keepFolded:Bool = false) {
        guard !busy, !activeMenu else { return }
        guard canManage, !paused else { expand(); return }
        retryAfter = nil
        deferredLayout = false
        if hidden.isEmpty && origins.isEmpty && !customLayout { expand(); return }
        // An unrelated launch must not restart failed drags indefinitely.
        // Explicit edits, resume and display changes grant a fresh attempt.
        if !keepFolded { skipped.removeAll() }
        busy = true
        if skipped.isEmpty { message = nil }
        button.button?.toolTip = "BarZen"
        let token = generation
        // A new icon or a display notification shouldn't briefly reveal all
        // hidden apps. Reconcile in place unless the user edited the layout.
        if !keepFolded || !folded { expand() }
        schedule { [self] in
            await arrange(token)
            if token == generation && !deferredLayout { await sortVisible(token) }
            guard token == generation else { return }
            busy = false
            if !deferredLayout {
                layoutRecovery = LayoutRecovery()
                arrivals = ArrivalCheck()
            }
            refresh()
        }
    }

    // Rescan between drags. Never move a divider across a gap, an unknown
    // window, the BarZen button, or an icon from a different menu bar.
    private func bypassSource(for item: Item, boundary: Item, rows: [Item],
                              state: inout Bypass) -> Item? {
        guard item.visible, abs(item.frame.midY - boundary.point.y) < 5,
              item.frame.minX >= boundary.frame.maxX - 1 else { return nil }
        let neighbors = rows.filter {
            $0.id != item.id && $0.id != boundary.id && abs($0.frame.midY - boundary.point.y) < 5 &&
            $0.frame.midX > boundary.frame.maxX - 1 && $0.frame.midX < item.frame.midX
        }.sorted { $0.frame.minX < $1.frame.minX }
        var edge = boundary.frame.maxX
        var blockers = [Slot]()
        for neighbor in neighbors {
            guard neighbor.visible, abs(neighbor.frame.minX - edge) <= 1 else { return nil }
            blockers.append(Slot(neighbor.id, neighbor.key, left:false))
            edge = neighbor.frame.maxX
        }
        guard abs(item.frame.minX - edge) <= 1,
              let source = state.next(target:item.id, divider:boundary.id, between:blockers,
                                      hiding:Set(hidden.keys)) else { return nil }
        return source == boundary.id ? boundary : neighbors.last
    }

    private func remember(_ item: Item, owner: String, in rows: [Item]) {
        if origins.contains(where: { $0.window == item.id && $0.owner == owner }) { return }
        let next = rows.first { $0.visible && $0.frame.minX >= item.frame.maxX && $0.id != dividerID }
        origins.append(Origin(owner:owner,window:item.id,next:next?.id))
        defaults.synchronize()
    }

    private func placementRows(_ rows: [Item], boundary: Item) -> [Item] {
        let placed = rows.filter { $0.visible || $0.key != nil || $0.id == dividerID }.map(\.frame)
        return rows.filter { item in
            // A discarded BarZen divider may linger in the WindowServer list.
            item.id != dividerID && item.id != buttonID && (item.pid != getpid() || item.visible) &&
            abs(item.frame.midY - boundary.point.y) < 5 &&
            !isIdleModule(owner:item.app?.bundleIdentifier, visible:item.visible,
                          identified:item.key != nil, frame:item.frame, placed:placed)
        }
    }

    private func leftArrivals(_ bar: [Item], boundary: Item) -> [Arrival] {
        bar.filter { $0.frame.midX < boundary.frame.minX }.map { row in
            let eligible = row.key.map { key in
                hidden[key] == nil && row.app?.isTerminated == false &&
                !origins.contains { $0.owner == key && $0.window == row.id }
            } ?? false
            return Arrival(row.id, frame:row.frame, visible:row.visible, eligible:eligible)
        }
    }

    private func arrange(_ token: Int) async {
        var attempted = Set<UInt32>()
        var retrying = Set<UInt32>()
        var check = PlacementCheck()
        var bypass = Bypass()
        var foldedBypass = Bypass()
        var reset = false
        while token == generation {
            try? await Task.sleep(for:.milliseconds(240))
            guard await waitForInput(token) else { return }
            guard ZenPermissions.live.isTrusted else { recover("Check Accessibility access for BarZen."); return }
            let all = Item.bar()
            guard let boundary = all.first(where: { $0.id == dividerID }),
                  let handle = all.first(where: { $0.id == buttonID }), handle.visible,
                  boundary.frame.minX < handle.frame.minX else {
                recover("Hold ⌘ and drag BarZen closer to the clock, then resume.", transientLayout:true); return
            }
            let bar = placementRows(all, boundary:boundary)
            let slots = bar.map { Slot($0.id, $0.key, left:$0.frame.midX < boundary.frame.minX) }
            guard let step = check.confirmed(plan(effectiveSlots(slots,skipping:skipped),hiding:Set(hidden.keys))) else { continue }
            switch step {
            case .stop:
                if !reset {
                    reset = true
                    attempted.removeAll()
                    resetDivider()
                    continue
                }
                recover("Hiding paused because an item could not be identified.", transientLayout:true); return
            case .expand:
                if folded { expand() }
                return
            case .collapse:
                let kept = Set(bar.filter {
                    $0.visible && $0.frame.minX >= boundary.frame.maxX && hidden[$0.key ?? ""] == nil
                }.map(\.id))
                divider.length = min(10000,(NSScreen.screens.map { $0.frame.width }.max() ?? 2048) * 2)
                folded = true
                var missed = [Item]()
                while true {
                    try? await Task.sleep(for:.milliseconds(300))
                    guard token == generation else { return }
                    let after = Item.bar()
                    let visible = Set(after.filter(\.visible).map(\.id))
                    let remaining = Set(after.map(\.id))
                    guard visible.contains(buttonID), kept.intersection(remaining).isSubset(of:visible) else {
                        recover("The layout changed. All icons are visible.", transientLayout:true); return
                    }
                    missed = after.filter { $0.visible && !skipped.contains($0.id) && hidden[$0.key ?? ""] != nil }
                    guard let wall = after.first(where: { $0.id == dividerID }),
                          let target = missed.first, let owner = target.key else { break }
                    let rows = placementRows(after, boundary:wall) + after.filter { $0.id == buttonID }
                    guard let source = bypassSource(for:target, boundary:wall, rows:rows,
                                                    state:&foldedBypass) else { break }
                    guard dragInputIsIdle() else { deferredLayout = true; return }
                    remember(target, owner:owner, in:after)
                    guard await drag(source, beside:target, left:false, dividerID:dividerID) else { break }
                }
                guard token == generation else { return }
                let late = missed.filter { !retrying.contains($0.id) }
                if !late.isEmpty {
                    retrying.formUnion(late.map(\.id))
                    attempted.subtract(late.map(\.id))
                    expand()
                    continue
                }
                for item in missed {
                    skipped.insert(item.id)
                    message = "\(item.name) stayed in the menu bar."
                }
                return
            case let .move(id,left):
                guard let item = bar.first(where: { $0.id == id }),
                      let owner = item.key else {
                    recover("Could not verify placement. All icons are visible."); return
                }
                // A held mouse prevents a Command-drag. Wait for the user's
                // gesture to finish instead of consuming the retry budget.
                if !dragInputIsIdle() { continue }
                if !left && !origins.contains(where: { $0.owner == owner && $0.window == id }) {
                    // Only repair live, identified arrivals. Never record the
                    // wrong side of the divider as their original position.
                    let arrivalsOnLeft = leftArrivals(bar, boundary:boundary)
                    switch arrivals.repair(id, folded:folded, divider:boundary.frame, left:arrivalsOnLeft) {
                    case .shiftDivider(let target):
                        if let anchor = bar.first(where: { $0.id == target }) {
                            _ = await drag(boundary, beside:anchor, left:true, dividerID:dividerID)
                        }
                        continue
                    case .reveal:
                        let firstVisible = bar.first {
                            $0.visible && $0.frame.minX >= boundary.frame.maxX - 1 &&
                            $0.frame.minX < handle.frame.minX && $0.key != nil
                        }
                        await restore(item,in:all,fallback:firstVisible ?? handle)
                        continue
                    case nil:
                        if !reset { reset = true; attempted.removeAll(); resetDivider(); continue }
                        recover("Could not move \(item.name) to the visible side.", transientLayout:true); return
                    }
                }
                if !attempted.insert(id).inserted {
                    if left {
                        if let source = bypassSource(for:item, boundary:boundary,
                                                     rows:bar + [handle], state:&bypass) {
                            attempted.remove(id)
                            _ = await drag(source, beside:item, left:false, dividerID:dividerID)
                            try? await Task.sleep(for:.milliseconds(280))
                            continue
                        }
                        if retrying.insert(id).inserted {
                            attempted.remove(id)
                            _ = await drag(item,beside:handle,left:true)
                            try? await Task.sleep(for:.milliseconds(280))
                            continue
                        }
                    }
                    if left {
                        skipped.insert(id)
                        message = "\(item.name) could not be moved and remains visible."
                        origins.removeAll { $0.window == id && $0.owner == owner }
                        continue
                    }
                    if !reset { reset = true; attempted.removeAll(); resetDivider(); continue }
                    recover("Could not restore an icon. All icons are visible.", transientLayout:true); return
                }
                if !left {
                    await restore(item,in:all,fallback:handle)
                    if generation == token, Item.bar().contains(where: { $0.id == id && $0.visible }) {
                        origins.removeAll { $0.window == id && $0.owner == owner }
                    }
                    continue
                }
                remember(item, owner:owner, in:all)
                let first = bar.first { $0.frame.maxX <= boundary.frame.minX && $0.key != nil }
                let destination = retrying.contains(id) ? (first ?? boundary) : boundary
                let moved = await drag(item,beside:destination,left:true)
                if !moved && generation == token {
                    // A held mouse or an unresponsive owner should not reveal other icons.
                    if !ZenPermissions.live.isTrusted { recover("Check Accessibility access for BarZen."); return }
                    try? await Task.sleep(for:.milliseconds(300))
                }
            }
        }
    }

    func open(_ id: UInt32, right: Bool = false) {
        guard !busy, !activeMenu, canManage,
              let original = Item.bar().first(where: { $0.id == id }), let key = original.key,
              hidden[key] != nil else { return }
        activeMenu = true
        closePanel()
        let token = generation
        schedule { [self] in
            defer { if generation == token { activeMenu = false } }
            guard await waitForInput(token) else { return }
            let all = Item.bar()
            guard generation == token,
                  let item = all.first(where: { $0.id == id && $0.pid == original.pid && $0.key == key }),
                  let handle = all.first(where: { $0.id == buttonID && $0.visible }) else { return }
            let borrowed = folded && !item.visible
            if !item.visible {
                guard await drag(item, beside:handle, left:true) else { return }
            }
            if let target = await settled(item, visible:true, token:token) {
                let before = target.openWindows()
                let pressed = !right && target.pressAccessible()
                if pressed || target.press(right:right) {
                    await waitForClose(target, before:before, token:token)
                } else {
                    message = "Could not open the menu. Try again."
                }
            } else if generation == token {
                message = "There is no room to show the icon."
            }
            guard generation == token, borrowed, folded else { return }
            guard await waitForInput(token) else { return }
            let rows = Item.bar()
            guard let source = rows.first(where: { $0.id == id && $0.pid == original.pid && $0.key == key }) else { return }
            if let divider = rows.first(where: { $0.id == dividerID }) {
                if source.frame.maxX <= divider.frame.minX { return }
                if await drag(source, beside:divider, left:true),
                   await settled(source, visible:false, token:token) != nil { return }
            }
            if generation == token {
                retryAfter = ProcessInfo.processInfo.systemUptime + 3
                message = "\(source.name) remains in the menu bar."
            }
        }
    }

    private func settled(_ item:Item, visible:Bool, token:Int) async -> Item? {
        for _ in 0..<12 {
            guard generation == token else { return nil }
            let rows = Item.bar()
            guard let live = rows.first(where:{ $0.id == item.id && $0.pid == item.pid && $0.key == item.key }) else { return nil }
            if live.visible == visible {
                if visible && screenContains(live.point) { return live }
                if !visible, let boundary = rows.first(where:{ $0.id == dividerID }),
                   live.frame.maxX <= boundary.frame.minX { return live }
            }
            try? await Task.sleep(for:.milliseconds(25))
        }
        return nil
    }

    private func screenContains(_ point: CGPoint) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY else { return false }
        return NSScreen.screens.contains { $0.frame.contains(CGPoint(x:point.x,y:top-point.y)) }
    }

    private func waitForClose(_ target:Item, before:Set<UInt32>, token:Int) async {
        let start = ProcessInfo.processInfo.systemUptime
        var state = MenuLifetime()
        while generation == token && target.app?.isTerminated == false {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let visible = !target.openWindows().subtracting(before).isEmpty
            if state.shouldReturn(visible:visible, elapsed:elapsed) { return }
            // A long-lived floating window should not lock out the switcher forever.
            if elapsed >= 120 { return }
            try? await Task.sleep(for:.milliseconds(elapsed < 10 ? 55 : 150))
        }
    }
}
