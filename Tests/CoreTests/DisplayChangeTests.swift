import XCTest
import Policy

final class DisplayChangeTests: XCTestCase {
    // After switching from a smaller built-in display to a 2560-point
    // external display, Quartz kept three unused windows at their old x values.
    private let stale: [UInt32: CGRect] = [
        1897: CGRect(x: 907, y: 0, width: 48, height: 24),
        4004: CGRect(x: 1004, y: 0, width: 38, height: 24),
        1183: CGRect(x: 1075, y: 0, width: 38, height: 24)
    ]
    private let divider = CGRect(x: 1727, y: 0, width: 17, height: 24)
    private let live: [UInt32: CGRect] = [
        825: CGRect(x: 1744, y: 0, width: 37, height: 24),
        827: CGRect(x: 1889, y: 0, width: 37, height: 24),
        826: CGRect(x: 2116, y: 0, width: 34, height: 24),
        824: CGRect(x: 2194, y: 0, width: 71, height: 24),
        823: CGRect(x: 2265, y: 0, width: 38, height: 24),
        822: CGRect(x: 2335, y: 0, width: 34, height: 24),
        821: CGRect(x: 2400, y: 0, width: 160, height: 24)
    ]
    private var buttons: [CGRect] {
        live.values.map { $0.insetBy(dx: 8, dy: 1) }
    }

    func testDetachedWindowsDoNotPauseHidingOnLargerDisplay() {
        let placed = [divider] + live.values
        let detached = ignored()
        XCTAssertEqual(detached, Set(stale.keys))
        let slots = stale.filter { !detached.contains($0.key) }.compactMap { id, frame -> Slot? in
            guard !isIdleModule(owner: "com.apple.controlcenter", visible: false,
                                identified: false, frame: frame, placed: placed) else { return nil }
            return Slot(id, nil, left: true)
        }
        let hidden = Slot(825, "com.apple.menuextra.screen-mirroring", left: false)
        XCTAssertEqual(plan(slots + [hidden], hiding: [hidden.owner!]), .move(825, left: true))
    }
}

extension DisplayChangeTests {
    private func ignored(adding more: [UInt32:CGRect] = [:], visible: Set<UInt32>? = nil,
                         buttons supplied: [CGRect?]? = nil, placed: [CGRect]? = nil) -> Set<UInt32> {
        let frames = live.merging(stale) { first, _ in first }.merging(more) { _, next in next }
        return SystemExtra.detachedWindows(frames: frames, visible: visible ?? Set(live.keys),
                                           buttons: supplied ?? buttons, placed: placed ?? [divider])
    }

    func testIncompleteOrMismatchedButtonScanIsNotEvidence() {
        XCTAssertTrue(ignored(buttons: []).isEmpty)
        XCTAssertTrue(ignored(buttons: buttons + [nil]).isEmpty)
        XCTAssertTrue(ignored(buttons: buttons + [CGRect.zero]).isEmpty)
        XCTAssertTrue(ignored(buttons: Array(buttons.dropFirst())).isEmpty)
        XCTAssertTrue(ignored(buttons: buttons + [buttons[0]]).isEmpty)
        XCTAssertTrue(ignored(visible: []).isEmpty)
        XCTAssertTrue(ignored(visible: Set(live.keys).union([1897])).isEmpty)
        XCTAssertTrue(ignored(buttons: buttons.map { $0.offsetBy(dx: 5, dy: 0) }).isEmpty)
    }

    func testOffscreenButtonWithAXMatchIsNotDiscarded() {
        let hits = ignored(buttons: buttons + [stale[1183]])
        XCTAssertFalse(hits.contains(1183))
        XCTAssertEqual(hits, [1897, 4004])
        // A genuine button farther left puts the other two inside the bar.
        XCTAssertTrue(ignored(buttons: buttons + [stale[1897]]).isEmpty)
    }

    func testAdjacentOrDifferentRowIsNotDiscarded() {
        let neighbor = CGRect(x: divider.minX - 39, y: 0, width: 38, height: 24)
        let other = CGRect(x: 190, y: 1440, width: 38, height: 24)
        XCTAssertEqual(ignored(adding: [11:neighbor, 12:other]), Set(stale.keys))
    }

    func testUnmatchedVisibleControlCenterIconStillBlocksCollapse() {
        let detached = ignored(visible: Set(live.keys).union([1897]))
        let slots = stale.keys.filter { !detached.contains($0) }.map { Slot($0,nil,left:true) }
        XCTAssertEqual(plan(slots, hiding: []), .stop)
    }

    func testOverlappingOffscreenCopyDoesNotDisplaceVisibleButton() {
        let copy = live[825]!
        XCTAssertFalse(ignored(adding: [10:copy]).contains(825))
        XCTAssertTrue(isIdleModule(owner:"com.apple.controlcenter", visible:false,
                                   identified:false, frame:copy, placed:[copy]))
    }
}

extension DisplayChangeTests {
    private var safe: [Slot] {
        [Slot(825, "screen", left: true), Slot(824, "battery", left: false)]
    }

    func testInterruptedLayoutWaitsForTwoConsecutiveSafeScans() {
        var recovery = LayoutRecovery()
        recovery.interrupted()
        let unknown = Slot(4004, nil, left: true)
        for _ in 0..<30 {
            XCTAssertFalse(recovery.ready([unknown] + safe, hiding: ["screen"]))
        }
        XCTAssertFalse(recovery.ready(safe, hiding: ["screen"]))
        XCTAssertFalse(recovery.ready(nil, hiding: ["screen"]))
        XCTAssertFalse(recovery.ready(safe, hiding: ["screen"]))
        XCTAssertTrue(recovery.ready(safe, hiding: ["screen"]))
        XCTAssertFalse(recovery.ready(safe, hiding: ["screen"]))
    }

    func testRecoveryDoesNotConsumeUnmanagedNeighbor() {
        var recovery = LayoutRecovery()
        recovery.interrupted()
        for _ in 0..<5 {
            XCTAssertFalse(recovery.ready(safe, hiding: []))
            XCTAssertFalse(recovery.ready([], hiding: []))
            XCTAssertFalse(recovery.ready(nil, hiding: []))
        }
        XCTAssertTrue(recovery.waiting)
    }

    func testRepeatedFailureCannotContinuouslyUnfold() {
        var recovery = LayoutRecovery()
        var retries = 0
        for _ in 0..<50 {
            recovery.interrupted()
            for _ in 0..<3 where recovery.ready(safe, hiding: ["screen"]) { retries += 1 }
        }
        XCTAssertEqual(retries, 2)
        XCTAssertFalse(recovery.waiting)
    }

    func testExplicitPauseDoesNotAutomaticallyResume() {
        var recovery = LayoutRecovery()
        for _ in 0..<30 { XCTAssertFalse(recovery.ready(safe, hiding: ["screen"])) }
    }

    func testChangingPositionsRestartStabilityCheck() {
        var recovery = LayoutRecovery()
        recovery.interrupted()
        for i in 0..<30 {
            let slot = Slot(825, "screen", left: i.isMultiple(of:2))
            XCTAssertFalse(recovery.ready([slot], hiding: ["screen"]))
        }
    }
}
