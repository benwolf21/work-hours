import SwiftUI

@main
struct WorkHoursApp: App {
    init() {
        if CommandLine.arguments.dropFirst().contains("--demo") {
            PracticeDefaults.start()
            return
        }
        // Never read or write the parent application's shift records.
        let prefix = "com.benwolf21.WorkHoursStandalone"
        WorkJobs.home = UserDefaults(suiteName: prefix)!
        WorkJobs.suitePrefix = prefix + "."
        WorkJobs.backupFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WorkHoursStandalone")
        WorkJobs.setUpTwoJobsIfNeeded()
    }

    var body: some Scene {
        Window("Work Hours", id: "work-hours") { LedgerWindow() }
    }
}

struct LedgerWindow: View {
    @State private var session = UUID()

    var body: some View {
        ShiftLedger(restart: {
            guard WorkJobs.home is PracticeDefaults else { return }
            PracticeDefaults.start()
            session = UUID()
        }).id(session)
    }
}

struct ShiftLedger: View {
    @State private var shifts: [WorkHourEntry]
    @State private var pauseReason: String?

    private let restart: () -> Void

    init(restart: @escaping () -> Void) {
        self.restart = restart
        switch WorkJobs.readLedger() {
        case .success(let saved):
            _shifts = State(initialValue: saved)
            _pauseReason = State(initialValue: nil)
        case .failure(let issue):
            _shifts = State(initialValue: [])
            _pauseReason = State(initialValue: issue.message)
        }
    }

    @State private var job = WorkJobs.firstID
    @State private var date = Date()
    @State private var hours = 4
    @State private var minutes = 0
    @State private var savedRate = WorkJobs.savedRate(for: WorkJobs.firstID)
    @State private var rate = WorkJobs.rateText(for: WorkJobs.firstID)
    @State private var pendingRemoval: WorkHourEntry?
    private var parsedRate: HourlyRate? { HourlyRate(rate) }

    private func save(_ updated: [WorkHourEntry]) -> Bool {
        guard WorkJobs.saveAll(updated, replacing: shifts) else {
            if case .failure(let issue) = WorkJobs.readLedger() {
                pauseReason = issue.message
            } else {
                pauseReason = "The saved shifts changed. Your latest edit was not saved."
            }
            return false
        }
        shifts = updated
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if WorkJobs.home is PracticeDefaults {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label("Practice ledger · Changes disappear on quit", systemImage: "graduationcap")
                            .font(.headline)
                        Spacer()
                        Button("Restart practice", action: restart)
                    }
                    if let practice = WorkJobs.home as? PracticeDefaults, practice.matchesGoal(shifts) {
                        Text("Rate restored. Both original shifts are intact.")
                        Text("Market $51 + Café $80 = $131 before taxes.")
                    } else {
                        Text("Market confirmed $25.50 per hour. Enter 25.50 and choose Save rate only.")
                        Text("Keep the two original shifts and the Café rate of $20. Expected total $131.")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
            if let reason = pauseReason {
                Label(reason, systemImage: "exclamationmark.triangle")
                Text("Editing is paused. Reload to check the saved shifts again. If the problem persists, keep the original and restore a known good copy before retrying.")
                    .frame(maxWidth: 520, alignment: .leading)
                Button("Reload saved shifts") {
                    switch WorkJobs.readLedger() {
                    case .success(let saved):
                        shifts = saved
                        if !WorkJobs.ids.contains(job) { job = WorkJobs.firstID }
                        savedRate = WorkJobs.savedRate(for: job)
                        rate = savedRate.displayText
                        pauseReason = nil
                    case .failure(let issue):
                        pauseReason = issue.message
                    }
                }
            } else {
                ledger
            }
        }.padding(24).frame(minWidth: 650, minHeight: 460)
    }

    @ViewBuilder private var ledger: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Work Hours").font(.largeTitle.bold())
                Text("All shifts at current rates, before taxes").foregroundStyle(.secondary)
            }
            Spacer()
            if let total = WorkJobs.grossPay(shifts) {
                Text(total, format: .currency(code: "USD"))
                    .font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(.primary)
            } else {
                Label("Select the job marked “Check rate” to restore the total.",
                      systemImage: "exclamationmark.triangle").frame(maxWidth: 240)
            }
        }
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Job", selection: $job) {
                        ForEach(WorkJobs.ids, id: \.self) { id in Text(WorkJobs.name(of: id)).tag(id) }
                    }.onChange(of: job) { id in
                        savedRate = WorkJobs.savedRate(for: id)
                        rate = savedRate.displayText
                    }
                    Text("Hourly rate ($)")
                    TextField("0.00", text: $rate).frame(width: 100)
                        .accessibilityLabel("Hourly rate in US dollars")
                    if HourlyRate(savedRate.displayText) == nil && shifts.contains(where: { ($0.jobID ?? WorkJobs.firstID) == job }) {
                        Button("Save rate only") {
                            guard let parsedRate else { return }
                            if WorkJobs.repairRate(parsedRate, for: job, replacing: savedRate, shifts: shifts) {
                                savedRate = .text(parsedRate.storageText)
                            } else {
                                pauseReason = "The saved data changed. Your rate was not saved."
                            }
                        }.disabled(parsedRate == nil)
                    }
                }
                if let parsedRate {
                    let estimate = Double(hours * 60 + minutes) / 60 * parsedRate.dollars
                    Text("New shift preview before taxes: \(estimate, format: .currency(code: "USD"))")
                        .font(.caption).monospacedDigit()
                } else if !rate.isEmpty {
                    Label("Use a positive rate such as 20.50 or 20,50. Enter 1000 without a thousands separator.",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                }
                HStack {
                    DatePicker("Shift", selection: $date, displayedComponents: .date)
                    Stepper("\(hours) h", value: $hours, in: 0...23)
                    Stepper("\(minutes) min", value: $minutes, in: 0...59)
                    Spacer()
                    Button("Add shift") {
                        guard let parsedRate, hours + minutes > 0 else { return }
                        guard WorkJobs.ids.contains(job) else {
                            pauseReason = "The selected job is no longer available. Your shift was not saved."
                            return
                        }
                        guard WorkJobs.rateUnchanged(for: job, since: savedRate) else {
                            pauseReason = "The saved rate changed. Your shift was not saved."
                            return
                        }
                        let entry = WorkHourEntry(date: date, hours: hours, minutes: minutes)
                        if save([WorkJobs.tagged(entry, for: job)] + shifts) {
                            WorkJobs.defaults(for: job).set(parsedRate.storageText, forKey: "workHourlyRateText")
                            savedRate = .text(parsedRate.storageText)
                        }
                    }.buttonStyle(.borderedProminent)
                    .disabled(hours + minutes == 0 || parsedRate == nil)
                }
                Text("Saving a rate or adding a shift updates all shifts at this job. No overtime or deductions.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(8)
        }
        if shifts.isEmpty { Text("Add your first shift above to start the local ledger.").foregroundStyle(.secondary) }
        List(shifts.sorted { $0.date > $1.date }) { shift in
            HStack {
                Text(shift.date, style: .date).frame(width: 120, alignment: .leading)
                Text(WorkJobs.name(of: shift.jobID ?? WorkJobs.firstID))
                Spacer()
                Text("\(shift.hours) h \(shift.minutes) min")
                Group {
                    if let pay = WorkJobs.grossPay([shift]) {
                        Text(pay, format: .currency(code: "USD")).monospacedDigit()
                    } else {
                        Text("Check rate").bold()
                    }
                }.frame(width: 110, alignment: .trailing)
                Button { pendingRemoval = shift } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).accessibilityLabel("Remove shift")
            }.padding(.vertical, 5)
        }
        .alert(item: $pendingRemoval) { entry in
            let name = WorkJobs.name(of: entry.jobID ?? WorkJobs.firstID)
            let day = entry.date.formatted(date: .abbreviated, time: .omitted)
            return Alert(title: Text("Remove this shift?"),
                         message: Text("\(name) · \(day) · \(entry.hours) h \(entry.minutes) min"),
                         primaryButton: .destructive(Text("Remove")) {
                _ = save(shifts.filter { $0.id != entry.id })
            }, secondaryButton: .cancel())
        }
    }
}
