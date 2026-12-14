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

/// The employee's real PAY PERIOD — the exact dates a paycheck covers — as distinct from the
/// rolling "Paycheck Window" (a sliding N-day stat window ending today). The two are NOT the same
/// thing: the pay period is anchored to the employer's actual payroll calendar, read off the most
/// recently confirmed pay stub, and only moves forward in whole-period steps.
struct WolfPayPeriod {
    let start: Date
    let end: Date
    /// The projected pay date for this period — the last confirmed pay delay (pay date minus
    /// period end) carried forward. `nil` when no pay date has ever been confirmed.
    let estimatedPayDate: Date?
    /// `true` when `start`/`end` are exactly what an imported (or manually verified) paycheck
    /// said; `false` when they were rolled forward from the last confirmed period and are
    /// therefore ESTIMATES until the next paycheck confirms them.
    let isConfirmed: Bool
}

/// Rolls the newest confirmed paycheck's period forward to the one containing today.
///
///   period length      = confirmed end − confirmed start + 1 day
///   next period start  = previous period end + 1 day
///   next period end    = next start + length − 1 day
///   pay delay          = confirmed pay date − confirmed period end
///   estimated pay date = period end + pay delay
///
/// Anchor storage is the same trio `PaycheckPanel.learnFromCurrentPaycheck()` writes on every
/// verified import — so importing a newer paycheck with different dates automatically re-anchors
/// everything here, no separate recalculation step.
enum WolfPayPeriodClock {
    static func currentPeriod(now: Date = Date(), in defaults: UserDefaults = .standard) -> WolfPayPeriod? {
        let startStamp = defaults.double(forKey: "workLastStubPayPeriodStart")
        let endStamp = defaults.double(forKey: "workLastStubPayPeriodEnd")
        guard startStamp > 0, endStamp > 0 else { return nil }
        let payStamp = defaults.double(forKey: "workLastStubDepositDate")
        return projectedPeriod(
            anchorStart: Date(timeIntervalSince1970: startStamp),
            anchorEnd: Date(timeIntervalSince1970: endStamp),
            payDate: payStamp > 0 ? Date(timeIntervalSince1970: payStamp) : nil,
            now: now
        )
    }

    /// The same math from explicit dates — used by `currentPeriod` and by the manual pay-period
    /// editor's live preview ("if my stub says X–Y paid Z, what's my current period?").
    static func projectedPeriod(anchorStart: Date, anchorEnd: Date, payDate: Date?, now: Date = Date()) -> WolfPayPeriod? {
        let calendar = Calendar.current
        var start = calendar.startOfDay(for: anchorStart)
        var end = calendar.startOfDay(for: anchorEnd)
        guard end >= start else { return nil }
        let lengthDays = (calendar.dateComponents([.day], from: start, to: end).day ?? 13) + 1

        // Pay delay in days, normalized into one period length: the stored deposit date can be a
        // rolled-forward "next payday" from an older code path (whole cycles past the anchor end),
        // and modulo folds that back to the true few-day delay either way.
        var payDelayDays: Int?
        if let payDate {
            let pay = calendar.startOfDay(for: payDate)
            if let rawDelay = calendar.dateComponents([.day], from: end, to: pay).day, rawDelay >= 0 {
                payDelayDays = rawDelay % max(lengthDays, 1)
            }
        }

        // Roll whole periods until the one containing today. Bounded: ~400 iterations covers a
        // decade of weekly periods; a stale anchor never spins unbounded.
        let today = calendar.startOfDay(for: now)
        var isConfirmed = true
        var iterations = 0
        while end < today && iterations < 400 {
            guard let nextStart = calendar.date(byAdding: .day, value: 1, to: end),
                  let nextEnd = calendar.date(byAdding: .day, value: lengthDays - 1, to: nextStart)
            else { break }
            start = nextStart
            end = nextEnd
            isConfirmed = false
            iterations += 1
        }

        let estimatedPayDate = payDelayDays.flatMap { calendar.date(byAdding: .day, value: $0, to: end) }
        return WolfPayPeriod(start: start, end: end, estimatedPayDate: estimatedPayDate, isConfirmed: isConfirmed)
    }

    /// The check that lands NEXT: usually the period that just ENDED, because its payday is
    /// still ahead (Jun 26–Jul 9 pays Jul 15 while Jul 10–23 is still collecting) — once that
    /// payday passes, the current period itself.
    static func upcomingPaycheck(now: Date = Date(), in defaults: UserDefaults = .standard) -> WolfPayPeriod? {
        upcomingPaycheck(from: currentPeriod(now: now, in: defaults), now: now)
    }

    /// Same transform from an explicit period — lets callers with their own anchor fallback
    /// (e.g. `PaycheckPanel.clockPeriod`) share this logic instead of re-deriving it.
    static func upcomingPaycheck(from period: WolfPayPeriod?, now: Date = Date()) -> WolfPayPeriod? {
        guard let period else { return nil }
        guard let payDate = period.estimatedPayDate else { return period }
        let calendar = Calendar.current
        let lengthDays = (calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 13) + 1
        let today = calendar.startOfDay(for: now)
        if let previousPay = calendar.date(byAdding: .day, value: -lengthDays, to: payDate),
           previousPay >= today,
           let previousStart = calendar.date(byAdding: .day, value: -lengthDays, to: period.start),
           let previousEnd = calendar.date(byAdding: .day, value: -lengthDays, to: period.end) {
            return WolfPayPeriod(start: previousStart, end: previousEnd, estimatedPayDate: previousPay, isConfirmed: period.isConfirmed)
        }
        return period
    }

    /// "Jun 15–28" or "Jun 29–Jul 12" — the pill-sized range label; "~" marks estimated periods.
    static func compactRangeLabel(for period: WolfPayPeriod) -> String {
        let monthDay = DateFormatter()
        monthDay.dateFormat = "MMM d"
        let dayOnly = DateFormatter()
        dayOnly.dateFormat = "d"
        let sameMonth = Calendar.current.isDate(period.start, equalTo: period.end, toGranularity: .month)
        let range = sameMonth
            ? "\(monthDay.string(from: period.start))–\(dayOnly.string(from: period.end))"
            : "\(monthDay.string(from: period.start))–\(monthDay.string(from: period.end))"
        return period.isConfirmed ? range : "~\(range)"
    }
}

/// What one of the two mini-overview boxes in the collapsed Work Overview header can show — the same
/// six windows already computed for the expanded grid's `workSummaryCard`s below, just picked one at a
/// time per box instead of always showing "Today"/"14 Days" hardcoded. `paycheckWindow` is NOT the same
/// fixed 14-day figure `workSummaryCard("Last 14 Days", ...)` shows — it's `lastPayPeriodMinutes`,
/// learned from the real pay-period dates on the most recently verified paycheck (see
/// `PaycheckPanel.learnFromCurrentPaycheck()`), so it tracks whatever window actually appears on the
/// user's own paycheck instead of assuming biweekly. `payPeriod` is different from BOTH: the actual
/// calendar pay period currently collecting shifts for the next paycheck (see `WolfPayPeriodClock`).
enum WorkOverviewPillKind: String, CaseIterable, Identifiable {
    case today, last7Days, payPeriod, nextPaycheck, paycheckWindow, previous14Days, last30Days, totalLogged
    var id: String { rawValue }

    /// The small tracked-letter-spaced label under the number, inside the box itself.
    /// (`payPeriod`'s static title is a fallback — the pill overrides it with the live date range,
    /// e.g. "JUN 15–28"; `nextPaycheck` likewise shows "PAYS JUL 15" — see `workOverviewPreviewPill`.)
    var shortTitle: String {
        switch self {
        case .today: return "TODAY"
        case .last7Days: return "7 DAYS"
        case .payPeriod: return "PAY PERIOD"
        case .nextPaycheck: return "NEXT CHECK"
        case .paycheckWindow: return "PAYCHECK"
        case .previous14Days: return "PREV 14D"
        case .last30Days: return "30 DAYS"
        case .totalLogged: return "TOTAL"
        }
    }

    /// The full-sentence option shown in the "choose what this box shows" picker. `payPeriodDays` is
    /// only used by `.paycheckWindow` — passed in rather than read from `@AppStorage` directly since
    /// this is a plain enum with no state access of its own.
    func pickerLabel(payPeriodDays: Int, in defaults: UserDefaults = .standard) -> String {
        switch self {
        case .today: return "Today"
        case .last7Days: return "Last 7 Days"
        case .payPeriod:
            if let period = WolfPayPeriodClock.currentPeriod(in: defaults) {
                return "Current Pay Period (\(WolfPayPeriodClock.compactRangeLabel(for: period))\(period.isConfirmed ? "" : ", estimated"))"
            }
            return "Current Pay Period (import a paycheck to set it)"
        case .nextPaycheck:
            if let check = WolfPayPeriodClock.upcomingPaycheck(in: defaults) {
                let payText = check.estimatedPayDate.map { ", pays \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""
                return "Next Paycheck (\(WolfPayPeriodClock.compactRangeLabel(for: check))\(payText))"
            }
            return "Next Paycheck (import a paycheck to set it)"
        case .paycheckWindow: return "Paycheck Window (\(payPeriodDays) Days)"
        case .previous14Days: return "Previous 14 Days"
        case .last30Days: return "Last 30 Days"
        case .totalLogged: return "Total Logged"
        }
    }
}

extension WorkHoursPanel {
    var workOverviewPillOneKind: WorkOverviewPillKind {
        get { WorkOverviewPillKind(rawValue: workOverviewPillOneKindRaw) ?? .today }
        nonmutating set { workOverviewPillOneKindRaw = newValue.rawValue }
    }
    var workOverviewPillTwoKind: WorkOverviewPillKind {
        get { WorkOverviewPillKind(rawValue: workOverviewPillTwoKindRaw) ?? .paycheckWindow }
        nonmutating set { workOverviewPillTwoKindRaw = newValue.rawValue }
    }

    func pillFooterLabel(for kind: WorkOverviewPillKind) -> String {
        switch kind {
        case .payPeriod:
            return WolfPayPeriodClock.currentPeriod(in: jobDefaults).map { WolfPayPeriodClock.compactRangeLabel(for: $0).uppercased() } ?? kind.shortTitle
        case .nextPaycheck:
            if let payDate = WolfPayPeriodClock.upcomingPaycheck(in: jobDefaults)?.estimatedPayDate {
                return "PAYS \(payDate.formatted(.dateTime.month(.abbreviated).day()).uppercased())"
            }
            return kind.shortTitle
        default:
            return kind.shortTitle
        }
    }

    /// Only `.today`/`.paycheckWindow` fold in `activeShiftMinutes` (the live, currently-clocked-in
    /// elapsed time) — matching the original hardcoded pills' exact behavior: the other four windows
    /// are historical/already-closed periods that don't include "right now."
    func statValues(for kind: WorkOverviewPillKind, activeShiftMinutes: Int) -> (minutes: Int, gross: Double) {
        switch kind {
        case .today:
            let minutes = todayMinutes + activeShiftMinutes
            return (minutes, Double(minutes) / 60.0 * hourlyRate)
        case .last7Days:
            return (lastSevenDaysMinutes, grossPayLastSevenDays)
        case .payPeriod:
            // Shifts inside the ACTUAL current pay period (the one collecting hours for the next
            // paycheck) — real payroll calendar dates, not a sliding window. Includes the live
            // shift: "right now" is by definition inside the current period.
            let calendar = Calendar.current
            guard let period = WolfPayPeriodClock.currentPeriod(in: jobDefaults) else {
                // No paycheck ever confirmed — fall back to the learned window so the box isn't blank.
                let minutes = lastPayPeriodMinutes + activeShiftMinutes
                return (minutes, Double(minutes) / 60.0 * hourlyRate)
            }
            let minutes = entries
                .filter { entry in
                    let day = calendar.startOfDay(for: entry.date)
                    return day >= period.start && day <= period.end
                }
                .reduce(0) { $0 + $1.totalMinutes } + activeShiftMinutes
            return (minutes, Double(minutes) / 60.0 * hourlyRate)
        case .nextPaycheck:
            // Shifts inside the window the NEXT-landing check covers (usually the period that
            // just ended). The live shift counts only if today falls inside that window.
            let calendar = Calendar.current
            guard let check = WolfPayPeriodClock.upcomingPaycheck(in: jobDefaults) else {
                let minutes = lastPayPeriodMinutes + activeShiftMinutes
                return (minutes, Double(minutes) / 60.0 * hourlyRate)
            }
            let today = calendar.startOfDay(for: Date())
            let liveMinutes = (today >= check.start && today <= check.end) ? activeShiftMinutes : 0
            let minutes = entries
                .filter { entry in
                    let day = calendar.startOfDay(for: entry.date)
                    return day >= check.start && day <= check.end
                }
                .reduce(0) { $0 + $1.totalMinutes } + liveMinutes
            return (minutes, Double(minutes) / 60.0 * hourlyRate)
        case .paycheckWindow:
            let minutes = lastPayPeriodMinutes + activeShiftMinutes
            let gross = grossPayLastPayPeriod + (Double(activeShiftMinutes) / 60.0 * hourlyRate)
            return (minutes, gross)
        case .previous14Days:
            return (previousFourteenDaysMinutes, grossPayPreviousFourteenDays)
        case .last30Days:
            return (lastThirtyDaysMinutes, grossPayLastThirtyDays)
        case .totalLogged:
            return (totalMinutes, grossPayTotal)
        }
    }
    /// The one sentence at the very top of the Work panel that answers "when is my next shift" without
    /// having to open Live Shift or dig into Saved Shifts — reads the same `nextScheduledShift` the
    /// Clock In sentence and the Live Activity countdown both use, so all three always agree.
    @ViewBuilder
    func nextShiftTopBanner() -> some View {
        if !isClockedIn, let next = nextScheduledShift {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.accent.opacity(0.85))

                    Text("A shift is scheduled for \(relativeDayAndTimeText(for: next.start)) — \(preciseCountdownText(until: next.start, from: timeline.date)) left.")
                        .font(adaptiveFont(12.5, weight: .medium, theme: theme))
                        .foregroundColor(theme.primaryText.opacity(0.88))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .background(theme.accent.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.accent.opacity(0.16), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    /// One of the two mini-overview boxes — a real bordered rectangle now (not just floating text), and
    /// its own tap target (`Button`) rather than inert content inside `workOverviewSection`'s
    /// expand/collapse `Button`. That's the actual fix, not just decoration: before this, the whole
    /// collapsed-header row (title, badge, both pills, chevron) was one single `Button`, so tapping
    /// directly on a number just toggled the overview open/closed — there was no way to tap a box
    /// specifically. Now each box sits as its own sibling in the header row (not nested inside either
    /// of the two toggle buttons), so tapping it opens `editingOverviewPillSlot`'s picker instead.
    @ViewBuilder
    func workOverviewPreviewPill(slot: Int, kind: WorkOverviewPillKind, activeShiftMinutes: Int) -> some View {
        let values = statValues(for: kind, activeShiftMinutes: activeShiftMinutes)
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            editingOverviewPillSlot = slot
        } label: {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(values.minutes / 60)h \(values.minutes % 60)m")
                    .font(wolfFont(13, weight: .regular))
                    .foregroundColor(theme.main.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                Text(estimatedNetPayText(for: values.gross))
                    .font(wolfFont(17, weight: .bold))
                    .foregroundColor(.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .layoutPriority(2)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                // The Pay Period box labels itself with the LIVE date range ("JUN 15–28",
                // "~" = estimated until a paycheck confirms it), and the Next Check box with
                // its live pay date ("PAYS JUL 15") — the whole point of those boxes.
                Text(pillFooterLabel(for: kind))
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.66))
                    .tracking(kind == .payPeriod || kind == .nextPaycheck ? 0.2 : 1.0)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            // Same `maxWidth`-not-hard-`width` reasoning as before this box got a real border — every
            // `Text` inside already flexes via `.frame(maxWidth: .infinity)` + `.lineLimit(1)` +
            // `.minimumScaleFactor`, so the box itself can still shrink under real width pressure
            // instead of forcing the whole row (and everything below it in the same VStack column)
            // wider than the screen.
            .frame(maxWidth: 98, alignment: .trailing)
            .background(theme.main.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(theme.accent.opacity(0.22), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Shared by both toggle targets below (title/badge column and the trailing chevron/rate-editor) —
    /// factored out so splitting the header into 2 buttons plus a non-button pills row (see
    /// `workOverviewSection`'s own doc comment) doesn't duplicate this logic twice.
    func toggleWorkSummary() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(WolfAnimation.standard) {
            showWorkSummary.toggle()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            onRequestScroll(showWorkSummary ? "work-overview" : "app-header")
        }
    }

    func workOverviewTitleButton() -> some View {
        Button {
            toggleWorkSummary()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Label(L("navigation.item.work_overview"), systemImage: "square.grid.2x2")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(theme.main)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(3)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(isClockedIn ? Color.red : theme.accent.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(isClockedIn ? "Clocked in" : "Clocked out")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.4)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .foregroundColor(isClockedIn ? .red : theme.accent.opacity(0.6))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((isClockedIn ? Color.red : theme.accent).opacity(0.12))
                    .clipShape(Capsule())
                    .fixedSize()
                }

                Text(showWorkSummary ? "Click to hide your hours." : "Click to show hourly rate & work hours.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.62))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func workOverviewPreviewPills() -> some View {
        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
            let activeShiftMinutes = isClockedIn ? max(Int(timeline.date.timeIntervalSince(Date(timeIntervalSince1970: workClockInTimestamp))) / 60, 0) : 0

            // "Today" sits right after the label (moved left, closer to "Overview")
            // instead of being pushed flush against the second box at the trailing edge —
            // the single Spacer between them shares out whatever room is left so both
            // columns land evenly across the row instead of bunched at one end.
            HStack(spacing: 8) {
                workOverviewPreviewPill(slot: 1, kind: workOverviewPillOneKind, activeShiftMinutes: activeShiftMinutes)
                Spacer(minLength: 8)
                workOverviewPreviewPill(slot: 2, kind: workOverviewPillTwoKind, activeShiftMinutes: activeShiftMinutes)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    func workOverviewChevronButton() -> some View {
        Button {
            toggleWorkSummary()
        } label: {
            if showWorkSummary {
                HStack(spacing: 4) {
                    Text("$")
                        .font(adaptiveFont(12, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent.opacity(0.85))

                    TextField("17", text: $hourlyRateText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .font(wolfFont(13, weight: .regular))
                        .foregroundColor(theme.main)
                        .frame(width: 46)

                    Text("/hr")
                        .font(adaptiveFont(11, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent.opacity(0.75))
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .background(theme.main.opacity(0.035))
                .overlay(
                    Capsule()
                        .stroke(theme.accent.opacity(0.12), lineWidth: 1)
                )
                .clipShape(Capsule())
            } else {
                Image(systemName: "chevron.down")
                    .font(adaptiveFont(12, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    /// The collapsed-header row used to be one single `Button` (title, badge, both mini-overview
    /// boxes, chevron all inside its label) — tapping anywhere, including directly on a box's number,
    /// just toggled the overview open/closed, with no way to interact with a box on its own. Now only
    /// the title/badge column and the trailing chevron/rate-editor are inside toggle buttons; the two
    /// boxes sit as plain siblings between them, each its own independent `Button` (see
    /// `workOverviewPreviewPill`) — tapping a box opens its picker without also toggling the section.
    @ViewBuilder
    func workOverviewSection() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    workOverviewTitleButton()
                    if !showWorkSummary { workOverviewPreviewPills() } else { Spacer() }
                    workOverviewChevronButton()
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 10) {
                        workOverviewTitleButton()
                        Spacer(minLength: 8)
                        workOverviewChevronButton()
                    }
                    if !showWorkSummary { workOverviewPreviewPills() }
                }
            }

            if showWorkSummary {
                HStack(alignment: .top, spacing: 8) {
                    workSummaryCard(payPeriodCardTitle, minutes: payPeriodCardMinutes, grossPay: Double(payPeriodCardMinutes) / 60.0 * hourlyRate, detail: payPeriodCardDetail, big: true)
                    workSummaryCard("Today", minutes: todayMinutes, grossPay: Double(todayMinutes) / 60.0 * hourlyRate)
                        .frame(maxWidth: 200)
                }
                DisclosureGroup("More periods") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        workSummaryCard("Last 7 days", minutes: lastSevenDaysMinutes, grossPay: grossPayLastSevenDays)
                        workSummaryCard("The 14 days before", minutes: previousFourteenDaysMinutes, grossPay: grossPayPreviousFourteenDays)
                        workSummaryCard("Last 30 days", minutes: lastThirtyDaysMinutes, grossPay: grossPayLastThirtyDays)
                        workSummaryCard("All shifts", minutes: totalMinutes, grossPay: grossPayTotal, detail: "\(entries.count) shifts")
                    }.padding(.top, 8)
                }.font(adaptiveFont(12, weight: .semibold, theme: theme))

                if isInOvertimeThisWeek {
                    Label(overtimeSummaryText, systemImage: "bolt.fill")
                        .font(adaptiveFont(11, weight: .bold, theme: theme))
                        .foregroundColor(.orange)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(11)
        .harvestChromeGlass(radius: 20)
        .id("work-overview")
        .confirmationDialog(
            "Show in this box",
            isPresented: Binding(
                get: { editingOverviewPillSlot != nil },
                set: { if !$0 { editingOverviewPillSlot = nil } }
            ),
            titleVisibility: .visible
        ) {
            ForEach(WorkOverviewPillKind.allCases) { kind in
                Button(kind.pickerLabel(payPeriodDays: workLearnedPayPeriodDays, in: jobDefaults)) {
                    if editingOverviewPillSlot == 1 {
                        workOverviewPillOneKind = kind
                    } else if editingOverviewPillSlot == 2 {
                        workOverviewPillTwoKind = kind
                    }
                    editingOverviewPillSlot = nil
                }
            }
            Button("Pay period dates and workplace hours in Settings…") {
                editingOverviewPillSlot = nil
                WolfHarvestSettingsDoor.open(card: .work)
            }
            Button(L("common.cancel"), role: .cancel) { editingOverviewPillSlot = nil }
        }
    }

}

/// Three date pickers straight off a pay stub → the confirmed payroll anchor everything derives
/// from (Overview's Pay Period box, the paycheck forecast, Work Insights). Shows the answer live:
/// period length, the CURRENT period, and the projected next payday — so "what even is my next
/// pay period?" gets answered right here before saving.
struct WolfPayPeriodEditorSheet: View {
    let theme: WolfTheme
    private let defaults: UserDefaults

    @Environment(\.dismiss) private var dismiss
    @State private var periodStart: Date
    @State private var periodEnd: Date
    @State private var payDate: Date

    init(theme: WolfTheme, jobID: String = WorkJobs.firstID) {
        self.theme = theme
        let defaults = WorkJobs.defaults(for: jobID)
        self.defaults = defaults
        let startStamp = defaults.double(forKey: "workLastStubPayPeriodStart")
        let endStamp = defaults.double(forKey: "workLastStubPayPeriodEnd")
        let payStamp = defaults.double(forKey: "workLastStubDepositDate")
        _periodStart = State(initialValue: startStamp > 0 ? Date(timeIntervalSince1970: startStamp) : Date())
        _periodEnd = State(initialValue: endStamp > 0 ? Date(timeIntervalSince1970: endStamp) : Date())
        _payDate = State(initialValue: payStamp > 0 ? Date(timeIntervalSince1970: payStamp) : Date())
    }

    private var preview: WolfPayPeriod? {
        WolfPayPeriodClock.projectedPeriod(anchorStart: periodStart, anchorEnd: periodEnd, payDate: payDate)
    }

    private var lengthDays: Int {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: periodStart),
                                           to: calendar.startOfDay(for: periodEnd)).day ?? 0
        return days + 1
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Pay period start", selection: $periodStart, displayedComponents: .date)
                    DatePicker("Pay period end", selection: $periodEnd, displayedComponents: .date)
                    DatePicker("Pay date (when it was paid)", selection: $payDate, displayedComponents: .date)
                } header: {
                    Text("From your most recent pay stub")
                } footer: {
                    Text("Both period dates are inclusive — a stub that says \"Jun 12 – Jun 25\" covers both days (14 days total). Every future period is projected from these three dates until the next stub confirms them.")
                }

                Section("What this works out to") {
                    if let preview {
                        LabeledContent("Period length", value: "\(lengthDays) days")
                        LabeledContent("Current pay period",
                                       value: WolfPayPeriodClock.compactRangeLabel(for: preview).replacingOccurrences(of: "~", with: ""))
                        if let nextPay = preview.estimatedPayDate {
                            LabeledContent("It pays out", value: nextPay.formatted(date: .abbreviated, time: .omitted))
                        }
                        if !preview.isConfirmed {
                            Text("Projected from your stub — the next imported paycheck re-confirms it automatically.")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text("End date must be on or after the start date.")
                            .foregroundColor(.red)
                    }
                }
            }
            .navigationTitle("Pay Period")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let calendar = Calendar.current
                        // Local start-of-day epochs — storing UTC midnights was the original
                        // off-by-one (a UTC midnight reads back as YESTERDAY evening local).
                        defaults.set(calendar.startOfDay(for: periodStart).timeIntervalSince1970,
                                     forKey: "workLastStubPayPeriodStart")
                        defaults.set(calendar.startOfDay(for: periodEnd).timeIntervalSince1970,
                                     forKey: "workLastStubPayPeriodEnd")
                        defaults.set(calendar.startOfDay(for: payDate).timeIntervalSince1970,
                                     forKey: "workLastStubDepositDate")
                        defaults.set(max(lengthDays, 1), forKey: "workLearnedPayPeriodDays")
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }
                    .disabled(preview == nil)
                }
            }
        }
    }
}

/// Business open/close hours, one row per weekday. Each day is independently on/off — a
/// workplace that closes earlier on, say, Fridays than the rest of the week just leaves the
/// other six days set and Friday set to something different, rather than forcing one shared
/// close time across the whole week. Saved hours are what let a schedule row that only says
/// "to Close" resolve to a real end time instead of a rough placeholder guess.
struct WorkplaceHoursEditorSheet: View {
    let theme: WolfTheme

    private struct DayRow: Identifiable {
        let weekday: Int
        let name: String
        var id: Int { weekday }
        var enabled: Bool
        var open: Date
        var close: Date
    }

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [DayRow]

    init(theme: WolfTheme) {
        self.theme = theme
        let hours = WorkplaceHoursStore.load()
        let calendar = Calendar.current
        let symbols = calendar.weekdaySymbols
        let defaultOpen = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
        let defaultClose = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: Date()) ?? Date()

        _rows = State(initialValue: (1...7).map { weekday in
            let day = hours.day(weekday)
            let openComponents = day?.openComponents
            let closeComponents = day?.closeComponents
            let open = openComponents.flatMap { calendar.date(bySettingHour: $0.hour, minute: $0.minute, second: 0, of: Date()) } ?? defaultOpen
            let close = closeComponents.flatMap { calendar.date(bySettingHour: $0.hour, minute: $0.minute, second: 0, of: Date()) } ?? defaultClose
            return DayRow(
                weekday: weekday,
                name: symbols[weekday - 1],
                enabled: day != nil,
                open: open,
                close: close
            )
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach($rows) { $row in
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(row.name, isOn: $row.enabled)
                            if row.enabled {
                                DatePicker("Opens", selection: $row.open, displayedComponents: .hourAndMinute)
                                DatePicker("Closes", selection: $row.close, displayedComponents: .hourAndMinute)
                            }
                        }
                        .padding(.vertical, row.enabled ? 4 : 0)
                    }
                } header: {
                    Text("Workplace Hours")
                } footer: {
                    Text("Turn on any day your workplace has fixed hours. When a schedule import says a shift ends at \"Close\" instead of a printed time, Wolf fills in the closing time you set here for that day of the week — leave a day off if it varies too much to guess.")
                }
            }
            .navigationTitle("Workplace Hours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let calendar = Calendar.current
                        var hours = WorkplaceHours()
                        for row in rows where row.enabled {
                            let openParts = calendar.dateComponents([.hour, .minute], from: row.open)
                            let closeParts = calendar.dateComponents([.hour, .minute], from: row.close)
                            hours.byWeekday[row.weekday] = WorkplaceDayHours(
                                openMinutes: (openParts.hour ?? 9) * 60 + (openParts.minute ?? 0),
                                closeMinutes: (closeParts.hour ?? 17) * 60 + (closeParts.minute ?? 0)
                            )
                        }
                        WorkplaceHoursStore.save(hours)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }
                }
            }
        }
    }
}
