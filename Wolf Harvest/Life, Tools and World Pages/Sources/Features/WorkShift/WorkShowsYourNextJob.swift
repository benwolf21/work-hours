import SwiftUI

/// A job you are going after, from the job search, as the Work page shows it.
public struct WorkJobLead: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let company: String
    public let stage: Int
    public let pay: String
    public let followUp: Date?
    public init(id: String, title: String, company: String, stage: Int, pay: String, followUp: Date?) {
        self.id = id; self.title = title; self.company = company; self.stage = stage; self.pay = pay; self.followUp = followUp
    }
    public var hourly: Double? { WorkNextJob.hourly(from: pay) }
}

/// The job search inside Work: the Mac fills it from LifeSaver's saved jobs.
@MainActor public final class WorkNextJob: ObservableObject {
    public static let shared = WorkNextJob()
    public enum Sheet: Identifiable, Equatable {
        case search, lead(String), addLink
        public var id: String { switch self { case .search: return "search"; case .lead(let id): return "lead:" + id; case .addLink: return "add" } }
    }
    public static let stages = ["To apply", "Applied", "Heard back", "Interview", "Offer"]
    static let hiredKey = "workJobsYouGot"
    @Published public private(set) var leads: [WorkJobLead] = []
    @Published public private(set) var readingEmail = false
    @Published public var sheet: Sheet?
    @Published public var message = ""
    public var refresh: (() -> Void)?
    public var checkEmail: (() -> Void)?
    public var gotTheJob: ((String) -> Void)?
    public var screen: ((Sheet) -> AnyView)?
    public var connected: Bool { screen != nil }
    public init() {}

    public func show(leads: [WorkJobLead], readingEmail: Bool) {
        let got = Set(UserDefaults.standard.stringArray(forKey: Self.hiredKey) ?? [])
        let shown = leads.filter { !got.contains($0.id) && $0.stage < Self.stages.count }
        if shown != self.leads { self.leads = shown }
        if readingEmail != self.readingEmail { self.readingEmail = readingEmail }
    }

    /// An offer you took becomes a job on the Work page with its own shifts and paychecks.
    @discardableResult public func took(_ lead: WorkJobLead) -> String? {
        guard let job = WorkJobs.addJob() else { message = "The Work page holds \(WorkJobs.mostJobs) jobs. Remove one to add \(lead.company.isEmpty ? lead.title : lead.company)."; return nil }
        let store = WorkJobs.defaults(for: job)
        store.set(lead.company.isEmpty ? lead.title : lead.company, forKey: "workEmployerName")
        if let rate = lead.hourly { store.set(String(format: "%.2f", rate), forKey: "workHourlyRateText") }
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: Self.hiredKey) ?? []) + [lead.id], forKey: Self.hiredKey)
        gotTheJob?(lead.id)
        leads.removeAll { $0.id == lead.id }
        message = "\(WorkJobs.name(of: job)) is on your Work page now."
        return job
    }

    nonisolated public static func hourly(from pay: String) -> Double? {
        let text = pay.lowercased().replacingOccurrences(of: ",", with: "")
        guard let match = text.range(of: #"\d+(\.\d+)?"#, options: .regularExpression), let value = Double(text[match]), value > 0 else { return nil }
        if text.range(of: #"\d+(\.\d+)?\s*k\b"#, options: .regularExpression) != nil { return value * 1000 / 2080 }
        if text.contains("hour") || text.contains("/hr") || text.contains("/h") || text.contains("hr") { return value }
        if text.contains("year") || text.contains("/yr") || text.contains("annual") || value >= 1000 { return (value * (text.contains("k") ? 1000 : 1)) / 2080 }
        return value < 200 ? value : nil
    }
}

/// The last column of the Work page: the job you are going after next.
struct WorkNextJobColumn: View {
    let theme: WolfTheme
    var onTook: () -> Void = {}
    @ObservedObject private var search = WorkNextJob.shared

    private var currentRate: (name: String, rate: Double)? {
        WorkJobs.ids.map { (WorkJobs.name(of: $0), WorkJobs.hourlyRate(of: $0)) }.first { $0.1 > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Next job").font(adaptiveFont(20, weight: .bold, theme: theme)).foregroundColor(theme.primaryText)
                Spacer(minLength: 4)
                Button { search.checkEmail?() } label: {
                    if search.readingEmail { ProgressView().controlSize(.small) } else { Image(systemName: "envelope.badge") }
                }
                .buttonStyle(.plain).foregroundColor(theme.accent).disabled(search.readingEmail)
                .help("Read your Gmail for answers, interviews and offers")
            }
            .padding(.horizontal, 4)
            HStack(spacing: 8) {
                Button { search.sheet = .search } label: { Label("Find jobs", systemImage: "magnifyingglass") }.buttonStyle(.roomSecondary)
                Button { search.sheet = .addLink } label: { Label("Paste a job link", systemImage: "link") }.buttonStyle(.roomSecondary)
            }
            if !search.message.isEmpty { Text(search.message).font(.system(size: 12)).foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if search.leads.isEmpty {
                        Text("No job saved yet. Find jobs or paste a link, and each one you save shows here until you get it.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 6)
                    }
                    ForEach((0..<WorkNextJob.stages.count).reversed(), id: \.self) { stage in
                        let rows = search.leads.filter { $0.stage == stage }
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(WorkNextJob.stages[stage].uppercased()) · \(rows.count)").font(.system(size: 11, weight: .bold)).tracking(1).foregroundColor(theme.accent.opacity(0.8))
                                ForEach(rows) { row($0) }
                            }
                        }
                    }
                }.padding(.trailing, 4)
            }
        }
        .padding(12)
        .harvestCard(theme)
        .onAppear { search.refresh?() }
    }

    private func row(_ lead: WorkJobLead) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Button { search.sheet = .lead(lead.id) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lead.title).font(.system(size: 13, weight: .semibold)).foregroundColor(theme.primaryText).lineLimit(2)
                    if !lead.company.isEmpty { Text(lead.company).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                    HStack(spacing: 6) {
                        if !lead.pay.isEmpty { Text(lead.pay).font(.system(size: 11.5, weight: .medium)).foregroundColor(theme.primaryText.opacity(0.8)).lineLimit(1) }
                        if let hourly = lead.hourly, let now = currentRate {
                            let more = hourly - now.rate
                            Text(String(format: "%@$%.2f/h vs %@", more >= 0 ? "+" : "-", abs(more), now.name))
                                .font(.system(size: 11, weight: .semibold)).foregroundColor(more >= 0 ? .green : .orange).lineLimit(1)
                        }
                    }
                    if let due = lead.followUp {
                        Text(Calendar.current.isDateInToday(due) || due < Date() ? "Follow up today" : "Follow up " + due.formatted(.relative(presentation: .named)))
                            .font(.system(size: 11)).foregroundColor(due < Date().addingTimeInterval(86400) ? .orange : .secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            if lead.stage == WorkNextJob.stages.count - 1 {
                Button { if search.took(lead) != nil { onTook() } } label: { Label("I got this job", systemImage: "checkmark.seal.fill") }
                    .buttonStyle(.roomSecondary).help("Adds it to your Work page with its own shifts and paychecks")
            }
        }
        .padding(10)
        .harvestInnerTile(theme, corner: 10)
    }
}
