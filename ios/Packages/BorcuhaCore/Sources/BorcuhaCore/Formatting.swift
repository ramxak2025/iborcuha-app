import Foundation

public enum APIDate {
    public static func parse(_ value: String, timeZone: TimeZone = .current) -> Date? {
        if value.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil {
            let style = Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day()
            guard let date = try? style.parse(value), style.format(date) == value else { return nil }
            return date
        }
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
            return date
        }
        return try? Date.ISO8601FormatStyle().parse(value)
    }

    public static func timestamp(_ value: Date) -> String {
        value.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    public static func dateOnly(_ value: Date, timeZone: TimeZone = .current) -> String {
        value.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }
}

public enum Money {
    public static func formatted(
        _ minorUnits: Int,
        currency: String = "RUB",
        locale: Locale = Locale(identifier: "ru_RU")
    ) -> String {
        (Decimal(minorUnits) / 100).formatted(.currency(code: currency).locale(locale))
    }

    public static func minorUnits(
        from value: String,
        locale: Locale = Locale(identifier: "ru_RU")
    ) -> Int? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let separator = locale.decimalSeparator ?? "."
        let segments = cleaned.components(separatedBy: separator)
        guard (1...2).contains(segments.count),
              let integerPart = segments.first,
              !integerPart.isEmpty,
              segments.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              segments.count == 1 || (1...2).contains(segments[1].count),
              let amount = Decimal(string: cleaned, locale: locale)
        else { return nil }
        let minor = amount * 100
        guard minor <= Decimal(Int.max) else { return nil }
        return NSDecimalNumber(decimal: minor).intValue
    }
}
