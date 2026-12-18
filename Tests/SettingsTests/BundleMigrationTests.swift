import XCTest
@testable import BarModule

final class BundleMigrationTests: XCTestCase {
    func testImportIsScopedAndDoesNotUndoUserChanges() throws {
        let source = UUID().uuidString
        let target = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: target))
        defer {
            defaults.removePersistentDomain(forName: source)
            defaults.removePersistentDomain(forName: target)
        }
        BundleMigration.run(defaults: defaults, source: source, target: target)
        XCTAssertNil(defaults.object(forKey: "paused"))
        defaults.setPersistentDomain(["paused": true, "customLayout": true, "unrelated": "skip",
                                      "hidden": ["io.github.chanjeon-dev.AltTabZen": "AltTabZen"],
                                      "order": ["a", "io.github.chanjeon-dev.AltTabZen", "b"],
                                      "SUEnableAutomaticChecks": false], forName: source)
        defaults.set(false, forKey: "customLayout")
        BundleMigration.run(defaults: defaults, source: source, target: target)
        XCTAssertTrue(defaults.bool(forKey: "paused"))
        XCTAssertFalse(defaults.bool(forKey: "customLayout"))
        XCTAssertEqual(defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool, false)
        XCTAssertEqual(defaults.dictionary(forKey: "hidden")?["com.thezensuite.AltTabZen"] as? String, "SwitchZen")
        XCTAssertEqual(defaults.stringArray(forKey: "order"),
                       ["a", "io.github.chanjeon-dev.AltTabZen", "com.thezensuite.AltTabZen", "b"])
        XCTAssertNil(defaults.object(forKey: "unrelated"))
        defaults.removeObject(forKey: "paused")
        BundleMigration.run(defaults: defaults, source: source, target: target)
        XCTAssertNil(defaults.object(forKey: "paused"))
        XCTAssertEqual(defaults.persistentDomain(forName: source)?["paused"] as? Bool, true)
    }

    func testRenamesKnownDefaultsAfterImportAndKeepsVerifiedLayoutEquivalent() throws {
        let target = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: target))
        defer { defaults.removePersistentDomain(forName: target) }
        let previous = ["io.github.chanjeon-dev.AltTabZen": "AltTabZen",
                        "com.thezensuite.AltTabZen": "AltTabZen",
                        "dev.chanjeon.CmdVZen": "CmdVZen",
                        "com.thezensuite.CmdVZen": "CmdVZen",
                        "unrelated": "CmdVZen"]
        let expected = ["io.github.chanjeon-dev.AltTabZen": "SwitchZen",
                        "com.thezensuite.AltTabZen": "SwitchZen",
                        "dev.chanjeon.CmdVZen": "ClipboardZen",
                        "com.thezensuite.CmdVZen": "ClipboardZen",
                        "unrelated": "CmdVZen"]
        let order = previous.keys.sorted()
        let backup = try JSONEncoder().encode(SavedLayout(hidden: previous, order: order, custom: true))
        defaults.setPersistentDomain(["hidden": previous, "order": order, "verifiedLayout": backup,
                                      "zenSuitePreferencesImported": true, "paused": true], forName: target)
        for _ in 0..<2 {
            BundleMigration.run(defaults: defaults, source: UUID().uuidString, target: target)
            XCTAssertEqual(defaults.dictionary(forKey: "hidden") as? [String: String], expected)
            XCTAssertEqual(defaults.stringArray(forKey: "order"), order)
            XCTAssertTrue(defaults.bool(forKey: "paused"))
            XCTAssertEqual(defaults.data(forKey: "verifiedLayout"), backup)
            XCTAssertEqual(SavedLayout.load(defaults), SavedLayout(hidden: expected, order: order, custom: true))
        }
    }

    func testCustomNamesSurviveRunningAndOfflineSiblings() {
        let legacy = "dev.chanjeon.CmdVZen"
        let current = "com.thezensuite.CmdVZen"
        let custom = "Work clipboard"
        XCTAssertEqual(BundleMigration.displayName(for: legacy, live: "CmdVZen", saved: nil), "ClipboardZen")
        XCTAssertEqual(BundleMigration.displayName(for: current, live: "ClipboardZen", saved: custom), custom)
        XCTAssertEqual(BundleMigration.currentLabels([legacy: custom, current: "CmdVZen copy"]),
                       [legacy: custom, current: "CmdVZen copy"])
        let aliases = BundleMigration.dormantAliases(hidden: [legacy: custom, current: "ClipboardZen"],
                                                     live: [current])
        XCTAssertNil(aliases[legacy])
        XCTAssertEqual(BundleMigration.displayName(for: "third.party", live: "New", saved: "Old"), "New")
    }
}
