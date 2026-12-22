// Draws the README graphics from the app's own notch shape and spring. All the data in them is made up.
// swiftc -parse-as-library Packaging/readme.swift Sources/SideSlab/{NotchShape,Motion}.swift -o readme && ./readme docs
import SwiftUI

@main
struct Readme {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try hero().write(to: out.appendingPathComponent("hero.svg"), atomically: true, encoding: .utf8)
        try tabs().write(to: out.appendingPathComponent("tabs.svg"), atomically: true, encoding: .utf8)
        try find().write(to: out.appendingPathComponent("find.svg"), atomically: true, encoding: .utf8)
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
        let panels = [("Follow your push live", push(), 1), ("Pull requests by status", pulls(), 1), ("Meeting, timer and notes", day(), 2),
                      ("Spotify and Apple Music", music(), 3), ("Text, links, images and files", clipboard(), 4), ("Your Mac and dev servers", mac(), 6)]
        return page(1200, 820, label: "Six tabs: a live push, pull requests, your day, music, clipboard history and your Mac", panels.enumerated().map { i, panel in
            """
            <g transform="translate(\(24 + (i % 3) * 392) \(28 + (i / 3) * 394)) scale(1.15)">
            <rect width="320" height="284" rx="38"/>
            <g fill='#fff'>\(panel.1)\(bar(selected: panel.2, height: 284))</g>
            <text x="160" y="314" text-anchor="middle" font-size="16" font-weight="600" fill='#111'>\(panel.0)</text>
            </g>
            """
        }.joined())
    }

    /// Types three searches in turn.
    static func find() -> String {
        typealias Row = (icon: String, title: String, detail: String)
        let scenes: [(typed: String, rows: [Row])] = [
            ("figma", [("app", "Figma", "App"), ("pull", "#128 Update Figma links", "Your review"), ("web", "Google: figma", "Web"), ("web", "Search GitHub: figma", "Web")]),
            ("100 usd in eur", [("sum", "85.40 EUR", "Copy"), ("web", "Google: 100 usd in eur", "Web"), ("web", "Search GitHub: 100 usd in eur", "Web")]),
            ("left", [("half", "Left half", "Window"), ("half", "Top left quarter", "Window"), ("half", "Bottom left quarter", "Window"), ("move", "Move window left", "Window")]),
        ]
        let marks = ["app": "M5 2h6a3 3 0 0 1 3 3v6a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V5a3 3 0 0 1 3-3z", "pull": "M4 5.500v7M4 2.500a1.500 1.500 0 1 0 .01 0M4 12a1.500 1.500 0 1 0 .01 0M12 12a1.500 1.500 0 1 0 .01 0M12 12V6a2 2 0 0 0-2-2H8",
                     "web": "M7 2.500a4.500 4.500 0 1 0 .01 0M10.500 10.500l3.500 3.500", "sum": "M3 6h10M3 10h10", "half": "M2 3h12v10H2zM3.500 4.500v7M5 4.500v7M6.500 4.500v7", "move": "M13 8H3M7 4L3 8l4 4"]
        let cycle = 12.0, each = cycle / Double(scenes.count)
        /// Shown from one moment to another, then hidden.
        func during(_ from: Double, _ to: Double) -> String {
            let a = number(from / cycle), b = number(to / cycle)
            let (times, values) = from == 0 ? ("0;\(b)", "1;0") : to >= cycle ? ("0;\(a)", "0;1") : ("0;\(a);\(b)", "0;1;0")
            return #"<animate attributeName="opacity" dur="\#(number(cycle))s" repeatCount="indefinite" calcMode="discrete" keyTimes="\#(times)" values="\#(values)"/>"#
        }
        var body = ""
        for (n, scene) in scenes.enumerated() {
            let begin = Double(n) * each, key = 0.09, typed = begin + 0.3 + Double(scene.typed.count) * key
            for i in 0...scene.typed.count {
                let from = i == 0 ? begin : begin + 0.3 + Double(i - 1) * key, to = i == scene.typed.count ? begin + each : begin + 0.3 + Double(i) * key
                // The last search stays put where animation is switched off or not supported.
                let still = n == 0 && i == scene.typed.count ? "1" : "0"
                body += "<g opacity='\(still)'>\(during(from, to))"
                    + (i == 0 ? text("Apps, files, commands, 12*7", 46, 36, 16, 400, "#808080") : "<text x='46' y='36' font-size='16'>\(scene.typed.prefix(i))<tspan fill='#fff' font-weight='300'>|</tspan></text>") + "</g>"
            }
            var rows = "<rect x='14' y='54' width='292' height='34' rx='10' fill='#fff'/>"
            for (i, row) in scene.rows.enumerated() {
                let y = 76.0 + Double(i) * 36, ink = i == 0 ? "#000" : "#fff"
                rows += "<path transform='translate(25 \(number(y - 12)))' d='\(marks[row.icon] ?? "")' fill='none' stroke='\(ink)' stroke-width='1.500' stroke-linecap='round' stroke-linejoin='round'/>" + text(row.title, 50, y, 13, 500, ink)
                    + "<text x='296' y='\(number(y))' font-size='11' text-anchor='end' fill='\(i == 0 ? "#555" : soft)'>\(row.detail)</text>"
            }
            body += "<g opacity='\(n == 0 ? 1 : 0)'>\(during(typed, begin + each))\(rows)</g>"
        }
        let keys = [("⌃⌥F", "Search from any app"), ("↩", "Open, paste or run it"), ("⌘K", "See everything else it can do"), ("esc", "Go back a step")]
        return page(1200, 480, label: "Find, a search box for apps, files, sums, window moves and more", """
        <g transform="translate(0 54) scale(1.31)"><path d="\(outline(.left, progress: 1, spread: 1, length: 284))"/>
        <g fill='#fff'><g fill='none' stroke='\(soft)' stroke-width='1.8' stroke-linecap='round'><circle cx='27' cy='29' r='5.5'/><path d='M31 33.500l4 4'/></g>\(body)\(bar(selected: 7, height: 284))</g></g>
        <text x="560" y="140" font-size="52" font-weight="700" letter-spacing="-1.5" fill='#000'>Find anything, fast</text>
        \(keys.enumerated().map { i, key in
            let y = 184 + i * 60
            return "<rect x='560' y='\(y)' width='92' height='42' rx='12' fill='#000'/><text x='606' y='\(y + 28)' font-size='19' font-weight='600' text-anchor='middle' fill='#fff'>\(key.0)</text><text x='674' y='\(y + 29)' font-size='23' fill='#444'>\(key.1)</text>"
        }.joined())
        """)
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

    static func sections(_ selected: Int) -> String {
        var s = "", x = 20.0
        for (i, (name, width)) in [("Builds", 44.0), ("PRs", 28), ("News 5", 46), ("Local 2", 46)].enumerated() {
            s += text(name, x, 32, 12, 600, i == selected ? "#fff" : "#808080")
            x += width + 14
        }
        return s
    }

    static func push() -> String {
        var s = sections(0) + #"<rect x="20" y="46" width="280" height="94" rx="12" fill='#1f1f1f'/>"#
        s += #"<circle cx="36" cy="64" r="4" fill="none" stroke='#fff' stroke-width="1.500"/>"# + text("Add retry to uploads", 48, 68, 13, 600) + at("1m 10s left", 290, 68, 11, soft)
        s += ticks(0.62, y: 80, height: 7, from: 30, to: 290) + text("Integration tests", 30, 108, 11) + at("5 of 8 jobs done", 290, 108, 11, soft)
        s += text("Step 4: Run the test suite", 30, 127, 11, 400, soft)
        for (i, (name, runs)) in [("api", "ooox"), ("shop", "oxoo"), ("infra", "oooo")].enumerated() {
            let y = 164.0 + Double(i) * 27
            s += text(name, 20, y, 13)
            for (n, run) in runs.enumerated() {
                let x = 296 - Double(3 - n) * 15
                s += run == "o" ? "<circle cx='\(number(x))' cy='\(number(y - 4))' r='3' fill='#808080'/>" : "<path d='M\(number(x - 3)) \(number(y - 7))l6 6m0-6l-6 6' stroke='#fff' stroke-width='2' stroke-linecap='round'/>"
            }
        }
        return s
    }

    static func pulls() -> String {
        var s = sections(1)
        s += text("Merge conflicts", 20, 60, 11, 600) + story(97, "Move cart to the new store", "shop, 5h ago", 81)
        s += text("Needs your review", 20, 124, 11, 600) + story(128, "Add retry to uploads", "api, 2h ago, +120 −30", 145)
        return s + text("Ready to merge", 20, 188, 11, 600) + story(91, "Smaller Docker image", "infra, 1d ago", 209)
    }

    static func clipboard() -> String {
        var s = ""
        let rows = [("¶", "Thanks, merging this now", true), ("↗", "https://example.com/docs/retries", false), ("▣", "Image, 1280 × 720", false), ("#", "#1C1C1E", false), ("⎘", "invoice.pdf", false), ("@", "you@example.com", false)]
        for (i, (icon, title, pinned)) in rows.enumerated() {
            let y = 38.0 + Double(i) * 32
            s += "<text x='28' y='\(number(y))' font-size='13' text-anchor='middle' fill='\(soft)'>\(icon)</text>" + text(title, 46, y, 13)
            if pinned { s += at("Pinned", 300, y, 11, soft) }
        }
        return s
    }

    static func mac() -> String {
        var s = ""
        for (i, (name, value, share)) in [("CPU", "14%", 0.14), ("GPU", "8%", 0.08), ("Memory", "61%", 0.61), ("Chip", "46°C", 0.42), ("Battery", "82%", 0.82), ("Disk free", "212 GB", 0.45)].enumerated() {
            let x = 20 + Double(i % 3) * 96, y = 30 + Double(i / 3) * 62
            s += text(name, x, y, 11, 400, soft) + text(value, x, y + 20, 18, 600) + ticks(share, y: y + 28, height: 6, from: x, to: x + 86)
        }
        s += text("Dev servers", 20, 166, 11, 600, soft) + text("localhost:3000", 20, 189, 13) + text("node", 118, 189, 11, 400, soft)
        s += #"<rect x="250" y="174" width="50" height="23" rx="11.5" fill='#2e2e2e'/>"# + text("Stop", 262, 190, 11, 600)
        return s + text("localhost:5432", 20, 219, 13) + text("postgres", 118, 219, 11, 400, soft)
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

    static func right(_ s: String, _ y: Double, _ size: Double, _ color: String = "#fff") -> String { at(s, 300, y, size, color) }

    static func at(_ s: String, _ x: Double, _ y: Double, _ size: Double, _ color: String = "#fff") -> String {
        #"<text x="\#(number(x))" y="\#(number(y))" font-size="\#(number(size))" text-anchor="end" fill="\#(color)">\#(s)</text>"#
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
        let y = height - 46, step = 32.9
        let icons = [
            "M2 12a6.500 6.500 0 1 1 12 0M8 9l3-4", "M4 5v6M4 9c6 0 8-1 8-4M4 3.500a1.500 1.500 0 1 0 .01 0M12 3.500a1.500 1.500 0 1 0 .01 0M4 11a1.500 1.500 0 1 0 .01 0",
            "M2 4h12v10H2zM2 7h12M5 2v3M11 2v3", "M6 12V3l7-1.500v9M4 10.500a2 2 0 1 0 .01 0M11 9a2 2 0 1 0 .01 0", "M4 3h8v11H4zM6 1.500h4v3H6z",
            "M2 9l2-6h8l2 6v4H2zM2 9h4a2 2 0 0 0 4 0h4", "M3 4h10v7H3zM1 13h14", "M7 2.500a4.500 4.500 0 1 0 .01 0M10.500 10.500l3.500 3.500",
        ]
        return #"<circle cx="\#(number(28 + Double(selected) * step))" cy="\#(y + 17)" r="17" fill='#2e2e2e'/>"#
            + icons.enumerated().map { i, d in
                #"<path transform="translate(\#(number(20 + Double(i) * step)) \#(y + 9))" d="\#(d)" fill="none" stroke="\#(i == selected ? "#fff" : soft)" stroke-width="1.500" stroke-linecap="round" stroke-linejoin="round"/>"#
            }.joined()
            + #"<circle cx="291" cy="\#(y + 17)" r="5" fill="none" stroke="\#(soft)" stroke-width="3" stroke-dasharray="2.600 1.300"/>"#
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
