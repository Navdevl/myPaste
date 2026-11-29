import AppKit
import Combine
import MyPasteCore
import KeyboardShortcuts
import ServiceManagement
import SwiftUI

@main
enum MyPasteMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let prefs = Preferences.shared
    private var store: ClipStore!
    private var model: AppModel!
    private var monitor: PasteboardMonitor!
    private var panel: PanelController!
    private var enrichment: Enrichment!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var pruneTimer: Timer?
    private let doubleCtrl = DoubleTapDetector(modifier: .control)
    private var globalPicker: GlobalPinPicker!
    private var prefsObserver: AnyCancellable?
    private var sensitiveExpiryObserver: AnyCancellable?

    /// MYPASTE_DATA_DIR lets a test instance run against a throwaway database.
    static var dataDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["MYPASTE_DATA_DIR"] {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("myPaste", isDirectory: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.start()
        Perf.startHangDetector()
        do {
            store = try ClipStore(directory: Self.dataDirectory)
        } catch {
            AppLog.error("Opening database failed", error)
            let alert = NSAlert()
            alert.messageText = "myPaste couldn't open its database"
            alert.informativeText = "\(error)"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        model = AppModel(store: store, prefs: prefs)
        // Writes can come from background queues (startup maintenance, backup import); the model is main-thread only.
        store.onChange = { [weak self] in
            if Thread.isMainThread { self?.model.scheduleReload() }
            else { DispatchQueue.main.async { self?.model.scheduleReload() } }
        }
        monitor = PasteboardMonitor(prefs: prefs)
        enrichment = Enrichment(store: store, prefs: prefs)
        panel = PanelController(model: model)

        monitor.onCapture = { [weak self] capture in self?.didCapture(capture) }
        model.onPaste = { [weak self] item, plain in self?.paste(item, plain: plain) }
        model.onCopy = { [weak self] item, plain in self?.copy(item, plain: plain) }
        model.onOpen = { [weak self] item in self?.open(item) }
        model.onPasteText = { [weak self] text in self?.pasteText(text, caretBack: nil) }
        model.onOpenURL = { [weak self] url in self?.panel.hide(); self?.openExternally(url) }
        model.onOpenSettings = { [weak self] in self?.openSettings() }

        globalPicker = GlobalPinPicker(model: model)
        doubleCtrl.onDoubleTap = { [weak self] in self?.doubleControl() }
        configureDoubleTap()
        prefsObserver = prefs.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.configureDoubleTap() }
        }
        registerHotKeys()
        setupStatusItem()
        monitor.start()

        // Off the main thread: at 10k items the rescan alone takes ~400 ms. It only runs when the detector's
        // rules changed since the last rescan, to catch identifiers captured before the detector knew them.
        let ttl = prefs.sensitiveTTL, retention = prefs.retention
        let rescan = AppDefaults.store.integer(forKey: "sensitiveRescanVersion") != SensitiveDetector.version
        DispatchQueue.global(qos: .utility).async { [store] in
            guard let store else { return }
            do {
                if rescan {
                    let flagged = try store.rescanSensitive(ttl: ttl)
                    if flagged > 0 { AppLog.info("Rescan flagged \(flagged) existing items as sensitive") }
                    DispatchQueue.main.async { AppDefaults.store.set(SensitiveDetector.version, forKey: "sensitiveRescanVersion") }
                }
                try store.syncSensitiveExpiry(ttl: ttl)
                try store.prune(retention)
            } catch {
                AppLog.error("Startup maintenance failed", error)
            }
        }
        // @Published emits before the property changes, so use the emitted value, not prefs.sensitiveTTL.
        sensitiveExpiryObserver = prefs.$sensitiveMinutes.dropFirst().removeDuplicates().sink { [weak self] minutes in
            guard let self else { return }
            do { try self.store.syncSensitiveExpiry(ttl: Preferences.sensitiveTTL(minutes: minutes)) }
            catch { AppLog.error("Updating sensitive expiry failed", error) }
        }
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            do { try self.store.prune(self.prefs.retention) } catch { AppLog.error("Prune failed", error) }
        }
        enrichment.backfill()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [store] in
            guard let store else { return }
            do {
                let r = try store.sweepOrphanBlobs()
                if r.files > 0 { AppLog.info("Swept \(r.files) orphaned blob files (\(r.bytes) bytes)") }
            } catch { AppLog.error("Blob sweep failed", error) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            Visuals.shared.prewarm(self.model.items, store: self.store)
        }

        // Scripting hook: `notifyutil`-style toggle from other tools, e.g. a Raycast script.
        DistributedNotificationCenter.default().addObserver(forName: .init("local.mypaste.toggle"), object: nil, queue: .main) { [weak self] _ in
            self?.panel.toggle()
        }

        if !UITest.enabled || UITest.autoToggles > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.panel.warmUp() }
        }
        if let pane = UITest.autoSettingsPane {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in SettingsRouter.shared.pane = pane; self?.openSettings() }
        }
        if UITest.autoToggles > 0 {
            for i in 0..<(UITest.autoToggles * 2) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(i) * 1.2) { [weak self] in self?.panel.toggle() }
            }
            if UITest.autoCardMenu {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) { [weak self] in
                    if let id = self?.model.selectedID { self?.model.editor = .cardMenu(id) }
                }
            }
        }

        if UITest.enabled {
            DistributedNotificationCenter.default().addObserver(forName: .init("local.mypaste.uitest.settings"), object: nil, queue: .main) { [weak self] n in
                if let raw = n.object as? String, let pane = SettingsView.Pane(rawValue: raw) { SettingsRouter.shared.pane = pane }
                self?.openSettings()
            }
        } else if !AppDefaults.store.bool(forKey: "didOnboard") {
            // First run: guided onboarding (permission, shortcut).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.showWelcome() }
        }

        // Launch at login defaults to on, but only for the installed copy, not build/ or test runs.
        let installed = Bundle.main.bundlePath.hasPrefix("/Applications/")
            || Bundle.main.bundlePath.hasPrefix(NSHomeDirectory() + "/Applications/")
        if installed, !AppDefaults.store.bool(forKey: "didSetupLoginItem") {
            AppDefaults.store.set(true, forKey: "didSetupLoginItem")
            try? SMAppService.mainApp.register()
        }
    }

    // MARK: Capture / paste

    private func didCapture(_ capture: NewCapture) {
        let id: Int64
        do {
            id = try store.insert(capture, sensitiveTTL: prefs.sensitiveTTL)
        } catch {
            AppLog.error("Saving a \(capture.kind.rawValue) capture failed", error)
            return
        }
        SoundFX.shared.play(.copy)
        _ = try? store.prune(prefs.retention)
        guard let item = try? store.item(id: id) else { return }
        enrichment.process(item)
    }

    private func paste(_ item: ClipItem, plain: Bool) {
        // Pinned snippets: fill placeholders, then paste as plain text and park the caret at {cursor}.
        if item.isSnippet, let text = item.text {
            let expanded = Snippet.expand(text, clipboard: NSPasteboard.general.string(forType: .string))
            try? store.touch(item.id)
            pasteText(expanded.text, caretBack: expanded.charsAfterCursor)
            return
        }
        Paster.write(item, store: store, plainText: plain)
        monitor.skipCurrent()
        try? store.touch(item.id)
        panel.hideNow()
        guard prefs.directPaste else { return }
        guard Paster.isTrusted else {
            AppLog.info("Direct paste skipped: Accessibility not granted")
            Paster.requestTrust()
            return
        }
        // Give the window server a beat to return key focus to the previous app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.postCommandV() }
        SoundFX.shared.play(.paste)
    }

    private func pasteText(_ text: String, caretBack: Int?) {
        Paster.writeText(text)
        monitor.skipCurrent()
        panel.hideNow()
        guard prefs.directPaste else { return }
        guard Paster.isTrusted else { AppLog.info("Direct paste skipped: Accessibility not granted"); Paster.requestTrust(); return }
        SoundFX.shared.play(.paste)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            Paster.postCommandV()
            if let n = caretBack, n > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Paster.moveCaretLeft(n) }
            }
        }
    }

    private func copy(_ item: ClipItem, plain: Bool) {
        Paster.write(item, store: store, plainText: plain)
        monitor.skipCurrent()
        try? store.touch(item.id)
        panel.hide()
    }

    /// ⌘O: links open in the default browser, files are revealed in Finder.
    private func open(_ item: ClipItem) {
        switch item.kind {
        case .link:
            guard let url = URL(string: (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) else { return NSSound.beep() }
            panel.hide()
            openExternally(url)
        case .file:
            panel.hide()
            NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) })
        case .email:
            if let url = URL(string: "mailto:" + (item.text ?? "")) { panel.hide(); openExternally(url) }
        default:
            NSSound.beep()
        }
    }

    private var welcomeWindow: NSWindow?

    @objc func showWelcome() {
        panel?.hide()
        if welcomeWindow == nil {
            let view = OnboardingView { [weak self] in
                AppDefaults.store.set(true, forKey: "didOnboard")
                self?.welcomeWindow?.close()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 620, height: 460))
            window.center()
            welcomeWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        welcomeWindow?.makeKeyAndOrderFront(nil)
    }

    private func openExternally(_ url: URL) {
        if UITest.enabled { UITest.reportOpened(url) } else { NSWorkspace.shared.open(url) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.commitPendingDeletes()
    }

    // MARK: Hotkeys

    /// KeyboardShortcuts re-binds automatically when the user records a new combo in Settings.
    private func registerHotKeys() {
        KeyboardShortcuts.onKeyDown(for: .openPanel) { [weak self] in self?.openHotkey() }
        // Paste Stack (removed in 1.6.0) left a stored shortcut and a switch behind.
        UserDefaults.standard.removeObject(forKey: "KeyboardShortcuts_pasteStack")
        if !UITest.enabled { UserDefaults.standard.removeObject(forKey: "KeyboardShortcuts_openPanelUITest") } // left by test runs
        // Retired settings, so they don't linger in the preferences file.
        for key in ["pasteStackEnabled", "sweepSelection", "parallax", "jiraBaseURL", "ignoredConflicts"] { AppDefaults.store.removeObject(forKey: key) }
    }

    /// ⇧⌘C: opens the strip; pressed again while open it moves to the next tab (History → boards → History).
    private func openHotkey() {
        if panel.isVisible, prefs.hotkeyCyclesTabs, model.editor == nil {
            model.switchTab(1)
        } else {
            panel.toggle()
        }
    }

    private func configureDoubleTap() {
        if prefs.doubleCtrlGlobal || prefs.doubleCtrlInPanel { doubleCtrl.startGlobal() } else { doubleCtrl.stopGlobal() }
    }

    /// Double-⌃: pin the selected card when the strip is open, otherwise the latest capture.
    private func doubleControl() {
        if panel.isVisible {
            guard prefs.doubleCtrlInPanel, model.editor == nil, let item = model.selectedItem else { return }
            model.editor = .pinPicker(item.id)
        } else if prefs.doubleCtrlGlobal, !globalPicker.isVisible {
            globalPicker.show()
        }
    }

    // MARK: Status item

    private var pauseItem: NSMenuItem!
    private var openItem: NSMenuItem!

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "myPaste")
        let menu = NSMenu()
        menu.delegate = self
        openItem = menu.addItem(withTitle: "Open myPaste", action: #selector(openPanel), keyEquivalent: "")
        pauseItem = menu.addItem(withTitle: "Pause Capture", action: #selector(togglePause), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit myPaste", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
        updateMenuShortcuts()
        updateStatusIcon()
    }

    func menuWillOpen(_ menu: NSMenu) {
        pauseItem.title = prefs.capturePaused ? "Resume Capture" : "Pause Capture"
        updateMenuShortcuts()
    }

    private func updateMenuShortcuts() {
        openItem?.title = "Open myPaste    " + (KeyboardShortcuts.getShortcut(for: .openPanel)?.description ?? "")
    }

    private func updateStatusIcon() {
        let symbol = prefs.capturePaused ? "pause.circle" : "doc.on.clipboard"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "myPaste")
    }

    @objc private func openPanel() {
        // Let the menu finish closing first, or the panel resigns key immediately.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.panel.show() }
    }

    @objc private func togglePause() {
        prefs.capturePaused.toggle()
        updateStatusIcon()
        model.objectWillChange.send()
    }

    @objc private func openSettings() {
        panel.hide()
        if settingsWindow == nil {
            let view = SettingsView(prefs: prefs, model: model) { [weak self] in self?.showWelcome() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "myPaste Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            // The hosting controller sizes the window lazily; size it first so center() uses the real frame.
            window.setContentSize(NSSize(width: 840, height: 580))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        if let w = settingsWindow, let screen = w.screen ?? NSScreen.main, !screen.visibleFrame.contains(w.frame) { w.center() }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
