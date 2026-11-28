import AppKit
import ServiceManagement
import Darwin
#if COWL_ENABLE_UPDATES
import Sparkle
#endif

// Local-only validation: an unconfigured app never constructs a Sparkle updater.
func cowlUpdaterIsConfigured(_ info: [String: Any]) -> Bool {
    guard let feed = info["SUFeedURL"] as? String,
          let key = info["SUPublicEDKey"] as? String,
          feed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
          let url = URLComponents(string: feed), url.scheme?.lowercased() == "https",
          let host = url.host, !host.isEmpty, !url.path.isEmpty,
          url.user == nil, url.password == nil, url.fragment == nil,
          let decoded = Data(base64Encoded: key), decoded.count == 32 else { return false }
    return decoded.contains { $0 != 0 }
}

// The bundled CLI owns all hardware access and restoration.
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem?
    var watcher: Process?
    var connected: [String] = []
    var config: [String: Any] = ["scan_interval_seconds": 3, "displays": [[String: Any]]()]
    var configPath = ""
    var helperPath = ""
    var logPath = ""
    var message: String?
    var refreshing = false
    var enabled = false
    var invalidConfig = false
    var menuOpen = false
    var timer: Timer?
    var aboutWindow: NSPanel?
    var configuring = false
    var monitorSettings: MonitorSettingsController?
    var displays: [[String: Any]] { config["displays"] as? [[String: Any]] ?? [] }
    var hiddenDisplays: [[String: Any]] { displays.filter { Self.hideAudio(in: $0) } }

    static func hideAudio(in entry: [String: Any]) -> Bool {
        entry["hide_audio"] as? Bool ?? entry["hidden"] as? Bool ?? true
    }

    static func canonicalPreferences(_ original: [String: Any]) -> [String: Any] {
        var config = original
        config["displays"] = (original["displays"] as? [[String: Any]] ?? []).map { original in
            var entry = original
            entry["hide_audio"] = hideAudio(in: original)
            entry.removeValue(forKey: "hidden")
            entry.removeValue(forKey: "strip_audio")
            return entry
        }
        return config
    }
#if COWL_ENABLE_UPDATES
    var updaterController: SPUStandardUpdaterController?
#endif

    var updatesAvailable: Bool {
#if COWL_ENABLE_UPDATES
        updaterController != nil
#else
        false
#endif
    }

    func startUpdater() {
#if COWL_ENABLE_UPDATES
        guard cowlUpdaterIsConfigured(Bundle.main.infoDictionary ?? [:]) else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        do {
            try controller.updater.start()
            updaterController = controller
        } catch { NSLog("Cowl updates unavailable: %@", error.localizedDescription) }
#endif
    }

    @objc func checkForUpdates(_ sender: Any?) {
#if COWL_ENABLE_UPDATES
        if updaterController?.updater.canCheckForUpdates == true { updaterController?.checkForUpdates(sender) }
#endif
    }

    @objc func toggleAutomaticUpdateChecks(_ sender: Any?) {
#if COWL_ENABLE_UPDATES
        guard let updater = updaterController?.updater else { return }
        updater.automaticallyChecksForUpdates.toggle()
        rebuildMenu()
#endif
    }

    func appAlert() -> NSAlert {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        return alert
    }

    func showError(_ message: String) {
        self.message = message
        rebuildMenu()
        let alert = appAlert()
        alert.messageText = "Cowl needs your attention"
        alert.informativeText = message
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    nonisolated static func runHelper(path: String, arguments: [String]) -> (status: Int32, output: String) {
        // Short, bounded-output commands only. Never invoke a shell with user input.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    func loadPreferences() {
        invalidConfig = false
        guard FileManager.default.fileExists(atPath: configPath) else {
            config = ["scan_interval_seconds": 3, "displays": [[String: Any]]()]
            return
        }
        guard Self.runHelper(path: helperPath, arguments: ["--validate", "--config", configPath]).status == 0 else {
            invalidConfig = true
            message = "Preferences are invalid. Open Preferences File to repair them; the file was not changed."
            return
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            invalidConfig = true
            return
        }
        config = Self.canonicalPreferences(root)
    }

    @objc func refreshMonitors(_ sender: Any?) {
        guard !refreshing, !configuring else { return }
        refreshing = true
        loadPreferences()
        rebuildMenu()
        let path = helperPath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = AppDelegate.runHelper(path: path, arguments: ["--list-json"])
            let names = (try? JSONSerialization.jsonObject(with: Data(result.output.utf8))) as? [String]
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                if result.status == 0, let names { self.connected = names }
                else { self.message = "Could not discover monitors. Check the connection and refresh." }
                self.rebuildMenu()
            }
        }
    }

    @discardableResult
    func item(_ title: String, action: Selector?, menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = action != nil
        menu.addItem(item)
        return item
    }

    func otherWatcherRunning() -> Bool {
        guard watcher?.isRunning != true else { return false }
        // Share the legacy lock so old and renamed watchers cannot run together.
        let path = NSHomeDirectory() + "/Library/Application Support/hide-monitor-audio/watcher.lock"
        let fd = open(path, O_RDWR)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    func menuWillOpen(_ menu: NSMenu) {
#if COWL_ENABLE_UPDATES
        for item in menu.items {
            if item.action == #selector(checkForUpdates(_:)) {
                item.isEnabled = updaterController?.updater.canCheckForUpdates == true
            }
            for setting in item.submenu?.items ?? [] where setting.action == #selector(toggleAutomaticUpdateChecks(_:)) {
                setting.state = updaterController?.updater.automaticallyChecksForUpdates == true ? .on : .off
            }
        }
#endif
        menuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        DispatchQueue.main.async { [weak self] in self?.rebuildMenu() }
    }

    func rebuildMenu() {
        guard !menuOpen else { return } // Do not rearrange items under the pointer.
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        let otherWatcher = otherWatcherRunning()
        var state = watcher?.isRunning == true ? "Watching selected monitors" : "Hiding is paused"
        if otherWatcher { state = "Another watcher is in control" }
        else if invalidConfig { state = "Preferences need attention" }
        item(state, action: nil, menu: menu)
        let enabledItem = item(enabled ? "Pause Hiding Audio" : "Start Hiding Audio", action: #selector(toggleEnabled(_:)), menu: menu)
        enabledItem.isEnabled = !invalidConfig && !hiddenDisplays.isEmpty
        if otherWatcher {
            enabledItem.title = "Switch to This App…"
            enabledItem.action = #selector(explainConflict(_:))
            enabledItem.isEnabled = true
        }
        menu.addItem(.separator())
        item("Hide audio from", action: nil, menu: menu)
        var quickRules: [String: [String: Any]] = [:]
        for entry in displays { if let name = entry["name"] as? String { quickRules[name] = entry } }
        let ignored = Set(config["ignored_monitors"] as? [String] ?? [])
        let quickNames = Set(connected).subtracting(ignored).union(quickRules.keys)
        for name in quickNames.sorted() {
            let title = name + (connected.contains(name) ? "" : " (not connected)")
            let monitor = item(title, action: #selector(toggleMonitor(_:)), menu: menu)
            monitor.representedObject = name
            monitor.state = quickRules[name].map { Self.hideAudio(in: $0) } == true ? .on : .off
            monitor.isEnabled = !invalidConfig
            monitor.toolTip = "Checked means hide audio. Changes are saved immediately."
        }
        if quickNames.isEmpty { item("No monitors configured or connected", action: nil, menu: menu) }
        menu.addItem(.separator())
        item("Settings…", action: #selector(configureMonitors(_:)), menu: menu).isEnabled = !configuring && !refreshing
        if updatesAvailable {
            let checks = item("Automatically Check for Updates", action: #selector(toggleAutomaticUpdateChecks(_:)), menu: menu)
#if COWL_ENABLE_UPDATES
            checks.state = updaterController?.updater.automaticallyChecksForUpdates == true ? .on : .off
#else
            _ = checks
#endif
        }
        let troubleshooting = NSMenu()
        troubleshooting.autoenablesItems = false
        item("Show Preferences File…", action: #selector(openPreferences(_:)), menu: troubleshooting)
        item("Refresh Monitors", action: #selector(refreshMonitors(_:)), menu: troubleshooting).isEnabled = !refreshing
        item("View Watcher Log…", action: #selector(openLog(_:)), menu: troubleshooting).isEnabled = FileManager.default.fileExists(atPath: logPath)
        if let message, !message.isEmpty { item("Show Last Error…", action: #selector(viewDetails(_:)), menu: troubleshooting).toolTip = message }
        let help = item(message?.isEmpty == false ? "Troubleshooting — Needs Attention" : "Troubleshooting", action: nil, menu: menu)
        help.submenu = troubleshooting
        help.isEnabled = true
        item("About Cowl…", action: #selector(about(_:)), menu: menu)
        let updates = item("Check for Updates…", action: #selector(checkForUpdates(_:)), menu: menu)
        updates.isEnabled = false
#if COWL_ENABLE_UPDATES
        updates.isEnabled = updaterController?.updater.canCheckForUpdates == true
#endif
        if !updatesAvailable {
            updates.title = "Updates Unavailable in This Build"
            updates.toolTip = "This build has no configured update service. See the repository’s update setup documentation."
        }
        menu.addItem(.separator())
        let quit = item("Quit Cowl", action: #selector(quit(_:)), menu: menu)
        quit.toolTip = "Requests restoration for displays changed by this app. Other watchers are not stopped."
        quit.keyEquivalent = "q"
        statusItem?.menu = menu
        statusItem?.button?.image = Self.menuBarIcon
        statusItem?.button?.image?.isTemplate = true
        statusItem?.button?.toolTip = "Cowl: " + state
        statusItem?.button?.setAccessibilityLabel("Cowl: " + state)
    }

    // Template artwork uses transparency for the shadowed face, so macOS can
    // tint the hood correctly in light, dark, and highlighted menu bars.
    static let menuBarIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let hood = NSBezierPath()
            hood.move(to: NSPoint(x: 9, y: 17))
            hood.curve(to: NSPoint(x: 3, y: 8), controlPoint1: NSPoint(x: 5, y: 16), controlPoint2: NSPoint(x: 3, y: 12))
            hood.line(to: NSPoint(x: 2.5, y: 5))
            hood.curve(to: NSPoint(x: 1, y: 1), controlPoint1: NSPoint(x: 1.5, y: 4), controlPoint2: NSPoint(x: 1, y: 2))
            hood.line(to: NSPoint(x: 17, y: 1))
            hood.curve(to: NSPoint(x: 15.5, y: 5), controlPoint1: NSPoint(x: 17, y: 2), controlPoint2: NSPoint(x: 16.5, y: 4))
            hood.line(to: NSPoint(x: 15, y: 8))
            hood.curve(to: NSPoint(x: 9, y: 17), controlPoint1: NSPoint(x: 15, y: 12), controlPoint2: NSPoint(x: 13, y: 16))
            hood.close()

            hood.move(to: NSPoint(x: 9, y: 13.5))
            hood.curve(to: NSPoint(x: 5.5, y: 8), controlPoint1: NSPoint(x: 6.5, y: 12), controlPoint2: NSPoint(x: 5.5, y: 10))
            hood.curve(to: NSPoint(x: 9, y: 4.5), controlPoint1: NSPoint(x: 5.5, y: 6), controlPoint2: NSPoint(x: 7, y: 5))
            hood.curve(to: NSPoint(x: 12.5, y: 8), controlPoint1: NSPoint(x: 11, y: 5), controlPoint2: NSPoint(x: 12.5, y: 6))
            hood.curve(to: NSPoint(x: 9, y: 13.5), controlPoint1: NSPoint(x: 12.5, y: 10), controlPoint2: NSPoint(x: 11.5, y: 12))
            hood.close()
            hood.windingRule = .evenOdd
            NSColor.black.setFill()
            hood.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Cowl"
        return image
    }()

    func stopWatcher() {
        let task = watcher
        watcher = nil // Intentional exits must not trigger the failure alert.
        if task?.isRunning == true { task?.terminate(); task?.waitUntilExit() }
    }

    func startWatcher() {
        guard enabled else { return }
        guard !invalidConfig, !hiddenDisplays.isEmpty else { enabled = false; return }
        guard !otherWatcherRunning() else { enabled = false; explainConflict(nil); return }
        stopWatcher()
        let logURL = URL(fileURLWithPath: logPath)
        do {
            try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logPath), !FileManager.default.createFile(atPath: logPath, contents: nil) {
                showError("Cannot create the watcher log.")
                enabled = false
                return
            }
            let log = try FileHandle(forWritingTo: logURL)
            defer { try? log.close() }
            try log.seekToEnd()
            let task = Process()
            task.executableURL = URL(fileURLWithPath: helperPath)
            task.arguments = ["--watch", "--exit-with-parent", "--config", configPath]
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = log
            task.standardError = log
            task.terminationHandler = { [weak self] finished in
                DispatchQueue.main.async {
                    guard let self, self.watcher === finished else { return }
                    self.watcher = nil
                    self.enabled = false
                    UserDefaults.standard.set(false, forKey: "hidingEnabled")
                    self.showError("The watcher stopped. View Watcher Log for details. If a Homebrew service is already running, stop it with ‘brew services stop cowl’ (or ‘brew services stop hide-monitor-audio’ for the old version) before enabling the app. Reconnect the monitor if restoration is needed.")
                }
            }
            watcher = task
            do { try task.run(); message = nil }
            catch { watcher = nil; enabled = false; showError(error.localizedDescription) }
        } catch { enabled = false; showError(error.localizedDescription) }
    }

    @objc func configureMonitors(_ sender: Any?) {
        if let settings = monitorSettings, settings.window?.isVisible == true {
            settings.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard !configuring, !refreshing else { return }
        configuring = true
        rebuildMenu()
        let path = helperPath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Self.runHelper(path: path, arguments: ["--list-json"])
            let names = (try? JSONSerialization.jsonObject(with: Data(result.output.utf8))) as? [String]
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.configuring = false; self.rebuildMenu() }
                self.connected = result.status == 0 ? (names ?? []) : []
                self.presentMonitorConfiguration()
            }
        }
    }

    func presentMonitorConfiguration() {
        loadPreferences()
        guard !invalidConfig else { showError(message ?? "Preferences are invalid."); return }
        let url = URL(fileURLWithPath: configPath)
        var originalData = try? Data(contentsOf: url)
        let originalConfig = config
        let rules = Dictionary(uniqueKeysWithValues: displays.compactMap { entry in
            (entry["name"] as? String).map { ($0, entry) }
        })
        monitorSettings = MonitorSettingsController(connected: connected, rules: rules,
            ignoredMonitors: Set(config["ignored_monitors"] as? [String] ?? []),
            defaultHide: config["default_hide_new_monitors"] as? Bool ?? true,
            launchAtLogin: SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval,
            loginNeedsApproval: SMAppService.mainApp.status == .requiresApproval) { [weak self] draft in
            guard let self else { return false }
            guard (try? Data(contentsOf: url)) == originalData else {
                self.showError("Preferences changed while Settings was open. Close and reopen Settings to review the latest selection; nothing was overwritten.")
                return false
            }
            var updated = originalConfig
            let entries = draft.monitors.keys.sorted().map { name -> [String: Any] in
                var entry = rules[name] ?? ["name": name]
                entry["hide_audio"] = draft.monitors[name]
                return entry
            }
            updated["displays"] = entries
            updated["default_hide_new_monitors"] = draft.defaultHide
            updated["ignored_monitors"] = draft.ignoredMonitors.sorted()
            guard self.saveConfig(updated) else { return false }
            originalData = try? Data(contentsOf: url)
            if self.hiddenDisplays.isEmpty { self.stopWatcher(); self.enabled = false }
            else if self.enabled { self.startWatcher() }
            UserDefaults.standard.set(self.enabled, forKey: "hidingEnabled")
            self.rebuildMenu()
            let login = SMAppService.mainApp
            do {
                if draft.launchAtLogin && login.status != .enabled && login.status != .requiresApproval { try login.register() }
                else if !draft.launchAtLogin && (login.status == .enabled || login.status == .requiresApproval) { try await login.unregister() }
                if draft.launchAtLogin && login.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } catch {
                self.showError("Monitor preferences were saved, but Launch at Login could not be changed: " + error.localizedDescription)
                return false
            }
            return true
        }
        monitorSettings?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func saveConfig(_ config: [String: Any]) -> Bool {
        let config = Self.canonicalPreferences(config)
        do {
            let data = try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            let url = URL(fileURLWithPath: configPath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: configPath) {
                try FileManager.default.copyItem(atPath: configPath, toPath: configPath + ".backup-" + UUID().uuidString)
            }
            try data.write(to: url, options: .atomic)
            self.config = config
            return true
        } catch { showError(error.localizedDescription); return false }
    }

    @objc func toggleMonitor(_ sender: NSMenuItem) {
        loadPreferences() // Do not overwrite external CLI edits from a stale menu.
        guard !invalidConfig else { showError(message ?? "Preferences are invalid."); return }
        guard let name = sender.representedObject as? String else { return }
        var entries = displays
        if let index = entries.firstIndex(where: { $0["name"] as? String == name }) {
            entries[index]["hide_audio"] = !Self.hideAudio(in: entries[index])
        }
        else { entries.append(["name": name, "hide_audio": true]) }
        var updated = config
        updated["displays"] = entries
        guard saveConfig(updated) else { return }
        let selectedToHide = entries.first(where: { $0["name"] as? String == name }).map(Self.hideAudio(in:)) ?? false
        if hiddenDisplays.isEmpty { stopWatcher(); enabled = false }
        else if enabled { startWatcher() }
        else if selectedToHide {
            // A direct menu selection means apply now, not just save a rule.
            // Use the same safety confirmation as Start Hiding Audio.
            toggleEnabled(nil)
            return
        }
        UserDefaults.standard.set(enabled, forKey: "hidingEnabled")
        rebuildMenu()
    }

    @objc func toggleEnabled(_ sender: Any?) {
        enabled.toggle()
        if enabled {
            if !confirmEnablingHiding() { enabled = false }
            else { startWatcher() }
        } else { stopWatcher() }
        UserDefaults.standard.set(enabled, forKey: "hidingEnabled")
        rebuildMenu()
    }

    func confirmEnablingHiding() -> Bool {
        let alert = appAlert()
        alert.messageText = "Hide audio for the selected monitors?"
        alert.informativeText = "Temporary EDID overrides may briefly flicker your screen. All monitors with a selected name are targeted. Stop any Homebrew watcher or other EDID override tool first. Quit this app to request restoration; reconnect the monitor if needed."
        alert.addButton(withTitle: "Enable Hiding")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc func explainConflict(_ sender: Any?) {
        let alert = appAlert()
        alert.messageText = "Another watcher is already managing monitor audio"
        alert.informativeText = "Use either this app or the command-line service, not both. To switch from the Homebrew service, run:\n\nbrew services stop cowl\n\nFor the old version, use brew services stop hide-monitor-audio instead. If you started a watcher in Terminal, stop it with Ctrl-C. Then return here and choose Start Hiding Audio. This app will not stop another watcher automatically."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Copy Stop Command")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew services stop cowl", forType: .string)
        }
    }

    @objc func toggleLogin(_ sender: Any?) {
        let service = SMAppService.mainApp
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems(); return }
        Task { @MainActor in
            do {
                if service.status == .enabled { try await service.unregister() }
                else { try service.register() }
            } catch { showError(error.localizedDescription) }
            rebuildMenu()
        }
    }

    @objc func openPreferences(_ sender: Any?) {
        let url = URL(fileURLWithPath: configPath)
        if FileManager.default.fileExists(atPath: configPath) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        else { showError("Choose a monitor first to create your preferences file.") }
    }
    @objc func openLog(_ sender: Any?) { NSWorkspace.shared.open(URL(fileURLWithPath: logPath)) }
    @objc func viewDetails(_ sender: Any?) { if let message { showError(message) } }

    func brandImage(named name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg"), let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 24, height: 24)
        image.isTemplate = true
        return image
    }

    func aboutLink(_ name: String, label: String, url: String) -> NSButton {
        let button = NSButton(image: brandImage(named: name) ?? NSImage(), target: self, action: #selector(openAboutLink(_:)))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.identifier = NSUserInterfaceItemIdentifier(url)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 44), button.heightAnchor.constraint(equalToConstant: 44)])
        return button
    }

    @objc func openAboutLink(_ sender: NSButton) {
        if let value = sender.identifier?.rawValue, let url = URL(string: value) { NSWorkspace.shared.open(url) }
    }

    func makeAboutPanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 326), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "About Cowl"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 80).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 80).isActive = true
        let name = NSTextField(labelWithString: "Cowl")
        name.font = .systemFont(ofSize: 20, weight: .semibold)
        name.alignment = .center
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let versionLabel = NSTextField(labelWithString: "Version " + version)
        versionLabel.font = .systemFont(ofSize: 12)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.alignment = .center
        let heading = NSStackView(views: [name, versionLabel])
        heading.orientation = .vertical
        heading.alignment = .centerX
        heading.spacing = 4
        let slogan = NSTextField(wrappingLabelWithString: "Hide unwanted monitor audio outputs from your Mac's audio menu")
        slogan.font = .systemFont(ofSize: 13)
        slogan.alignment = .center
        slogan.textColor = .labelColor
        slogan.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let links = NSStackView(views: [
            aboutLink("github", label: "GitHub repository", url: "https://github.com/eoleedi/cowl"),
            aboutLink("buymeacoffee", label: "Buy Me a Coffee", url: "https://buymeacoffee.com/eoleedi")
        ])
        links.orientation = .horizontal
        links.alignment = .centerY
        links.spacing = 12
        let content = NSStackView(views: [icon, heading, slogan, links])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 18
        content.translatesAutoresizingMaskIntoConstraints = false
        if let view = panel.contentView {
            view.addSubview(content)
            NSLayoutConstraint.activate([
                content.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                content.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                content.widthAnchor.constraint(equalToConstant: 360)
            ])
        }
        return panel
    }

    @objc func about(_ sender: Any?) {
        if aboutWindow == nil { aboutWindow = makeAboutPanel(); aboutWindow?.center() }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func quit(_ sender: Any?) { NSApp.terminate(nil) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: url) { NSApp.applicationIconImage = icon }
        configPath = NSHomeDirectory() + "/.config/cowl/config.json"
        helperPath = Bundle.main.bundlePath + "/Contents/Helpers/cowl"
        logPath = NSHomeDirectory() + "/Library/Logs/Cowl/watcher.log"
        startUpdater()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        loadPreferences()
        enabled = UserDefaults.standard.bool(forKey: "hidingEnabled") && !invalidConfig
        if enabled { startWatcher() }
        refreshMonitors(nil)
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshMonitors(nil) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        stopWatcher()
    }
}

struct MonitorSettingsDraft {
    var monitors: [String: Bool]
    var defaultHide: Bool
    var launchAtLogin: Bool
    var ignoredMonitors: Set<String>
}

@MainActor
private final class MonitorListView: NSStackView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class MonitorClipView: NSClipView {
    override var isFlipped: Bool { true }
}

@MainActor
final class MonitorSettingsController: NSWindowController, NSWindowDelegate {
    private let list = MonitorListView()
    let nameField = NSTextField()
    private let feedback = NSTextField(wrappingLabelWithString: "")
    private var monitorSwitches: [String: NSSwitch] = [:]
    let defaultControl = NSSwitch()
    let loginControl = NSSwitch()
    private let saveSelection: (MonitorSettingsDraft) async -> Bool
    private var saving = false
    private var rows: [String: NSView] = [:]
    private var stateLabels: [String: NSTextField] = [:]
    private var addRowView: NSView?
    private var ignoredMonitors: Set<String>

    init(connected: [String], rules: [String: [String: Any]], ignoredMonitors: Set<String> = [], defaultHide: Bool = true,
         launchAtLogin: Bool = false, loginNeedsApproval: Bool = false,
         save: @escaping (MonitorSettingsDraft) async -> Bool) {
        saveSelection = save
        self.ignoredMonitors = ignoredMonitors.subtracting(rules.keys)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Cowl Settings"
        window.minSize = NSSize(width: 480, height: 380)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let heading = NSTextField(labelWithString: "Monitors")
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        defaultControl.state = defaultHide ? .on : .off
        defaultControl.setAccessibilityLabel("Hide Audio when seeing a new monitor")
        defaultControl.toolTip = "Applies to newly added entries only."
        let defaultTitle = NSTextField(labelWithString: "Hide Audio when seeing a new monitor")
        defaultTitle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let defaultRow = NSStackView(views: [defaultTitle, defaultControl])
        defaultRow.distribution = .fill
        defaultRow.spacing = 20
        defaultRow.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        defaultControl.setContentHuggingPriority(.required, for: .horizontal)
        let scroll = NSScrollView()
        scroll.contentView = MonitorClipView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        let monitorGroup = NSBox()
        monitorGroup.boxType = .custom
        monitorGroup.borderWidth = 1
        monitorGroup.borderColor = .separatorColor
        monitorGroup.fillColor = .controlBackgroundColor
        monitorGroup.cornerRadius = 8
        monitorGroup.contentViewMargins = .zero
        monitorGroup.contentView = scroll
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 12
        list.setContentHuggingPriority(.required, for: .vertical)
        list.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        list.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = list
        NSLayoutConstraint.activate([
            list.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor)
        ])
        for name in Set(connected).subtracting(self.ignoredMonitors).union(rules.keys).sorted() {
            var label = name
            if !connected.contains(name) { label += " (not connected)" }
            if rules[name]?["edid_file"] != nil { label += " (custom EDID)" }
            addRow(name: name, label: label, selected: rules[name].map { AppDelegate.hideAudio(in: $0) } ?? defaultHide)
        }
        nameField.placeholderString = "Add a monitor by name…"
        nameField.setAccessibilityLabel("Exact monitor EDID name")
        nameField.toolTip = "Exact, case-sensitive EDID name. The monitor can be disconnected."
        nameField.target = self
        nameField.action = #selector(addMonitor(_:))
        let add = NSButton(title: "Add", target: self, action: #selector(addMonitor(_:)))
        add.bezelStyle = .rounded
        let input = NSStackView(views: [nameField, add])
        input.distribution = .fill
        input.spacing = 8
        let placeholder = input
        list.addArrangedSubview(placeholder)
        placeholder.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -24).isActive = true
        addRowView = placeholder
        nameField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        feedback.textColor = .secondaryLabelColor
        feedback.font = .systemFont(ofSize: 11)
        feedback.setContentHuggingPriority(.defaultLow, for: .horizontal)
        loginControl.state = launchAtLogin ? .on : .off
        loginControl.setAccessibilityLabel("Launch Cowl at login")
        loginControl.toolTip = loginNeedsApproval ? "Save to approve Cowl in macOS Login Items." : "Start Cowl when you sign in."
        let loginTitle = NSTextField(labelWithString: "Launch Cowl at login")
        loginTitle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let loginRow = NSStackView(views: [loginTitle, loginControl])
        loginRow.distribution = .fill
        loginRow.spacing = 20
        loginRow.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        loginControl.setContentHuggingPriority(.required, for: .horizontal)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        cancel.bezelStyle = .rounded
        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let footer = NSStackView(views: [feedback, NSView(), cancel, save])
        footer.distribution = .fill
        footer.spacing = 8
        cancel.setContentHuggingPriority(.required, for: .horizontal)
        save.setContentHuggingPriority(.required, for: .horizontal)
        let divider = NSBox()
        divider.boxType = .separator
        let content = NSStackView(views: [heading, monitorGroup, defaultRow, loginRow, divider, footer])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor, constant: -24),
            monitorGroup.heightAnchor.constraint(greaterThanOrEqualToConstant: 130),
            save.trailingAnchor.constraint(equalTo: footer.trailingAnchor)
        ])
        for view in [monitorGroup, defaultRow, loginRow, divider, footer] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func addRow(name: String, label: String, selected: Bool) {
        let toggle = NSSwitch()
        toggle.target = self
        toggle.action = #selector(monitorChanged(_:))
        toggle.identifier = NSUserInterfaceItemIdentifier(name)
        toggle.state = selected ? .on : .off
        toggle.toolTip = label
        toggle.setAccessibilityLabel("Hide audio for " + name)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        let title = NSTextField(labelWithString: name)
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = label
        let remove = NSButton(title: "Remove", target: self, action: #selector(removeMonitor(_:)))
        remove.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Remove " + name)
        remove.imagePosition = .imageOnly
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.toolTip = "Remove " + name
        remove.identifier = NSUserInterfaceItemIdentifier(name)
        remove.setAccessibilityLabel("Remove " + name)
        let state = NSTextField(labelWithString: selected ? "Hidden" : "Shown")
        state.textColor = .secondaryLabelColor
        state.font = .systemFont(ofSize: 12)
        let text = NSStackView(views: [title, state])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [text, remove, toggle])
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 12
        remove.setContentHuggingPriority(.required, for: .horizontal)
        let position = addRowView.flatMap { placeholder in list.arrangedSubviews.firstIndex(of: placeholder) } ?? list.arrangedSubviews.count
        list.insertArrangedSubview(row, at: position)
        row.widthAnchor.constraint(equalTo: list.widthAnchor, constant: -24).isActive = true
        rows[name] = row
        stateLabels[name] = state
        monitorSwitches[name] = toggle
    }

    var selectedNames: Set<String> {
        Set(monitorSwitches.compactMap { $0.value.state == .on ? $0.key : nil })
    }

    var draft: MonitorSettingsDraft {
        MonitorSettingsDraft(monitors: monitorSwitches.mapValues { $0.state == .on },
                             defaultHide: defaultControl.state == .on,
                             launchAtLogin: loginControl.state == .on,
                             ignoredMonitors: ignoredMonitors)
    }

    @objc func monitorChanged(_ sender: NSSwitch) {
        guard let name = sender.identifier?.rawValue else { return }
        stateLabels[name]?.stringValue = sender.state == .on ? "Hidden" : "Shown"
    }

    @objc func removeMonitor(_ sender: NSButton) {
        guard !saving, let name = sender.identifier?.rawValue, let row = rows.removeValue(forKey: name) else { return }
        list.removeArrangedSubview(row)
        row.removeFromSuperview()
        monitorSwitches.removeValue(forKey: name)
        ignoredMonitors.insert(name)
        stateLabels.removeValue(forKey: name)
        feedback.stringValue = ""
    }

    @objc func addMonitor(_ sender: Any?) {
        guard !saving else { return }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            feedback.stringValue = "Enter a monitor name."
            window?.makeFirstResponder(nameField)
            return
        }
        if monitorSwitches[name] != nil {
            feedback.stringValue = "Already listed."
        } else {
            ignoredMonitors.remove(name)
            addRow(name: name, label: name + " (manually added)", selected: defaultControl.state == .on)
            feedback.stringValue = ""
        }
        nameField.stringValue = ""
    }

    @objc func save(_ sender: Any?) {
        Task { @MainActor in await saveChanges() }
    }

    func saveChanges() async {
        guard !saving else { return }
        if !nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            addMonitor(nil)
        }
        let snapshot = draft
        saving = true
        setControlsEnabled(false, in: window!.contentView!)
        feedback.stringValue = "Saving…"
        let succeeded = await saveSelection(snapshot)
        saving = false
        setControlsEnabled(true, in: window!.contentView!)
        feedback.stringValue = succeeded ? "Saved." : "Could not save all settings. Review the error and try again."
        if succeeded { close() }
    }

    private func setControlsEnabled(_ enabled: Bool, in view: NSView) {
        if let control = view as? NSControl {
            if let field = control as? NSTextField { if field.isEditable { field.isEnabled = enabled } }
            else { control.isEnabled = enabled }
        }
        for child in view.subviews { setControlsEnabled(enabled, in: child) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !saving }
    @objc func cancel(_ sender: Any?) { if !saving { close() } }
}

#if !COWL_TESTS
@main
struct CowlApplication {
    @MainActor static func main() {
        // LaunchServices normally reuses the running app; protect direct launches too.
        let alreadyRunning = NSRunningApplication.runningApplications(withBundleIdentifier: "com.eoleedi.cowl")
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard !alreadyRunning else { return }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
#endif
