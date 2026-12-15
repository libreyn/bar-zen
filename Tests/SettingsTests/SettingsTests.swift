import ZenCompatibility
import SwiftUI
import XCTest
import ZenSnapshots
import ZenSystem
import ZenUI
@testable import BarModule

final class SettingsTests: XCTestCase {
    @MainActor func testMenuPolicyPreservesRecoveryAndRejectsUnknownSystems() {
        for major in [14, 15, 26, 27, 28] {
            let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
            let model = Manager(preview: services, os: ZenOSVersion(major, 1))
            let allowed = [15, 26].contains(major)
            XCTAssertEqual(model.supported, allowed)
            XCTAssertEqual(model.menuAccess, allowed ? .needsAccessibility : .unsupportedSystem)
            XCTAssertFalse(model.canManage)
            model.hidden = ["saved": "Saved icon"]
            XCTAssertEqual(model.showsHidingControls, allowed)
            if !allowed {
                model.paused = true
                model.resume()
                model.tick()
                model.refresh()
                XCTAssertTrue(model.paused)
                XCTAssertEqual(model.hidden, ["saved": "Saved icon"])
                XCTAssertTrue(model.tiles.isEmpty)
                model.closePanel = { XCTFail("Unsupported systems must not prompt for access") }
                model.permissions()
            }
            model.trusted = true
            XCTAssertEqual(model.canManage, allowed)
            model.emergencyAvailable = false
            XCTAssertFalse(model.canManage)
            model.emergencyAvailable = true
            model.trusted = false
            XCTAssertFalse(model.canManage)
        }
    }

    @MainActor
    func testSettingsInBothAppearances() throws {
        _ = NSApplication.shared
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("References")
        let record = ProcessInfo.processInfo.environment["ZEN_RECORD_SNAPSHOTS"] == "1"
        let services = ZenServices(previewLogin: .on, trusted: true, updates: .automatic)
        let model = Manager(preview: services)
        let samples = [("Wi-Fi", "wifi"), ("Battery", "battery.100"), ("Focus", "moon.fill"),
                       ("AirDrop", "airplayaudio"), ("Display", "display"), ("Sound", "speaker.wave.2")]
        model.tiles = samples.map { name, symbol in
            Tile(id: "com.apple.menuextra." + symbol, name: name,
                 icon: NSImage(systemSymbolName: symbol, accessibilityDescription: name)!, keys: [1])
        }
        for tile in model.tiles.suffix(3) { model.hidden[tile.id] = tile.name }
        for (tab, name) in [(ZenSection.primary, "layout"), (.system, "system")] {
            let view = BarSettings(model: model, initial: tab)
            try ZenSnapshot.verify(view, name: name, directory: directory, record: record)
        }
    }
}
