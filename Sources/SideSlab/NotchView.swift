import SwiftUI

enum Tab: Int, CaseIterable, Identifiable {
    // The last tab is saved by number, so new ones go at the end.
    case claude, github, day, music, clipboard, shelf, mac, find

    var id: Int { rawValue }
    var key: String { String(describing: self) }

    var title: String {
        switch self {
        case .claude: return "Claude"
        case .github: return "GitHub"
        case .day: return "Day"
        case .music: return "Music"
        case .clipboard: return "Clipboard"
        case .shelf: return "Shelf"
        case .mac: return "Mac"
        case .find: return "Find"
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "gauge.with.dots.needle.50percent"
        case .github: return "arrow.triangle.branch"
        case .day: return "calendar"
        case .music: return "music.note"
        case .clipboard: return "doc.on.clipboard"
        case .shelf: return "tray"
        case .mac: return "laptopcomputer"
        case .find: return "magnifyingglass"
        }
    }

    var height: CGFloat {
        switch self {
        case .claude, .github, .mac, .find: return 284
        case .day: return 246
        case .music: return 212
        case .clipboard, .shelf: return 232
        }
    }

    /// Tabs with a list need vertical swipes for scrolling.
    var scrolls: Bool { self != .day && self != .music }

    static let maxHeight: CGFloat = 284
}

struct NotchView: View {
    @ObservedObject var drawer: Drawer
    @ObservedObject private var prefs = Prefs.shared
    let model: AppModel

    static let width: CGFloat = 320

    var body: some View {
        let vertical = drawer.side.isVertical
        let height = drawer.pose.height + drawer.topInset
        let shape = NotchShape(
            side: drawer.side, progress: drawer.pose.progress, spread: drawer.pose.spread,
            length: vertical ? height : Self.width, depth: vertical ? Self.width : height)
        // The content comes into focus just behind the edge of the notch.
        let shown = min(1, max(0, (drawer.pose.progress - 0.35) / 0.55))
        ZStack(alignment: drawer.side.alignment) {
            shape.fill(.black)
            // Pages only exist while the notch is out, so a closed notch holds no views.
            if drawer.pose.progress > 0 { VStack(spacing: 0) {
                PageStack(tab: drawer.tab, direction: drawer.direction, model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                TabBar(tab: drawer.tab, tabs: prefs.tabs, select: drawer.select, openSettings: model.openSettings)
            }
            .padding(.top, drawer.topInset)
            .frame(width: Self.width, height: height)
            // Shrinks with the notch as it gathers, instead of being cut off by it.
            .scaleEffect(0.82 + 0.18 * min(shown, max(0, drawer.pose.spread)), anchor: drawer.side.anchor)
            .offset(drawer.side.outward(by: (1 - shown) * 26))
            .blur(radius: (1 - shown) * 9)
            .opacity(shown) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: drawer.side.alignment)
        .overlay {
            // Light catches the rim and fades out where the notch meets the screen edge.
            shape.stroke(LinearGradient(colors: [.clear, .white.opacity(0.3)], startPoint: drawer.side.anchor, endPoint: drawer.side.far), lineWidth: 1.5)
        }
        .clipShape(shape)
        .contentShape(shape)
        .dropDestination(for: URL.self) { urls, _ in
            guard !prefs.isHidden(.shelf), model.shelf.add(urls) else { return false }
            drawer.select(.shelf)
            return true
        }
        .contextMenu {
            Button("Settings…", action: model.openSettings)
            Button("Quit SideSlab") { NSApp.terminate(nil) }
        }
        .foregroundStyle(.white)
        .font(.system(size: 13))
        .environment(\.colorScheme, .dark)
    }
}

extension Side {
    var anchor: UnitPoint {
        switch self {
        case .left: return .leading
        case .right: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }

    var far: UnitPoint {
        switch self {
        case .left: return .trailing
        case .right: return .leading
        case .top: return .bottom
        case .bottom: return .top
        }
    }

    func outward(by d: CGFloat) -> CGSize {
        switch self {
        case .left: return CGSize(width: -d, height: 0)
        case .right: return CGSize(width: d, height: 0)
        case .top: return CGSize(width: 0, height: -d)
        case .bottom: return CGSize(width: 0, height: d)
        }
    }
}

/// Separate from NotchView so pages don't rebuild on every animation frame.
private struct PageStack: View, Equatable {
    let tab: Tab
    let direction: CGFloat
    let model: AppModel

    nonisolated static func == (a: Self, b: Self) -> Bool { a.tab == b.tab && a.direction == b.direction }

    var body: some View {
        ZStack(alignment: .top) {
            page
                .padding(EdgeInsets(top: 18, leading: 20, bottom: 6, trailing: 20))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(tab)
                .transition(.asymmetric(
                    insertion: .modifier(active: Slide(x: 36 * direction, hidden: 1), identity: Slide(x: 0, hidden: 0)),
                    removal: .modifier(active: Slide(x: -36 * direction, hidden: 1), identity: Slide(x: 0, hidden: 0))))
        }
        .clipped()
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .claude: ClaudePage(store: model.claude, approvals: model.approvals, close: { model.drawer?.close() })
        case .github: GitHubPage(store: model.github, local: model.local, openSettings: model.openSettings)
        case .day: DayPage(calendar: model.calendar, timer: model.timer, awake: model.awake)
        case .music: MusicPage(store: model.music)
        case .shelf: ShelfPage(store: model.shelf)
        case .mac: MacPage(store: model.mac, local: model.local)
        case .find: FindPage(store: model.find)
        case .clipboard: ClipboardPage(store: model.clipboard, close: { model.drawer?.close() })
        }
    }
}

private struct Slide: ViewModifier {
    let x: CGFloat
    let hidden: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: x).blur(radius: hidden * 6).opacity(1 - hidden)
    }
}

private struct TabBar: View {
    let tab: Tab
    let tabs: [Tab]
    let select: (Tab) -> Void
    let openSettings: () -> Void
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { item in
                Button { select(item) } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(tab == item ? Color.white : Color.soft)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if tab == item {
                                Capsule().fill(Color.raised).matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(Press())
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.soft)
                    .frame(width: 38, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }
}

// MARK: Shared pieces

extension Color {
    static let soft = Color(white: 0.65)
    static let raised = Color(white: 0.18)
}

/// Shrinks a little while pressed, like controls on iPhone.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
    }
}

struct Pill: ButtonStyle {
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        Press().makeBody(configuration: configuration)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(quiet ? Color.white : Color.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(quiet ? Color.raised : Color.white, in: Capsule())
            .fixedSize()
    }
}

/// A row that lights up under the pointer.
struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white)
                        .opacity(configuration.isPressed ? 0.18 : isHovered ? 0.1 : 0)
                        .padding(.horizontal, -8)
                }
                .scaleEffect(configuration.isPressed ? 0.98 : 1)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

/// A row of fine ticks, like a gauge. The last lit tick grows as the value does.
struct Ticks: Shape {
    var value: Double
    var animatableData: Double { get { value } set { value = newValue } }

    func path(in rect: CGRect) -> Path {
        let width: CGFloat = 2, count = max(1, Int((rect.width + 3) / 5))
        let step = count > 1 ? (rect.width - width) / CGFloat(count - 1) : 0
        let lit = min(1, max(0, value)) * Double(count)
        var path = Path()
        for i in 0..<count where Double(i) < lit {
            let tall = rect.height * min(1, lit - Double(i))
            path.addRoundedRect(in: CGRect(x: rect.minX + CGFloat(i) * step, y: rect.maxY - tall, width: width, height: tall),
                                cornerSize: CGSize(width: 1, height: 1))
        }
        return path
    }
}

struct Meter: View {
    let value: Double
    var height: CGFloat = 9
    @State private var shown = 0.0

    var body: some View {
        ZStack {
            Ticks(value: 1).fill(Color(white: 0.25))
            Ticks(value: shown).fill(.white).shadow(color: .white.opacity(0.45), radius: 3)
        }
        .frame(height: height)
        .onAppear { sweep() }
        .onChange(of: value) { sweep() }
        .accessibilityHidden(true)
    }

    private func sweep() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { shown = value } else {
            withAnimation(.spring(duration: 0.8, bounce: 0.15)) { shown = value }
        }
    }
}

/// What a tab shows before it's connected or when it's empty.
struct Prompt: View {
    let title: String
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(text).font(.system(size: 12)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button, action: action).buttonStyle(Pill()).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Rows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) { content }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
    }
}
