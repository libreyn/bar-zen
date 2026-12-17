import XCTest
import Policy

final class BarDisplayTests: XCTestCase {
    let laptop = BarDisplay(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                            right: CGRect(x: 800, y: 864, width: 640, height: 36), desktopTop: 900)
    let handle = CGRect(x: 1200, y: 0, width: 24, height: 36)

    func testRejectsNotchAndClippedItemsEvenIfCenterIsOnscreen() {
        for x in [-25, 0, 695, 790, 799, 1420, 1440] {
            XCTAssertFalse(laptop.canOpen(CGRect(x: x, y: 0, width: 24, height: 36), beside: handle))
        }
        for x in [800, 1080, 1416] {
            XCTAssertTrue(laptop.canOpen(CGRect(x: x, y: 0, width: 24, height: 36), beside: handle))
        }
    }

    func testSeparateScreenSharingMenuBarHeightIsNotAnActivationTarget() {
        let external = BarDisplay(frame: CGRect(x: -1920, y: -180, width: 1920, height: 1080),
                                  right: nil, desktopTop: 900)
        let item = CGRect(x: -90, y: 0, width: 24, height: 36)
        XCTAssertFalse(external.canOpen(item, beside: handle))
        XCTAssertFalse(laptop.canOpen(item, beside: handle))
        XCTAssertTrue(external.canOpen(item, beside: handle.offsetBy(dx: -1440, dy: 0)))
    }

    func testVerticalDesktopUsesQuartzCoordinatesAndRejectsOldRows() {
        let external = BarDisplay(frame: CGRect(x: 0, y: 900, width: 1440, height: 900),
                                  right: nil, desktopTop: 900)
        let item = CGRect(x: 1000, y: -900, width: 24, height: 36)
        XCTAssertFalse(external.canOpen(item, beside: handle))
        XCTAssertTrue(external.canOpen(item, beside: handle.offsetBy(dx: 0, dy: -900)))
        XCTAssertFalse(laptop.canOpen(item, beside: handle))
    }
}
