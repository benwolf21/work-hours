import Foundation

/// A future/planned shift with a real clock-time window — distinct from `WorkHourEntry`, which only
/// ever stores a date + total duration (no time-of-day) since it's a worked-hours *log*, not a
/// *schedule*. Populated from OCR schedule imports (`confirmScheduleImport`/`onboardingCommitSchedule`
/// in `WorkHoursPanel+LiveShiftLogic.swift`), which parse precise `startTime`/`endTime` via
/// `PayrollOCR.parseSchedule` but previously collapsed them into `WorkHourEntry.hours`/`.minutes` and
/// threw the actual clock-time window away — meaning "is the user's scheduled shift active right now"
/// was never a question the app could answer. This is what Automatic Clock In checks against.
struct ScheduledShift: Identifiable, Codable, Equatable {
    let id: UUID
    var date: Date
    var plannedStart: Date
    var plannedEnd: Date
    /// Set once an automatic clock-in has used this shift — prevents a second auto clock-in for the
    /// same scheduled shift (e.g. the user leaves and re-enters the workplace region within the same
    /// shift window after a manual clock-out).
    var autoClockInUsed: Bool
    /// Which Work job this planned shift belongs to; missing means job 1.
    var jobID: String? = nil

    init(id: UUID = UUID(), date: Date, plannedStart: Date, plannedEnd: Date, autoClockInUsed: Bool = false, jobID: String? = nil) {
        self.id = id
        self.date = date
        self.plannedStart = plannedStart
        self.plannedEnd = plannedEnd
        self.autoClockInUsed = autoClockInUsed
        self.jobID = jobID
    }

    var job: String { jobID ?? WorkJobs.firstID }

    /// `earlyWindow` extends the window backward before `plannedStart` — the lead-in that lets
    /// arriving early trigger an immediate auto clock-in (at the real arrival time) instead of
    /// waiting for the exact scheduled start.
    func containsNow(_ now: Date = Date(), earlyWindow: TimeInterval = 0) -> Bool {
        now >= plannedStart.addingTimeInterval(-earlyWindow) && now <= plannedEnd
    }
}

/// Same `FileBackedBox`/`FileStoreRegistry` pattern as `ArrivalVisitStore` — an independent,
/// unbounded log the automatic clock-in/out logic reads, never touched by the manual clock-in UI
/// directly.
final class ScheduledShiftStore: ObservableObject {
    static let shared = ScheduledShiftStore()

    private let box = FileStoreRegistry.box(filename: "scheduled_shifts.json", default: [ScheduledShift]())

    var shifts: [ScheduledShift] { box.value }

    private init() {}

    private func mutate(_ body: (inout [ScheduledShift]) -> Void) {
        objectWillChange.send()
        var updated = box.value
        body(&updated)
        box.value = updated
        box.persist()
    }

    @discardableResult
    func add(date: Date, plannedStart: Date, plannedEnd: Date, jobID: String = WorkJobs.firstID) -> ScheduledShift {
        if let same = shifts.first(where: {
            $0.job == jobID && abs($0.plannedStart.timeIntervalSince(plannedStart)) < 60 && abs($0.plannedEnd.timeIntervalSince(plannedEnd)) < 60
        }) {
            return same
        }
        let shift = ScheduledShift(date: date, plannedStart: plannedStart, plannedEnd: plannedEnd,
                                   jobID: WorkJobs.isFirst(jobID) ? nil : jobID)
        mutate { $0.append(shift) }
        return shift
    }

    func removeUpcoming(onSameDayAs day: Date, now: Date = Date(), jobID: String = WorkJobs.firstID) {
        let calendar = Calendar.current
        let goes: (ScheduledShift) -> Bool = {
            $0.job == jobID && calendar.isDate($0.plannedStart, inSameDayAs: day) && $0.plannedStart > now && !$0.autoClockInUsed
        }
        guard shifts.contains(where: goes) else { return }
        mutate { list in list.removeAll(where: goes) }
    }

    /// The shift (if any) whose window — including `earlyWindow`'s lead-in before its scheduled
    /// start — contains `now` and hasn't already triggered an automatic clock-in. This is the exact
    /// "schedule AND location both true" gate Automatic Clock In needs on region entry.
    func activeUnusedShift(at now: Date = Date(), earlyWindow: TimeInterval = 0) -> ScheduledShift? {
        shifts.first { $0.jobID == nil && $0.containsNow(now, earlyWindow: earlyWindow) && !$0.autoClockInUsed }
    }

    /// Any shift whose window contains `now`, regardless of auto-clock-in state — used to answer
    /// "has the scheduled shift ended" independent of how (or whether) it was auto-started.
    func activeShift(at now: Date = Date()) -> ScheduledShift? {
        shifts.first { $0.containsNow(now) }
    }

    /// The soonest not-yet-started shift, regardless of `autoClockInUsed` (unlike
    /// `activeUnusedShift`, which is scoped to auto-clock-in eligibility specifically) — the general
    /// "what's next" accessor for anything that just wants to know when the user is next expected at
    /// work, e.g. `NextShiftCountdownManager`'s Live Activity.
    func nextUpcomingShift(after date: Date = Date(), jobID: String? = nil) -> ScheduledShift? {
        shifts.filter { $0.plannedStart > date && (jobID == nil || $0.job == jobID) }.min { $0.plannedStart < $1.plannedStart }
    }

    func markAutoClockInUsed(_ id: UUID) {
        mutate { shifts in
            guard let index = shifts.firstIndex(where: { $0.id == id }) else { return }
            shifts[index].autoClockInUsed = true
        }
    }

    /// Keeps the file from growing forever as schedules get re-imported week after week — shifts
    /// this far past are no longer relevant to any auto clock-in/out check.
    func pruneOld(before cutoff: Date = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? .distantPast) {
        mutate { $0.removeAll { $0.plannedEnd < cutoff } }
    }
}
