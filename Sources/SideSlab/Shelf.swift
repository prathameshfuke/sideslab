import SwiftUI

/// Files you've parked. It keeps where they are, not copies, so nothing takes up extra space.
@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var files = Prefs.shared.shelf.map { URL(fileURLWithPath: $0) }

    /// False when there was nothing to keep.
    @discardableResult func add(_ urls: [URL]) -> Bool {
        let new = urls.filter { $0.isFileURL && !$0.path.contains("\n") }.map(\.standardizedFileURL)
        guard !new.isEmpty else { return false }
        save(Self.adding(new, to: files))
        return true
    }

    /// Newest first, no repeats, 30 at most.
    nonisolated static func adding(_ new: [URL], to old: [URL]) -> [URL] {
        var seen = Set<String>()
        return Array((new + old).filter { seen.insert($0.path).inserted }.prefix(30))
    }

    func remove(_ file: URL) { save(files.filter { $0 != file }) }
    func clear() { save([]) }

    /// Lets go of files that were moved or deleted.
    func refresh() {
        let left = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        if left != files { save(left) }
    }

    func airDrop() {
        let here = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: here) else { return NSSound.beep() }
        NSApp.activate()
        service.perform(withItems: here)
    }

    private func save(_ list: [URL]) {
        withAnimation(.snappy(duration: 0.3)) { files = list }
        Prefs.shared.shelf = list.map(\.path)
    }
}

/// The invisible sliver on the screen edge. Dragging a file onto it opens the shelf.
final class EdgeView: NSView {
    var onDrag: () -> Bool = { false }
    var onDrop: ([URL]) -> Bool = { _ in false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { onDrag() ? .copy : [] }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop(sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
    }
}

struct ShelfPage: View {
    @ObservedObject var store: ShelfStore

    var body: some View {
        if store.files.isEmpty {
            Prompt(title: "Park files here", text: "Drag files to the edge of the screen and drop them in. Drag them out again wherever you need them.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(store.files.count == 1 ? "1 file" : "\(store.files.count) files").foregroundStyle(Color.soft)
                    Spacer()
                    Button("AirDrop") { store.airDrop() }.buttonStyle(Pill(quiet: true))
                    Button("Clear") { store.clear() }.buttonStyle(Pill(quiet: true)).help("Takes them off the shelf. The files stay where they are.")
                }
                ScrollView(.vertical) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
                        ForEach(store.files, id: \.self) { ShelfItem(file: $0, store: store) }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

private struct ShelfItem: View {
    let file: URL
    let store: ShelfStore

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 38, height: 38)
            Text(file.lastPathComponent).font(.system(size: 10)).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: file as NSURL) }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(file) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(file) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            Button("Copy path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file.path, forType: .string)
            }
            Button("Take off the shelf") { store.remove(file) }
        }
        .help(file.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { NSWorkspace.shared.open(file) }
    }
}
