import AppKit
import Security

/// Finds new releases on GitHub and swaps the app for them. Nothing is installed unless it's signed with the same key as this copy.
@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()

    enum State: Equatable { case idle, checking, current, installing, found(String), failed(String) }
    @Published private(set) var state = State.idle

    /// Passed to the new copy after an automatic update, so it starts without sliding out.
    static let quietly = "--updated"
    static let page = URL(string: "https://github.com/prathameshfuke/sideslab/releases/latest")!
    nonisolated static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0" }
    /// Builds that aren't releases are all 0.0.0. They update when asked to, but not by themselves.
    static var isRelease: Bool { current != "0.0.0" }

    private struct Release: Decodable {
        struct Asset: Decodable { var name: String; var browser_download_url: URL }
        var tag_name: String
        var assets: [Asset]
    }
    private struct Problem: Error { let text: String; init(_ text: String) { self.text = text } }
    private var archive: URL?
    /// Not tried again by itself, or a Mac that can't update would try every few seconds.
    private var gaveUp: String?

    // MARK: Checking

    /// Called every few seconds. Looks once a day, and installs at a moment when you won't notice the restart.
    func tick(isFree: () -> Bool) {
        guard Self.isRelease else { return }
        let prefs = Prefs.shared
        if prefs.autoUpdate, case .found(let version) = state, version != gaveUp {
            if isFree() { Task { await install(quietly: true) } }
            return
        }
        guard state != .checking, state != .installing, Date.now.timeIntervalSince1970 - prefs.lastUpdateCheck > 86400 else { return }
        prefs.lastUpdateCheck = Date.now.timeIntervalSince1970
        Task {
            await check()
            if case .found(let version) = state, !prefs.autoUpdate, prefs.announcedUpdate != version {
                prefs.announcedUpdate = version
                Notifier.post("SideSlab \(version) is available", "Install it from Settings.", link: Self.page.absoluteString)
            }
        }
    }

    func check() async {
        guard state != .checking, state != .installing else { return }
        state = .checking
        let url = URL(string: "https://api.github.com/repos/prathameshfuke/sideslab/releases/latest")!
        guard let (data, _) = try? await Net.session.data(from: url), let release = try? JSONDecoder().decode(Release.self, from: data) else {
            state = .failed("Couldn't reach GitHub.")
            return
        }
        let version = release.tag_name.trimmingCharacters(in: .letters)
        archive = release.assets.first { $0.name == "SideSlab.zip" }?.browser_download_url
        state = archive != nil && Self.isNewer(version, than: Self.current) ? .found(version) : .current
    }

    // MARK: Installing

    func install(quietly: Bool = false) async {
        guard case .found(let version) = state, let archive else { return }
        state = .installing
        do {
            try await replace(with: archive, version: version)
            try relaunch(quietly: quietly)
        } catch {
            gaveUp = version
            let text = (error as? Problem)?.text ?? "Couldn't install the update."
            state = .failed(text)
            if quietly { Notifier.post("SideSlab couldn't update itself", text + " Click to download \(version) instead.", link: Self.page.absoluteString) }
        }
    }

    private func replace(with archive: URL, version: String) async throws {
        let app = Bundle.main.bundleURL, files = FileManager.default
        // macOS runs apps opened from a disk image or the Downloads folder in a read-only place.
        guard app.pathExtension == "app", files.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw Problem("Move SideSlab to your Applications folder first.")
        }
        guard let mine = Self.requirement() else { throw Problem("This copy isn't signed.") }
        // On the same disk as the app, so the swap is a rename and can't stop halfway.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }
        guard let (file, reply) = try? await Net.session.download(from: archive), (reply as? HTTPURLResponse)?.statusCode == 200 else {
            throw Problem("The download didn't finish.")
        }
        let zip = folder.appendingPathComponent("SideSlab.zip"), out = folder.appendingPathComponent("new")
        try files.moveItem(at: file, to: zip)
        _ = try await Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path], timeout: 60)
        let new = out.appendingPathComponent("SideSlab.app")
        let isGood = await Task.detached { Self.isTrusted(new, mine) && Self.version(of: new) == version && Self.isNewer(version, than: Self.current) }.value
        guard isGood else { throw Problem("The download didn't pass its signature check, so it wasn't installed.") }
        do { _ = try files.replaceItemAt(app, withItemAt: new) } catch { throw Problem("macOS didn't let SideSlab replace itself.") }
    }

    /// Opens the new copy as soon as this one has quit.
    private func relaunch(quietly: Bool) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; if [ -n \"$3\" ]; then /usr/bin/open -g \"$2\" --args \"$3\"; else /usr/bin/open \"$2\"; fi",
                            "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath, quietly ? Self.quietly : ""]
        do { try helper.run() } catch { throw Problem("The update is installed. Quit SideSlab and open it again to use it.") }
        NSApp.terminate(nil)
    }

    // MARK: Trust

    nonisolated static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    nonisolated static func version(of app: URL) -> String? {
        // Read from disk, because Bundle remembers what used to be at a path.
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    /// What macOS uses to tell that two copies are the same app: its identifier and signing key.
    nonisolated static func requirement() -> SecRequirement? {
        var me: SecCode?, onDisk: SecStaticCode?, requirement: SecRequirement?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &onDisk) == errSecSuccess, let onDisk,
              SecCodeCopyDesignatedRequirement(onDisk, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    /// True when every file is intact and the app meets the requirement.
    nonisolated static func isTrusted(_ app: URL, _ requirement: SecRequirement) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess
    }
}
