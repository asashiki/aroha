import Foundation

/// Numbers and lengths of time as they are said or as the recognition writes them: "三十", "30", "一点五", "十二分半".
enum SpokenNumber {
    private static let digits: [Character: Double] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6,
                                                      "七": 7, "八": 8, "九": 9]
    private static let units: [Character: Double] = ["十": 10, "百": 100, "千": 1000]

    /// nil unless all of it is one number.
    static func number(_ text: String) -> Double? {
        if text == "半" { return 0.5 }
        if text.hasSuffix("个半") { return number(String(text.dropLast(2))).map { $0 + 0.5 } }
        if text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) { return Double(text) }
        let parts = text.split(separator: "点", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = whole(parts[0]) else { return nil }
        guard parts.count == 2 else { return whole }
        var fraction = 0.0, place = 0.1
        for character in parts[1] {
            guard let digit = digits[character] ?? character.wholeNumberValue.map(Double.init) else { return nil }
            fraction += digit * place
            place /= 10
        }
        return parts[1].isEmpty ? nil : whole + fraction
    }

    private static func whole(_ text: Substring) -> Double? {
        guard !text.isEmpty else { return nil }
        var sum = 0.0, digit: Double?, last = 1.0, isExact = false
        for character in text {
            if let value = digits[character] {
                guard digit == nil || digit == 0 else { return nil }
                digit = value
                if value == 0 { isExact = true }
            } else if let unit = units[character] {
                sum += (digit ?? 1) * unit
                digit = nil
                last = unit
            } else {
                return nil
            }
        }
        // "一百五" is 150.
        return sum + (digit ?? 0) * (last >= 100 && !isExact ? last / 10 : 1)
    }

    /// Seconds. nil unless all of it is one length of time with a unit.
    static func duration(_ text: String) -> Double? {
        var rest = text[...], sum = 0.0, isFound = false, isMinute = false
        for (names, unit) in [(["个小时", "小时", "个钟头", "钟头"], 3600.0), (["分钟", "分"], 60), (["秒钟", "秒"], 1)] {
            guard let range = names.lazy.compactMap({ rest.range(of: $0) }).first else { continue }
            guard let count = number(String(rest[..<range.lowerBound])) else { return nil }
            sum += count * unit
            rest = rest[range.upperBound...]
            isFound = true
            isMinute = unit == 60
            if unit > 1, rest.hasPrefix("半") {
                sum += unit / 2
                rest = rest.dropFirst(rest.hasPrefix("半钟") ? 2 : 1)
            }
        }
        // "一分三十".
        if isMinute, !rest.isEmpty, let seconds = number(String(rest)), seconds < 60 { return sum + seconds }
        return isFound && rest.isEmpty ? sum : nil
    }

    enum Kind { case number, duration }

    /// The longest part of `text` that is a number of this kind.
    static func find(_ kind: Kind, in text: [Character], where fits: (Double) -> Bool = { _ in true }) -> (range: Range<Int>, value: Double)? {
        for length in stride(from: text.count, to: 0, by: -1) {
            for start in 0...(text.count - length) {
                let part = String(text[start..<start + length])
                if let value = kind == .number ? number(part) : duration(part), fits(value) { return (start..<start + length, value) }
            }
        }
        return nil
    }
}
