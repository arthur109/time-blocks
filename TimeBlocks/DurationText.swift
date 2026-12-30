import Foundation

/// Reads and tidies durations typed as "1h", "30m", "12h 1m", "1h30", "1.5h" or "45".
nonisolated enum DurationText {
    /// Tidies text while it is being typed: "1H30M" becomes "1h 30m".
    static func format(_ input: String) -> String {
        var output = ""
        var number = ""
        var hasHours = false

        for character in input.lowercased() {
            switch character {
            case "0"..."9" where number.count < 4:
                if number.isEmpty && hasHours { output += " " }
                number.append(character)
                output.append(character)
            case ".", ",":
                guard !hasHours, !number.isEmpty, !number.contains(".") else { continue }
                number.append(".")
                output.append(".")
            case "h", ":":
                guard !hasHours, !number.isEmpty else { continue }
                output.append("h")
                number = ""
                hasHours = true
            case "m":
                guard !number.isEmpty else { continue }
                return output + "m"
            default:
                continue
            }
        }
        return output
    }

    /// Whole minutes, or nil if the text isn't a duration from 1 minute to 24 hours.
    /// A number without a unit is minutes.
    static func minutes(from input: String) -> Int? {
        let text = format(input)
        let total: Double
        if let h = text.firstIndex(of: "h") {
            guard let hours = Double(text[..<h]) else { return nil }
            let rest = text[text.index(after: h)...].filter(\.isNumber)
            total = hours * 60 + (Double(rest) ?? 0)
        } else {
            guard let value = Int(text.replacing("m", with: "")) else { return nil }
            total = Double(value)
        }
        let minutes = Int(total.rounded())
        return (1...1440).contains(minutes) ? minutes : nil
    }

    static func string(minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }

    /// Time spent, in seconds while it is under a minute.
    static func string(spent: TimeInterval) -> String {
        if spent > 0, spent < 59.5 { return "\(max(1, Int(spent.rounded())))s" }
        return string(minutes: Int((spent / 60).rounded()))
    }

    /// "1 hour 12 minutes", or in seconds while it is under a minute.
    static func words(seconds: Int) -> String {
        let (hours, minutes) = Int((Double(seconds) / 60).rounded()).quotientAndRemainder(dividingBy: 60)
        let parts = seconds < 60 ? [(seconds, "second")] : [(hours, "hour"), (minutes, "minute")]
        return parts.filter { $0.0 > 0 }.map { "\($0) \($1)\($0 == 1 ? "" : "s")" }.joined(separator: " ")
    }

    /// The same, for after "the last": "minute" rather than "1 minute".
    static func span(seconds: Int) -> String {
        let words = words(seconds: max(1, seconds))
        return words.hasPrefix("1 ") && words.count { $0 == " " } == 1 ? String(words.dropFirst(2)) : words
    }

    /// A running clock: "24:13" or "1:05:12".
    static func clock(seconds: Int) -> String {
        Duration.seconds(seconds).formatted(
            .time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond)
        )
    }
}
