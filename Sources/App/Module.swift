import Foundation
import ZenModule
import ZenSystem

@MainActor
public struct BarModule: ZenModule {
    public let id = "com.thezensuite.BarZen"
    public let name = "BarZen"
    public let legacyIDs = [BundleMigration.previous]

    public init() {}

    public func makeSession(in context: ZenModuleContext) -> any ZenSession {
        if context.standalone && Bundle.main.bundleIdentifier == id {
            BundleMigration.run()
            context.defaults.synchronize()
        }
        return Controller(context: context)
    }
}
