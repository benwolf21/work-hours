import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// File-backed store for `ScheduleImportRecord`s, same `FileStoreRegistry` + own-media-directory
/// pattern as `CollectionsStore`: lightweight metadata (including the full extracted text, which can
/// be a few KB) lives in one JSON box, while the original PDF/photo bytes and any thumbnail live as
/// individual files under `sourceDirectory` so a handful of imported schedule photos can never bloat
/// or corrupt the metadata file that has to be fully decoded on every launch.
final class ScheduleImportStore: ObservableObject {
    static let shared = ScheduleImportStore()

    private let box = FileStoreRegistry.box(filename: "schedule_import_records.json", default: [ScheduleImportRecord]())

    /// Newest-first.
    var records: [ScheduleImportRecord] { box.value.sorted { $0.createdAt > $1.createdAt } }

    let sourceDirectory: URL = {
        let dir = WolfAppGroup.containerURL.appendingPathComponent("ScheduleImportSources", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private init() { tidyRepeats() }

    /// Gives each stored import the week printed on it and folds repeats of one week into one; the file as it was is kept beside it first.
    func tidyRepeats() {
        let before = box.value
        let (kept, folded) = ScheduleWeek.tidy(before)
        guard kept != before else { return }
        do {
            let url = WolfAppGroup.containerURL.appendingPathComponent("schedule_import_records.json")
            let backup = url.deletingLastPathComponent().appendingPathComponent("schedule_import_records.before tidy.json")
            if !FileManager.default.fileExists(atPath: backup.path) { try? FileManager.default.copyItem(at: url, to: backup) }
            if !folded.isEmpty, let data = try? JSONEncoder().encode(folded) {
                try? data.write(to: url.deletingLastPathComponent().appendingPathComponent("schedule_import_records.folded.json"), options: .atomic)
            }
        }
        box.value = kept
        box.persist()
    }

    func record(id: UUID) -> ScheduleImportRecord? {
        box.value.first { $0.id == id }
    }

    func sourceFileURL(for record: ScheduleImportRecord) -> URL {
        sourceDirectory.appendingPathComponent(record.storedFileName)
    }

    func thumbnailURL(for record: ScheduleImportRecord) -> URL? {
        guard let thumbnailFileName = record.thumbnailFileName else { return nil }
        return sourceDirectory.appendingPathComponent(thumbnailFileName)
    }

    /// Saves the original document/photo bytes under a fresh filename and returns the filename to
    /// store on the record — called before OCR even runs, so the original is preserved on disk even if
    /// text extraction fails outright (per the standing rule: never lose the user's schedule photo just
    /// because the app couldn't read it).
    @discardableResult
    func saveOriginal(data: Data, fileExtension: String) -> String {
        #if os(macOS)
        return (try? Self.preserveOriginal(data: data, fileExtension: fileExtension, in: sourceDirectory)) ?? ""
        #else
        let filename = "\(UUID().uuidString).\(fileExtension)"
        let destination = sourceDirectory.appendingPathComponent(filename)
        try? data.write(to: destination, options: .atomic)
        return filename
        #endif
    }

    #if os(macOS)
    static func preserveOriginal(data: Data, fileExtension: String, in directory: URL) throws -> String {
        let filename = "\(UUID().uuidString).\(fileExtension)"
        try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
        return filename
    }
    #endif

    @discardableResult
    func saveThumbnail(_ image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.7) else { return nil }
        let filename = "\(UUID().uuidString)_thumb.jpg"
        let destination = sourceDirectory.appendingPathComponent(filename)
        guard (try? data.write(to: destination, options: .atomic)) != nil else { return nil }
        return filename
    }

    @discardableResult
    func addRecord(_ record: ScheduleImportRecord) -> ScheduleImportRecord {
        objectWillChange.send()
        box.value.append(record)
        box.persist()
        return record
    }

    func update(_ record: ScheduleImportRecord) {
        guard let index = box.value.firstIndex(where: { $0.id == record.id }) else { return }
        objectWillChange.send()
        box.value[index] = record
        box.persist()
    }

    func delete(_ record: ScheduleImportRecord) {
        objectWillChange.send()
        try? FileManager.default.removeItem(at: sourceFileURL(for: record))
        if let thumbURL = thumbnailURL(for: record) {
            try? FileManager.default.removeItem(at: thumbURL)
        }
        box.value.removeAll { $0.id == record.id }
        box.persist()
    }
}
