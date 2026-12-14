import Foundation
import SwiftUI
import PhotosUI
#if canImport(HealthKit) && !os(macOS)
import HealthKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import UserNotifications
import WidgetKit
import CoreText
import UniformTypeIdentifiers
#if canImport(ActivityKit) && !os(macOS)
import ActivityKit
#elseif canImport(AppKit)
import AppKit
#endif
import CoreTransferable

extension WorkHoursPanel {
    func liveShiftMilestoneText(progress: Double, timeLeft: TimeInterval) -> String? {
        guard isClockedIn else { return nil }
        if timeLeft <= 0 { return "Target reached" }
        if progress >= 0.99 { return "Final seconds" }
        if progress >= 0.75 { return "Three quarters done" }
        if progress >= 0.50 { return "Halfway there" }
        if progress >= 0.25 { return "Quarter complete" }
        return nil
    }
    func liveShiftCheckpointText(timeLeft: TimeInterval, progress: Double) -> String {
        guard isClockedIn else { return "Clock in to start tracking" }
        if isLiveShiftOnBreak { return "Break active" }
        if timeLeft <= 0 { return "Target reached" }
        if timeLeft <= 900 { return "Final stretch" }
        if timeLeft <= 1800 { return "Under 30 minutes left" }
        if timeLeft <= 3600 { return "Under 1 hour left" }
        if progress >= 0.75 { return "Past the hard part" }
        if progress >= 0.50 { return "Halfway rhythm" }
        if progress >= 0.25 { return "Quarter done" }
        return "Just getting started"
    }

    func liveShiftNextMilestoneText(progress: Double) -> String {
        guard isClockedIn else { return "Set your end time" }
        if progress < 0.25 { return "Next: 25%" }
        if progress < 0.50 { return "Next: halfway" }
        if progress < 0.75 { return "Next: 75%" }
        if progress < 1.0 { return "Next: clock out" }
        return "Ready to save"
    }

    func liveShiftPaceText(worked: TimeInterval, timeLeft: TimeInterval) -> String {
        guard isClockedIn else { return "--" }
        if worked < 3600 { return "First hour" }
        if timeLeft <= 1800 { return "Almost done" }
        return isLiveShiftOnBreak ? "Paused" : "Steady"
    }

    @ViewBuilder
    func workInfoRow(_ title: String, _ value: String, detail: String? = nil) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(scaledFont(13, weight: .regular))
                    .foregroundColor(theme.secondaryText(0.64))

                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(scaledFont(11, weight: .regular))
                        .foregroundColor(theme.accent.opacity(0.72))
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(value)
                .font(scaledFont(16, weight: .regular))
                .foregroundColor(theme.main)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    func payrollMiniCard(_ title: String, _ value: String, detail: String) -> some View {
        VStack(alignment: .center, spacing: 6) {
            Text(title.uppercased())
                .font(scaledFont(10, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.82))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .center)

            Text(value)
                .font(scaledFont(18, weight: .regular))
                .foregroundColor(theme.main)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .frame(maxWidth: .infinity, alignment: .center)

            Text(detail)
                .font(scaledFont(10, weight: .regular))
                .foregroundColor(theme.secondaryText(0.56))
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, minHeight: 102, alignment: .center)
        .aspectRatio(1.0, contentMode: .fit)
        .padding(9)
        .background(theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    @ViewBuilder
    func payrollChecklistRow(_ isComplete: Bool, _ title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isComplete ? "checkmark.circle.fill" : "circle")
                .font(adaptiveFont(13, weight: .regular, theme: theme))
                .foregroundColor(isComplete ? .green : theme.accent.opacity(0.55))

            Text(title)
                .font(adaptiveFont(11, weight: .regular, theme: theme))
                .foregroundColor(theme.secondaryText(0.70))

            Spacer(minLength: 0)
        }
    }
    @ViewBuilder
    func workSummaryCard(_ title: String, minutes: Int, grossPay: Double, detail: String? = nil, big: Bool = false) -> some View {
        VStack(alignment: .center, spacing: 5) {
            Text(title.uppercased())
                .font(scaledFont(11, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.82))
                .tracking(0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .center)

            Text(detail ?? " ")
                .font(scaledFont(11, weight: .regular))
                .foregroundColor(theme.secondaryText(0.50))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .center)

            Text(timeText(minutes))
                .font(scaledFont(big ? 30 : 17, weight: big ? .semibold : .regular))
                .foregroundColor(theme.main)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .frame(maxWidth: .infinity, alignment: .center)

            Text(title.lowercased().contains("today") && isClockedIn ? moneyText(liveNetPayToday) : estimatedNetPayText(for: grossPay))
                .font(scaledFont(big ? 30 : 19, weight: .bold))
                .foregroundColor(theme.main)
                .lineLimit(1)
                .minimumScaleFactor(0.62)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.12))
                .clipShape(Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
            Text("Gross \(title.lowercased().contains("today") && isClockedIn ? moneyText(liveGrossPayToday) : moneyText(grossPay))")
                .font(scaledFont(11, weight: .regular))
                .foregroundColor(theme.secondaryText(0.56))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, minHeight: 102, alignment: .center)
        .padding(.vertical, 7)
        .padding(.horizontal, 9)
        .background(theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    
    var calculatedShiftMinutes: Int {
        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: startTime)
        let endParts = calendar.dateComponents([.hour, .minute], from: endTime)
        let startTotal = (startParts.hour ?? 0) * 60 + (startParts.minute ?? 0)
        let endTotal = (endParts.hour ?? 0) * 60 + (endParts.minute ?? 0)
        let rawMinutes = endTotal >= startTotal ? endTotal - startTotal : (24 * 60 - startTotal) + endTotal
        let breakMinutes = subtractThirtyMinuteBreak && rawMinutes > 5 * 60 ? manualBreakMinutes : 0
        return max(rawMinutes - breakMinutes, 0)
    }

    var calculatedShiftText: String {
        timeText(calculatedShiftMinutes)
    }

    func timeText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let mins = minutes % 60
        return mins == 0 ? "\(hours)h" : "\(hours)h \(mins)m"
    }

    func shortDateText(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    func weekdayText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide))
    }

    func shortWeekdayText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated))
    }

    func shiftRangeText(start: Date, end: Date) -> String {
        "\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
    }

    func fallbackShiftRange(for entry: WorkHourEntry) -> String? {
        let calendar = Calendar.current
        let timeParts = calendar.dateComponents([.hour, .minute], from: entry.date)
        let savedHour = timeParts.hour ?? 0
        let savedMinute = timeParts.minute ?? 0
        guard savedHour != 0 || savedMinute != 0 else { return nil }
        let endDate = calendar.date(byAdding: .minute, value: entry.totalMinutes, to: entry.date) ?? entry.date
        return shiftRangeText(start: entry.date, end: endDate)
    }

    func displayedShiftRange(for entry: WorkHourEntry) -> String? {
        storedShiftRange(from: entry.note) ?? fallbackShiftRange(for: entry)
    }

    /// Real start/end `Date`s for an entry, parsed from its embedded `SHIFT_RANGE:` note (same
    /// "h:mm AM/PM – h:mm AM/PM" format `NextShiftCountdownManager` reads independently) — nil for
    /// entries with no parseable range, e.g. an old manual hours correction with no time-of-day at all.
    /// Handles an overnight shift the same way `NextShiftCountdownManager` does: if the parsed end
    /// clock-time is earlier than the start, it's actually the next day.
    func plannedTimes(for entry: WorkHourEntry) -> (start: Date, end: Date)? {
        guard let rangeString = storedShiftRange(from: entry.note) else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short

        let parts = rangeString.components(separatedBy: "–")
        guard parts.count == 2,
              let startTimeOnly = formatter.date(from: parts[0].trimmingCharacters(in: .whitespaces)),
              let endTimeOnly = formatter.date(from: parts[1].trimmingCharacters(in: .whitespaces))
        else { return nil }

        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: startTimeOnly)
        let endParts = calendar.dateComponents([.hour, .minute], from: endTimeOnly)
        guard let start = calendar.date(bySettingHour: startParts.hour ?? 0, minute: startParts.minute ?? 0, second: 0, of: entry.date),
              var end = calendar.date(bySettingHour: endParts.hour ?? 0, minute: endParts.minute ?? 0, second: 0, of: entry.date)
        else { return nil }
        if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }
        return (start, end)
    }

    /// What "Today" should actually count an entry as, right now: nothing before its shift has started,
    /// only the elapsed portion while it's running, and the full amount only once it's genuinely over.
    /// Applies to every kind of entry uniformly — manual "Add Shift", OCR import, and a completed live
    /// clock-out all carry the same embedded `SHIFT_RANGE` — since a shift already in the past always
    /// satisfies `now >= end`, this never changes the value for historical entries, only for ones that
    /// haven't happened yet. Entries with no parseable range (no time-of-day at all) always count in
    /// full, since there's no way to tell whether they're "future."
    func effectivePaidMinutes(for entry: WorkHourEntry, now: Date) -> Int {
        let full = paidMinutes(for: entry)
        guard let (start, end) = plannedTimes(for: entry) else { return full }
        if now < start { return 0 }
        if now >= end { return full }
        let elapsedFraction = now.timeIntervalSince(start) / end.timeIntervalSince(start)
        return Int(Double(full) * max(min(elapsedFraction, 1), 0))
    }

    /// The soonest not-yet-started shift Wolf knows about, from either source — an OCR-imported
    /// schedule (`ScheduledShiftStore`, what `AutomaticClockInEngine`/`NextShiftCountdownManager` also
    /// read) or a manually added one (`entries`, via the same `SHIFT_RANGE` note every "Add Shift" or
    /// completed live shift carries). This is the one property the "next shift" sentence above Clock In
    /// and the top-of-panel banner both read, so they can never disagree with each other.
    var nextScheduledShift: (start: Date, end: Date)? {
        let now = Date()
        let fromScheduledImport = ScheduledShiftStore.shared.nextUpcomingShift(after: now, jobID: jobID)
            .map { (start: $0.plannedStart, end: $0.plannedEnd) }
        let fromManualEntries = entries
            .compactMap { entry -> (start: Date, end: Date)? in
                guard let (start, end) = plannedTimes(for: entry), start > now else { return nil }
                return (start, end)
            }
            .min { $0.start < $1.start }

        return [fromScheduledImport, fromManualEntries]
            .compactMap { $0 }
            .min { $0.start < $1.start }
    }

    /// "in 42 minutes" / "in 3 hours" / "in 2 days" — coarse, human-scale phrasing rather than an exact
    /// minute count once we're more than a couple hours out, matching how a person would actually say it.
    func relativeCountdownText(until date: Date, from now: Date = Date()) -> String {
        let seconds = max(date.timeIntervalSince(now), 0)
        if seconds < 60 { return "less than a minute" }
        if seconds < 3600 {
            let minutes = Int(seconds / 60)
            return "\(minutes) minute\(minutes == 1 ? "" : "s")"
        }
        if seconds < 86400 {
            let hours = Int(seconds / 3600)
            let minutes = Int((seconds.truncatingRemainder(dividingBy: 3600)) / 60)
            if minutes == 0 { return "\(hours) hour\(hours == 1 ? "" : "s")" }
            return "\(hours)h \(minutes)m"
        }
        let days = Int(seconds / 86400)
        return "\(days) day\(days == 1 ? "" : "s")"
    }

    /// "38h 24m 08s" — a REAL ticking countdown (total hours, never "2 days") for the
    /// top-of-panel next-shift banner, which re-renders every second via its TimelineView.
    func preciseCountdownText(until date: Date, from now: Date = Date()) -> String {
        let seconds = max(Int(date.timeIntervalSince(now)), 0)
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 { return String(format: "%dh %02dm %02ds", hours, minutes, secs) }
        if minutes > 0 { return String(format: "%dm %02ds", minutes, secs) }
        return "\(secs)s"
    }

    /// "today at 8:30 AM" / "tomorrow at 9:00 AM" / "Thursday at 9:00 AM" — the day-relative phrasing
    /// used by both the Clock In sentence and the top-of-panel banner.
    func relativeDayAndTimeText(for date: Date) -> String {
        let calendar = Calendar.current
        let timeText = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return "today at \(timeText)" }
        if calendar.isDateInTomorrow(date) { return "tomorrow at \(timeText)" }
        return "\(date.formatted(.dateTime.weekday(.wide))) at \(timeText)"
    }

    func toggleEditingShift(_ entry: WorkHourEntry) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        beginEditingShift(entry)
    }

    func beginEditingShift(_ entry: WorkHourEntry) {
        isEditingShiftForm = true
        editingShiftEntry = entry
        showWorkShiftDetails = true

        dateInput = entry.date
        hoursInput = String(entry.hours)
        minutesInput = String(entry.minutes)
        let cleanNote = cleanWorkNote(entry.note) ?? ""
        noteInput = cleanNote

        if let savedRange = storedShiftRange(from: entry.note) {
            let parts = savedRange.components(separatedBy: "–")
            if parts.count == 2 {
                let formatter = DateFormatter()
                formatter.dateStyle = .none
                formatter.timeStyle = .short
                if let parsedStart = formatter.date(from: parts[0].trimmingCharacters(in: .whitespacesAndNewlines)),
                   let parsedEnd = formatter.date(from: parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let calendar = Calendar.current
                    let startParts = calendar.dateComponents([.hour, .minute], from: parsedStart)
                    let endParts = calendar.dateComponents([.hour, .minute], from: parsedEnd)
                    startTime = calendar.date(bySettingHour: startParts.hour ?? 7, minute: startParts.minute ?? 0, second: 0, of: entry.date) ?? entry.date
                    endTime = calendar.date(bySettingHour: endParts.hour ?? 14, minute: endParts.minute ?? 0, second: 0, of: entry.date) ?? entry.date
                }
            }
        } else if fallbackShiftRange(for: entry) != nil {
            startTime = entry.date
            endTime = Calendar.current.date(byAdding: .minute, value: entry.totalMinutes, to: entry.date) ?? entry.date
        } else {
            startTime = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: entry.date) ?? entry.date
            endTime = Calendar.current.date(byAdding: .minute, value: entry.totalMinutes, to: startTime) ?? startTime
        }
        
        if let savedBreakRange = storedBreakRange(from: entry.note) {
            let parts = savedBreakRange.components(separatedBy: "–")
            if parts.count == 2 {
                let formatter = DateFormatter()
                formatter.dateStyle = .none
                formatter.timeStyle = .short

                if let parsedBreakStart = formatter.date(from: parts[0].trimmingCharacters(in: .whitespacesAndNewlines)),
                   let parsedBreakEnd = formatter.date(from: parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let calendar = Calendar.current
                    let startParts = calendar.dateComponents([.hour, .minute], from: parsedBreakStart)
                    let endParts = calendar.dateComponents([.hour, .minute], from: parsedBreakEnd)

                    breakStartTime = calendar.date(bySettingHour: startParts.hour ?? 0, minute: startParts.minute ?? 0, second: 0, of: entry.date) ?? startTime
                    breakEndTime = calendar.date(bySettingHour: endParts.hour ?? 0, minute: endParts.minute ?? 0, second: 0, of: entry.date) ?? breakStartTime
                    manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                }
            }
        } else {
            breakStartTime = startTime
            breakEndTime = startTime
            manualBreakMinutes = 30
        }
    }

    func resetShiftFormMode() {
        isEditingShiftForm = false
        editingShiftEntry = nil
    }

    func resetShiftFormInputs() {
        resetShiftFormMode()

        let now = Date()
        dateInput = now
        startTime = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: now) ?? now
        endTime = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: now) ?? now
        breakStartTime = startTime
        breakEndTime = startTime
        showLiveShiftEditor = false
        manualBreakMinutes = 30

        hoursInput = ""
        minutesInput = ""
        noteInput = ""
        subtractThirtyMinuteBreak = true
    }

    func startNewShiftForm() {
        resetShiftFormMode()
        let now = Date()
        dateInput = now
        startTime = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: now) ?? now
        endTime = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: now) ?? now
        noteInput = ""
        hoursInput = ""
        minutesInput = ""
        showWorkShiftDetails = true
    }

    func storedShiftRange(from note: String?) -> String? {
        guard let note else { return nil }
        let pieces = note.components(separatedBy: "\n")
        guard let rangeLine = pieces.first(where: { $0.localizedCaseInsensitiveContains("SHIFT_RANGE:") }) else { return nil }
        let cleanedRange = rangeLine
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "SHIFT_RANGE:", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanedRange.isEmpty ? nil : cleanedRange
    }

    func storedBreakRange(from note: String?) -> String? {
        guard let note else { return nil }
        let pieces = note.components(separatedBy: "\n")
        guard let rangeLine = pieces.first(where: { $0.localizedCaseInsensitiveContains("BREAK_RANGE:") }) else { return nil }
        let cleanedRange = rangeLine
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "BREAK_RANGE:", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanedRange.isEmpty ? nil : cleanedRange
    }

    func cleanWorkNote(_ note: String?) -> String? {
        guard let note else { return nil }
        let pieces = note.components(separatedBy: "\n")
        let cleaned = pieces
            .filter { !$0.localizedCaseInsensitiveContains("SHIFT_RANGE:") }
            .filter { !$0.localizedCaseInsensitiveContains("BREAK_RANGE:") }
            .filter { !$0.localizedCaseInsensitiveContains("UNPAID_BREAK:") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    var lastSevenDaysMinutes: Int {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        guard let startDate = calendar.date(byAdding: .day, value: -6, to: todayStart) else { return weekMinutes }
        return entries
            .filter { entry in
                let entryDay = calendar.startOfDay(for: entry.date)
                return entryDay >= startDate && entryDay <= todayStart
            }
            .reduce(0) { $0 + $1.totalMinutes }
    }

    var grossPayLastSevenDays: Double {
        Double(lastSevenDaysMinutes) / 60.0 * hourlyRate
    }
    /// Small text-style navigation links, not big cards — every one of these routes into a screen
    /// that already exists elsewhere (Money, Collections, Arrival Proof) rather than duplicating any
    /// of their content here.
    @ViewBuilder
    func workBottomLinksSection() -> some View {
        WolfFlowLayout(spacing: 8) {
            workBottomLink(text: "Paychecks", icon: "doc.text.image") {
                UserDefaults.standard.set("media", forKey: "collectionsHubSection")
                UserDefaults.standard.set("Paychecks", forKey: "pendingCollectionsAlbumName")
                onNavigateToSection("notes")
            }
            workBottomLink(text: "Paycheck verification", icon: "checkmark.seal") {
                withAnimation(WolfAnimation.layout) { workPaycheckExpanded = true }
            }
            workBottomLink(text: "Imported schedules", icon: "calendar") {
                UserDefaults.standard.set("media", forKey: "collectionsHubSection")
                UserDefaults.standard.set("Schedules", forKey: "pendingCollectionsAlbumName")
                onNavigateToSection("notes")
            }
            workBottomLink(text: "Arrival proof logs", icon: "location") {
                onNavigateToSection("arrivalProof")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func workBottomLink(text: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).opacity(0.6)
            }
            .foregroundColor(theme.accent.opacity(0.9))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .harvestBarPill(selected: false, tint: theme.accent)
        }
        .buttonStyle(.plain)
    }

    var filteredWorkShiftEntries: [WorkHourEntry] {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        let dateFiltered: [WorkHourEntry]

        // Two contexts, two filters (user-requested): the Shifts tab ALWAYS shows every saved
        // tile ("all", organizer hidden — see `workShiftsSection`), while Overview's Saved
        // Shifts card uses the persisted picker choice (default: last 4 entered).
        let effectiveFilter = workHubSection == "shifts" ? "all" : workShiftDateFilter

        switch effectiveFilter {
        case "recent4":
            // The last 4 shifts ENTERED (user-requested: "the last four that are saved
            // currently") — pure insertion order, newest saves first (adds insert at index 0),
            // regardless of whether their dates are past or future. Final display order still
            // comes from `sortedWorkShiftEntries`'s own sort mode.
            dateFiltered = Array(entries.prefix(4))
        case "date":
            dateFiltered = entries.filter { calendar.isDate($0.date, inSameDayAs: workShiftSearchDate) }
        case "range":
            let start = calendar.startOfDay(for: workShiftRangeStartDate)
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: workShiftRangeEndDate)) ?? workShiftRangeEndDate
            dateFiltered = entries.filter { $0.date >= start && $0.date < end }
        case "today":
            dateFiltered = entries.filter { calendar.isDateInToday($0.date) }
        case "week":
            let start = calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            dateFiltered = entries.filter { calendar.startOfDay(for: $0.date) >= start }
        case "fourteen":
            let start = calendar.date(byAdding: .day, value: -13, to: todayStart) ?? todayStart
            dateFiltered = entries.filter { calendar.startOfDay(for: $0.date) >= start }
        case "paycheck":
            if let end = calendar.date(byAdding: .day, value: -6, to: todayStart),
               let start = calendar.date(byAdding: .day, value: -13, to: end) {
                dateFiltered = entries.filter { entry in
                    let entryDay = calendar.startOfDay(for: entry.date)
                    return entryDay >= start && entryDay <= end
                }
            } else {
                dateFiltered = entries
            }
        case "month":
            let start = calendar.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart
            dateFiltered = entries.filter { calendar.startOfDay(for: $0.date) >= start }
        default:
            dateFiltered = entries
        }

        let query = workShiftSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return dateFiltered }
        return dateFiltered.filter { entry in
            (entry.note ?? "").lowercased().contains(query)
                || entry.date.formatted(date: .abbreviated, time: .omitted).lowercased().contains(query)
                || entry.date.formatted(.dateTime.weekday(.wide)).lowercased().contains(query)
        }
    }

    var sortedWorkShiftEntries: [WorkHourEntry] {
        switch workShiftSortMode {
        case "oldest":
            return filteredWorkShiftEntries.sorted { $0.date < $1.date }
        case "shortest":
            return filteredWorkShiftEntries.sorted {
                if paidMinutes(for: $0) == paidMinutes(for: $1) { return $0.date > $1.date }
                return paidMinutes(for: $0) < paidMinutes(for: $1)
            }
        case "longest":
            return filteredWorkShiftEntries.sorted {
                if paidMinutes(for: $0) == paidMinutes(for: $1) { return $0.date > $1.date }
                return paidMinutes(for: $0) > paidMinutes(for: $1)
            }
        case "weekday":
            return filteredWorkShiftEntries.sorted {
                let calendar = Calendar.current
                let lhsWeekday = calendar.component(.weekday, from: $0.date)
                let rhsWeekday = calendar.component(.weekday, from: $1.date)

                if lhsWeekday != rhsWeekday {
                    return lhsWeekday < rhsWeekday
                }

                return $0.date > $1.date
            }
        case "highestPay":
            return filteredWorkShiftEntries.sorted {
                let lhsPay = Double(paidMinutes(for: $0)) / 60.0 * hourlyRate
                let rhsPay = Double(paidMinutes(for: $1)) / 60.0 * hourlyRate

                if lhsPay != rhsPay {
                    return lhsPay > rhsPay
                }

                return $0.date > $1.date
            }
        case "lowestPay":
            return filteredWorkShiftEntries.sorted {
                let lhsPay = Double(paidMinutes(for: $0)) / 60.0 * hourlyRate
                let rhsPay = Double(paidMinutes(for: $1)) / 60.0 * hourlyRate

                if lhsPay != rhsPay {
                    return lhsPay < rhsPay
                }

                return $0.date > $1.date
            }
        default:
            return filteredWorkShiftEntries.sorted { $0.date > $1.date }
        }
    }

    var shiftsCSVExportDocument: ShiftsCSVDocument {
        var lines = ["Date,Hours,Minutes,Total Hours (decimal),Gross Pay,Note"]
        for entry in sortedWorkShiftEntries.sorted(by: { $0.date < $1.date }) {
            let totalHoursDecimal = Double(entry.totalMinutes) / 60.0
            let gross = totalHoursDecimal * hourlyRate
            let dateString = entry.date.formatted(date: .numeric, time: .omitted)
            let note = (entry.note ?? "")
                .replacingOccurrences(of: "\"", with: "'")
                .replacingOccurrences(of: "\n", with: " ")
            lines.append("\(dateString),\(entry.hours),\(entry.minutes),\(String(format: "%.2f", totalHoursDecimal)),\(String(format: "%.2f", gross)),\"\(note)\"")
        }
        return ShiftsCSVDocument(csv: lines.joined(separator: "\n"))
    }

    var workShiftSortLabel: String {
        switch workShiftSortMode {
        case "oldest":
            return "Oldest first"
        case "shortest":
            return "Shortest shift"
        case "longest":
            return "Longest shift"
        case "weekday":
            return "Day of week"
        case "highestPay":
            return "Highest pay"
        case "lowestPay":
            return "Lowest pay"
        default:
            return "Newest first"
        }
    }
    var workShiftDateFilterLabel: String {
        switch workShiftDateFilter {
        case "recent4":
            return "Last 4 Shifts"
        case "date":
            return workShiftSearchDate.formatted(date: .abbreviated, time: .omitted)
            
        case "today":
            return "Today"
        case "week":
            return "Last 7 days"
        case "fourteen":
            return "Last 14 days"
        case "paycheck":
            return "Paycheck Window"
        case "month":
            return "Last 30 days"
        case "range":
            return "\(workShiftRangeStartDate.formatted(date: .abbreviated, time: .omitted)) – \(workShiftRangeEndDate.formatted(date: .abbreviated, time: .omitted))"
            
        default:
            return "All shifts"
        }
    }

    var workShiftViewLabel: String {
        switch workShiftViewMode {
        case "list": return "List"
        case "compact": return "Compact"
        case "large": return "Large"
        case "calendar": return "Calendar"
        default: return "Tile"
        }
    }

    var workShiftViewIcon: String {
        switch workShiftViewMode {
        case "list": return "list.bullet"
        case "compact": return "text.justify"
        case "large": return "rectangle.portrait"
        case "calendar": return "calendar"
        default: return "square.grid.2x2"
        }
    }

    var workShiftOrganizerStatusText: String {
        let showingCount = sortedWorkShiftEntries.count
        let totalCount = entries.count
        let shiftWord = showingCount == 1 ? "shift" : "shifts"
        let totalMinutes = sortedWorkShiftEntries.reduce(0) { $0 + paidMinutes(for: $1) }
        let totalGross = Double(totalMinutes) / 60.0 * hourlyRate
        let averageMinutes = showingCount > 0 ? totalMinutes / showingCount : 0
        let baseText = workShiftDateFilter == "all" && workShiftSortMode == "newest"
            ? "Showing \(showingCount) \(shiftWord)"
            : "Showing \(showingCount) of \(totalCount) shifts"

        return "\(baseText) • \(timeText(totalMinutes)) • \(estimatedNetPayText(for: totalGross)) net • Avg \(timeText(averageMinutes))"
    }

    var workShiftQuickStatsText: String {
        let shifts = sortedWorkShiftEntries
        guard !shifts.isEmpty else { return "No stats for this filter yet" }

        let paid = shifts.map { paidMinutes(for: $0) }
        let averageMinutes = paid.reduce(0, +) / paid.count
        let longestMinutes = paid.max() ?? 0

        let averageGross = Double(averageMinutes) / 60.0 * hourlyRate
        let bestGross = shifts
            .map { Double(paidMinutes(for: $0)) / 60.0 * hourlyRate }
            .max() ?? 0

        return "Avg \(timeText(averageMinutes)) (\(estimatedNetPayText(for: averageGross))) • Longest \(timeText(longestMinutes)) • Best \(estimatedNetPayText(for: bestGross))"
    }

}
