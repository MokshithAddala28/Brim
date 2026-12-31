import Foundation

/// Small sums for the command bar: "12*4", "(3+4)/2", "15% of 80", "80 + 15%".
enum Sums {
    static func answer(_ text: String, decimal: String = Locale.current.decimalSeparator ?? ".") -> Double? {
        var s = text.lowercased().replacingOccurrences(of: " of ", with: "*").replacingOccurrences(of: "=", with: "")
        s = String(s.filter { !$0.isWhitespace })
        s = dotted(s, decimal: decimal)
        for (a, b) in [("×", "*"), ("x", "*"), ("÷", "/"), ("−", "-"), ("**", "^")] { s = s.replacingOccurrences(of: a, with: b) }
        // A lone number isn't a question.
        guard s.count < 200, s.contains(where: \.isNumber), s.dropFirst().contains(where: { "+-*/^%".contains($0) }) else { return nil }
        var p = Parser(Array(s))
        guard let v = p.sum(), p.isDone, v.value.isFinite else { return nil }
        return v.value
    }

    /// Numbers the way Swift reads them. With a decimal comma, "1.500" is fifteen hundred but "1.5" is still one and a half.
    static func dotted(_ s: String, decimal: String) -> String {
        guard decimal == "," else { return s.replacingOccurrences(of: ",", with: "") }
        return s.replacingOccurrences(of: #"(?<=[1-9]|[1-9]\d|\d{3})\.(?=\d{3}(?!\d))"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: ",", with: ".")
    }

    /// For people: "1,234.5".
    static func shown(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...digits(v)))) }
    /// For pasting into something else: "1234.5".
    static func plain(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...digits(v))).grouping(.never)) }
    private static func digits(_ v: Double) -> Int { abs(v) >= 1000 ? 2 : abs(v) >= 0.01 ? 4 : 8 }

    private struct Parser {
        /// "15%" on its own is 0.15, but "80 + 15%" adds 15% of the 80.
        struct Value { var value: Double; var isPercent = false }
        let s: [Character]
        var i = 0, depth = 0

        init(_ s: [Character]) { self.s = s }
        var isDone: Bool { i == s.count }
        var next: Character? { i < s.count ? s[i] : nil }

        mutating func take(_ options: String) -> Character? {
            guard let c = next, options.contains(c) else { return nil }
            i += 1
            return c
        }

        mutating func sum() -> Value? {
            guard var a = product() else { return nil }
            while let op = take("+-") {
                guard let b = product() else { return nil }
                let part = b.isPercent && !a.isPercent ? a.value * b.value : b.value
                a = Value(value: op == "+" ? a.value + part : a.value - part)
            }
            return a
        }

        mutating func product() -> Value? {
            guard var a = power() else { return nil }
            while let op = take("*/") {
                guard let b = power() else { return nil }
                a = Value(value: op == "*" ? a.value * b.value : a.value / b.value)
            }
            return a
        }

        mutating func power() -> Value? {
            if take("-") != nil { return power().map { Value(value: -$0.value, isPercent: $0.isPercent) } }
            guard var a = atom() else { return nil }
            if take("^") != nil {
                guard let b = power() else { return nil }
                a = Value(value: pow(a.value, b.value))
            }
            return a
        }

        mutating func atom() -> Value? {
            var v: Double
            if take("(") != nil {
                depth += 1
                guard depth < 40, let inside = sum(), take(")") != nil else { return nil }
                depth -= 1
                v = inside.value
            } else {
                let from = i
                while let c = next, c.isASCII, c.isNumber || c == "." { i += 1 }
                guard i > from, let n = Double(String(s[from..<i])) else { return nil }
                v = n
            }
            var percent = false
            while take("%") != nil { v /= 100; percent = true }
            return Value(value: v, isPercent: percent)
        }
    }
}

/// "10 km in miles", "72 f to c", or just "10 km".
enum Units {
    private static let all: [([String], Dimension)] = [
        (["km", "kilometer", "kilometers", "kilometre", "kilometres"], UnitLength.kilometers), (["m", "meter", "meters", "metre", "metres"], UnitLength.meters),
        (["cm", "centimeter", "centimeters", "centimetres"], UnitLength.centimeters), (["mm", "millimeter", "millimeters"], UnitLength.millimeters),
        (["mi", "mile", "miles"], UnitLength.miles), (["ft", "foot", "feet", "'"], UnitLength.feet), (["yd", "yard", "yards"], UnitLength.yards),
        (["in", "inch", "inches", "\""], UnitLength.inches),
        (["kg", "kilo", "kilos", "kilogram", "kilograms"], UnitMass.kilograms), (["g", "gram", "grams"], UnitMass.grams),
        (["lb", "lbs", "pound", "pounds"], UnitMass.pounds), (["oz", "ounce", "ounces"], UnitMass.ounces), (["stone", "st"], UnitMass.stones),
        (["c", "°c", "celsius"], UnitTemperature.celsius), (["f", "°f", "fahrenheit"], UnitTemperature.fahrenheit), (["k", "kelvin"], UnitTemperature.kelvin),
        (["l", "liter", "liters", "litre", "litres"], UnitVolume.liters), (["ml", "milliliter", "milliliters"], UnitVolume.milliliters),
        (["gal", "gallon", "gallons"], UnitVolume.gallons), (["cup", "cups"], UnitVolume.cups), (["floz"], UnitVolume.fluidOunces),
        (["tbsp", "tablespoon", "tablespoons"], UnitVolume.tablespoons), (["tsp", "teaspoon", "teaspoons"], UnitVolume.teaspoons), (["pt", "pint", "pints"], UnitVolume.pints),
        (["km/h", "kmh", "kph"], UnitSpeed.kilometersPerHour), (["mph"], UnitSpeed.milesPerHour), (["m/s"], UnitSpeed.metersPerSecond),
        (["s", "sec", "second", "seconds"], UnitDuration.seconds), (["min", "mins", "minute", "minutes"], UnitDuration.minutes), (["h", "hr", "hrs", "hour", "hours"], UnitDuration.hours),
        (["kb"], UnitInformationStorage.kilobytes), (["mb"], UnitInformationStorage.megabytes), (["gb"], UnitInformationStorage.gigabytes), (["tb"], UnitInformationStorage.terabytes),
    ]

    /// What to show when nobody said what to turn it into.
    private static let partner: [(Dimension, Dimension)] = [
        (UnitLength.kilometers, UnitLength.miles), (UnitLength.meters, UnitLength.feet), (UnitLength.centimeters, UnitLength.inches), (UnitLength.millimeters, UnitLength.inches),
        (UnitLength.yards, UnitLength.meters), (UnitMass.kilograms, UnitMass.pounds), (UnitMass.grams, UnitMass.ounces), (UnitMass.stones, UnitMass.kilograms),
        (UnitTemperature.celsius, UnitTemperature.fahrenheit), (UnitTemperature.kelvin, UnitTemperature.celsius), (UnitVolume.liters, UnitVolume.gallons),
        (UnitVolume.milliliters, UnitVolume.fluidOunces), (UnitVolume.cups, UnitVolume.milliliters), (UnitVolume.tablespoons, UnitVolume.milliliters),
        (UnitVolume.teaspoons, UnitVolume.milliliters), (UnitVolume.pints, UnitVolume.milliliters), (UnitSpeed.kilometersPerHour, UnitSpeed.milesPerHour),
    ]

    private static func unit(_ name: String) -> Dimension? { all.first { $0.0.contains(name) }?.1 }

    static func convert(_ text: String, decimal: String = Locale.current.decimalSeparator ?? ".") -> Measurement<Dimension>? {
        let s = text.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "fl oz", with: "floz")
        let number = s.prefix { $0.isNumber || ".,-".contains($0) }
        guard let n = Double(Sums.dotted(String(number), decimal: decimal)) else { return nil }
        var words = s.dropFirst(number.count).split(separator: " ").map(String.init)
        guard let first = words.first, let from = unit(first) else { return nil }
        words.removeFirst()
        if words.count > 1, ["in", "to", "as", "into", "="].contains(words[0]) { words.removeFirst() }
        let to: Dimension
        if words.isEmpty {
            // Time on its own is a timer, not a conversion.
            guard let p = partner.first(where: { $0.0 == from })?.1 ?? partner.first(where: { $0.1 == from })?.0 else { return nil }
            to = p
        } else {
            guard words.count == 1, let u = unit(words[0]), type(of: u) == type(of: from), u != from else { return nil }
            to = u
        }
        return Measurement(value: n, unit: from).converted(to: to)
    }

    static func shown(_ m: Measurement<Dimension>) -> String {
        let f = MeasurementFormatter()
        f.unitOptions = .providedUnit
        f.unitStyle = .medium
        f.numberFormatter.maximumFractionDigits = abs(m.value) >= 100 ? 1 : 2
        return f.string(from: m)
    }
}

/// "10", "10 min", "1h30", "90s", "1:30".
enum Durations {
    /// The time in a few words, and the other words around it. A bare number counts as minutes only if asked to.
    static func read(_ text: String, bareMinutes: Bool) -> (seconds: TimeInterval, rest: String)? {
        var rest = " " + text.lowercased() + " ", total = 0.0, found = false
        // 1:30 is a minute and a half; 1:05:00 has hours.
        if let r = rest.range(of: #"(?<= )\d{1,2}(:\d{2}){1,2}(?= )"#, options: .regularExpression) {
            total = rest[r].split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            found = true
            rest.removeSubrange(r)
        }
        let kinds: [(String, Double)] = [("h|hr|hrs|hours?|std", 3600), ("m|mins?|minutes?", 60), ("s|secs?|seconds?", 1)]
        for (names, size) in kinds where !(found && total > 0 && rest.trimmingCharacters(in: .whitespaces).isEmpty) {
            guard let r = rest.range(of: "(?<=[ a-z])[0-9]+([.,][0-9]+)? ?(\(names))(?=[ 0-9])", options: .regularExpression) else { continue }
            let n = rest[r].prefix { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".")
            total += (Double(n) ?? 0) * size
            found = true
            rest.replaceSubrange(r, with: size == 3600 ? " " : "")
            // "1h30": what's left after the hours is minutes.
            if size == 3600, let m = rest.range(of: #"(?<= )\d{1,2}(?= (?!(m|mins?|minutes?|s|secs?|seconds?) ))"#, options: .regularExpression) {
                total += (Double(rest[m]) ?? 0) * 60
                rest.removeSubrange(m)
            }
        }
        if !found, bareMinutes, let r = rest.range(of: #"(?<= )\d+([.,]\d+)?(?= )"#, options: .regularExpression) {
            total = (Double(rest[r].replacingOccurrences(of: ",", with: ".")) ?? 0) * 60
            found = true
            rest.removeSubrange(r)
        }
        guard found, total >= 1, total <= 24 * 3600 else { return nil }
        return (total, rest.split(separator: " ").joined(separator: " "))
    }

    /// "10 min", "1 hr 30 min", "45 sec".
    static func shown(_ s: TimeInterval) -> String {
        let s = Int(s.rounded()), h = s / 3600, m = (s % 3600) / 60, r = s % 60
        return [h > 0 ? "\(h) hr" : "", m > 0 ? "\(m) min" : "", r > 0 && h == 0 ? "\(r) sec" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
