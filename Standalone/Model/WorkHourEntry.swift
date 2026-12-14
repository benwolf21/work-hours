import Foundation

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
