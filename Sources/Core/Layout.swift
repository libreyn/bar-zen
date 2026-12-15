// Persist stable owner IDs. Temporarily absent apps retain their slots.
public func mergedOrder(_ saved: [String], live: [String]) -> [String] {
    var seen = Set<String>()
    return (saved + live).filter { seen.insert($0).inserted }
}

public func placedOrder(_ ids: [String], moving source: String, onto target: String?) -> [String] {
    guard ids.contains(source), source != target else { return ids }
    if let target { return reordered(ids,moving:source,onto:target) }
    return ids.filter { $0 != source } + [source]
}

public struct LayoutMove: Equatable {
    public let source: UInt32
    public let target: UInt32
    public let left: Bool
}

// Resolve one inversion per fresh scan. Never drag the BarZen handle itself.
public func nextMove(_ live: [UInt32], desired: [UInt32], handle: UInt32) -> LayoutMove? {
    let active = Set(live)
    let expected = desired.filter(active.contains)
    let known = Set(expected)
    let current = live.filter(known.contains)
    for (actual,wanted) in zip(current,expected) where actual != wanted {
        if wanted == handle {
            return LayoutMove(source:actual,target:handle,left:false)
        }
        return LayoutMove(source:wanted,target:actual,left:true)
    }
    return nil
}

public func effectiveSlots(_ slots:[Slot], skipping:Set<UInt32>) -> [Slot] {
    // Never ignore an item already behind the divider.
    slots.filter { $0.left || !skipping.contains($0.id) }
}
