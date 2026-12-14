import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import PDFKit

/// The single shared "save original → extract text → parse shifts → score confidence" path for every
/// way a schedule can enter Wolf (PDF file, a photo picked from the library, or a photo taken with the
/// camera). Per the standing requirement for this feature, there must be exactly one pipeline — not
/// three inconsistent flows that happen to produce similar-looking results — so a fix or improvement
/// made here benefits every import method at once, and every import method always produces a durable
/// `ScheduleImportRecord` with the original file preserved, even when parsing finds nothing at all.
enum ScheduleImportPipeline {

    struct Outcome {
        var record: ScheduleImportRecord
        var parseResult: ScheduleParseResult
        /// Every readable shift-shaped row on the page, from every employee — not just the ones
        /// the name filter kept — so the review screen can offer a manual "check the lines that
        /// are actually yours" pass directly against everything OCR found.
        var allCandidates: [ScheduleLineCandidate] = []
    }

    /// Runs entirely off the main actor except for `onStage` calls (for UI status text) and the two
    /// `ScheduleImportStore` writes, which are main-actor-isolated by that store's own design.
    static func importPDF(
        url: URL,
        workplaceName: String?,
        employeeName: String? = nil,
        onStage: @escaping (String) -> Void
    ) async -> Outcome {
        await MainActor.run { onStage("Saving original schedule…") }

        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        var storedFileName = ""
        if let data = try? Data(contentsOf: url) {
            storedFileName = ScheduleImportStore.shared.saveOriginal(data: data, fileExtension: "pdf")
        }

        let thumbnailFileName = await renderPDFThumbnail(url: url)

        await MainActor.run { onStage("Reading schedule PDF…") }
        // A PDF's embedded text layer has no per-word box geometry to cluster into columns,
        // so it's parsed as a single column (unchanged from before).
        let lines = PayrollOCR.recognizedTextLines(fromPDF: url)

        await MainActor.run { onStage("Looking for shifts…") }
        let parseResult = PayrollOCR.parseScheduleDetailed(columns: [lines], employeeNames: Self.splitNames(employeeName), workplaceHours: WorkplaceHoursStore.load())

        let record = buildRecord(
            sourceType: .pdf,
            originalFileName: url.lastPathComponent,
            storedFileName: storedFileName,
            thumbnailFileName: thumbnailFileName,
            lines: lines,
            parseResult: parseResult,
            workplaceName: workplaceName,
            employeeName: employeeName
        )
        await MainActor.run { _ = ScheduleImportStore.shared.addRecord(record) }

        let allCandidates = PayrollOCR.allCandidateLines(columns: [lines], workplaceHours: WorkplaceHoursStore.load())
        return Outcome(record: record, parseResult: parseResult, allCandidates: allCandidates)
    }

    static func importImage(
        data: Data,
        sourceType: ScheduleImportSourceType,
        workplaceName: String?,
        employeeName: String? = nil,
        onStage: @escaping (String) -> Void
    ) async -> Outcome {
        await MainActor.run { onStage("Saving original schedule photo…") }
        let storedFileName = ScheduleImportStore.shared.saveOriginal(data: data, fileExtension: "jpg")

        var thumbnailFileName: String?
        if let image = UIImage(data: data) {
            thumbnailFileName = await MainActor.run { ScheduleImportStore.shared.saveThumbnail(image) }
        }

        await MainActor.run { onStage("Reading image…") }
        // Column-aware: a posted staff roster often lays multiple days out side by side
        // (e.g. Sun/Mon/Tue on the left, Wed/Thu/Fri on the right of the same photo), and
        // grouping by Y-position alone would blend unrelated rows from both columns together.
        let columns = PayrollOCR.recognizedTextColumns(from: data)
        let lines = columns.flatMap { $0 }

        await MainActor.run { onStage("Looking for shifts…") }
        let parseResult = PayrollOCR.parseScheduleDetailed(columns: columns, employeeNames: Self.splitNames(employeeName), workplaceHours: WorkplaceHoursStore.load())

        let record = buildRecord(
            sourceType: sourceType,
            originalFileName: nil,
            storedFileName: storedFileName,
            thumbnailFileName: thumbnailFileName,
            lines: lines,
            parseResult: parseResult,
            workplaceName: workplaceName,
            employeeName: employeeName
        )
        await MainActor.run { _ = ScheduleImportStore.shared.addRecord(record) }

        let allCandidates = PayrollOCR.allCandidateLines(columns: columns, workplaceHours: WorkplaceHoursStore.load())
        return Outcome(record: record, parseResult: parseResult, allCandidates: allCandidates)
    }

    /// Splits a user-entered "Sam, Samantha" field into individual names — lets one saved field
    /// cover a schedule that spells the same person two different ways (a printed typo, or a
    /// nickname one day and the full name the next) without relying purely on loose nickname
    /// matching to bridge the gap.
    static func splitNames(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        return raw
            .split(whereSeparator: { $0 == "," || $0 == "/" || $0 == "&" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func renderPDFThumbnail(url: URL) async -> String? {
        guard let document = PDFDocument(url: url), let page = document.page(at: 0) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        #if os(macOS)
        let thumbnail = page.thumbnail(of: bounds.size, for: .mediaBox)
        guard let data = thumbnail.tiffRepresentation, let image = UIImage(data: data) else { return nil }
        #else
        let renderer = UIGraphicsImageRenderer(size: bounds.size)
        let image = renderer.image { context in
            UIColor.white.set()
            context.fill(bounds)
            context.cgContext.translateBy(x: 0, y: bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            page.draw(with: .mediaBox, to: context.cgContext)
        }
        #endif
        return await MainActor.run { ScheduleImportStore.shared.saveThumbnail(image) }
    }

    private static func buildRecord(
        sourceType: ScheduleImportSourceType,
        originalFileName: String?,
        storedFileName: String,
        thumbnailFileName: String?,
        lines: [String],
        parseResult: ScheduleParseResult,
        workplaceName: String?,
        employeeName: String? = nil
    ) -> ScheduleImportRecord {
        let status: ScheduleImportStatus = storedFileName.isEmpty || parseResult.shifts.isEmpty ? .failed : .needsReview

        let high = parseResult.shifts.filter { $0.confidence == .high }.count
        let medium = parseResult.shifts.filter { $0.confidence == .medium }.count
        let low = parseResult.shifts.filter { $0.confidence == .low }.count
        var summaryParts: [String] = []
        if high > 0 { summaryParts.append("\(high) high") }
        if medium > 0 { summaryParts.append("\(medium) medium") }
        if low > 0 { summaryParts.append("\(low) low") }
        let confidenceSummary = summaryParts.isEmpty ? "No shifts found" : summaryParts.joined(separator: ", ") + " confidence"

        return ScheduleImportRecord(
            sourceType: sourceType,
            originalFileName: originalFileName,
            storedFileName: storedFileName,
            thumbnailFileName: thumbnailFileName,
            extractedText: lines.joined(separator: "\n"),
            shiftCount: parseResult.shifts.count,
            importStatus: status,
            warnings: parseResult.warnings,
            confidenceSummary: confidenceSummary,
            weekStartDate: ScheduleWeek.printedStart(in: lines.joined(separator: "\n"), near: Date()) ?? parseResult.shifts.map(\.date).min().map { Calendar.current.startOfDay(for: $0) },
            workplaceName: workplaceName,
            employeeName: employeeName
        )
    }
}
