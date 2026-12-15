import XCTest
import Policy

final class LayoutTests: XCTestCase {
    func testRelaunchAndMissingOwners() {
        let order = mergedOrder(["b","closed","a"],live:["a","b","c","c"])
        XCTAssertEqual(order,["b","closed","a","c"])
        XCTAssertEqual(mergedOrder(order,live:["closed","b"]),order)
        XCTAssertEqual(placedOrder(order,moving:"a",onto:nil),["b","closed","c","a"])
        XCTAssertEqual(placedOrder(order,moving:"c",onto:"b"),["c","b","closed","a"])
    }
    func testAllPermutationsAroundHandle() {
        let desired:[UInt32] = [1,2,3,4]
        func check(_ prefix:[UInt32], _ rest:[UInt32]) {
            if !rest.isEmpty {
                for id in rest { check(prefix+[id],rest.filter{$0 != id}) }
                return
            }
            var live = prefix
            for _ in 0..<10 {
                guard let move = nextMove(live,desired:desired,handle:3) else { break }
                XCTAssertNotEqual(move.source,3)
                live.removeAll{$0 == move.source}
                live.insert(move.source,at:live.firstIndex(of:move.target)! + (move.left ? 0:1))
            }
            XCTAssertEqual(live,desired)
        }
        check([],desired)
    }
    func testUnavailableAndUnmanagedItems() {
        XCTAssertNil(nextMove([2,99,1],desired:[2,3,1],handle:3))
    }
    func testFailedMoveDoesNotCancelOthers() {
        let slots = [Slot(1,"a",left:false),Slot(2,"b",left:false)]
        XCTAssertEqual(plan(effectiveSlots(slots,skipping:[1]),hiding:["a","b"]),.move(2,left:true))
        XCTAssertEqual(plan(effectiveSlots([Slot(1,nil,left:true)],skipping:[1]),hiding:[]),.stop)
    }
}
