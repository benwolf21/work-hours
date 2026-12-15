import Foundation

/// Only the standalone practice window uses these in-memory preferences.
/// No lookup falls back to the regular ledger or an employer's saved settings.
final class PracticeDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    private var jobs: [String: PracticeDefaults] = [:]

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }

    func settings(for id: String) -> PracticeDefaults {
        if let existing = jobs[id] { return existing }
        let settings = PracticeDefaults()
        jobs[id] = settings
        return settings
    }

    private var original: [WorkHourEntry] = []

    func matchesGoal(_ shifts: [WorkHourEntry]) -> Bool {
        shifts == original && WorkJobs.hourlyRate(of: WorkJobs.firstID) == 25.5
            && WorkJobs.hourlyRate(of: "job2") == 20 && WorkJobs.grossPay(shifts) == 131
    }

    static func start() {
        let home = PracticeDefaults()
        WorkJobs.home = home
        home.set([WorkJobs.firstID, "job2"], forKey: WorkJobs.listKey)
        home.set("Market", forKey: "workEmployerName")
        home.set("1,000", forKey: "workHourlyRateText")
        let cafe = home.settings(for: "job2")
        cafe.set("Café", forKey: "workEmployerName")
        cafe.set("20", forKey: "workHourlyRateText")
        let day = Calendar.current.startOfDay(for: Date())
        let previous = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        let shifts = [
            WorkHourEntry(date: day, hours: 2, minutes: 0),
            WorkHourEntry(date: previous, hours: 4, minutes: 0, jobID: "job2")
        ]
        home.original = shifts
        let seeded = WorkJobs.saveAll(shifts)
        precondition(seeded, "Unable to initialize the practice ledger")
    }
}
