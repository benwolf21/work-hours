import Foundation

/// The jobs on the Work page. Job 1 keeps the old settings and every shift without a job id; jobs 2 and 3 keep their settings in their own UserDefaults.
enum WorkJobs {
    static let firstID = "job1"
    static let mostJobs = 3
    static let listKey = "workJobIDs"
    static let entriesKey = "workHourEntries"
    static let firstJobDefaultName = "My Job"

    static var home: UserDefaults = .standard
    static var suitePrefix = "\(Bundle.main.bundleIdentifier ?? "WolfHarvest").work."
    static var backupFolder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Wolf Harvest/Work backup", isDirectory: true)

    static func isFirst(_ id: String?) -> Bool { (id ?? firstID) == firstID }

    static func defaults(for id: String?) -> UserDefaults {
        guard let id, id != firstID else { return home }
        #if SWIFT_PACKAGE
        if let practice = home as? PracticeDefaults { return practice.settings(for: id) }
        #endif
        return UserDefaults(suiteName: suitePrefix + id) ?? home
    }

    // Only a missing key denotes a legacy installation. A saved list must fit
    // the picker without guessing, trimming, truncating or merging identifiers.
    private static var validatedIDs: [String]? {
        guard let value = home.object(forKey: listKey) else { return [firstID] }
        guard let saved = value as? [String], saved.count <= mostJobs,
              Set(saved).count == saved.count,
              saved.allSatisfy({ !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        else { return nil }
        let jobs = [firstID] + saved.filter { $0 != firstID }
        return jobs.count <= mostJobs ? jobs : nil
    }

    static var ids: [String] { validatedIDs ?? [] }

    /// First run on this page: back up the old work data, then add job 2 next to job 1.
    @discardableResult
    static func setUpTwoJobsIfNeeded() -> [String] {
        // A partial restore can contain shifts for a job whose settings are missing.
        guard home.object(forKey: listKey) == nil, loadLedger() != nil else { return ids }
        backUpOnce()
        let second = "job2"
        seedNewJob(second, number: 2)
        home.set([firstID, second], forKey: listKey)
        return ids
    }

    static func name(of id: String) -> String {
        let saved = defaults(for: id).string(forKey: "workEmployerName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !saved.isEmpty { return saved }
        return isFirst(id) ? firstJobDefaultName : "Job \(number(of: id))"
    }

    static func number(of id: String) -> Int { (ids.firstIndex(of: id) ?? ids.count) + 1 }

    enum SavedRate: Equatable {
        case missing, text(String), malformed(Data), unreadable

        var displayText: String {
            if case .text(let value) = self { return value }
            return ""
        }
    }

    static func savedRate(for id: String) -> SavedRate {
        // string(forKey:) can turn a Boolean into a plausible dollar rate.
        guard let value = defaults(for: id).object(forKey: "workHourlyRateText") else {
            return .missing
        }
        if let text = value as? String { return .text(text) }
        // Keep the original type for conflict checks. A missing key, an empty
        // string, true and the number 1 must not authorize the same repair.
        guard let bytes = try? PropertyListSerialization.data(
            fromPropertyList: value, format: .binary, options: 0
        ) else { return .unreadable }
        return .malformed(bytes)
    }

    static func rateText(for id: String) -> String {
        savedRate(for: id).displayText
    }

    static func rateUnchanged(for id: String, since previous: SavedRate) -> Bool {
        previous != .unreadable && savedRate(for: id) == previous
    }

    static func hourlyRate(of id: String) -> Double? {
        HourlyRate(rateText(for: id))?.dollars
    }

    static func repairRate(_ rate: HourlyRate, for id: String, replacing previous: SavedRate,
                           shifts: [WorkHourEntry]) -> Bool {
        guard ids.contains(id), !entries(for: id, in: shifts).isEmpty,
              HourlyRate(previous.displayText) == nil, rateUnchanged(for: id, since: previous),
              loadLedger() == shifts else { return false }
        defaults(for: id).set(rate.storageText, forKey: "workHourlyRateText")
        return true
    }

    static func job(named words: String) -> String? {
        let said = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return nil }
        if let exact = ids.first(where: { name(of: $0).lowercased() == said }) { return exact }
        if let partial = ids.first(where: { name(of: $0).lowercased().contains(said) || said.contains(name(of: $0).lowercased()) }) { return partial }
        let digits = said.filter(\.isNumber)
        if let n = Int(digits), (1...ids.count).contains(n), said.contains("job") || said == digits { return ids[n - 1] }
        return nil
    }

    @discardableResult
    static func addJob() -> String? {
        guard loadLedger() != nil else { return nil }
        let current = setUpTwoJobsIfNeeded()
        guard current.count < mostJobs else { return nil }
        let next = (2...mostJobs + 5).map { "job\($0)" }.first { !current.contains($0) } ?? "job\(current.count + 1)"
        seedNewJob(next, number: current.count + 1)
        home.set(current + [next], forKey: listKey)
        return next
    }

    /// Removes the job from the page only when it has no shifts left; returns the blocking count or -1 if removal is unavailable.
    @discardableResult
    static func removeJob(_ id: String) -> Int {
        guard !isFirst(id), let shifts = loadLedger() else { return -1 }
        let left = entries(for: id, in: shifts).count
        guard left == 0 else { return left }
        home.set(ids.filter { $0 != id }, forKey: listKey)
        return 0
    }

    /// Moves a job's shifts to job 1 (nothing is deleted), so the job can then come off the page.
    static func moveShiftsToFirstJob(from id: String) {
        guard !isFirst(id) else { return }
        saveAll(allEntries().map { entry in
            var moved = entry
            if moved.jobID == id { moved.jobID = nil }
            return moved
        })
    }

    static func seedNewJob(_ id: String, number: Int) {
        let store = defaults(for: id)
        guard store.object(forKey: "workEmployerName") == nil else { return }
        store.set("Job \(number)", forKey: "workEmployerName")
        store.set("", forKey: "workHourlyRateText")
        store.set(home.string(forKey: "workEmployeeName") ?? "", forKey: "workEmployeeName")
        for key in ["workLastStubHours", "workLastStubGrossWages", "workLastStubTips", "workLastStubNetPay", "workLastStubTaxesAndDeductions",
                    "workLastStubPayPeriodStart", "workLastStubPayPeriodEnd", "workLastStubDepositDate", "workClockInTimestamp",
                    "liveShiftEndTimestamp", "liveShiftBreakStartTimestamp", "liveShiftTotalBreakSeconds"] {
            store.set(0.0, forKey: key)
        }
        store.set(0, forKey: "workPayrollImportedStubCount")
        store.set(true, forKey: "hasCompletedWorkOnboarding")
        store.set(true, forKey: "verifiedPaycheckBackfillV1")
        store.set(Data(), forKey: "verifiedPaycheckRecordsV1")
    }

    // MARK: Shifts

    enum LedgerProblem: Error {
        case unreadable, duplicateID, invalidDuration, missingJob, invalidJobList

        var message: String {
            switch self {
            case .invalidJobList: return "The saved job list is invalid. Check the job identifiers in your backup before reloading."
            case .missingJob: return "A saved shift refers to a missing job. Check that the job list and shifts came from the same backup."
            case .unreadable: return "The saved ledger could not be read."
            case .duplicateID: return "Two shifts share an identifier. Removing one could remove both."
            case .invalidDuration: return "A saved duration is negative or too large to total."
            }
        }
    }

    // Validate before either rendering totals or replacing a saved snapshot.
    // Equal dates and durations are legitimate. Only the identifier must be unique.
    private static func problem(in entries: [WorkHourEntry], jobs: [String]) -> LedgerProblem? {
        var seen = Set<UUID>()
        for entry in entries {
            guard jobs.contains(entry.jobID ?? firstID) else { return .missingJob }
            guard seen.insert(entry.id).inserted else { return .duplicateID }
            guard entry.hours >= 0, entry.minutes >= 0,
                  entry.hours <= (Int.max - entry.minutes) / 60 else { return .invalidDuration }
        }
        return nil
    }

    /// A missing key is a new ledger. An unreadable value must stay intact.
    static func readLedger() -> Result<[WorkHourEntry], LedgerProblem> {
        guard let jobs = validatedIDs else { return .failure(.invalidJobList) }
        guard let value = home.object(forKey: entriesKey) else { return .success([]) }
        guard let data = value as? Data,
              let entries = try? JSONDecoder().decode([WorkHourEntry].self, from: data)
        else { return .failure(.unreadable) }
        if let issue = problem(in: entries, jobs: jobs) { return .failure(issue) }
        return .success(entries)
    }

    static func loadLedger() -> [WorkHourEntry]? {
        try? readLedger().get()
    }

    static func allEntries() -> [WorkHourEntry] {
        loadLedger() ?? []
    }

    @discardableResult
    static func saveAll(_ entries: [WorkHourEntry], replacing expected: [WorkHourEntry]? = nil) -> Bool {
        guard let jobs = validatedIDs, problem(in: entries, jobs: jobs) == nil,
              let current = loadLedger(), expected == nil || expected == current,
              let data = try? JSONEncoder().encode(entries) else { return false }
        home.set(data, forKey: entriesKey)
        return true
    }

    static func entries(for id: String, in all: [WorkHourEntry]? = nil) -> [WorkHourEntry] {
        (all ?? allEntries()).filter { ($0.jobID ?? firstID) == id }
    }

    static func tagged(_ entry: WorkHourEntry, for id: String) -> WorkHourEntry {
        var copy = entry
        copy.jobID = isFirst(id) ? nil : id
        return copy
    }

    /// One job's new list of shifts put back among the other jobs' shifts, in the old order.
    static func replacing(jobEntries: [WorkHourEntry], for id: String, in all: [WorkHourEntry]) -> [WorkHourEntry] {
        let mine = jobEntries.map { tagged($0, for: id) }
        let others = all.filter { ($0.jobID ?? firstID) != id }
        return mine + others
    }

    /// Never present a partial total when a stored rate needs attention.
    static func grossPay(_ entries: [WorkHourEntry]) -> Double? {
        guard let jobs = validatedIDs else { return nil }
        var rates: [String: Double] = [:]
        var total = 0.0
        for entry in entries {
            let id = entry.jobID ?? firstID
            guard jobs.contains(id), let rate = rates[id] ?? hourlyRate(of: id) else { return nil }
            rates[id] = rate
            total += Double(entry.totalMinutes) / 60 * rate
        }
        return total
    }

    static func backUpOnce() {
        let fm = FileManager.default
        let marker = backupFolder.appendingPathComponent("work data before jobs (\(Bundle.main.bundleIdentifier ?? "app")).json")
        guard !fm.fileExists(atPath: marker.path) else { return }
        try? fm.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        var keep: [String: Any] = [:]
        for (key, value) in home.dictionaryRepresentation() {
            let lower = key.lowercased()
            guard lower.hasPrefix("work") || lower.hasPrefix("liveshift") || lower.hasPrefix("paycheck") || lower.hasPrefix("verifiedpaycheck")
                    || lower == "hascompletedworkonboarding" else { continue }
            if let data = value as? Data { keep[key] = String(data: data, encoding: .utf8) ?? data.base64EncodedString() }
            else if JSONSerialization.isValidJSONObject([value]) { keep[key] = value }
            else { keep[key] = "\(value)" }
        }
        if let data = try? JSONSerialization.data(withJSONObject: keep, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: marker, options: .atomic)
        }
    }
}
