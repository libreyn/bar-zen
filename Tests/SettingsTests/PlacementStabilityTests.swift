import AppKit
import Policy
import XCTest
import ZenCompatibility
import ZenSystem
@testable import BarModule

final class PlacementStabilityTests: XCTestCase {
    private let missed = HiddenRetry.Candidate(id: 1, owner: "a", pid: 42,
        frame: CGRect(x: 120, y: 0, width: 20, height: 24),
        divider: CGRect(x: -900, y: 0, width: 1020, height: 24))

    func testInterruptedLaunchRecoversWithoutUnskippingSiblingOrReordering() {
        var retry = HiddenRetry()
        let slots = [Slot(2,"a",left:true), Slot(1,"a",left:false), Slot(3,"b",left:false)]
        var skipped: Set<UInt32> = [1,3]
        XCTAssertEqual(plan(effectiveSlots(slots, skipping:skipped), hiding:["a"]), .collapse)
        XCTAssertNil(retry.next([missed]))
        let id = retry.next([missed])
        XCTAssertEqual(id, 1)
        if let id { skipped.remove(id) }
        XCTAssertEqual(skipped, [3])
        XCTAssertEqual(plan(effectiveSlots(slots, skipping:skipped), hiding:["a"]), .move(1,left:true))
        retry.reconcile([:])
        XCTAssertNil(retry.next([missed]))
        XCTAssertEqual(retry.next([missed]), 1)
    }

    func testFailedRetryStopsAndKeepsManualRetryAvailable() {
        var retry = HiddenRetry()
        XCTAssertNil(retry.next([missed]))
        XCTAssertEqual(retry.next([missed]), 1)
        for _ in 0..<30 {
            retry.reconcile([1:"a"])
            XCTAssertNil(retry.next([missed]))
        }
        retry.reconcile([1:"different"])
        XCTAssertNil(retry.next([missed]))
        XCTAssertEqual(retry.next([missed]), 1)
    }

    func testUnstableWindowOrInterveningInputNeedsNewConfirmation() {
        var retry = HiddenRetry()
        for change in [
            HiddenRetry.Candidate(id: 1, owner:"b", pid:42, frame:missed.frame, divider:missed.divider),
            HiddenRetry.Candidate(id: 1, owner:"a", pid:43, frame:missed.frame, divider:missed.divider),
            HiddenRetry.Candidate(id: 1, owner:"a", pid:42, frame:missed.frame.offsetBy(dx:1,dy:0), divider:missed.divider),
            HiddenRetry.Candidate(id: 1, owner:"a", pid:42, frame:missed.frame, divider:missed.divider.offsetBy(dx:1,dy:0))
        ] {
            XCTAssertNil(retry.next([missed]))
            XCTAssertNil(retry.next([change]))
        }
        XCTAssertNil(retry.next([missed]))
        XCTAssertNil(retry.next([]))
        XCTAssertNil(retry.next([missed]))
        XCTAssertEqual(retry.next([missed]), 1)
    }

    @MainActor func testUpdateRequiresSettledFoldAndOrdinaryQuitStillRestores() {
        let services = ZenServices(previewLogin:.off, trusted:true, updates:.automatic)
        let model = Manager(preview:services, os:ZenOSVersion(15))
        model.folded = true
        XCTAssertFalse(model.canKeepGroupOnExit(restarting:false))
        XCTAssertTrue(model.canKeepGroupOnExit(restarting:true))
        model.busy = true
        XCTAssertFalse(model.canKeepGroupOnExit(restarting:true))
        model.busy = false
        model.activeMenu = true
        XCTAssertFalse(model.canKeepGroupOnExit(restarting:true))
        model.activeMenu = false
        model.failedOwners = [1:"a"]
        XCTAssertFalse(model.canKeepGroupOnExit(restarting:true))
        model.failedOwners = [:]
        model.paused = true
        XCTAssertFalse(model.canKeepGroupOnExit(restarting:true))
        model.paused = false
        model.trusted = false
        XCTAssertFalse(model.canKeepGroupOnExit(restarting:true))
    }

    func testStaleDividerCannotHideUnknownOrVisibleNeighborsOnUpdate() {
        let state = SavedLayout(hidden:["a":"First"], order:["a","b"], custom:true)
        let group = [Slot(1,"a",left:true),Slot(2,"b",left:false)]
        XCTAssertTrue(state.acceptsUpdateBoundary(group))
        XCTAssertFalse(state.acceptsUpdateBoundary(group + [Slot(3,nil,left:true)]))
        XCTAssertFalse(state.acceptsUpdateBoundary(group + [Slot(3,"b",left:true)]))
        XCTAssertFalse(state.matches(group, visible:[1,2], folded:true))
        XCTAssertTrue(state.matches(group, visible:[2], folded:true))
    }

    func testAutomaticPlacementWaitsLongerThanAnExplicitMenuRequest() {
        XCTAssertTrue(canStartDrag(buttonsDown:false, modifiersDown:false, idle:0.3))
        XCTAssertFalse(canStartDrag(buttonsDown:false, modifiersDown:false, idle:0.79, automatic:true))
        XCTAssertTrue(canStartDrag(buttonsDown:false, modifiersDown:false, idle:0.8, automatic:true))
        XCTAssertFalse(canStartDrag(buttonsDown:true, modifiersDown:false, idle:5, automatic:true))
        XCTAssertFalse(canStartDrag(buttonsDown:false, modifiersDown:true, idle:5, automatic:true))
    }

    func testOffscreenDragOnlyRestoresAnExactClampedPoint() {
        let screens = [CGRect(x:-1920,y:0,width:1920,height:1080), CGRect(x:0,y:0,width:1512,height:982)]
        let far = CGPoint(x:20000,y:20000)
        let edge = CGPoint(x:1511,y:981)
        XCTAssertTrue(shouldRestoreCursor(live:edge, synthetic:far, unchanged:true, displays:screens))
        XCTAssertFalse(shouldRestoreCursor(live:edge, synthetic:far, unchanged:false, displays:screens))
        XCTAssertFalse(shouldRestoreCursor(live:edge, synthetic:.zero, unchanged:true, displays:screens))
        XCTAssertFalse(shouldRestoreCursor(live:CGPoint(x:-1,y:700), synthetic:far, unchanged:true, displays:screens))
    }

    func testLatePressAfterWarpCannotBecomeTheReleaseOrigin() {
        let origin = CGPoint(x:315.5,y:340.5)
        let corner = CGPoint(x:1512 - 1.0/64, y:982 - 1.0/64)
        var sample = CursorGuard(origin:origin, synthetic:CGPoint(x:20000,y:20000), activity:3,
                                 displays:[CGRect(x:0,y:0,width:1512,height:982)])
        XCTAssertNil(sample.correction(at:origin, activity:3))
        XCTAssertEqual(sample.correction(at:corner, activity:3), origin)
        XCTAssertNil(sample.correction(at:CGPoint(x:315,y:340), activity:3))
        XCTAssertEqual(sample.correction(at:corner, activity:3), origin)
        XCTAssertNil(sample.correction(at:origin, activity:4))
        XCTAssertNil(sample.correction(at:corner, activity:4))
    }

    func testUnrelatedMotionPermanentlyEndsTheSample() {
        let target = CGPoint(x:400,y:18)
        var sample = CursorGuard(origin:.zero, synthetic:target, activity:10, displays:[])
        XCTAssertNil(sample.correction(at:CGPoint(x:180,y:70),activity:10))
        XCTAssertNil(sample.correction(at:target,activity:10))
    }

    func testNeverWarpOverPhysicalInputOrAnUnrelatedPoint() {
        let release = CGPoint(x:120, y:12)
        XCTAssertTrue(shouldRestoreCursor(live:release, synthetic:release, unchanged:true))
        XCTAssertFalse(shouldRestoreCursor(live:release, synthetic:release, unchanged:false))
        XCTAssertFalse(shouldRestoreCursor(live:CGPoint(x:119,y:14), synthetic:release, unchanged:true))
    }
}
