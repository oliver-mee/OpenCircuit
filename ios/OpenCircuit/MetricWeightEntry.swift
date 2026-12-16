import Foundation

enum MetricWeightEntry {
    static func display(_ kg: Double, locale: Locale) -> String {
        kg.formatted(.number.grouping(.never).precision(.fractionLength(1)).locale(locale))
    }

    static func parse(_ text: String, locale: Locale) -> Double? {
        let separator = locale.decimalSeparator ?? "."
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.components(separatedBy: separator)
        guard parts.count <= 2, let last = parts.last, !last.isEmpty else { return nil }

        // Interpret only ungrouped decimal input so the wrong separator can't change the scale.
        var decimal = ""
        for (index, part) in parts.enumerated() {
            if index > 0 { decimal.append(".") }
            for digit in part {
                guard digit.unicodeScalars.count == 1,
                      digit.unicodeScalars.first?.properties.generalCategory == .decimalNumber,
                      let value = digit.wholeNumberValue else { return nil }
                decimal.append(String(value))
            }
        }
        guard let kg = Double(decimal), kg.isFinite else { return nil }
        return kg
    }
}
