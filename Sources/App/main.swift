import ZenCompatibility
import ZenUI
import ZenSystem
import AppKit
import SwiftUI
import Carbon.HIToolbox

private func emergency(_:EventHandlerCallRef?, event:EventRef?, context:UnsafeMutableRawPointer?) -> OSStatus {
    guard ZenShortcut.pressedID(event, signature: 0x425A454E) == 1 else {
        return OSStatus(eventNotHandledErr)
    }
    DispatchQueue.main.async { (NSApp.delegate as? Controller)?.model.recover() }
    return noErr
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Manager()
    let panel = ZenPanel()
    private var settingsWindow: NSWindow?
    var hotkey: ZenShortcut?
    var click: Any?
    var escape: Any?
    var timer: Timer?
    var sizing: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification:Notification) {
        model.services.start()
        panel.delegate = self
        model.closePanel = { [weak self] in self?.dismiss() }
        ZenStatusMenu.configure(model.button, product: "BarZen", fallback: "menubar.rectangle",
                                target: self, action: #selector(toggle))
        var type = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        if model.supported, InstallEventHandler(GetApplicationEventTarget(), emergency, 1, &type, nil, nil) == noErr {
            hotkey = ZenShortcut(keyCode: kVK_ANSI_H, modifiers: UInt32(controlKey | optionKey | cmdKey),
                                 signature: 0x425A454E)
        }
        model.emergencyAvailable = hotkey != nil
        escape = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            if self?.panel.isKeyWindow == true && ZenStatusMenu.isSettingsShortcut(event) {
                self?.openSettings()
                return nil
            }
            if self?.panel.isVisible == true && event.keyCode == 53 { self?.dismiss(); return nil }
            return event
        }
        guard model.supported else {
            if !UserDefaults.standard.bool(forKey:"welcomed") { present() }
            return
        }
        if UserDefaults.standard.bool(forKey:"unclean") {
            model.recover("BarZen quit unexpectedly. Hiding is paused.")
        }
        UserDefaults.standard.set(true,forKey:"unclean")
        UserDefaults.standard.synchronize()
        timer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.tick() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(screenChange),
            name:NSWorkspace.didWakeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(screenChange),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        model.refresh()
        if !UserDefaults.standard.bool(forKey:"welcomed") || model.paused {
            UserDefaults.standard.set(true,forKey:"welcomed")
            present()
        }
    }

    @objc func screenChange() {
        model.screenChanged()
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if model.paused && !model.busy { return .terminateNow }
        guard !model.origins.isEmpty, ZenPermissions.live.isTrusted, model.supported else { return .terminateNow }
        let wasPaused = model.paused
        model.recover {
            UserDefaults.standard.set(wasPaused,forKey:"paused")
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification:Notification) {
        guard model.supported else { return }
        model.expand()
        UserDefaults.standard.set(false,forKey:"unclean")
        hotkey = nil
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        present()
        return true
    }
    @objc func toggle() {
        if ZenStatusMenu.isSecondaryClick(NSApp.currentEvent) {
            dismiss()
            let menu = NSMenu()
            if model.showsHidingControls {
                let action = menu.addItem(withTitle: model.paused ? "Resume Hiding" : "Show All and Pause",
                                          action: #selector(toggleHiding), keyEquivalent: "")
                action.target = self
                menu.autoenablesItems = false
                action.isEnabled = !model.paused || (model.canManage && !model.busy)
            }
            ZenStatusMenu.append(to: menu, product: "BarZen", target: self, settings: #selector(openSettings))
            ZenStatusMenu.present(menu, on: model.button)
        } else if panel.isVisible { dismiss() } else {
            present()
        }
    }

    @objc func toggleHiding() {
        if model.paused { model.resume() } else { model.recover() }
    }

    @objc func openSettings() {
        dismiss()
        settingsWindow?.close()
        model.refresh()
        model.editing = true
        let window = ZenSettingsWindow.make(product: "BarZen", delegate: self) { BarSettings(model: model) }
        settingsWindow = window
        ZenSettingsWindow.show(window)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow {
            model.editing = false
            settingsWindow = nil
        }
    }

    func place(_ size:CGSize) {
        guard let button = model.button.button, let window = button.window,
              let screen = window.screen ?? NSScreen.main else { return }
        let rect = screen.visibleFrame
        let anchor = model.supported ? Item.bar().first { $0.id == model.buttonID && $0.visible }?.point.x : nil
        let x = min(max(rect.minX+6,(anchor ?? window.frame.midX)-size.width/2),rect.maxX-size.width-6)
        panel.setFrame(CGRect(x:floor(x),y:rect.maxY-ceil(size.height)-6,width:size.width,height:ceil(size.height)),display:true)
    }
    func present() {
        model.refresh()
        if panel.isVisible { if let view = panel.contentView { place(view.fittingSize) }; return }
        let host = NSHostingView(rootView:Dashboard(model:model, openSettings: { [weak self] in self?.openSettings() }))
        panel.contentView = host
        place(host.fittingSize)
        sizing = host.observe(\.fittingSize,options:[.new]) { [weak self] _, change in
            guard let size = change.newValue else { return }
            DispatchQueue.main.async { [weak self] in self?.place(size) }
        }
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.4) { [weak self,weak host] in
            if let host { self?.place(host.fittingSize) }
        }
        model.button.button?.highlight(true)
        click = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) != 0x425A454E { self?.dismiss() }
        }
    }
    func dismiss() {
        if let click { NSEvent.removeMonitor(click); self.click=nil }
        sizing = nil
        panel.orderOut(nil)
        panel.contentView = nil
        model.button.button?.highlight(false)
    }
}

MainActor.assumeIsolated {
if let bundle = Bundle.main.bundleIdentifier,
   let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
       .first(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
    running.activate(options: [])
    exit(0)
}
if Bundle.main.bundleIdentifier == BundleMigration.current {
    // Do not start two sets of hotkeys or two writers during a manual upgrade.
    if NSRunningApplication.runningApplications(withBundleIdentifier: BundleMigration.previous)
        .contains(where: { !$0.isTerminated }) {
        NSLog("Quit the earlier version of BarZen before opening this version.")
        exit(1)
    }
    BundleMigration.run()
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
app.delegate = controller
app.run()
}
