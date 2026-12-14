//
//  WorkHoursPanel.swift
//  Wolf
//
//  Created by Wolf on 7/4/26.
//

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

struct WorkHourEntry: Identifiable, Codable, Equatable {
    let id: UUID
    var date: Date
    var hours: Int
    var minutes: Int
    var note: String?
    /// Which Work job this shift belongs to; missing means job 1.
    var jobID: String? = nil

    var totalMinutes: Int {
        hours * 60 + minutes
    }

    init(id: UUID = UUID(), date: Date, hours: Int, minutes: Int, note: String? = nil, jobID: String? = nil) {
        self.id = id
        self.date = date
        self.hours = hours
        self.minutes = minutes
        self.note = note
        self.jobID = jobID
    }
}

enum ShiftsCSVImportResult: Identifiable {
    case success(addedCount: Int, skippedCount: Int)
    case failure(String)

    var id: String {
        switch self {
        case .success(let added, let skipped): return "success-\(added)-\(skipped)"
        case .failure(let message): return "failure-\(message)"
        }
    }
}

struct ShiftsCSVDocument: Transferable {
    let csv: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { document in
            Data(document.csv.utf8)
        }
        .suggestedFileName("Wolf Shifts.csv")
    }
}

/// Simple wrapping row layout for chip-style content (e.g. milestone badges)
/// that shouldn't be clipped or forced onto one line like a plain HStack.
struct WolfFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        return CGSize(width: maxWidth.isFinite ? maxWidth : rowWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.minX + maxWidth, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct ConfettiPiece: Identifiable {
    let id = UUID()
    let xStart: CGFloat
    let delay: Double
    let duration: Double
    let rotation: Double
    let size: CGFloat
    let symbol: String
}

/// A big, sustained confetti burst covering the whole screen for ~10 seconds,
/// used for the Clock Out reward screen.
struct ConfettiView: View {
    @State private var pieces: [ConfettiPiece] = []
    @State private var animate = false

    private let symbols = ["🎉", "✨", "⭐️", "🎊", "💰", "💵", "🥳"]

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(pieces) { piece in
                    Text(piece.symbol)
                        .font(.system(size: piece.size))
                        .rotationEffect(.degrees(animate ? piece.rotation : 0))
                        .position(
                            x: piece.xStart * proxy.size.width,
                            y: animate ? proxy.size.height + 60 : -60
                        )
                        .opacity(animate ? 0 : 1)
                        .animation(
                            .easeIn(duration: piece.duration).delay(piece.delay),
                            value: animate
                        )
                }
            }
            .onAppear {
                pieces = (0..<90).map { _ in
                    ConfettiPiece(
                        xStart: CGFloat.random(in: 0.02...0.98),
                        delay: Double.random(in: 0...8.0),
                        duration: Double.random(in: 1.6...3.2),
                        rotation: Double.random(in: -220...220),
                        size: CGFloat.random(in: 16...34),
                        symbol: symbols.randomElement() ?? "🎉"
                    )
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    animate = true
                }
            }
        }
        .allowsHitTesting(false)
    }
}

extension Notification.Name {
    static let wolfExpandLiveShift = Notification.Name("wolfExpandLiveShift")
    static let wolfExpandAlarms = Notification.Name("wolfExpandAlarms")
    /// Lets `TabsModeView`/`SidePanelModeView` open the real Player Profile page on the `ContentView`
    /// instance they embed internally — `showPlayerProfileEditor` is `ContentView`'s own private
    /// `@State`, so this is the same "reach into the embedded instance without exposing its
    /// internals" pattern `.wolfAskRaphael` already established for cross-view navigation.
    static let wolfOpenPlayerProfile = Notification.Name("wolfOpenPlayerProfile")
    /// Same cross-instance reach as `.wolfOpenPlayerProfile`, generalized to any section id —
    /// `object` carries the target string. Lets `SidePanelModeView`'s navigation rows call the
    /// embedded `ContentView` instance's own `navigateToSection(_:)` (including its Wolf World
    /// sub-section routing) without exposing that instance's private state.
    static let wolfNavigateToSection = Notification.Name("wolfNavigateToSection")
    /// Carries one of "liveShift"/"addShift"/"aiImport"/"savedShifts" as `object` — the live-notification
    /// half of `WorkHoursPanel.pendingWorkDeepLink`'s two-part delivery (see that property's doc
    /// comment) for the case where `WorkHoursPanel` is already mounted when the request arrives.
    static let wolfWorkDeepLink = Notification.Name("wolfWorkDeepLink")
    /// Same idea as `.wolfWorkDeepLink`, for `MoneyPanel.pendingMoneyDeepLink` — carries a
    /// `moneySection(id:)` id, e.g. "paycheck".
    static let wolfMoneyDeepLink = Notification.Name("wolfMoneyDeepLink")
}

// MARK: - Work Hours / Ledger Panel Template
// Polished source template for the Ledger-style panel system.

// Reference layout: Overview, Paycheck, Shifts, Add Shift, Saved Shifts, and Live Shift.
// Future reusable panels, like Studio Sessions, should be rebuilt from this structure after splitting into smaller components.
struct WorkHoursPanel: View {
    @AppStorage(wolfFontChoiceStorageKey, store: .standard) var selectedWolfFontRawValue = WolfFontChoice.system.rawValue
    let entries: [WorkHourEntry]
    @Binding var hoursInput: String
    @Binding var minutesInput: String
    @Binding var noteInput: String
    @Binding var dateInput: Date
    let theme: WolfTheme
    @AppStorage("uiTextScale", store: .standard) var uiTextScale: Double = 1.0
    var onRequestScroll: (String) -> Void = { _ in }
    var onNavigateToSection: (String) -> Void = { _ in }
    let onAdd: () -> Void
    let onDeleteEntry: (WorkHourEntry) -> Void
    let onEditEntry: (WorkHourEntry) -> Void
    /// Real restore path for anyone with an old CSV export but no working `.wolfbackup` — see
    /// `WorkShiftCSVImporter`. Defaults to a no-op so existing call sites don't need updating.
    var onImportEntries: ([WorkHourEntry]) -> Void = { _ in }
    /// The job this column shows; its settings live in `WorkJobs.defaults(for:)`, set as the column's default AppStorage.
    var jobID: String = WorkJobs.firstID
    var showsPageHeader = true
    var jobDefaults: UserDefaults { WorkJobs.defaults(for: jobID) }
    var isFirstJob: Bool { WorkJobs.isFirst(jobID) }

    @State var startTime = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @State var endTime = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date()) ?? Date()
    @State var breakStartTime = Date()
    @State var breakEndTime = Date()
    @State var showLiveShiftEditor = false
    @State var subtractThirtyMinuteBreak = true
    @State var manualBreakMinutes = 30
    @State var showWorkDatePicker = false
    @State var isEditingShiftForm = false
    @State var editingShiftEntry: WorkHourEntry? = nil
    @State var showSchedulePDFImporter = false
    #if os(macOS)
    @State var scheduleImportFileError: String?
    #endif
    @State var importedSchedulePDFURL: URL? = nil
    @State var showShiftsCSVImporter = false
    @State var shiftsCSVImportResult: ShiftsCSVImportResult? = nil
    @AppStorage("workHourlyRateText") var hourlyRateText = ""
    @AppStorage("workNetPayRatio") var workNetPayRatio: Double = 0.832
    @AppStorage("workEmployerName") var workEmployerName = "My Job"
    /// Your own name as it's printed on a posted staff schedule — used to filter a multi-employee
    /// roster photo down to just your rows. Comma-separated for more than one spelling (a printed
    /// typo, or a nickname one day and the full name the next); each name also matches loosely on
    /// its own (nicknames/full names both work without needing to list every variant).
    @AppStorage("workEmployeeName") var workEmployeeName = ""
    @AppStorage("workTypicalPayPeriodDays") var workTypicalPayPeriodDays = 14
    @AppStorage("workTypicalDepositDelayDays") var workTypicalDepositDelayDays = 6
    @AppStorage("workPayrollImportedStubCount") var workPayrollImportedStubCount = 1
    @AppStorage("workLastStubHours") var workLastStubHours = 0.0
    @AppStorage("workLastStubGrossWages") var workLastStubGrossWages = 0.0
    @AppStorage("workLastStubTips") var workLastStubTips = 0.0
    @AppStorage("workLastStubNetPay") var workLastStubNetPay = 0.0
    @AppStorage("workLastStubTaxesAndDeductions") var workLastStubTaxesAndDeductions = 0.0
    @AppStorage("workLastStubPayPeriodStart") var workLastStubPayPeriodStart = 0.0
    @AppStorage("workLastStubPayPeriodEnd") var workLastStubPayPeriodEnd = 0.0
    @AppStorage("workLastStubDepositDate") var workLastStubDepositDate = 0.0
    // Same key `PaycheckPanel.learnFromCurrentPaycheck()` writes, learned from the real pay-period
    // dates on the most recently verified paycheck — see that function's own doc comment.
    @AppStorage("workLearnedPayPeriodDays") var workLearnedPayPeriodDays = 14
    @AppStorage("workClockInTimestamp") var workClockInTimestamp: Double = 0
    @State var payrollImportStatus = "Payroll model seeded from the last paycheck."
    @State var selectedScheduleImportItem: PhotosPickerItem? = nil
    @State var importedScheduleImageData: Data? = nil
    @State var showScheduleCamera = false
    @State var showSchedulePhotoPicker = false
    @State var pendingScheduleImportShifts: [ParsedScheduleShift] = []
    /// Every readable shift-shaped row OCR found on the page, from every employee — backs the
    /// "Verify Lines From Photo" manual checklist, independent of whatever the name filter kept.
    @State var allCandidateShiftLines: [ScheduleLineCandidate] = []
    @State var showLineVerificationSheet = false
    @State var checkedCandidateLineIDs: Set<UUID> = []
    @State var showScheduleImportReview = false
    @State var isImportingSchedule = false
    @State var scheduleImportWarnings: [String] = []
    @State var currentScheduleImportRecordID: UUID? = nil
    @State var showOriginalScheduleViewer = false
    @State var showRawScheduleText = false
    @State var editingImportedShiftID: UUID? = nil
    @State var isAddingMissingShift = false
    @State var editingShiftDraftDate = Date()
    @State var editingShiftDraftStart = Date()
    @State var editingShiftDraftEnd = Date()
    @AppStorage("showWorkSummary") var showWorkSummary = true
    // Raw-string-backed, matching `WolfFloatingControlCluster.themeRaw`'s established pattern for a
    // persisted enum — the computed `workOverviewPillOneKind`/`workOverviewPillTwoKind` wrappers (in
    // `WorkHoursPanel+Overview.swift`) are what callers actually use. Default two-box layout keeps
    // "Today"; box two shows the real current PAY PERIOD (actual payroll calendar dates, per direct
    // request — NOT the rolling Paycheck Window, which remains available in the picker) —
    // still just a default, both boxes stay user-editable via `editingOverviewPillSlot` below.
    @AppStorage("workOverviewPillOneKind") var workOverviewPillOneKindRaw = WorkOverviewPillKind.today.rawValue
    @AppStorage("workOverviewPillTwoKind") var workOverviewPillTwoKindRaw = WorkOverviewPillKind.nextPaycheck.rawValue
    /// Non-nil while the "choose what this box shows" picker is open — 1 or 2 identifies which of the
    /// two mini-overview boxes is being reconfigured.
    @State var editingOverviewPillSlot: Int? = nil
    @AppStorage("showWorkShiftDetails") var showWorkShiftDetails = false
    @AppStorage("showLiveShiftTimer") var showLiveShiftTimer = false
    @AppStorage("showWorkShiftsList") var showWorkShiftsList = false
    @AppStorage("showShiftsSection") var showShiftsSection = false
    @AppStorage("showShiftsQuickActions") var showShiftsQuickActions = false
    /// Set by any navigation surface (Side Panel, floating menu, More tab) right before it switches
    /// the dashboard to Work, naming which card to land on — "liveShift"/"addShift"/"aiImport"/
    /// "savedShifts". Delivered two ways so it works whether `WorkHoursPanel` was already mounted or
    /// not at request time: this persisted flag is read (and cleared) in `.onAppear` for the
    /// not-yet-mounted case, and `.wolfWorkDeepLink` is also posted live for the already-mounted case
    /// (where `.onAppear` won't refire).
    @AppStorage("pendingWorkDeepLink") var pendingWorkDeepLink = ""
    // Search/view-toggle/filter/reset controls default hidden so the actual saved shifts are visible
    // without scrolling the moment "Saved Shifts" opens; this reveals them on demand instead.
    @State var showShiftsOrganizerControls = false
    /// Which Work room is showing — the panel is chip-switched now (Overview | Insights |
    /// Paycheck | Shifts | Live Shift), same system as Collections and Studio, and the main
    /// menu's Work items mirror these chips one-to-one.
    @AppStorage("workHubSection") var workHubSection = "overview"
    @AppStorage("workInsightsExpanded") var workInsightsExpanded = false
    @AppStorage("workPaycheckExpanded") var workPaycheckExpanded = false
    @State var workShiftViewMode = "tile"
    @State var selectedShiftCalendarMonth: Date = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State var workShiftSortMode = "newest"
    // Persisted (not just @State) so "Saved Shifts" defaults to the last-4-shifts view on every cold
    // launch, not just within one session — stays that way until the user picks a different filter
    // themselves, at which point their choice is what persists instead.
    @AppStorage("workShiftDateFilter") var workShiftDateFilter = "recent4"
    @State var workShiftSearchDate = Date()
    @State var workShiftSearchText = ""
    @AppStorage("hasCompletedWorkOnboarding") var hasCompletedOnboarding = false
    @State var showOnboarding = false
    @State var onboardingStep = 1
    @State var onboardingIsProcessing = false
    #if os(macOS)
    enum OnboardingPhotoTarget { case schedule, payStub }
    @State var onboardingPhotoTarget: OnboardingPhotoTarget?
    @State var onboardingShowPhotoPicker = false
    @State var onboardingPhotoItem: PhotosPickerItem?
    #endif
    @State var onboardingShowSchedulePicker = false
    @State var onboardingShowScheduleCamera = false
    @State var onboardingScheduleItem: PhotosPickerItem? = nil
    @State var onboardingParsedShifts: [ParsedScheduleShift] = []
    @State var onboardingScheduleStatus = ""
    @State var onboardingShowPayStubPicker = false
    @State var onboardingShowPayStubCamera = false
    @State var onboardingPayStubItem: PhotosPickerItem? = nil
    @State var onboardingParsedPayStub: ParsedPayStubFields? = nil
    @State var onboardingPayStubStatus = ""
    
    @State var workShiftRangeStartDate = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State var workShiftRangeEndDate = Date()
    @AppStorage("liveShiftEndTimestamp") var liveShiftEndTimestamp: Double = 0
    @AppStorage("liveShiftBreakStartTimestamp") var liveShiftBreakStartTimestamp: Double = 0
    @AppStorage("liveShiftTotalBreakSeconds") var liveShiftTotalBreakSeconds: Double = 0
    @State var liveClockButtonPressed = false
    @State var showLiveShiftSavedBanner = false
    @State var showShiftCompleteBurst = false
    @State var newlySavedShiftDate: Date? = nil
    @State var lastLiveMilestone: LiveShiftMilestone? = nil
    @State var showLiveMilestoneBanner = false
    @State var liveMilestoneBannerText = ""
    @State var liveMilestoneBannerIcon = "🏆"
    @State var showClockOutRewardPopup = false
    @State var clockOutReward: LiveShiftReward? = nil
    @State var displayedRewardNetPay: Double = 0
    @State var breakStartedAt: Date? = nil
    @State var lastCompletedBreakStart: Date? = nil
    @State var lastCompletedBreakEnd: Date? = nil
    @State var lastCompletedBreakStartWorkedSeconds: TimeInterval = 0
    @State var showAddManualBreakFields = false
    @State var draftManualBreakStart = Date()
    @State var draftManualBreakEnd = Date()
    @State var lastLiveActivityPushDate: Date = .distantPast
    @State var showDiscardShiftConfirmation = false
    @State var showWorkLocationSetup = false
    enum LiveShiftMilestone: String, CaseIterable, Equatable, Hashable {
        case started
        case firstHour
        case quarter
        case halfway
        case threeQuarters
        case finalHour
        case finalThirty
        case finalTen
        case complete

        var title: String {
            switch self {
            case .started: return "Shift Started"
            case .firstHour: return "First Hour Complete"
            case .quarter: return "Quarter Complete"
            case .halfway: return "Halfway There"
            case .threeQuarters: return "Three Quarters Complete"
            case .finalHour: return "Final Hour"
            case .finalThirty: return "Final 30 Minutes"
            case .finalTen: return "Final 10 Minutes"
            case .complete: return "Shift Complete"
            }
        }

        var icon: String {
            switch self {
            case .started: return "🚀"
            case .firstHour: return "⏱️"
            case .quarter: return "⭐️"
            case .halfway: return "🔥"
            case .threeQuarters: return "🏁"
            case .finalHour: return "💪"
            case .finalThirty: return "⚡️"
            case .finalTen: return "✨"
            case .complete: return "🎉"
            }
        }
    }

    struct LiveShiftReward: Identifiable, Equatable {
        let id = UUID()
        let started: Date
        let clockedOut: Date
        let scheduledEnd: Date
        let workedSeconds: TimeInterval
        let breakSeconds: TimeInterval
        let grossPay: Double
        let netPay: Double
        let breakStart: Date?
        let breakEnd: Date?
        let workedBeforeBreakSeconds: TimeInterval
        let completedMilestones: [LiveShiftMilestone]

        var workedAfterBreakSeconds: TimeInterval {
            max(workedSeconds - workedBeforeBreakSeconds, 0)
        }
    }
    
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        wolfFont(size, weight: weight, design: design)
    }

    /// Never counts a scheduled shift's pay before it's actually started — see
    /// `effectivePaidMinutes(for:now:)` for why this is safe to apply uniformly instead of needing to
    /// tell "scheduled" and "already logged" entries apart.
    var todayMinutes: Int {
        let calendar = Calendar.current
        let now = Date()
        return entries
            .filter { calendar.isDateInToday($0.date) }
            .reduce(0) { $0 + effectivePaidMinutes(for: $1, now: now) }
    }
    
    var weekMinutes: Int {
        let calendar = Calendar.current
        return entries
            .filter { calendar.isDate($0.date, equalTo: Date(), toGranularity: .weekOfYear) }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }
    
    var monthMinutes: Int {
        let calendar = Calendar.current
        return entries
            .filter { calendar.isDate($0.date, equalTo: Date(), toGranularity: .month) }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var lastThirtyDaysMinutes: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        return entries
            .filter { $0.date >= cutoff }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var lastFourteenDaysMinutes: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date()
        return entries
            .filter { $0.date >= cutoff }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var payPeriodCardMinutes: Int {
        guard let period = WolfPayPeriodClock.currentPeriod(in: jobDefaults) else { return lastFourteenDaysMinutes }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: period.start)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: period.end)) ?? period.end
        return entries
            .filter { $0.date >= start && $0.date < end }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var payPeriodCardTitle: String {
        WolfPayPeriodClock.currentPeriod(in: jobDefaults) == nil ? "Last 14 days" : "This pay period"
    }

    var payPeriodCardDetail: String {
        guard let period = WolfPayPeriodClock.currentPeriod(in: jobDefaults) else { return "Add a pay stub to use your real pay period" }
        return WolfPayPeriodClock.compactRangeLabel(for: period)
    }

    var payScheduleWord: String {
        guard let period = WolfPayPeriodClock.currentPeriod(in: jobDefaults) else { return "Pay schedule not set" }
        let days = (Calendar.current.dateComponents([.day], from: period.start, to: period.end).day ?? 13) + 1
        switch days {
        case ...8: return "Weekly"
        case 9...14: return "Biweekly"
        case 15...17: return "Twice a month"
        default: return "Monthly"
        }
    }

    /// The real "Paycheck Window" figure — same rolling-window shape as `lastFourteenDaysMinutes`, just
    /// parameterized by the length actually learned from a verified paycheck instead of a hardcoded 14.
    var lastPayPeriodMinutes: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -workLearnedPayPeriodDays, to: Date()) ?? Date()
        return entries
            .filter { $0.date >= cutoff }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var previousFourteenDaysMinutes: Int {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: -14, to: Date()) ?? Date()
        let start = calendar.date(byAdding: .day, value: -28, to: Date()) ?? Date()
        return entries
            .filter { $0.date >= start && $0.date < end }
            .reduce(0) { $0 + paidMinutes(for: $1) }
    }
    
    var totalMinutes: Int {
        entries.reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var hourlyRate: Double {
        Double(hourlyRateText.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    var grossPayToday: Double {
        Double(todayMinutes) / 60.0 * hourlyRate
    }

    var learnedTakeHomeRatio: Double {
        let totalGross = workLastStubGrossWages + workLastStubTips
        let learned = totalGross > 0 ? workLastStubNetPay / totalGross : workNetPayRatio
        return min(max(learned, 0.55), 0.95)
    }


    var payrollConfidenceScore: Int {
        let stubBoost = min(workPayrollImportedStubCount * 10, 20)
        let shiftBoost = entries.isEmpty ? 0 : 8
        let ratioBoost = learnedTakeHomeRatio > 0.60 ? 8 : 0
        return min(70 + stubBoost + shiftBoost + ratioBoost, 99)
    }

    var payrollConfidenceText: String {
        "\(payrollConfidenceScore)%"
    }

    var employerProfileSummaryText: String {
        "\(workEmployerName) • \(moneyText(hourlyRate))/hr • \(payScheduleWord) • \(payrollConfidenceText) confidence"
    }

    var liveGrossPayToday: Double {
        grossPayToday + liveCurrentGrossPay(now: Date())
    }

    var liveNetPayToday: Double {
        estimatedNetPay(liveGrossPayToday)
    }

    var grossPayTotal: Double {
        Double(totalMinutes) / 60.0 * hourlyRate
    }

    var grossPayThisWeek: Double {
        Double(weekMinutes) / 60.0 * hourlyRate
    }

    var weekHoursDecimal: Double {
        Double(weekMinutes) / 60.0
    }

    var overtimeHoursThisWeek: Double {
        max(weekHoursDecimal - 40, 0)
    }

    var isInOvertimeThisWeek: Bool {
        overtimeHoursThisWeek > 0
    }

    var overtimePremiumPayThisWeek: Double {
        overtimeHoursThisWeek * hourlyRate * 0.5
    }

    var overtimeSummaryText: String {
        "\(decimalHoursText(overtimeHoursThisWeek)) overtime this week • about \(moneyText(overtimePremiumPayThisWeek)) extra at 1.5x"
    }

    var grossPayThisMonth: Double {
        Double(monthMinutes) / 60.0 * hourlyRate
    }

    var grossPayLastThirtyDays: Double {
        Double(lastThirtyDaysMinutes) / 60.0 * hourlyRate
    }

    var grossPayLastFourteenDays: Double {
        Double(lastFourteenDaysMinutes) / 60.0 * hourlyRate
    }

    var grossPayLastPayPeriod: Double {
        Double(lastPayPeriodMinutes) / 60.0 * hourlyRate
    }

    var paycheckWindowSummaryText: String {
        if lastFourteenDaysMinutes == 0 { return "No shifts in current window" }
        return "14-day window • \(timeText(lastFourteenDaysMinutes)) • \(estimatedNetPayText(for: grossPayLastFourteenDays)) est. take-home"
    }

    var grossPayPreviousFourteenDays: Double {
        Double(previousFourteenDaysMinutes) / 60.0 * hourlyRate
    }

    /// The single place that turns a `pendingWorkDeepLink`/`.wolfWorkDeepLink` target string into
    /// actual state changes — called from both delivery paths (`.onAppear` and `.onReceive`) so
    /// there's exactly one definition of what each target means. Clears the persisted flag itself so
    /// neither caller has to remember to (a stale flag left behind would incorrectly reapply itself
    /// on a later, unrelated cold launch).
    func applyWorkDeepLink(_ target: String) {
        pendingWorkDeepLink = ""
        switch target {
        case "overview":
            withAnimation(WolfAnimation.standard) { workHubSection = "overview" }
        case "insights":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                withAnimation(WolfAnimation.standard) { workInsightsExpanded = true }
            }
        case "paycheck":
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                withAnimation(WolfAnimation.standard) { workPaycheckExpanded = true }
            }
        case "shifts":
            withAnimation(WolfAnimation.standard) { workHubSection = "shifts" }
        case "addShift":
            withAnimation(WolfAnimation.standard) {
                workHubSection = "shifts"
                showShiftsSection = true
                showWorkShiftDetails = true
                showWorkShiftsList = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                onRequestScroll("work-add-shift")
            }
        case "aiImport":
            withAnimation(WolfAnimation.standard) {
                workHubSection = "shifts"
                showShiftsSection = true
                showShiftsQuickActions = true
                showWorkShiftDetails = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                onRequestScroll("app-header")
            }
        case "savedShifts":
            withAnimation(WolfAnimation.standard) {
                workHubSection = "shifts"
                showWorkShiftsList = true
                showWorkShiftDetails = false
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                onRequestScroll("work-saved-shifts")
            }
        case "savedShiftsAll":
            // Tapped from a menu specifically for "Saved Shifts" — unlike the plain "savedShifts"
            // target above, this means the user wants to actually see every shift as a filled tile
            // grid right away, not the persisted "Last 4 Shifts" default filter, with the sort/filter/
            // export organizer already open instead of hidden behind another tap.
            withAnimation(WolfAnimation.standard) {
                workHubSection = "shifts"
                showWorkShiftsList = true
                showWorkShiftDetails = false
                workShiftViewMode = "tile"
                // No filter/organizer writes: the Shifts tab always shows every tile on its
                // own, and `workShiftDateFilter` now belongs to Overview's card alone.
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                onRequestScroll("work-saved-shifts")
            }
        case "liveShift":
            withAnimation(WolfAnimation.standard) {
                workHubSection = "liveShift"
                showLiveShiftTimer = true
                showShiftsSection = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                onRequestScroll("work-live-shift")
            }
        default:
            break
        }
    }

    /// The collapsed card's mini-preview: last verified net · the check landing NEXT.
    /// Uses `upcomingPaycheck`, not `currentPeriod` — the period still collecting shifts is
    /// the check AFTER next, which is exactly the confusion this line used to cause
    /// ("period Jul 10–23 pays Jul 29" while the next money is Jul 15).
    private var paycheckVerificationPreviewText: String {
        let defaults = jobDefaults
        var parts: [String] = []
        let lastNet = defaults.double(forKey: "workLastStubNetPay")
        if lastNet > 0 { parts.append("Last: $\(Int(lastNet)) net") }
        if let check = WolfPayPeriodClock.upcomingPaycheck(in: jobDefaults) {
            let range = WolfPayPeriodClock.compactRangeLabel(for: check).replacingOccurrences(of: "~", with: "")
            parts.append("Next \(range)")
            if let payday = check.estimatedPayDate {
                let hoursLeft = max(Int(payday.timeIntervalSinceNow / 3600), 0)
                let countdown = hoursLeft == 0 ? "today" : "\(hoursLeft)h left"
                parts.append("pays \(payday.formatted(.dateTime.month(.abbreviated).day())) (\(countdown))")
            }
        }
        return parts.isEmpty
            ? "Photo of your stub → AI checks it against your logged shifts."
            : parts.joined(separator: " · ")
    }

    /// Insights & Export as a collapsible card, for the Overview tab's stacked deck.
    private func insightsCollapsibleCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                WolfHaptics.impact(.light)
                withAnimation(WolfAnimation.standard) { workInsightsExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Work insights and export")
                        .font(.system(size: 13, weight: .bold))
                    Spacer()
                    Image(systemName: workInsightsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.accent.opacity(0.6))
                }
                .foregroundColor(theme.primaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if workInsightsExpanded {
                WorkInsightsSheet(
                    entries: entries,
                    hourlyRate: Double(hourlyRateText) ?? 0,
                    netRatio: workNetPayRatio,
                    employerName: workEmployerName,
                    theme: theme,
                    onImportEntries: onImportEntries,
                    jobID: jobID
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .harvestChromeGlass(radius: 20)
    }

    /// Paycheck Verification as a collapsible card for the Overview deck — collapsed shows ONLY
    /// the header + one-line preview (like every other card here); expanded reveals the
    /// verification flow, which itself starts at the two import buttons.
    private func paycheckCollapsibleCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                WolfHaptics.impact(.light)
                withAnimation(WolfAnimation.standard) { workPaycheckExpanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Paycheck verification")
                            .font(.system(size: 13, weight: .bold))
                        Spacer()
                        Image(systemName: workPaycheckExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(theme.accent.opacity(0.6))
                    }
                    Text(paycheckVerificationPreviewText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.accent.opacity(0.7))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .foregroundColor(theme.primaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if workPaycheckExpanded {
                PaycheckPanel(entries: entries, theme: theme, compact: true, jobID: jobID)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .harvestChromeGlass(radius: 20)
        .id("work-paycheck")
    }

    /// The Shifts tab, in the requested order: add a shift → Saved Shifts (open) → Live Shift
    /// (collapsed, at the very bottom).
    private func shiftsTabContent() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AnyView(unifiedShiftsAddRow())

            if showShiftsQuickActions {
                HStack(alignment: .top, spacing: 10) {
                    AnyView(aiScheduleImportButton())
                        .frame(maxWidth: .infinity)
                    AnyView(workManualShiftSection())
                        .frame(maxWidth: .infinity)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            AnyView(workShiftsSection())

            AnyView(liveShiftTimerSection())
        }
        .padding(11)
        .harvestChromeGlass(radius: 20)
        .onAppear {
            // Saved Shifts open, Live Shift closed — the tab's requested resting state.
            showShiftsSection = true
            showWorkShiftsList = true
            showLiveShiftTimer = false
        }
    }

    @ViewBuilder
    private func workHubContent() -> some View {
        AnyView(workOverviewSection())
        AnyView(unifiedShiftsSection())
        paycheckCollapsibleCard()
        insightsCollapsibleCard()
            .onAppear {
                workHubSection = "overview"
                workPaycheckExpanded = false
                workInsightsExpanded = false
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsPageHeader {
                WolfHeroHeader(spec: .work, theme: theme)
                #if os(macOS)
                Text("Your shift clock and saved hours work on this Mac. Lock Screen activities and automatic phone arrival checks stay on your iPhone.")
                    .font(.callout).foregroundStyle(.secondary)
                #endif
            }

            AnyView(nextShiftTopBanner())

            workHubContent()

            if isFirstJob { AnyView(workBottomLinksSection()) }
        }
        .padding(.bottom, 24)
        .onDisappear {
            // Leaving Work collapses the live card.
            showLiveShiftTimer = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .wolfExpandLiveShift)) { _ in
            guard isFirstJob else { return }
            withAnimation(WolfAnimation.standard) {
                showLiveShiftTimer = true
                showShiftsSection = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                onRequestScroll("work-live-shift")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .wolfWorkDeepLink)) { note in
            guard isFirstJob, let target = note.object as? String else { return }
            applyWorkDeepLink(target)
        }
        .sheet(isPresented: $showWorkDatePicker) {
            NavigationStack {
                VStack(spacing: 12) {
                    DatePicker("Work date", selection: $dateInput, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .tint(theme.accent)
                        .padding()

                    Text(weekdayText(dateInput))
                        .font(adaptiveFont(14, weight: .regular, design: .serif, theme: theme))
                        .foregroundColor(.secondary)
                        .padding(.bottom, 8)
                }
                .navigationTitle("Work Date")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            showWorkDatePicker = false
                        }
                        .font(adaptiveFont(14, weight: .regular, design: .serif, theme: theme))
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .wolfFileImporter(
            isPresented: $showSchedulePDFImporter,
            // Also accepts images — real report: tapping "Import Schedule PDF" with no PDF
            // anywhere in Files/iCloud Drive just shows an empty browser, which reads as broken.
            // Most people's "schedule PDF" is actually a scanned/photographed image saved into
            // Files, not a real PDF, so this now handles either kind picked from this same picker.
            allowedContentTypes: [.pdf, .image],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else {
                    payrollImportStatus = "No file was selected."
                    return
                }

                let didAccess = url.startAccessingSecurityScopedResource()
                defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                let isPDF = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .pdf) ?? (url.pathExtension.lowercased() == "pdf")

                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if isPDF {
                    importedSchedulePDFURL = url
                    processSchedulePDFOCR(url)
                } else if let data = try? Data(contentsOf: url) {
                    importedScheduleImageData = data
                    processScheduleImageOCR(data, sourceType: .photoLibraryImage)
                } else {
                    payrollImportStatus = "Could not read that file. Try another one, or use Import from Camera Roll."
                    #if os(macOS)
                    scheduleImportFileError = payrollImportStatus
                    #endif
                }

            case .failure:
                payrollImportStatus = "Could not import that schedule file. Try another file."
                #if os(macOS)
                scheduleImportFileError = payrollImportStatus
                #endif
            }
        }
        #if os(macOS)
        .alert("Could Not Import Schedule", isPresented: Binding(
            get: { scheduleImportFileError != nil },
            set: { if !$0 { scheduleImportFileError = nil } }
        )) {
            Button("OK") { scheduleImportFileError = nil }
        } message: {
            Text(scheduleImportFileError ?? "")
        }
        #endif
        .wolfFileImporter(
            isPresented: $showShiftsCSVImporter,
            allowedContentTypes: [.commaSeparatedText, .plainText, .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let didAccess = url.startAccessingSecurityScopedResource()
                defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let csv = String(data: data, encoding: .utf8) else {
                    shiftsCSVImportResult = .failure("Couldn't read that file.")
                    return
                }
                do {
                    let parsed = try WorkShiftCSVImporter.parse(csv)
                    let (merged, addedCount) = WorkShiftCSVImporter.merging(parsed, into: entries)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onImportEntries(merged)
                    shiftsCSVImportResult = .success(addedCount: addedCount, skippedCount: parsed.count - addedCount)
                } catch {
                    shiftsCSVImportResult = .failure("That doesn't look like a Wolf shifts CSV export.")
                }
            case .failure:
                shiftsCSVImportResult = .failure("Couldn't open that file.")
            }
        }
        .alert(item: $shiftsCSVImportResult) { result in
            switch result {
            case .success(let added, let skipped):
                let skippedText = skipped > 0 ? " (\(skipped) already logged, skipped)" : ""
                return Alert(
                    title: Text("Shifts Imported"),
                    message: Text("Added \(added) shift\(added == 1 ? "" : "s")\(skippedText)."),
                    dismissButton: .default(Text("OK"))
                )
            case .failure(let message):
                return Alert(title: Text("Import Failed"), message: Text(message), dismissButton: .default(Text("OK")))
            }
        }
        .onChange(of: selectedScheduleImportItem) { _, newItem in
            guard let newItem else { return }
            isImportingSchedule = true
            payrollImportStatus = "Processing schedule…"
            Task {
                do {
                    guard let data = try await newItem.loadTransferable(type: Data.self) else {
                        await MainActor.run {
                            isImportingSchedule = false
                            payrollImportStatus = "Could not read this schedule. Try a clearer photo, or use manual entry."
                            selectedScheduleImportItem = nil
                        }
                        return
                    }
                    await MainActor.run {
                        importedScheduleImageData = data
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        selectedScheduleImportItem = nil
                        processScheduleImageOCR(data, sourceType: .photoLibraryImage)
                    }
                } catch {
                    await MainActor.run {
                        isImportingSchedule = false
                        payrollImportStatus = "Could not read this schedule. Try a clearer photo, or use manual entry."
                        selectedScheduleImportItem = nil
                    }
                }
            }
        }
        .onAppear {
            if pendingWorkDeepLink.isEmpty {
                showWorkShiftDetails = false
                showWorkShiftsList = false
            } else {
                let target = pendingWorkDeepLink
                pendingWorkDeepLink = ""
                applyWorkDeepLink(target)
            }
            if isFirstJob { reconcileLiveActivityOnLaunch() }
            Task { await NextShiftCountdownManager.shared.reconcile(workHourEntries: WorkJobs.allEntries()) }
            AlarmsStore.shared.rescheduleChargeReminders()
            AlarmReliabilityScheduler.evaluateAndNotifyIfNeeded()
            if !hasCompletedOnboarding {
                showOnboarding = true
            }
        }
        .fullScreenCover(isPresented: $showOnboarding) {
            onboardingSheet()
                .themedPresentationBackground(theme)
        }
        .photosPicker(isPresented: $showSchedulePhotoPicker, selection: $selectedScheduleImportItem, matching: .images)
        .fullScreenCover(isPresented: $showScheduleCamera) {
            CameraCaptureView(
                onCapture: { data in
                    showScheduleCamera = false
                    handleCapturedScheduleImage(data)
                },
                onCancel: {
                    showScheduleCamera = false
                }
            )
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showLiveShiftEditor) {
            liveShiftEditorSheet()
        }
        .sheet(isPresented: $showWorkLocationSetup) {
            WorkLocationSetupView(theme: theme)
        }
        .sheet(isPresented: $showScheduleImportReview) {
            scheduleImportReviewSheet()
        }
        .sheet(isPresented: $showLineVerificationSheet) {
            lineVerificationSheet()
                .themedPresentationBackground(theme)
        }
        .overlay {
            if showWorkShiftDetails {
                ShiftEditorPopup(
                    theme: theme,
                    title: isEditingShiftForm ? L("work.edit_shift") : L("navigation.item.work_addshift"),
                    showDelete: isEditingShiftForm,
                    saveLabel: isEditingShiftForm ? L("work.update_shift") : L("work.save_shift"),
                    onSave: {
                        saveShiftFormEntry()
                        showWorkShiftDetails = false
                        showWorkShiftsList = true
                    },
                    onDelete: isEditingShiftForm ? {
                        if let editingShiftEntry {
                            ScheduledShiftStore.shared.removeUpcoming(onSameDayAs: editingShiftEntry.date, jobID: jobID)
                            onDeleteEntry(editingShiftEntry)
                        }
                        resetShiftFormInputs()
                        showWorkShiftDetails = false
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    } : nil,
                    onCancel: {
                        resetShiftFormInputs()
                        showWorkShiftDetails = false
                    }
                ) {
                    workManualShiftDetails()
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showWorkShiftDetails)
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $showClockOutRewardPopup) {
            if let clockOutReward {
                ZStack {
                    liveShiftRewardPopup(clockOutReward)
                    if showShiftCompleteBurst {
                        ConfettiView()
                    }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .themedPresentationBackground(theme)
            }
        }
        .confirmationDialog(
            "Discard this shift?",
            isPresented: $showDiscardShiftConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard Shift", role: .destructive) {
                discardLiveShift()
            }
            Button("Keep Working", role: .cancel) {}
        } message: {
            Text("This clears the current live shift without saving it. This can't be undone.")
        }
    }
}

