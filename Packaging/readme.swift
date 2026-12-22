// Draws the README graphics from the app's own notch shape and spring. All the data in them is made up.
// swiftc -parse-as-library Packaging/readme.swift Sources/SideSlab/{NotchShape,Motion}.swift -o readme && ./readme docs
import SwiftUI

@main
struct Readme {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try hero().write(to: out.appendingPathComponent("hero.svg"), atomically: true, encoding: .utf8)
        try tabs().write(to: out.appendingPathComponent("tabs.svg"), atomically: true, encoding: .utf8)
    }

    // MARK: Graphics

    static func hero() -> String {
        let cycle = 8.0, start = 0.9, end = 6.4
        var open = Spring(0), wide = Spring(0)
        open.tune(stiffness: 260, ratio: 0.74)
        wide.tune(stiffness: 182, ratio: 0.8)
        var shapes: [String] = [], times: [String] = [], fades: [String] = [], lit: [String] = []
        func shot(_ t: Double) {
            shapes.append(outline(.left, progress: max(0.002, open.value), spread: max(0, wide.value), length: 284))
            lit.append(open.value > 0.004 ? "1" : "0") // nothing shows at rest
            times.append(number(t / cycle))
            fades.append(number(min(1, max(0, (open.value - 0.35) / 0.55))))
        }
        func run(from t: Double, to target: CGFloat, for length: Double) {
            open.target = target
            wide.target = target
            for i in 1...Int(length * 30) {
                _ = open.step(1.0 / 30, tolerance: 0.0001)
                _ = wide.step(1.0 / 30, tolerance: 0.0001)
                shot(t + Double(i) / 30)
            }
        }
        shot(0); shot(start)
        run(from: start, to: 1, for: 1.2)
        shot(end)
        open.tune(stiffness: 260, ratio: 1)
        wide.tune(stiffness: 182, ratio: 1)
        run(from: end, to: 0, for: 0.8)
        shot(cycle)

        func animate(_ name: String, _ values: [String]) -> String {
            #"<animate attributeName="\#(name)" dur="\#(cycle)s" repeatCount="indefinite" keyTimes="\#(times.joined(separator: ";"))" values="\#(values.joined(separator: ";"))"/>"#
        }
        let fingers = [168.0, 212].map { y in
            """
            <circle cx="34" cy="\(y)" r="15" fill='#000' opacity="0">
            <animate attributeName="cx" dur="8s" repeatCount="indefinite" keyTimes="0;0.05;0.16;1" values="34;34;190;190" calcMode="spline" keySplines="0 0 1 1;.3 0 .2 1;0 0 1 1"/>
            <animate attributeName="opacity" dur="8s" repeatCount="indefinite" keyTimes="0;0.03;0.11;0.16;1" values="0;.22;.22;0;0"/></circle>
            """
        }.joined()
        return page(1200, 520, label: "SideSlab opens from the edge of the screen and shows Claude usage and agents", """
        <g transform="translate(0 70) scale(1.34)">
        <path d="\(outline(.left, progress: 1, spread: 1, length: 284))">\(animate("d", shapes))\(animate("opacity", lit))</path>
        <clipPath id="n"><path d="\(outline(.left, progress: 1, spread: 1, length: 284))">\(animate("d", shapes))</path></clipPath>
        <g fill='#fff' clip-path="url(#n)">\(animate("opacity", fades))\(claude())\(bar(selected: 0, height: 284))</g>
        </g>
        <g transform="translate(-150 60)">\(fingers.replacingOccurrences(of: "cx=\"34\"", with: "cx=\"184\""))</g>
        <text x="560" y="238" font-size="104" font-weight="700" letter-spacing="-4" fill='#000'>SideSlab</text>
        <text x="566" y="296" font-size="30" fill='#444'>Your agents, builds and day,</text>
        <text x="566" y="336" font-size="30" fill='#444'>one swipe from the edge of your Mac.</text>
        """)
    }

    static func tabs() -> String {
        let panels = [("Pull requests by status", github(), 1), ("Meeting, timer and notes", day(), 2), ("Spotify and Apple Music", music(), 3)]
        return page(1200, 440, label: "The GitHub, Day and Music tabs", panels.enumerated().map { i, panel in
            """
            <g transform="translate(\(32 + i * 392) 0) scale(1.1)">
            <path transform="translate(-20 0)" d="\(outline(.top, progress: 1, spread: 1, length: 320, depth: 284, in: CGRect(x: 0, y: 0, width: 360, height: 300)))"/>
            <g fill='#fff'>\(panel.1)\(bar(selected: panel.2, height: 284))</g>
            <text x="160" y="334" text-anchor="middle" font-size="17" font-weight="600" fill='#111'>\(panel.0)</text>
            </g>
            """
        }.joined())
    }

    // MARK: Tabs, in the app's own points

    static func claude() -> String {
        var s = text("42%", 20, 47, 30, 600) + text("of 5-hour limit", 86, 47, 12) + right("Resets 8:20pm", 47, 12, soft)
        s += ticks(0.42, y: 57, height: 14) + text("you@example.com", 20, 88, 11, 400, soft) + right("Week 36%", 88, 11)
        s += text("1 waiting for you", 20, 114, 11, 600) + right("1.2M tokens today", 114, 11, soft)
        s += text("Fix checkout tests", 20, 140, 13, 600) + text("Needs your approval", 20, 155, 11, 400, soft)
        s += #"<rect x="246" y="130" width="54" height="25" rx="12.5"/>"# + text("Open", 258, 147, 12, 600, "#000")
        s += text("Refactor search index", 20, 183, 13) + right("Working", 183, 12, soft)
        return s + text("Update the changelog", 20, 210, 13, 400, soft) + right("Idle", 210, 12, soft)
    }

    static func github() -> String {
        var s = "", x = 20.0
        for (name, width, on) in [("Builds", 48.0, false), ("PRs 3", 46, true), ("News 5", 54, false), ("Local 2", 54, false), ("Ports 1", 50, false)] {
            s += text(name, x, 32, 12, 600, on ? "#fff" : "#808080")
            x += width + 6
        }
        s += text("Needs your review", 20, 60, 11, 600) + story(128, "Add retry to uploads", "api, 2h ago, 4 comments", 81)
        s += text("Checks failing", 20, 124, 11, 600) + story(97, "Move cart to the new store", "shop, 5h ago", 145)
        return s + text("Approved", 20, 188, 11, 600, soft) + story(91, "Smaller Docker image", "infra, 1d ago", 209)
    }

    static func day() -> String {
        var s = text("Design review", 20, 34, 13, 600) + text("2:30 PM, in 12m", 20, 50, 12, 400, soft)
        s += #"<rect x="250" y="24" width="50" height="25" rx="12.5"/>"# + text("Join", 263, 41, 12, 600, "#000")
        s += text("18:24", 20, 106, 30, 600) + text("Focus", 106, 106, 13, 400, soft)
        s += #"<rect x="238" y="84" width="62" height="25" rx="12.5"/>"# + text("Pause", 252, 101, 12, 600, "#000")
        s += ticks(0.27, y: 120, height: 9)
        s += #"<rect x="20" y="152" width="226" height="50" rx="11" fill='#1c1c1c'/><rect x="256" y="152" width="44" height="50" rx="11"/>"#
        s += text("Ship the release notes", 32, 173, 13) + text("before standup", 32, 190, 13)
        return s + #"<path d="M270 171h13v7a5 5 0 0 1-5 5h-3a5 5 0 0 1-5-5zM283 173h2a2.500 2.500 0 0 1 0 5h-2" fill="none" stroke='#000' stroke-width="2"/>"#
    }

    static func music() -> String {
        var s = #"<rect x="20" y="28" width="72" height="72" rx="13" fill='#2e2e2e'/><circle cx="56" cy="64" r="23" fill='#fff'/><circle cx="56" cy="64" r="8" fill='#2e2e2e'/>"#
        s += text("Night Build", 106, 54, 15, 600) + text("The Pipelines", 106, 73, 13) + text("Green on Main", 106, 91, 11, 400, soft)
        s += text("1:48", 20, 137, 11, 400, soft) + right("3:52", 137, 11, soft) + ticks(0.46, y: 128, height: 9, from: 52, to: 268)
        s += #"<path d="M118 172v18l-13-9zM105 172v18l-13-9zM202 172v18l13-9zM215 172v18l13-9z"/><rect x="151" y="169" width="6.500" height="24" rx="2"/><rect x="163" y="169" width="6.500" height="24" rx="2"/>"#
        s += #"<g fill="none" stroke='#fff' stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 175h4l8 12h5M22 187h4l8-12h5M36.500 172.500l3 2.500-3 2.500M36.500 184.500l3 2.500-3 2.500"/>"#
        return s + #"<path stroke='#666' d="M280 180v-2a3 3 0 0 1 3-3h15M295 172l3 3-3 3M299 182v2a3 3 0 0 1-3 3h-15M284 190l-3-3 3-3"/></g>"#
    }

    // MARK: Pieces

    static let soft = "#a6a6a6"

    static func page(_ width: Int, _ height: Int, label: String, _ body: String) -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 \(width) \(height)" role="img" aria-label="\(label)" font-family="-apple-system,BlinkMacSystemFont,'SF Pro Text',Inter,'Segoe UI',Helvetica,Arial,sans-serif">
        <defs><linearGradient id="b" x2="0" y2="1"><stop stop-color='#fafafa'/><stop offset="1" stop-color='#d9d9dc'/></linearGradient>
        <clipPath id="c"><rect width="\(width)" height="\(height)" rx="28"/></clipPath></defs>
        <g clip-path="url(#c)"><rect width="\(width)" height="\(height)" fill="url(#b)"/>
        \(body)
        </g></svg>

        """
    }

    static func text(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ weight: Int = 400, _ color: String = "#fff") -> String {
        #"<text x="\#(number(x))" y="\#(number(y))" font-size="\#(number(size))" font-weight="\#(weight)" fill="\#(color)">\#(s)</text>"#
    }

    static func right(_ s: String, _ y: Double, _ size: Double, _ color: String = "#fff") -> String {
        #"<text x="300" y="\#(number(y))" font-size="\#(number(size))" text-anchor="end" fill="\#(color)">\#(s)</text>"#
    }

    static func story(_ n: Int, _ title: String, _ detail: String, _ y: Double) -> String {
        #"<text x="20" y="\#(number(y))" font-size="13"><tspan fill="\#(soft)">#\#(n)</tspan> <tspan font-weight="600">\#(title)</tspan></text>"#
            + text(detail, 20, y + 15, 11, 400, soft)
    }

    static func ticks(_ value: Double, y: Double, height: Double, from: Double = 20, to: Double = 300) -> String {
        let count = Int((to - from + 3) / 5)
        let marks = { (n: Int) in (0..<n).map { "M\(number(from + 1 + Double($0) * 5)) \(number(y))v\(number(height))" }.joined() }
        return #"<path d="\#(marks(count))" stroke='#404040' stroke-width="2"/><path d="\#(marks(Int(Double(count) * value)))" stroke='#fff' stroke-width="2"/>"#
    }

    static func bar(selected: Int, height: Double) -> String {
        let y = height - 46, step = 51.6
        let icons = [
            "M2 12a6.500 6.500 0 1 1 12 0M8 9l3-4", "M4 5v6M4 9c6 0 8-1 8-4M4 3.500a1.500 1.500 0 1 0 .01 0M12 3.500a1.500 1.500 0 1 0 .01 0M4 11a1.500 1.500 0 1 0 .01 0",
            "M2 4h12v10H2zM2 7h12M5 2v3M11 2v3", "M6 12V3l7-1.500v9M4 10.500a2 2 0 1 0 .01 0M11 9a2 2 0 1 0 .01 0", "M4 3h8v11H4zM6 1.500h4v3H6z",
        ]
        return #"<rect x="\#(number(12 + Double(selected) * step))" y="\#(y)" width="\#(step)" height="34" rx="17" fill='#2e2e2e'/>"#
            + icons.enumerated().map { i, d in
                #"<path transform="translate(\#(number(12 + (Double(i) + 0.5) * step - 8)) \#(y + 9))" d="\#(d)" fill="none" stroke="\#(i == selected ? "#fff" : soft)" stroke-width="1.600" stroke-linecap="round" stroke-linejoin="round"/>"#
            }.joined()
            + #"<circle cx="289" cy="\#(y + 17)" r="5" fill="none" stroke="\#(soft)" stroke-width="3" stroke-dasharray="2.600 1.300"/>"#
    }

    static func outline(_ side: Side, progress: CGFloat, spread: CGFloat, length: CGFloat, depth: CGFloat = 320,
                        in rect: CGRect = CGRect(x: 0, y: 0, width: 400, height: 284)) -> String {
        var d = ""
        func add(_ command: String, _ points: CGPoint...) { d += command + points.map { "\(number($0.x)) \(number($0.y))" }.joined(separator: " ") }
        NotchShape(side: side, progress: progress, spread: spread, length: length, depth: depth).path(in: rect).forEach { element in
            switch element {
            case let .move(to): add("M", to)
            case let .line(to): add("L", to)
            case let .quadCurve(to, control): add("Q", control, to)
            case let .curve(to, a, b): add("C", a, b, to)
            case .closeSubpath: d += "Z"
            }
        }
        return d
    }

    static func number(_ x: Double) -> String { String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), x) }
}
