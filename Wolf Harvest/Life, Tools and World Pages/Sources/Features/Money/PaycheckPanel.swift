import SwiftUI
import PhotosUI

/// Paycheck verification, moved out of `WorkHoursPanel` so it lives inside the unified Money panel
/// instead. Declares its own `@AppStorage` for every `workLastStub*`/payroll-profile key rather than
/// receiving them as bindings — those keys are also still declared in `WorkHoursPanel` (now only for
/// `estimatedNetPay`/`learnedTakeHomeRatio`, still needed there for shift-earnings math), and
/// `@AppStorage` shares the same underlying storage across any struct that declares the same key, so
/// both stay in sync automatically with zero coupling between the two views.
struct PaycheckPanel: View {
    let entries: [WorkHourEntry]
    let theme: WolfTheme
    /// `true` = only the verification card (the collapsed Work card shows JUST the two verify
    /// buttons / the report); `false` = the full picture (estimated net, payday, breakdown) above it.
    var compact = false
    /// The Work job whose paychecks these are; its settings come from the column's default AppStorage.
    var jobID: String = WorkJobs.firstID
    private var jobDefaults: UserDefaults { WorkJobs.defaults(for: jobID) }

    @AppStorage("uiTextScale", store: .standard) var uiTextScale: Double = 1.0
    @AppStorage("workHourlyRateText") var hourlyRateText = ""
    @AppStorage("workNetPayRatio") var workNetPayRatio: Double = 0.832
    @AppStorage("workTypicalPayPeriodDays") var workTypicalPayPeriodDays = 14
    @AppStorage("workPayrollImportedStubCount") var workPayrollImportedStubCount = 1
    @AppStorage("workLastStubHours") var workLastStubHours = 0.0
    @AppStorage("workLastStubGrossWages") var workLastStubGrossWages = 0.0
    @AppStorage("workLastStubTips") var workLastStubTips = 0.0
    @AppStorage("workLastStubNetPay") var workLastStubNetPay = 0.0
    @AppStorage("workLastStubTaxesAndDeductions") var workLastStubTaxesAndDeductions = 0.0
    @AppStorage("workLastStubPayPeriodStart") var workLastStubPayPeriodStart = 0.0
    @AppStorage("workLastStubPayPeriodEnd") var workLastStubPayPeriodEnd = 0.0
    @AppStorage("workLastStubDepositDate") var workLastStubDepositDate = 0.0
    // Learned from the real pay-period dates OCR reads off each verified paycheck (or entered
    // manually) — replaces the old hardcoded 14-day assumption the mini-overview's "Paycheck Window"
    // box used to make. Default 14 matches that prior behavior until a real paycheck teaches it
    // otherwise, same "own copy, same key `WorkHoursPanel` reads" pattern this file already uses for
    // every other `workLastStub*` field above.
    @AppStorage("workLearnedPayPeriodDays") var workLearnedPayPeriodDays = 14

    // Persisted like the draft money fields below (NOT @State): a permission dialog or tab
    // switch recreates this view mid-review, and @State dates silently reset to "today" —
    // that's a wrong period end the user can't explain. 0 = not set.
    @AppStorage("paycheckDraftStartStamp") var paycheckDraftStartStamp = 0.0
    @AppStorage("paycheckDraftEndStamp") var paycheckDraftEndStamp = 0.0
    @AppStorage("paycheckDraftPayDateStamp") var paycheckDraftPayDateStamp = 0.0
    var paycheckStartDate: Date {
        get { paycheckDraftStartStamp > 0 ? Date(timeIntervalSince1970: paycheckDraftStartStamp) : Calendar.current.startOfDay(for: Date()) }
        nonmutating set { paycheckDraftStartStamp = newValue.timeIntervalSince1970 }
    }
    var paycheckEndDate: Date {
        get { paycheckDraftEndStamp > 0 ? Date(timeIntervalSince1970: paycheckDraftEndStamp) : Calendar.current.startOfDay(for: Date()) }
        nonmutating set { paycheckDraftEndStamp = newValue.timeIntervalSince1970 }
    }
    /// The pay date printed on THIS stub (OCR-detected or set via the "Paid" button). When
    /// present it becomes the confirmed deposit anchor at verify time, so the pay delay
    /// (pay date − period end) is learned from the real document instead of a rolled estimate.
    var paycheckPayDate: Date? {
        get { paycheckDraftPayDateStamp > 0 ? Date(timeIntervalSince1970: paycheckDraftPayDateStamp) : nil }
        nonmutating set { paycheckDraftPayDateStamp = newValue?.timeIntervalSince1970 ?? 0 }
    }
    @State var showPaycheckStartPicker = false
    @State var showPaycheckEndPicker = false
    @State var showPaycheckPayDatePicker = false
    @State var showNextPaydayPicker = false
    // Persisted drafts (NOT @State): a permission dialog or tab switch used to recreate this
    // view and wipe the OCR'd/typed values mid-review — Verify then read empty fields and
    // printed a $0-everything report. Empty string = genuinely not entered, never a fake default.
    @AppStorage("paycheckDraftHours") var paycheckPaidHoursText = ""
    @AppStorage("paycheckDraftGross") var paycheckGrossWagesText = ""
    @AppStorage("paycheckDraftTips") var paycheckReportedTipsText = ""
    @AppStorage("paycheckDraftTaxes") var paycheckTaxesDeductionsText = ""
    @AppStorage("paycheckDraftNet") var paycheckNetReceivedText = ""
    @State var paycheckVerificationStatus = ""
    /// The verification flow's one source of truth: buttons first, then (after an import or
    /// choosing manual) the review fields with a big Verify — the old layout showed everything
    /// at once and, worse, an AI import changed NOTHING visible (the OCR filled fields that only
    /// rendered in manual mode, and its status line matched no display condition).
    enum PaycheckVerifyStage: String { case buttons, review }
    @AppStorage("paycheckVerifyStageRaw") private var paycheckVerifyStageRaw = PaycheckVerifyStage.buttons.rawValue
    var paycheckVerifyStage: PaycheckVerifyStage {
        get { PaycheckVerifyStage(rawValue: paycheckVerifyStageRaw) ?? .buttons }
        nonmutating set { paycheckVerifyStageRaw = newValue.rawValue }
    }
    @State var showPayStubCamera = false
    @State var showPayStubPhotoPicker = false
    @State var selectedPayStubImportItem: PhotosPickerItem? = nil
    @State var importedPayStubImageData: Data? = nil
    /// Every paycheck ever verified, newest first — the little history cards in the
    /// verification card. Grows by one on each successful Verify.
    #if os(macOS)
    @CodableAppStorage("verifiedPaycheckRecordsV1", store: nil) var verifiedPaychecks: [VerifiedPaycheckRecord] = []
    #else
    @CodableAppStorage("verifiedPaycheckRecordsV1") var verifiedPaychecks: [VerifiedPaycheckRecord] = []
    #endif
    /// One-shot: seed the history with the already-verified stub the `workLastStub*` keys
    /// remember, so the list doesn't start empty on a device that has verified before.
    @AppStorage("verifiedPaycheckBackfillV1") var verifiedPaycheckBackfillDone = false
    /// Full-screen zoom on the imported stub — the cross-check the review stage owes the user.
    @State var showStubLightbox = false
    /// A real, confirmed bug fix: "Start Over" used to wipe every typed field (hours, gross, tips,
    /// taxes, net, imported stub photo) with a single unconfirmed tap — the same destructive-action
    /// pattern `ExpenseDetailView`'s delete already guards with a confirmation. Only asks when
    /// there's actually something to lose (`hasEnteredPaycheckData`); an empty review form clears
    /// silently, same as before.
    @State var showStartOverConfirm = false
    /// Tapping a history card opens this record's full breakdown in a sheet.
    @State var selectedVerifiedPaycheck: VerifiedPaycheckRecord? = nil
    @State var showRecordStubLightbox = false

    // MARK: - Body

    var body: some View {
        // The header pairs the upcoming payday with the period it PAYS FOR (usually the period
        // that just ended — Jun 26–Jul 9 pays Jul 15 while Jul 10–23 is still collecting), all
        // derived from the last verified stub via `WolfPayPeriodClock`. Verify re-anchors the
        // clock, so both change together off the imported paycheck.
        let calendar = Calendar.current
        let coveredStart = upcomingPayday?.coveredStart ?? currentPayPeriodStart
        let coveredEnd = upcomingPayday?.coveredEnd ?? currentPayPeriodEnd
        let coveredEntries = entriesInWindow(coveredStart, coveredEnd)
        let coveredMinutes = coveredEntries.reduce(0) { $0 + paidMinutes(for: $1) }
        let coveredGross = Double(coveredMinutes) / 60.0 * hourlyRate
        let payrollDelayDays = max(calendar.dateComponents([.day], from: calendar.startOfDay(for: coveredEnd), to: calendar.startOfDay(for: editableNextPaydayDate)).day ?? 0, 0)
        let coveredText = "\(shortDateText(coveredStart)) – \(shortDateText(coveredEnd))"
        // Progress runs from the covered window's first day all the way to PAYDAY (not to the
        // window's end) — "how far along is the money that's landing next", one story, no
        // second period muddying it.
        let paydayProgressTotal = max(editableNextPaydayDate.timeIntervalSince(coveredStart), 1)
        let paydayProgress = min(max(Date().timeIntervalSince(coveredStart) / paydayProgressTotal, 0), 1)

        VStack(alignment: .leading, spacing: 12) {
            if !compact {
            Text("Estimated Net Pay")
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.78))
                .tracking(0.7)

            Text(moneyText(coveredGross * learnedTakeHomeRatio))
                .font(wolfFont(34, weight: .bold))
                .foregroundColor(.green)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text("Expected on \(editableNextPaydayDate.formatted(date: .abbreviated, time: .omitted)) • \(paydayCountdownSummaryText)")
                .font(wolfFont(12, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)

            ProgressView(value: paydayProgress)
                .tint(theme.main)

            Button {
                showNextPaydayPicker = true
            } label: {
                HStack(spacing: 8) {
                    Label("Payday", systemImage: "calendar")

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(editableNextPaydayDate.formatted(date: .abbreviated, time: .omitted))
                            .font(wolfFont(11, weight: .regular))
                            .foregroundColor(theme.accent)

                        Text("pays for \(coveredText)")
                            .font(adaptiveFont(10, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent.opacity(0.7))
                    }

                    Text("Edit")
                        .font(adaptiveFont(10, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 7)
                        .background(theme.accent.opacity(0.12))
                        .clipShape(Capsule())

                    Image(systemName: "chevron.right")
                        .font(adaptiveFont(11, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent)
                }
                .padding(10)
                .background(theme.main.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)

            VStack(spacing: 0) {
                paycheckInfoRow("Hours Included", "\(decimalHoursText(Double(coveredMinutes) / 60.0)) from \(coveredEntries.count) shifts")
                paycheckInfoRow("Gross Pay", "\(moneyText(coveredGross)) before taxes")
                paycheckInfoRow("Tips", "Not included yet")
                paycheckInfoRow("Pays For", coveredText)
                paycheckInfoRow("Deposit Timing", "About \(payrollDelayDays) days after period ends")
                paycheckInfoRow("Progress", "\(Int(paydayProgress * 100))% of the way to payday")
                paycheckInfoRow("Payday In", paydayDaysLeft == 0 ? "Today" : "\(paydayDaysLeft) day\(paydayDaysLeft == 1 ? "" : "s")")
            }
            .harvestInnerTile(theme, corner: 13)
            }

            paycheckVerificationCard()
        }
        .id("money-paycheck")
        .sheet(item: $selectedVerifiedPaycheck) { record in
            verifiedPaycheckDetailSheet(record)
        }
        .sheet(isPresented: $showPaycheckStartPicker) {
            NavigationStack {
                VStack(spacing: 12) {
                    DatePicker(
                        "Pay period start",
                        selection: Binding(get: { paycheckStartDate }, set: { paycheckStartDate = $0 }),
                        displayedComponents: .date
                    )
                        .datePickerStyle(.graphical)
                        .tint(theme.accent)
                        .padding()
                }
                .navigationTitle("Paycheck Start")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showPaycheckStartPicker = false }
                            .font(adaptiveFont(14, weight: .regular, design: .serif, theme: theme))
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPaycheckEndPicker) {
            NavigationStack {
                VStack(spacing: 12) {
                    DatePicker(
                        "Pay period end",
                        selection: Binding(get: { paycheckEndDate }, set: { paycheckEndDate = $0 }),
                        displayedComponents: .date
                    )
                        .datePickerStyle(.graphical)
                        .tint(theme.accent)
                        .padding()
                }
                .navigationTitle("Paycheck End")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showPaycheckEndPicker = false }
                            .font(adaptiveFont(14, weight: .regular, design: .serif, theme: theme))
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showPaycheckPayDatePicker) {
            NavigationStack {
                VStack(spacing: 12) {
                    DatePicker(
                        "Pay date printed on the stub",
                        selection: Binding(get: { paycheckPayDate ?? defaultStubPayDate }, set: { paycheckPayDate = $0 }),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .tint(theme.accent)
                    .padding()
                }
                .navigationTitle("Stub Pay Date")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showPaycheckPayDatePicker = false }
                            .font(adaptiveFont(14, weight: .regular, design: .serif, theme: theme))
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showNextPaydayPicker) {
            NavigationStack {
                VStack(spacing: 12) {
                    DatePicker(
                        "Next payday",
                        selection: Binding(get: { editableNextPaydayDate }, set: { editableNextPaydayDate = $0 }),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .tint(theme.accent)
                    .padding()
                }
                .navigationTitle("Next Payday")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showNextPaydayPicker = false }
                            .font(adaptiveFont(14, weight: .regular, theme: theme))
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: selectedPayStubImportItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        importedPayStubImageData = data
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        selectedPayStubImportItem = nil
                        processPayStubOCR(data)
                    }
                } else {
                    await MainActor.run {
                        paycheckVerificationStatus = "Could not import that pay stub image. Try another photo."
                        selectedPayStubImportItem = nil
                    }
                }
            }
        }
        .photosPicker(isPresented: $showPayStubPhotoPicker, selection: $selectedPayStubImportItem, matching: .images)
        .fullScreenCover(isPresented: $showPayStubCamera) {
            CameraCaptureView(
                onCapture: { data in
                    showPayStubCamera = false
                    importedPayStubImageData = data
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    processPayStubOCR(data)
                },
                onCancel: { showPayStubCamera = false }
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Verification card

    private var isShowingVerifiedReport: Bool {
        paycheckVerificationStatus.contains("Paycheck Verified") || paycheckVerificationStatus.contains("Difference Found")
    }

    @ViewBuilder
    func paycheckVerificationCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("✓ Paycheck Verification™")
                .font(adaptiveFont(15, weight: .regular, theme: theme))
                .foregroundColor(theme.main)

            if isShowingVerifiedReport {
                // DONE: the report + the way back in. Buttons stay hidden — the job's finished
                // until the next stub exists.
                paycheckVerificationReport()

                HStack(spacing: 8) {
                    // The way back: reopens the review form with every value still in place —
                    // for "I might have typed something wrong" (requested). The ✕ up top is
                    // "I'm done reading": it clears everything and lands on the summary.
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(WolfAnimation.standard) {
                            paycheckVerificationStatus = "Fix anything that was entered wrong, then Verify again."
                            paycheckVerifyStage = .review
                        }
                    } label: {
                        Text("Edit Numbers")
                            .font(adaptiveFont(12, weight: .regular, theme: theme))
                            .padding(.vertical, 10)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(NeonButtonStyle(primary: false, theme: theme))

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        resetVerificationFlow()
                    } label: {
                        Label("Verify Next Paycheck", systemImage: "arrow.clockwise")
                            .font(adaptiveFont(12, weight: .bold, theme: theme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(NeonButtonStyle(primary: true, theme: theme))
                }
            } else {
                switch paycheckVerifyStage {
                case .buttons:
                    Text("Import a photo of your pay stub — AI reads it and checks it against your logged shifts. Or type it in yourself.")
                        .font(adaptiveFont(11, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)

                    paycheckVerificationModeButtons()

                    if !paycheckVerificationStatus.isEmpty {
                        Text(paycheckVerificationStatus)
                            .font(adaptiveFont(11, weight: .medium, theme: theme))
                            .foregroundColor(theme.accent.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case .review:
                    // REVIEW: OCR (or the user) filled the numbers — check them, then Verify.
                    if !paycheckVerificationStatus.isEmpty {
                        Text(paycheckVerificationStatus)
                            .font(adaptiveFont(11, weight: .medium, theme: theme))
                            .foregroundColor(theme.accent.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(9)
                            .background(theme.accent.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    // The stub itself, right next to the numbers it produced — tap to zoom and
                    // cross-check any figure the OCR read (or missed).
                    if let importedPayStubImageData, let stubImage = UIImage(data: importedPayStubImageData) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showStubLightbox = true
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                Image(uiImage: stubImage)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 180)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Label("Click to zoom", systemImage: "magnifyingglass")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Capsule())
                                    .padding(6)
                            }
                        }
                        .buttonStyle(.plain)
                        .fullScreenCover(isPresented: $showStubLightbox) {
                            ZStack(alignment: .topLeading) {
                                Color.black.ignoresSafeArea()
                                ZoomableImageView(image: stubImage)
                                    .ignoresSafeArea()
                                Button {
                                    showStubLightbox = false
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 28))
                                        .foregroundColor(.white.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .padding(16)
                            }
                        }
                    }

                    paycheckManualEntryFields()

                    HStack(spacing: 8) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if hasEnteredPaycheckData {
                                showStartOverConfirm = true
                            } else {
                                resetVerificationFlow()
                            }
                        } label: {
                            Text("Start Over")
                                .font(adaptiveFont(12, weight: .regular, theme: theme))
                                .padding(.vertical, 10)
                                .padding(.horizontal, 14)
                        }
                        .buttonStyle(NeonButtonStyle(primary: false, theme: theme))
                        .confirmationDialog(
                            "Clear everything you've entered for this paycheck?",
                            isPresented: $showStartOverConfirm,
                            titleVisibility: .visible
                        ) {
                            Button("Start Over", role: .destructive) { resetVerificationFlow() }
                            Button("Cancel", role: .cancel) {}
                        }

                        Button {
                            runPaycheckVerification()
                        } label: {
                            Label("Verify Now", systemImage: "checkmark.seal.fill")
                                .font(adaptiveFont(13, weight: .bold, theme: theme))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(NeonButtonStyle(primary: true, theme: theme))
                    }
                }
            }

            // The shelf of everything already verified — hidden mid-review so the form
            // stays focused on the one stub being checked.
            if paycheckVerifyStage != .review || isShowingVerifiedReport {
                verifiedPaychecksSection()
            }
        }
        .padding(10)
        .background(theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { backfillVerifiedPaychecksIfNeeded() }
    }

    @ViewBuilder
    func paycheckVerificationModeButtons() -> some View {
        Menu {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showPayStubPhotoPicker = true
            } label: {
                Label("Import from Camera Roll", systemImage: "photo")
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if isCameraAvailable {
                    showPayStubCamera = true
                } else {
                    paycheckVerificationStatus = "Camera isn't available on this device."
                }
            } label: {
                Label("Take Photo of Pay Stub", systemImage: "camera.fill")
            }
        } label: {
            HStack {
                premiumShimmerText("✨  AI Verification — photo of your pay stub", font: adaptiveFont(13, weight: .semibold, theme: theme))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.accent.opacity(0.7))
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .harvestInnerTile(theme, corner: 12)
        }
        .buttonStyle(.plain)

        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(WolfAnimation.standard) {
                paycheckVerificationStatus = "Type the numbers from your stub, then click Verify Now."
                paycheckVerifyStage = .review
            }
        } label: {
            HStack {
                Text("✓  Manual Verification — enter it yourself")
                    .font(adaptiveFont(13, weight: .regular, theme: theme))
                    .foregroundColor(theme.main)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer()
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .harvestInnerTile(theme, corner: 12)
        }
        .buttonStyle(.plain)
    }

    func runPaycheckVerification() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        // Never produce a $0-everything report: if the stub's core numbers are empty, say
        // exactly what's missing and stay in review instead of "verifying" garbage.
        let actualNetValue = numberFromPaycheckText(paycheckNetReceivedText)
        let actualGrossValue = numberFromPaycheckText(paycheckGrossWagesText)
        guard actualNetValue > 0 || actualGrossValue > 0 else {
            withAnimation(WolfAnimation.standard) {
                paycheckVerificationStatus = "The stub's gross and net pay are both empty — read them off the photo (click it to zoom) and fill them in, then Verify."
                paycheckVerifyStage = .review
            }
            return
        }

        // Payday is a game event: XP for closing the loop, and a small rain of bonus orbs lands
        // on the streets around the player to celebrate.
        _ = XPStore.shared.award(amount: 50, reason: "Paycheck verified", sourceCategory: .money, sourceSubtype: "paycheck")
        WolfLifeStatsStore.shared.increment(.paychecks)
        WolfWorldOrbEngine.shared.spawnBonusOrbs(count: 5, reason: "Payday")

        // ── The verdict, in money, first. "Predicted" = what your LOGGED SHIFTS in this window
        // say you should have been paid. "Stub" = what the paycheck actually paid.
        let differenceFound = paycheckDifferenceFound
        let predictedTaxes = paycheckPredictedTaxes
        let statusTitle = differenceFound ? "⚠ Difference Found" : "✅ Paycheck Verified"
        let predictedNetValue = estimatedNetPay(paycheckExpectedGross)
        let netDelta = actualNetValue - predictedNetValue
        let verdict: String
        if !differenceFound {
            verdict = "Your pay matches your logged shifts — nothing missing."
        } else if abs(netDelta) < 2 {
            verdict = "Net pay matches your logged shifts; the differences are in the details below."
        } else if netDelta < 0 {
            verdict = "You were paid \(moneyText(abs(netDelta))) LESS than your logged shifts predict. Check the hours line below first."
        } else {
            verdict = "You were paid \(moneyText(netDelta)) MORE than your logged shifts predict (tips and rate bumps usually explain this)."
        }

        let hoursDelta = paycheckPaidHours - paycheckLoggedHours
        let hoursLine: String
        if abs(hoursDelta) < 0.05 {
            hoursLine = "Hours: stub paid \(decimalHoursText(paycheckPaidHours)) — matches what you logged."
        } else if hoursDelta < 0 {
            hoursLine = "Hours: stub paid \(decimalHoursText(paycheckPaidHours)), but you logged \(decimalHoursText(paycheckLoggedHours)) — \(decimalHoursText(abs(hoursDelta))) missing (≈ \(moneyText(abs(hoursDelta) * hourlyRate)) gross)."
        } else {
            hoursLine = "Hours: stub paid \(decimalHoursText(paycheckPaidHours)) vs \(decimalHoursText(paycheckLoggedHours)) logged — they paid you for MORE than you logged."
        }

        // Into the history cards, newest first — the record of every check that's been
        // confirmed against real shifts. Re-verifying the same period (Edit Numbers → Verify
        // again) REPLACES its card instead of duplicating it.
        verifiedPaychecks.removeAll {
            Calendar.current.isDate($0.periodStart, inSameDayAs: paycheckStartDate)
                && Calendar.current.isDate($0.periodEnd, inSameDayAs: paycheckEndDate)
        }
        verifiedPaychecks.insert(VerifiedPaycheckRecord(
            periodStart: paycheckStartDate,
            periodEnd: paycheckEndDate,
            payDate: paycheckPayDate ?? defaultStubPayDate,
            hours: paycheckPaidHours,
            gross: actualGrossValue,
            tips: numberFromPaycheckText(paycheckReportedTipsText),
            taxes: paycheckActualTaxes,
            net: actualNetValue,
            predictedNet: predictedNetValue,
            differenceFound: differenceFound,
            verifiedAt: Date()
        ), at: 0)

        // The report covers THIS stub only (requested) — the next paycheck's dates and
        // estimate live in the summary the user lands on after closing it.
        withAnimation(WolfAnimation.standard) {
            paycheckVerificationStatus = """
            \(statusTitle)

            \(verdict)

            \(hoursLine)

            THE STUB PAID YOU (\(shortDateText(paycheckStartDate)) → \(shortDateText(paycheckEndDate))):
            Gross \(moneyText(actualGrossValue)) · Tips \(moneyText(numberFromPaycheckText(paycheckReportedTipsText))) · Taxes \(moneyText(paycheckActualTaxes)) · Net \(moneyText(actualNetValue))

            YOUR LOGGED SHIFTS PREDICTED:
            \(decimalHoursText(paycheckLoggedHours)) → Gross \(moneyText(paycheckExpectedGross)) · Est. taxes \(moneyText(predictedTaxes)) · Est. net \(moneyText(predictedNetValue))
            (Tips can't be predicted — they only exist on the stub.)
            """
        }
        learnFromCurrentPaycheck()
    }

    /// The little history cards: every paycheck that's been verified, newest first.
    /// Hidden during review so the form stays focused; long-press a card to delete it.
    @ViewBuilder
    func verifiedPaychecksSection() -> some View {
        if !verifiedPaychecks.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Verified Paychecks")
                    .font(adaptiveFont(11, weight: .bold, theme: theme))
                    .foregroundColor(theme.main)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(verifiedPaychecks) { record in
                            verifiedPaycheckCard(record)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    func verifiedPaycheckCard(_ record: VerifiedPaycheckRecord) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selectedVerifiedPaycheck = record
        } label: {
            verifiedPaycheckCardLabel(record)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                verifiedPaychecks.removeAll { $0.id == record.id }
            } label: {
                Label("Delete This Record", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func verifiedPaycheckCardLabel(_ record: VerifiedPaycheckRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: record.differenceFound ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(record.differenceFound ? .orange : .green)

                Text("\(shortDateText(record.periodStart)) – \(shortDateText(record.periodEnd))")
                    .font(adaptiveFont(11, weight: .bold, theme: theme))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Text("\(moneyText(record.net)) net")
                .font(wolfFont(15, weight: .bold))
                .foregroundColor(.green)
                .lineLimit(1)

            Text("Paid \(shortDateText(record.payDate)) · \(decimalHoursText(record.hours))")
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(record.differenceFound ? "Difference found" : "Matched your shifts")
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(record.differenceFound ? .orange : theme.accent.opacity(0.6))
                .lineLimit(1)
        }
        .padding(9)
        .frame(width: 152, alignment: .leading)
        .background(theme.main.opacity(0.055))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(theme.accent.opacity(0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    /// The archived stub photo for a verified record — resolved from Collections' "Paychecks"
    /// album by the same note text `learnFromCurrentPaycheck` archives with, so the image is
    /// never stored twice. Nil for manually-typed verifications (no photo existed).
    func stubImage(for record: VerifiedPaycheckRecord) -> UIImage? {
        let store = CollectionsStore.shared
        guard let album = store.albums.first(where: { $0.name == "Paychecks" }) else { return nil }
        let expectedNote = "Paycheck \(shortDateText(record.periodStart)) → \(shortDateText(record.periodEnd))"
        let entry = store.entries.first { $0.albumID == album.id && $0.note == expectedNote }
            ?? store.entries.first { $0.albumID == album.id && ($0.note?.contains(shortDateText(record.periodEnd)) ?? false) }
        guard let entry, let url = store.mediaURL(for: entry),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    /// The full breakdown behind a history card — the imported stub photo (tap to zoom),
    /// every number that paycheck was verified with, plus the jump to Collections.
    @ViewBuilder
    func verifiedPaycheckDetailSheet(_ record: VerifiedPaycheckRecord) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: record.differenceFound ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundColor(record.differenceFound ? .orange : .green)
                        Text(record.differenceFound ? "Difference was found" : "Matched your logged shifts")
                            .font(adaptiveFont(13, weight: .bold, theme: theme))
                            .foregroundColor(theme.primaryText)
                    }

                    // The paycheck itself, right above its numbers — tap to zoom.
                    if let stub = stubImage(for: record) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showRecordStubLightbox = true
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                Image(uiImage: stub)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 220)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Label("Click to zoom", systemImage: "magnifyingglass")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Capsule())
                                    .padding(6)
                            }
                        }
                        .buttonStyle(.plain)
                        .fullScreenCover(isPresented: $showRecordStubLightbox) {
                            ZStack(alignment: .topLeading) {
                                Color.black.ignoresSafeArea()
                                ZoomableImageView(image: stub)
                                    .ignoresSafeArea()
                                Button {
                                    showRecordStubLightbox = false
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 28))
                                        .foregroundColor(.white.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .padding(16)
                            }
                        }
                    }

                    VStack(spacing: 0) {
                        paycheckInfoRow("Pay Period", "\(shortDateText(record.periodStart)) – \(shortDateText(record.periodEnd))")
                        paycheckInfoRow("Paid On", shortDateText(record.payDate))
                        paycheckInfoRow("Hours on Stub", decimalHoursText(record.hours))
                        paycheckInfoRow("Gross Wages", moneyText(record.gross))
                        paycheckInfoRow("Tips", moneyText(record.tips))
                        paycheckInfoRow("Taxes / Deductions", moneyText(record.taxes))
                        paycheckInfoRow("Net Pay", moneyText(record.net))
                        if record.predictedNet > 0 {
                            paycheckInfoRow("Shifts Predicted", "\(moneyText(record.predictedNet)) net")
                            paycheckInfoRow("Difference", moneyText(record.net - record.predictedNet))
                        }
                        paycheckInfoRow("Verified", record.verifiedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    .harvestInnerTile(theme, corner: 13)

                    Button {
                        // The stub photo auto-archives into Collections → Paychecks; reuse the
                        // exact deep link the Work tab's "Tap to show paychecks" row uses.
                        selectedVerifiedPaycheck = nil
                        UserDefaults.standard.set("media", forKey: "collectionsHubSection")
                        UserDefaults.standard.set("Paychecks", forKey: "pendingCollectionsAlbumName")
                        NotificationCenter.default.post(name: .wolfNavigateToSection, object: "notes")
                    } label: {
                        Label("See Stub Photos in Collections", systemImage: "photo.on.rectangle.angled")
                            .font(adaptiveFont(12, weight: .bold, theme: theme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(NeonButtonStyle(primary: false, theme: theme))
                }
                .padding(16)
            }
            .navigationTitle("Paycheck \(shortDateText(record.periodStart)) – \(shortDateText(record.periodEnd))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { selectedVerifiedPaycheck = nil }
                        .font(adaptiveFont(14, weight: .regular, theme: theme))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Seeds the history from the `workLastStub*` keys exactly once, so a device that already
    /// verified a paycheck before this list existed doesn't start with an empty shelf.
    func backfillVerifiedPaychecksIfNeeded() {
        guard !verifiedPaycheckBackfillDone else { return }
        verifiedPaycheckBackfillDone = true
        guard verifiedPaychecks.isEmpty, workLastStubNetPay > 0, workPayrollImportedStubCount > 0 else { return }
        verifiedPaychecks = [VerifiedPaycheckRecord(
            periodStart: employerProfilePayPeriodStart,
            periodEnd: employerProfilePayPeriodEnd,
            payDate: employerProfileDepositDate,
            hours: workLastStubHours,
            gross: workLastStubGrossWages,
            tips: workLastStubTips,
            taxes: workLastStubTaxesAndDeductions,
            net: workLastStubNetPay,
            predictedNet: 0,
            differenceFound: false,
            verifiedAt: employerProfileDepositDate
        )]
    }

    /// Whether "Start Over" would actually throw anything away — gates the confirmation dialog
    /// so an empty, never-touched review form still clears with a single tap.
    var hasEnteredPaycheckData: Bool {
        !paycheckPaidHoursText.isEmpty || !paycheckGrossWagesText.isEmpty || !paycheckReportedTipsText.isEmpty
            || !paycheckTaxesDeductionsText.isEmpty || !paycheckNetReceivedText.isEmpty || importedPayStubImageData != nil
    }

    /// The flow is DONE: back to the two import buttons with clean fields, so the verified
    /// stub's numbers never masquerade as the next paycheck's. Called from the report's ✕ and
    /// its "Verify Next Paycheck" button — NOT from Verify itself, because "Edit Numbers" on
    /// the report needs the values still there to go back to.
    func resetVerificationFlow() {
        withAnimation(WolfAnimation.standard) {
            paycheckVerificationStatus = ""
            paycheckVerifyStage = .buttons
        }
        paycheckPaidHoursText = ""
        paycheckGrossWagesText = ""
        paycheckReportedTipsText = ""
        paycheckTaxesDeductionsText = ""
        paycheckNetReceivedText = ""
        paycheckPayDate = nil
        importedPayStubImageData = nil
    }

    @ViewBuilder
    func paycheckManualEntryFields() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paycheck Window")
                .font(adaptiveFont(11, weight: .bold, theme: theme))
                .foregroundColor(theme.main)

            HStack(spacing: 4) {
                Button {
                    showPaycheckStartPicker = true
                } label: {
                    Text("Start: \(shortDateText(paycheckStartDate))")
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.bordered)
                .tint(theme.accent)

                Button {
                    showPaycheckEndPicker = true
                } label: {
                    Text("End: \(shortDateText(paycheckEndDate))")
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.bordered)
                .tint(theme.accent)

                Button {
                    if paycheckPayDate == nil { paycheckPayDate = defaultStubPayDate }
                    showPaycheckPayDatePicker = true
                } label: {
                    Text("Paid: \(paycheckPayDate == nil ? "≈" : "")\(shortDateText(paycheckPayDate ?? defaultStubPayDate))")
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.bordered)
                .tint(.green)
            }

            Text("This window tells Wolf which saved shifts belong to the paycheck — and \"Paid\" is the date the money landed, straight off the stub. Payday predictions come from these three dates.")
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)

            paycheckInputField("HOURS WORKED", text: $paycheckPaidHoursText, placeholder: "hours on the stub")
            paycheckInputField("GROSS WAGES", text: $paycheckGrossWagesText, placeholder: "gross on the stub")
            paycheckInputField("REPORTED TIPS", text: $paycheckReportedTipsText, placeholder: "tips on the stub (0 if none)")
            paycheckInputField("TAXES / DEDUCTIONS", text: $paycheckTaxesDeductionsText, placeholder: "total taxes on the stub")
            paycheckInputField("NET PAY", text: $paycheckNetReceivedText, placeholder: "net pay on the stub")
        }
    }

    @ViewBuilder
    func paycheckVerificationReport() -> some View {
        if paycheckVerificationStatus.contains("Paycheck Verified") || paycheckVerificationStatus.contains("Difference Found") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("Verification Report")
                        .font(adaptiveFont(13, weight: .bold, theme: theme))
                        .foregroundColor(theme.main)

                    Spacer(minLength: 0)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        // "I'm done reading" — clears the whole flow so what's behind the
                        // report is the summary + the two buttons, never the old filled form
                        // (that's what "Edit Numbers" below is for).
                        resetVerificationFlow()
                    } label: {
                        Text("×")
                            .font(adaptiveFont(18, weight: .bold, theme: theme))
                            .foregroundColor(theme.accent.opacity(0.86))
                            .frame(width: 24, height: 24)
                            .background(theme.main.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss verification report")
                }

                Text(paycheckVerificationStatus)
                    .font(adaptiveFont(12, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.82))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .harvestInnerTile(theme, corner: 13)
        }
    }

    @ViewBuilder
    func paycheckInfoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(adaptiveFont(11, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Spacer(minLength: 8)

            Text(value)
                .font(wolfFont(12, weight: .regular))
                .foregroundColor(theme.main)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.accent.opacity(0.10))
                .frame(height: 1)
        }
    }

    @ViewBuilder
    func paycheckInputField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(scaledFont(10, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.8))
                .tracking(0.4)

            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .font(scaledFont(13, weight: .regular))
                .foregroundColor(theme.primaryText)
                .padding(9)
                .background(theme.isLight ? Color.black.opacity(0.06) : Color.black.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    func premiumShimmerText(_ text: String, font: Font, tracking: CGFloat = 0, colors: [Color] = [Color.cyan, Color.purple, Color.cyan]) -> some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
            let shimmerDuration = 2.4
            let shimmerPhase = timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: shimmerDuration) / shimmerDuration

            Text(text)
                .font(font)
                .tracking(tracking)
                .foregroundStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .overlay {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [Color.white.opacity(0.0), Color.white.opacity(0.95), Color.white.opacity(0.0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 0.6)
                        .offset(x: -proxy.size.width * 0.6 + shimmerPhase * proxy.size.width * 1.6)
                        .blendMode(.overlay)
                    }
                    .mask(Text(text).font(font).tracking(tracking))
                }
        }
    }

    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        wolfFont(size, weight: weight, design: design)
    }

    // MARK: - OCR import

    func processPayStubOCR(_ data: Data) {
        paycheckVerificationStatus = "Reading pay stub with on-device OCR…"
        // Blank the fields FIRST: leftover values from a previous stub (or the hardcoded
        // defaults) were masquerading as "found" — a field OCR couldn't read must be visibly
        // empty, not silently wrong ("gross wages said 750 and I have no way to know why").
        paycheckGrossWagesText = ""
        paycheckReportedTipsText = ""
        paycheckTaxesDeductionsText = ""
        paycheckNetReceivedText = ""
        paycheckPaidHoursText = ""
        paycheckPayDate = nil
        Task.detached(priority: .userInitiated) {
            let lines = PayrollOCR.recognizedTextLines(from: data)
            let parsed = PayrollOCR.parsePayStub(lines: lines)
            await MainActor.run {
                applyParsedPayStubFields(parsed)
            }
        }
    }

    func applyParsedPayStubFields(_ parsed: ParsedPayStubFields) {
        var found: [String] = []
        var missing: [String] = []

        if let grossWages = parsed.grossWages {
            paycheckGrossWagesText = grossWages
            found.append("gross pay")
        } else {
            missing.append("gross pay")
        }

        if let tips = parsed.tips {
            paycheckReportedTipsText = tips
            found.append("tips")
        } else {
            missing.append("tips")
        }

        if let taxes = parsed.taxesAndDeductions {
            paycheckTaxesDeductionsText = taxes
            found.append("taxes")
        } else {
            missing.append("taxes")
        }

        if let netPay = parsed.netPay {
            paycheckNetReceivedText = netPay
            found.append("net pay")
        } else {
            missing.append("net pay")
        }

        if let hours = parsed.hours {
            paycheckPaidHoursText = hours
            found.append("hours")
        } else {
            missing.append("hours")
        }

        // Apply whichever period dates WERE read — requiring both meant one good date got
        // thrown away with the bad one (reported: "all it found was the start", yet the
        // start box didn't update either).
        if let start = parsed.periodStart { paycheckStartDate = start }
        if let end = parsed.periodEnd { paycheckEndDate = end }
        switch (parsed.periodStart != nil, parsed.periodEnd != nil) {
        case (true, true): found.append("pay period dates")
        case (true, false): found.append("period start"); missing.append("period end (check the End button)")
        case (false, true): found.append("period end"); missing.append("period start (check the Start button)")
        case (false, false): missing.append("period dates (check the Start/End buttons)")
        }

        if let payDate = parsed.payDate {
            paycheckPayDate = payDate
            found.append("pay date")
        } else {
            missing.append("pay date (check the green Paid button)")
        }

        // The fix for "nothing happens after I import": entering the review stage is what makes
        // the OCR-filled fields actually APPEAR (they used to render only in manual mode, so an
        // AI import changed nothing visible).
        if found.isEmpty {
            paycheckVerificationStatus = "Couldn't read any values from that photo. Try a clearer, well-lit photo — or use Manual Verification."
            withAnimation(WolfAnimation.standard) { paycheckVerifyStage = .buttons }
        } else {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            let missingText = missing.isEmpty ? "" : " Fill in \(missing.joined(separator: ", ")) manually."
            paycheckVerificationStatus = "✨ OCR read \(found.joined(separator: ", ")) off your stub.\(missingText) Double-check the numbers, then click Verify Now."
            withAnimation(WolfAnimation.standard) { paycheckVerifyStage = .review }
        }
    }

    // MARK: - Pay period math

    var hourlyRate: Double {
        Double(hourlyRateText.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    var learnedTakeHomeRatio: Double {
        let totalGross = workLastStubGrossWages + workLastStubTips
        let learned = totalGross > 0 ? workLastStubNetPay / totalGross : workNetPayRatio
        return min(max(learned, 0.55), 0.95)
    }

    var employerProfilePayPeriodStart: Date { Date(timeIntervalSince1970: workLastStubPayPeriodStart) }
    var employerProfilePayPeriodEnd: Date { Date(timeIntervalSince1970: workLastStubPayPeriodEnd) }
    var employerProfileDepositDate: Date { Date(timeIntervalSince1970: workLastStubDepositDate) }

    /// The pay period currently collecting shifts, from the SAME clock the Overview pill, the
    /// Insights sheet, and the pay-period editor preview use — this panel used to keep its own
    /// rolling math (stepping the deposit date by `workTypicalPayPeriodDays`), which drifted from
    /// everything else and produced paydays like "July 24" that matched no real cycle.
    var clockPeriod: WolfPayPeriod? {
        WolfPayPeriodClock.currentPeriod(in: jobDefaults)
            ?? WolfPayPeriodClock.projectedPeriod(
                anchorStart: employerProfilePayPeriodStart,
                anchorEnd: employerProfilePayPeriodEnd,
                payDate: employerProfileDepositDate
            )
    }

    /// The next date money actually lands, paired with the period that check COVERS. Usually
    /// that's the PREVIOUS period (a period that just ended still has its payday ahead:
    /// Jun 26–Jul 9 pays Jul 15 while Jul 10–23 is still collecting); once that payday passes,
    /// it's the current period's own estimated pay date.
    var upcomingPayday: (date: Date, coveredStart: Date, coveredEnd: Date)? {
        guard let check = WolfPayPeriodClock.upcomingPaycheck(from: clockPeriod),
              let payDate = check.estimatedPayDate else { return nil }
        return (payDate, check.start, check.end)
    }

    var nextPaydayDate: Date {
        upcomingPayday?.date ?? Calendar.current.date(byAdding: .day, value: workTypicalPayPeriodDays, to: Date()) ?? Date()
    }

    var editableNextPaydayDate: Date {
        get { nextPaydayDate }
        // Storing the edited payday as the anchor deposit date is safe even though the anchor
        // period is older: the clock folds the raw gap modulo the period length, so a payday
        // typed against ANY cycle teaches the same few-day delay.
        nonmutating set { workLastStubDepositDate = newValue.timeIntervalSince1970 }
    }

    var paydayDaysLeft: Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let payday = calendar.startOfDay(for: editableNextPaydayDate)
        return max(calendar.dateComponents([.day], from: today, to: payday).day ?? 0, 0)
    }

    var currentPayPeriodStart: Date {
        clockPeriod?.start ?? Calendar.current.startOfDay(for: Date())
    }

    var currentPayPeriodEnd: Date {
        clockPeriod?.end ?? Calendar.current.startOfDay(for: Date())
    }

    /// Best guess for this stub's pay date when OCR couldn't read one: the learned pay delay
    /// (anchor deposit − anchor period end, folded into one cycle) applied to THIS stub's end
    /// date — never a whole-cycles-rolled future date, which is what used to get stored and
    /// showed up as a payday matching no real cycle.
    var defaultStubPayDate: Date {
        let calendar = Calendar.current
        let anchorEnd = calendar.startOfDay(for: employerProfilePayPeriodEnd)
        let anchorPay = calendar.startOfDay(for: employerProfileDepositDate)
        let length = max(workLearnedPayPeriodDays, 1)
        let rawDelay = calendar.dateComponents([.day], from: anchorEnd, to: anchorPay).day ?? 6
        let delay = rawDelay >= 0 ? rawDelay % length : 6
        return calendar.date(byAdding: .day, value: delay, to: calendar.startOfDay(for: paycheckEndDate)) ?? paycheckEndDate
    }

    func entriesInWindow(_ start: Date, _ end: Date) -> [WorkHourEntry] {
        let calendar = Calendar.current
        let windowStart = calendar.startOfDay(for: start)
        let windowEndExclusive = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? end
        return entries.filter { $0.date >= windowStart && $0.date < windowEndExclusive }
    }

    var currentPayPeriodEntries: [WorkHourEntry] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: currentPayPeriodStart)
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: currentPayPeriodEnd)) ?? currentPayPeriodEnd
        return entries.filter { $0.date >= start && $0.date < endExclusive }
    }

    var currentPayPeriodMinutes: Int {
        currentPayPeriodEntries.reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var currentPayPeriodGross: Double {
        Double(currentPayPeriodMinutes) / 60.0 * hourlyRate
    }

    var currentPayPeriodEstimatedNet: Double {
        currentPayPeriodGross * learnedTakeHomeRatio
    }

    var currentPaycheckProgress: Double {
        let total = max(currentPayPeriodEnd.timeIntervalSince(currentPayPeriodStart), 1)
        return min(max(Date().timeIntervalSince(currentPayPeriodStart) / total, 0), 1)
    }

    var paydayCountdownSeconds: TimeInterval {
        max(nextPaydayDate.timeIntervalSince(Date()), 0)
    }

    var paydayCountdownSummaryText: String {
        let hours = Int(paydayCountdownSeconds / 3600)
        let days = hours / 24
        if days >= 1 { return days == 1 ? "1 day remaining" : "\(days) days remaining" }
        if hours >= 1 { return hours == 1 ? "1 hour remaining" : "\(hours) hours remaining" }
        return "Deposit day"
    }

    var paycheckMatchedEntries: [WorkHourEntry] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: paycheckStartDate)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: paycheckEndDate)) ?? paycheckEndDate
        return entries.filter { $0.date >= start && $0.date < end }
    }

    var paycheckLoggedMinutes: Int {
        paycheckMatchedEntries.reduce(0) { $0 + paidMinutes(for: $1) }
    }

    var paycheckLoggedHours: Double {
        Double(paycheckLoggedMinutes) / 60.0
    }

    var paycheckPaidHours: Double {
        numberFromPaycheckText(paycheckPaidHoursText)
    }

    var paycheckActualGross: Double {
        numberFromPaycheckText(paycheckGrossWagesText) + numberFromPaycheckText(paycheckReportedTipsText)
    }

    var paycheckExpectedGross: Double {
        paycheckLoggedHours * hourlyRate
    }

    var paycheckMissingHours: Double {
        max(paycheckLoggedHours - paycheckPaidHours, 0)
    }

    var paycheckGrossDifference: Double {
        paycheckActualGross - paycheckExpectedGross
    }

    var paycheckActualTaxes: Double {
        numberFromPaycheckText(paycheckTaxesDeductionsText)
    }

    var paycheckPredictedTaxes: Double {
        estimatedTaxes(paycheckExpectedGross)
    }

    var paycheckNetDifference: Double {
        numberFromPaycheckText(paycheckNetReceivedText) - estimatedNetPay(paycheckExpectedGross)
    }

    var paycheckTaxDifference: Double {
        paycheckActualTaxes - paycheckPredictedTaxes
    }

    var paycheckDifferenceFound: Bool {
        abs(paycheckMissingHours) >= 0.05 || abs(paycheckGrossDifference) >= 1.00 || abs(paycheckTaxDifference) >= 2.00 || abs(paycheckNetDifference) >= 2.00
    }

    var paycheckVerificationExplanation: String {
        paycheckDifferenceFound ? "Saved shifts and paycheck values do not fully match." : "Saved shifts and paycheck values are close enough to verify."
    }

    func learnFromCurrentPaycheck() {
        workPayrollImportedStubCount += 1
        workLastStubHours = paycheckPaidHours
        workLastStubGrossWages = numberFromPaycheckText(paycheckGrossWagesText)
        workLastStubTips = numberFromPaycheckText(paycheckReportedTipsText)
        workLastStubNetPay = numberFromPaycheckText(paycheckNetReceivedText)
        workLastStubTaxesAndDeductions = paycheckActualTaxes
        workLastStubPayPeriodStart = paycheckStartDate.timeIntervalSince1970
        workLastStubPayPeriodEnd = paycheckEndDate.timeIntervalSince1970
        // Prefer the pay date on THIS stub (OCR-read or set via the "Paid" button) — that's a
        // confirmed fact, and it's what makes the projected pay delay (pay date − period end)
        // exact. When neither exists, fall back to the previously learned delay applied to this
        // stub's own end date — NEVER a rolled "next payday" guess, which is how a phantom
        // payday matching no real cycle used to get stored.
        workLastStubDepositDate = (paycheckPayDate ?? defaultStubPayDate).timeIntervalSince1970

        // The actual point of this whole pass: read the real window length off *this* paycheck
        // (whether OCR filled `paycheckStartDate`/`paycheckEndDate` or the user typed them in) instead
        // of assuming every paycheck covers a fixed 14 days. Both dates normalized to start-of-day
        // first so an incidental time-of-day component from OCR parsing can't shift the day count by
        // one; the `+ 1` makes the count inclusive of both the start and end date (a period printed as
        // "6/30–7/13" spans 14 calendar days, not the 13-day gap between them).
        let calendar = Calendar.current
        let dayGap = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: paycheckStartDate), to: calendar.startOfDay(for: paycheckEndDate)
        ).day ?? 13
        workLearnedPayPeriodDays = max(dayGap + 1, 1)

        // Keeps the original photo alongside the numbers Wolf extracted from it — same "Verify Now"
        // moment as everything else above, so a garbled OCR attempt the user never confirmed never
        // gets saved. Fire-and-forget: a Photos-permission denial or save failure shouldn't block
        // verification, which is why `learnFromCurrentPaycheck()` itself stays synchronous.
        if let importedPayStubImageData {
            // Archiving is DEFERRED off the verify tap: the Photos permission prompt + the
            // synchronous file write used to fire mid-verify and hitch the whole flow (reported
            // as "pressed Verify, permission popup, then it lagged"). The report renders first;
            // the copies land a moment later.
            let stubNote = "Paycheck \(shortDateText(paycheckStartDate)) → \(shortDateText(paycheckEndDate))"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                Task { await WolfPhotoAlbumSaver.saveImage(importedPayStubImageData, toAlbumNamed: "Paychecks") }
                // ALSO into Wolf's own Collections under a "Paychecks" album — that's where the
                // Work tab's "Tap to show paychecks" link lands, and unlike the Photos copy it
                // travels with Wolf backups. Find-or-create by name, same as the Photos side.
                Task.detached(priority: .utility) {
                    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
                    guard (try? importedPayStubImageData.write(to: tempURL)) != nil else { return }
                    await MainActor.run {
                        let store = CollectionsStore.shared
                        let album = store.albums.first { $0.name == "Paychecks" } ?? store.createAlbum(name: "Paychecks")
                        var entry = store.addEntry(note: stubNote, mediaKind: .photo, sourceMediaURL: tempURL)
                        entry.albumID = album.id
                        store.update(entry)
                    }
                }
            }
        }
        let event = LifeEventStore.shared.record(
            .money, subtype: "paycheck_logged",
            title: "Paycheck: \(moneyText(numberFromPaycheckText(paycheckNetReceivedText))) net",
            detail: "Window \(shortDateText(paycheckStartDate)) → \(shortDateText(paycheckEndDate))",
            date: paycheckEndDate,
            metadata: [
                "grossWages": paycheckGrossWagesText,
                "netPay": paycheckNetReceivedText,
                "tips": paycheckReportedTipsText,
                "hours": String(paycheckPaidHours),
                "periodStart": ISO8601DateFormatter().string(from: paycheckStartDate),
                "periodEnd": ISO8601DateFormatter().string(from: paycheckEndDate)
            ]
        )
        paycheckVerificationStatus = "Payroll learned from this paycheck. Future estimates updated."
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        GreatSageCinematicQueue.shared.enqueue(GreatSageCinematicEvent(
            type: .importComplete, presentationScale: .standard,
            topLabel: GreatSageCinematicLineSelector.select(.success),
            mainText: "給与記録完了", circleText: "Paie enregistrée.",
            subtitle: "Paycheck: \(moneyText(numberFromPaycheckText(paycheckNetReceivedText))) net",
            severity: .positive, canSpeak: false, relatedLifeEventID: event.id, sourceFeature: "money",
            duration: 3.9, backgroundStyle: .successVoiced, inputSource: .manual
        ))
    }

    // MARK: - Shared formatting helpers (own copies — `WorkHoursPanel` still needs the originals)

    var isCameraAvailable: Bool {
        #if canImport(UIKit)
        return UIImagePickerController.isSourceTypeAvailable(.camera)
        #else
        return false
        #endif
    }

    func moneyText(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD"))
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

    func numberFromPaycheckText(_ text: String) -> Double {
        Double(text.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    func decimalHoursText(_ hours: Double) -> String {
        let wholeHours = Int(hours)
        let minutes = Int(((hours - Double(wholeHours)) * 60.0).rounded())
        if minutes == 0 { return "\(wholeHours)h" }
        return "\(wholeHours)h \(minutes)m"
    }

    func shortDateText(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    func paidMinutes(for entry: WorkHourEntry) -> Int {
        max(entry.totalMinutes - breakMinutesFromSavedRange(for: entry), 0)
    }

    func breakMinutesFromSavedRange(for entry: WorkHourEntry) -> Int {
        guard let startText = breakStartText(for: entry), let endText = breakEndText(for: entry) else { return 0 }

        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short

        guard let parsedStart = formatter.date(from: startText), let parsedEnd = formatter.date(from: endText) else { return 0 }

        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: parsedStart)
        let endParts = calendar.dateComponents([.hour, .minute], from: parsedEnd)

        guard let start = calendar.date(bySettingHour: startParts.hour ?? 0, minute: startParts.minute ?? 0, second: 0, of: entry.date),
              let end = calendar.date(bySettingHour: endParts.hour ?? 0, minute: endParts.minute ?? 0, second: 0, of: entry.date)
        else { return 0 }

        let adjustedEnd = end < start ? calendar.date(byAdding: .day, value: 1, to: end) ?? end : end
        return max(Int(adjustedEnd.timeIntervalSince(start) / 60), 0)
    }

    func displayedBreakRange(for entry: WorkHourEntry) -> String? {
        guard let note = entry.note else { return nil }
        let lines = note.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for line in lines {
            if line.hasPrefix("BREAK_RANGE:") {
                let value = line.replacingOccurrences(of: "BREAK_RANGE:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            if line.hasPrefix("BREAK_TIME:") {
                let value = line.replacingOccurrences(of: "BREAK_TIME:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            if line.hasPrefix("BREAK:") {
                let value = line.replacingOccurrences(of: "BREAK:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    func breakStartText(for entry: WorkHourEntry) -> String? {
        guard let range = displayedBreakRange(for: entry) else { return nil }
        let separators = ["–", "-", "→", "to"]
        for separator in separators {
            if range.contains(separator) {
                let parts = range.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                return parts.first?.isEmpty == false ? parts.first : nil
            }
        }
        return range.isEmpty ? nil : range
    }

    func breakEndText(for entry: WorkHourEntry) -> String? {
        guard let range = displayedBreakRange(for: entry) else { return nil }
        let separators = ["–", "-", "→", "to"]
        for separator in separators {
            if range.contains(separator) {
                let parts = range.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                return parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
            }
        }
        return nil
    }
}

// MARK: - Verified paycheck history

/// One verified paycheck, exactly as it was confirmed — the little history cards under
/// Paycheck Verification. Persisted via `CodableAppStorage` so the list survives launches
/// and travels with backups.
struct VerifiedPaycheckRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var periodStart: Date
    var periodEnd: Date
    var payDate: Date
    var hours: Double
    var gross: Double
    var tips: Double
    var taxes: Double
    var net: Double
    var predictedNet: Double
    var differenceFound: Bool
    var verifiedAt: Date
}
