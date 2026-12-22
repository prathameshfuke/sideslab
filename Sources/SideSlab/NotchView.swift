import SwiftUI

enum Tab: Int, CaseIterable, Identifiable {
    case claude, github, day, music, clipboard

    var id: Int { rawValue }
    var key: String { String(describing: self) }

    var title: String {
        switch self {
        case .claude: return "Claude"
        case .github: return "GitHub"
        case .day: return "Day"
        case .music: return "Music"
        case .clipboard: return "Clipboard"
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "gauge.with.dots.needle.50percent"
        case .github: return "arrow.triangle.branch"
        case .day: return "calendar"
        case .music: return "music.note"
        case .clipboard: return "doc.on.clipboard"
        }
    }

    var height: CGFloat {
        switch self {
        case .claude, .github: return 244
        case .day: return 238
        case .music: return 156
        case .clipboard: return 232
        }
    }

    /// Tabs with a list need vertical swipes for scrolling.
    var scrolls: Bool { self == .claude || self == .github || self == .clipboard }

    static let maxHeight: CGFloat = 244
}

struct NotchView: View {
    @ObservedObject var drawer: Drawer
    @ObservedObject private var prefs = Prefs.shared
    let model: AppModel

    static let width: CGFloat = 320

    var body: some View {
        let vertical = drawer.side.isVertical
        let height = drawer.height + drawer.topInset
        let shape = NotchShape(
            side: drawer.side, progress: drawer.progress, spread: drawer.spread,
            length: vertical ? height : Self.width, depth: vertical ? Self.width : height)
        // The content comes into focus just behind the edge of the notch.
        let shown = min(1, max(0, (drawer.progress - 0.35) / 0.55))
        ZStack(alignment: drawer.side.alignment) {
            shape.fill(.black)
            VStack(spacing: 0) {
                PageStack(tab: drawer.tab, direction: drawer.direction, model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                TabBar(tab: drawer.tab, tabs: prefs.tabs, select: drawer.select, openSettings: model.openSettings)
            }
            .padding(.top, drawer.topInset)
            .frame(width: Self.width, height: height)
            .scaleEffect(0.9 + 0.1 * shown, anchor: drawer.side.anchor)
            .offset(drawer.side.outward(by: (1 - shown) * 26))
            .blur(radius: (1 - shown) * 9)
            .opacity(shown)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: drawer.side.alignment)
        .clipShape(shape)
        .contentShape(shape)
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
        case .claude: ClaudePage(store: model.claude)
        case .github: GitHubPage(store: model.github, local: model.local, openSettings: model.openSettings)
        case .day: DayPage(calendar: model.calendar, timer: model.timer, awake: model.awake)
        case .music: MusicPage(store: model.music)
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

struct Meter: View {
    let value: Double
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { space in
            Capsule().fill(Color(white: 0.23))
                .overlay(alignment: .leading) {
                    Capsule().fill(.white).frame(width: max(value > 0 ? height : 0, space.size.width * min(1, max(0, value))))
                }
        }
        .frame(height: height)
        .animation(.spring(duration: 0.5, bounce: 0.1), value: value)
        .accessibilityHidden(true)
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
