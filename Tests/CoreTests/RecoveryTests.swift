import XCTest
import Policy

final class RecoveryTests: XCTestCase {
    private let hidden: Set<String> = ["com.openai.codex"]
    private let clipboard = Slot(7861, "com.thezensuite.CmdVZen", left: false)
    private let chat = Slot(1564, "com.openai.codex", left: false)

    func testChatGPTBehindClipboardZen() {
        var recovery = Bypass()
        XCTAssertEqual(recovery.next(target: chat.id, divider: 7906, between: [clipboard], hiding: hidden), clipboard.id)
        XCTAssertEqual(recovery.next(target: chat.id, divider: 7906, between: [], hiding: hidden), 7906)
        XCTAssertNil(recovery.next(target: chat.id, divider: 7906, between: [], hiding: hidden))
    }

    func testRefusedMoveCannotLoop() {
        var recovery = Bypass()
        XCTAssertEqual(recovery.next(target: chat.id, divider: 1, between: [clipboard], hiding: hidden), clipboard.id)
        for _ in 0..<100 {
            XCTAssertNil(recovery.next(target: chat.id, divider: 1, between: [clipboard], hiding: hidden))
        }
    }

    func testNeverCrossProtectedOrUnidentifiedItems() {
        for key: String? in [nil,"com.apple.menuextra.airdrop","com.openai.codex"] {
            var recovery = Bypass()
            let barrier = Slot(9,key,left:false)
            XCTAssertNil(recovery.next(target: chat.id, divider: 1, between: [barrier,clipboard], hiding: hidden))
        }
    }

    func testVisibleOrderSurvivesBypass() {
        for n in 0...8 {
            var recovery = Bypass()
            let peers = (0..<n).map { Slot(UInt32($0+10),"app.\($0)",left:false) }
            var live = peers + [chat]
            for _ in 0..<n {
                let between = Array(live.prefix { $0.id != chat.id })
                let id = recovery.next(target:chat.id,divider:1,between:between,hiding:hidden)
                guard let i = live.firstIndex(where: { $0.id == id }) else { return XCTFail() }
                let moved = live.remove(at:i)
                live.insert(moved,at:i+1)
            }
            XCTAssertEqual(live, [chat]+peers)
        }
    }

    func testSameWindowReappearsWithoutRelaunch() {
        let before = Slot(chat.id,chat.owner,left:true)
        XCTAssertFalse(placementMismatch(before,visible:false,hiding:hidden,skipping:[]))
        XCTAssertTrue(placementMismatch(before,visible:true,hiding:hidden,skipping:[]))
        XCTAssertTrue(placementMismatch(chat,visible:true,hiding:hidden,skipping:[]))
        XCTAssertFalse(placementMismatch(chat,visible:true,hiding:hidden,skipping:[chat.id]))
        XCTAssertTrue(placementMismatch(before,visible:false,hiding:[],skipping:[chat.id]))
    }
}
