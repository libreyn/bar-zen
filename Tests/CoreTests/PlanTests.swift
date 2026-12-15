import XCTest
import Policy

final class PlanTests: XCTestCase {
    let left = Slot(1, "app", left:true)
    let right = Slot(2, "app", left:false)
    let system = Slot(3, nil, left:true)

    func testMoveEverySiblingBeforeFolding() {
        XCTAssertEqual(plan([left,right],hiding:["app"]),.move(2,left:true))
        XCTAssertEqual(plan([left, Slot(2,"app",left:true)],hiding:["app"]),.collapse)
    }
    func testClear() {
        XCTAssertEqual(plan([left],hiding:[]),.move(1,left:false))
        XCTAssertEqual(plan([right],hiding:[]),.expand)
    }
    func testQuit() { XCTAssertEqual(plan([],hiding:["app"]),.expand) }
    func testUnknownBlocksFold() { XCTAssertEqual(plan([left,system],hiding:["app"]),.stop) }
    func testRestoreFirst() {
        XCTAssertEqual(plan([Slot(5,"keep",left:true),right],hiding:["app"]),.move(5,left:false))
    }
    func testReorder() {
        let a = ["A","B","C"]
        XCTAssertEqual(reordered(a,moving:"A",onto:"C"),["B","C","A"])
        XCTAssertEqual(reordered(a,moving:"C",onto:"A"),["C","A","B"])
        XCTAssertEqual(reordered(a,moving:"external",onto:"A"),a)
    }
}

extension PlanTests {
    func testSlowOpeningAndNoMenu() {
        var state = MenuLifetime()
        XCTAssertFalse(state.shouldReturn(visible:false, elapsed:0.7))
        XCTAssertTrue(state.shouldReturn(visible:false, elapsed:1.3))
    }
    func testSubmenuAndLongMenu() {
        var state = MenuLifetime()
        XCTAssertFalse(state.shouldReturn(visible:true, elapsed:0.1))
        XCTAssertFalse(state.shouldReturn(visible:false, elapsed:0.2))
        XCTAssertFalse(state.shouldReturn(visible:true, elapsed:100))
        XCTAssertFalse(state.shouldReturn(visible:false, elapsed:101))
        XCTAssertTrue(state.shouldReturn(visible:false, elapsed:101.05))
    }
}

extension PlanTests {
    func testIdleControlCenterWindowDoesNotBlockMixedSelection() {
        let idle = CGRect(x:907,y:0,width:48,height:37)
        let placed = [CGRect(x:894,y:0,width:37,height:37), CGRect(x:931,y:0,width:37,height:37)]
        func ignored(_ owner:String = "com.apple.controlcenter",visible:Bool = false,
                     identified:Bool = false,frame:CGRect? = nil) -> Bool {
            isIdleModule(owner:owner,visible:visible,identified:identified,frame:frame ?? idle,placed:placed)
        }
        XCTAssertTrue(ignored())
        XCTAssertFalse(ignored(visible:true))
        XCTAssertFalse(ignored(identified:true))
        XCTAssertFalse(ignored("third.party"))
        XCTAssertFalse(ignored(frame:CGRect(x:968,y:0,width:48,height:37)))
        XCTAssertFalse(ignored(frame:CGRect(x:907,y:40,width:48,height:37)))
    }
}

extension PlanTests {
    func testTransientIdentityLossDuringPlacement() {
        var check = PlacementCheck()
        let unknown = plan([system],hiding:["app"])
        XCTAssertNil(check.confirmed(unknown))
        XCTAssertNil(check.confirmed(unknown))
        XCTAssertEqual(check.confirmed(plan([left],hiding:["app"])),.collapse)
        for _ in 0..<4 { XCTAssertNil(check.confirmed(unknown)) }
        XCTAssertEqual(check.confirmed(unknown),.stop)
    }

    func testRetryUsesFreshPlacement() {
        var check = PlacementCheck()
        XCTAssertNil(check.confirmed(.stop))
        XCTAssertEqual(check.confirmed(plan([right],hiding:["app"])),.move(2,left:true))
    }
}
