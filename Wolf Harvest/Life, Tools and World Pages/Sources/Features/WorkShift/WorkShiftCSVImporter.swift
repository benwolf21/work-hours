import Foundation

/// Parses shift CSVs back into real `WorkHourEntry` values — a real, one-tap restore path for
/// anyone who has an old export but lost the app's own data (deleted the app, reset the phone,
/// etc.), not just manual re-entry. Wolf actually has TWO export formats in the wild, both
/// handled here:
///   - `WorkHoursPanel+Paycheck.shiftsCSVExportDocument`: `Date,Hours,Minutes,Total Hours
///     (decimal),Gross Pay,Note` — locale-numeric date, Note double-quoted (may itself contain
///     commas), carries the `SHIFT_RANGE:`/`BREAK_RANGE:`/`UNPAID_BREAK:` tags the app already
///     parses for shift-detail display.
///   - `WorkInsightsSheet.writeCSV`: `date,hours,minutes,estimated_gross,estimated_net,note` —
///     ISO `yyyy-MM-dd` date, Note unquoted (commas already replaced with `;` at export time).
enum WorkShiftCSVImporter {
    enum ImportError: Error {
        case emptyFile
        case noValidRows
    }

    /// `Hours`/`Minutes` parse straight into the entry; `Total Hours (decimal)`/`Gross Pay` are
    /// re-derivable from those two plus the user's own hourly rate, so they're read but not
    /// stored — `WorkHourEntry` itself has no pay field, pay is always computed live elsewhere.
    static func parse(_ csv: String) throws -> [WorkHourEntry] {
        var lines = csv.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !lines.isEmpty else { throw ImportError.emptyFile }

        // Tolerate being handed the file with or without its header row.
        if lines[0].lowercased().hasPrefix("date,hours,minutes") {
            lines.removeFirst()
        }

        var entries: [WorkHourEntry] = []
        for line in lines {
            // Exactly 6 columns in both formats; Note (the 6th) may be double-quoted (the
            // WorkHoursPanel export) and may itself contain commas, so split on the first 5 only
            // and treat the remainder as the whole Note field rather than a naive
            // `components(separatedBy: ",")`.
            let parts = line.split(separator: ",", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 6,
                  let hours = Int(parts[1].trimmingCharacters(in: .whitespaces)),
                  let minutes = Int(parts[2].trimmingCharacters(in: .whitespaces)) else { continue }

            let dateString = parts[0].trimmingCharacters(in: .whitespaces)
            guard let date = parseDate(dateString) else { continue }

            var note = parts[5].trimmingCharacters(in: .whitespaces)
            if note.hasPrefix("\""), note.hasSuffix("\""), note.count >= 2 {
                note = String(note.dropFirst().dropLast())
            }

            entries.append(WorkHourEntry(date: date, hours: hours, minutes: minutes, note: note.isEmpty ? nil : note))
        }

        guard !entries.isEmpty else { throw ImportError.noValidRows }
        return entries
    }

    /// Merges freshly-parsed rows into `existing`, skipping anything that already matches on
    /// date+hours+minutes — the CSV doesn't carry the original entry's UUID, so an exact
    /// timestamp match isn't possible, but date+duration is a reasonable real-world uniqueness
    /// key for "is this shift already logged" and keeps a second import of the same file (or a
    /// partial manual re-entry before the import) from creating duplicates.
    static func merging(_ imported: [WorkHourEntry], into existing: [WorkHourEntry]) -> (merged: [WorkHourEntry], addedCount: Int) {
        let existingKeys = Set(existing.map { key(for: $0) })
        let newEntries = imported.filter { !existingKeys.contains(key(for: $0)) }
        return (existing + newEntries, newEntries.count)
    }

    /// Tries the `WorkInsightsSheet` export's unambiguous ISO `yyyy-MM-dd` first, then falls back
    /// to the `WorkHoursPanel` export's locale-numeric style — order matters here since a numeric
    /// style could otherwise misparse an ISO string under some locales.
    private static func parseDate(_ string: String) -> Date? {
        let isoFormatter = DateFormatter()
        isoFormatter.dateFormat = "yyyy-MM-dd"
        isoFormatter.timeZone = .current
        if let date = isoFormatter.date(from: string) { return date }
        return try? Date(string, strategy: Date.FormatStyle(date: .numeric, time: .omitted))
    }

    private static func key(for entry: WorkHourEntry) -> String {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: entry.date)
        return "\(day.timeIntervalSince1970)-\(entry.hours)-\(entry.minutes)"
    }
}
