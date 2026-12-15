import XCTest
import Policy

final class SystemExtraTests: XCTestCase {
    func testNewModuleNeedsNoCatalogEntry() {
        let key = "com.apple.menuextra.new-module"
        let item = SystemExtra(identifier:key,label:"New module, On")
        XCTAssertEqual(item?.key,key)
        XCTAssertEqual(item?.name,"New module")
        XCTAssertEqual(SystemExtra(identifier:key,label:nil)?.name,"new-module")
    }

    func testLocalizedLabelSeparatorsPreserveModuleIdentity() {
        let key = "com.apple.menuextra.new-module"
        let fullwidthComma = "\u{FF0C}"
        for separator in [",", fullwidthComma, "\n"] {
            let item = SystemExtra(identifier: key, label: "New module " + separator + " Off")
            XCTAssertEqual(item?.key, key)
            XCTAssertEqual(item?.name, "New module")
        }
    }

    func testReservedAndMissingIdentifiers() {
        for id in ["", "other", "com.apple.menuextra.", "com.apple.menuextra.clock",
                   "com.apple.menuextra.controlcenter","com.apple.menuextra.AudioVideoModule"] {
            XCTAssertNil(SystemExtra(identifier:id,label:"Example"))
        }
    }

    func testPaddedButtonAndNeighbors() {
        let window = CGRect(x:-3000,y:0,width:76,height:37)
        XCTAssertTrue(SystemExtra.matches(CGRect(x:-2992,y:7.5,width:59.5,height:22),window))
        XCTAssertFalse(SystemExtra.matches(CGRect(x:-2916,y:7.5,width:22,height:22),window))
        XCTAssertFalse(SystemExtra.matches(.zero,.zero))
    }

    func testIndividualSelectionWithinOneProcess() {
        let battery = "com.apple.menuextra.battery"
        let wifi = "com.apple.menuextra.wifi"
        XCTAssertEqual(plan([Slot(1,wifi,left:false),Slot(2,battery,left:false)],hiding:[battery]),.move(2,left:true))
    }
}
