import XCTest
import ZenModule
import ZenSystem
import BarModule

final class ModuleTests: XCTestCase {
    @MainActor func testInertRegistration() async throws {
        let module = BarModule()
        let services = ZenServices(previewLogin: .off, trusted: false, updates: .unavailable)
        let host = try ZenModuleHost(modules: [module], services: services)
        XCTAssertEqual(module.id, "com.thezensuite.BarZen")
        XCTAssertEqual(module.name, "BarZen")
        XCTAssertFalse(host.isEnabled(module.id))
        XCTAssertNil(host.settingsView(for: module.id))
        try await host.disable(module.id)
        await host.shutdown()
    }
}
