import Foundation

/// Which week a schedule photo is for, read from what is printed on it, and the folding of the same week imported again.
enum ScheduleWeek {
    private static let months = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]
    private static let monthName = #"(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?"#
    private static let numberAfterName = #"\s*(\d{1,2})(?:st|nd|rd|th)?\b"#

    /// "Week of July 12th" (also "Week ofjuly 12th"), "Week of 7/12", "Jul 19 – Jul 25", "7/19 - 7/25", then the earliest dated weekday header ("Sunday - 7/19").
    static func printedStart(in text: String, near reference: Date, calendar: Calendar = .current) -> Date? {
        let lower = text.lowercased()
        let patterns: [(String, Bool)] = [
            (#"week\s*of:?\s*"# + monthName + numberAfterName, true),
            (#"week\s*of:?\s*(\d{1,2})/(\d{1,2})\b"#, false),
            (#"\b"# + monthName + numberAfterName + #"\s*(?:-|–|—|to)\s*(?:"# + monthName + #"\s*)?\d{1,2}\b"#, true),
            (#"\b(\d{1,2})/(\d{1,2})\s*(?:-|–|—|to)\s*\d{1,2}/\d{1,2}\b"#, false),
        ]
        for (pattern, named) in patterns {
            if let found = firstMatch(pattern, in: lower), let date = date(found, named: named, near: reference, calendar: calendar) { return date }
        }
        let headers = matches(#"\b(?:sun|mon|tue|wed|thu|fri|sat)[a-z]*\s*[-–—:]?\s*(\d{1,2})/(\d{1,2})\b"#, in: lower)
            .compactMap { date($0, named: false, near: reference, calendar: calendar) }
        return headers.min()
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? { matches(pattern, in: text).first }

    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: whole).map { match in
            (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }

    private static func date(_ parts: [String], named: Bool, near reference: Date, calendar: Calendar) -> Date? {
        let month: Int?, day: Int?
        if named { month = parts.first.flatMap { months[String($0.prefix(3))] }; day = parts.dropFirst().first.flatMap { Int($0) } }
        else { month = parts.first.flatMap { Int($0) }; day = parts.dropFirst().first.flatMap { Int($0) } }
        guard let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        let year = calendar.component(.year, from: reference)
        return [year - 1, year, year + 1]
            .compactMap { calendar.date(from: DateComponents(year: $0, month: month, day: day)) }
            .filter { calendar.component(.day, from: $0) == day }
            .min { abs($0.timeIntervalSince(reference)) < abs($1.timeIntervalSince(reference)) }
    }

    static func tidy(_ records: [ScheduleImportRecord], calendar: Calendar = .current) -> (kept: [ScheduleImportRecord], folded: [ScheduleImportRecord]) {
        fold(records.map { record in
            var fixed = record
            if let printed = printedStart(in: record.extractedText, near: record.createdAt, calendar: calendar) { fixed.weekStartDate = printed }
            else if let old = record.weekStartDate { fixed.weekStartDate = calendar.startOfDay(for: old) }
            return fixed
        }, calendar: calendar)
    }

    /// The same week of the same workplace imported more than once is one schedule: the import you already reviewed wins, then the one that read the most shifts, then the newest.
    static func fold(_ records: [ScheduleImportRecord], calendar: Calendar = .current) -> (kept: [ScheduleImportRecord], folded: [ScheduleImportRecord]) {
        var groups: [String: [ScheduleImportRecord]] = [:]
        var order: [String] = []
        for record in records {
            let key = record.weekStartDate.map { "\((record.workplaceName ?? "").lowercased())|\(calendar.startOfDay(for: $0).timeIntervalSince1970)" } ?? record.id.uuidString
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(record)
        }
        var kept: [ScheduleImportRecord] = [], folded: [ScheduleImportRecord] = []
        for key in order {
            let group = groups[key] ?? []
            let rank: (ScheduleImportRecord) -> (Int, Int, Date) = { ($0.importStatus == .imported || $0.importStatus == .reviewed ? 1 : 0, $0.shiftCount, $0.createdAt) }
            guard group.count > 1, var best = group.max(by: { rank($0) < rank($1) }) else { kept += group; continue }
            let note = "This week was imported \(group.count) times; this is the one that read the most shifts."
            if !best.warnings.contains(note) { best.warnings.append(note) }
            kept.append(best)
            folded += group.filter { $0.id != best.id }
        }
        return (kept, folded)
    }
}
