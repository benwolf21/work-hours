import Foundation

/// One weekday's business hours, stored as minutes-since-midnight so they're trivial to compare
/// and to apply onto an arbitrary `Date` via `Calendar.date(bySettingHour:minute:...)`.
struct WorkplaceDayHours: Codable, Equatable {
    var openMinutes: Int?
    var closeMinutes: Int?

    var openComponents: (hour: Int, minute: Int)? {
        openMinutes.map { ($0 / 60, $0 % 60) }
    }

    var closeComponents: (hour: Int, minute: Int)? {
        closeMinutes.map { ($0 / 60, $0 % 60) }
    }
}

/// Business hours per weekday (1 = Sunday ... 7 = Saturday, matching `Calendar.component(.weekday:)`).
/// Days you haven't set are simply absent from `byWeekday` — there's no forced "every day is the
/// same" default, since the reported real case is a workplace that closes at a different time on
/// Fridays than the rest of the week.
struct WorkplaceHours: Codable, Equatable, Sendable {
    var byWeekday: [Int: WorkplaceDayHours] = [:]

    func day(_ weekday: Int) -> WorkplaceDayHours? { byWeekday[weekday] }

    func closeComponents(forWeekday weekday: Int) -> (hour: Int, minute: Int)? {
        byWeekday[weekday]?.closeComponents
    }
}

extension WorkplaceDayHours: Sendable {}

/// Persists `WorkplaceHours` as JSON in `UserDefaults` — the same lightweight pattern the pay
/// period editor uses for its own settings, just structured (per-weekday) instead of flat.
enum WorkplaceHoursStore {
    private static let defaultsKey = "workplaceHoursV1"

    static func load() -> WorkplaceHours {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(WorkplaceHours.self, from: data) else {
            return WorkplaceHours()
        }
        return decoded
    }

    static func save(_ hours: WorkplaceHours) {
        guard let data = try? JSONEncoder().encode(hours) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
