import Foundation

/// Reads battery health from Xiaomi / Redmi / Poco devices (MIUI / HyperOS).
///
/// MIUI locks `/sys/class/power_supply/**` behind root (even `uevent`), and `dumpsys
/// battery` omits health. Health is the *usable* capacity (see ``UsableCapacity``) against
/// the catalog design capacity; the fuel gauge's learned cell capacity is kept alongside.
///
/// Not available over ADB without root: charge cycle count (use dialer `*#*#6485#*#*`),
/// manufacture / first-use dates.
public struct XiaomiProbe: BatteryProbe {
    public init() {}
    public let name = "Xiaomi (MIUI/HyperOS)"

    public func supports(_ id: DeviceIdentity) -> Bool { id.isXiaomi }

    public func read(_ id: DeviceIdentity, via runner: ShellRunner, now: Date) async throws -> ProbeResult {
        let live = LiveBatteryFields(DumpsysScanner(try await runner.shell(serial: id.serial, "dumpsys battery")))
        let stats = (try? await runner.shell(serial: id.serial, "dumpsys batterystats")) ?? ""

        let design = DesignCapacityCatalog.capacity(forModel: id.model)

        let capacity = CapacityHealth(level: live.level, counter: live.chargeCounterMAh,
                                      stats: stats, design: design)

        let sample = BatterySample(
            deviceSerial: id.serial,
            timestamp: now,
            levelPercent: live.level,
            voltage: live.voltage,
            temperatureC: live.temperatureC,
            chargeCounterMAh: live.chargeCounterMAh,
            currentNowMA: live.currentNowMA,
            healthPercent: capacity.healthPercent,
            healthSource: capacity.source,
            bsoh: nil,
            cycleCount: nil,
            estimatedFullCapacityMAh: capacity.fullMAh,
            learnedCapacityMAh: capacity.learnedMAh
        )
        return ProbeResult(sample: sample, designCapacityMAh: design)
    }
}

/// Capacity-based health for devices without a direct health figure. Shared by the Xiaomi
/// probe and the generic batterystats fallback.
struct CapacityHealth {
    let healthPercent: Double?
    let source: HealthSource?
    let fullMAh: Double?
    let learnedMAh: Double?

    init(level: Int, counter: Double?, stats: String, design: Int?) {
        let learned = BatteryStatsParser.learnedCapacityMAh(stats).flatMap { $0 > 0 ? Double($0) : nil }
        let usable = UsableCapacity.estimate(
            levelPercent: level, chargeCounterMAh: counter,
            lastFullChargeMAh: BatteryStatsParser.estimatedCapacityMAh(stats).map(Double.init),
            designMAh: design)
        learnedMAh = learned

        // The learned value only stands in where the device has no charge counter at all.
        // With a counter but too low a level, no reading beats a flattering one.
        let full = usable?.mAh ?? ((counter ?? 0) > 0 ? nil : learned)
        fullMAh = full
        if let full, let design, design > 0 {
            healthPercent = min(100, full / Double(design) * 100)
            source = usable?.source ?? .batterystatsLearned
        } else {
            healthPercent = nil
            source = nil
        }
    }
}
