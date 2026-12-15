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
