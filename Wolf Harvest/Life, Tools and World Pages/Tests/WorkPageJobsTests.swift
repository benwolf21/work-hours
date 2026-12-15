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
    func testPracticeLedgerCanRepairAndRestartWithoutTouchingSavedJobs() throws {
        home.set("17", forKey: "workHourlyRateText")
        let other = WorkJobs.defaults(for: "job2")
        other.set("19", forKey: "workHourlyRateText")
        let original = Data("existing ledger".utf8)
        home.set(original, forKey: WorkJobs.entriesKey)

        PracticeDefaults.start()
        let practice = try XCTUnwrap(WorkJobs.home as? PracticeDefaults)
        let shifts = try WorkJobs.readLedger().get()
        XCTAssertEqual(shifts.count, 2)
        XCTAssertNil(WorkJobs.grossPay(shifts))
        let bytes = try XCTUnwrap(practice.data(forKey: WorkJobs.entriesKey))
        let rate = try XCTUnwrap(HourlyRate("25,50"))
        XCTAssertTrue(WorkJobs.repairRate(rate, for: WorkJobs.firstID,
                                         replacing: .text("1,000"), shifts: shifts))
        XCTAssertEqual(WorkJobs.grossPay(shifts), 131)
        XCTAssertEqual(WorkJobs.hourlyRate(of: "job2"), 20)
        XCTAssertTrue(practice.matchesGoal(shifts))
        XCTAssertFalse(practice.matchesGoal([]))
        XCTAssertEqual(practice.data(forKey: WorkJobs.entriesKey), bytes)
        XCTAssertTrue(WorkJobs.saveAll([], replacing: shifts))
        WorkJobs.defaults(for: "job2").set("88", forKey: "workHourlyRateText")

        PracticeDefaults.start()
        XCTAssertEqual(try WorkJobs.readLedger().get().count, 2)
        XCTAssertEqual(WorkJobs.rateText(for: WorkJobs.firstID), "1,000")
        XCTAssertEqual(WorkJobs.hourlyRate(of: "job2"), 20)
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
        XCTAssertEqual(home.string(forKey: "workHourlyRateText"), "17")
        XCTAssertEqual(other.string(forKey: "workHourlyRateText"), "19")
    }

    func testStandaloneRateAcceptsBothDecimalSeparatorsAndSurvivesReload() throws {
        let shift = WorkHourEntry(date: Date(), hours: 4, minutes: 0)
        for (text, expected) in [("20.50", 20.5), (" 20,50 ", 20.5), ("20,5", 20.5),
                                 (".75", 0.75), (",01", 0.01), ("1000", 1000.0)] {
            let rate = try XCTUnwrap(HourlyRate(text))
            XCTAssertEqual(rate.dollars, expected)
            home.set(rate.storageText, forKey: "workHourlyRateText")
            XCTAssertEqual(try XCTUnwrap(WorkJobs.grossPay([shift])), 4 * expected, accuracy: 0.001)
        }
    }

    func testStandaloneRateRejectsAmbiguousAmountsAndNumericLiterals() {
        for text in ["1,000", "1.000", "20,555", "1,000.50", "1 000", "20..5", "20,",
                     "0x20", "1e3", "1e308", "nan", "inf", "-1", "0", "0,00", "", " ",
                     String(repeating: "9", count: 200)] {
            XCTAssertNil(HourlyRate(text), text)
        }
    }

    func testStandaloneRateWithholdsPartialTotalsForInvalidSavedRates() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        let first = WorkHourEntry(date: Date(), hours: 4, minutes: 0)
        let second = WorkJobs.tagged(WorkHourEntry(date: Date(), hours: 2, minutes: 0), for: "job2")
        let other = WorkJobs.defaults(for: "job2")
        home.set("20", forKey: "workHourlyRateText")
        XCTAssertEqual(WorkJobs.grossPay([]), 0)
        for text in ["1,000", "nan", "1e3", "-5", "0", ""] {
            other.set(text, forKey: "workHourlyRateText")
            XCTAssertNil(WorkJobs.grossPay([first, second]), text)
            XCTAssertNil(WorkJobs.grossPay([second]), text)
            XCTAssertEqual(WorkJobs.grossPay([first]), 80)
            XCTAssertEqual(other.string(forKey: "workHourlyRateText"), text)
        }
        other.removeObject(forKey: "workHourlyRateText")
        XCTAssertNil(WorkJobs.grossPay([second]))
    }

    func testStandaloneRateRejectsCoercedNumbersAndBooleans() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        let first = WorkHourEntry(date: Date(), hours: 4, minutes: 0)
        let other = WorkHourEntry(date: Date(), hours: 4, minutes: 0, jobID: "job2")
        let shifts = [first, other]
        XCTAssertTrue(WorkJobs.saveAll(shifts))
        let original = try XCTUnwrap(home.data(forKey: WorkJobs.entriesKey))
        home.set("20", forKey: "workHourlyRateText")
        let settings = WorkJobs.defaults(for: "job2")
        for value: Any in [true, 42, 1.25] as [Any] {
            settings.set(value, forKey: "workHourlyRateText")
            XCTAssertNil(WorkJobs.grossPay([other]))
            XCTAssertNil(WorkJobs.grossPay(shifts))
            XCTAssertEqual(WorkJobs.grossPay([first]), 80)
            XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
        }
    }

    func testStandaloneRateAStaleRepairCannotOverwriteAnotherWrongType() throws {
        let shifts = [WorkHourEntry(date: Date(), hours: 4, minutes: 0)]
        XCTAssertTrue(WorkJobs.saveAll(shifts))
        let original = try XCTUnwrap(home.data(forKey: WorkJobs.entriesKey))
        let rate = try XCTUnwrap(HourlyRate("25,50"))
        let key = "workHourlyRateText"
        home.set(true, forKey: key)
        let snapshot = WorkJobs.savedRate(for: "job1")
        for replacement in [1, "", Data([1]), "1"] as [Any] {
            // Defaults can otherwise coalesce NSNumber(1) with the previous true.
            home.removeObject(forKey: key)
            home.set(replacement, forKey: key)
            XCTAssertFalse(WorkJobs.rateUnchanged(for: "job1", since: snapshot))
            XCTAssertFalse(WorkJobs.repairRate(rate, for: "job1", replacing: snapshot, shifts: shifts))
        }
        home.removeObject(forKey: key)
        XCTAssertFalse(WorkJobs.rateUnchanged(for: "job1", since: snapshot))
        home.set(true, forKey: key)
        XCTAssertTrue(WorkJobs.repairRate(rate, for: "job1", replacing: snapshot, shifts: shifts))
        XCTAssertEqual(WorkJobs.grossPay(shifts), 102)
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
    }

    func testStandaloneRateRepairKeepsEveryShiftAndTheOtherJob() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        let first = WorkHourEntry(date: Date(), hours: 4, minutes: 0)
        let second = WorkJobs.tagged(WorkHourEntry(date: Date(), hours: 2, minutes: 0), for: "job2")
        let shifts = [first, second]
        XCTAssertTrue(WorkJobs.saveAll(shifts))
        let original = try XCTUnwrap(home.data(forKey: WorkJobs.entriesKey))
        home.set("20", forKey: "workHourlyRateText")
        WorkJobs.defaults(for: "job2").set("1,000", forKey: "workHourlyRateText")
        let rate = try XCTUnwrap(HourlyRate("25,50"))
        XCTAssertTrue(WorkJobs.repairRate(rate, for: "job2", replacing: .text("1,000"), shifts: shifts))
        XCTAssertEqual(WorkJobs.rateText(for: "job1"), "20")
        XCTAssertEqual(WorkJobs.rateText(for: "job2"), "25.50")
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
        XCTAssertEqual(WorkJobs.grossPay(try WorkJobs.readLedger().get()), 131)
    }

    func testStandaloneRateRepairRefusesStaleOrUnreadableData() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        let shift = WorkHourEntry(date: Date(), hours: 1, minutes: 0)
        let rate = try XCTUnwrap(HourlyRate("20"))
        XCTAssertTrue(WorkJobs.saveAll([shift]))
        XCTAssertFalse(WorkJobs.repairRate(rate, for: "job2", replacing: .missing, shifts: [shift]))
        home.set("1,000", forKey: "workHourlyRateText")
        XCTAssertFalse(WorkJobs.repairRate(rate, for: "job1", replacing: .missing, shifts: [shift]))
        XCTAssertFalse(WorkJobs.repairRate(rate, for: "job1", replacing: .text("1,000"), shifts: [shift, shift]))
        home.set(Data([0xff]), forKey: WorkJobs.entriesKey)
        XCTAssertFalse(WorkJobs.repairRate(rate, for: "job1", replacing: .text("1,000"), shifts: [shift]))
        XCTAssertEqual(WorkJobs.rateText(for: "job1"), "1,000")
    }

    func testJobDirectoryWrongTypeSurvivesLaunchAndReload() throws {
        let records = oldShifts()
        home.set(records, forKey: WorkJobs.entriesKey)
        home.set("job1,job2", forKey: WorkJobs.listKey)
        WorkJobs.setUpTwoJobsIfNeeded()
        XCTAssertEqual(home.string(forKey: WorkJobs.listKey), "job1,job2")
        XCTAssertEqual(WorkJobs.readLedger(), .failure(.invalidJobList))
        XCTAssertNil(WorkJobs.addJob())
        XCTAssertEqual(WorkJobs.removeJob("job2"), -1)
        XCTAssertFalse(WorkJobs.saveAll([]))
        XCTAssertEqual(home.string(forKey: WorkJobs.listKey), "job1,job2")
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), records)

        home.set(["job1", "job2"], forKey: WorkJobs.listKey)
        XCTAssertEqual(try WorkJobs.readLedger().get().count, 2)
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), records)
    }

    func testJobDirectoryDoesNotSilentlyDropOrDuplicateChoices() {
        for ids in [["job1", "job2", "job2"], ["job1", "job1"], ["job1", ""],
                    ["job1", " job2"], ["job1", "job2", "job3", "job4"]] {
            home.set(ids, forKey: WorkJobs.listKey)
            XCTAssertEqual(WorkJobs.readLedger(), .failure(.invalidJobList), "Even an empty ledger needs an unambiguous job list")
            XCTAssertNil(WorkJobs.grossPay([]))
            XCTAssertFalse(WorkJobs.saveAll([]))
            XCTAssertNil(home.object(forKey: WorkJobs.entriesKey))
            XCTAssertEqual(home.stringArray(forKey: WorkJobs.listKey), ids)
        }
    }

    func testJobDirectoryAllowsImplicitFirstJobWithoutRewritingSettings() {
        let saved = ["job2", "job3"]
        home.set(saved, forKey: WorkJobs.listKey)
        XCTAssertEqual(WorkJobs.setUpTwoJobsIfNeeded(), ["job1", "job2", "job3"])
        XCTAssertEqual(WorkJobs.readLedger(), .success([]))
        XCTAssertEqual(home.stringArray(forKey: WorkJobs.listKey), saved)
    }

    func testJobDirectoryMissingFromMultiJobRestoreDoesNotInventJobTwo() throws {
        let shift = WorkHourEntry(date: Date(), hours: 2, minutes: 15, jobID: "job2")
        let bytes = try JSONEncoder().encode([shift])
        home.set(bytes, forKey: WorkJobs.entriesKey)
        WorkJobs.setUpTwoJobsIfNeeded()
        XCTAssertNil(home.object(forKey: WorkJobs.listKey))
        XCTAssertNil(WorkJobs.defaults(for: "job2").object(forKey: "workEmployerName"))
        XCTAssertEqual(WorkJobs.readLedger(), .failure(.missingJob))
        XCTAssertNil(WorkJobs.addJob())
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), bytes)
    }

    func testJobReferenceMissingAfterPartialRestore() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        WorkJobs.defaults(for: "job2").set("25", forKey: "workHourlyRateText")
        let shift = WorkHourEntry(date: Date(timeIntervalSince1970: 1), hours: 2, minutes: 0, jobID: "job2")
        XCTAssertTrue(WorkJobs.saveAll([shift]))
        let original = try XCTUnwrap(home.data(forKey: WorkJobs.entriesKey))

        // Restore only the job list from an earlier snapshot. Job 2 still has a cached rate.
        home.set(["job1"], forKey: WorkJobs.listKey)
        XCTAssertEqual(WorkJobs.readLedger(), .failure(.missingJob))
        XCTAssertNil(WorkJobs.grossPay([shift]))
        XCTAssertFalse(WorkJobs.saveAll([], replacing: [shift]))
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)

        home.set(["job1", "job2"], forKey: WorkJobs.listKey)
        XCTAssertEqual(WorkJobs.loadLedger(), [shift])
        XCTAssertEqual(WorkJobs.grossPay([shift]), 50)
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
    }

    func testJobReferenceMustExistBeforeSaving() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        let legacy = WorkHourEntry(date: Date(), hours: 1, minutes: 0)
        XCTAssertTrue(WorkJobs.saveAll([legacy]))
        let original = try XCTUnwrap(home.data(forKey: WorkJobs.entriesKey))
        for id in ["", " ", "job3", "job2 "] {
            let invalid = WorkJobs.tagged(legacy, for: id)
            XCTAssertFalse(WorkJobs.saveAll([invalid]))
            XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
        }
        XCTAssertEqual(WorkJobs.loadLedger(), [legacy])
    }

    func testJobReferenceCannotBeRemovedWhenShiftsAreUnreadable() {
        let jobs = WorkJobs.setUpTwoJobsIfNeeded()
        home.set(Data([0xff]), forKey: WorkJobs.entriesKey)
        XCTAssertEqual(WorkJobs.removeJob("job2"), -1)
        XCTAssertEqual(WorkJobs.ids, jobs)
    }

    func testDuplicateIdentityCannotRemoveTwoShiftsAtOnce() throws {
        WorkJobs.setUpTwoJobsIfNeeded()
        let first = WorkHourEntry(date: Date(timeIntervalSince1970: 1), hours: 3, minutes: 20)
        let second = WorkHourEntry(id: first.id, date: first.date, hours: 2, minutes: 30, jobID: "job2")
        let original = try JSONEncoder().encode([first, second])
        home.set(original, forKey: WorkJobs.entriesKey)
        XCTAssertNil(WorkJobs.loadLedger())
        XCTAssertFalse(WorkJobs.saveAll([], replacing: [first, second]))
        XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
    }

    func testInvalidDurationsCannotEnterOrReplaceTheLedger() throws {
        let original = oldShifts()
        for (hours, minutes) in [(-1, 30), (2, -1), (Int.max, 0), (Int.max / 60, 59)] {
            let bad = WorkHourEntry(date: Date(timeIntervalSince1970: 1), hours: hours, minutes: minutes)
            home.set(original, forKey: WorkJobs.entriesKey)
            XCTAssertFalse(WorkJobs.saveAll([bad]))
            XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), original)
            let damaged = try JSONEncoder().encode([bad])
            home.set(damaged, forKey: WorkJobs.entriesKey)
            XCTAssertNil(WorkJobs.loadLedger())
            XCTAssertFalse(WorkJobs.saveAll([]))
            XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), damaged)
        }
    }

    func testSameDateAndDurationAreAllowedWithDistinctIDs() throws {
        let date = Date(timeIntervalSince1970: 1)
        let first = WorkHourEntry(date: date, hours: 4, minutes: 0)
        let second = WorkHourEntry(date: date, hours: 4, minutes: 0)
        XCTAssertTrue(WorkJobs.saveAll([first, second]))
        XCTAssertFalse(WorkJobs.saveAll([first, first], replacing: [first, second]))
        XCTAssertEqual(WorkJobs.loadLedger(), [first, second])
        XCTAssertTrue(WorkJobs.saveAll([second], replacing: [first, second]))
        XCTAssertEqual(WorkJobs.loadLedger(), [second])
    }

    func testReloadReportsTheSpecificIssueAndAcceptsARestoredCopy() throws {
        let shift = WorkHourEntry(date: Date(timeIntervalSince1970: 1), hours: 1, minutes: 20)
        var invalid = shift
        invalid.minutes = -1
        let encoder = JSONEncoder()
        let cases: [(Data, WorkJobs.LedgerProblem)] = [
            (Data("broken".utf8), .unreadable),
            (try encoder.encode([shift, shift]), .duplicateID),
            (try encoder.encode([invalid]), .invalidDuration)
        ]
        for (bytes, reason) in cases {
            home.set(bytes, forKey: WorkJobs.entriesKey)
            XCTAssertEqual(WorkJobs.readLedger(), .failure(reason))
            XCTAssertEqual(home.data(forKey: WorkJobs.entriesKey), bytes)
            home.set(try encoder.encode([shift]), forKey: WorkJobs.entriesKey)
            XCTAssertEqual(WorkJobs.readLedger(), .success([shift]))
        }
    }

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

    func testTwoJobsKeepTheirShiftsAndRatesApart() throws {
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
        XCTAssertEqual(try XCTUnwrap(WorkJobs.grossPay(WorkJobs.allEntries())), 11.5 * 20 + 3 * 10, accuracy: 0.001)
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
