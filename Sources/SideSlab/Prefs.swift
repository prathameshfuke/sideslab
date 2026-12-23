import SwiftUI

enum MotionStyle: String, CaseIterable {
    case smooth, fluid, bouncy

    var stiffness: CGFloat {
        switch self {
        case .smooth: return 380
        case .fluid: return 480
        case .bouncy: return 520
        }
    }

    /// 1 stops without overshoot, lower values bounce more.
    var dampingRatio: CGFloat {
        switch self {
        case .smooth: return 1
        case .fluid: return 0.74
        case .bouncy: return 0.52
        }
    }

    /// Closing mirrors opening: the notch gathers into a drop first, then the edge pulls it in.
    func tune(open: inout Spring, wide: inout Spring, closing: Bool) {
        if closing {
            // This spring would swing past the edge, so it arrives with speed instead of creeping in. The drawer stops it there.
            open.tune(stiffness: stiffness * 0.45, ratio: 0.62)
            wide.tune(stiffness: stiffness * 1.2, ratio: 1)
        } else {
            open.tune(stiffness: stiffness, ratio: dampingRatio)
            wide.tune(stiffness: stiffness * 0.7, ratio: min(1, dampingRatio + 0.06))
        }
    }
}

/// Every setting, stored in UserDefaults under the property's key.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()

    @AppStorage("side") var side: Side = .left
    @AppStorage("shortcut") var shortcut: Shortcut = .standard
    @AppStorage("findShortcut") var findShortcut: Shortcut = .find
    @AppStorage("windowGap") var windowGap = 0
    @AppStorage("expands") var expands = false
    @AppStorage("favorites") private var favoriteText = ""
    @AppStorage("aliases") private var aliasText = ""
    @AppStorage("commandKeys") private var commandKeyText = ""
    @AppStorage("pins") private var pinText = ""
    @AppStorage("blockedApps") private var blockedText = ""
    @AppStorage("windowKeys") var windowKeys = false
    @AppStorage("saved") private var savedText = ""
    @AppStorage("motion") var motion: MotionStyle = .fluid
    @AppStorage("sensitivity") var sensitivity = 1.0
    @AppStorage("haptics") var haptics = true
    @AppStorage("lastTab") var lastTab: Tab = .claude
    @AppStorage("hiddenTabs") private var hiddenTabs = ""

    @AppStorage("claudeAccounts") private var accountText = ""
    @AppStorage("githubAccount") var githubAccount = ""
    @AppStorage("autoRepos") var autoRepos = true
    @AppStorage("repos") private var repoText = ""
    @AppStorage("codeFolders") private var folderText = Prefs.defaultFolders

    @AppStorage("alertBuilds") var alertBuilds = true
    @AppStorage("alertPassed") var alertPassed = true
    @AppStorage("alertDisk") var alertDisk = true
    @AppStorage("shelf") private var shelfText = ""
    @AppStorage("alertPulls") var alertPulls = true
    @AppStorage("alertAgents") var alertAgents = true
    @AppStorage("popAgents") var popAgents = true
    @AppStorage("alertFinished") var alertFinished = true
    @AppStorage("quietFullScreen") var quietFullScreen = true
    @AppStorage("quietOnCalls") var quietOnCalls = true
    @AppStorage("alertTimer") var alertTimer = true

    @AppStorage("autoUpdate") var autoUpdate = true
    @AppStorage("lastUpdateCheck") var lastUpdateCheck = 0.0
    @AppStorage("announcedUpdate") var announcedUpdate = ""

    @AppStorage("focusMinutes") var focusMinutes = 25
    @AppStorage("breakMinutes") var breakMinutes = 5
    @AppStorage("note") var note = ""
    @AppStorage("clipboardOn") var clipboardOn = false
    @AppStorage("clipboardLimit") var clipboardLimit = 20

    var tabs: [Tab] { Tab.allCases.filter { !isHidden($0) } }

    func isHidden(_ tab: Tab) -> Bool { hiddenTabs.split(separator: ",").contains(Substring(tab.key)) }

    func set(_ tab: Tab, hidden: Bool) {
        // Keep at least one tab, or the notch opens empty.
        if hidden, tabs.count <= 1 { return }
        var keys = Set(hiddenTabs.split(separator: ",").map(String.init))
        if hidden { keys.insert(tab.key) } else { keys.remove(tab.key) }
        hiddenTabs = keys.sorted().joined(separator: ",")
    }

    var repos: [String] {
        get { repoText.split(separator: "\n").map(String.init) }
        set { repoText = newValue.joined(separator: "\n") }
    }

    /// Settings folders of added Claude accounts.
    var accountFolders: [String] {
        get { accountText.split(separator: "\n").map(String.init) }
        set { accountText = newValue.joined(separator: "\n") }
    }

    var shelf: [String] {
        get { shelfText.split(separator: "\n").map(String.init) }
        set { shelfText = newValue.joined(separator: "\n") }
    }

    /// Links and snippets for the Find tab.
    var saved: [Saved] {
        get { savedText.isEmpty ? Saved.starters : (try? JSONDecoder().decode([Saved].self, from: Data(savedText.utf8))) ?? [] }
        set { if let data = try? JSONEncoder().encode(newValue) { savedText = String(decoding: data, as: UTF8.self) } }
    }

    /// Commands kept at the top of Find, by id.
    var favorites: [String] { get { Self.read(favoriteText) ?? [] } set { favoriteText = Self.write(newValue) } }
    /// Short names for commands, by id.
    var aliases: [String: String] { get { Self.read(aliasText) ?? [:] } set { aliasText = Self.write(newValue) } }
    /// Shortcuts for commands, by id.
    var commandKeys: [String: String] { get { Self.read(commandKeyText) ?? [:] } set { commandKeyText = Self.write(newValue) } }
    /// Pinned clipboard text.
    var pins: [String] { get { Self.read(pinText) ?? [] } set { pinText = Self.write(newValue) } }
    /// Apps hidden during a focus session, by bundle id.
    var blocked: [String] { get { Self.read(blockedText) ?? [] } set { blockedText = Self.write(newValue) } }

    private static func read<T: Decodable>(_ text: String) -> T? { try? JSONDecoder().decode(T.self, from: Data(text.utf8)) }
    private static func write(_ value: some Encodable) -> String { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    var folders: [String] {
        get { folderText.split(separator: "\n").map(String.init) }
        set { folderText = newValue.joined(separator: "\n") }
    }

    private static var defaultFolders: String {
        ["projects", "Developer", "code", "dev", "src", "repos"]
            .map { NSHomeDirectory() + "/" + $0 }
            .filter { FileManager.default.fileExists(atPath: $0) }
            .joined(separator: "\n")
    }
}
