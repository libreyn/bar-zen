import SwiftUI
import XCTest
import ZenSnapshots
import ZenSystem
import ZenUI
@testable import BarZen

final class SettingsTests: XCTestCase {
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
