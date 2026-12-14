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

/// Purely informational — computed from shift length alone, per the specific break rule the user
/// described from their own workplace (a coworker's explanation, not a general legal citation this
/// app should assert as universal labor law): under 2 hours, no break; 2–5 hours, a 15-minute PAID
/// break; over 5 hours, a 30-minute UNPAID break. Deliberately does NOT change how the existing
/// "Start Break"/"Back From Break" control affects worked-seconds/pay math (`liveWorkedSeconds`
/// currently always subtracts break time, i.e. treats every break as unpaid) — that's a real, separate,
/// higher-stakes change to actual pay calculations that deserves its own careful pass rather than being
/// bundled into an informational display. This only tells the user what they're entitled to.
enum BreakEntitlement: Equatable {
    case none, paid15, unpaid30

    static func forShiftDuration(_ seconds: TimeInterval) -> BreakEntitlement {
        let hours = seconds / 3600
        if hours < 2 { return .none }
        if hours <= 5 { return .paid15 }
        return .unpaid30
    }

    var label: String {
        switch self {
        case .none: return "No break required"
        case .paid15: return "15 min paid break"
        case .unpaid30: return "30 min unpaid break"
        }
    }

    var icon: String {
        switch self {
        case .none: return "minus.circle"
        case .paid15: return "cup.and.saucer.fill"
        case .unpaid30: return "fork.knife"
        }
    }

    var color: Color {
        switch self {
        case .none: return .gray
        case .paid15: return .green
        case .unpaid30: return .orange
        }
    }
}

extension WorkHoursPanel {
    /// Based on the shift's full scheduled length (start to scheduled end), not just elapsed-so-far —
    /// entitlement is a property of the whole shift, not a moving target as the clock ticks.
    var liveShiftBreakEntitlement: BreakEntitlement? {
        guard let started = clockedInStartDate else { return nil }
        return BreakEntitlement.forShiftDuration(liveShiftEndDate.timeIntervalSince(started))
    }

    func moneyText(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD"))
    }

    /// Converts a user-influenced Double (hourly rate, computed pay, etc.) to Int
    /// without crashing if the value is NaN or infinite (e.g. a pasted "inf" rate).
    func safeInt(_ value: Double, lowerBound: Int = 0, upperBound: Int = 999_999) -> Int {
        if value.isNaN { return lowerBound }
        if value >= Double(upperBound) { return upperBound }
        if value <= Double(lowerBound) { return lowerBound }
        return Int(value.rounded())
    }

    var isCameraAvailable: Bool {
        #if canImport(UIKit)
        return UIImagePickerController.isSourceTypeAvailable(.camera)
        #else
        return false
        #endif
    }

    func handleCapturedScheduleImage(_ data: Data) {
        importedScheduleImageData = data
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        processScheduleImageOCR(data, sourceType: .cameraPhoto)
    }

    func estimatedNetPay(_ grossPay: Double) -> Double {
        grossPay * learnedTakeHomeRatio
    }

    func estimatedTaxes(_ grossPay: Double) -> Double {
        grossPay - estimatedNetPay(grossPay)
    }

    func estimatedNetPayText(for grossPay: Double) -> String {
        moneyText(estimatedNetPay(grossPay))
    }

    func estimatedTaxesText(for grossPay: Double) -> String {
        moneyText(estimatedTaxes(grossPay))
    }

    func decimalHoursText(_ hours: Double) -> String {
        let wholeHours = Int(hours)
        let minutes = Int(((hours - Double(wholeHours)) * 60.0).rounded())
        if minutes == 0 { return "\(wholeHours)h" }
        return "\(wholeHours)h \(minutes)m"
    }

    func processScheduleImageOCR(_ data: Data, sourceType: ScheduleImportSourceType = .photoLibraryImage) {
        isImportingSchedule = true
        payrollImportStatus = "Processing schedule…"
        Task.detached(priority: .userInitiated) {
            let outcome = await ScheduleImportPipeline.importImage(
                data: data, sourceType: sourceType,
                workplaceName: await MainActor.run { workEmployerName },
                employeeName: await MainActor.run { workEmployeeName }
            ) { stage in
                // The pipeline always invokes this closure via `MainActor.run`, but the closure's
                // own inferred type is nonisolated — `assumeIsolated` asserts what's already
                // guaranteed true instead of adding another hop.
                MainActor.assumeIsolated { payrollImportStatus = stage }
            }
            await MainActor.run {
                isImportingSchedule = false
                applyPipelineOutcome(outcome)
            }
        }
    }

    func processSchedulePDFOCR(_ url: URL) {
        isImportingSchedule = true
        payrollImportStatus = "Processing schedule…"
        #if os(macOS)
        let accessed = url.startAccessingSecurityScopedResource()
        #endif
        Task.detached(priority: .userInitiated) {
            #if os(macOS)
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            #endif
            let outcome = await ScheduleImportPipeline.importPDF(
                url: url,
                workplaceName: await MainActor.run { workEmployerName },
                employeeName: await MainActor.run { workEmployeeName }
            ) { stage in
                MainActor.assumeIsolated { payrollImportStatus = stage }
            }
            await MainActor.run {
                isImportingSchedule = false
                applyPipelineOutcome(outcome)
            }
        }
    }

    /// The primary landing screen after ANY schedule photo/PDF finishes OCR is now the line
    /// verification checklist, not the auto-filtered review list directly — a real user request:
    /// scan the WHOLE page every time and let the person pick which lines are theirs, rather than
    /// trusting the name filter to land on the right rows by itself. The automatic filter's result
    /// still matters: whatever it kept is what arrives pre-checked, so a clean match is still a
    /// single tap away, but a name-filter miss no longer means starting over.
    func applyPipelineOutcome(_ outcome: ScheduleImportPipeline.Outcome) {
        #if os(macOS)
        guard !outcome.record.storedFileName.isEmpty else {
            pendingScheduleImportShifts = []
            allCandidateShiftLines = []
            currentScheduleImportRecordID = nil
            scheduleImportFileError = "Wolf could not preserve the original schedule in its saved files. Your source file is unchanged. No shifts were imported."
            return
        }
        #endif
        currentScheduleImportRecordID = outcome.record.id
        scheduleImportWarnings = outcome.parseResult.warnings
        allCandidateShiftLines = outcome.allCandidates
        let shifts = outcome.parseResult.shifts
        pendingScheduleImportShifts = shifts.sorted { $0.date < $1.date }

        guard !allCandidateShiftLines.isEmpty else {
            payrollImportStatus = "Could not read this schedule. Try a clearer photo, or use manual entry."
            showScheduleImportReview = true
            return
        }

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        beginLineVerification()
    }

    func applyParsedScheduleShifts(_ shifts: [ParsedScheduleShift]) {
        guard !shifts.isEmpty else {
            payrollImportStatus = "Couldn't find any shifts in that schedule. Try a clearer photo, or a schedule PDF with selectable text."
            return
        }

        pendingScheduleImportShifts = shifts.sorted { $0.date < $1.date }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        payrollImportStatus = "Found \(shifts.count) shift\(shifts.count == 1 ? "" : "s") in your schedule. Review before importing."
        showScheduleImportReview = true
    }

    func confirmScheduleImport() {
        let shiftsToImport = pendingScheduleImportShifts
        guard !shiftsToImport.isEmpty else {
            showScheduleImportReview = false
            return
        }

        let calendar = Calendar.current
        for original in shiftsToImport {
            var shift = original
            func onShiftDay(_ time: Date) -> Date {
                let parts = calendar.dateComponents([.hour, .minute], from: time)
                return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: shift.date) ?? time
            }
            shift.startTime = onShiftDay(original.startTime)
            shift.endTime = onShiftDay(original.endTime)
            if shift.endTime <= shift.startTime {
                shift.endTime = calendar.date(byAdding: .day, value: 1, to: shift.endTime) ?? shift.endTime
            }
            let totalMinutes = max(Int((shift.endTime.timeIntervalSince(shift.startTime) / 60).rounded()), 1)
            dateInput = shift.date
            hoursInput = String(totalMinutes / 60)
            minutesInput = String(totalMinutes % 60)
            // Every other save path (manual "Add Shift", live clock-out) embeds a `SHIFT_RANGE:`
            // line in the note — that's the ONLY place the real start/end clock times are stored;
            // `entry.date` itself carries no time-of-day here. Without it, `displayedShiftRange`
            // and `plannedTimes` both come back nil and the saved tile shows "Start/end not saved."
            let rangeLine = "SHIFT_RANGE:\(shiftRangeText(start: shift.startTime, end: shift.endTime))"
            noteInput = "\(rangeLine)\nImported from schedule"
            onAdd()
            ScheduledShiftStore.shared.add(date: shift.date, plannedStart: shift.startTime, plannedEnd: shift.endTime, jobID: jobID)
            if shift.startTime > Date() {
                scheduleShiftStartReminders(for: shift.startTime)
            }
        }

        let event = LifeEventStore.shared.record(
            .work, subtype: "schedule_imported",
            title: "Imported \(shiftsToImport.count) shift\(shiftsToImport.count == 1 ? "" : "s") from schedule",
            metadata: ["shiftCount": "\(shiftsToImport.count)"]
        )

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        payrollImportStatus = "Imported \(shiftsToImport.count) shift\(shiftsToImport.count == 1 ? "" : "s") from your schedule. Review them in Saved Shifts."

        GreatSageCinematicQueue.shared.enqueue(GreatSageCinematicEvent(
            type: .importComplete, presentationScale: .standard,
            topLabel: GreatSageCinematicLineSelector.select(.success),
            mainText: "スケジュール取込完了", circleText: "Horaire importé.",
            subtitle: "\(shiftsToImport.count) shift\(shiftsToImport.count == 1 ? "" : "s") imported",
            severity: .positive, canSpeak: false, relatedLifeEventID: event.id, sourceFeature: "work",
            duration: 3.9, backgroundStyle: .successVoiced, inputSource: .imported
        ))
        showWorkShiftsList = true
        workShiftDateFilter = "all"
        pendingScheduleImportShifts = []
        allCandidateShiftLines = []
        checkedCandidateLineIDs = []
        showScheduleImportReview = false

        Task { await NextShiftCountdownManager.shared.reconcile(workHourEntries: WorkJobs.allEntries()) }
    }

    func cancelScheduleImport() {
        pendingScheduleImportShifts = []
        scheduleImportWarnings = []
        currentScheduleImportRecordID = nil
        allCandidateShiftLines = []
        checkedCandidateLineIDs = []
        showScheduleImportReview = false
        payrollImportStatus = "Schedule import cancelled. Nothing was added."
    }

    // MARK: - Review screen: manual correction

    func beginEditingImportedShift(_ shift: ParsedScheduleShift) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isAddingMissingShift = false
        editingImportedShiftID = shift.id
        editingShiftDraftDate = shift.date
        editingShiftDraftStart = shift.startTime
        editingShiftDraftEnd = shift.endTime
    }

    func beginAddingMissingShift() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        isAddingMissingShift = true
        let now = Date()
        editingShiftDraftDate = now
        editingShiftDraftStart = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? now
        editingShiftDraftEnd = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: now) ?? now
        editingImportedShiftID = UUID()
    }

    /// Opens the manual "check the lines that are actually yours" screen — every readable
    /// shift-shaped row OCR found, from every employee, pre-checked wherever the automatic name
    /// filter already picked that exact line. A user who can read the photo directly (the real
    /// case this answers: "the line for me would be the one that says Samantha on the third
    /// line") can just correct the checkboxes instead of fighting the name filter.
    func beginLineVerification() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let keptLines = Set(pendingScheduleImportShifts.map(\.sourceLine))
        checkedCandidateLineIDs = Set(allCandidateShiftLines.filter { keptLines.contains($0.sourceLine) }.map(\.id))
        showLineVerificationSheet = true
    }

    /// Replaces the pending import shifts with exactly whatever's checked — the checklist is the
    /// new source of truth once the user opens it, not an adjustment layered on top of the
    /// automatic filter's result.
    func applyLineVerification() {
        let selected = allCandidateShiftLines
            .filter { checkedCandidateLineIDs.contains($0.id) }
            .map(\.shift)
            .sorted { $0.date < $1.date }
        pendingScheduleImportShifts = selected
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        payrollImportStatus = selected.isEmpty
            ? "No lines checked — nothing will be imported."
            : "Found \(selected.count) shift\(selected.count == 1 ? "" : "s") from your checked lines. Review before importing."
        showLineVerificationSheet = false
        // Verification is the landing screen now, but the edit/confirm review screen (correct a
        // time, add a missing shift, see warnings, actually import) still follows right after it.
        showScheduleImportReview = true
    }

    func saveEditingImportedShift() {
        if isAddingMissingShift {
            let newShift = ParsedScheduleShift(
                date: editingShiftDraftDate, startTime: editingShiftDraftStart, endTime: editingShiftDraftEnd,
                confidence: .high, sourceNote: "Added manually", sourceLine: ""
            )
            pendingScheduleImportShifts.append(newShift)
            pendingScheduleImportShifts.sort { $0.date < $1.date }
        } else if let id = editingImportedShiftID, let index = pendingScheduleImportShifts.firstIndex(where: { $0.id == id }) {
            pendingScheduleImportShifts[index].date = editingShiftDraftDate
            pendingScheduleImportShifts[index].startTime = editingShiftDraftStart
            pendingScheduleImportShifts[index].endTime = editingShiftDraftEnd
            pendingScheduleImportShifts[index].confidence = .high
            pendingScheduleImportShifts[index].sourceNote = "Manually corrected"
            pendingScheduleImportShifts.sort { $0.date < $1.date }
        }
        editingImportedShiftID = nil
        isAddingMissingShift = false
    }

    func cancelEditingImportedShift() {
        editingImportedShiftID = nil
        isAddingMissingShift = false
    }

    func removeImportedShift(_ shift: ParsedScheduleShift) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        pendingScheduleImportShifts.removeAll { $0.id == shift.id }
    }

    var currentScheduleImportRecord: ScheduleImportRecord? {
        guard let id = currentScheduleImportRecordID else { return nil }
        return ScheduleImportStore.shared.record(id: id)
    }

    /// Re-runs the shared pipeline against the same saved original file — useful if the first OCR
    /// pass looked wrong and the user wants another attempt without re-picking the photo/PDF.
    func rerunScheduleOCR() {
        guard let record = currentScheduleImportRecord else { return }
        let url = ScheduleImportStore.shared.sourceFileURL(for: record)
        isImportingSchedule = true
        payrollImportStatus = "Processing schedule…"
        let workplace = workEmployerName
        let employeeName = workEmployeeName
        Task.detached(priority: .userInitiated) {
            let outcome: ScheduleImportPipeline.Outcome
            if record.sourceType == .pdf {
                outcome = await ScheduleImportPipeline.importPDF(url: url, workplaceName: workplace, employeeName: employeeName) { stage in
                    MainActor.assumeIsolated { payrollImportStatus = stage }
                }
            } else if let data = try? Data(contentsOf: url) {
                outcome = await ScheduleImportPipeline.importImage(data: data, sourceType: record.sourceType, workplaceName: workplace, employeeName: employeeName) { stage in
                    MainActor.assumeIsolated { payrollImportStatus = stage }
                }
            } else {
                await MainActor.run {
                    isImportingSchedule = false
                    payrollImportStatus = "Could not re-read the original schedule file."
                }
                return
            }
            await MainActor.run {
                isImportingSchedule = false
                applyPipelineOutcome(outcome)
            }
        }
    }

    // MARK: - Onboarding

    func onboardingProcessScheduleImage(_ data: Data) {
        onboardingIsProcessing = true
        onboardingScheduleStatus = "Reading your schedule…"
        Task.detached(priority: .userInitiated) {
            let lines = PayrollOCR.recognizedTextLines(from: data)
            let shifts = PayrollOCR.parseSchedule(lines: lines).sorted { $0.date < $1.date }
            await MainActor.run {
                onboardingIsProcessing = false
                if shifts.isEmpty {
                    onboardingScheduleStatus = "Couldn't find any shifts in that photo. Try a clearer one, or skip for now."
                } else {
                    onboardingParsedShifts = shifts
                    onboardingScheduleStatus = "Found \(shifts.count) shift\(shifts.count == 1 ? "" : "s"). Review below, then continue."
                }
            }
        }
    }

    func onboardingCommitSchedule() {
        let importedCount = onboardingParsedShifts.count
        for shift in onboardingParsedShifts {
            let totalMinutes = max(Int((shift.endTime.timeIntervalSince(shift.startTime) / 60).rounded()), 1)
            dateInput = shift.date
            hoursInput = String(totalMinutes / 60)
            minutesInput = String(totalMinutes % 60)
            noteInput = "Imported from schedule"
            onAdd()
            ScheduledShiftStore.shared.add(date: shift.date, plannedStart: shift.startTime, plannedEnd: shift.endTime, jobID: jobID)
            if shift.startTime > Date() {
                scheduleShiftStartReminders(for: shift.startTime)
            }
        }
        if importedCount > 0 {
            GreatSageReactionEngine.triggerSuccess(
                operationName: "Schedule imported.",
                secondLine: "\(importedCount) shift\(importedCount == 1 ? "" : "s") added.",
                sourceFeature: "work"
            )
        }
        onboardingParsedShifts = []
        onboardingScheduleStatus = ""
        withAnimation(WolfAnimation.layout) {
            onboardingStep = 2
        }
    }

    func onboardingProcessPayStubImage(_ data: Data) {
        onboardingIsProcessing = true
        onboardingPayStubStatus = "Reading your pay stub…"
        Task.detached(priority: .userInitiated) {
            let lines = PayrollOCR.recognizedTextLines(from: data)
            let parsed = PayrollOCR.parsePayStub(lines: lines)
            await MainActor.run {
                onboardingIsProcessing = false
                onboardingParsedPayStub = parsed
                if parsed.grossWages == nil && parsed.netPay == nil && parsed.hours == nil {
                    onboardingPayStubStatus = "Couldn't read that pay stub clearly. Try a clearer photo, or skip and enter details later."
                } else {
                    onboardingPayStubStatus = "Got it! Review the numbers below."
                }
            }
        }
    }

    func onboardingCommitPayStub() {
        defer {
            onboardingParsedPayStub = nil
            onboardingPayStubStatus = ""
            withAnimation(WolfAnimation.layout) {
                onboardingStep = 3
            }
        }
        guard let parsed = onboardingParsedPayStub else { return }
        GreatSageReactionEngine.triggerSuccess(operationName: "Pay stub recorded.", sourceFeature: "work")

        let gross = parsed.grossWages.flatMap(Double.init)
        let hours = parsed.hours.flatMap(Double.init)
        let tips = parsed.tips.flatMap(Double.init) ?? 0
        let net = parsed.netPay.flatMap(Double.init)
        let taxes = parsed.taxesAndDeductions.flatMap(Double.init)

        if let gross, let hours, hours > 0 {
            hourlyRateText = String(format: "%.2f", gross / hours)
            workLastStubGrossWages = gross
        }
        if let net {
            workLastStubNetPay = net
            if let gross {
                let totalGross = gross + tips
                if totalGross > 0 {
                    workNetPayRatio = min(max(net / totalGross, 0.55), 0.95)
                }
            }
        }
        if tips > 0 {
            workLastStubTips = tips
        }
        if let taxes {
            workLastStubTaxesAndDeductions = taxes
        }
        if let hours {
            workLastStubHours = hours
        }
        if let start = parsed.periodStart {
            workLastStubPayPeriodStart = start.timeIntervalSince1970
        }
        if let end = parsed.periodEnd {
            workLastStubPayPeriodEnd = end.timeIntervalSince1970
        }
        workPayrollImportedStubCount += 1
    }

    func completeOnboarding() {
        hasCompletedOnboarding = true
        withAnimation(WolfAnimation.layout) {
            showOnboarding = false
        }
    }

    var isClockedIn: Bool {
        workClockInTimestamp > 0
    }

    /// A real "you're here, don't forget to clock in" signal — reuses `ArrivalVisitStore`'s existing
    /// open visits (the same source `ArrivalProofScheduler.scheduleClockInPrompts` already keys off
    /// when the user physically enters a `.work`-category `MeaningfulPlace`) rather than inventing a
    /// new detection path. Not real if already clocked in.
    var hasArrivedAtWorkAwaitingClockIn: Bool {
        guard !isClockedIn else { return false }
        return ArrivalVisitStore.shared.visits.contains { visit in
            guard visit.isOpen else { return false }
            return MeaningfulPlaceStore.shared.place(withID: visit.placeID)?.category == .work
        }
    }

    var clockedInStartDate: Date? {
        guard workClockInTimestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: workClockInTimestamp)
    }

    var clockStatusText: String {
        if let clockedInStartDate {
            return "Clocked in at \(clockedInStartDate.formatted(date: .omitted, time: .shortened))"
        }
        return "Not clocked in"
    }

    var liveShiftEndDate: Date {
        if liveShiftEndTimestamp > 0 {
            return Date(timeIntervalSince1970: liveShiftEndTimestamp)
        }
        return Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: Date()) ?? Date()
    }

    var isLiveShiftOnBreak: Bool {
        liveShiftBreakStartTimestamp > 0
    }

    /// A 2–5 hour shift's 15-minute break is paid — see `BreakEntitlement`/`liveShiftBreakEntitlement`
    /// — so it must NOT reduce worked-seconds/pay the way the 30-minute unpaid break (over 5 hours)
    /// correctly does. Shifts with no break entitlement (`.none`, under 2 hours) default to treating
    /// any break the user takes anyway as unpaid, matching this function's original behavior before
    /// entitlement-awareness existed.
    var liveShiftBreakIsPaid: Bool {
        liveShiftBreakEntitlement == .paid15
    }

    func liveWorkedSeconds(now: Date) -> TimeInterval {
        guard let started = clockedInStartDate else { return 0 }
        if liveShiftBreakIsPaid {
            return max(now.timeIntervalSince(started), 0)
        }
        let activeBreak = isLiveShiftOnBreak ? max(now.timeIntervalSince1970 - liveShiftBreakStartTimestamp, 0) : 0
        return max(now.timeIntervalSince(started) - liveShiftTotalBreakSeconds - activeBreak, 0)
    }

    /// Always the real, factual break duration taken — unlike `liveWorkedSeconds`, this never zeroes
    /// out for a paid break; "how long was I on break" and "does that break reduce my pay" are two
    /// different questions.
    func liveBreakSeconds(now: Date) -> TimeInterval {
        let activeBreak = isLiveShiftOnBreak ? max(now.timeIntervalSince1970 - liveShiftBreakStartTimestamp, 0) : 0
        return max(liveShiftTotalBreakSeconds + activeBreak, 0)
    }

    func liveCurrentGrossPay(now: Date) -> Double {
        let workedHours = liveWorkedSeconds(now: now) / 3600.0
        return workedHours * hourlyRate
    }

    func expectedFinishWorkedSeconds(now: Date) -> TimeInterval {
        guard let started = clockedInStartDate else { return 0 }
        let scheduledShiftSeconds = max(liveShiftEndDate.timeIntervalSince(started), 0)
        if liveShiftBreakIsPaid {
            return scheduledShiftSeconds
        }
        let activeBreak = isLiveShiftOnBreak ? max(now.timeIntervalSince1970 - liveShiftBreakStartTimestamp, 0) : 0
        return max(scheduledShiftSeconds - liveShiftTotalBreakSeconds - activeBreak, 0)
    }

    func expectedFinishGrossPay(now: Date) -> Double {
        let finishHours = expectedFinishWorkedSeconds(now: now) / 3600.0
        return finishHours * hourlyRate
    }

    func expectedFinishNetPay(now: Date) -> Double {
        estimatedNetPay(expectedFinishGrossPay(now: now))
    }

    func completedLiveMilestones(now: Date) -> [LiveShiftMilestone] {
        guard isClockedIn else { return [] }
        let worked = liveWorkedSeconds(now: now)
        let timeLeft = max(liveShiftEndDate.timeIntervalSince(now), 0)
        let progress = liveShiftProgress(now: now)
        var milestones: [LiveShiftMilestone] = [.started]

        if worked >= 3600 { milestones.append(.firstHour) }
        if progress >= 0.25 { milestones.append(.quarter) }
        if progress >= 0.50 { milestones.append(.halfway) }
        if progress >= 0.75 { milestones.append(.threeQuarters) }
        if timeLeft <= 3600 { milestones.append(.finalHour) }
        if timeLeft <= 1800 { milestones.append(.finalThirty) }
        if timeLeft <= 600 { milestones.append(.finalTen) }
        if timeLeft <= 0 || progress >= 1.0 { milestones.append(.complete) }

        return milestones
    }

    func latestLiveMilestone(now: Date) -> LiveShiftMilestone? {
        completedLiveMilestones(now: now).last
    }

    func triggerLiveMilestoneIfNeeded(_ milestone: LiveShiftMilestone?) {
        guard let milestone, milestone != lastLiveMilestone else { return }
        lastLiveMilestone = milestone
        liveMilestoneBannerText = milestone.title
        liveMilestoneBannerIcon = milestone.icon
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
            showLiveMilestoneBanner = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                showLiveMilestoneBanner = false
            }
        }
    }

    func liveDurationText(_ seconds: TimeInterval) -> String {

        let totalSeconds = max(Int(seconds), 0)

        let hours = totalSeconds / 3600

        let minutes = (totalSeconds % 3600) / 60

        let secs = totalSeconds % 60

        if hours > 0 {

            return "\(hours)h \(minutes)m \(secs)s"

        }

        if minutes > 0 {

            return "\(minutes)m \(secs)s"

        }

        return "\(secs)s"

    }

    func scheduleLiveBreakReminder() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }

            let content = UNMutableNotificationContent()
            content.title = "Are you still on break?"
            content.body = "Don't forget to end your break."
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.categoryIdentifier = WolfNotificationCategory.alarmCategoryIdentifier

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 30 * 60, repeats: false)
            let request = UNNotificationRequest(
                identifier: "wolf.liveShift.breakReminder",
                content: content,
                trigger: trigger
            )

            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wolf.liveShift.breakReminder"])
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    print("⚠️ Failed to schedule notification \(request.identifier): \(error)")
                }
            }
        }
    }
    func scheduleShiftStartReminders(for shiftStart: Date) {
        // Unique per shift start time — a fixed identifier here would mean scheduling reminders for one
        // shift (e.g. importing several days of a schedule in one batch) cancels the ones just scheduled
        // for another, leaving only the last shift processed with working reminders. Re-saving/editing
        // the *same* shift still cleanly replaces its own prior reminders, since the identifier is the
        // same in that case.
        let idSuffix = String(Int(shiftStart.timeIntervalSince1970))
        let reminders: [(minutes: Int, title: String, body: String, identifier: String)] = [
            (
                60,
                "Work starts in 1 hour",
                "Your shift starts in about 1 hour. A future Wolf update will tell you exactly what time to leave based on traffic and travel time.",
                "wolf.shift.startReminder.60.\(idSuffix)"
            ),
            (
                45,
                "Work starts in 45 minutes",
                "Your shift starts in about 45 minutes. Start wrapping up so you can head out soon.",
                "wolf.shift.startReminder.45.\(idSuffix)"
            ),
            (
                15,
                "🚗 Leave now",
                "Your shift starts in 15 minutes — time to leave. Future Wolf updates will recommend exactly when to leave based on live travel time.",
                "wolf.shift.startReminder.15.\(idSuffix)"
            )
        ]

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }

            UNUserNotificationCenter.current().removePendingNotificationRequests(
                withIdentifiers: reminders.map { $0.identifier }
            )

            for reminder in reminders {
                let fireDate = shiftStart.addingTimeInterval(Double(-reminder.minutes * 60))
                let interval = fireDate.timeIntervalSinceNow
                guard interval > 1 else { continue }

                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default
                content.interruptionLevel = .timeSensitive
                content.categoryIdentifier = WolfNotificationCategory.alarmCategoryIdentifier

                let trigger = UNTimeIntervalNotificationTrigger(
                    timeInterval: interval,
                    repeats: false
                )

                let request = UNNotificationRequest(
                    identifier: reminder.identifier,
                    content: content,
                    trigger: trigger
                )

                UNUserNotificationCenter.current().add(request) { error in
                    if let error {
                        print("⚠️ Failed to schedule notification \(request.identifier): \(error)")
                    }
                }
            }
        }
    }
    func scheduleShiftEndingReminder(for plannedEnd: Date) {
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
            let request = UNNotificationRequest(
                identifier: "wolf.liveShift.shiftEndingSoon",
                content: content,
                trigger: trigger
            )

            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wolf.liveShift.shiftEndingSoon"])
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    print("⚠️ Failed to schedule notification \(request.identifier): \(error)")
                }
            }
        }
    }

    func scheduleForgotClockOutReminder(for plannedEnd: Date) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }

            let fireDate = plannedEnd.addingTimeInterval(15 * 60)
            let interval = fireDate.timeIntervalSinceNow
            guard interval > 1 else { return }

            let content = UNMutableNotificationContent()
            content.title = "Forgot to clock out?"
            content.body = "Your planned shift ended about 15 minutes ago. If you're done working, don't forget to clock out."
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.categoryIdentifier = WolfNotificationCategory.alarmCategoryIdentifier

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            let request = UNNotificationRequest(
                identifier: "wolf.liveShift.clockOutReminder",
                content: content,
                trigger: trigger
            )

            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wolf.liveShift.clockOutReminder"])
            UNUserNotificationCenter.current().add(request) { error in
                if let error {
                    print("⚠️ Failed to schedule notification \(request.identifier): \(error)")
                }
            }
        }
    }

    func cancelLiveBreakReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["wolf.liveShift.breakReminder"])
    }

    func cancelAllWorkNotifications() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            "wolf.liveShift.breakReminder",
            "wolf.liveShift.shiftEndingSoon",
            "wolf.liveShift.clockOutReminder",
            "wolf.shift.startReminder.60",
            "wolf.shift.startReminder.45",
            "wolf.shift.startReminder.15"
        ])
    }

    func liveShiftProgress(now: Date) -> Double {
        guard isClockedIn, let started = clockedInStartDate else { return 0 }
        let totalShiftSeconds = max(liveShiftEndDate.timeIntervalSince(started), 60)
        let worked = liveWorkedSeconds(now: now)
        return min(max(worked / totalShiftSeconds, 0), 1)
    }


    func setLiveShiftEndDate(_ newDate: Date) {
        liveShiftEndTimestamp = newDate.timeIntervalSince1970
        if isClockedIn {
            scheduleShiftEndingReminder(for: newDate)
        }
        updateLiveActivity(now: Date(), force: true)
    }

    func setLiveShiftStartDate(_ newDate: Date) {
        let clamped = min(newDate, Date())
        workClockInTimestamp = clamped.timeIntervalSince1970
        updateLiveActivity(now: Date(), force: true)
    }

    func setLiveBreakStartDate(_ newDate: Date) {
        if isLiveShiftOnBreak {
            liveShiftBreakStartTimestamp = newDate.timeIntervalSince1970
            breakStartedAt = newDate
        } else if let breakEnd = lastCompletedBreakEnd {
            lastCompletedBreakStart = newDate
            liveShiftTotalBreakSeconds = max(breakEnd.timeIntervalSince(newDate), 0)
        }
        updateLiveActivity(now: Date(), force: true)
    }

    func setLiveBreakEndDate(_ newDate: Date) {
        guard !isLiveShiftOnBreak, let breakStart = lastCompletedBreakStart else { return }
        lastCompletedBreakEnd = newDate
        liveShiftTotalBreakSeconds = max(newDate.timeIntervalSince(breakStart), 0)
        updateLiveActivity(now: Date(), force: true)
    }

    func addManualBreak(start: Date, end: Date) {
        guard !isLiveShiftOnBreak else { return }
        let clampedEnd = max(end, start)
        lastCompletedBreakStart = start
        lastCompletedBreakEnd = clampedEnd
        liveShiftTotalBreakSeconds = max(clampedEnd.timeIntervalSince(start), 0)
        updateLiveActivity(now: Date(), force: true)
    }

    func removeManualBreak() {
        lastCompletedBreakStart = nil
        lastCompletedBreakEnd = nil
        liveShiftTotalBreakSeconds = 0
        updateLiveActivity(now: Date(), force: true)
    }

    func discardLiveShift() {
        cancelAllWorkNotifications()
        let elapsedMinutes = Int(liveWorkedSeconds(now: Date()) / 60)
        let pay = liveCurrentGrossPay(now: Date())
        endLiveActivity(elapsedMinutes: elapsedMinutes, estimatedPay: pay)

        workClockInTimestamp = 0
        liveShiftBreakStartTimestamp = 0
        liveShiftTotalBreakSeconds = 0
        breakStartedAt = nil
        lastCompletedBreakStart = nil
        lastCompletedBreakEnd = nil
        lastCompletedBreakStartWorkedSeconds = 0
        lastLiveMilestone = nil
        showLiveShiftEditor = false
        jobDefaults.set(false, forKey: "workShiftWasAutoStarted")
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        syncWidgetSnapshot(now: Date())
    }

    func setLiveShiftEndPreset(hoursFromNow: Double? = nil, hour: Int? = nil, minute: Int = 0) {
        let now = Date()
        let calendar = Calendar.current

        if let hoursFromNow {
            liveShiftEndTimestamp = now.addingTimeInterval(hoursFromNow * 3600).timeIntervalSince1970
            return
        }

        if let hour {
            var preset = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now) ?? now.addingTimeInterval(8 * 3600)
            if preset <= now {
                preset = now.addingTimeInterval(8 * 3600)
            }
            liveShiftEndTimestamp = preset.timeIntervalSince1970
        }
    }

    func liveClockIn() {
        let now = Date()
        let calendar = Calendar.current
        let selectedStartParts = calendar.dateComponents([.hour, .minute], from: startTime)
        var selectedStart = calendar.date(
            bySettingHour: selectedStartParts.hour ?? calendar.component(.hour, from: now),
            minute: selectedStartParts.minute ?? calendar.component(.minute, from: now),
            second: 0,
            of: now
        ) ?? now

        if selectedStart > now {
            selectedStart = now
        }
        let selectedStartAge = now.timeIntervalSince(selectedStart)
        let selectedStartLooksLikeManualDefault =
            calendar.component(.hour, from: selectedStart) == 7 &&
            calendar.component(.minute, from: selectedStart) == 0 &&
            selectedStartAge > 3 * 60 * 60

        if selectedStartLooksLikeManualDefault {
            selectedStart = now
        }

        workClockInTimestamp = selectedStart.timeIntervalSince1970
        jobDefaults.set(false, forKey: "workShiftWasAutoStarted")
        dateInput = selectedStart
        startTime = selectedStart
        breakStartTime = selectedStart
        breakEndTime = selectedStart
        showLiveShiftEditor = false
        showWorkShiftsList = true
        workShiftDateFilter = "today"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            onRequestScroll("work-live-shift")
        }
        let savedEnd = liveShiftEndTimestamp > 0 ? Date(timeIntervalSince1970: liveShiftEndTimestamp) : nil
        let savedEndIsToday = savedEnd.map { calendar.isDate($0, inSameDayAs: now) } ?? false

        if liveShiftEndTimestamp == 0 || !savedEndIsToday || liveShiftEndDate <= now {
            var fallbackEnd = calendar.date(bySettingHour: 17, minute: 30, second: 0, of: now) ?? now.addingTimeInterval(8 * 3600)
            if fallbackEnd <= now {
                fallbackEnd = now.addingTimeInterval(8 * 3600)
            }
            liveShiftEndTimestamp = fallbackEnd.timeIntervalSince1970
        }
        scheduleShiftEndingReminder(for: liveShiftEndDate)

        liveShiftBreakStartTimestamp = 0
        liveShiftTotalBreakSeconds = 0
        breakStartedAt = nil
        lastCompletedBreakStart = nil
        lastCompletedBreakEnd = nil
        lastCompletedBreakStartWorkedSeconds = 0
        lastLiveMilestone = nil
        triggerLiveMilestoneIfNeeded(.started)
        startLiveActivityIfNeeded()
        syncWidgetSnapshot(now: now)
        // Captured before recording this clock-in, so the new event can't bias its own comparison.
        let isOnTime = WorkTimingHeuristics.isOnTime(clockInDate: selectedStart, priorEvents: LifeEventStore.shared.events)
        let clockInEvent = LifeEventStore.shared.record(.work, subtype: "clock_in", title: "Clocked in")
        if isOnTime == true {
            LifeEventStore.shared.record(.work, subtype: "on_time_clock_in", title: "Clocked in on time")
        }
        ArrivalProofScheduler.cancelClockInPrompts()

        GreatSageCinematicQueue.shared.enqueue(GreatSageCinematicEvent(
            type: .clockIn, presentationScale: .compact,
            topLabel: GreatSageCinematicLineSelector.select(.clockIn),
            mainText: "出勤記録", circleText: "Entrée enregistrée.",
            severity: .positive, relatedLifeEventID: clockInEvent.id, sourceFeature: "work"
        ))
    }

    /// Deliberately does NOT enqueue a Great Sage manifestation, unlike `liveClockIn()` — this
    /// function already triggers its own celebration UI (`showClockOutRewardPopup`/
    /// `showShiftCompleteBurst` below), and stacking a second Great Sage appearance on top would be
    /// a real double-celebration collision, not added variety. Revisit if that popup is ever folded
    /// into the manifestation system instead of coexisting with it.
    func liveClockOut(now: Date = Date()) {
        cancelAllWorkNotifications()
        guard let started = clockedInStartDate else {
            workClockInTimestamp = 0
            liveShiftBreakStartTimestamp = 0
            liveShiftTotalBreakSeconds = 0
            return
        }

        if isLiveShiftOnBreak {
            liveShiftTotalBreakSeconds += max(now.timeIntervalSince1970 - liveShiftBreakStartTimestamp, 0)
            if let breakStartedAt {
                lastCompletedBreakStart = breakStartedAt
                lastCompletedBreakEnd = now
            }
            breakStartedAt = nil
        }

        let worked = liveShiftBreakIsPaid
            ? max(now.timeIntervalSince(started), 0)
            : max(now.timeIntervalSince(started) - liveShiftTotalBreakSeconds, 0)
        let totalMinutes = max(Int(ceil(worked / 60.0)), 1)
        let breakMinutes = max(Int(ceil(liveShiftTotalBreakSeconds / 60.0)), 0)
        let finalGrossPay = worked / 3600.0 * hourlyRate
        let finalNetPay = estimatedNetPay(finalGrossPay)
        let finalMilestones = completedLiveMilestones(now: now)
        let rewardBreakStart = lastCompletedBreakStart
        let rewardBreakEnd = lastCompletedBreakEnd
        let rewardWorkedBeforeBreak = lastCompletedBreakStartWorkedSeconds
        let reward = LiveShiftReward(
            started: started,
            clockedOut: now,
            scheduledEnd: liveShiftEndDate,
            workedSeconds: worked,
            breakSeconds: liveShiftTotalBreakSeconds,
            grossPay: finalGrossPay,
            netPay: finalNetPay,
            breakStart: rewardBreakStart,
            breakEnd: rewardBreakEnd,
            workedBeforeBreakSeconds: rewardWorkedBeforeBreak,
            completedMilestones: finalMilestones
        )
        let rangeLine = "SHIFT_RANGE:\(shiftRangeText(start: started, end: now))"
        let breakRangeLine: String? = {
            guard let rewardBreakStart, let rewardBreakEnd else { return nil }
            return "BREAK_RANGE:\(rewardBreakStart.formatted(date: .omitted, time: .shortened)) – \(rewardBreakEnd.formatted(date: .omitted, time: .shortened))"
        }()
        let unpaidBreakLine = breakMinutes > 0 ? "UNPAID_BREAK:\(breakMinutes)m" : nil
        let breakLine = breakMinutes > 0 ? "Live shift timer • Break: \(liveDurationText(liveShiftTotalBreakSeconds))" : "Live shift timer"

        endLiveActivity(elapsedMinutes: totalMinutes, estimatedPay: finalGrossPay)

        // Voice of the World's terse system announcement, additive to (not instead of) the reward
        // popup below — the popup is Great Sage-flavored detail ("here's what you earned"), this is
        // the free, one-line "something meaningful just completed" beat.
        GreatSageCinematicQueue.shared.enqueue(.voiceOfTheWorld(.objectiveCompleted, sourceFeature: "work"))

        dateInput = started
        startTime = started
        endTime = now
        hoursInput = String(totalMinutes / 60)
        minutesInput = String(totalMinutes % 60)
        subtractThirtyMinuteBreak = false
        noteInput = [rangeLine, breakRangeLine, unpaidBreakLine, breakLine]
            .compactMap { $0 }
            .joined(separator: "\n")
        isEditingShiftForm = false
        editingShiftEntry = nil
        showWorkShiftDetails = false
        showWorkShiftsList = true
        workShiftDateFilter = "fourteen"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            onRequestScroll("work-saved-shifts")
        }
        showLiveShiftTimer = false

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            showLiveShiftSavedBanner = true
            showShiftCompleteBurst = true
        }
        clockOutReward = reward
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            showClockOutRewardPopup = true
        }

        onAdd()

        newlySavedShiftDate = started

        resetShiftFormInputs()
        workClockInTimestamp = 0
        liveShiftBreakStartTimestamp = 0
        liveShiftTotalBreakSeconds = 0
        breakStartedAt = nil
        jobDefaults.set(false, forKey: "workShiftWasAutoStarted")
        syncWidgetSnapshot(now: Date())
        LifeEventStore.shared.record(.work, subtype: "clock_out", title: "Clocked out — \(totalMinutes / 60)h \(totalMinutes % 60)m")
        lastCompletedBreakStart = nil
        lastCompletedBreakEnd = nil
        lastCompletedBreakStartWorkedSeconds = 0
        lastLiveMilestone = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                showShiftCompleteBurst = false
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                showLiveShiftSavedBanner = false
                newlySavedShiftDate = nil
            }
        }
    }

    func toggleLiveBreak(now: Date = Date()) {
        if isLiveShiftOnBreak {
            liveShiftTotalBreakSeconds += max(now.timeIntervalSince1970 - liveShiftBreakStartTimestamp, 0)
            liveShiftBreakStartTimestamp = 0
            if let breakStartedAt {
                lastCompletedBreakStart = breakStartedAt
                lastCompletedBreakEnd = now
            }
            breakStartedAt = nil
            cancelLiveBreakReminder()
        } else {
            liveShiftBreakStartTimestamp = now.timeIntervalSince1970
            breakStartedAt = now
            lastCompletedBreakStartWorkedSeconds = liveWorkedSeconds(now: now)
            scheduleLiveBreakReminder()
        }
        updateLiveActivity(now: now, force: true)
    }

    /// Thin wrapper — `WorkShiftStore.shared` is the single owner of the actual
    /// `Activity<WolfWorkActivityAttributes>` reference (see `WorkShiftStore.swift`), so a shift
    /// started from a background entry point (notification action, CoreLocation arrival) and one
    /// started from this manual UI flow always resolve to the same running Activity instead of each
    /// tracking (and potentially losing track of) their own.
    func startLiveActivityIfNeeded() {
        guard isFirstJob else { return }
        let now = Date()
        WorkShiftStore.shared.startLiveActivityIfNeeded(
            shiftName: workEmployerName,
            hourlyRate: safeInt(hourlyRate),
            startDate: clockedInStartDate ?? now,
            initialState: WolfWorkActivityAttributes.ContentState(
                elapsedMinutes: Int(liveWorkedSeconds(now: now) / 60),
                estimatedPay: liveCurrentGrossPay(now: now),
                status: isLiveShiftOnBreak ? "On Break" : "Active",
                shiftEndDate: liveShiftEndDate
            )
        )
    }

    func updateLiveActivity(now: Date, force: Bool = false) {
        guard isFirstJob, force || now.timeIntervalSince(lastLiveActivityPushDate) >= 30 else { return }
        lastLiveActivityPushDate = now

        WorkShiftStore.shared.updateLiveActivity(WolfWorkActivityAttributes.ContentState(
            elapsedMinutes: Int(liveWorkedSeconds(now: now) / 60),
            estimatedPay: liveCurrentGrossPay(now: now),
            status: isLiveShiftOnBreak ? "On Break" : "Active",
            shiftEndDate: liveShiftEndDate
        ))

        syncWidgetSnapshot(now: now)
    }

    func syncWidgetSnapshot(now: Date) {
        guard isFirstJob else { return }
        let stores = [WolfAppGroup.defaults, UserDefaults.standard]

        let activeShiftMinutes = isClockedIn ? max(Int(now.timeIntervalSince(Date(timeIntervalSince1970: workClockInTimestamp))) / 60, 0) : 0
        let todayPay = Double(todayMinutes + activeShiftMinutes) / 60.0 * hourlyRate

        for store in stores {
            store.set(todayPay, forKey: "todayEstimatedPay")
            store.set(isClockedIn, forKey: "isClockedIn")
            store.set(liveShiftEndDate.timeIntervalSince1970, forKey: "liveShiftEndTimestamp")
        }

        WidgetCenter.shared.reloadAllTimelines()
    }

    func endLiveActivity(elapsedMinutes: Int, estimatedPay: Double) {
        guard isFirstJob else { return }
        WorkShiftStore.shared.endLiveActivity(elapsedMinutes: elapsedMinutes, estimatedPay: estimatedPay)
    }

    func reconcileLiveActivityOnLaunch() {
        guard isClockedIn else { return }
        startLiveActivityIfNeeded()
        updateLiveActivity(now: Date(), force: true)
    }

    private static var didRegisterLiveShiftFont = false

    func registerLiveShiftFontIfNeeded() {
        guard !Self.didRegisterLiveShiftFont else { return }
        Self.didRegisterLiveShiftFont = true

        guard let fontURL = WolfPhoneAssets.url(name: "Birds of Paradise И PERSONAL USE ONLY", extension: "ttf"),
              let provider = CGDataProvider(url: fontURL as CFURL),
              let font = CGFont(provider) else {
            return
        }

        CTFontManagerRegisterGraphicsFont(font, nil)
    }

    func liveShiftFont(_ size: CGFloat) -> Font {
        registerLiveShiftFontIfNeeded()
        return .custom("BirdsofParadise-PersonaluseOnly", size: size)
    }

}
