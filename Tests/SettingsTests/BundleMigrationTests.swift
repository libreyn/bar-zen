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
        XCTAssertEqual(defaults.dictionary(forKey: "hidden")?["com.thezensuite.AltTabZen"] as? String, "AltTabZen")
        XCTAssertEqual(defaults.stringArray(forKey: "order"),
                       ["a", "io.github.chanjeon-dev.AltTabZen", "com.thezensuite.AltTabZen", "b"])
        XCTAssertNil(defaults.object(forKey: "unrelated"))
        defaults.removeObject(forKey: "paused")
        BundleMigration.run(defaults: defaults, source: source, target: target)
        XCTAssertNil(defaults.object(forKey: "paused"))
        XCTAssertEqual(defaults.persistentDomain(forName: source)?["paused"] as? Bool, true)
    }
}
