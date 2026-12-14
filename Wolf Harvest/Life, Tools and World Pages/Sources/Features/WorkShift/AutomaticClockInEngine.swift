import Foundation
import UserNotifications
import CoreLocation

/// The single place that decides "should Wolf clock the user in or out automatically right now" —
/// both halves of the condition (an active scheduled shift AND physical presence at the saved
/// workplace) are combined here so `ArrivalVisitStore` (a neutral arrival/departure log) and
/// `WorkShiftStore` (clock state) don't need to know about each other's domain or about schedules at
/// all. Manual Clock In/Out always overrides: every entry point below first confirms the relevant
/// state (`!isClockedIn` before starting, `currentShiftWasAutoStarted` before ending) so a manually
/// started or manually ended shift is never touched by automation.
enum AutomaticClockInEngine {
    private static let shiftStartCheckID = "wolf.autoClockIn.shiftStartCheck"
    private static let autoClockOutGraceID = "wolf.autoClockIn.graceCheck"

    /// Per spec: "10–15 minutes" so a quick trip to the car or a nearby store doesn't end the shift,
    /// but genuinely leaving still ends it promptly.
    static let graceIntervalSeconds: TimeInterval = 13 * 60

    /// How far ahead of a shift's scheduled start an arrival still counts as "starting early" —
    /// arriving inside this window clocks the user in immediately, at the real arrival time, rather
    /// than waiting for the shift's planned start. Bounded (not unlimited) so showing up at the
    /// workplace hours before an unrelated later shift — for food, a friend, an errand — doesn't
    /// clock someone in for work they aren't there for yet; 2 hours comfortably covers a real early
    /// arrival without matching that case.
    static let earlyArrivalWindowSeconds: TimeInterval = 2 * 60 * 60

    /// Call on entering the saved `.work` region. Clocks in immediately — at the real arrival time —
    /// whenever a scheduled shift is either already active or starts within `earlyArrivalWindowSeconds`,
    /// driven by a real CoreLocation region-entry event so it fires reliably even in the background.
    /// Otherwise falls back to the existing manual-clock-in nudge notifications, and — if a shift
    /// starts further out today — schedules a best-effort wake notification at that start time.
    ///
    /// For an arrival further out than the early window (rare — showing up hours before a shift),
    /// iOS doesn't grant third-party apps silent exact-second background execution without push
    /// infrastructure, so the eventual auto clock-in runs through `reconcile()` once "now" enters the
    /// early window — the next time the app is foregrounded, which the scheduled notification nudges
    /// toward and which happens naturally often.
    static func handleWorkplaceArrival(placeName: String) {
        #if !os(macOS)
        let now = Date()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [autoClockOutGraceID])

        guard !WorkShiftStore.shared.isClockedIn else { return }

        if let shift = ScheduledShiftStore.shared.activeUnusedShift(at: now, earlyWindow: earlyArrivalWindowSeconds) {
            autoClockIn(for: shift, at: now)
            return
        }

        ArrivalProofScheduler.scheduleClockInPrompts(placeName: placeName)

        if let upcoming = nextUpcomingUnusedShift(after: now), upcoming.plannedStart.timeIntervalSince(now) < 12 * 3600 {
            scheduleShiftStartCheck(at: upcoming.plannedStart, placeName: placeName)
        }
        #endif
    }

    /// Call on leaving the saved `.work` region. Only arms the auto-clock-out grace period if the
    /// currently active shift was itself auto-started — a shift the user started by tapping Clock In
    /// is never auto-ended, no matter how long they're away.
    static func handleWorkplaceDeparture() {
        #if !os(macOS)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [shiftStartCheckID])
        guard WorkShiftStore.shared.isClockedIn, WorkShiftStore.shared.currentShiftWasAutoStarted else { return }
        scheduleGraceCheck()
        #endif
    }

    /// Self-healing catch-all — call whenever the app becomes active (cold launch, foreground
    /// resume). Deliberately data-driven, not timer-driven: it re-derives "how long has the user been
    /// gone" from `ArrivalVisitStore`'s own arrival/departure timestamps rather than trusting an
    /// in-memory timer to have survived backgrounding, so it stays correct no matter how long the app
    /// was suspended.
    static func reconcile() {
        #if !os(macOS)
        let now = Date()
        guard let workplace = MeaningfulPlaceStore.shared.places.first(where: { $0.category == .work }) else { return }

        if !WorkShiftStore.shared.isClockedIn,
           ScheduledShiftStore.shared.activeUnusedShift(at: now, earlyWindow: earlyArrivalWindowSeconds) != nil {
            confirmPresenceAndClockInIfNeeded(workplace: workplace)
        }

        guard WorkShiftStore.shared.isClockedIn, WorkShiftStore.shared.currentShiftWasAutoStarted else { return }

        if !ScheduledShiftStore.shared.shifts.contains(where: { $0.containsNow(now, earlyWindow: earlyArrivalWindowSeconds) }) {
            WorkShiftStore.shared.clockOut(at: now)
            return
        }

        if !isCurrentlyAtWorkplace(workplace.id),
           let departedAt = mostRecentDeparture(for: workplace.id),
           now.timeIntervalSince(departedAt) >= graceIntervalSeconds {
            WorkShiftStore.shared.clockOut(at: now)
        }
        #endif
    }

    // MARK: - Private

    private static func autoClockIn(for shift: ScheduledShift, at date: Date) {
        // Set BEFORE clockIn(): WorkShiftStore.clockIn only fills in a generic fallback end time
        // (5:30pm / +8h) when nothing valid is already saved for today — pre-seeding the real
        // scheduled end here means the Live Activity, "time left" countdown, and the shift-ended
        // auto clock-out check all agree with the actual schedule instead of an arbitrary default.
        UserDefaults.standard.set(shift.plannedEnd.timeIntervalSince1970, forKey: "liveShiftEndTimestamp")
        guard WorkShiftStore.shared.clockIn(at: date, source: "auto_arrival") else { return }
        ScheduledShiftStore.shared.markAutoClockInUsed(shift.id)
    }

    private static func isCurrentlyAtWorkplace(_ placeID: UUID) -> Bool {
        ArrivalVisitStore.shared.visits.contains { $0.placeID == placeID && $0.isOpen }
    }

    /// `ArrivalVisitStore`'s open-visit state depends entirely on CoreLocation actually delivering a
    /// `didEnterRegion` event — a real, documented gap: region monitoring only fires on an *actual
    /// boundary crossing*, so if monitoring is (re)started while the device is already physically
    /// inside the region (e.g. the app being relaunched after an overnight background kill, which is
    /// common), no entry event is ever delivered for that visit, and `isCurrentlyAtWorkplace` stays
    /// `false` indefinitely even while genuinely at work. `LocationIntelligenceService`'s
    /// `didDetermineState` handling is the primary defense against this (catches it the moment
    /// monitoring restarts); this is the second layer, run every time the app becomes active with an
    /// eligible unused shift and no clock-in yet — an independent, one-shot GPS fix that doesn't
    /// depend on the region-entry pipeline at all.
    private static func confirmPresenceAndClockInIfNeeded(workplace: MeaningfulPlace) {
        guard !isCurrentlyAtWorkplace(workplace.id) else {
            // An open visit already exists — arrival WAS recorded, just no eligible shift was found
            // that time (e.g. arrived slightly before the early-arrival window opened). Re-check now.
            if let shift = ScheduledShiftStore.shared.activeUnusedShift(at: Date(), earlyWindow: earlyArrivalWindowSeconds) {
                autoClockIn(for: shift, at: Date())
            }
            return
        }

        LocationIntelligenceService.shared.captureCurrentLocation { location in
            guard let location else { return }
            let workplaceLocation = CLLocation(latitude: workplace.latitude, longitude: workplace.longitude)
            guard location.distance(from: workplaceLocation) <= workplace.radiusMeters else { return }
            // Routes through the real recordEntry path (not a separate clock-in call) so this stays
            // the single source of truth for "arrived at work" — logs the visit, fires the same
            // Great Sage moment, and calls back into `handleWorkplaceArrival` exactly as a real
            // CoreLocation event would have.
            ArrivalVisitStore.shared.recordEntry(regionID: workplace.id.uuidString)
        }
    }

    private static func mostRecentDeparture(for placeID: UUID) -> Date? {
        ArrivalVisitStore.shared.visits(forPlaceID: placeID).first?.departureDate
    }

    private static func nextUpcomingUnusedShift(after now: Date) -> ScheduledShift? {
        ScheduledShiftStore.shared.shifts
            .filter { !$0.autoClockInUsed && $0.plannedStart > now }
            .min { $0.plannedStart < $1.plannedStart }
    }

    private static func scheduleShiftStartCheck(at date: Date, placeName: String) {
        let interval = date.timeIntervalSinceNow
        guard interval > 1 else { return }
        schedule(
            id: shiftStartCheckID, after: interval,
            title: "Shift starting",
            body: "Your scheduled shift at \(placeName) is starting — open Wolf to confirm you're clocked in."
        )
    }

    private static func scheduleGraceCheck() {
        schedule(
            id: autoClockOutGraceID, after: graceIntervalSeconds,
            title: "Still at work?",
            body: "You left your workplace a few minutes ago. Open Wolf if you're back — otherwise your shift wraps up automatically."
        )
    }

    private static func schedule(id: String, after seconds: TimeInterval, title: String, body: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.categoryIdentifier = WolfNotificationCategory.clockInPromptCategoryIdentifier

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    print("⚠️ Failed to schedule notification \(request.identifier): \(error)")
                }
            }
        }
    }
}
