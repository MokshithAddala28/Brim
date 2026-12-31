import AppKit
import Combine
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    let vm = NotchViewModel()
    private var controller: NotchWindowController?
    private var statusItem: NSStatusItem?
    private var loginItem: NSMenuItem?
    private var updateItem: NSMenuItem?
    private var hotKey: HotKey?
    private var hotKeyChange: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !SelfTest.isActive, SelfInstaller.offer() { exit(0) }
        vm.openSettings = { SettingsWindowController.shared.show() }
        controller = NotchWindowController(vm: vm)
        if SelfTest.isActive, let panel = controller?.panel { SelfTest.run(vm: vm, panel: panel); return }
        setupStatusItem()
        let key = HotKey { [weak self] in self?.vm.toggleCommandBar() }
        hotKey = key
        hotKeyChange = Settings.shared.$commandKey.removeDuplicates().sink { key.set($0) }
        FaceUnlock.shared.startIfOn()
        if Settings.shared.autoCheckUpdates { UpdateChecker.shared.startAutomaticChecks() }
        if Setup.isPending { openSetup() }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.portrait.fill", accessibilityDescription: "Brim")
        item.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.addItem(withTitle: "Brim — your notch, extended", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        let clip = menu.addItem(withTitle: "Clear Clipboard History", action: #selector(clearClipboard), keyEquivalent: "")
        clip.target = self
        let shelf = menu.addItem(withTitle: "Clear Shelf", action: #selector(clearShelf), keyEquivalent: "")
        shelf.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Command Bar", action: #selector(openCommandBar), keyEquivalent: "").target = self
        let settingsItem = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(withTitle: "Set Up Brim…", action: #selector(openSetup), keyEquivalent: "").target = self
        let upd = menu.addItem(withTitle: "Check for Updates…", action: #selector(updateAction), keyEquivalent: "")
        upd.target = self
        updateItem = upd
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        loginItem = login
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Quit Brim", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    @objc private func clearClipboard() { vm.clipboard.clear() }
    @objc private func openCommandBar() { if !vm.command.isOpen { vm.toggleCommandBar() } }
    @objc private func clearShelf() { vm.shelf.clear() }
    @objc private func openSettings() { SettingsWindowController.shared.show() }
    @objc private func openSetup() {
        SetupWindowController.shared.show(vm) { [vm] in
            Setup.finish()
            vm.nowPlaying.resync() // it waited, so macOS didn't ask about Music over the window
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func updateAction() {
        let u = UpdateChecker.shared
        if u.availableVersion != nil { u.install(); return }
        u.check(userInitiated: true) {
            let alert = NSAlert()
            switch u.state {
            case .available(let v):
                alert.messageText = "Brim \(v) is available"
                alert.informativeText = "You have \(u.currentVersion). Install it now? Brim restarts when it's done."
                alert.addButton(withTitle: "Install")
                alert.addButton(withTitle: "Later")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn { u.install() }
                return
            case .upToDate:
                alert.messageText = "Brim is up to date"
                alert.informativeText = "You have the newest version, \(u.currentVersion)."
            case .failed(let msg):
                alert.messageText = "Couldn't check for updates"
                alert.informativeText = msg
            default: return
            }
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let u = UpdateChecker.shared
        switch u.state {
        case .available(let v): updateItem?.title = "Install Update \(v)…"
        case .downloading, .installing: updateItem?.title = "Installing Update…"
        default: updateItem?.title = "Check for Updates…"
        }
        updateItem?.isHidden = !u.isConfigured
    }
}
