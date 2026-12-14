//
//  PayrollOCR.swift
//  Wolf
//
//  On-device Vision text recognition + heuristic field parsing for
//  imported pay stub photos and schedule photos/PDFs. Pure/static so it
//  can run off the main actor without capturing any view state.
//

import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import Vision
import PDFKit

struct ParsedPayStubFields {
    var grossWages: String?
    var tips: String?
    var taxesAndDeductions: String?
    var netPay: String?
    var hours: String?
    var periodStart: Date?
    var periodEnd: Date?
    /// The date THIS check was paid/deposited — the third piece of the payroll pattern
    /// (period start, period end, pay date) that lets the app predict the next paycheck's
    /// exact dates instead of assuming a fixed window.
    var payDate: Date?
}

enum ShiftParseConfidence: String, Codable, Equatable {
    case high
    case medium
    case low

    var label: String {
        switch self {
        case .high: return "High confidence"
        case .medium: return "Medium confidence — please review"
        case .low: return "Low confidence — please review"
        }
    }
}

struct ParsedScheduleShift: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var startTime: Date
    var endTime: Date
    var confidence: ShiftParseConfidence = .high
    var sourceNote: String?
    var sourceLine: String = ""
}

/// One line from the photo that looks like SOMEONE's shift (a resolved date + a readable time
/// range), regardless of whose name is on it or whether a name filter was even set. Lets the
/// review screen offer a manual "check the lines that are actually yours" pass straight against
/// the roster as printed — a real request from a user who could tell exactly which printed line
/// was theirs at a glance but couldn't get the automatic name filter to land on it reliably.
struct ScheduleLineCandidate: Identifiable {
    let id = UUID()
    let sourceLine: String
    let shift: ParsedScheduleShift
}

/// The full result of parsing a schedule: the shifts that were found, plus any
/// warnings the review screen should surface (e.g. detected day labels that
/// never turned into a shift). Warnings exist specifically so the app never
/// silently claims a complete import when it might not be one.
struct ScheduleParseResult {
    var shifts: [ParsedScheduleShift]
    var warnings: [String]
    var rawLines: [String]

    static let empty = ScheduleParseResult(shifts: [], warnings: [], rawLines: [])
}

enum PayrollOCR {

    // MARK: - Text recognition

    static func recognizedTextLines(from imageData: Data) -> [String] {
        guard let uiImage = UIImage(data: imageData) else { return [] }
        return recognizedTextLines(from: uiImage)
    }

    /// Extracts text from a schedule PDF: uses the PDF's embedded text layer
    /// when present, and falls back to rendering + OCR-ing any page that
    /// has no extractable text (i.e. a scanned/photographed schedule).
    static func recognizedTextLines(fromPDF url: URL) -> [String] {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing { url.stopAccessingSecurityScopedResource() }
        }

        guard let document = PDFDocument(url: url) else { return [] }

        var lines: [String] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            if let pageText = page.string, !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(contentsOf: pageText.components(separatedBy: .newlines))
            } else if let image = renderedImage(for: page) {
                lines.append(contentsOf: recognizedTextLines(from: image))
            }
        }
        return lines
    }

    private static func renderedImage(for page: PDFPage) -> UIImage? {
        let pageBounds = page.bounds(for: .mediaBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else { return nil }
        let renderer = UIGraphicsImageRenderer(size: pageBounds.size)
        return renderer.image { context in
            UIColor.white.set()
            context.fill(pageBounds)
            context.cgContext.translateBy(x: 0, y: pageBounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
    }

    /// Runs Vision text recognition, then groups recognized text blocks into
    /// visual rows by vertical position (rather than trusting Vision's raw
    /// top-to-bottom ordering). This makes date/time pairing far more
    /// reliable on tabular schedules where a day and its time range sit in
    /// separate columns but the same physical row.
    private static func recognizedTextLines(from uiImage: UIImage) -> [String] {
        rowLines(from: recognizedTextItems(from: uiImage))
    }

    /// Same OCR pass as `recognizedTextLines`, but splits the page into
    /// left/right columns FIRST (by clustering text boxes on X position)
    /// before grouping into rows. Many posted staff schedules lay two+ days
    /// out side by side (e.g. Sun/Mon/Tue on the left, Wed/Thu/Fri on the
    /// right) — grouping purely by Y position, as `recognizedTextLines` does,
    /// merges unrelated text from both columns into one "row" whenever they
    /// happen to sit at the same height, scrambling dates and times together.
    /// Each returned column is its own top-to-bottom sequence of row strings.
    static func recognizedTextColumns(from imageData: Data) -> [[String]] {
        guard let uiImage = UIImage(data: imageData) else { return [] }
        return recognizedTextColumns(from: uiImage)
    }

    static func recognizedTextColumns(from uiImage: UIImage) -> [[String]] {
        let items = recognizedTextItems(from: uiImage)
        guard !items.isEmpty else { return [] }

        let ranges = detectColumnRanges(items: items)
        guard ranges.count > 1 else { return [rowLines(from: items)] }

        var buckets: [[(text: String, box: CGRect)]] = Array(repeating: [], count: ranges.count)
        for item in items {
            let midX = item.box.midX
            let index = ranges.firstIndex { $0.contains(midX) } ?? (midX < ranges[0].lowerBound ? 0 : ranges.count - 1)
            buckets[index].append(item)
        }
        return buckets.map { rowLines(from: $0) }
    }

    private static func recognizedTextItems(from uiImage: UIImage) -> [(text: String, box: CGRect)] {
        guard let cgImage = uiImage.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let orientation = CGImagePropertyOrientation(uiImage.imageOrientation)
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return (text, observation.boundingBox)
        }
    }

    /// Groups already-recognized text boxes into visual rows by vertical
    /// position, and joins each row's boxes left-to-right.
    private static func rowLines(from items: [(text: String, box: CGRect)]) -> [String] {
        // Vision's normalized coordinates have origin at bottom-left, so a
        // larger midY is higher up the page (i.e. sorting descending gives
        // top-to-bottom reading order).
        let sortedByY = items.sorted { $0.box.midY > $1.box.midY }

        let rowThreshold: CGFloat = 0.025
        var rows: [[(text: String, box: CGRect)]] = []
        for item in sortedByY {
            if let anchor = rows.last?.first, abs(anchor.box.midY - item.box.midY) <= rowThreshold {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }

        // A Y-proximity threshold alone can still merge two DIFFERENT physical rows (e.g. a date
        // header and the first employee's line right underneath it, or two employees on tightly
        // spaced lines) whenever their text happens to fall within that vertical band — whole-page
        // column splitting doesn't fully protect against this on a single-column-looking area, or
        // a skewed photo where the columns aren't cleanly separated. Splitting each row again at
        // its own internal widest horizontal gap catches this directly, independent of the
        // whole-page column decision.
        return rows.flatMap { row in
            splitRowAtInternalGap(row).map { piece in
                piece.sorted { $0.box.minX < $1.box.minX }
                    .map { $0.text }
                    .joined(separator: "  ")
            }
        }
    }

    /// If `row`'s items have one internal horizontal gap that's much wider than a normal
    /// word-to-word gap, splits it into two (recursively, in case more than two rows got merged
    /// together) at that gap. A single employee's own row ("Ben– 7:00 to 2:00") has small,
    /// consistent gaps between its words; a gap this wide almost always means two unrelated rows
    /// — different people, or a header and the row below it — landed in the same Y-band.
    private static func splitRowAtInternalGap(_ row: [(text: String, box: CGRect)]) -> [[(text: String, box: CGRect)]] {
        guard row.count >= 2 else { return [row] }
        let sorted = row.sorted { $0.box.minX < $1.box.minX }

        var maxGap: CGFloat = 0
        var splitIndex = -1
        for index in 1..<sorted.count {
            let gap = sorted[index].box.minX - sorted[index - 1].box.maxX
            if gap > maxGap {
                maxGap = gap
                splitIndex = index
            }
        }

        guard splitIndex > 0, maxGap > 0.05 else { return [row] }
        let left = Array(sorted[..<splitIndex])
        let right = Array(sorted[splitIndex...])
        return splitRowAtInternalGap(left) + splitRowAtInternalGap(right)
    }

    /// Finds the widest horizontal gap between text boxes and, if it's wide
    /// enough (and both sides have enough content to be a real column rather
    /// than a stray margin note), splits the page into two column ranges at
    /// that gap. Returns a single full-width range when no clear column
    /// split exists, so single-column schedules/pay stubs are unaffected.
    ///
    /// The gap is measured relative to the actual spread of text on the page
    /// (max midX − min midX), NOT the full 0...1 image frame — a phone photo
    /// of a sheet of paper taped to a wall usually has the paper filling only
    /// part of the frame, with wall visible on both sides, so a fixed
    /// fraction of the whole image is too strict a bar for a real two-column
    /// gap to clear.
    private static func detectColumnRanges(items: [(text: String, box: CGRect)]) -> [ClosedRange<CGFloat>] {
        guard items.count >= 6 else { return [0...1] }
        let xs = items.map { $0.box.midX }.sorted()
        guard let contentMin = xs.first, let contentMax = xs.last, contentMax > contentMin else { return [0...1] }
        let contentWidth = contentMax - contentMin

        var maxGap: CGFloat = 0
        var splitX: CGFloat = -1
        for index in 1..<xs.count {
            let gap = xs[index] - xs[index - 1]
            if gap > maxGap {
                maxGap = gap
                splitX = (xs[index] + xs[index - 1]) / 2
            }
        }

        guard maxGap > contentWidth * 0.08, splitX > 0 else { return [0...1] }
        let leftCount = xs.filter { $0 < splitX }.count
        let rightCount = xs.count - leftCount
        guard leftCount >= 3, rightCount >= 3 else { return [0...1] }

        return [0...splitX, splitX...1]
    }

    // MARK: - Pay stub parsing

    static func parsePayStub(lines: [String]) -> ParsedPayStubFields {
        var result = ParsedPayStubFields()

        result.grossWages = firstAmount(in: lines, matchingAny: ["gross pay", "gross wages", "gross earnings", "total gross", "total earnings", "earnings total", "gross"])
        result.netPay = firstAmount(in: lines, matchingAny: ["net pay", "net wages", "take home pay", "total net pay", "net amount", "amount paid", "net check", "net"])
        result.taxesAndDeductions = firstAmount(in: lines, matchingAny: ["total deductions", "total taxes", "taxes and deductions", "taxes withheld", "deductions"])
        result.tips = firstAmount(in: lines, matchingAny: ["reported tips", "charged tips", "declared tips", "cash tips", "cc tips", "credit card tips", "tips"])
        result.hours = firstAmount(in: lines, matchingAny: ["total hours", "reg hours", "regular hours", "hours worked", "hours"], allowNoDollarSign: true)

        // Pay date FIRST, so period detection can exclude it — the old code took "the first two
        // dates anywhere on the stub" as the period, which happily grabbed the pay date as the
        // period end whenever the stub printed it earlier/nearby (real report: a Jun 12–25 stub
        // paid Jul 1 came back as "period ends Jul 1").
        let payDateKeywords = ["pay date", "check date", "deposit date", "advice date", "date paid", "payment date"]
        for (index, line) in lines.enumerated() {
            let lowered = line.lowercased()
            guard payDateKeywords.contains(where: { lowered.contains($0) }) else { continue }
            // Column layouts print the label with its date on the NEXT row — same fallback
            // `firstAmount` uses for money.
            var dates = detectedDates(in: line)
            if dates.isEmpty, index + 1 < lines.count { dates = detectedDates(in: lines[index + 1]) }
            guard let date = dates.first else { continue }
            result.payDate = date
            break
        }

        // Pay period, best evidence first:
        // 1) A line that NAMES the period and carries two dates ("Pay period: 6/12/26 – 6/25/26").
        let periodKeywords = ["pay period", "period beginning", "period begin", "period start", "period ending", "period end", "pay cycle", "period:"]
        for (index, line) in lines.enumerated() {
            let lowered = line.lowercased()
            guard periodKeywords.contains(where: { lowered.contains($0) }) else { continue }
            // Same next-row fallback as the pay date: the label and its date(s) are often
            // separate OCR rows in column layouts.
            var dates = detectedDates(in: line)
            if dates.isEmpty, index + 1 < lines.count { dates = detectedDates(in: lines[index + 1]) }
            if dates.count >= 2 {
                result.periodStart = min(dates[0], dates[1])
                result.periodEnd = max(dates[0], dates[1])
                break
            }
            // Split layouts: "Period beginning: 6/12" and "Period ending: 6/25" on separate lines.
            if let date = dates.first {
                if lowered.contains("begin") || lowered.contains("start") {
                    result.periodStart = result.periodStart ?? date
                } else if lowered.contains("end") {
                    result.periodEnd = result.periodEnd ?? date
                }
            }
        }

        // 2) Fallback: from every date on the stub (minus the pay date), SCORE every plausible
        //    pair instead of taking the first one — real payroll cycles are overwhelmingly
        //    7/14/15/30/31 days inclusive, and the pay date lands within ~3 weeks of the period
        //    end. The old "first pair with any 5–32-day span" kept grabbing a stray date as the
        //    end (reported twice: end date wrong, start right).
        if result.periodStart == nil || result.periodEnd == nil {
            let calendar = Calendar.current
            let allDates = detectedDates(in: lines.joined(separator: "\n"))
                .filter { date in
                    guard let payDate = result.payDate else { return true }
                    return !calendar.isDate(date, inSameDayAs: payDate)
                }
                .sorted()
            let commonCycleLengths: Set<Int> = [7, 14, 15, 30, 31]
            var best: (start: Date, end: Date, score: Int)?
            for (index, start) in allDates.enumerated() {
                for end in allDates.dropFirst(index + 1) {
                    let span = calendar.dateComponents([.day], from: start, to: end).day ?? 0
                    guard (5...32).contains(span) else { continue }
                    var score = 0
                    if !commonCycleLengths.contains(span + 1) { score += 10 }
                    if let payDate = result.payDate {
                        let delay = calendar.dateComponents([.day], from: end, to: payDate).day ?? -1
                        if !(0...21).contains(delay) { score += 5 }
                    }
                    if best == nil || score < best!.score {
                        best = (start, end, score)
                    }
                }
            }
            if let best {
                result.periodStart = best.start
                result.periodEnd = best.end
            }
        }

        // Pay date fallback now that the period is known: first date after the period end.
        if result.payDate == nil, let end = result.periodEnd {
            result.payDate = detectedDates(in: lines.joined(separator: "\n")).first { $0 > end }
        }

        return result
    }

    // MARK: - Schedule parsing

    /// Looks for rows that contain both a date and a "start – end" time range.
    /// Rows are pre-grouped by visual position (see `recognizedTextLines`), so
    /// a date and its time are expected within the same row — a row with a
    /// date but no time (e.g. a day off) is intentionally skipped rather than
    /// borrowing a neighboring row's time range.
    ///
    /// This never claims certainty it doesn't have: every shift carries a
    /// confidence level, dates get corrected (and flagged) against the
    /// weekday sequence printed on the schedule, and the result carries
    /// warnings whenever the raw text suggests more shifts exist than were
    /// actually parsed. The review screen is expected to surface all of it.
    static func parseScheduleDetailed(lines: [String], calendar: Calendar = .current) -> ScheduleParseResult {
        parseScheduleDetailed(columns: [lines], employeeNames: [], calendar: calendar)
    }

    /// Same parser as `parseScheduleDetailed(lines:)`, but column-aware and,
    /// optionally, filtered to one or more employees' rows.
    ///
    /// Two real schedule shapes are handled by walking each column
    /// top-to-bottom and tracking the most recent date seen ("current
    /// date"):
    /// - A personal, single-shift-per-row schedule, where a line carries both
    ///   its own date AND its own time. Those rows are parsed immediately,
    ///   exactly like the old single-column parser (so behavior there is
    ///   unchanged).
    /// - A posted staff roster, where a bolded date header ("Sunday - 7/12")
    ///   is followed by several rows — one per employee — that carry a time
    ///   but no date of their own. Those rows inherit the most recent date
    ///   header seen in the SAME column, and — when `employeeNames` is given
    ///   — are only kept if that row mentions ANY of them. `employeeNames`
    ///   accepts more than one entry specifically for the case a single
    ///   schedule spells the same person two different ways across the
    ///   week (a printed typo, or a nickname one day and a full name the
    ///   next) — the caller (or the user, via a comma-separated field) can
    ///   supply both spellings up front instead of relying purely on the
    ///   loose nickname matching below to bridge the gap.
    static func parseScheduleDetailed(
        columns: [[String]],
        employeeNames: [String] = [],
        calendar: Calendar = .current,
        workplaceHours: WorkplaceHours? = nil
    ) -> ScheduleParseResult {
        var shifts: [ParsedScheduleShift] = []
        var dateOnlyLineCount = 0
        var allLines: [String] = []
        var employeeLineMatchCount = 0

        let normalizedNames = employeeNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hasNameFilter = !normalizedNames.isEmpty

        // Loose/nickname matching ("Sam" ~ "Samantha") exists so ONE person spelled two ways
        // across a schedule still gets found. But a real roster can just as easily have TWO
        // DIFFERENT people — one named "Sam", another named "Samantha" — and loose matching
        // can't tell those apart, so it would wrongly pull in the other person's shifts too.
        // The fix: for EACH provided name independently, if that exact name appears anywhere on
        // the page at all, trust that completely and use ONLY exact matches for it; loose/
        // nickname matching only kicks in as a fallback for a given name when there's no exact
        // match anywhere for that specific name (e.g. the schedule only ever spells it
        // "Samantha" and the user typed "Sam").
        let exactModeByName: [String: Bool] = Dictionary(uniqueKeysWithValues: normalizedNames.map { name in
            (name, columns.contains { $0.contains { lineHasExactWordMatch($0, name: name) } })
        })

        func nameMatches(_ line: String) -> Bool {
            normalizedNames.contains { name in
                (exactModeByName[name] ?? false) ? lineHasExactWordMatch(line, name: name) : lineMentionsEmployee(line, name: name)
            }
        }

        for column in columns {
            var currentDate: Date?
            for line in column {
                allLines.append(line)

                if let ownDate = explicitCalendarDate(in: line, calendar: calendar) {
                    currentDate = ownDate
                    // A row that carries its own date is USUALLY the personal-schedule shape
                    // (no employee names printed anywhere), so it's kept regardless of any name
                    // filter whenever it has no name-like word on it at all. But if column
                    // splitting didn't cleanly separate a two-column roster (e.g. a skewed
                    // photo), a header's date can end up merged onto the SAME row as a
                    // different employee's shift — that merged row still "has its own date" but
                    // is absolutely not exempt from the name filter, or every employee's shifts
                    // leak through. So: only skip the filter when the row has no candidate name
                    // token; if it has one, it must match like any other row.
                    if hasNameFilter, lineHasNameCandidate(line) {
                        guard nameMatches(line) else { continue }
                        employeeLineMatchCount += 1
                    }
                    if let parsed = timeRangeWithConfidence(in: line, on: ownDate, calendar: calendar, matchNear: hasNameFilter ? normalizedNames : [], exactModeByName: exactModeByName, workplaceHours: workplaceHours) {
                        shifts.append(ParsedScheduleShift(
                            date: ownDate, startTime: parsed.start, endTime: parsed.end,
                            confidence: parsed.confidence, sourceNote: parsed.note, sourceLine: line
                        ))
                    } else {
                        dateOnlyLineCount += 1
                    }
                    continue
                }

                // No date on this line — it can only become a shift by inheriting the
                // most recent date header seen further up this same column.
                guard let workingDate = currentDate else { continue }

                if hasNameFilter {
                    guard nameMatches(line) else { continue }
                    employeeLineMatchCount += 1
                }

                guard let parsed = timeRangeWithConfidence(in: line, on: workingDate, calendar: calendar, matchNear: hasNameFilter ? normalizedNames : [], exactModeByName: exactModeByName, workplaceHours: workplaceHours) else { continue }
                shifts.append(ParsedScheduleShift(
                    date: workingDate, startTime: parsed.start, endTime: parsed.end,
                    confidence: parsed.confidence, sourceNote: parsed.note, sourceLine: line
                ))
            }
        }

        applyWeekdaySequenceCorrection(&shifts, calendar: calendar)

        var warnings: [String] = []

        if hasNameFilter {
            if employeeLineMatchCount == 0 && shifts.isEmpty {
                let namesList = normalizedNames.map { "\"\($0)\"" }.joined(separator: " or ")
                warnings.append("Couldn't find any rows mentioning \(namesList) on this schedule. Check the spelling matches how it's printed (nicknames/full names are matched loosely, e.g. \"Sam\" and \"Samantha\").")
            }
        } else {
            // These two heuristics only make sense when every row on the page is being
            // imported (no name filter) — with a filter active, most rows are EXPECTED
            // to be skipped because they belong to someone else.
            if dateOnlyLineCount > 0 {
                warnings.append("\(dateOnlyLineCount) line\(dateOnlyLineCount == 1 ? "" : "s") had a date but no readable time — could be a day off, or a shift the app couldn't read. Check the original schedule.")
            }
            let weekdayLabelLineCount = allLines.filter { detectedWeekday(in: $0) != nil }.count
            if weekdayLabelLineCount > shifts.count {
                warnings.append("Found \(weekdayLabelLineCount) day labels but only \(shifts.count) shift\(shifts.count == 1 ? "" : "s") could be read. Possible missing shifts — check the original schedule and add any that are missing.")
            }
        }

        let lowConfidenceCount = shifts.filter { $0.confidence == .low }.count
        if lowConfidenceCount > 0 {
            warnings.append("\(lowConfidenceCount) shift\(lowConfidenceCount == 1 ? "" : "s") had low confidence and should be double-checked before importing.")
        }

        return ScheduleParseResult(shifts: shifts, warnings: warnings, rawLines: allLines)
    }

    /// Convenience for existing call sites that only need the shifts, not the
    /// confidence/warning detail. New code (the review screen, the import
    /// pipeline) should call `parseScheduleDetailed` instead.
    static func parseSchedule(lines: [String], calendar: Calendar = .current) -> [ParsedScheduleShift] {
        parseScheduleDetailed(lines: lines, calendar: calendar).shifts
    }

    /// Every readable shift-shaped row on the page, from EVERY employee, with no name filter at
    /// all — walks the same column/date-carry-forward logic as `parseScheduleDetailed`, just
    /// without ever skipping a row for not matching a name. This is what backs the review
    /// screen's manual "check the lines that are actually yours" pass: a user can usually tell at
    /// a glance which printed row is theirs even when the automatic name filter can't.
    ///
    /// Unlike the name-filtered path, a single OCR row here can legitimately produce MULTIPLE
    /// candidates. Pairing is done across an entire date's BLOCK of lines (the header through the
    /// line right before the next header), not line-by-line — a real, repeated OCR artifact on
    /// these photos is a person's NAME landing at the tail of the row above their own line, while
    /// their time sits alone on the next line down (a row-height/column boundary glitch, not a
    /// same-row merge). Pairing only within a single line can never reunite that split; pairing
    /// across the whole block can, since the name and its time are still text-adjacent once every
    /// line under one date header is joined together, just no longer required to share one row.
    static func allCandidateLines(columns: [[String]], calendar: Calendar = .current, workplaceHours: WorkplaceHours? = nil) -> [ScheduleLineCandidate] {
        var candidates: [ScheduleLineCandidate] = []

        func flushBlock(_ blockLines: [String], date: Date?) {
            guard let date, !blockLines.isEmpty else { return }
            let blockText = blockLines.joined(separator: "  ")
            for (name, match, kind) in allTimeMatchesWithNames(in: blockText) {
                guard let parsed = resolvedTimeResult(from: match, kind: kind, in: blockText, on: date, calendar: calendar, workplaceHours: workplaceHours) else { continue }
                let matchedText = Range(match.range, in: blockText).map { String(blockText[$0]) } ?? blockText
                let display = name.map { "\($0)– \(matchedText)" } ?? matchedText
                candidates.append(ScheduleLineCandidate(sourceLine: display, shift: ParsedScheduleShift(
                    date: date, startTime: parsed.start, endTime: parsed.end,
                    confidence: parsed.confidence, sourceNote: parsed.note, sourceLine: display
                )))
            }
        }

        for column in columns {
            var currentDate: Date?
            var blockLines: [String] = []

            for line in column {
                if let ownDate = explicitCalendarDate(in: line, calendar: calendar) {
                    flushBlock(blockLines, date: currentDate)
                    currentDate = ownDate
                    // The header line itself sometimes carries a trailing employee fragment too
                    // (a column-merge artifact), so it starts the new block rather than being
                    // discarded.
                    blockLines = [line]
                    continue
                }

                guard currentDate != nil else { continue }
                blockLines.append(line)
            }

            flushBlock(blockLines, date: currentDate)
        }

        return candidates
    }

    /// Extracts a calendar date directly from a slash-separated "M/D" or "M/D/YY[YY]" pattern in
    /// `line`, via a dedicated regex rather than `detectedDates`/`NSDataDetector`.
    ///
    /// This exists because `NSDataDetector`'s `.date` type ALSO matches a bare clock time like
    /// "7:00" or "11:45" (interpreting it as "today at 7:00"). A merged row that carries both a
    /// real date AND a time range — "Thursday 7/23  Ben- 11:45 to Close" — hands `detectedDates`
    /// TWO candidate dates: the real 7/23, and a bogus "today at 11:45" from the time. Since
    /// `detectedDates` sorts and returns the earliest, and "today" during testing/import is
    /// almost always earlier than a near-future schedule date, `.first` silently picked the
    /// bogus "today" date instead of the real one — a real on-device failure where three
    /// completely different shifts all came back dated at or near the day the photo was taken,
    /// regardless of what the schedule actually printed. Parsing the slash-pattern directly
    /// sidesteps the ambiguity entirely: there's only ever one candidate, and it's unambiguously
    /// the printed date.
    private static func explicitCalendarDate(in line: String, calendar: Calendar, referenceDate: Date = Date()) -> Date? {
        let pattern = #"(\d{1,2})\s*/\s*(\d{1,2})(?:\s*/\s*(\d{2,4}))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let monthRange = Range(match.range(at: 1), in: line),
              let dayRange = Range(match.range(at: 2), in: line),
              let month = Int(line[monthRange]), let day = Int(line[dayRange]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }

        var year = calendar.component(.year, from: referenceDate)
        let yearRange = Range(match.range(at: 3), in: line)
        if let yearRange, let parsedYear = Int(line[yearRange]) {
            year = parsedYear < 100 ? 2000 + parsedYear : parsedYear
        }

        var components = DateComponents(year: year, month: month, day: day)
        guard var date = calendar.date(from: components) else { return nil }

        // No year was printed — infer it the way a person reading the schedule would: it's for a
        // date near today, not months away. If the current-year guess puts it far in the past or
        // future, it's actually the adjacent year (e.g. a late-December schedule read in January).
        if yearRange == nil {
            let daysDiff = calendar.dateComponents([.day], from: referenceDate, to: date).day ?? 0
            if daysDiff < -200 {
                components.year = year + 1
                date = calendar.date(from: components) ?? date
            } else if daysDiff > 200 {
                components.year = year - 1
                date = calendar.date(from: components) ?? date
            }
        }

        return date
    }

    /// True if `line` contains a word that could plausibly be an employee's name — i.e. a
    /// capitalized word that isn't a weekday, AM/PM, "to", or "Close"/"Closing". Used to tell a
    /// genuine nameless personal-schedule row ("Monday 7/13 9:00 AM - 5:00 PM") apart from a
    /// roster row that happens to also carry a date (most often because column-splitting
    /// couldn't cleanly separate a skewed/warped photo, merging a date header onto the same row
    /// as some OTHER employee's shift). Only the former should ever bypass the name filter.
    private static func lineHasNameCandidate(_ line: String) -> Bool {
        let skipWords: Set<String> = ["am", "pm", "to", "close", "closing", "deliveries", "delivery"]
        let words = line.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        for word in words {
            guard word.count >= 2, let first = word.first, first.isUppercase else { continue }
            if skipWords.contains(word.lowercased()) { continue }
            if detectedWeekday(in: word) != nil { continue }
            return true
        }
        return false
    }

    /// Exact (case-insensitive) whole-word match — no nickname/prefix leniency at all. Used to
    /// tell whether the literal typed name appears anywhere on the page; when it does, matching
    /// switches to exact-only everywhere, so two different people who happen to share a nickname
    /// relationship ("Sam" and "Samantha" as two DIFFERENT employees) don't get merged together.
    static func lineHasExactWordMatch(_ line: String, name: String) -> Bool {
        let target = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        let words = line.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        return words.contains { $0.lowercased() == target }
    }

    /// Loose name match: true if any word in `line` shares at least a
    /// 3-letter (or full-length, for short names) prefix with `name`, in
    /// either direction. This is intentionally forgiving — real rosters
    /// spell the same person differently across rows/weeks (a nickname one
    /// day, a full first name the next), and the app has no way to know in
    /// advance which spelling a given schedule will use.
    static func lineMentionsEmployee(_ line: String, name: String) -> Bool {
        let target = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard target.count >= 2 else { return false }

        let words = line.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        for word in words {
            let lowerWord = word.lowercased()
            guard lowerWord.count >= 2 else { continue }
            let shorter = lowerWord.count <= target.count ? lowerWord : target
            let longer = lowerWord.count <= target.count ? target : lowerWord
            guard shorter.count >= 3 || shorter == longer else { continue }
            if longer.hasPrefix(shorter) { return true }
        }
        return false
    }

    /// All NSRanges in `line` where a word matches `name` — exactly when `exactOnly` is set
    /// (same rule as `lineHasExactWordMatch`), otherwise loosely (same rule as
    /// `lineMentionsEmployee`). Returns positions instead of a yes/no.
    private static func nameOccurrenceRanges(in line: String, name: String, exactOnly: Bool = false) -> [NSRange] {
        let target = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard target.count >= 2, let wordRegex = try? NSRegularExpression(pattern: "[A-Za-z]+") else { return [] }
        let nsrange = NSRange(line.startIndex..., in: line)
        var ranges: [NSRange] = []
        for match in wordRegex.matches(in: line, range: nsrange) {
            guard let r = Range(match.range, in: line) else { continue }
            let lowerWord = String(line[r]).lowercased()
            guard lowerWord.count >= 2 else { continue }
            if exactOnly {
                if lowerWord == target { ranges.append(match.range) }
                continue
            }
            let shorter = lowerWord.count <= target.count ? lowerWord : target
            let longer = lowerWord.count <= target.count ? target : lowerWord
            guard shorter.count >= 3 || shorter == longer else { continue }
            if longer.hasPrefix(shorter) { ranges.append(match.range) }
        }
        return ranges
    }

    /// Aggregates `nameOccurrenceRanges` across every name in `names`, using each name's own
    /// exact/loose mode from `exactModeByName` — used when disambiguating a merged row that could
    /// carry any of several employees' shifts.
    private static func nameOccurrenceRanges(in line: String, names: [String], exactModeByName: [String: Bool]) -> [NSRange] {
        names.flatMap { name in
            nameOccurrenceRanges(in: line, name: name, exactOnly: exactModeByName[name] ?? false)
        }
    }

    /// Distance from a regex match's range to the nearest occurrence of a name — 0 if they
    /// overlap, otherwise the character gap, with matches that appear BEFORE the name penalized
    /// (still considered, since real schedules occasionally print it that way, but "Name – time"
    /// is by far the more common order).
    private static func distance(fromMatchRange matchRange: NSRange, toNameRanges nameRanges: [NSRange]) -> Int {
        nameRanges.map { nameRange -> Int in
            if matchRange.location >= nameRange.location + nameRange.length {
                return matchRange.location - (nameRange.location + nameRange.length)
            } else if matchRange.location + matchRange.length <= nameRange.location {
                return (nameRange.location - (matchRange.location + matchRange.length)) + 1000
            } else {
                return 0
            }
        }.min() ?? Int.max
    }

    private static let primaryTimeRangePattern = #"(\d{1,2}(?::\d{2})?\s*(?:[AaPp]\.?[Mm]\.?)?)\s*(?:-|–|—|to)\s*(\d{1,2}(?::\d{2})?\s*(?:[AaPp]\.?[Mm]\.?)?)"#
    private static let closeTimeRangePattern = #"(\d{1,2}(?::\d{2})?\s*(?:[AaPp]\.?[Mm]\.?)?)\s*(?:-|–|—|to)\s*(?:close|closing)\b"#
    /// A shift printed as just a period-of-day label with no clock time at all — e.g. "Anthony –
    /// AM Deliveries" for someone whose entire job that day is a fixed task, not a clocked-in/out
    /// range. Recognizing this explicitly matters for two reasons: without it, a row like this
    /// contributes no time match whatsoever, so the name on it has nothing to pair with and
    /// silently disappears from the import; and "Deliveries" alone is a capitalized, name-shaped
    /// word, so — left unrecognized — it reads as a competing employee name that can WIN the
    /// pairing step below and steal a neighboring employee's real shift (a real reported bug:
    /// Catherine's Sunday shift came back labeled "Deliveries").
    private static let dutyOnlyTimePattern = #"\b(AM|PM)\s+(?:Deliveries|Delivery)\b"#

    private enum ScheduleTimeMatchKind {
        case primaryRange
        case closeEnded
        case dutyOnly
    }

    private static func timeRangeWithConfidence(
        in line: String,
        on date: Date,
        calendar: Calendar,
        matchNear names: [String] = [],
        exactModeByName: [String: Bool] = [:],
        workplaceHours: WorkplaceHours? = nil
    ) -> (start: Date, end: Date, confidence: ShiftParseConfidence, note: String?)? {
        guard let primaryRegex = try? NSRegularExpression(pattern: primaryTimeRangePattern),
              let closeRegex = try? NSRegularExpression(pattern: closeTimeRangePattern, options: [.caseInsensitive]),
              let dutyRegex = try? NSRegularExpression(pattern: dutyOnlyTimePattern, options: [.caseInsensitive]) else { return nil }

        let range = NSRange(line.startIndex..., in: line)
        let primaryMatches = primaryRegex.matches(in: line, range: range)
        let closeMatches = closeRegex.matches(in: line, range: range)
        let dutyMatches = dutyRegex.matches(in: line, range: range)

        // A single OCR row can end up carrying MORE THAN ONE person's shift (e.g. a photo where
        // row-grouping merged two tightly-spaced employee lines together, one ending in a
        // numeric time and the other ending in "Close"). Blindly preferring the first numeric
        // match — regardless of which pattern it came from — would silently attach a DIFFERENT
        // employee's hours to the one actually being searched for. So when filtering by name,
        // every candidate from all three patterns is considered together and the one closest to
        // the name wins; only when there's no name (or no name occurrence on this row) does the
        // numeric pattern get first refusal, matching the old behavior.
        let chosenKind: ScheduleTimeMatchKind
        let chosenMatch: NSTextCheckingResult
        if !names.isEmpty, (primaryMatches.count + closeMatches.count + dutyMatches.count) > 1 {
            let nameRanges = nameOccurrenceRanges(in: line, names: names, exactModeByName: exactModeByName)
            if !nameRanges.isEmpty {
                let candidates: [(match: NSTextCheckingResult, kind: ScheduleTimeMatchKind)] =
                    primaryMatches.map { ($0, .primaryRange) } +
                    closeMatches.map { ($0, .closeEnded) } +
                    dutyMatches.map { ($0, .dutyOnly) }
                guard let best = candidates.min(by: {
                    distance(fromMatchRange: $0.match.range, toNameRanges: nameRanges) < distance(fromMatchRange: $1.match.range, toNameRanges: nameRanges)
                }) else { return nil }
                chosenMatch = best.match; chosenKind = best.kind
            } else if let firstPrimary = primaryMatches.first {
                chosenMatch = firstPrimary; chosenKind = .primaryRange
            } else if let firstClose = closeMatches.first {
                chosenMatch = firstClose; chosenKind = .closeEnded
            } else if let firstDuty = dutyMatches.first {
                chosenMatch = firstDuty; chosenKind = .dutyOnly
            } else {
                return nil
            }
        } else if let firstPrimary = primaryMatches.first {
            chosenMatch = firstPrimary; chosenKind = .primaryRange
        } else if let firstClose = closeMatches.first {
            chosenMatch = firstClose; chosenKind = .closeEnded
        } else if let firstDuty = dutyMatches.first {
            chosenMatch = firstDuty; chosenKind = .dutyOnly
        } else {
            return nil
        }

        return resolvedTimeResult(from: chosenMatch, kind: chosenKind, in: line, on: date, calendar: calendar, workplaceHours: workplaceHours)
    }

    /// Given ONE already-chosen regex match (either the numeric "start – end" pattern or the
    /// "start to Close" pattern), resolves it into an actual start/end `Date` pair. Split out of
    /// `timeRangeWithConfidence` so `allCandidateLines` can reuse the exact same resolution logic
    /// once it's already paired a specific match to a specific name, instead of re-deriving it.
    private static func resolvedTimeResult(
        from match: NSTextCheckingResult,
        kind: ScheduleTimeMatchKind,
        in line: String,
        on date: Date,
        calendar: Calendar,
        workplaceHours: WorkplaceHours?
    ) -> (start: Date, end: Date, confidence: ShiftParseConfidence, note: String?)? {
        if kind == .closeEnded {
            let weekday = calendar.component(.weekday, from: date)
            return openEndedClosingShift(
                match: match, in: line, on: date, calendar: calendar,
                closingTime: workplaceHours?.closeComponents(forWeekday: weekday)
            )
        }

        if kind == .dutyOnly {
            guard let periodRange = Range(match.range(at: 1), in: line) else { return nil }
            return resolvedDutyOnlyTimeResult(period: String(line[periodRange]), on: date, calendar: calendar)
        }

        guard let startRange = Range(match.range(at: 1), in: line),
              let endRange = Range(match.range(at: 2), in: line) else { return nil }

        var startText = String(line[startRange]).trimmingCharacters(in: .whitespaces)
        var endText = String(line[endRange]).trimmingCharacters(in: .whitespaces)

        let startHasMeridiem = containsMeridiem(startText)
        let endHasMeridiem = containsMeridiem(endText)
        var confidence: ShiftParseConfidence = .high
        var note: String?

        if startHasMeridiem && !endHasMeridiem, let inferred = meridiem(from: startText) {
            endText += inferred
            confidence = .medium
            note = "End time AM/PM inferred from start time."
        } else if endHasMeridiem && !startHasMeridiem, let inferred = meridiem(from: endText) {
            startText += inferred
            confidence = .medium
            note = "Start time AM/PM inferred from end time."
        } else if !startHasMeridiem && !endHasMeridiem {
            startText += " AM"
            endText += " PM"
            confidence = .low
            note = "AM/PM wasn't printed on either time — guessed a typical day shift. Please verify."
        }

        guard let startTime = parseClockTime(startText, on: date, calendar: calendar),
              let rawEndTime = parseClockTime(endText, on: date, calendar: calendar) else { return nil }

        let endTime = rawEndTime > startTime ? rawEndTime : rawEndTime.addingTimeInterval(86400)
        return (startTime, endTime, confidence, note)
    }

    /// Every (name, time-match) pairing found in `line`, used when there's no single target name
    /// to filter by (`allCandidateLines`, which must surface EVERY employee's shift, not just
    /// one). A merged OCR row that squeezed two+ people's lines together — a real, repeated
    /// failure mode — otherwise collapses to a single shift for whichever match came first,
    /// silently dropping every other person on that line. Every name candidate is paired to its
    /// nearest time-range match (greedy, cheapest distance first, each used at most once); any
    /// leftover time match with no name left to pair still surfaces, just unnamed, and a line
    /// with no name at all treats every time match as its own nameless (personal-schedule) shift.
    private static func allTimeMatchesWithNames(in line: String) -> [(name: String?, match: NSTextCheckingResult, kind: ScheduleTimeMatchKind)] {
        guard let primaryRegex = try? NSRegularExpression(pattern: primaryTimeRangePattern),
              let closeRegex = try? NSRegularExpression(pattern: closeTimeRangePattern, options: [.caseInsensitive]),
              let dutyRegex = try? NSRegularExpression(pattern: dutyOnlyTimePattern, options: [.caseInsensitive]) else { return [] }

        let range = NSRange(line.startIndex..., in: line)
        let timeMatches: [(match: NSTextCheckingResult, kind: ScheduleTimeMatchKind)] =
            primaryRegex.matches(in: line, range: range).map { ($0, .primaryRange) } +
            closeRegex.matches(in: line, range: range).map { ($0, .closeEnded) } +
            dutyRegex.matches(in: line, range: range).map { ($0, .dutyOnly) }
        guard !timeMatches.isEmpty else { return [] }

        let names = allNameCandidateRanges(in: line)
        guard !names.isEmpty else {
            return timeMatches.map { (nil, $0.match, $0.kind) }
        }

        var distances: [(nameIndex: Int, timeIndex: Int, distance: Int)] = []
        for (ni, name) in names.enumerated() {
            for (ti, time) in timeMatches.enumerated() {
                distances.append((ni, ti, distance(fromMatchRange: time.match.range, toNameRanges: [name.range])))
            }
        }
        distances.sort { $0.distance < $1.distance }

        var usedNames = Set<Int>()
        var usedTimes = Set<Int>()
        var result: [(String?, NSTextCheckingResult, ScheduleTimeMatchKind)] = []
        for candidate in distances {
            guard !usedNames.contains(candidate.nameIndex), !usedTimes.contains(candidate.timeIndex) else { continue }
            usedNames.insert(candidate.nameIndex)
            usedTimes.insert(candidate.timeIndex)
            let time = timeMatches[candidate.timeIndex]
            result.append((names[candidate.nameIndex].word, time.match, time.kind))
        }
        for (ti, time) in timeMatches.enumerated() where !usedTimes.contains(ti) {
            result.append((nil, time.match, time.kind))
        }
        return result
    }

    /// All NSRanges (with the matched word) in `line` that look like an employee name — same
    /// heuristic as `lineHasNameCandidate`, but every occurrence with its position, not just
    /// whether the line has one at all.
    private static func allNameCandidateRanges(in line: String) -> [(word: String, range: NSRange)] {
        let skipWords: Set<String> = ["am", "pm", "to", "close", "closing", "deliveries", "delivery"]
        guard let wordRegex = try? NSRegularExpression(pattern: "[A-Za-z]+") else { return [] }
        let nsrange = NSRange(line.startIndex..., in: line)
        var results: [(String, NSRange)] = []
        for match in wordRegex.matches(in: line, range: nsrange) {
            guard let r = Range(match.range, in: line) else { continue }
            let word = String(line[r])
            guard word.count >= 2, let first = word.first, first.isUppercase else { continue }
            if skipWords.contains(word.lowercased()) { continue }
            if detectedWeekday(in: word) != nil { continue }
            results.append((word, match.range))
        }
        return results
    }

    /// Handles a shift row that gives a start time but no numeric end time, only the word
    /// "Close"/"Closing" (e.g. "Janet – 9:00 to Close"). The exact closing time isn't printed
    /// anywhere on the schedule, so — unless the user has saved their workplace's actual closing
    /// time for this weekday (Work Overview → pay period pill → "Set workplace hours…") — a
    /// placeholder end time (start + 6h) is used, always at `.low` confidence with a note
    /// explaining it needs correcting, never silently accepted.
    private static func openEndedClosingShift(
        match: NSTextCheckingResult,
        in line: String,
        on date: Date,
        calendar: Calendar,
        closingTime: (hour: Int, minute: Int)? = nil
    ) -> (start: Date, end: Date, confidence: ShiftParseConfidence, note: String?)? {
        guard let startRange = Range(match.range(at: 1), in: line) else { return nil }

        var startText = String(line[startRange]).trimmingCharacters(in: .whitespaces)
        var note = "This shift ends at \"Close\" — the exact closing time isn't printed on the schedule, so the end time shown is a rough placeholder. Please correct it."
        if !containsMeridiem(startText) {
            let guess = guessedMeridiem(forHourText: startText)
            startText += guess
            note = "AM/PM wasn't printed on the start time — guessed \(guess.trimmingCharacters(in: .whitespaces)). " + note
        }

        guard let startTime = parseClockTime(startText, on: date, calendar: calendar) else { return nil }

        if let closingTime,
           let rawEndTime = calendar.date(bySettingHour: closingTime.hour, minute: closingTime.minute, second: 0, of: startTime) {
            let endTime = rawEndTime > startTime ? rawEndTime : rawEndTime.addingTimeInterval(86400)
            let confirmedNote = "This shift ends at \"Close\" — filled in using your saved closing time for this day. Please double-check it's still correct."
            return (startTime, endTime, .medium, confirmedNote)
        }

        let endTime = startTime.addingTimeInterval(6 * 3600)
        return (startTime, endTime, .low, note)
    }

    /// Handles a shift row that prints only a period-of-day label — "AM Deliveries"/"PM
    /// Deliveries" — with no clock time anywhere on the page for it. Same philosophy as the
    /// open-ended "to Close" case: rather than silently dropping the row (and its employee's
    /// name) entirely, a rough placeholder window is filled in, always at `.low` confidence with
    /// a note explaining it needs correcting.
    private static func resolvedDutyOnlyTimeResult(
        period: String,
        on date: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date, confidence: ShiftParseConfidence, note: String?) {
        let isMorning = period.uppercased() == "AM"
        let startHour = isMorning ? 6 : 12
        let endHour = isMorning ? 12 : 18
        let start = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: date) ?? date
        let end = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: date) ?? date
        let note = "This row only prints \"\(period.uppercased()) Deliveries\" with no clock time — a rough \(isMorning ? "morning" : "afternoon") placeholder is shown. Please correct it."
        return (start, end, .low, note)
    }

    /// Best-guess AM/PM for a bare hour with no printed meridiem, used for the single-sided
    /// "start to Close" pattern (there's no paired time to infer from the way the two-sided
    /// pattern has). Unconditionally guessing AM was a real reported bug: "12:00 to Close" came
    /// back as 12:00 AM (midnight) instead of noon — nobody's shift starts at midnight. Defaults
    /// toward whichever half of the day a bare hour overwhelmingly means on a real posted
    /// schedule instead: 7–11 as a morning start, 12 as noon, and 1–6 as an afternoon/evening
    /// start (which is what "to Close" almost always implies for those hours).
    private static func guessedMeridiem(forHourText text: String) -> String {
        let digits = text.prefix { $0.isNumber }
        guard let hour = Int(digits), (1...12).contains(hour) else { return " AM" }
        if hour == 12 || hour <= 6 { return " PM" }
        return " AM"
    }

    private static func containsMeridiem(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.contains("am") || lowered.contains("pm") || lowered.contains("a.m") || lowered.contains("p.m")
    }

    private static func meridiem(from text: String) -> String? {
        let lowered = text.lowercased()
        if lowered.contains("pm") || lowered.contains("p.m") { return " PM" }
        if lowered.contains("am") || lowered.contains("a.m") { return " AM" }
        return nil
    }

    /// Returns a 1 (Sunday) ... 7 (Saturday) weekday value if a weekday name
    /// (full or abbreviated) appears in the line as a whole word.
    private static func detectedWeekday(in line: String) -> Int? {
        let lowered = line.lowercased()
        let names: [(String, Int)] = [
            ("sunday", 1), ("sun", 1),
            ("monday", 2), ("mon", 2),
            ("tuesday", 3), ("tues", 3), ("tue", 3),
            ("wednesday", 4), ("wed", 4),
            ("thursday", 5), ("thurs", 5), ("thur", 5), ("thu", 5),
            ("friday", 6), ("fri", 6),
            ("saturday", 7), ("sat", 7)
        ]
        for (name, value) in names.sorted(by: { $0.0.count > $1.0.count }) {
            guard let nameRange = lowered.range(of: name) else { continue }
            let beforeOK = nameRange.lowerBound == lowered.startIndex || !lowered[lowered.index(before: nameRange.lowerBound)].isLetter
            let afterOK = nameRange.upperBound == lowered.endIndex || !lowered[nameRange.upperBound].isLetter
            if beforeOK && afterOK { return value }
        }
        return nil
    }

    /// Corrects shift dates against the weekday labels printed on the
    /// schedule itself. Real schedules occasionally have a wrong or repeated
    /// printed date (e.g. two rows both dated 7/7 when the second should be
    /// 7/8) — if the row's own weekday label disagrees with its parsed date,
    /// the date is shifted to match the weekday, the confidence is downgraded,
    /// and a note is attached so the review screen can explain the change.
    private static func applyWeekdaySequenceCorrection(_ shifts: inout [ParsedScheduleShift], calendar: Calendar) {
        struct Hint { let shiftIndex: Int; let weekday: Int }
        var hints: [Hint] = []
        for (index, shift) in shifts.enumerated() {
            if let weekday = detectedWeekday(in: shift.sourceLine) {
                hints.append(Hint(shiftIndex: index, weekday: weekday))
            }
        }
        guard !hints.isEmpty else { return }

        // PASS 1 — self-correction: snap every hinted shift's OWN date to match its OWN printed
        // weekday (nearest matching day, within half a week), independently of every other hint.
        // The old code below (PASS 2) instead trusted the FIRST hint as an unvalidated "anchor"
        // and reshaped every other date relative to it — so if THAT one date had a misread digit,
        // the error cascaded onto every other shift's date too (a real report: three separate
        // shifts all collapsed onto the same wrong date because the first one was misread).
        // Correcting each hint against its own weekday first means one bad digit can only ever
        // affect that one row.
        for hint in hints {
            let dayStart = calendar.startOfDay(for: shifts[hint.shiftIndex].date)
            let actualWeekday = calendar.component(.weekday, from: dayStart)
            guard actualWeekday != hint.weekday else { continue }

            let forwardDelta = (hint.weekday - actualWeekday + 7) % 7
            let backwardDelta = forwardDelta - 7
            let dayDelta = abs(forwardDelta) <= abs(backwardDelta) ? forwardDelta : backwardDelta
            guard dayDelta != 0 else { continue }

            shifts[hint.shiftIndex].date = calendar.date(byAdding: .day, value: dayDelta, to: shifts[hint.shiftIndex].date) ?? shifts[hint.shiftIndex].date
            shifts[hint.shiftIndex].startTime = calendar.date(byAdding: .day, value: dayDelta, to: shifts[hint.shiftIndex].startTime) ?? shifts[hint.shiftIndex].startTime
            shifts[hint.shiftIndex].endTime = calendar.date(byAdding: .day, value: dayDelta, to: shifts[hint.shiftIndex].endTime) ?? shifts[hint.shiftIndex].endTime

            let correctionNote = "This row's own printed weekday didn't match its printed date — date adjusted to the weekday instead (likely a misread digit)."
            shifts[hint.shiftIndex].sourceNote = [shifts[hint.shiftIndex].sourceNote, correctionNote].compactMap { $0 }.joined(separator: " ")
            if shifts[hint.shiftIndex].confidence == .high {
                shifts[hint.shiftIndex].confidence = .medium
            }
        }

        // PASS 2 — cross-row sequence continuity: only meaningful with 2+ hints. Now that every
        // hint's own date-vs-weekday is already self-consistent, this just keeps a schedule that
        // spans multiple weeks from having a row's date silently collapse onto a DIFFERENT week
        // than the rest of the page (e.g. every hint agrees with its own weekday in isolation,
        // but two of them are a week apart from where the printed sequence implies they should be).
        guard hints.count >= 2, let anchor = hints.first else { return }

        let anchorDayStart = calendar.startOfDay(for: shifts[anchor.shiftIndex].date)
        let anchorWeekday = anchor.weekday

        for hint in hints.dropFirst() {
            let actualDate = shifts[hint.shiftIndex].date
            let actualDayStart = calendar.startOfDay(for: actualDate)

            let weekdayDelta = (hint.weekday - anchorWeekday + 7) % 7
            guard var candidateDayStart = calendar.date(byAdding: .day, value: weekdayDelta, to: anchorDayStart) else { continue }

            // Walk forward in whole weeks until the candidate lands within
            // half a week of the row's own parsed date, so a schedule that
            // spans multiple weeks doesn't get collapsed into one.
            while candidateDayStart < actualDayStart.addingTimeInterval(-3.5 * 86400) {
                guard let next = calendar.date(byAdding: .day, value: 7, to: candidateDayStart) else { break }
                candidateDayStart = next
            }

            guard !calendar.isDate(candidateDayStart, inSameDayAs: actualDayStart) else { continue }
            guard let dayDelta = calendar.dateComponents([.day], from: actualDayStart, to: candidateDayStart).day, dayDelta != 0 else { continue }

            shifts[hint.shiftIndex].date = calendar.date(byAdding: .day, value: dayDelta, to: shifts[hint.shiftIndex].date) ?? shifts[hint.shiftIndex].date
            shifts[hint.shiftIndex].startTime = calendar.date(byAdding: .day, value: dayDelta, to: shifts[hint.shiftIndex].startTime) ?? shifts[hint.shiftIndex].startTime
            shifts[hint.shiftIndex].endTime = calendar.date(byAdding: .day, value: dayDelta, to: shifts[hint.shiftIndex].endTime) ?? shifts[hint.shiftIndex].endTime

            let correctionNote = "Possible date typo detected. Date adjusted based on weekday order."
            shifts[hint.shiftIndex].sourceNote = [shifts[hint.shiftIndex].sourceNote, correctionNote].compactMap { $0 }.joined(separator: " ")
            if shifts[hint.shiftIndex].confidence == .high {
                shifts[hint.shiftIndex].confidence = .medium
            }
        }
    }

    private static func parseClockTime(_ text: String, on date: Date, calendar: Calendar) -> Date? {
        let cleaned = text.replacingOccurrences(of: ".", with: "").trimmingCharacters(in: .whitespaces).uppercased()
        for format in ["h:mm a", "h a", "ha"] {
            let formatter = DateFormatter()
            formatter.dateFormat = format
            formatter.locale = Locale(identifier: "en_US_POSIX")
            guard let parsedTime = formatter.date(from: cleaned) else { continue }
            let timeParts = calendar.dateComponents([.hour, .minute], from: parsedTime)
            return calendar.date(
                bySettingHour: timeParts.hour ?? 0,
                minute: timeParts.minute ?? 0,
                second: 0,
                of: date
            )
        }
        return nil
    }

    // MARK: - Shared helpers

    private static func firstAmount(in lines: [String], matchingAny keywords: [String], allowNoDollarSign: Bool = false) -> String? {
        for (index, line) in lines.enumerated() {
            let lowered = line.lowercased()
            guard keywords.contains(where: { lowered.contains($0) }) else { continue }
            let candidates = index + 1 < lines.count ? [line, lines[index + 1]] : [line]
            // Prefer an explicit $-amount (unambiguous) on the label's own row or the row
            // below it (column layouts print the label above its value).
            for candidate in candidates {
                if let amount = extractAmount(from: candidate, allowNoDollarSign: allowNoDollarSign) {
                    return amount
                }
            }
            // Then accept a bare "512.34"-style decimal: most real stubs print money with NO
            // dollar sign at all. This was the reported failure — a stub where ONLY hours
            // (the one field already allowed to skip the $) came through, and every money
            // field silently failed the $-required pattern.
            for candidate in candidates {
                if let amount = extractBareDecimalAmount(from: candidate) {
                    return amount
                }
            }
        }
        return nil
    }

    /// "512.34" / "1,062.50" — money without a $ sign. Cents are REQUIRED (exactly two decimal
    /// digits) so bare integers on the same row (dates, check numbers, hour columns) never get
    /// mistaken for an amount.
    static func extractBareDecimalAmount(from line: String) -> String? {
        let pattern = #"([0-9]{1,4}(?:,[0-9]{3})*\.[0-9]{2})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let group = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[group]).replacingOccurrences(of: ",", with: "")
    }

    static func extractAmount(from line: String, allowNoDollarSign: Bool) -> String? {
        let pattern = allowNoDollarSign
            ? #"\$?\s*([0-9]{1,4}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)"#
            : #"\$\s*([0-9]{1,4}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              let group = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[group]).replacingOccurrences(of: ",", with: "")
    }

    static func detectedDates(in text: String) -> [Date] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var dates: [Date] = []
        for match in detector.matches(in: text, range: range) {
            guard let date = match.date else { continue }
            dates.append(date)
            // NSDataDetector collapses "6/12/2026 - 6/25/2026" into ONE match: the start date
            // plus a `duration` spanning to the end. Dropping that duration is exactly why
            // stub imports kept finding the period START but never the END.
            if match.duration > 0 {
                dates.append(date.addingTimeInterval(match.duration))
            }
        }
        return dates.sorted()
    }
}

private extension CGImagePropertyOrientation {
    init(_ uiOrientation: UIImage.Orientation) {
        switch uiOrientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
