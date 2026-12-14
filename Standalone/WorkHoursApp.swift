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
    @State private var shifts = WorkJobs.allEntries()
    @State private var needsReload = WorkJobs.loadLedger() == nil
    @State private var job = WorkJobs.firstID
    @State private var date = Date()
    @State private var hours = 4
    @State private var minutes = 0
    @State private var rate = WorkJobs.defaults(for: WorkJobs.firstID).string(forKey: "workHourlyRateText") ?? ""
    @State private var pendingRemoval: WorkHourEntry?
    private var amount: Double? { Double(rate.replacingOccurrences(of: ",", with: ".")) }

    private func save(_ updated: [WorkHourEntry]) -> Bool {
        guard WorkJobs.saveAll(updated, replacing: shifts) else {
            needsReload = true
            return false
        }
        shifts = updated
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if needsReload {
                Label("Saved shifts changed or could not be read. Editing is paused to protect your records.",
                      systemImage: "exclamationmark.triangle")
                Button("Reload saved shifts") {
                    if let saved = WorkJobs.loadLedger() {
                        shifts = saved
                        rate = WorkJobs.defaults(for: job).string(forKey: "workHourlyRateText") ?? ""
                        needsReload = false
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
                    TextField("0.00", text: $rate).frame(width: 84)
                }
                HStack {
                    DatePicker("Shift", selection: $date, displayedComponents: .date)
                    Stepper("\(hours) h", value: $hours, in: 0...23)
                    Stepper("\(minutes) min", value: $minutes, in: 0...59)
                    Spacer()
                    Button("Add shift") {
                        guard let amount, amount > 0, amount.isFinite else { return }
                        let entry = WorkHourEntry(date: date, hours: hours, minutes: minutes)
                        if save([WorkJobs.tagged(entry, for: job)] + shifts) {
                            WorkJobs.defaults(for: job).set(rate, forKey: "workHourlyRateText")
                        }
                    }.buttonStyle(.borderedProminent)
                    .disabled(hours + minutes == 0 || (amount ?? 0) <= 0 || amount?.isFinite != true)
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
            Alert(title: Text("Remove this shift?"), primaryButton: .destructive(Text("Remove")) {
                _ = save(shifts.filter { $0.id != entry.id })
            }, secondaryButton: .cancel())
        }
    }
}
