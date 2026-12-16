import XCTest
import Policy

final class ArrivalTests: XCTestCase {
    private let divider = CGRect(x: -2980, y: 0, width: 5016, height: 24)
    private let arrival = CGRect(x: -3310, y: 0, width: 38, height: 24)
    private var stack: [CGRect] {
        var x: CGFloat = -3272
        return [37, 38, 38, 32, 37, 38, 38, 34].map { width in
            defer { x += CGFloat(width) }
            return CGRect(x: x, y: 0, width: CGFloat(width), height: 24)
        }
    }

    func testNewAppBehindEightHiddenItemsNeedsNoDividerReset() {
        let newItem = Slot(8301, "new", left:true)
        let previous = (0..<8).map { Slot(UInt32($0), "saved", left:true) }
        let hiding: Set<String> = ["saved"]
        XCTAssertTrue(placementMismatch(newItem, visible:false, hiding:hiding, skipping:[]))
        XCTAssertEqual(plan([newItem] + previous, hiding:hiding), .move(8301, left:false))
        XCTAssertTrue(isAttachedToDivider(arrival, divider:divider, row:Array(stack.reversed())))
        let surfaced = Slot(newItem.id, newItem.owner, left:false)
        XCTAssertEqual(plan(previous + [surfaced], hiding:hiding), .collapse)
        XCTAssertEqual(plan(previous, hiding:hiding), .collapse)
    }

    func testSeveralArrivalsCanBeRevealedIndividually() {
        for count in 0...8 {
            let frame = CGRect(x: arrival.minX - CGFloat(38 * count), y: 0, width: 38, height: 24)
            let others = (0..<count).map { arrival.offsetBy(dx: CGFloat(-38 * $0), dy: 0) }
            XCTAssertTrue(isAttachedToDivider(frame, divider:divider, row:stack + others))
        }
        XCTAssertTrue(isAttachedToDivider(stack.last!, divider:divider, row:[]))
    }

    func testDetachedOrOverlappingWindowCannotTriggerDrag() {
        for index in stack.indices {
            var broken = stack
            broken.remove(at:index)
            XCTAssertFalse(isAttachedToDivider(arrival, divider:divider, row:broken))
        }
        for shift: CGFloat in [-10, 10, 300, 800] {
            XCTAssertFalse(isAttachedToDivider(arrival.offsetBy(dx:shift, dy:0), divider:divider, row:stack))
        }
        XCTAssertFalse(isAttachedToDivider(arrival, divider:divider, row:stack + [stack[1]]))
    }

    func testNeverBridgeTwoMenuBars() {
        XCTAssertFalse(isAttachedToDivider(arrival.offsetBy(dx:0,dy:1440), divider:divider, row:stack))
        let other = stack.map { $0.offsetBy(dx:0,dy:1440) }
        XCTAssertFalse(isAttachedToDivider(arrival, divider:divider, row:other))
        XCTAssertTrue(isAttachedToDivider(arrival, divider:divider, row:stack + other))
    }

    func testSlowLaunchHasIndependentBoundedRetries() {
        var check = ArrivalCheck()
        for id: UInt32 in [12, 13] {
            for _ in 0..<3 {
                XCTAssertTrue(check.canReveal(id, frame:arrival, divider:divider, row:stack))
                XCTAssertFalse(check.canReveal(id, frame:arrival, divider:divider, row:[]))
            }
            for _ in 0..<50 {
                XCTAssertFalse(check.canReveal(id, frame:arrival, divider:divider, row:stack))
            }
        }
    }

    func testUnknownIsNeverAutomaticallyMoved() {
        let unknown = Slot(8301, nil, left:true)
        XCTAssertEqual(plan([unknown], hiding:[]), .stop)
        XCTAssertFalse(placementMismatch(unknown, visible:false, hiding:[], skipping:[]))
    }
}

extension ArrivalTests {
    func testRepairWorksOutwardFromDividerAndChecksUnknownItemsFirst() {
        let first = Slot(1, "first", left:true)
        let second = Slot(2, "second", left:true)
        let saved = Slot(3, "saved", left:true)
        XCTAssertEqual(plan([first, second, saved], hiding:["saved"]), .move(2, left:false))
        XCTAssertEqual(plan([first, second, Slot(4, nil, left:true)], hiding:["saved"]), .stop)
    }
}

extension ArrivalTests {
    private var expanded: CGRect { CGRect(x:1735, y:0, width:17, height:24) }

    private func app(_ id: UInt32, _ x: CGFloat, visible: Bool = true, eligible: Bool = true) -> Arrival {
        Arrival(id, frame:CGRect(x:x, y:0, width:38, height:24), visible:visible, eligible:eligible)
    }

    func testExpandedLaunchWithTwoVisibleAppsAndTenHiddenTargets() {
        var check = ArrivalCheck()
        let apps = [app(1,1659), app(2,1697)]
        let owners = ["first", "second"]
        var slots = owners.enumerated().map { Slot(UInt32($0.offset + 1), $0.element, left:true) }
        let hiding = Set((3...12).map { "target.\($0)" })
        slots += (3...12).map { Slot(UInt32($0), "target.\($0)", left:false) }
        XCTAssertEqual(plan(slots, hiding:hiding), .move(2,left:false))
        XCTAssertEqual(check.repair(2, folded:false, divider:expanded, left:apps), .shiftDivider(before:1))
        // Replay the next scan after a successful divider drag.
        slots = slots.map { Slot($0.id, $0.owner, left:false) }
        for i in 2..<slots.count {
            XCTAssertEqual(plan(slots, hiding:hiding), .move(slots[i].id, left:true))
            slots[i] = Slot(slots[i].id, slots[i].owner, left:true)
        }
        XCTAssertEqual(plan(slots, hiding:hiding), .collapse)
        XCTAssertEqual(slots.filter { !$0.left }.compactMap(\.owner), owners)
    }

    func testFailedDividerMoveFallsBackAndEventuallyStops() {
        var check = ArrivalCheck()
        let apps = [app(1,1659), app(2,1697)]
        XCTAssertEqual(check.repair(2, folded:false, divider:expanded, left:apps), .shiftDivider(before:1))
        for _ in 0..<3 {
            XCTAssertEqual(check.repair(2, folded:false, divider:expanded, left:apps), .reveal)
        }
        for _ in 0..<100 {
            XCTAssertNil(check.repair(2, folded:false, divider:expanded, left:apps))
        }
        XCTAssertTrue(check.exhausted(2))
        XCTAssertEqual(check.repair(1, folded:false, divider:expanded, left:[app(1,1697)]), .reveal)
    }

    func testNeverShiftDividerOverSavedOrUnverifiedWindows() {
        var check = ArrivalCheck()
        let saved = app(2,1697, eligible:false)
        XCTAssertNil(check.repair(2, folded:false, divider:expanded, left:[saved]))
        XCTAssertEqual(check.repair(1, folded:false, divider:expanded, left:[app(1,1659),saved]), .reveal)
        XCTAssertEqual(check.repair(1, folded:false, divider:expanded,
                                    left:[app(2,1659,eligible:false), app(1,1697)]), .shiftDivider(before:1))
    }

    func testStaleGeometryAndVisibilityNeverSpendAttempts() {
        var check = ArrivalCheck()
        let live = app(1,1697)
        for _ in 0..<20 {
            XCTAssertNil(check.repair(1, folded:true, divider:expanded, left:[live]))
            XCTAssertNil(check.repair(1, folded:false, divider:expanded, left:[app(1,1697,visible:false)]))
            XCTAssertNil(check.repair(1, folded:false, divider:expanded, left:[app(1,1670)]))
            XCTAssertNil(check.repair(1, folded:false, divider:expanded, left:[app(2,1697),live]))
        }
        XCTAssertEqual(check.repair(1, folded:false, divider:expanded, left:[live]), .shiftDivider(before:1))
    }

    func testFoldedArrivalNeverDragsDivider() {
        var check = ArrivalCheck()
        let newIcon = Arrival(1, frame:arrival, visible:false, eligible:true)
        let previous = stack.enumerated().map {
            Arrival(UInt32($0.offset + 2), frame:$0.element, visible:false, eligible:false)
        }
        XCTAssertEqual(check.repair(1, folded:true, divider:divider, left:[newIcon] + previous), .reveal)
    }

    func testActiveInputBlocksNewDrags() {
        for button in [false,true] {
            for modifier in [false,true] {
                XCTAssertFalse(canStartDrag(buttonsDown:button, modifiersDown:modifier, idle:0.19))
                XCTAssertEqual(canStartDrag(buttonsDown:button, modifiersDown:modifier, idle:0.25),
                               !button && !modifier)
            }
        }
    }

    func testDisplayRecoveryRequiresTwoVerifiedScansAndNeverAcceptsUnknowns() {
        let live = Slot(1,"new",left:true)
        var recovery = LayoutRecovery()
        recovery.interrupted()
        XCTAssertFalse(recovery.ready([live], hiding:[], repairable:[1]))
        XCTAssertFalse(recovery.ready([live], hiding:[]))
        for _ in 0..<5 {
            XCTAssertFalse(recovery.ready([Slot(1,nil,left:true)], hiding:[], repairable:[1]))
        }
        XCTAssertFalse(recovery.ready([live], hiding:[], repairable:[1]))
        XCTAssertTrue(recovery.ready([live], hiding:[], repairable:[1]))
    }
}
