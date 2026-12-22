import ServiceManagement
import SwiftUI

enum Tab: Int, CaseIterable, Identifiable {
    case claude, github, day, music, clipboard

    var id: Int { rawValue }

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
        case .claude: return 230
        case .github: return 186
        case .day: return 184
        case .music: return 146
        case .clipboard: return 164
        }
    }

    static let maxHeight: CGFloat = 230
}

struct NotchView: View {
    @ObservedObject var drawer: Drawer
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 320

    var body: some View {
        let vertical = drawer.side.isVertical
        let height = drawer.height + drawer.topInset
        let shape = NotchShape(
            side: drawer.side,
            progress: drawer.progress,
            length: vertical ? height : Self.width,
            depth: vertical ? Self.width : height
        )
        ZStack(alignment: drawer.side.alignment) {
            shape.fill(.black)
            VStack(spacing: 0) {
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(EdgeInsets(top: 18, leading: 20, bottom: 0, trailing: 20))
                tabBar
            }
            .padding(.top, drawer.topInset)
            .frame(width: Self.width, height: height)
            .scaleEffect(0.92 + 0.08 * min(1, drawer.progress))
            .opacity(min(1, max(0, (drawer.progress - 0.45) / 0.4)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: drawer.side.alignment)
        .clipShape(shape)
        .contentShape(shape)
        .contextMenu { settings }
        .environment(\.colorScheme, .dark)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(drawer.tab.title).font(.system(size: 20, weight: .semibold))
            Text("Coming in the next build.").foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .foregroundStyle(.white)
        .id(drawer.tab)
        .transition(.opacity)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases) { tab in
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.25)) {
                        drawer.select(tab)
                    }
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(drawer.tab == tab ? Color.white : Color(white: 0.65))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if drawer.tab == tab {
                                Capsule().fill(Color(white: 0.18))
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(drawer.tab == tab ? .isSelected : [])
            }
            Menu { settings } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(white: 0.65))
                    .frame(width: 30, height: 34)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var settings: some View {
        Picker("Screen side", selection: Binding(get: { drawer.side }, set: { drawer.move(to: $0) })) {
            ForEach(Side.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
        }
        Toggle("Open at login", isOn: Binding(
            get: { SMAppService.mainApp.status == .enabled },
            set: { on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    NSAlert(error: error).runModal()
                }
            }
        ))
        Divider()
        Button("Quit SideSlab") { NSApp.terminate(nil) }
    }
}
