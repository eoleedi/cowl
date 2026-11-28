// Compile with app/main.swift, -D COWL_TESTS -parse-as-library, AppKit, ServiceManagement.
import AppKit
import ServiceManagement

@MainActor
final class MenuFixture: AppDelegate {
    var fixtureConflict = false
    override func otherWatcherRunning() -> Bool { fixtureConflict }
    override func brandImage(named name: String) -> NSImage? {
        let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../app/Assets")
        let image = NSImage(contentsOf: assets.appendingPathComponent(name + ".svg"))
        image?.size = NSSize(width: 24, height: 24)
        image?.isTemplate = true
        return image
    }
}

func requireMenu(_ condition: Bool, _ message: String) {
    if !condition { fputs(message + "\n", stderr); exit(1) }
}

@main
@MainActor
struct MenuTests {
    static func main() async {
        _ = NSApplication.shared
        let app = MenuFixture()
        let icon = NSImage(size: NSSize(width: 32, height: 32))
        NSApp.applicationIconImage = icon
        requireMenu(app.appAlert().icon.size == icon.size, "Alerts must use the application icon.")
        let about = app.makeAboutPanel()
        about.contentView?.layoutSubtreeIfNeeded()
        let content = about.contentView!.subviews.first as! NSStackView
        requireMenu(content.alignment == .centerX, "About content must be centered.")
        requireMenu(content.arrangedSubviews.count == 4, "About must contain only icon, heading, slogan, and links.")
        let heading = content.arrangedSubviews[1] as! NSStackView
        requireMenu(heading.arrangedSubviews.count == 2, "Heading must contain only product name and version.")
        let name = heading.arrangedSubviews[0] as! NSTextField
        let version = heading.arrangedSubviews[1] as! NSTextField
        requireMenu(name.stringValue == "Cowl" && name.alignment == .center, "Product name must be centered.")
        requireMenu(version.stringValue == "Version 0.1.0" && version.alignment == .center, "Version must be centered.")
        let slogan = content.arrangedSubviews[2] as! NSTextField
        requireMenu(slogan.stringValue == "Hide unwanted monitor audio outputs from your Mac's audio menu" && slogan.alignment == .center, "Exact slogan must be centered.")
        let links = content.arrangedSubviews[3] as! NSStackView
        requireMenu(links.orientation == .horizontal && links.arrangedSubviews.count == 2, "Brand icons must share one horizontal row.")
        let destinations = ["https://github.com/eoleedi/cowl", "https://buymeacoffee.com/eoleedi"]
        for (index, destination) in destinations.enumerated() {
            let link = links.arrangedSubviews[index] as! NSButton
            requireMenu(link.identifier?.rawValue == destination, "About link destination is incorrect.")
            requireMenu(link.image?.isValid == true && link.imagePosition == .imageOnly, "Link must use a valid brand icon only.")
            requireMenu(link.accessibilityLabel()?.isEmpty == false, "Icon links need accessible labels.")
        }
        about.close()
        let migrated = AppDelegate.canonicalPreferences(["displays": [
            ["name": "Legacy", "strip_audio": true, "hidden": false],
            ["name": "Custom", "edid_file": "relative/custom.bin"],
            ["name": "New", "hide_audio": false]
        ]])["displays"] as! [[String: Any]]
        requireMenu(migrated[0]["hide_audio"] as? Bool == false && migrated[0]["hidden"] == nil && migrated[0]["strip_audio"] == nil,
                    "Migration must preserve disabled rules and remove legacy fields.")
        requireMenu(migrated[1]["hide_audio"] as? Bool == true && migrated[1]["edid_file"] as? String == "relative/custom.bin",
                    "Migration must preserve custom EDID paths.")
        requireMenu(migrated[2]["hide_audio"] as? Bool == false, "Canonical preferences must be idempotent.")
        if let path = ProcessInfo.processInfo.environment["COWL_SETTINGS_SNAPSHOT"] {
            let preview = MonitorSettingsController(connected: ["DELL U2723QE", "LG UltraFine"],
                rules: ["DELL U2723QE": ["strip_audio": true], "LG UltraFine": ["hidden": false],
                        "BenQ PD2700U": ["strip_audio": true]]) { _ in true }
            preview.window?.appearance = NSAppearance(named: ProcessInfo.processInfo.environment["COWL_SNAPSHOT_DARK"] == "1" ? .darkAqua : .aqua)
            let view = preview.window!.contentView!
            view.wantsLayer = true
            preview.window!.orderFront(nil)
            view.layoutSubtreeIfNeeded()
            preview.window!.displayIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = NSImage(size: view.bounds.size)
            image.lockFocus()
            preview.window!.appearance!.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill()
            }
            NSImage(cgImage: bitmap.cgImage!, size: view.bounds.size).draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1)
            image.unlockFocus()
            let flattened = NSBitmapImageRep(data: image.tiffRepresentation!)!
            try! flattened.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
            preview.close()
        }
        var saved: MonitorSettingsDraft?
        let settings = MonitorSettingsController(connected: [], rules: [:]) { saved = $0; return true }
        requireMenu(settings.window?.styleMask.contains(.resizable) == true, "Settings must be a normal resizable window.")
        settings.nameField.stringValue = "  Future Monitor  "
        settings.addMonitor(nil)
        settings.nameField.stringValue = "Future Monitor"
        settings.addMonitor(nil)
        requireMenu(settings.selectedNames == ["Future Monitor"], "Manual names must be trimmed and deduplicated.")
        settings.nameField.stringValue = "Second Monitor"
        await settings.saveChanges()
        requireMenu(saved?.monitors == ["Future Monitor": true, "Second Monitor": true], "Save must include manually entered monitors.")
        let defaults = MonitorSettingsController(connected: ["New Monitor"], rules: ["Existing": ["hidden": true]], defaultHide: false) { _ in true }
        requireMenu(defaults.draft.monitors == ["New Monitor": false, "Existing": true], "Default must only affect new entries.")
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let nativeSwitches = descendants(defaults.window!.contentView!).compactMap { $0 as? NSSwitch }
        requireMenu(nativeSwitches.count == 4, "Monitors, the default, and login must all use native switches.")
        let monitorSwitch = nativeSwitches.first { $0.identifier?.rawValue == "Existing" }!
        let monitorRow = monitorSwitch.superview as! NSStackView
        let monitorText = monitorRow.arrangedSubviews.first as! NSStackView
        requireMenu(monitorText.orientation == .vertical, "Monitor status must sit below the name.")
        let status = monitorText.arrangedSubviews[1] as! NSTextField
        requireMenu(status.stringValue == "Hidden", "Enabled monitors must have Hidden subtext.")
        monitorSwitch.state = .off
        defaults.monitorChanged(monitorSwitch)
        requireMenu(status.stringValue == "Shown" && defaults.draft.monitors["Existing"] == false, "Switch changes must update subtext and saved state.")
        defaults.nameField.stringValue = "Shown Monitor"
        defaults.addMonitor(nil)
        requireMenu(defaults.draft.monitors["Shown Monitor"] == false, "New manual entries must respect Show default.")
        defaults.defaultControl.state = .on
        defaults.nameField.stringValue = "Shown Monitor"
        defaults.addMonitor(nil)
        requireMenu(defaults.draft.monitors["Shown Monitor"] == false, "Duplicate add must not change an existing choice.")
        defaults.loginControl.state = .on
        requireMenu(defaults.draft.launchAtLogin && defaults.draft.defaultHide, "Settings draft must consolidate login and default.")
        let remove = NSButton()
        remove.identifier = NSUserInterfaceItemIdentifier("Existing")
        defaults.removeMonitor(remove)
        requireMenu(defaults.draft.monitors["Existing"] == nil, "Remove must remove the entry from the draft.")
        defaults.cancel(nil)
        app.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        app.config = ["displays": [["name": "Example Monitor", "strip_audio": true]]]
        app.connected = ["Example Monitor"]
        app.logPath = "/nonexistent/watcher.log"
        app.rebuildMenu()
        let menu = app.statusItem!.menu!
        requireMenu(menu.item(withTitle: "Start Hiding Audio")?.isEnabled == true, "Start action missing.")
        requireMenu(menu.item(withTitle: "Settings…")?.isEnabled == true, "Unified settings must be accessible from the menu.")
        requireMenu(menu.item(withTitle: "Example Monitor")?.state == .on, "Monitor toggles must appear directly in the menu.")
        requireMenu(menu.item(withTitle: "Quick Config") == nil, "Monitor toggles must not be nested in a submenu.")
        app.config["ignored_monitors"] = ["Example Monitor"]
        app.config["displays"] = [[String: Any]]()
        app.rebuildMenu()
        requireMenu(app.statusItem?.menu?.item(withTitle: "Example Monitor") == nil, "Removed monitors must not reappear through menu discovery.")
        app.config.removeValue(forKey: "ignored_monitors")
        app.config["displays"] = [["name": "Example Monitor", "strip_audio": true]]
        requireMenu(menu.item(withTitle: "Troubleshooting")?.submenu != nil, "Troubleshooting must be grouped.")
        requireMenu(menu.item(withTitle: "Launch at Login") == nil, "Login setting must not clutter the top level.")
        requireMenu(menu.item(withTitle: "View Watcher Log…") == nil, "Logs must not clutter the top level.")
        app.fixtureConflict = true
        app.rebuildMenu()
        requireMenu(app.statusItem?.menu?.item(withTitle: "Switch to This App…")?.isEnabled == true, "Conflict needs a clear action.")
        requireMenu(app.statusItem?.menu?.item(withTitle: "Start Hiding Audio") == nil, "Do not offer a conflicting watcher start.")
        app.fixtureConflict = false
        app.config = ["displays": [["name": "Example Monitor", "strip_audio": true, "hidden": false]]]
        app.rebuildMenu()
        requireMenu(app.statusItem?.menu?.item(withTitle: "Start Hiding Audio")?.isEnabled == false, "Shown entries must not enable the watcher.")
        requireMenu(app.statusItem?.menu?.item(withTitle: "Example Monitor")?.state == .off, "Shown entries must be unchecked in the root menu.")
        app.config = ["displays": [[String: Any]]()]
        app.rebuildMenu()
        requireMenu(app.statusItem?.menu?.item(withTitle: "Start Hiding Audio")?.isEnabled == false, "Select monitors before starting.")
        let before = app.statusItem?.menu
        app.menuOpen = true
        app.rebuildMenu()
        requireMenu(app.statusItem?.menu === before, "Do not replace a menu while it is open.")
        NSStatusBar.system.removeStatusItem(app.statusItem!)
        print("Menu layout tests passed.")
    }
}
