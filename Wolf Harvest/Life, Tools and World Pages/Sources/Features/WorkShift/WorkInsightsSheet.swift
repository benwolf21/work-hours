import SwiftUI

/// Real work analytics over the real shift ledger — no gamification, just answers:
/// how much this week/month, what's my REAL effective hourly, where is the month heading,
/// which days do I actually work, and a tax-ready CSV of everything.
struct WorkInsightsSheet: View {
    let entries: [WorkHourEntry]
    let hourlyRate: Double
    let netRatio: Double
    let employerName: String
    let theme: WolfTheme
    /// Same restore path `WorkHoursPanel` has — see `WorkShiftCSVImporter`. Defaults to a no-op
    /// so existing call sites don't need updating.
    var onImportEntries: ([WorkHourEntry]) -> Void = { _ in }
    var jobID: String = WorkJobs.firstID
    private var jobDefaults: UserDefaults { WorkJobs.defaults(for: jobID) }

    @State private var exportURL: URL?
    @State private var whatIfShifts = 0
    @State private var showCSVImporter = false
    @State private var importResult: ShiftsCSVImportResult?

    // MARK: - Computation

    private var calendar: Calendar { Calendar.current }

    private func minutes(in interval: DateInterval) -> Int {
        entries.filter { interval.contains($0.date) }.reduce(0) { $0 + $1.totalMinutes }
    }

    private var thisWeek: DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: Date()) ?? DateInterval(start: Date(), duration: 0)
    }
    private var thisMonth: DateInterval {
        calendar.dateInterval(of: .month, for: Date()) ?? DateInterval(start: Date(), duration: 0)
    }

    private var weekMinutes: Int { minutes(in: thisWeek) }
    private var monthMinutes: Int { minutes(in: thisMonth) }
    private var monthGross: Double { Double(monthMinutes) / 60 * hourlyRate }
    private var monthNet: Double { monthGross * netRatio }

    /// Straight-line projection: month earnings so far ÷ elapsed days × total days.
    private var projectedMonthNet: Double {
        let elapsed = max(Date().timeIntervalSince(thisMonth.start) / 86_400, 1)
        let total = thisMonth.duration / 86_400
        return monthNet / elapsed * total
    }

    /// Real effective hourly from the last verified pay stub (net ÷ hours) — the truth number,
    /// after taxes and deductions, not the sticker rate.
    private var effectiveHourly: Double? {
        let stubHours = jobDefaults.double(forKey: "workLastStubHours")
        let stubNet = jobDefaults.double(forKey: "workLastStubNetPay")
        guard stubHours > 1, stubNet > 0 else { return nil }
        return stubNet / stubHours
    }

    // MARK: - Paycheck forecast (looks FORWARD — everything above looks back)

    /// Learned from verified paychecks; falls back to the typical setting, then biweekly.
    private var payPeriodDays: Int {
        let learned = jobDefaults.integer(forKey: "workLearnedPayPeriodDays")
        if learned > 0 { return learned }
        let typical = jobDefaults.integer(forKey: "workTypicalPayPeriodDays")
        return typical > 0 ? typical : 14
    }

    /// The pay period containing today — WolfPayPeriodClock is the ONE source of truth for this.
    /// (This view used to hand-roll its own version with raw interval math; it drifted a day off
    /// the real calendar and invented paydays the clock never predicted — the "July 24" bug.)
    private var currentPayPeriod: DateInterval? {
        guard let period = WolfPayPeriodClock.currentPeriod(in: jobDefaults) else { return nil }
        // End-exclusive interval covering the whole final day.
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: period.end) ?? period.end
        return DateInterval(start: period.start, end: endExclusive)
    }

    private var nextPayday: Date? {
        WolfPayPeriodClock.currentPeriod(in: jobDefaults)?.estimatedPayDate
    }

    /// The real after-tax rate when a stub taught us one; the sticker estimate otherwise.
    private var netPerHour: Double { effectiveHourly ?? hourlyRate * netRatio }

    /// Average logged shift length over the last 30 days — what one "extra shift" is worth.
    private var averageShiftHours: Double {
        let cutoff = calendar.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let recent = entries.filter { $0.date >= cutoff }
        guard !recent.isEmpty else { return 8 }
        return Double(recent.reduce(0) { $0 + $1.totalMinutes }) / Double(recent.count) / 60
    }

    /// Hours already worked this period + hours still scheduled before it closes → forecast net.
    private var forecast: (workedHours: Double, scheduledHours: Double, net: Double)? {
        guard let period = currentPayPeriod else { return nil }
        let now = Date()
        let workedMinutes = entries
            .filter { period.contains($0.date) && $0.date <= now }
            .reduce(0) { $0 + $1.totalMinutes }
        let workedHours = Double(workedMinutes) / 60
        let scheduledHours = ScheduledShiftStore.shared.shifts.filter { $0.job == jobID }
            .filter { $0.plannedStart > now && $0.plannedStart < period.end }
            .reduce(0.0) { $0 + $1.plannedEnd.timeIntervalSince($1.plannedStart) / 3600 }
        let totalHours = workedHours + scheduledHours + Double(whatIfShifts) * averageShiftHours
        return (workedHours, scheduledHours, totalHours * netPerHour)
    }

    /// The wage-theft check: hours YOU logged inside the last stub's own period, minus the hours
    /// the stub actually paid. Positive beyond noise = the stub shorted you.
    private var lastStubHoursGap: Double? {
        let stubHours = jobDefaults.double(forKey: "workLastStubHours")
        let start = jobDefaults.double(forKey: "workLastStubPayPeriodStart")
        let end = jobDefaults.double(forKey: "workLastStubPayPeriodEnd")
        guard stubHours > 0, start > 0, end > start else { return nil }
        let period = DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
        let loggedHours = Double(entries.filter { period.contains($0.date) }.reduce(0) { $0 + $1.totalMinutes }) / 60
        return loggedHours - stubHours
    }

    /// Last 8 weeks of worked minutes, oldest first, for the trend bars.
    private var weeklyTrend: [(label: String, minutes: Int)] {
        (0..<8).reversed().compactMap { weeksAgo in
            guard let reference = calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: Date()),
                  let interval = calendar.dateInterval(of: .weekOfYear, for: reference) else { return nil }
            let formatter = DateFormatter()
            formatter.dateFormat = "M/d"
            return (formatter.string(from: interval.start), minutes(in: interval))
        }
    }

    /// Which weekdays actually carry the load (last 90 days).
    private var weekdayLoad: [(label: String, minutes: Int)] {
        let cutoff = calendar.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        let recent = entries.filter { $0.date >= cutoff }
        let symbols = calendar.shortWeekdaySymbols
        return (1...7).map { weekday in
            let total = recent.filter { calendar.component(.weekday, from: $0.date) == weekday }
                .reduce(0) { $0 + $1.totalMinutes }
            return (symbols[weekday - 1], total)
        }
    }

    private func hoursText(_ minutes: Int) -> String {
        "\(minutes / 60)h \(minutes % 60)m"
    }
    private func moneyText(_ value: Double) -> String {
        String(format: "$%.0f", value)
    }

    // MARK: - View

    // Inline card content now (per direct request: "no pop-ups for this kind of important
    // information") — the old List/NavigationStack sheet chrome is gone; WorkHoursPanel embeds
    // this inside its own collapsible card.
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            inlineSection("This week · this month") {
                HStack(spacing: 12) {
                    insightStat(hoursText(weekMinutes), "this week")
                    insightStat(hoursText(monthMinutes), "this month")
                    insightStat(moneyText(monthNet), "net so far")
                }
                .frame(maxWidth: .infinity)
            }

            inlineSection("The truth numbers") {
                insightRow("Sticker hourly", String(format: "$%.2f/hr", hourlyRate))
                if let effectiveHourly {
                    insightRow("Real hourly (after taxes, from your last stub)",
                               String(format: "$%.2f/hr", effectiveHourly))
                }
                insightRow("Projected month-end net", moneyText(projectedMonthNet))
            }

            inlineSection("Next paycheck forecast") {
                if let forecast, let payday = nextPayday {
                    insightRow("Payday", payday.formatted(.dateTime.weekday(.wide).month().day()))
                    insightRow("Worked so far this period", String(format: "%.1fh", forecast.workedHours))
                    insightRow("Still scheduled", String(format: "%.1fh", forecast.scheduledHours))
                    insightRow("Forecast net", moneyText(forecast.net))

                    Stepper(value: $whatIfShifts, in: 0...6) {
                        Text(whatIfShifts == 0
                             ? "What if I pick up extra shifts?"
                             : "What if: +\(whatIfShifts) shift\(whatIfShifts == 1 ? "" : "s") (≈\(String(format: "%.1f", averageShiftHours))h each)")
                            .font(.system(size: 13, weight: .regular))
                    }
                    if whatIfShifts > 0 {
                        insightRow("Extra shifts add",
                                   "+" + moneyText(Double(whatIfShifts) * averageShiftHours * netPerHour))
                    }

                    if let gap = lastStubHoursGap, gap > 0.25 {
                        Label(String(format: "Your last stub paid %.1fh LESS than the hours you logged in that period — worth checking.", gap),
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.orange)
                    }
                } else {
                    Text("Verify one paycheck (the card below) and the forecast unlocks — Wolf learns your pay period and real after-tax rate from it.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(.secondary)
                }
            }

            inlineSection("Last 8 weeks") {
                trendBars(weeklyTrend, tint: theme.accent)
                    .frame(height: 110)
            }

            inlineSection("Your real week shape (last 90 days)") {
                trendBars(weekdayLoad, tint: .orange)
                    .frame(height: 100)
            }

            inlineSection("Export") {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    exportURL = writeCSV()
                } label: {
                    Label("Export all shifts as CSV", systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.accent)
                }
                .buttonStyle(.plain)
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Share \(exportURL.lastPathComponent)", systemImage: "doc.text")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.accent)
                    }
                    .simultaneousGesture(TapGesture().onEnded {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    })
                }
                Text("Every logged shift with estimated gross/net — drop it into Numbers or hand it to a tax preparer.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(.secondary)

                Divider()

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showCSVImporter = true
                } label: {
                    Label("Import shifts from CSV", systemImage: "square.and.arrow.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.accent)
                }
                .buttonStyle(.plain)
                Text("Restore shifts from an old Wolf CSV export — new rows only, skips anything already logged.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(.secondary)
            }
        }
        .wolfFileImporter(
            isPresented: $showCSVImporter,
            allowedContentTypes: [.commaSeparatedText, .plainText, .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let didAccess = url.startAccessingSecurityScopedResource()
                defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let csv = String(data: data, encoding: .utf8) else {
                    importResult = .failure("Couldn't read that file.")
                    return
                }
                do {
                    let parsed = try WorkShiftCSVImporter.parse(csv)
                    let (merged, addedCount) = WorkShiftCSVImporter.merging(parsed, into: entries)
                    onImportEntries(merged)
                    importResult = .success(addedCount: addedCount, skippedCount: parsed.count - addedCount)
                } catch {
                    importResult = .failure("That doesn't look like a Wolf shifts CSV export.")
                }
            case .failure:
                importResult = .failure("Couldn't open that file.")
            }
        }
        .alert(item: $importResult) { result in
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
    }

    private func inlineSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .black))
                .tracking(1.1)
                .foregroundColor(theme.accent.opacity(0.7))
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .harvestInnerTile(theme, corner: 12)
        }
    }

    private func insightStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 19, weight: .heavy))
                .foregroundColor(theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func insightRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .regular))
            Spacer()
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(theme.accent)
        }
    }

    private func trendBars(_ data: [(label: String, minutes: Int)], tint: Color) -> some View {
        let peak = max(data.map(\.minutes).max() ?? 1, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(data.enumerated()), id: \.offset) { _, point in
                VStack(spacing: 3) {
                    Text(point.minutes > 0 ? "\(Int((Double(point.minutes) / 60).rounded()))h" : "")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(tint.opacity(point.minutes == 0 ? 0.15 : 0.85))
                        .frame(height: max(CGFloat(point.minutes) / CGFloat(peak) * 64, 3))
                    Text(point.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - CSV

    private func writeCSV() -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        var csv = "date,hours,minutes,estimated_gross,estimated_net,note\n"
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            let gross = Double(entry.totalMinutes) / 60 * hourlyRate
            let note = (entry.note ?? "").replacingOccurrences(of: ",", with: ";")
            csv += "\(formatter.string(from: entry.date)),\(entry.hours),\(entry.minutes),"
            csv += String(format: "%.2f,%.2f,", gross, gross * netRatio)
            csv += "\(note)\n"
        }
        let safeEmployer = employerName.replacingOccurrences(of: " ", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wolf-shifts-\(safeEmployer)-\(formatter.string(from: Date())).csv")
        try? csv.data(using: .utf8)?.write(to: url)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}
