import Foundation

enum DetectedDocumentType: String, Codable {
    case payStub, schedule, receipt, flight, eventTicket, hotel, unknown
}

struct ReceiptLineItem: Identifiable, Codable {
    let id: UUID
    var description: String
    var amount: String

    init(id: UUID = UUID(), description: String, amount: String) {
        self.id = id
        self.description = description
        self.amount = amount
    }
}

struct ParsedReceiptFields {
    var merchant: String?
    var date: Date?
    var subtotal: String?
    var tax: String?
    var tip: String?
    var total: String?
    var lineItems: [ReceiptLineItem]
}

struct ParsedTravelFields {
    var kind: TravelDocumentKind
    var title: String?
    var date: Date?
    var confirmationNumber: String?
    var location: String?
}

/// Second domain module built on `PayrollOCR`'s generic Vision engine (`recognizedTextLines`,
/// `extractAmount`, `detectedDates`) — mirrors that file's "generic engine + type-specific parser"
/// shape rather than restructuring it. `PayrollOCR.parsePayStub`/`parseSchedule` are untouched.
enum DocumentImportOCR {
    private static let trailingAmountPattern = #"\(?\$?\s*[0-9]{1,4}(?:,[0-9]{3})*\.[0-9]{2}\)?\s*$"#

    private static let summaryKeywords: [(field: String, keywords: [String])] = [
        ("subtotal", ["subtotal", "sub total", "sub-total"]),
        ("tax", ["tax"]),
        ("tip", ["tip", "gratuity"]),
        ("total", ["total", "balance", "amount due"])
    ]

    // MARK: - Document type detection

    static func detectDocumentType(lines: [String]) -> DetectedDocumentType {
        let text = lines.joined(separator: " ").lowercased()
        let keywordsByType: [DetectedDocumentType: [String]] = [
            .payStub: ["gross pay", "net pay", "deductions", "earnings statement", "employer"],
            .receipt: ["subtotal", "sales tax", "total due", "cash tend", "change due", "qty"],
            .flight: ["boarding pass", "gate", "seat", "departure", "arrival", "flight", "terminal"],
            .eventTicket: ["admit one", "general admission", "section", "row", "doors open", "venue"],
            .hotel: ["check-in", "check-out", "confirmation number", "nights", "room"]
        ]

        var scores: [DetectedDocumentType: Int] = [:]
        for (type, keywords) in keywordsByType {
            scores[type] = keywords.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
        }

        if !PayrollOCR.parseSchedule(lines: lines).isEmpty {
            scores[.schedule, default: 0] += 3
        }
        if parseReceipt(lines: lines).lineItems.count >= 2 {
            scores[.receipt, default: 0] += 2
        }

        guard let best = scores.max(by: { $0.value < $1.value }), best.value > 0 else { return .unknown }
        return best.key
    }

    // MARK: - Receipt

    static func parseReceipt(lines: [String]) -> ParsedReceiptFields {
        var fields = ParsedReceiptFields(merchant: nil, date: nil, subtotal: nil, tax: nil, tip: nil, total: nil, lineItems: [])

        guard let regex = try? NSRegularExpression(pattern: trailingAmountPattern) else { return fields }

        for line in lines {
            let lowered = line.lowercased()
            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex.firstMatch(in: line, range: range) else {
                if fields.merchant == nil, line.rangeOfCharacter(from: .letters) != nil {
                    fields.merchant = line.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                continue
            }

            let matchedText = (line as NSString).substring(with: match.range)
            guard let amount = PayrollOCR.extractAmount(from: matchedText, allowNoDollarSign: true) else { continue }

            if let summaryField = summaryKeywords.first(where: { pair in pair.keywords.contains { lowered.contains($0) } }) {
                switch summaryField.field {
                case "subtotal": fields.subtotal = amount
                case "tax": fields.tax = amount
                case "tip": fields.tip = amount
                default: fields.total = amount
                }
                continue
            }

            let descriptionRange = line.startIndex..<(Range(match.range, in: line)?.lowerBound ?? line.endIndex)
            let description = line[descriptionRange].trimmingCharacters(in: .whitespacesAndNewlines)
            if !description.isEmpty {
                fields.lineItems.append(ReceiptLineItem(description: description, amount: amount))
            }
        }

        fields.date = PayrollOCR.detectedDates(in: lines.joined(separator: " ")).first
        return fields
    }

    // MARK: - Travel documents (flight / event ticket / hotel)

    static func parseTravelDocument(lines: [String], kind: TravelDocumentKind) -> ParsedTravelFields {
        let joined = lines.joined(separator: " ")
        var fields = ParsedTravelFields(kind: kind, title: nil, date: nil, confirmationNumber: nil, location: nil)

        fields.date = PayrollOCR.detectedDates(in: joined).first

        let confirmationKeywords = ["confirmation", "record locator", "booking ref", "reservation", "pnr"]
        if let confirmationPattern = try? NSRegularExpression(pattern: #"\b[A-Z0-9]{5,7}\b"#) {
            for line in lines {
                let lowered = line.lowercased()
                guard confirmationKeywords.contains(where: { lowered.contains($0) }) else { continue }
                let range = NSRange(line.startIndex..., in: line)
                if let match = confirmationPattern.firstMatch(in: line, range: range),
                   let matchRange = Range(match.range, in: line) {
                    fields.confirmationNumber = String(line[matchRange])
                    break
                }
            }
        }

        if let airportPattern = try? NSRegularExpression(pattern: #"\b([A-Z]{3})\s*[-–—→>]\s*([A-Z]{3})\b"#) {
            for line in lines {
                let range = NSRange(line.startIndex..., in: line)
                if let match = airportPattern.firstMatch(in: line, range: range), let matchRange = Range(match.range, in: line) {
                    fields.location = String(line[matchRange])
                    break
                }
            }
        }

        if fields.location == nil, kind == .event {
            let venueKeywords = ["venue", "location", "at "]
            for line in lines {
                let lowered = line.lowercased()
                if venueKeywords.contains(where: { lowered.contains($0) }) {
                    fields.location = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }

        fields.title = lines.first { line in
            let lowered = line.lowercased()
            let hasLetters = line.rangeOfCharacter(from: .letters) != nil
            let looksLikeAmount = PayrollOCR.extractAmount(from: line, allowNoDollarSign: false) != nil
            return hasLetters && !looksLikeAmount && !lowered.contains("confirmation")
        }?.trimmingCharacters(in: .whitespacesAndNewlines)

        return fields
    }
}
