import Contacts
import CoreServices
import CoreWLAN
import EventKit
import SwiftUI

/// The lists you can open inside Find.
enum Mode: Equatable {
    case root, clipboard, emoji, windows, menus, processes, files, schedule, contacts, notes

    var prompt: String {
        switch self {
        case .root: return "Apps, files, commands, 12*7"
        case .clipboard: return "Search what you copied"
        case .emoji: return "Search emoji and symbols"
        case .windows: return "Search open windows"
        case .menus: return "Search this app's menus"
        case .processes: return "Search running processes"
        case .files: return "Search names and contents"
        case .schedule: return "Search your week"
        case .contacts: return "Search contacts"
        case .notes: return "Search notes"
        }
    }

    @MainActor var empty: String {
        switch self {
        case .root: return "Nothing found"
        case .clipboard: return Prefs.shared.clipboardOn ? "Nothing copied yet" : "Clipboard history is off. Turn it on in the Clipboard tab."
        case .windows, .menus: return Desk.isAllowed ? "Nothing found" : "Allow Accessibility access in Settings > Find to use this."
        case .files: return "Type at least 2 letters"
        case .schedule: return "Nothing coming up. Connect your calendar in the Day tab."
        case .contacts: return "No contacts, or access is off in System Settings"
        case .notes: return "No notes yet"
        case .emoji, .processes: return "Nothing found"
        }
    }
}

enum Emoji {
    struct Item { var text: String; var name: String; var words: String; var tones: [String] }

    // Unicode names are precise but not what people type.
    private static let extra: [UInt32: String] = [
        0x1F602: "lol laugh haha", 0x1F923: "lol laugh rofl", 0x1F44D: "yes ok like +1 lgtm", 0x1F44E: "no dislike -1", 0x2764: "love", 0x1F525: "lit hot fire", 0x1F389: "tada celebrate congrats",
        0x1F680: "launch ship deploy", 0x1F64F: "thanks please pray", 0x1F62D: "cry sad", 0x1F60D: "love", 0x1F914: "think hmm", 0x1F440: "look see eyes", 0x2705: "done check yes",
        0x274C: "no wrong x", 0x1F41B: "bug", 0x1F605: "phew sweat", 0x1F60E: "cool", 0x1F44F: "clap bravo", 0x1F4AF: "100 perfect", 0x1F937: "shrug idk", 0x1F926: "facepalm", 0x1F973: "party",
        0x1F622: "sad cry", 0x1F621: "angry mad", 0x1F44B: "hi hello bye wave", 0x1F4AA: "strong flex", 0x1F642: "smile", 0x1F609: "wink", 0x26A0: "warning alert", 0x1F6A8: "alert siren", 0x1F480: "dead skull",
        0x2318: "command cmd", 0x2325: "option alt", 0x2303: "control ctrl", 0x21E7: "shift", 0x23CE: "enter return", 0x2192: "arrow right", 0x2190: "arrow left", 0x2014: "dash", 0x2026: "dots",
    ]

    /// Built from the names macOS already has, so there's no list to ship.
    static func all() -> [Item] {
        var all: [Item] = []
        for value in Array(0x1F300...0x1FAFF) + Array(0x2600...0x27BF) + Array(0x231A...0x23FF) + Array(0x1F004...0x1F251) + [0x203C, 0x2049, 0x2B50, 0x2B55, 0x2B1B, 0x2B1C] {
            guard let scalar = Unicode.Scalar(UInt32(value)), scalar.properties.isEmoji, !scalar.properties.isEmojiModifier, let name = scalar.properties.name,
                  !(0x1F1E6...0x1F1FF).contains(value) else { continue }
            let text = scalar.properties.isEmojiPresentation ? String(scalar) : String(scalar) + "\u{FE0F}"
            let tones = scalar.properties.isEmojiModifierBase ? (0x1F3FB...0x1F3FF).map { String(scalar) + String(Unicode.Scalar(UInt32($0))!) } : []
            all.append(Item(text: text, name: name.capitalized(with: nil), words: extra[scalar.value] ?? "", tones: tones))
        }
        for region in Locale.Region.isoRegions where region.identifier.count == 2 && region.subRegions.isEmpty {
            let flag = String(String.UnicodeScalarView(region.identifier.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }))
            if let name = Locale(identifier: "en_US").localizedString(forRegionCode: region.identifier) { all.append(Item(text: flag, name: "Flag of " + name, words: "flag \(region.identifier)", tones: [])) }
        }
        for value in Array(0x2010...0x203E) + Array(0x20A0...0x20BF) + Array(0x2100...0x214F) + Array(0x2190...0x22FF) + Array(0x2300...0x2328) + Array(0x2460...0x24FF) + Array(0x25A0...0x25FF) + Array(0xA1...0xBF) + Array(0x391...0x3C9) {
            guard let scalar = Unicode.Scalar(UInt32(value)), !scalar.properties.isEmojiPresentation, let name = scalar.properties.name,
                  ![.format, .control, .lineSeparator, .paragraphSeparator, .spaceSeparator].contains(scalar.properties.generalCategory) else { continue }
            all.append(Item(text: String(scalar), name: name.capitalized(with: nil), words: "symbol " + (extra[scalar.value] ?? ""), tones: []))
        }
        var seen = Set<String>() // the ranges overlap a little
        return all.filter { seen.insert($0.text).inserted }
    }
}

struct RunningProcess: Equatable {
    var pid: Int32, cpu: Double, memory: Int, name: String

    /// Reads `ps -xceo pid=,pcpu=,rss=,comm=`.
    static func parse(_ text: String) -> [RunningProcess] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")), let memory = Int(parts[2]) else { return nil }
            return RunningProcess(pid: pid, cpu: cpu, memory: memory, name: parts[3].trimmingCharacters(in: .whitespaces))
        }.sorted { ($0.cpu, $0.memory) > ($1.cpu, $1.memory) }
    }

    /// Only if that number still belongs to the same program.
    func stop(force: Bool) async {
        let now = (try? await Shell.run("/bin/ps", ["-p", "\(pid)", "-co", "comm="]))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if now == name { kill(pid, force ? SIGKILL : SIGTERM) } else { await MainActor.run { NSSound.beep() } }
    }
}

/// Raycast's script commands: any program in the folder, named by a comment such as "# @raycast.title Deploy".
struct Script {
    var file: URL
    var title: String
    var isQuiet: Bool

    static let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/SideSlab/Scripts")

    static func all() -> [Script] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { !$0.lastPathComponent.hasPrefix(".") && !$0.hasDirectoryPath && FileManager.default.isExecutableFile(atPath: $0.path) }
            .map { file in
                let head = (try? FileHandle(forReadingFrom: file)).flatMap { try? $0.read(upToCount: 4096) } ?? Data()
                return Script(file: file, head: String(decoding: head, as: UTF8.self))
            }
    }

    init(file: URL, head: String) {
        self.file = file
        title = head.firstMatch(of: #/@raycast\.title[ \t]+(.+)/#).map { $0.1.trimmingCharacters(in: .whitespaces) } ?? file.deletingPathExtension().lastPathComponent
        isQuiet = head.contains(#/@raycast\.mode[ \t]+silent/#)
    }
}

/// Everything under "System" in Find.
@MainActor
enum Mac {
    static func volume(_ change: Int) { quietly("set volume output volume ((output volume of (get volume settings)) + (\(change)))") }
    static func setVolume(_ level: Int) { quietly("set volume output volume \(level)") }
    static func mute() { quietly("set volume output muted (not (output muted of (get volume settings)))") }

    /// These need no permission and take a few milliseconds, so they run right here.
    private static func quietly(_ source: String) {
        var problem: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&problem)
        if problem != nil { NSSound.beep() }
    }

    static func confirm(_ title: String, _ text: String, _ button: String) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func sleep() { Task { _ = try? await Shell.run("/usr/bin/pmset", ["sleepnow"]) } }

    static func end(_ word: String) {
        let names = ["restart": "Restart", "shut down": "Shut down", "log out": "Log out"]
        guard confirm("\(names[word] ?? word) this Mac?", "Apps with unsaved work will ask you first.", names[word] ?? word) else { return }
        Desk.script("tell application \"System Events\" to \(word)")
    }

    static var others: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current && $0 != NSWorkspace.shared.frontmostApplication }
    }

    static func hideOthers() { others.forEach { $0.hide() } }
    static func showAll() { others.forEach { $0.unhide() } }

    static func quitOthers() {
        let apps = others.filter { $0.bundleIdentifier != "com.apple.finder" }
        guard !apps.isEmpty, confirm("Quit \(apps.count == 1 ? "1 app" : "\(apps.count) apps")?", "Everything except the app you're using. Apps with unsaved work will ask you first.", "Quit apps") else { return }
        apps.forEach { $0.terminate() }
    }

    static func toggleWiFi() {
        guard let wifi = CWWiFiClient.shared().interface() else { return NSSound.beep() }
        do { try wifi.setPower(!wifi.powerOn()) } catch { Notifier.explain("Couldn't switch Wi-Fi", error.localizedDescription) }
    }

    static func ejectAll() {
        let drives = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsEjectableKey, .volumeIsRemovableKey], options: .skipHiddenVolumes) ?? []
        let mine = drives.filter { (try? $0.resourceValues(forKeys: [.volumeIsEjectableKey]).volumeIsEjectable) == true }
        guard !mine.isEmpty else { return Notifier.explain("Nothing to eject", "No external disks are connected.") }
        for drive in mine {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: drive) } catch { Notifier.explain("Couldn't eject \(drive.lastPathComponent)", error.localizedDescription) }
        }
    }

    /// Finder only reads this when it starts, so it has to restart.
    static func toggleHiddenFiles() {
        Task {
            let now = (try? await Shell.run("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"]))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            _ = try? await Shell.run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", ["1", "true", "yes"].contains(now) ? "false" : "true"])
            _ = try? await Shell.run("/usr/bin/killall", ["Finder"])
        }
    }

    static func toggleStageManager() {
        Task {
            let now = (try? await Shell.run("/usr/bin/defaults", ["read", "com.apple.WindowManager", "GloballyEnabled"]))?.trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try? await Shell.run("/usr/bin/defaults", ["write", "com.apple.WindowManager", "GloballyEnabled", "-bool", now == "1" ? "false" : "true"])
        }
    }

    /// Lets you select part of the screen. Nil when you press Esc.
    static func screenshot() async -> Data? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try? await Shell.run("/usr/sbin/screencapture", ["-i", "-x", file.path], timeout: 120)
        return try? Data(contentsOf: file)
    }

    static let panes: [(String, String, String)] = [
        ("Wi-Fi", "com.apple.wifi-settings-extension", "network"), ("Bluetooth", "com.apple.BluetoothSettings", ""), ("Network", "com.apple.Network-Settings.extension", "vpn dns"),
        ("Notifications", "com.apple.Notifications-Settings.extension", "alerts"), ("Sound", "com.apple.Sound-Settings.extension", "audio volume microphone"), ("Focus", "com.apple.Focus-Settings.extension", "do not disturb"),
        ("Displays", "com.apple.Displays-Settings.extension", "screen resolution night shift"), ("Battery", "com.apple.Battery-Settings.extension", "power"), ("Wallpaper", "com.apple.Wallpaper-Settings.extension", ""),
        ("Appearance", "com.apple.Appearance-Settings.extension", "dark light"), ("Desktop & Dock", "com.apple.Desktop-Settings.extension", "stage manager"), ("Keyboard", "com.apple.Keyboard-Settings.extension", "shortcuts"),
        ("Trackpad", "com.apple.Trackpad-Settings.extension", "gestures"), ("Mouse", "com.apple.Mouse-Settings.extension", ""), ("Privacy & Security", "com.apple.settings.PrivacySecurity.extension", "permissions"),
        ("Accessibility", "com.apple.Accessibility-Settings.extension", ""), ("Login Items", "com.apple.LoginItems-Settings.extension", "startup"), ("Software Update", "com.apple.Software-Update-Settings.extension", "macos"),
        ("Storage", "com.apple.settings.Storage", "disk space"), ("Lock Screen", "com.apple.Lock-Screen-Settings.extension", ""), ("Users & Groups", "com.apple.Users-Groups-Settings.extension", ""),
        ("Internet Accounts", "com.apple.Internet-Accounts-Settings.extension", "mail calendar"), ("Date & Time", "com.apple.Date-Time-Settings.extension", "clock"),
    ]

    static func contacts() async -> [CNContact] {
        guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return [] }
        return await Task.detached(priority: .userInitiated) {
            var all: [CNContact] = []
            let ask = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactEmailAddressesKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor])
            ask.sortOrder = .userDefault
            try? CNContactStore().enumerateContacts(with: ask) { contact, _ in all.append(contact) }
            return all
        }.value
    }

    /// "buy milk tomorrow at 5pm" becomes a reminder with that time.
    static func remind(_ text: String) async {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true, let list = store.defaultCalendarForNewReminders() else {
            return Notifier.explain("Couldn't add the reminder", "Allow SideSlab under System Settings > Privacy & Security > Reminders.")
        }
        let (title, date) = split(text)
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = list
        if let date {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            reminder.addAlarm(EKAlarm(absoluteDate: date))
        }
        do {
            try store.save(reminder, commit: true)
            Notifier.post("Reminder added", title + (date.map { ", " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
        } catch { Notifier.explain("Couldn't add the reminder", error.localizedDescription) }
    }

    nonisolated static func split(_ text: String) -> (String, Date?) {
        let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        guard let match = finder?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range, in: text) else { return (text, nil) }
        let rest = text.replacingCharacters(in: range, with: "").replacing(#/\s+(?:at|on|by)?\s*$/#, with: "").trimmingCharacters(in: .whitespaces)
        return (rest.isEmpty ? text : rest, match.date)
    }

    nonisolated static func define(_ word: String) -> String? {
        DCSCopyTextDefinition(nil, word as CFString, CFRange(location: 0, length: (word as NSString).length))?.takeRetainedValue() as String?
    }
}
