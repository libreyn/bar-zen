import Foundation

enum BundleMigration {
    static let current = "com.thezensuite.BarZen"
    static let previous = "io.github.chanjeon-dev.BarZen"
    private static let marker = "zenSuitePreferencesImported"
    private static let keys = [
        "size", "customLayout", "order", "hidden",
        "paused", "unclean", "origins", "welcomed",
        "NSStatusItem Preferred Position BarZen", "SUEnableAutomaticChecks", "SUAutomaticallyUpdate", "SUSendProfileInfo"
    ]

    static func run(defaults: UserDefaults = .standard, source: String = previous, target: String = current) {
        let existing = defaults.persistentDomain(forName: target) ?? [:]
        guard existing[marker] == nil, let old = defaults.persistentDomain(forName: source) else { return }
        var result = [String: Any]()
        for key in keys where existing[key] == nil {
            result[key] = old[key]
        }
        if var hidden = result["hidden"] as? [String: String] {
            for (legacy, updated) in aliases where hidden[updated] == nil {
                hidden[updated] = hidden[legacy]
            }
            result["hidden"] = hidden
        }
        if let order = result["order"] as? [String] {
            result["order"] = order.flatMap { id -> [String] in
                guard let updated = aliases[id], !order.contains(updated) else { return [id] }
                return [id, updated]
            }
        }
        result[marker] = true
        defaults.setPersistentDomain(existing.merging(result) { current, _ in current }, forName: target)
    }

    // Keep both persisted keys, but present only one tile for an imported pair
    // until both versions are actually running.
    static func dormantAliases(hidden: [String: String], live: Set<String>) -> [String: String] {
        var result = [String: String]()
        for (old, new) in aliases where hidden[old] == hidden[new] {
            if !live.contains(old) { result[old] = new }
            else if !live.contains(new) { result[new] = old }
        }
        return result
    }

    // Users can update the three utilities independently.
    private static let aliases = [
        "io.github.chanjeon-dev.AltTabZen": "com.thezensuite.AltTabZen",
        "dev.chanjeon.CmdVZen": "com.thezensuite.CmdVZen"
    ]
}
