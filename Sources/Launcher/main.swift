import AppKit
import ZenModule
import BarModule

MainActor.assumeIsolated {
    if let bundle = Bundle.main.bundleIdentifier,
       let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
           .first(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
        running.activate(options: [])
        exit(0)
    }
    ZenApplication.run(BarModule())
}
