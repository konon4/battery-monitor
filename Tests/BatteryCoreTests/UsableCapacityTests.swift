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

    /// Before the first full charge Android prints the factory value; that must not pass as 100%.
    func testLowLevelRejectsPowerProfileDefault() async throws {
        let stats = "  Estimated battery capacity: 4520 mAh\n  Last learned battery capacity: 4058 mAh\n"
        let s = try await read(battery: battery(level: 20, counterMAh: 740), stats: stats)
        XCTAssertNil(s.healthPercent)
        XCTAssertNil(s.healthSource)
        XCTAssertNil(s.estimatedFullCapacityMAh)
        XCTAssertEqual(s.learnedCapacityMAh, 4058)
    }

    func testFullLevelPrefersLastFullChargeThenCounter() async throws {
        let withEstimate = try await read(battery: battery(level: 100, counterMAh: 3650), stats: decStats)
        XCTAssertEqual(withEstimate.estimatedFullCapacityMAh, 3514)
        let without = try await read(battery: battery(level: 100, counterMAh: 3650), stats: "")
        XCTAssertEqual(without.estimatedFullCapacityMAh, 3650)
        XCTAssertEqual(without.healthSource, .chargeCounter)
    }

    func testNoCounterFallsBackToLearned() async throws {
        let s = try await read(battery: battery(level: 80, counterMAh: nil), stats: decStats)
        XCTAssertEqual(s.healthPercent!, 4058.0 / 4520 * 100, accuracy: 1e-6)
        XCTAssertEqual(s.healthSource, .batterystatsLearned)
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
            let new = old.rederivingHealthFromChargeCounter(designMAh: 4520)
            XCTAssertEqual(new.id, old.id)
            XCTAssertEqual(new.timestamp, old.timestamp)
            XCTAssertEqual(new.healthPercent!, 76.8, accuracy: 0.1)
            XCTAssertEqual(new.healthSource, .chargeCounter)
            XCTAssertEqual(new.learnedCapacityMAh, 4132)
            XCTAssertEqual(new.rederivingHealthFromChargeCounter(designMAh: 4520), new)
        }
    }

    func testLegacyReadingAtLowLevelLosesHealth() {
        let new = legacy(level: 30, counter: 1100).rederivingHealthFromChargeCounter(designMAh: 4520)
        XCTAssertNil(new.healthPercent)
        XCTAssertEqual(new.learnedCapacityMAh, 4132)
    }

    func testRederivingLeavesOtherSourcesAlone() {
        let sysfs = legacy(level: 81, counter: 2811.5, source: .sysfsChargeFull)
        XCTAssertEqual(sysfs.rederivingHealthFromChargeCounter(designMAh: 4520), sysfs)
        let noCounter = legacy(level: 81, counter: nil)
        XCTAssertEqual(noCounter.rederivingHealthFromChargeCounter(designMAh: 4520), noCounter)
    }

    func testBelowThresholdProjectionIsFlagged() {
        let s = BatterySample(deviceSerial: "x", timestamp: date(2026, 12, 27), levelPercent: 86, healthPercent: 75.6)
        let p = WearEstimator(threshold: 80).project(samples: [s], firstUseDate: nil,
                                                     chemistry: .graphite, now: date(2026, 12, 27))
        XCTAssertEqual(p?.isBelowThreshold, true)
    }
}
