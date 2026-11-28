// Isolated integration test: real settings/save code, no hardware or login changes.
import AppKit
import ServiceManagement

@MainActor
final class RemovalFixture: AppDelegate {
    var stops = 0
    var starts = 0
    var confirmations = 0
    var allowEnabling = true
    var errors: [String] = []
    override func loadPreferences() {
        config = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: configPath))) as! [String: Any]
        invalidConfig = false
    }
    override func rebuildMenu() {}
    override func stopWatcher() { stops += 1 }
    override func startWatcher() { starts += 1 }
    override func confirmEnablingHiding() -> Bool { confirmations += 1; return allowEnabling }
    override func showError(_ message: String) { errors.append(message) }
}

func requireRemoval(_ condition: Bool, _ message: String) {
    if !condition { fputs(message + "\n", stderr); exit(1) }
}

@main @MainActor
struct ConnectedRemovalTests {
    static func main() async throws {
        _ = NSApplication.shared
        requireRemoval(SMAppService.mainApp.status != .enabled && SMAppService.mainApp.status != .requiresApproval,
                       "Refusing to test with registered login state.")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cowl-removal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldEnabled = UserDefaults.standard.object(forKey: "hidingEnabled")
        defer { UserDefaults.standard.set(oldEnabled, forKey: "hidingEnabled") }
        let name = "Connected Test Monitor"
        let app = RemovalFixture()
        app.configPath = directory.appendingPathComponent("config.json").path
        app.connected = [name]
        app.enabled = true
        requireRemoval(app.saveConfig(["default_hide_new_monitors": true, "scan_interval_seconds": 3,
                                       "displays": [["name": name, "strip_audio": true]]]), "Fixture save failed.")
        let url = URL(fileURLWithPath: app.configPath)
        let before = try Data(contentsOf: url)
        let canonical = try JSONSerialization.jsonObject(with: before) as! [String: Any]
        let canonicalEntry = (canonical["displays"] as! [[String: Any]])[0]
        requireRemoval(canonicalEntry["hide_audio"] as? Bool == true && canonicalEntry["strip_audio"] == nil && canonicalEntry["hidden"] == nil,
                       "App saves must write the simplified schema.")
        let remove = NSButton()
        remove.identifier = NSUserInterfaceItemIdentifier(name)

        app.presentMonitorConfiguration()
        app.monitorSettings!.removeMonitor(remove)
        requireRemoval(app.monitorSettings!.draft.monitors[name] == nil, "Remove must update the draft.")
        app.monitorSettings!.cancel(nil)
        let afterCancel = try Data(contentsOf: url)
        requireRemoval(afterCancel == before && app.stops == 0 && app.starts == 0,
                       "Cancel must not change preferences or the watcher.")

        app.presentMonitorConfiguration()
        app.monitorSettings!.removeMonitor(remove)
        await app.monitorSettings!.saveChanges()
        requireRemoval(app.errors.isEmpty && app.displays.isEmpty && app.hiddenDisplays.isEmpty,
                       "Save must delete the removed rule.")
        requireRemoval(app.stops == 1 && app.starts == 0 && !app.enabled,
                       "Removing the final hidden monitor must stop the watcher.")
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        requireRemoval(saved["ignored_monitors"] as? [String] == [name], "Removal must persist across rediscovery.")

        app.presentMonitorConfiguration()
        requireRemoval(app.monitorSettings!.draft.monitors[name] == nil, "A removed connected monitor must not return on reopen.")
        await app.monitorSettings!.saveChanges()
        requireRemoval(app.hiddenDisplays.isEmpty, "Saving unrelated settings must not recreate a hidden rule.")

        app.presentMonitorConfiguration()
        app.monitorSettings!.nameField.stringValue = name
        app.monitorSettings!.addMonitor(nil)
        requireRemoval(app.monitorSettings!.draft.monitors[name] == true && app.monitorSettings!.draft.ignoredMonitors.isEmpty,
                       "Explicit Add must bring back the removed monitor using the current default.")
        await app.monitorSettings!.saveChanges()
        requireRemoval(app.hiddenDisplays.count == 1 && !app.enabled && app.starts == 0,
                       "Re-adding must save the rule without starting a paused watcher.")
        app.presentMonitorConfiguration()
        requireRemoval(app.monitorSettings!.draft.monitors[name] == true, "Explicit re-add must survive reopening.")
        app.monitorSettings!.cancel(nil)
        let menuItem = NSMenuItem()
        menuItem.representedObject = name
        // It is currently selected but paused: turn off, then explicitly on.
        app.toggleMonitor(menuItem)
        requireRemoval(!app.enabled && app.starts == 0 && app.confirmations == 0,
                       "Deselecting a monitor must not resume paused hiding.")
        app.toggleMonitor(menuItem)
        requireRemoval(app.enabled && app.starts == 1 && app.confirmations == 1,
                       "Selecting Hide in the menu must confirm and start a paused watcher.")
        requireRemoval(UserDefaults.standard.bool(forKey: "hidingEnabled"), "Enabled state must persist.")
        app.toggleMonitor(menuItem)
        requireRemoval(!app.enabled && app.hiddenDisplays.isEmpty && app.starts == 1,
                       "Deselecting the last monitor must stop hiding.")
        app.allowEnabling = false
        app.toggleMonitor(menuItem)
        requireRemoval(!app.enabled && app.starts == 1 && app.confirmations == 2,
                       "Canceling the safety confirmation must leave the watcher paused.")
        requireRemoval(!UserDefaults.standard.bool(forKey: "hidingEnabled"), "Cancel must persist paused state.")
        print("Connected monitor removal tests passed.")
    }
}
