// Compile with app/main.swift, -D COWL_TESTS -parse-as-library, AppKit, ServiceManagement.
// Optionally add -D COWL_ENABLE_UPDATES and the Sparkle framework/runpath flags.
import AppKit

func requireUpdate(_ condition: Bool, _ message: String) {
    if !condition { fputs(message + "\n", stderr); exit(1) }
}

@main
@MainActor
struct UpdateTests {
    static func main() {
        requireUpdate(!cowlUpdaterIsConfigured([:]), "Missing configuration must disable updates")
        let key = Data("01234567890123456789012345678901".utf8).base64EncodedString()
        requireUpdate(cowlUpdaterIsConfigured(["SUFeedURL": "https://updates.test/appcast.xml", "SUPublicEDKey": key]), "Valid configuration rejected")
        for feed in ["", "http://updates.test/feed", "https://user@updates.test/feed", "https://updates.test/feed#part", "https://updates.test", "https://updates.test/a b"] {
            requireUpdate(!cowlUpdaterIsConfigured(["SUFeedURL": feed, "SUPublicEDKey": key]), "Unsafe feed accepted")
        }
        requireUpdate(!cowlUpdaterIsConfigured(["SUFeedURL": "https://updates.test/feed", "SUPublicEDKey": "invalid"]), "Bad key accepted")
        requireUpdate(!cowlUpdaterIsConfigured(["SUFeedURL": "https://updates.test/feed", "SUPublicEDKey": Data(repeating: 0, count: 32).base64EncodedString()]), "Zero key accepted")
        _ = NSApplication.shared
        let delegate = AppDelegate()
        delegate.startUpdater() // Test executable has no Info.plist; remain inert.
        requireUpdate(!delegate.updatesAvailable, "Unconfigured updater must not start")
#if COWL_ENABLE_UPDATES
        requireUpdate(delegate.updaterController == nil, "No controller may be created without configuration")
#endif
        delegate.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        delegate.rebuildMenu()
        let item = delegate.statusItem?.menu?.item(withTitle: "Updates Unavailable in This Build")
        requireUpdate(item != nil && item?.isEnabled == false, "Unconfigured update menu must explicitly be disabled")
        let settings = delegate.statusItem?.menu?.item(withTitle: "Settings")?.submenu
        requireUpdate(settings?.item(withTitle: "Automatically Check for Updates") == nil, "Do not advertise unconfigured automatic updates")
        NSStatusBar.system.removeStatusItem(delegate.statusItem!)
        print("Updater configuration/menu tests passed.")
    }
}
