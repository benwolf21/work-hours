import XCTest
#if SWIFT_PACKAGE
@testable import WorkHours
#else
@testable import WolfPhoneFeatures
#endif

final class WorkPageJobsTests: XCTestCase {
    private var home: UserDefaults!
    private var folder: URL!
    private let domain = "WorkPageJobsTests.\(UUID().uuidString)"

    override func setUp() {
        home = UserDefaults(suiteName: domain)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(domain, isDirectory: true)
        WorkJobs.home = home
        WorkJobs.suitePrefix = domain + ".work."
        WorkJobs.backupFolder = folder
    }

    override func tearDown() {
        for id in ["job2", "job3"] { home.removePersistentDomain(forName: domain + ".work." + id) }
        home.removePersistentDomain(forName: domain)
        try? FileManager.default.removeItem(at: folder)
        WorkJobs.home = .standard
    }

    #if SWIFT_PACKAGE
    func testUnreadableArchiveIsNeverReplacedByANewShift() {
        let original = Data("incomplete backup".utf8)
        home.set(original, forKey: WorkJobs.entriesKey)
        WorkJobs.saveAll([WorkHourEntry(date: Date(), hours: 1, minutes: 0)])
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
        XCTAssertNil(WorkJobs.loadLedger())
        home.set("unexpected value", forKey: WorkJobs.entriesKey)
        XCTAssertFalse(WorkJobs.saveAll([]))
        XCTAssertEqual(home.string(forKey: WorkJobs.entriesKey), "unexpected value")
    }

    func testReloadBeforeSavingOverAnExternallyChangedLedger() throws {
        let empty = try XCTUnwrap(WorkJobs.loadLedger())
        XCTAssertTrue(empty.isEmpty)
        home.set(oldShifts(), forKey: WorkJobs.entriesKey)
        XCTAssertFalse(WorkJobs.saveAll([], replacing: empty))
        let fresh = try XCTUnwrap(WorkJobs.loadLedger())
        XCTAssertEqual(fresh.count, 2)
        XCTAssertTrue(WorkJobs.saveAll([fresh[1]], replacing: fresh))
        XCTAssertEqual(WorkJobs.loadLedger(), [fresh[1]])
    }
    #endif

    private func oldShifts() -> Data {
        Data(#"[{"id":"10DF2869-74C6-464B-83C4-CF882E9FDD54","date":792000000,"hours":5,"minutes":30,"note":"SHIFT_RANGE:11:30 AM – 5:30 PM"},{"id":"20DF2869-74C6-464B-83C4-CF882E9FDD54","date":792086400,"hours":6,"minutes":0}]"#.utf8)
    }

    func testOldShiftsBecomeJobOneWithNothingLostOrRewritten() throws {
        let before = oldShifts()
        home.set(before, forKey: WorkJobs.entriesKey)
        home.set("18.50", forKey: "workHourlyRateText")

        let ids = WorkJobs.setUpTwoJobsIfNeeded()

        XCTAssertEqual(ids, ["job1", "job2"])
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), before)
        XCTAssertEqual(WorkJobs.entries(for: "job1").count, 2)
        XCTAssertEqual(WorkJobs.entries(for: "job2").count, 0)
        XCTAssertEqual(WorkJobs.name(of: "job1"), "My Job")
        XCTAssertEqual(WorkJobs.name(of: "job2"), "Job 2")
        XCTAssertEqual(WorkJobs.hourlyRate(of: "job1"), 18.50)
        XCTAssertEqual(WorkJobs.defaults(for: "job2").double(forKey: "workLastStubNetPay"), 0)
        let reopened = try JSONDecoder().decode([WorkHourEntry].self, from: JSONEncoder().encode(WorkJobs.allEntries()))
        XCTAssertNil(reopened[0].jobID)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(reopened), as: UTF8.self).contains("jobID"))
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(backups.count, 1)
    }

    func testTwoJobsKeepTheirShiftsAndRatesApart() {
        home.set(oldShifts(), forKey: WorkJobs.entriesKey)
        home.set("20", forKey: "workHourlyRateText")
        WorkJobs.setUpTwoJobsIfNeeded()
        WorkJobs.defaults(for: "job2").set("Second Job", forKey: "workEmployerName")
        WorkJobs.defaults(for: "job2").set("10", forKey: "workHourlyRateText")

        var all = WorkJobs.allEntries()
        all.insert(WorkJobs.tagged(WorkHourEntry(date: Date(), hours: 3, minutes: 0), for: "job2"), at: 0)
        WorkJobs.saveAll(all)

        XCTAssertEqual(WorkJobs.entries(for: "job1").count, 2)
        XCTAssertEqual(WorkJobs.entries(for: "job2").map(\.totalMinutes), [180])
        XCTAssertEqual(WorkJobs.grossPay(WorkJobs.allEntries()), 11.5 * 20 + 3 * 10, accuracy: 0.001)
        XCTAssertEqual(WorkJobs.job(named: "second job"), "job2")
        XCTAssertEqual(WorkJobs.job(named: "my job"), "job1")

        let replaced = WorkJobs.replacing(jobEntries: [], for: "job2", in: WorkJobs.allEntries())
        XCTAssertEqual(replaced.count, 2)

        XCTAssertEqual(WorkJobs.removeJob("job2"), 1)
        XCTAssertEqual(WorkJobs.ids.count, 2)
        WorkJobs.moveShiftsToFirstJob(from: "job2")
        XCTAssertEqual(WorkJobs.removeJob("job2"), 0)
        XCTAssertEqual(WorkJobs.ids, ["job1"])
        XCTAssertEqual(WorkJobs.allEntries().count, 3)
        XCTAssertNotNil(WorkJobs.addJob())
        XCTAssertNotNil(WorkJobs.addJob())
        XCTAssertNil(WorkJobs.addJob())
        XCTAssertEqual(WorkJobs.ids.count, 3)
    }

    #if !SWIFT_PACKAGE
    @MainActor
    func testGreatSageAddsUpEveryJobAndNamesOne() {
        home.set(Data(), forKey: WorkJobs.entriesKey)
        home.set("20", forKey: "workHourlyRateText")
        WorkJobs.setUpTwoJobsIfNeeded()
        WorkJobs.defaults(for: "job2").set("Second Job", forKey: "workEmployerName")
        WorkJobs.saveAll([WorkHourEntry(date: Date(), hours: 2, minutes: 0),
                          WorkJobs.tagged(WorkHourEntry(date: Date(), hours: 4, minutes: 0), for: "job2")])

        let both = LifePagesForGreatSage.workHours()
        XCTAssertTrue((both["this week"] as? String ?? "").hasPrefix("6h 00m"), "\(both)")
        let club = LifePagesForGreatSage.workHours(job: "Second Job")
        XCTAssertTrue((club["this week"] as? String ?? "").hasPrefix("4h 00m"), "\(club)")
        XCTAssertNotNil(LifePagesForGreatSage.workHours(job: "Nowhere")["problem"])
    }
    #endif
}
