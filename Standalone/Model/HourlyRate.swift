import Foundation

/// The standalone ledger accepts dollar amounts in whole cents.
/// Never guess whether a separator followed by three digits means thousands.
struct HourlyRate {
    let storageText: String
    let dollars: Double

    init?(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts.count == 1 || (1...2).contains(parts[1].count),
              let value = Double(text), value > 0, value.isFinite else { return nil }

        // A cent must survive a round trip through the ledger's Double representation.
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        let centsText = String(parts[0]) + fraction + String(repeating: "0", count: 2 - fraction.count)
        guard let cents = Int(centsText), cents <= 9_007_199_254_740_991,
              (value * 100).rounded() == Double(cents) else { return nil }
        storageText = text
        dollars = value
    }
}
