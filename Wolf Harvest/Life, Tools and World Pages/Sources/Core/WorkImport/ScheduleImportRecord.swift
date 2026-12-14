import Foundation

/// How the original schedule document reached the app — kept distinct from
/// the generic `CollectionMediaKind` because a schedule import carries a lot
/// of import-specific baggage (extracted text, parse warnings, confidence)
/// that a plain photo/video/note entry never needs.
enum ScheduleImportSourceType: String, Codable {
    case pdf
    case photoLibraryImage
    case cameraPhoto
}

enum ScheduleImportStatus: String, Codable {
    /// The pipeline finished but the user hasn't looked at the review screen yet.
    case needsReview
    /// The user opened the review screen and confirmed the import (with or without edits).
    case imported
    /// The user opened the review screen but backed out without importing.
    case reviewed
    /// The pipeline couldn't extract anything usable at all (e.g. unreadable image, empty PDF).
    case failed
}

/// A durable record of one schedule import attempt. The original file/photo is always saved here —
/// per the standing rule for this feature, the user should never have to leave Wolf and go back to
/// Photos or Files to find a schedule they already imported, and the app should never silently forget
/// what it actually extracted versus what a person later edited by hand.
struct ScheduleImportRecord: Identifiable, Codable, Equatable {
    let id: UUID
    var createdAt: Date
    var sourceType: ScheduleImportSourceType
    var originalFileName: String?
    /// Filename only, resolved against `ScheduleImportStore.sourceDirectory` — same reinstall-safe
    /// pattern as `CollectionEntry.mediaFilename`.
    var storedFileName: String
    var thumbnailFileName: String?
    var extractedText: String
    /// How many shifts the pipeline actually turned into `ParsedScheduleShift`s at parse time. Kept as
    /// a count (not a list of ids) because the shifts themselves live in `ScheduledShiftStore` once
    /// imported — this record exists to explain an import, not to own the shifts it produced.
    var shiftCount: Int
    var importStatus: ScheduleImportStatus
    var warnings: [String]
    var confidenceSummary: String
    var weekStartDate: Date?
    var workplaceName: String?
    /// The name the import was filtered to (e.g. "Sam") when this schedule was a multi-employee
    /// roster — nil when the whole page was imported (personal schedules, or no name was set).
    var employeeName: String?

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        sourceType: ScheduleImportSourceType,
        originalFileName: String? = nil,
        storedFileName: String,
        thumbnailFileName: String? = nil,
        extractedText: String = "",
        shiftCount: Int = 0,
        importStatus: ScheduleImportStatus = .needsReview,
        warnings: [String] = [],
        confidenceSummary: String = "",
        weekStartDate: Date? = nil,
        workplaceName: String? = nil,
        employeeName: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sourceType = sourceType
        self.originalFileName = originalFileName
        self.storedFileName = storedFileName
        self.thumbnailFileName = thumbnailFileName
        self.extractedText = extractedText
        self.shiftCount = shiftCount
        self.importStatus = importStatus
        self.warnings = warnings
        self.confidenceSummary = confidenceSummary
        self.weekStartDate = weekStartDate
        self.workplaceName = workplaceName
        self.employeeName = employeeName
    }

    var hasWarnings: Bool { !warnings.isEmpty }

    var sourceTypeLabel: String {
        switch sourceType {
        case .pdf: return "PDF"
        case .photoLibraryImage: return "Photo"
        case .cameraPhoto: return "Camera Photo"
        }
    }

    var statusLabel: String {
        switch importStatus {
        case .needsReview: return "Needs review"
        case .imported: return "Imported"
        case .reviewed: return "Reviewed, not imported"
        case .failed: return "Couldn't read this schedule"
        }
    }
}
