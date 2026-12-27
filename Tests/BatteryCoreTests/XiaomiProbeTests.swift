import XCTest
@testable import BatteryCore

final class XiaomiProbeTests: XCTestCase {
    let pocoF3 = DeviceIdentity(serial: "ca3c6b60", model: "M2012K11AG",
                               codename: "alioth", manufacturer: "Xiaomi")

    func testParsesLearnedCapacityFromBatteryStats() throws {
        let stats = try Fixture.text("poco_f3_batterystats", ext: "txt")
        XCTAssertEqual(BatteryStatsParser.learnedCapacityMAh(stats), 4132)
        XCTAssertEqual(BatteryStatsParser.estimatedCapacityMAh(stats), 3636)
    }

    func testXiaomiProbeComputesHealthFromUsableCapacity() async throws {
        let battery = try Fixture.text("poco_f3_dumpsys", ext: "txt")
        let stats = try Fixture.text("poco_f3_batterystats", ext: "txt")
        let runner = FakeShellRunner(responses: [
            "dumpsys batterystats": stats,   // check the more specific command first
            "dumpsys battery": battery,
        ])
        let result = try await XiaomiProbe().read(pocoF3, via: runner, now: date(2026, 6, 8))
        let s = result.sample

        // 2065 mAh at 59% → ~3500 mAh usable of 4520 → ~77%; the learned 4132 is the cell.
        XCTAssertEqual(s.estimatedFullCapacityMAh!, 2065.048 / 0.59, accuracy: 1e-6)
        XCTAssertEqual(s.healthPercent!, 77.4, accuracy: 0.1)
        XCTAssertEqual(s.healthSource, .chargeCounter)
        XCTAssertEqual(s.learnedCapacityMAh, 4132)
        XCTAssertEqual(result.designCapacityMAh, 4520)
        // live fields from dumpsys battery
        XCTAssertEqual(s.levelPercent, 59)
        XCTAssertEqual(s.voltage!, 4.204, accuracy: 1e-6)
        XCTAssertEqual(s.temperatureC!, 31.7, accuracy: 1e-6)
        XCTAssertNil(s.cycleCount)   // not available without root on MIUI
        XCTAssertNil(s.bsoh)
    }

    func testRegistryRoutesXiaomiToXiaomiProbe() {
        XCTAssertEqual(DeviceRegistry.standard.probe(for: pocoF3)?.name, "Xiaomi (MIUI/HyperOS)")
    }

    func testGenericProbeUsesBatteryStatsFallback() async throws {
        // A non-Samsung, non-Xiaomi device with locked sysfs but batterystats available.
        let pixel = DeviceIdentity(serial: "p", model: "Pixel 8", codename: "shiba", manufacturer: "Google")
        let battery = try Fixture.text("poco_f3_dumpsys", ext: "txt")
        let stats = "  Last learned battery capacity: 4500 mAh\n"
        let runner = FakeShellRunner(responses: [
            "dumpsys batterystats": stats,
            "cat /sys": "",           // sysfs locked → empty
            "dumpsys battery": battery,
        ])
        let result = try await GenericAOSPProbe().read(pixel, via: runner, now: date(2026, 6, 8))
        // The charge counter (2065 mAh at 59%) wins over the learned cell capacity.
        XCTAssertEqual(result.sample.estimatedFullCapacityMAh!, 2065.048 / 0.59, accuracy: 1e-6)
        XCTAssertEqual(result.sample.learnedCapacityMAh, 4500)
        // Pixel 8 is not in the capacity catalog → no denominator → no health, only capacity.
        XCTAssertNil(result.sample.healthPercent)
        XCTAssertEqual(result.sample.healthSource, .chargeCounter)
    }

    func testGenericProbeUsesSysfsWhenReadable() async throws {
        let pixel = DeviceIdentity(serial: "p", model: "Pixel 8", codename: "shiba", manufacturer: "Google")
        let battery = try Fixture.text("poco_f3_dumpsys", ext: "txt")
        let runner = FakeShellRunner(responses: [
            "dumpsys battery": battery,
            "charge_full_design": "4500000",   // µAh; longest needle wins over "charge_full"
            "charge_full": "4050000",
            "cycle_count": "312",
        ])
        let result = try await GenericAOSPProbe().read(pixel, via: runner, now: date(2026, 6, 8))
        let s = result.sample

        XCTAssertEqual(s.healthPercent!, 90.0, accuracy: 1e-6)   // 4050 / 4500
        XCTAssertEqual(s.healthSource, .sysfsChargeFull)
        XCTAssertEqual(s.estimatedFullCapacityMAh!, 4050, accuracy: 1e-6)
        XCTAssertEqual(s.cycleCount, 312)
        XCTAssertEqual(result.designCapacityMAh, 4500)
    }
}
