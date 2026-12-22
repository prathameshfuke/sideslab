import Foundation

enum Calculator {
    /// Works out sums, conversions, dates and times. Nil when the text isn't one, so ordinary searches stay clean.
    static func answer(_ text: String, rates: [String: Double] = [:], now: Date = .now, zone: TimeZone = .current) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard text.count < 60_000 else { return nil }
        return convert(text) ?? base(text) ?? money(text, rates) ?? Clock.answer(text, now: now, zone: zone) ?? sum(text)
    }

    private static func sum(_ text: String) -> String? {
        var plain = text.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
        plain = plain.replacing(#/(\d),(?=\d{3}(?:\D|$))/#) { "\($0.1)" } // 1,000 but not max(1,2)
        // "20% off 50" and "50 + 10%" mean a share of the other number.
        if let m = plain.wholeMatch(of: #/([\d.]+)% off (.+)/#) { plain = "(\(m.2))*(1-\(m.1)/100)" }
        else if let m = plain.wholeMatch(of: #/(.+[\d)])\s*([+\-])\s*([\d.]+)%/#) { plain = "(\(m.1))*(1\(m.2)\(m.3)/100)" }
        plain = plain.replacingOccurrences(of: " of ", with: "*")
        // A lone number or a name with a dash in it isn't a sum.
        guard plain.contains(where: \.isNumber), plain.contains(where: { "+-*/^%(".contains($0) }), Double(plain) == nil else { return nil }
        // "2 3" is two numbers, not 23.
        guard plain.firstMatch(of: #/[\d.]\s+[\d.]/#) == nil else { return nil }
        var parser = Parser(text: Array(plain.filter { !$0.isWhitespace }))
        guard let value = parser.sum(), parser.isDone, value.isFinite else { return nil }
        return show(value)
    }

    /// "255 in hex", "0xff to decimal"
    private static func base(_ text: String) -> String? {
        guard let m = text.wholeMatch(of: #/(0x[0-9a-f]+|0b[01]+|0o[0-7]+|\d+)\s+(?:in|to|as)\s+(hex|binary|octal|decimal)/#) else { return nil }
        let from = m.1.hasPrefix("0x") ? 16 : m.1.hasPrefix("0b") ? 2 : m.1.hasPrefix("0o") ? 8 : 10
        guard let value = UInt64(from == 10 ? m.1 : m.1.dropFirst(2), radix: from) else { return nil }
        switch m.2 {
        case "hex": return "0x" + String(value, radix: 16, uppercase: true)
        case "binary": return "0b" + String(value, radix: 2)
        case "octal": return "0o" + String(value, radix: 8)
        default: return String(value)
        }
    }

    // MARK: Money

    private static let moneyWords = ["$": "USD", "dollar": "USD", "dollars": "USD", "€": "EUR", "euro": "EUR", "euros": "EUR", "£": "GBP", "pound": "GBP", "pounds": "GBP",
                                     "₹": "INR", "rs": "INR", "rupee": "INR", "rupees": "INR", "¥": "JPY", "yen": "JPY", "yuan": "CNY", "won": "KRW", "francs": "CHF"]
    /// What the European Central Bank publishes.
    private static let codes = Set("AUD BRL CAD CHF CNY CZK DKK EUR GBP HKD HUF IDR ILS INR ISK JPY KRW MXN MYR NOK NZD PHP PLN RON SEK SGD THB TRY USD ZAR".split(separator: " ").map(String.init))

    private static func currency(_ word: Substring) -> String? { moneyWords[String(word)] ?? (codes.contains(word.uppercased()) ? word.uppercased() : nil) }

    /// "100 usd in inr", "$5k to eur"
    static func amount(_ text: String) -> (value: Double, from: String, to: String)? {
        guard let m = text.lowercased().trimmingCharacters(in: .whitespaces)
            .wholeMatch(of: #/([$€£₹¥]?)\s*([\d.,]+)\s*([km]?)\s*([a-z$€£₹¥]*)\s+(?:in|to|as)\s+([a-z$€£₹¥]+)/#),
              var value = Double(m.2.replacingOccurrences(of: ",", with: "")),
              let from = currency(m.1.isEmpty ? m.4 : m.1), let to = currency(m.5) else { return nil }
        if m.3 == "k" { value *= 1000 } else if m.3 == "m" { value *= 1_000_000 }
        return (value, from, to)
    }

    private static func money(_ text: String, _ rates: [String: Double]) -> String? {
        guard let ask = amount(text), let from = rates[ask.from], let to = rates[ask.to], from > 0 else { return nil }
        return (ask.value / from * to).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_US"))) + " " + ask.to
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
            if at < text.count, text[at].isASCII, text[at].isLetter { return named() }
            let start = at
            while at < text.count, text[at].isASCII, text[at].isNumber || text[at] == "." { at += 1 }
            return Double(String(text[start..<at]))
        }

        /// pi, or a function such as sqrt(16) or max(1, 2)
        private mutating func named() -> Double? {
            let start = at
            while at < text.count, text[at].isASCII, text[at].isLetter { at += 1 }
            let name = String(text[start..<at])
            if let constant = ["pi": Double.pi, "e": M_E][name] { return constant }
            guard take("(") != nil, let first = sum() else { return nil }
            var all = [first]
            while take(",") != nil {
                guard let next = sum() else { return nil }
                all.append(next)
            }
            guard take(")") != nil else { return nil }
            switch name {
            case "min": return all.min()
            case "max": return all.max()
            case "sum": return all.reduce(0, +)
            case "avg": return all.reduce(0, +) / Double(all.count)
            default: break
            }
            let one: [String: (Double) -> Double] = ["sqrt": sqrt, "cbrt": cbrt, "abs": abs, "round": { $0.rounded() }, "floor": floor, "ceil": ceil,
                                                     "sin": sin, "cos": cos, "tan": tan, "ln": log, "log": log10]
            return all.count == 1 ? one[name]?(first) : nil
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

/// Dates and time zones: "days until 31 mar", "3 weeks from now", "time in tokyo", "5pm london in sf".
enum Clock {
    static func answer(_ text: String, now: Date, zone: TimeZone) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func day(_ date: Date) -> String {
            var style = Date.FormatStyle(date: .complete, time: .omitted, locale: Locale(identifier: "en_US"))
            style.timeZone = zone
            return style.format(date)
        }
        if let m = text.wholeMatch(of: #/(?:time in|time|now in) ([a-z \/_]+)/#) {
            return find(m.1).map { clock(now, $0, from: nil) }
        }
        if let m = text.wholeMatch(of: #/(\d{1,2})(?::(\d{2}))?\s*(am|pm)?(?: ([a-z \/_]+?))? (?:in|to) ([a-z \/_]+)/#), m.2 != nil || m.3 != nil,
           var hour = Int(m.1), hour < 24, let from = m.4.map({ find($0) }) ?? zone, let to = m.5 == "local" ? zone : find(m.5) {
            if let half = m.3 {
                guard (1...12).contains(hour) else { return nil }
                hour = hour % 12 + (half == "pm" ? 12 : 0)
            }
            var there = Calendar(identifier: .gregorian)
            there.timeZone = from
            guard let minute = Int(m.2 ?? "0"), minute < 60, let date = there.date(bySettingHour: hour, minute: minute, second: 0, of: now) else { return nil }
            return clock(date, to, from: from)
        }
        if let m = text.wholeMatch(of: #/(days|weeks) (until|till|to|since) (.+)/#), var date = date(String(m.3), now: now, zone: zone) {
            let since = m.2 == "since", today = calendar.startOfDay(for: now)
            // A date without a year means the coming one, or the last one for "since".
            let namesYear = m.3.contains(#/\d{4}/#)
            if !namesYear, !since, date < today { date = calendar.date(byAdding: .year, value: 1, to: date) ?? date }
            if !namesYear, since, date > now { date = calendar.date(byAdding: .year, value: -1, to: date) ?? date }
            let days = abs(calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0)
            let n = m.1 == "weeks" ? Double(days) / 7 : Double(days)
            return "\(n.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))) \(m.1)"
        }
        let units: [String: Calendar.Component] = ["day": .day, "week": .weekOfYear, "month": .month, "year": .year]
        if let m = text.wholeMatch(of: #/(?:(today|now|tomorrow) ([+\-]) |in )?(\d{1,5}) (day|week|month|year)s?( from now| from today| ago)?/#),
           m.1 != nil || m.5 != nil || text.hasPrefix("in "), let n = Int(m.3), let unit = units[String(m.4)] {
            let back = m.2 == "-" || m.5 == " ago"
            let start = m.1 == "tomorrow" ? now.addingTimeInterval(86400) : now
            return calendar.date(byAdding: unit, value: back ? -n : n, to: start).map(day)
        }
        return nil
    }

    static func date(_ text: String, now: Date, zone: TimeZone) -> Date? {
        for format in ["d MMM yyyy", "MMM d yyyy", "MMM d, yyyy", "yyyy-MM-dd", "d MMM", "MMM d"] {
            let reader = DateFormatter()
            reader.locale = Locale(identifier: "en_US_POSIX")
            reader.timeZone = zone
            reader.defaultDate = nil
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let short = !format.contains("y")
            reader.dateFormat = short ? format + " yyyy" : format
            if let date = reader.date(from: short ? "\(text) \(calendar.component(.year, from: now))" : text) { return date }
        }
        if text == "christmas" { return date("25 dec", now: now, zone: zone) }
        if text == "new year" { return date("1 jan", now: now, zone: zone) }
        return nil
    }

    private static let short = [
        "sf": "America/Los_Angeles", "san francisco": "America/Los_Angeles", "la": "America/Los_Angeles", "seattle": "America/Los_Angeles", "pst": "America/Los_Angeles", "pt": "America/Los_Angeles",
        "nyc": "America/New_York", "boston": "America/New_York", "est": "America/New_York", "et": "America/New_York", "austin": "America/Chicago", "cst": "America/Chicago",
        "ldn": "Europe/London", "uk": "Europe/London", "cet": "Europe/Paris", "germany": "Europe/Berlin", "france": "Europe/Paris",
        "india": "Asia/Kolkata", "ist": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "pune": "Asia/Kolkata", "delhi": "Asia/Kolkata", "bangalore": "Asia/Kolkata", "bengaluru": "Asia/Kolkata",
        "hyderabad": "Asia/Kolkata", "chennai": "Asia/Kolkata", "japan": "Asia/Tokyo", "china": "Asia/Shanghai", "beijing": "Asia/Shanghai", "korea": "Asia/Seoul",
        "utc": "GMT", "gmt": "GMT", "local": "",
    ]

    static func find(_ place: Substring) -> TimeZone? {
        let place = place.trimmingCharacters(in: .whitespaces)
        if place == "local" { return .current }
        if let known = short[place] { return TimeZone(identifier: known) }
        let name = "/" + place.replacingOccurrences(of: " ", with: "_")
        return TimeZone.knownTimeZoneIdentifiers.first { $0.lowercased().hasSuffix(name) }.flatMap(TimeZone.init(identifier:))
    }

    /// Adds the weekday when it's another day there.
    private static func clock(_ date: Date, _ zone: TimeZone, from: TimeZone?) -> String {
        let writer = DateFormatter()
        writer.locale = Locale(identifier: "en_US_POSIX")
        writer.timeZone = zone
        writer.dateFormat = "h:mm a, EEE"
        return writer.string(from: date)
    }
}
