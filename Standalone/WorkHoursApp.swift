import SwiftUI

@main
struct WorkHoursApp: App {
    init() {
        // Never read or write the parent application's shift records.
        let prefix = "com.benwolf21.WorkHoursStandalone"
        WorkJobs.home = UserDefaults(suiteName: prefix)!
        WorkJobs.suitePrefix = prefix + "."
        WorkJobs.backupFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WorkHoursStandalone")
        WorkJobs.setUpTwoJobsIfNeeded()
    }

    var body: some Scene {
        Window("Work Hours", id: "work-hours") { ShiftLedger() }
    }
}

struct ShiftLedger: View {
    @State private var shifts: [WorkHourEntry]
    @State private var pauseReason: String?

    init() {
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
    @State private var rate = WorkJobs.defaults(for: WorkJobs.firstID).string(forKey: "workHourlyRateText") ?? ""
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
            if let reason = pauseReason {
                Label(reason, systemImage: "exclamationmark.triangle")
                Text("Editing is paused. Reload to check the saved shifts again. If the problem persists, keep the original and restore a known good copy before retrying.")
                    .frame(maxWidth: 520, alignment: .leading)
                Button("Reload saved shifts") {
                    switch WorkJobs.readLedger() {
                    case .success(let saved):
                        shifts = saved
                        rate = WorkJobs.defaults(for: job).string(forKey: "workHourlyRateText") ?? ""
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
            Text(WorkJobs.grossPay(shifts), format: .currency(code: "USD"))
                .font(.system(size: 32, weight: .bold, design: .rounded)).foregroundStyle(.mint)
        }
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Job", selection: $job) {
                        ForEach(WorkJobs.ids, id: \.self) { id in Text(WorkJobs.name(of: id)).tag(id) }
                    }.onChange(of: job) { id in
                        rate = WorkJobs.defaults(for: id).string(forKey: "workHourlyRateText") ?? ""
                    }
                    Text("Hourly rate ($)")
                    TextField("0.00", text: $rate).frame(width: 100)
                        .accessibilityLabel("Hourly rate in US dollars")
                }
                if let parsedRate {
                    let estimate = Double(hours * 60 + minutes) / 60 * parsedRate.dollars
                    Text("This shift before taxes: \(estimate, format: .currency(code: "USD"))")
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
                        let entry = WorkHourEntry(date: date, hours: hours, minutes: minutes)
                        if save([WorkJobs.tagged(entry, for: job)] + shifts) {
                            WorkJobs.defaults(for: job).set(parsedRate.storageText, forKey: "workHourlyRateText")
                        }
                    }.buttonStyle(.borderedProminent)
                    .disabled(hours + minutes == 0 || parsedRate == nil)
                }
                Text("Adding a shift updates the rate for all shifts at this job. No overtime or deductions.")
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
                Text(WorkJobs.grossPay([shift]), format: .currency(code: "USD")).monospacedDigit()
                    .frame(width: 110, alignment: .trailing)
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
