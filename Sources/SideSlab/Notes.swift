import SwiftUI

/// Notes are plain text files, so any editor can open them.
@MainActor
enum Notes {
    static let folder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/SideSlab/Notes")
    private static var panel: NSPanel?
    private static var closing: NSObjectProtocol?

    static func all() -> [(file: URL, title: String, text: String)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func changed(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return files.filter { ["md", "txt"].contains($0.pathExtension) }.sorted { changed($0) > changed($1) }.map { file in
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            let first = text.split(separator: "\n").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) } ?? ""
            return (file, first.isEmpty ? "Empty note" : String(first.prefix(80)), text)
        }
    }

    static func create(_ text: String = "") {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let file = folder.appendingPathComponent(name + ".md")
        do { try text.write(to: file, atomically: true, encoding: .utf8) } catch {
            return Notifier.explain("Couldn't create the note", error.localizedDescription)
        }
        open(file)
    }

    /// Floats above other windows until you close it.
    static func open(_ file: URL) {
        panel?.close()
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 340, height: 280), styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Note"
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .black
        panel.contentView = NSHostingView(rootView: NoteEditor(file: file))
        panel.setFrameAutosaveName("note")
        if panel.frame.origin == .zero { panel.center() }
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { _ in
            MainActor.assumeIsolated {
                if let closing { NotificationCenter.default.removeObserver(closing) }
                closing = nil
                Self.panel = nil
            }
        }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }
}

private struct NoteEditor: View {
    let file: URL
    @State private var text: String
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    init(file: URL) {
        self.file = file
        _text = State(initialValue: (try? String(contentsOf: file, encoding: .utf8)) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextEditor(text: $text).font(.system(size: 14)).scrollContentBackground(.hidden).padding(10).focused($isTyping)
            if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(.secondary).padding(10) }
        }
        .background(.black)
        .onAppear { isTyping = true }
        // Small files, so saving on every change is cheap and nothing can be lost.
        .onChange(of: text) { _, new in
            do { try new.write(to: file, atomically: true, encoding: .utf8); problem = nil } catch { problem = "Not saved. \(error.localizedDescription)" }
        }
    }
}
