import Foundation
import IOKit
import CoreGraphics
import Darwin

// Undocumented Apple Silicon APIs. Create/Copy results are retained; Swift
// takes ownership explicitly. No monitor EEPROM or I2C writes are performed.
@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceCopyEDID")
private func IOAVServiceCopyEDID(_ service: CFTypeRef, _ data: UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn
@_silgen_name("IOAVServiceSetVirtualEDIDMode")
private func IOAVServiceSetVirtualEDIDMode(_ service: CFTypeRef, _ mode: UInt32, _ data: CFData?) -> IOReturn

private var stopping: sig_atomic_t = 0
private func stopSignal(_ signal: Int32) { stopping = 1 }
private func warn(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}
private struct CowlError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

private func checksum(_ bytes: inout [UInt8], at offset: Int = 0) {
    let sum = bytes[offset..<(offset + 127)].reduce(0) { $0 + Int($1) }
    bytes[offset + 127] = UInt8(truncatingIfNeeded: -sum)
}

private func displayName(_ data: Data) -> String {
    guard data.count >= 128 else { return "" }
    let bytes = [UInt8](data)
    for offset in stride(from: 54, through: 108, by: 18) {
        if bytes[offset] == 0 && bytes[offset + 1] == 0 && bytes[offset + 2] == 0
            && bytes[offset + 3] == 0xfc && bytes[offset + 4] == 0 {
            return String(bytes: bytes[(offset + 5)..<(offset + 18)], encoding: .ascii)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }
    return ""
}

private func stripAudio(_ original: Data) throws -> Data {
    let input = [UInt8](original)
    let header: [UInt8] = [0, 255, 255, 255, 255, 255, 255, 0]
    guard input.count >= 128, input.count.isMultiple(of: 128),
          Array(input.prefix(8)) == header,
          input.count == 128 * (Int(input[126]) + 1) else {
        throw CowlError("Invalid or incomplete EDID; refusing to patch.")
    }
    for offset in stride(from: 0, to: input.count, by: 128) {
        guard input[offset..<(offset + 128)].reduce(0, { $0 + Int($1) }) % 256 == 0 else {
            throw CowlError("Original EDID checksum is invalid.")
        }
    }
    var output = input
    for offset in stride(from: 128, to: input.count, by: 128) {
        guard input[offset] == 0x02 else { continue } // Preserve non-CTA extensions.
        output[offset + 3] &= ~0x40 // CTA Basic Audio flag.
        let end = Int(input[offset + 2])
        if end == 0 { checksum(&output, at: offset); continue }
        guard (4...127).contains(end) else { throw CowlError("Invalid CTA data offset.") }
        for index in 4..<127 { output[offset + index] = 0 }
        var write = 4
        var read = 4
        while read < end {
            let header = input[offset + read]
            if header == 0 {
                guard input[(offset + read)..<(offset + end)].allSatisfy({ $0 == 0 }) else {
                    throw CowlError("Unexpected nonzero CTA padding.")
                }
                break
            }
            let length = Int(header & 31)
            let tag = header >> 5
            guard read + length + 1 <= end else { throw CowlError("Truncated CTA data block.") }
            var audio = tag == 1 || tag == 4 // Audio and speaker allocation.
            if tag == 7 && length > 0 && (0x11...0x14).contains(input[offset + read + 1]) {
                audio = true // Extended vendor/HDMI audio and room/speaker data.
            }
            if !audio {
                for index in 0...length { output[offset + write + index] = input[offset + read + index] }
                write += length + 1
            }
            read += length + 1
        }
        // Preserve detailed timings and all other video data byte-for-byte.
        for index in end..<127 { output[offset + write + index - end] = input[offset + index] }
        output[offset + 2] = UInt8(write)
        checksum(&output, at: offset)
    }
    return Data(output)
}

private func selfTest() throws {
    var bytes = [UInt8](repeating: 0, count: 256)
    bytes.replaceSubrange(0..<8, with: [0, 255, 255, 255, 255, 255, 255, 0])
    bytes[126] = 1
    checksum(&bytes)
    bytes[128] = 2; bytes[129] = 3; bytes[130] = 15; bytes[131] = 0x41
    bytes.replaceSubrange(132..<143, with: [0x23, 9, 7, 7, 0x41, 16, 0x83, 1, 0, 0, 0])
    bytes[143] = 0x12; bytes[144] = 0x34
    checksum(&bytes, at: 128)
    let patched = try stripAudio(Data(bytes))
    let result = [UInt8](patched)
    guard result[131] == 1, result[130] == 6, result[132] == 0x41, result[133] == 16,
          result[134] == 0x12, result[135] == 0x34, result.prefix(128) == bytes.prefix(128) else {
        throw CowlError("Patch self-test failed.")
    }
    guard try stripAudio(patched) == patched else { throw CowlError("Idempotence/checksum self-test failed.") }
    bytes[10] ^= 1
    guard (try? stripAudio(Data(bytes))) == nil else { throw CowlError("Checksum validation failed.") }
    bytes[130] = 5
    checksum(&bytes); checksum(&bytes, at: 128)
    guard (try? stripAudio(Data(bytes))) == nil else { throw CowlError("Malformed-block validation failed.") }
    print("Self-tests passed: audio removal, video preservation, checksums, idempotence, malformed input.")
}

private enum DisplayRule {
    case stripAudio
    case custom(Data)
}
private struct Configuration {
    let rules: [String: DisplayRule]
    let interval: TimeInterval
}

// Call only after loadConfig has validated the original entry. Legacy preferences
// remain readable; explicit saves write only the simplified representation.
private func canonicalEntry(_ original: [String: Any]) -> [String: Any] {
    var entry = original
    entry["hide_audio"] = original["hide_audio"] ?? original["hidden"] ?? true
    entry.removeValue(forKey: "hidden")
    entry.removeValue(forKey: "strip_audio")
    return entry
}

private func loadConfig(_ path: String) throws -> Configuration {
    let data: Data
    do { data = try Data(contentsOf: URL(fileURLWithPath: path)) }
    catch { throw CowlError("Cannot read config at \(path): \(error.localizedDescription)\nRun cowl --setup to choose your monitors.") }
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw CowlError("Config must be a JSON object.")
    }
    guard let entries = root["displays"] as? [Any] else {
        throw CowlError("Config needs a displays array (use [] to select no monitors).")
    }
    guard let seconds = (root["scan_interval_seconds"] ?? 3) as? NSNumber,
          CFGetTypeID(seconds) != CFBooleanGetTypeID(), seconds.doubleValue.isFinite,
          seconds.doubleValue > 0 else {
        throw CowlError("scan_interval_seconds must be a positive number.")
    }
    if let value = root["default_hide_new_monitors"] {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw CowlError("default_hide_new_monitors must be true or false.")
        }
    }
    var ignored = Set<String>()
    if let value = root["ignored_monitors"] {
        guard let names = value as? [String], names.allSatisfy({ !$0.isEmpty }), Set(names).count == names.count else {
            throw CowlError("ignored_monitors must contain unique, nonempty monitor names.")
        }
        ignored = Set(names)
    }
    var rules: [String: DisplayRule] = [:]
    var seen = Set<String>()
    for value in entries {
        guard let entry = value as? [String: Any] else { throw CowlError("Each display rule must be an object.") }
        guard let name = entry["name"] as? String, !name.isEmpty, seen.insert(name).inserted else {
            throw CowlError("Display names must be nonempty, unique strings.")
        }
        guard !ignored.contains(name) else { throw CowlError("A monitor cannot appear in both displays and ignored_monitors.") }
        let file = entry["edid_file"]
        let strip = entry["strip_audio"]
        let hide = entry["hide_audio"]
        if let hide {
            guard let number = hide as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw CowlError("hide_audio must be true or false.")
            }
            guard entry["hidden"] == nil, strip == nil else {
                throw CowlError("Use hide_audio without legacy hidden or strip_audio fields.")
            }
        }
        if let value = entry["hidden"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw CowlError("hidden must be true or false.")
            }
        }
        if let file = file, (file as? String)?.isEmpty != false { throw CowlError("edid_file must be a nonempty path.") }
        if let strip {
            guard let number = strip as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID(), number.boolValue else {
                throw CowlError("Legacy strip_audio must be true when specified.")
            }
        }
        if hide == nil && ((file != nil) == (strip != nil)) {
            throw CowlError("Each rule needs hide_audio: true/false (legacy rules need strip_audio: true or edid_file).")
        }
        let active = (canonicalEntry(entry)["hide_audio"] as? Bool) == true
        if let file = file as? String {
            var resolved = (file as NSString).expandingTildeInPath
            if !(resolved as NSString).isAbsolutePath { resolved = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(resolved) }
            let edid: Data
            do {
                edid = try Data(contentsOf: URL(fileURLWithPath: resolved))
                _ = try stripAudio(edid) // Validate, but retain the unmodified custom bytes.
            } catch { throw CowlError("Invalid custom EDID for \(name): \(error.localizedDescription)") }
            guard displayName(edid) == name else { throw CowlError("Custom EDID must preserve the configured display name.") }
            if active { rules[name] = .custom(edid) }
        } else if active { rules[name] = .stripAudio }
    }
    return Configuration(rules: rules, interval: seconds.doubleValue)
}

private func isExternal(_ service: io_service_t) -> Bool {
    guard let location = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "Location" as CFString,
                                                         kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively)) else { return false }
    return (location as? String) == "External"
}

private func copyEDID(_ service: CFTypeRef) -> Data? {
    var raw: Unmanaged<CFData>?
    let result = IOAVServiceCopyEDID(service, &raw)
    let data = raw?.takeRetainedValue() // Release even an unexpected failure result.
    guard result == kIOReturnSuccess, let data = data else { return nil }
    return data as Data
}

// Discovery and setup only read display data; neither applies an override.
private func connectedNames() throws -> [String] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == kIOReturnSuccess else {
        throw CowlError("Cannot discover monitors. Check the connection and try again.")
    }
    defer { IOObjectRelease(iterator) }
    var names = Set<String>()
    var unreadable = 0
    while true {
        let service = IOIteratorNext(iterator)
        guard service != 0 else { break }
        defer { IOObjectRelease(service) }
        guard isExternal(service) else { continue }
        guard let av = IOAVServiceCreateWithService(kCFAllocatorDefault, service)?.takeRetainedValue(),
              let data = copyEDID(av), (try? stripAudio(data)) != nil,
              !displayName(data).isEmpty else { unreadable += 1; continue }
        names.insert(displayName(data))
    }
    if unreadable > 0 {
        warn("\(unreadable) monitor service(s) could not be read or have no usable EDID name. Reconnect and try again; this macOS version may restrict access.")
    }
    return names.sorted()
}

private func readAnswer() -> String? {
    readLine()?.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func setup(_ path: String) throws {
    let fm = FileManager.default
    let exists = fm.fileExists(atPath: path)
    let originalData = try? Data(contentsOf: URL(fileURLWithPath: path))
    var root: [String: Any] = [:]
    var existing: [String: [String: Any]] = [:]
    if exists {
        _ = try loadConfig(path) // Never replace unreadable/invalid preferences.
        root = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any] ?? [:]
        for entry in root["displays"] as? [[String: Any]] ?? [] {
            if let name = entry["name"] as? String { existing[name] = canonicalEntry(entry) }
        }
    }
    let connected = try connectedNames()
    let names = Set(connected).union(existing.keys).sorted()
    print("Choose the monitors whose audio outputs you want to hide.\nSetup saves preferences only; it does not change your displays.")
    guard !names.isEmpty else {
        print("No supported monitors found. Connect an HDMI/DisplayPort monitor, then run setup again.\nNo configuration was written.")
        return
    }
    print("\n  * = currently hidden; matching monitors of the same model share a setting.")
    for (index, name) in names.enumerated() {
        let hidden = existing[name]?["hide_audio"] as? Bool == true
        print("  \(index + 1). \(hidden ? "* " : "  ")\(name)\(connected.contains(name) ? "" : " (not connected)")\(existing[name]?["edid_file"] != nil ? " (custom EDID)" : "")")
    }
    print("\nEnter monitor numbers separated by spaces (e.g. 1 2), all, or none.\n\(exists ? "Enter keeps the current selection; q cancels." : "Enter or q cancels.")\nSelection: ", terminator: "")
    fflush(stdout)
    guard let answer = readAnswer(), !answer.isEmpty, answer.lowercased() != "q" else { print("No changes saved."); return }
    var selected = Set<Int>()
    if answer.lowercased() == "all" { selected = Set(names.indices) }
    else if answer.lowercased() != "none" {
        for part in answer.components(separatedBy: CharacterSet(charactersIn: " ,\t")) where !part.isEmpty {
            guard let number = Int(part), (1...names.count).contains(number) else {
                throw CowlError("Invalid selection. No changes saved; run --setup again and use the listed numbers.")
            }
            selected.insert(number - 1)
        }
        guard !selected.isEmpty else { throw CowlError("No monitors selected. Use none to clear the selection. No changes saved.") }
    }
    var entries: [[String: Any]] = []
    print("\nSave this selection:")
    if selected.isEmpty { print("  None (do not hide any monitor audio)") }
    for index in selected.sorted() {
        let name = names[index]
        var entry = existing[name] ?? ["name": name]
        entry["hide_audio"] = true
        entries.append(entry)
        print("  \(name)\(existing[name]?["edid_file"] != nil ? " (keep custom EDID)" : " (hide audio)")")
    }
    print("\n\(exists ? "Replace configuration at" : "Create configuration at") \(path)\nSave? [y/N]: ", terminator: "")
    fflush(stdout)
    guard let confirmation = readAnswer()?.lowercased(), ["y", "yes"].contains(confirmation) else { print("Cancelled. No changes saved."); return }
    root["displays"] = entries
    if let ignored = root["ignored_monitors"] as? [String] {
        let selectedNames = Set(entries.compactMap { $0["name"] as? String })
        root["ignored_monitors"] = Set(ignored).subtracting(selectedNames).sorted()
    }
    if root["scan_interval_seconds"] == nil { root["scan_interval_seconds"] = 3 }
    let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    guard (try? Data(contentsOf: URL(fileURLWithPath: path))) == originalData else {
        throw CowlError("Configuration changed during setup. No changes saved; run --setup again to review the latest selection.")
    }
    try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    if exists {
        let backup = path + ".backup-" + UUID().uuidString
        try fm.copyItem(atPath: path, toPath: backup)
        print("Previous configuration saved to \(backup)")
    }
    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    print("Saved \(path)\n\nNext: run a read-only check, then start (or restart) the watcher.\nHomebrew:\n  cowl --check --config '\(path)'\n  brew services restart cowl\nThe Homebrew service always uses ~/.config/cowl/config.json.\nFor a custom config or a source build, run --watch --config FILE instead.")
}

private final class DisplayState {
    let av: CFTypeRef
    let name: String
    let original: Data
    let desired: Data
    var applied = false
    var backedUp = false
    var attempted = false
    init(av: CFTypeRef, name: String, original: Data, desired: Data) {
        self.av = av; self.name = name; self.original = original; self.desired = desired
    }
}

private func backup(_ state: DisplayState) -> Bool {
    let directory = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/Cowl/backups")
    do {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let path = (directory as NSString).appendingPathComponent("original-\(UUID().uuidString).bin")
        try state.original.write(to: URL(fileURLWithPath: path), options: .atomic)
        print("[\(state.name)] backup: \(path)")
        return true
    } catch { warn("Backup failed: \(error.localizedDescription)"); return false }
}

private final class MonitorWatcher: NSObject {
    let rules: [String: DisplayRule]
    let mode: String
    var states: [UInt64: DisplayState] = [:]
    var failed = false
    var warnedInaccessible = false
    init(rules: [String: DisplayRule], mode: String) { self.rules = rules; self.mode = mode }

    @objc func scan() {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == kIOReturnSuccess else {
            warn("Cannot enumerate display services."); failed = true; return
        }
        defer { IOObjectRelease(iterator); fflush(stdout) }
        var present = Set<UInt64>()
        var inaccessible = 0
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            var registryID: UInt64 = 0
            guard isExternal(service), IORegistryEntryGetRegistryEntryID(service, &registryID) == kIOReturnSuccess else { continue }
            present.insert(registryID)
            var state = states[registryID]
            guard let av = state?.av ?? IOAVServiceCreateWithService(kCFAllocatorDefault, service)?.takeRetainedValue() else {
                inaccessible += 1; continue
            }
            guard let current = copyEDID(av) else { continue }
            if state == nil {
                let name = displayName(current)
                guard let rule = rules[name] else { continue }
                let desired: Data
                do {
                    switch rule {
                    case .stripAudio: desired = try stripAudio(current)
                    case .custom(let data): _ = try stripAudio(current); desired = data
                    }
                } catch { warn("[\(name)] invalid EDID: \(error.localizedDescription)"); failed = true; continue }
                state = DisplayState(av: av, name: name, original: current, desired: desired)
                states[registryID] = state
                print("[\(name) #\(registryID)] connected; \(current == desired ? "EDID already matches" : "EDID override available")")
            }
            guard let state = state else { continue }
            if mode == "--reset" {
                if !state.attempted {
                    state.attempted = true
                    let result = IOAVServiceSetVirtualEDIDMode(state.av, 0, nil)
                    print("[\(state.name)] reset request: 0x\(String(result, radix: 16))")
                    if result != kIOReturnSuccess { failed = true }
                }
            } else if mode == "--watch" && current != state.desired {
                // Avoid flicker loops: retry failures only after reconnection.
                if !state.attempted {
                    state.attempted = true
                    if !state.backedUp { state.backedUp = backup(state) }
                    guard state.backedUp else { failed = true; continue }
                    let result = IOAVServiceSetVirtualEDIDMode(state.av, 1, state.desired as CFData)
                    state.applied = result == kIOReturnSuccess
                    print("[\(state.name)] override request: 0x\(String(result, radix: 16))\(result != 0 ? " (will retry on reconnection)" : " (audio-device removal not guaranteed)")")
                    if result != kIOReturnSuccess { failed = true }
                }
            } else if state.applied && current == state.desired {
                state.attempted = false // Read-back confirmed; allow recovery if macOS drops it.
            }
        }
        for key in Array(states.keys) where !present.contains(key) {
            if let state = states.removeValue(forKey: key) { print("[\(state.name) #\(key)] disconnected") }
        }
        if inaccessible > 0 && !warnedInaccessible {
            warn("\(inaccessible) display service(s) inaccessible; this macOS version may require Apple-trusted code signing.")
            warnedInaccessible = true; failed = true
        }
    }

    func restore() {
        for state in states.values where state.applied {
            let result = IOAVServiceSetVirtualEDIDMode(state.av, 0, nil)
            print("[\(state.name)] factory reset request: 0x\(String(result, radix: 16))")
            if result != kIOReturnSuccess { failed = true; warn("Disconnect/reconnect the display to recover.") }
        }
    }
}

private func displayChanged(_ display: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags, _ context: UnsafeMutableRawPointer?) {
    guard let context = context else { return }
    let watcher = Unmanaged<MonitorWatcher>.fromOpaque(context).takeUnretainedValue()
    // Debounce self-generated events; the periodic scan also catches late services.
    NSObject.cancelPreviousPerformRequests(withTarget: watcher, selector: #selector(MonitorWatcher.scan), object: nil)
    watcher.perform(#selector(MonitorWatcher.scan), with: nil, afterDelay: 1)
}

private func runCLI() throws -> Int32 {
    var mode = "--check"
    var exitWithParent = false
    let parentPID = getppid()
    var config = (NSHomeDirectory() as NSString).appendingPathComponent(".config/cowl/config.json")
    let arguments = CommandLine.arguments
    var index = 1
    while index < arguments.count {
        let argument = arguments[index]
        switch argument {
        case "--version": print("cowl 0.1.0"); return 0 // x-release-please-version
        case "--help":
            print("""
            Cowl — Hide unwanted monitor audio outputs from your Mac's audio menu

            Get started: cowl --setup

            Options:
              --setup        Choose monitors and save preferences (no display changes)
              --list         List connected monitor names (no config needed)
              --check        Check configured monitors without changing them (default)
              --watch        Hide audio while running; Ctrl-C restores owned overrides
              --watch-check  Watch connections without changing displays
              --reset        Request factory EDID reset; stop the watcher first
              --config FILE  Use a different configuration file
              --self-test    Run synthetic tests without accessing hardware
              --version      Show version

            Default config: ~/.config/cowl/config.json
            """)
            return 0
        case "--setup", "--list", "--list-json", "--validate", "--check", "--watch", "--watch-check", "--reset", "--self-test": mode = argument
        case "--config" where index + 1 < arguments.count: index += 1; config = arguments[index]
        case "--exit-with-parent": exitWithParent = true
        default: throw CowlError("Unknown or incomplete option: \(argument) (see --help)")
        }
        index += 1
    }
    if mode == "--self-test" { try selfTest(); return 0 }
    config = (config as NSString).expandingTildeInPath
    if !(config as NSString).isAbsolutePath { config = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(config) }
    config = (config as NSString).standardizingPath
    if mode == "--list-json" {
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: connectedNames()))
        print(""); return 0
    }
    if mode == "--list" {
        let names = try connectedNames()
        for name in names { print(name) }
        if names.isEmpty { print("No supported monitors found. Connect an HDMI/DisplayPort monitor and try again.") }
        return 0
    }
    if mode == "--setup" { try setup(config); return 0 }
    if exitWithParent && (parentPID == 1 || getppid() != parentPID) { return 0 }
    let configuration = try loadConfig(config)
    if mode == "--validate" { print("Configuration is valid."); return 0 }
    var lockFD: Int32 = -1
    defer { if lockFD >= 0 { close(lockFD) } }
    if mode == "--watch" || mode == "--reset" {
        // Retain the legacy lock location to exclude pre-Cowl watchers too.
        // Never unlink a live lock, and hold the descriptor through restoration.
        let directory = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/hide-monitor-audio")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        lockFD = open((directory as NSString).appendingPathComponent("watcher.lock"), O_CREAT | O_RDWR, 0o600)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            throw CowlError("Another Cowl or legacy hide-monitor-audio watcher/reset is running, or the lock is inaccessible. Stop the service before resetting manually.")
        }
    }
    let watcher = MonitorWatcher(rules: configuration.rules, mode: mode)
    signal(SIGINT, stopSignal); signal(SIGTERM, stopSignal); signal(SIGHUP, stopSignal)
    if mode == "--watch" || mode == "--watch-check" {
        print(mode == "--watch" ? "Watching configured monitors; overrides may flicker video. Ctrl-C resets owned overrides." : "Read-only watch: no EDID overrides or resets will be performed.")
        let context = Unmanaged.passUnretained(watcher).toOpaque()
        let result = CGDisplayRegisterReconfigurationCallback(displayChanged, context)
        if result != .success { warn("Display callback unavailable (\(result.rawValue)); using periodic scans.") }
        let timer = Timer.scheduledTimer(withTimeInterval: configuration.interval, repeats: true) { _ in watcher.scan() }
        watcher.scan()
        while stopping == 0 && (!exitWithParent || getppid() == parentPID) {
            autoreleasepool { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25)) }
        }
        timer.invalidate()
        CGDisplayRemoveReconfigurationCallback(displayChanged, context)
        NSObject.cancelPreviousPerformRequests(withTarget: watcher)
        watcher.restore()
    } else {
        watcher.scan()
        if watcher.states.isEmpty { print("No accessible configured displays connected; no changes made.") }
        if mode == "--check" { print("Read-only check complete; no display changes made.") }
    }
    return watcher.failed ? 1 : 0
}

do { exit(try runCLI()) }
catch { warn(error.localizedDescription); exit(1) }
