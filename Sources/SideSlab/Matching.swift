import Foundation

enum Fuzzy {
    /// Higher is better, nil is no match. Beginnings beat word starts, which beat letters scattered through the text.
    static func score(_ query: String, _ text: String) -> Double? { Query(query).score(text) }

    /// Prepares what was typed once, then compares it with thousands of names.
    struct Query {
        private let q: [Character]
        init(_ text: String) { q = Array(fold(text)) }
        func score(_ text: String) -> Double? { Fuzzy.score(q, Array(fold(text))) }
    }

    private static func score(_ q: [Character], _ t: [Character]) -> Double? {
        guard !q.isEmpty else { return 0 }
        guard q.count <= t.count else { return nil }
        let brief = 1 / Double(t.count + 1) // shorter titles win ties
        if t.starts(with: q) { return (t.count == q.count ? 110 : 100) + brief }
        func startsWord(_ i: Int) -> Bool { i == 0 || !(t[i - 1].isLetter || t[i - 1].isNumber) }
        var inside = false
        for i in 0...(t.count - q.count) where t[i] == q[0] && t[i..<i + q.count].elementsEqual(q) {
            if startsWord(i) { return 80 + brief }
            inside = true
        }
        if inside { return 50 + brief }
        // Every letter in order. Letters that start words count, so "vsc" finds Visual Studio Code.
        var next = 0, starts = 0
        for i in t.indices where next < q.count && t[i] == q[next] {
            if startsWord(i) { starts += 1 }
            next += 1
        }
        guard next == q.count else { return nil }
        let share = Double(starts) / Double(q.count)
        return share >= 0.5 ? 40 * share + brief : nil
    }

    private static func fold(_ text: String) -> String {
        // Plain English needs no accent folding, which is the slow part.
        text.utf8.allSatisfy { $0 < 128 } ? text.lowercased() : text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// A link, a file, an app or a piece of text you use often.
struct Saved: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String
    /// Typing this anywhere turns into the text.
    var keyword: String?

    private var template: String { text.replacing(#/\{argument[^}]*\}/#, with: "{query}") }
    var isLink: Bool {
        ["http", "https"].contains(URL(string: template.replacingOccurrences(of: "{query}", with: ""))?.scheme?.lowercased()) && !template.contains(where: \.isWhitespace)
    }
    var isPath: Bool { (text.hasPrefix("/") || text.hasPrefix("~/")) && !text.contains("\n") }
    var takesQuery: Bool { template.contains("{query}") }

    func link(for query: String) -> URL? {
        // Everything except letters, digits and a few marks is escaped, so what you type can't change the address.
        let safe = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? ""
        return URL(string: template.replacingOccurrences(of: "{query}", with: safe))
    }

    /// Fills in the placeholders in one pass, so any inside the clipboard or your words are left as they are.
    func filled(clipboard: String, query: String = "", now: Date = .now) -> String {
        template.replacing(#/\{(query|clipboard|date|time|datetime|day|uuid)((?:\s+\w+="[^"]*")*)((?:\s*\|\s*[\w-]+)*)\}/#) { match in
            let options = Dictionary(match.2.matches(of: #/(\w+)="([^"]*)"/#).map { (String($0.1), String($0.2)) }, uniquingKeysWith: { a, _ in a })
            let date = Self.shift(now, by: options["offset"] ?? "")
            var value: String
            switch match.1 {
            case "query": value = query
            case "clipboard": value = clipboard
            case "uuid": value = UUID().uuidString
            case "day": value = date.formatted(.dateTime.weekday(.wide))
            default:
                if let format = options["format"] {
                    let writer = DateFormatter()
                    writer.dateFormat = format
                    value = writer.string(from: date)
                } else {
                    value = date.formatted(date: match.1 == "time" ? .omitted : .abbreviated, time: match.1 == "date" ? .omitted : .shortened)
                }
            }
            for change in match.3.split(separator: "|").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                switch change {
                case "uppercase": value = value.uppercased()
                case "lowercase": value = value.lowercased()
                case "trim": value = value.trimmingCharacters(in: .whitespacesAndNewlines)
                default: break
                }
            }
            return value
        }
    }

    /// "+2d -1M": minutes, hours, days, weeks, months and years.
    private static func shift(_ date: Date, by text: String) -> Date {
        let units: [Character: (Calendar.Component, Int)] = ["m": (.minute, 1), "h": (.hour, 1), "d": (.day, 1), "w": (.day, 7), "M": (.month, 1), "y": (.year, 1)]
        return text.matches(of: #/([+-]?\d{1,5})([mhdwMy])/#).reduce(date) { date, match in
            guard let n = Int(match.1), let unit = units[match.2.first!] else { return date }
            return Calendar.current.date(byAdding: unit.0, value: n * unit.1, to: date) ?? date
        }
    }

    /// Snippets and quicklinks exported from Raycast, or a plain list of the same shape.
    static func imported(_ data: Data) -> [Saved] {
        struct Item: Decodable { var name: String; var text: String?; var link: String?; var keyword: String? }
        return ((try? JSONDecoder().decode([Item].self, from: data)) ?? []).compactMap { item in
            (item.text ?? item.link).map { Saved(name: item.name, text: $0, keyword: item.keyword.flatMap { $0.isEmpty ? nil : $0 }) }
        }
    }

    static let starters = [
        Saved(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Google", text: "https://www.google.com/search?q={query}"),
        Saved(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Search GitHub", text: "https://github.com/search?type=code&q={query}"),
    ]
}
