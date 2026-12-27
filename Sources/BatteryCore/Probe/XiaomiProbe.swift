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
                                      stats: stats, design: design, learnedAsLastResort: false)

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
    /// Set whenever ``fullMAh`` is, even if an unknown design capacity leaves health empty.
    let source: HealthSource?
    let fullMAh: Double?
    let learnedMAh: Double?

    /// - Parameter learnedAsLastResort: use the learned capacity as health on devices that
    ///   report no charge counter at all.
    init(level: Int, counter: Double?, stats: String, design: Int?, learnedAsLastResort: Bool) {
        let learned = BatteryStatsParser.learnedCapacityMAh(stats).map(Double.init)
            .flatMap { UsableCapacity.plausible($0, design) ? $0 : nil }
        let usable = UsableCapacity.estimate(
            levelPercent: level, chargeCounterMAh: counter,
            lastFullChargeMAh: BatteryStatsParser.estimatedCapacityMAh(stats).map(Double.init),
            designMAh: design)
        learnedMAh = learned
        if let usable {
            (fullMAh, source) = (usable.mAh, usable.source)
        } else if learnedAsLastResort, counter == nil, let learned {
            (fullMAh, source) = (learned, .batterystatsLearned)
        } else {
            (fullMAh, source) = (nil, nil)
        }
        healthPercent = fullMAh.flatMap { BatterySample.health($0, design) }
    }
}
