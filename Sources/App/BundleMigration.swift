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
        var changes = [String: Any]()
        if existing[marker] == nil, let old = defaults.persistentDomain(forName: source) {
            changes = importedValues(from: old, preserving: existing)
        }
        if let hidden = (changes["hidden"] ?? existing["hidden"]) as? [String: String] {
            let labels = currentLabels(hidden)
            if labels != hidden { changes["hidden"] = labels }
        }
        guard !changes.isEmpty else { return }
        defaults.setPersistentDomain(existing.merging(changes) { _, updated in updated }, forName: target)
    }

    private static func importedValues(from old: [String: Any], preserving existing: [String: Any]) -> [String: Any] {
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
        return result
    }

    // Keep both persisted keys, but present only one tile for an imported pair
    // until both versions are actually running.
    static func dormantAliases(hidden: [String: String], live: Set<String>) -> [String: String] {
        var result = [String: String]()
        let labels = currentLabels(hidden)
        for (old, new) in aliases where labels[old] == labels[new] {
            if !live.contains(old) { result[old] = new }
            else if !live.contains(new) { result[new] = old }
        }
        return result
    }

    // Both bundle generations keep their shipped IDs. Only exact historical
    // defaults are eligible for a rename, including in offline layout copies.
    static func currentLabels(_ hidden: [String: String]) -> [String: String] {
        var labels = hidden
        for (id, label) in hidden {
            labels[id] = displayName(for: id, live: nil, saved: label)
        }
        return labels
    }

    static func displayName(for id: String, live: String?, saved: String?) -> String {
        guard let rename = names[aliases[id] ?? id] else { return live ?? saved ?? id }
        let label = saved ?? live ?? rename.current
        return label == rename.previous ? rename.current : label
    }

    private static let names: [String: (previous: String, current: String)] = [
        "com.thezensuite.AltTabZen": ("AltTabZen", "SwitchZen"),
        "com.thezensuite.CmdVZen": ("CmdVZen", "ClipboardZen")
    ]

    // Users can update the three utilities independently.
    private static let aliases = [
        "io.github.chanjeon-dev.AltTabZen": "com.thezensuite.AltTabZen",
        "dev.chanjeon.CmdVZen": "com.thezensuite.CmdVZen"
    ]
}
