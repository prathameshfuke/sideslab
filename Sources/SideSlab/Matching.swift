import Foundation

enum Fuzzy {
    /// Higher is better, nil is no match. Beginnings beat word starts, which beat letters scattered through the text.
    static func score(_ query: String, _ text: String) -> Double? {
        let q = Array(fold(query)), t = Array(fold(text))
        guard !q.isEmpty else { return 0 }
        guard q.count <= t.count else { return nil }
        let brief = 1 / Double(t.count + 1) // shorter titles win ties
        if t.starts(with: q) { return (t.count == q.count ? 110 : 100) + brief }
        func startsWord(_ i: Int) -> Bool { i == 0 || !(t[i - 1].isLetter || t[i - 1].isNumber) }
        var inside = false
        for i in 0...(t.count - q.count) where t[i] == q[0] && Array(t[i..<i + q.count]) == q {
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

    private static func fold(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

enum Calculator {
    /// Works out sums and conversions. Nil when the text isn't one, so ordinary searches stay clean.
    static func answer(_ text: String) -> String? {
        if let converted = convert(text) { return converted }
        let plain = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: " of ", with: "*")
        // A lone number or a name with a dash in it isn't a sum.
        guard plain.contains(where: \.isNumber), plain.contains(where: { "+-*/^%".contains($0) }), Double(plain.trimmingCharacters(in: .whitespaces)) == nil else { return nil }
        var parser = Parser(text: Array(plain.filter { !$0.isWhitespace }))
        guard let value = parser.sum(), parser.isDone, value.isFinite else { return nil }
        return show(value)
    }

    private static func show(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.significantDigits(1...12)))
    }

    private struct Parser {
        let text: [Character]
        var at = 0
        var depth = 0
        var isDone: Bool { at == text.count }

        init(text: [Character]) { self.text = text }

        private mutating func take(_ options: String) -> Character? {
            guard at < text.count, options.contains(text[at]) else { return nil }
            at += 1
            return text[at - 1]
        }

        mutating func sum() -> Double? {
            guard var left = product() else { return nil }
            while let sign = take("+-") {
                guard let right = product() else { return nil }
                left += sign == "+" ? right : -right
            }
            return left
        }

        private mutating func product() -> Double? {
            guard var left = signed() else { return nil }
            while let sign = take("*/") {
                guard let right = signed() else { return nil }
                left = sign == "*" ? left * right : left / right
            }
            return left
        }

        private mutating func signed() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 100 else { return nil } // a long run of brackets could exhaust the stack
            if let sign = take("+-") { return signed().map { sign == "-" ? -$0 : $0 } }
            guard var base = atom() else { return nil }
            while take("%") != nil { base /= 100 }
            if take("^") != nil {
                guard let power = signed() else { return nil }
                return pow(base, power)
            }
            return base
        }

        private mutating func atom() -> Double? {
            if take("(") != nil {
                guard let value = sum(), take(")") != nil else { return nil }
                return value
            }
            let start = at
            while at < text.count, text[at].isASCII, text[at].isNumber || text[at] == "." { at += 1 }
            return Double(String(text[start..<at]))
        }
    }

    // MARK: Units

    private static let units: [String: Dimension] = {
        let all: [([String], Dimension)] = [
            (["mm"], UnitLength.millimeters), (["cm"], UnitLength.centimeters), (["m", "meter", "meters"], UnitLength.meters),
            (["km", "kilometers"], UnitLength.kilometers), (["in", "inch", "inches"], UnitLength.inches), (["ft", "feet", "foot"], UnitLength.feet),
            (["yd", "yards"], UnitLength.yards), (["mi", "mile", "miles"], UnitLength.miles),
            (["g", "grams"], UnitMass.grams), (["kg", "kilos"], UnitMass.kilograms), (["lb", "lbs", "pounds"], UnitMass.pounds), (["oz", "ounces"], UnitMass.ounces),
            (["c", "°c", "celsius"], UnitTemperature.celsius), (["f", "°f", "fahrenheit"], UnitTemperature.fahrenheit), (["k", "kelvin"], UnitTemperature.kelvin),
            (["ms"], UnitDuration.milliseconds), (["s", "sec", "seconds"], UnitDuration.seconds), (["min", "minutes"], UnitDuration.minutes), (["h", "hr", "hours"], UnitDuration.hours),
            (["b", "bytes"], UnitInformationStorage.bytes), (["bit", "bits"], UnitInformationStorage.bits), (["kb"], UnitInformationStorage.kilobytes),
            (["mb"], UnitInformationStorage.megabytes), (["gb"], UnitInformationStorage.gigabytes), (["tb"], UnitInformationStorage.terabytes),
            (["kib"], UnitInformationStorage.kibibytes), (["mib"], UnitInformationStorage.mebibytes), (["gib"], UnitInformationStorage.gibibytes),
            (["l", "liters"], UnitVolume.liters), (["ml"], UnitVolume.milliliters), (["gal", "gallons"], UnitVolume.gallons), (["cup", "cups"], UnitVolume.cups),
            (["kmh", "km/h", "kph"], UnitSpeed.kilometersPerHour), (["mph"], UnitSpeed.milesPerHour),
        ]
        return Dictionary(all.flatMap { names, unit in names.map { ($0, unit) } }, uniquingKeysWith: { a, _ in a })
    }()

    /// "10 km in miles", "72f to c"
    private static func convert(_ text: String) -> String? {
        guard let match = text.lowercased().trimmingCharacters(in: .whitespaces)
            .wholeMatch(of: #/(-?[\d.,]+)\s*([a-z°\/]+)\s+(?:in|to|as)\s+([a-z°\/]+)/#),
              let value = Double(match.1.replacingOccurrences(of: ",", with: "")),
              let from = units[String(match.2)], let to = units[String(match.3)],
              // Kilometres don't turn into kilograms.
              type(of: from) == type(of: to) else { return nil }
        let result = Measurement(value: value, unit: from).converted(to: to).value
        return result.formatted(.number.grouping(.never).precision(.significantDigits(1...6))) + " " + to.symbol
    }
}

/// A link or a piece of text you use often.
struct Saved: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String

    var isLink: Bool { ["http", "https"].contains(URL(string: text.replacingOccurrences(of: "{query}", with: ""))?.scheme?.lowercased()) && !text.contains(where: \.isWhitespace) }
    var takesQuery: Bool { isLink && text.contains("{query}") }

    func link(for query: String) -> URL? {
        // Everything except letters, digits and a few marks is escaped, so what you type can't change the address.
        let safe = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? ""
        return URL(string: text.replacingOccurrences(of: "{query}", with: safe))
    }

    func filled(clipboard: String, now: Date = .now) -> String {
        // The clipboard goes last, so placeholders inside it are left as they are.
        text.replacingOccurrences(of: "{date}", with: now.formatted(date: .abbreviated, time: .omitted))
            .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
            .replacingOccurrences(of: "{clipboard}", with: clipboard)
    }

    static let starters = [
        Saved(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Google", text: "https://www.google.com/search?q={query}"),
        Saved(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Search GitHub", text: "https://github.com/search?type=code&q={query}"),
    ]
}
