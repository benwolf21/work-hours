import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import UserNotifications
#if canImport(ActivityKit) && !os(macOS)
import ActivityKit
#elseif canImport(AppKit)
import AppKit
#endif
import WidgetKit

/// Standalone clock-in/out entry point reachable from contexts with no SwiftUI view alive
/// (a notification action, a CoreLocation arrival callback). Reads/writes the exact same
/// `UserDefaults.standard` keys `WorkHoursPanel` already uses for live-shift state, so both stay
/// in sync automatically — SwiftUI's `@AppStorage` observes any write to the shared UserDefaults,
/// not just writes made through its own property wrapper. This intentionally does not touch
/// `WorkHoursPanel`'s existing interactive clock-in/out flow (form fields, banners, confetti,
/// the reward popup) — those stay exactly as they are for the manual button path.
final class WorkShiftStore: ObservableObject {
    static let shared = WorkShiftStore()

    private let defaults = UserDefaults.standard

    /// The single `Activity<WolfWorkActivityAttributes>` reference for the whole app. Both the
    /// manual clock-in/out flow (`WorkHoursPanel+LiveShiftLogic`) and this store's own background
    /// entry points (notification actions, CoreLocation arrival) route every start/update/end
    /// through this one property instead of each keeping a private reference — two independent
    /// owners meant whichever one didn't start the Activity had no way to update or properly end it.
    #if canImport(ActivityKit) && !os(macOS)
    @Published private(set) var liveActivity: Activity<WolfWorkActivityAttributes>?
    #else
    @Published private(set) var liveShiftPresentation: WolfWorkActivityAttributes.ContentState?
    #endif

    private init() {}

    var isClockedIn: Bool {
        defaults.double(forKey: "workClockInTimestamp") > 0
    }

    /// True only when the currently active shift was started by `AutomaticClockInEngine`, never by
    /// a manual Clock In tap — the flag `AutomaticClockInEngine` checks before ever auto-ending a
    /// shift, so automation can never touch one the user started themselves. Reset to `false` by
    /// every clock-out (`clockOut` here, and the manual `liveClockOut`/`discardLiveShift` paths in
    /// `WorkHoursPanel+LiveShiftLogic.swift`) so no stale flag can leak into a later shift.
    var currentShiftWasAutoStarted: Bool {
        defaults.bool(forKey: "workShiftWasAutoStarted")
    }

    var clockedInStartDate: Date? {
        let timestamp = defaults.double(forKey: "workClockInTimestamp")
        guard timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    var shiftEndDate: Date {
        let timestamp = defaults.double(forKey: "liveShiftEndTimestamp")
        if timestamp > 0 { return Date(timeIntervalSince1970: timestamp) }
        return Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: Date()) ?? Date()
    }

    /// Read-only exposure for analytics (Work Insights) — the setters stay private.
    var currentHourlyRate: Double { hourlyRate }
    var currentTakeHomeRatio: Double { learnedTakeHomeRatio }

    private var hourlyRate: Double {
        let text = defaults.string(forKey: "workHourlyRateText") ?? ""
        return Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private var learnedTakeHomeRatio: Double {
        let grossWages = defaults.object(forKey: "workLastStubGrossWages") as? Double ?? 0.0
        let tips = defaults.object(forKey: "workLastStubTips") as? Double ?? 0.0
        let netPay = defaults.object(forKey: "workLastStubNetPay") as? Double ?? 0.0
        let netPayRatio = defaults.object(forKey: "workNetPayRatio") as? Double ?? 0.832
        let totalGross = grossWages + tips
        let learned = totalGross > 0 ? netPay / totalGross : netPayRatio
        return min(max(learned, 0.55), 0.95)
    }

    private var employerName: String {
        defaults.string(forKey: "workEmployerName") ?? "My Job"
    }

    /// Clocks in at `startDate` (defaults to now). No-op if already clocked in.
    @discardableResult
    func clockIn(at startDate: Date = Date(), source: String = "manual") -> Bool {
        guard !isClockedIn else { return false }

        ArrivalProofScheduler.cancelClockInPrompts()
        WorkShiftStartReminders.cancelForCurrentShift(now: startDate)
        defaults.set(startDate.timeIntervalSince1970, forKey: "workClockInTimestamp")
        defaults.set(source == "auto_arrival", forKey: "workShiftWasAutoStarted")

        let calendar = Calendar.current
        let savedEndTimestamp = defaults.double(forKey: "liveShiftEndTimestamp")
        let savedEndIsToday = savedEndTimestamp > 0 && calendar.isDate(Date(timeIntervalSince1970: savedEndTimestamp), inSameDayAs: startDate)
        if savedEndTimestamp == 0 || !savedEndIsToday || Date(timeIntervalSince1970: savedEndTimestamp) <= startDate {
            var fallbackEnd = calendar.date(bySettingHour: 17, minute: 30, second: 0, of: startDate) ?? startDate.addingTimeInterval(8 * 3600)
            if fallbackEnd <= startDate { fallbackEnd = startDate.addingTimeInterval(8 * 3600) }
            defaults.set(fallbackEnd.timeIntervalSince1970, forKey: "liveShiftEndTimestamp")
        }

        defaults.set(0.0, forKey: "liveShiftBreakStartTimestamp")
        defaults.set(0.0, forKey: "liveShiftTotalBreakSeconds")

        scheduleShiftEndingReminder(for: shiftEndDate)
        startLiveActivityIfNeeded(
            shiftName: employerName,
            hourlyRate: Int(hourlyRate.rounded()),
            startDate: startDate,
            initialState: WolfWorkActivityAttributes.ContentState(
                elapsedMinutes: 0, estimatedPay: 0, status: "Active", shiftEndDate: shiftEndDate
            )
        )
        syncWidgetSnapshot()

        // Captured before recording this clock-in, so the new event can't bias its own comparison.
        let isOnTime = WorkTimingHeuristics.isOnTime(clockInDate: startDate, priorEvents: LifeEventStore.shared.events)
        LifeEventStore.shared.record(.work, subtype: "clock_in", title: "Clocked in", detail: source == "manual" ? nil : "Source: \(source)")
        if isOnTime == true {
            LifeEventStore.shared.record(.work, subtype: "on_time_clock_in", title: "Clocked in on time")
        }
        // Now working this shift, not counting down to it — ends the next-shift countdown Live
        // Activity if one was showing (`reconcile()` sees there's no upcoming shift within lead time
        // yet, since this one just started, and tears it down).
        Task { await NextShiftCountdownManager.shared.reconcile() }
        return true
    }

    struct ClockOutSummary {
        let startDate: Date
        let clockedOutDate: Date
        let workedSeconds: TimeInterval
        let breakSeconds: TimeInterval
        let grossPay: Double
        let netPay: Double
    }

    /// Clocks out at `now` (defaults to now). Returns `nil` if not currently clocked in.
    @discardableResult
    func clockOut(at now: Date = Date()) -> ClockOutSummary? {
        cancelAllWorkNotifications()

        guard let started = clockedInStartDate else {
            defaults.set(0.0, forKey: "workClockInTimestamp")
            defaults.set(0.0, forKey: "liveShiftBreakStartTimestamp")
            defaults.set(0.0, forKey: "liveShiftTotalBreakSeconds")
            defaults.set(false, forKey: "workShiftWasAutoStarted")
            return nil
        }

        let breakStartTimestamp = defaults.double(forKey: "liveShiftBreakStartTimestamp")
        var totalBreakSeconds = defaults.double(forKey: "liveShiftTotalBreakSeconds")
        if breakStartTimestamp > 0 {
            totalBreakSeconds += max(now.timeIntervalSince1970 - breakStartTimestamp, 0)
        }

        let worked = max(now.timeIntervalSince(started) - totalBreakSeconds, 0)
        let grossPay = worked / 3600.0 * hourlyRate
        let netPay = grossPay * learnedTakeHomeRatio
        let elapsedMinutes = max(Int(ceil(worked / 60.0)), 1)

        endLiveActivity(elapsedMinutes: elapsedMinutes, estimatedPay: grossPay)
        saveShiftEntry(started: started, ended: now, workedMinutes: elapsedMinutes, breakSeconds: totalBreakSeconds)

        defaults.set(0.0, forKey: "workClockInTimestamp")
        defaults.set(0.0, forKey: "liveShiftBreakStartTimestamp")
        defaults.set(0.0, forKey: "liveShiftTotalBreakSeconds")
        defaults.set(false, forKey: "workShiftWasAutoStarted")
        syncWidgetSnapshot()

        LifeEventStore.shared.record(.work, subtype: "clock_out", title: "Clocked out — \(elapsedMinutes / 60)h \(elapsedMinutes % 60)m")
        // Real work levels the player up — the same XP that orbs and discoveries feed. Base for
        // showing up, scaled by hours, capped so marathon shifts don't distort the curve.
        let shiftXP = min(40 + Int(worked / 3600.0 * 10), 120)
        Task { @MainActor in
            _ = XPStore.shared.award(amount: shiftXP, reason: "Shift worked", sourceCategory: .work, sourceSubtype: "clock_out")
        }

        // Picks the next-next scheduled shift back up now that this one's done, if it's within the
        // countdown's lead time.
        Task { await NextShiftCountdownManager.shared.reconcile() }

        return ClockOutSummary(startDate: started, clockedOutDate: now, workedSeconds: worked, breakSeconds: totalBreakSeconds, grossPay: grossPay, netPay: netPay)
    }

    private func saveShiftEntry(started: Date, ended: Date, workedMinutes: Int, breakSeconds: TimeInterval) {
        let breakMinutes = max(Int(ceil(breakSeconds / 60.0)), 0)
        let range = "\(started.formatted(date: .omitted, time: .shortened)) – \(ended.formatted(date: .omitted, time: .shortened))"
        let note = [
            "SHIFT_RANGE:\(range)",
            breakMinutes > 0 ? "UNPAID_BREAK:\(breakMinutes)m" : nil,
            breakMinutes > 0 ? "Live shift timer • Break: \(breakMinutes)m" : "Live shift timer",
        ].compactMap { $0 }.joined(separator: "\n")
        var entries = defaults.data(forKey: "workHourEntries")
            .flatMap { try? JSONDecoder().decode([WorkHourEntry].self, from: $0) } ?? []
        entries.insert(WorkHourEntry(date: started, hours: workedMinutes / 60, minutes: workedMinutes % 60, note: note), at: 0)
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: "workHourEntries")
        }
    }

    private func scheduleShiftEndingReminder(for plannedEnd: Date) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let fireDate = plannedEnd.addingTimeInterval(-15 * 60)
            let interval = fireDate.timeIntervalSinceNow
            guard interval > 1 else { return }

            let content = UNMutableNotificationContent()
            content.title = "Shift ending soon"
            content.body = "Your planned shift ends in about 15 minutes. Finish up or extend your shift if needed."
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.categoryIdentifier = WolfNotificationCategory.alarmCategoryIdentifier

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            let request = UNNotificationRequest(identifier: "wolf.liveShift.shiftEndingSoon", content: content, trigger: trigger)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wolf.liveShift.shiftEndingSoon"])
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    print("⚠️ Failed to schedule notification \(request.identifier): \(error)")
                }
            }
        }
    }

    private func cancelAllWorkNotifications() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            "wolf.liveShift.breakReminder",
            "wolf.liveShift.shiftEndingSoon",
            "wolf.liveShift.clockOutReminder"
        ])
        WorkShiftStartReminders.cancelForCurrentShift()
    }

    /// Starts a Live Activity if none is running, or adopts one already running (started from
    /// anywhere — the manual UI flow or a background entry point) so `liveActivity` always reflects
    /// the real, single, currently-running Activity rather than each caller tracking its own.
    #if canImport(ActivityKit) && !os(macOS)
    @discardableResult
    func startLiveActivityIfNeeded(
        shiftName: String, hourlyRate: Int, startDate: Date, initialState: WolfWorkActivityAttributes.ContentState
    ) -> Activity<WolfWorkActivityAttributes>? {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return liveActivity }
        if liveActivity == nil, let existing = Activity<WolfWorkActivityAttributes>.activities.first {
            liveActivity = existing
        }
        guard liveActivity == nil else { return liveActivity }

        let attributes = WolfWorkActivityAttributes(shiftName: shiftName, hourlyRate: hourlyRate, startDate: startDate)
        liveActivity = try? Activity.request(attributes: attributes, content: .init(state: initialState, staleDate: nil))
        return liveActivity
    }

    /// Pushes fresh content to the running Activity — the periodic refresh path that neither
    /// `startLiveActivityIfNeeded` nor `endLiveActivity` cover, so a shift started here (a
    /// notification action, a CoreLocation arrival) actually keeps its Lock Screen/Dynamic Island
    /// content current instead of freezing at its initial state until someone ends it.
    func updateLiveActivity(_ state: WolfWorkActivityAttributes.ContentState) {
        guard let liveActivity else { return }
        Task {
            await liveActivity.update(.init(state: state, staleDate: nil))
        }
    }

    func endLiveActivity(elapsedMinutes: Int, estimatedPay: Double) {
        guard let activity = liveActivity ?? Activity<WolfWorkActivityAttributes>.activities.first else { return }
        liveActivity = nil
        let finalState = WolfWorkActivityAttributes.ContentState(
            elapsedMinutes: elapsedMinutes,
            estimatedPay: estimatedPay,
            status: "Complete",
            shiftEndDate: Date()
        )
        Task {
            await activity.end(.init(state: finalState, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(10)))
        }
    }

    #else
    @discardableResult
    func startLiveActivityIfNeeded(shiftName: String, hourlyRate: Int, startDate: Date,
                                  initialState: WolfWorkActivityAttributes.ContentState) -> WolfWorkActivityAttributes.ContentState {
        liveShiftPresentation = initialState
        return initialState
    }
    func updateLiveActivity(_ state: WolfWorkActivityAttributes.ContentState) { liveShiftPresentation = state }
    func endLiveActivity(elapsedMinutes: Int, estimatedPay: Double) { liveShiftPresentation = nil }
    #endif

    func syncWidgetSnapshot() {
        let now = Date()
        let entriesData = defaults.data(forKey: "workHourEntries") ?? Data()
        let entries = (try? JSONDecoder().decode([WorkHourEntry].self, from: entriesData)) ?? []
        let calendar = Calendar.current
        let todayMinutes = entries.filter { calendar.isDateInToday($0.date) }.reduce(0) { $0 + $1.totalMinutes }
        let activeShiftMinutes = isClockedIn ? max(Int(now.timeIntervalSince(clockedInStartDate ?? now)) / 60, 0) : 0
        let todayPay = Double(todayMinutes + activeShiftMinutes) / 60.0 * hourlyRate

        for store in [WolfAppGroup.defaults, UserDefaults.standard] {
            store.set(todayPay, forKey: "todayEstimatedPay")
            store.set(isClockedIn, forKey: "isClockedIn")
            store.set(shiftEndDate.timeIntervalSince1970, forKey: "liveShiftEndTimestamp")
            store.set(todayMinutes + activeShiftMinutes, forKey: "todayWorkMinutes")
        }
        WolfAppGroup.defaults.set(defaults.double(forKey: "workClockInTimestamp"), forKey: "workClockInTimestamp")
        WolfAppGroup.defaults.set(defaults.string(forKey: "workHourlyRateText") ?? "", forKey: "workHourlyRateText")
        WidgetCenter.shared.reloadAllTimelines()
    }
}

enum WorkShiftStartReminders {
    static let prefix = "wolf.shift.startReminder."

    static func cancelForCurrentShift(now: Date = Date()) {
        let limit = now.addingTimeInterval(3 * 60 * 60).timeIntervalSince1970
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { id in
                guard id.hasPrefix(prefix), let stamp = id.split(separator: ".").last.flatMap({ Double($0) }) else { return false }
                return stamp <= limit
            }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
    }
}
