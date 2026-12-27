import XCTest
@testable import BatteryCore

final class UsableCapacityTests: XCTestCase {
    private let pocoF3 = DeviceIdentity(serial: "x", model: "M2012K11AG",
                                        codename: "alioth", manufacturer: "Xiaomi")

    private func read(battery: String, stats: String) async throws -> BatterySample {
        let runner = FakeShellRunner(responses: ["dumpsys batterystats": stats, "dumpsys battery": battery])
        return try await XiaomiProbe().read(pocoF3, via: runner, now: date(2026, 12, 27)).sample
    }

    private func battery(level: Int, counterMAh: Int?) -> String {
        (counterMAh.map { "  Charge counter: \($0 * 1000)\n" } ?? "") + "  level: \(level)\n  voltage: 4200\n"
    }

    private let decStats = """
      Estimated battery capacity: 3514 mAh
      Last learned battery capacity: 4058 mAh
    """

    /// The regression: 1.3 reported 89.8% here while AccuBattery measured 76% (3421 mAh).
    func testPocoF3AgreesWithAccuBattery() async throws {
        let s = try await read(battery: Fixture.text("poco_f3_dec_dumpsys", ext: "txt"),
                               stats: Fixture.text("poco_f3_dec_batterystats", ext: "txt"))
        XCTAssertEqual(s.healthPercent!, 76, accuracy: 2)
        XCTAssertEqual(s.healthSource, .chargeCounter)
        XCTAssertEqual(s.learnedCapacityMAh, 4058)
        XCTAssertEqual(HealthVerdict.from(healthPercent: s.healthPercent), .serviceSoon)
        XCTAssertEqual(s.unusedCellPercent(designMAh: 4520)!, 15, accuracy: 1)
    }

    func testLowLevelUsesLastFullCharge() async throws {
        let s = try await read(battery: battery(level: 20, counterMAh: 740), stats: decStats)
        XCTAssertEqual(s.estimatedFullCapacityMAh, 3514)
        XCTAssertEqual(s.healthSource, .lastFullCharge)
    }

    /// Before the first full charge Android prints the factory value; that must never pass as
    /// 100%, even when a moderately worn battery's counter roughly agrees with it.
    func testFactoryDefaultNeverReadsAsHealth() async throws {
        let stats = "  Estimated battery capacity: 4520 mAh\n  Last learned battery capacity: 4058 mAh\n"
        for (level, counter) in [(20, 740), (20, 812), (49, 1988)] {
            let s = try await read(battery: battery(level: level, counterMAh: counter), stats: stats)
            XCTAssertNil(s.healthPercent, "level \(level)")
            XCTAssertNil(s.healthSource)
            XCTAssertNil(s.estimatedFullCapacityMAh)
            XCTAssertEqual(s.learnedCapacityMAh, 4058)
        }
        for (level, counter) in [(50, 2029), (99, 4017), (100, 4058)] {
            let s = try await read(battery: battery(level: level, counterMAh: counter), stats: stats)
            XCTAssertEqual(s.healthPercent!, 89.8, accuracy: 0.1, "level \(level)")
            XCTAssertEqual(s.healthSource, .chargeCounter)
        }
    }

    func testFullLevelPrefersLastFullChargeThenCounter() async throws {
        let withEstimate = try await read(battery: battery(level: 100, counterMAh: 3650), stats: decStats)
        XCTAssertEqual(withEstimate.estimatedFullCapacityMAh, 3514)
        let without = try await read(battery: battery(level: 100, counterMAh: 3650), stats: "")
        XCTAssertEqual(without.estimatedFullCapacityMAh, 3650)
        XCTAssertEqual(without.healthSource, .chargeCounter)
    }

    /// The learned capacity overstated Xiaomi health, so it must not come back as a fallback.
    func testXiaomiNeverReportsLearnedCapacityAsHealth() async throws {
        for (level, counter) in [(80, nil), (20, nil), (0, 0), (80, -5), (80, 0)] as [(Int, Int?)] {
            let s = try await read(battery: battery(level: level, counterMAh: counter), stats: decStats)
            XCTAssertNil(s.healthPercent, "level \(level), counter \(String(describing: counter))")
            XCTAssertEqual(s.learnedCapacityMAh, 4058)
        }
    }

    func testGenericDeviceWithoutCounterStillUsesLearned() async throws {
        let id = DeviceIdentity(serial: "g", model: "POCO F3", codename: "", manufacturer: "Other")
        let runner = FakeShellRunner(responses: ["dumpsys batterystats": decStats,
                                                 "dumpsys battery": battery(level: 80, counterMAh: nil), "cat /sys": ""])
        let s = try await GenericAOSPProbe().read(id, via: runner, now: date(2026, 12, 27)).sample
        XCTAssertEqual(s.healthPercent!, 4058.0 / 4520 * 100, accuracy: 1e-6)
        XCTAssertEqual(s.healthSource, .batterystatsLearned)
    }

    func testIgnoresNegativeAndAbsurdStats() async throws {
        XCTAssertNil(BatteryStatsParser.estimatedCapacityMAh("  Estimated battery capacity: -3514 mAh"))
        let s = try await read(battery: battery(level: 80, counterMAh: 2800),
                               stats: "  Last learned battery capacity: 4058000 mAh\n")
        XCTAssertNil(s.learnedCapacityMAh)
        XCTAssertNil(s.unusedCellPercent(designMAh: 4520))
        XCTAssertNil(UsableCapacity.estimate(levelPercent: 101, chargeCounterMAh: 3500,
                                             lastFullChargeMAh: nil, designMAh: 4520))
    }

    // MARK: Design capacity set by the user

    func testHealthFollowsTheProfileDesignCapacity() async throws {
        let fresh = try await read(battery: battery(level: 80, counterMAh: 2800), stats: decStats)
        XCTAssertEqual(fresh.applyingDesignCapacity(4000).healthPercent!, 87.5, accuracy: 1e-6)
        let old = legacy(level: 80, counter: 2800).rederivingUsableCapacity(designMAh: 4000)
        XCTAssertEqual(old.healthPercent!, 87.5, accuracy: 1e-6)
        XCTAssertEqual(fresh.applyingDesignCapacity(nil), fresh)
        XCTAssertEqual(fresh.applyingDesignCapacity(0), fresh)
        let samsung = legacy(level: 80, counter: 2800, source: .samsungASOC)
        XCTAssertEqual(samsung.applyingDesignCapacity(5000), samsung)
    }

    /// A model missing from the catalog has no health until the user enters its capacity, and
    /// its new readings must not be mistaken for ≤ 1.3 ones.
    func testUnknownModelKeepsItsCapacity() async throws {
        let redmi = DeviceIdentity(serial: "r", model: "Redmi X", codename: "", manufacturer: "Xiaomi")
        let runner = FakeShellRunner(responses: ["dumpsys batterystats": "",
                                                 "dumpsys battery": battery(level: 80, counterMAh: 3200)])
        let s = try await XiaomiProbe().read(redmi, via: runner, now: date(2026, 12, 27)).sample
        XCTAssertNil(s.healthPercent)
        XCTAssertEqual(s.healthSource, .chargeCounter)
        let reread = s.rederivingUsableCapacity(designMAh: 5000)
        XCTAssertEqual(reread, s)
        XCTAssertNil(reread.learnedCapacityMAh)
        XCTAssertEqual(reread.applyingDesignCapacity(5000).healthPercent!, 80, accuracy: 1e-6)
    }

    func testRejectsCounterThatIsNotAbsolute() {
        XCTAssertNil(UsableCapacity.estimate(levelPercent: 80, chargeCounterMAh: 400,
                                             lastFullChargeMAh: nil, designMAh: 4520))
        XCTAssertNil(UsableCapacity.estimate(levelPercent: 80, chargeCounterMAh: 9000,
                                             lastFullChargeMAh: nil, designMAh: 4520))
        XCTAssertNil(UsableCapacity.estimate(levelPercent: 0, chargeCounterMAh: 10,
                                             lastFullChargeMAh: 3514, designMAh: 4520))
        XCTAssertNil(UsableCapacity.estimate(levelPercent: 80, chargeCounterMAh: -5,
                                             lastFullChargeMAh: 3514, designMAh: 4520))
    }

    func testHealthyBatteryHasNoGapNote() {
        let s = BatterySample(deviceSerial: "x", timestamp: date(2026, 1, 1), levelPercent: 80,
                              healthPercent: 97, healthSource: .chargeCounter,
                              estimatedFullCapacityMAh: 4390, learnedCapacityMAh: 4450)
        XCTAssertNil(s.unusedCellPercent(designMAh: 4520))
    }

    // MARK: Readings stored by ≤ 1.3

    private func legacy(level: Int, counter: Double?, source: HealthSource? = .batterystatsLearned) -> BatterySample {
        BatterySample(deviceSerial: "x", timestamp: date(2026, 6, 8), levelPercent: level,
                      chargeCounterMAh: counter, healthPercent: 91.4, healthSource: source,
                      estimatedFullCapacityMAh: 4132)
    }

    func testRederivesLegacyReadings() {
        for source in [HealthSource.batterystatsLearned, nil] {
            let old = legacy(level: 81, counter: 2811.5, source: source)
            let new = old.rederivingUsableCapacity(designMAh: 4520)
            XCTAssertEqual(new.id, old.id)
            XCTAssertEqual(new.timestamp, old.timestamp)
            XCTAssertEqual(new.healthPercent!, 76.8, accuracy: 0.1)
            XCTAssertEqual(new.healthSource, .chargeCounter)
            XCTAssertEqual(new.learnedCapacityMAh, 4132)
            XCTAssertEqual(new.rederivingUsableCapacity(designMAh: 4520), new)
        }
    }

    func testRederivesLegacyReadingWithoutLearnedCapacity() {
        let old = BatterySample(deviceSerial: "x", timestamp: date(2026, 6, 8), levelPercent: 93, chargeCounterMAh: 3132.1)
        let new = old.rederivingUsableCapacity(designMAh: 4520)
        XCTAssertEqual(new.healthPercent!, 74.5, accuracy: 0.1)
        XCTAssertNil(new.learnedCapacityMAh)
    }

    func testLegacyReadingAtLowLevelLosesHealth() {
        let new = legacy(level: 30, counter: 1100).rederivingUsableCapacity(designMAh: 4520)
        XCTAssertNil(new.healthPercent)
        XCTAssertEqual(new.learnedCapacityMAh, 4132)
    }

    func testRederivingLeavesOtherSourcesAlone() {
        let sysfs = legacy(level: 81, counter: 2811.5, source: .sysfsChargeFull)
        XCTAssertEqual(sysfs.rederivingUsableCapacity(designMAh: 4520), sysfs)
        let noCounter = legacy(level: 81, counter: nil)
        XCTAssertEqual(noCounter.rederivingUsableCapacity(designMAh: 4520), noCounter)
    }

    func testBelowThresholdProjectionIsFlagged() {
        let s = BatterySample(deviceSerial: "x", timestamp: date(2026, 12, 27), levelPercent: 86, healthPercent: 75.6)
        let p = WearEstimator(threshold: 80).project(samples: [s], firstUseDate: nil,
                                                     chemistry: .graphite, now: date(2026, 12, 27))
        XCTAssertEqual(p?.isBelowThreshold, true)
    }
}
