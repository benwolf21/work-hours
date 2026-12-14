import Foundation
#if canImport(ActivityKit) && !os(macOS)
import ActivityKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Starts a Live Activity for the user's NEXT scheduled shift, beginning `leadTime` (8 hours by
/// default) before it starts — separate from `WorkShiftStore`'s Live Activity, which only exists
/// while a shift is CURRENTLY active. The two are mutually exclusive in practice: this one ends
/// itself once the shift starts (the normal clock-in flow takes over from there), so there's never a
/// moment with two Live Activities competing for Lock Screen space.
///
/// Per the product direction this was built from: this countdown — not Great Sage — is the right
/// tool for routine "your shift is coming up" messaging. Great Sage should stay silent here unless
/// something genuinely serious is wrong (see `Wolf/Core/Sage/GreatSage/Cinematic/` and the
/// `GreatSageInputSource` gate) — a normal countdown is expected, unremarkable information, not a
/// discovery.
@MainActor
final class NextShiftCountdownManager {
    static let shared = NextShiftCountdownManager()

    static let leadTime: TimeInterval = 8 * 60 * 60

    #if canImport(ActivityKit) && !os(macOS)
    private var activity: Activity<NextShiftActivityAttributes>?
    #else
    private(set) var nextShift: NextShiftActivityAttributes?
    private(set) var departureTime: Date?
    #endif

    private init() {
        #if canImport(ActivityKit) && !os(macOS)
        activity = Activity<NextShiftActivityAttributes>.activities.first
        #endif
    }

    /// Call whenever the picture might have changed — app foreground, after a schedule import, after
    /// clock-in/out. Figures out on its own whether a Live Activity should exist right now and
    /// starts/updates/ends accordingly; safe to call redundantly.
    ///
    /// `workHourEntries` is optional because most call sites (clock-in/out, inside `WorkShiftStore`,
    /// which isn't a view and doesn't have the array on hand) can't easily supply it — those still
    /// catch anything sitting in `ScheduledShiftStore`. The one call site that matters most,
    /// `WorkHoursPanel.onAppear`, does pass it, which is what makes a shift added through the normal
    /// "Add Shift" form (not the OCR schedule-photo import) show up here too — see
    /// `nextShiftFromWorkHourEntries`.
    func reconcile(workHourEntries: [WorkHourEntry] = []) async {
        #if canImport(ActivityKit) && !os(macOS)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            await endIfNeeded()
            return
        }
        #endif

        let now = Date()
        let fromScheduledImport = ScheduledShiftStore.shared.nextUpcomingShift(after: now)
            .map { (plannedStart: $0.plannedStart, plannedEnd: $0.plannedEnd) }
        let fromManualEntry = Self.nextShiftFromWorkHourEntries(workHourEntries, after: now)
        let candidates = [fromScheduledImport, fromManualEntry].compactMap { $0 }

        guard let next = candidates.min(by: { $0.plannedStart < $1.plannedStart }),
              next.plannedStart.timeIntervalSince(now) <= Self.leadTime else {
            await endIfNeeded()
            return
        }

        let workplaceName = MeaningfulPlaceStore.shared.places.first(where: { $0.category == .work })?.name
            ?? PlayerProfileStore.shared.profile?.advancedInfo?.work?.workplaceName
            ?? "Work"

        let (departure, _) = await CommuteETAEngine.shared.recommendedDeparture(for: next.plannedStart)
        let state = NextShiftActivityAttributes.ContentState(departureTime: departure)

        #if canImport(ActivityKit) && !os(macOS)
        if let activity, activity.attributes.shiftStart == next.plannedStart {
            await activity.update(ActivityContent(state: state, staleDate: next.plannedStart))
        } else {
            await endIfNeeded()
            let attributes = NextShiftActivityAttributes(workplaceName: workplaceName, shiftStart: next.plannedStart)
            let content = ActivityContent(state: state, staleDate: next.plannedStart)
            activity = try? Activity.request(attributes: attributes, content: content)
        }
        #else
        nextShift = NextShiftActivityAttributes(workplaceName: workplaceName, shiftStart: next.plannedStart)
        departureTime = state.departureTime
        #endif
    }

    func endIfNeeded() async {
        #if canImport(ActivityKit) && !os(macOS)
        guard let activity else { return }
        await activity.end(activity.content, dismissalPolicy: .immediate)
        self.activity = nil
        #else
        nextShift = nil; departureTime = nil
        #endif
    }

    /// The "Add Shift" form (`WorkHoursPanel+ShiftsForm.swift`'s `saveShiftFormEntry()`) writes a
    /// future-dated shift as a `WorkHourEntry` with a `"SHIFT_RANGE:h:mm AM/PM – h:mm AM/PM"` line
    /// tucked into `note` (same format `beginEditingShift`/`storedShiftRange` already parse back out
    /// elsewhere in `WorkHoursPanel`) — it never touches `ScheduledShiftStore`, which only the OCR
    /// schedule-photo import path writes to. Without this, a shift someone typed in by hand would
    /// never trigger the Live Activity at all. Own copy of the parsing here (rather than reusing
    /// `WorkHoursPanel`'s private methods) since this runs from a plain class, not that view.
    private static func nextShiftFromWorkHourEntries(_ entries: [WorkHourEntry], after now: Date) -> (plannedStart: Date, plannedEnd: Date)? {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short

        let candidates: [(plannedStart: Date, plannedEnd: Date)] = entries.compactMap { entry in
            guard let note = entry.note else { return nil }
            let lines = note.components(separatedBy: "\n")
            guard let rangeLine = lines.first(where: { $0.localizedCaseInsensitiveContains("SHIFT_RANGE:") }) else { return nil }
            let cleaned = rangeLine
                .replacingOccurrences(of: "SHIFT_RANGE:", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = cleaned.components(separatedBy: "–")
            guard parts.count == 2,
                  let startTimeOnly = formatter.date(from: parts[0].trimmingCharacters(in: .whitespaces)),
                  let endTimeOnly = formatter.date(from: parts[1].trimmingCharacters(in: .whitespaces))
            else { return nil }

            let startParts = calendar.dateComponents([.hour, .minute], from: startTimeOnly)
            let endParts = calendar.dateComponents([.hour, .minute], from: endTimeOnly)
            guard let start = calendar.date(bySettingHour: startParts.hour ?? 0, minute: startParts.minute ?? 0, second: 0, of: entry.date),
                  var end = calendar.date(bySettingHour: endParts.hour ?? 0, minute: endParts.minute ?? 0, second: 0, of: entry.date)
            else { return nil }
            if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }

            guard start > now else { return nil }
            return (plannedStart: start, plannedEnd: end)
        }

        return candidates.min { $0.plannedStart < $1.plannedStart }
    }
}
