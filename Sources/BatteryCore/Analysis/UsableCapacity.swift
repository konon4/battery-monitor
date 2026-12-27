import Foundation

/// How much charge a phone actually delivers between 0% and 100%, derived from its own
/// coulomb counter.
///
/// Why not the fuel gauge's *learned* capacity? `Last learned battery capacity` is the
/// gauge's `charge_full`: its rating of the whole **cell**. The firmware may stop charging
/// before the cell is full (e.g. a lowered charge-voltage limit), and then "100%" on screen
/// holds noticeably less. Seen on a Poco F3 in Dec 2026: learned 4058 mAh (90% of design)
/// while a full charge held 3514 mAh (78%) and AccuBattery measured 3421 mAh (76%).
public enum UsableCapacity {
    public struct Reading: Hashable, Sendable {
        public let mAh: Double
        public let source: HealthSource
    }

    /// Levels where `counter ÷ level` is trustworthy. Lower down, rounding of the level and
    /// the charge left at a displayed 0% inflate the ratio; at 100% the level is clamped
    /// while the counter keeps moving.
    static let counterLevels = 50...99

    /// - Parameters:
    ///   - chargeCounterMAh: charge in the battery now (`dumpsys battery` → Charge counter).
    ///   - lastFullChargeMAh: batterystats "Estimated battery capacity" — Android's own
    ///     `counter ÷ level` taken at the end of the last full charge.
    ///   - designMAh: factory capacity, used to reject counters that aren't absolute.
    public static func estimate(levelPercent: Int,
                                chargeCounterMAh: Double?,
                                lastFullChargeMAh: Double?,
                                designMAh: Int?) -> Reading? {
        guard let counter = chargeCounterMAh, counter > 0, levelPercent > 0 else { return nil }
        let fromCounter = counter / (Double(levelPercent) / 100)

        if counterLevels.contains(levelPercent) {
            return plausible(fromCounter, designMAh) ? Reading(mAh: fromCounter, source: .chargeCounter) : nil
        }
        // Until the first full charge after a stats reset Android reports the power
        // profile's factory value here, which would read as a brand-new battery. Accept it
        // only when the live counter roughly agrees.
        if let last = lastFullChargeMAh, levelPercent >= 10, plausible(last, designMAh),
           abs(last / fromCounter - 1) <= 0.12 {
            return Reading(mAh: last, source: .lastFullCharge)
        }
        if levelPercent >= 100, plausible(fromCounter, designMAh) {
            return Reading(mAh: fromCounter, source: .chargeCounter)
        }
        return nil
    }

    /// Some devices report a counter relative to boot or to the last charge; those land far
    /// outside any real capacity.
    private static func plausible(_ mAh: Double, _ design: Int?) -> Bool {
        guard let design, design > 0 else { return (500...15_000).contains(mAh) }
        return (0.3...1.15).contains(mAh / Double(design))
    }
}

public extension BatterySample {
    /// Re-derives health for readings taken by versions ≤ 1.3, which stored the learned cell
    /// capacity as health. Those readings kept the charge counter, so the usable capacity can
    /// be recovered; without this, history would show a false drop at the upgrade.
    /// Only call for devices whose health used to come from the learned capacity.
    func rederivingHealthFromChargeCounter(designMAh: Int?) -> BatterySample {
        guard learnedCapacityMAh == nil,
              healthSource == .batterystatsLearned || healthSource == nil,
              let learned = estimatedFullCapacityMAh,
              chargeCounterMAh != nil else { return self }
        let usable = UsableCapacity.estimate(levelPercent: levelPercent, chargeCounterMAh: chargeCounterMAh,
                                             lastFullChargeMAh: nil, designMAh: designMAh)
        let health = usable.flatMap { u in designMAh.map { min(100, u.mAh / Double($0) * 100) } }
        return BatterySample(id: id, deviceSerial: deviceSerial, timestamp: timestamp,
                             levelPercent: levelPercent, voltage: voltage, temperatureC: temperatureC,
                             chargeCounterMAh: chargeCounterMAh, currentNowMA: currentNowMA,
                             healthPercent: health, healthSource: health == nil ? nil : usable?.source,
                             bsoh: bsoh, cycleCount: cycleCount,
                             estimatedFullCapacityMAh: usable?.mAh, learnedCapacityMAh: learned)
    }

    /// Share of the design capacity (in percentage points) the fuel gauge sees in the cell
    /// but the phone never delivers. `nil` when it is too small to matter or unknown.
    func unusedCellPercent(designMAh: Int?) -> Double? {
        guard let learned = learnedCapacityMAh, let usable = estimatedFullCapacityMAh,
              let design = designMAh, design > 0,
              healthSource == .chargeCounter || healthSource == .lastFullCharge else { return nil }
        let gap = (learned - usable) / Double(design) * 100
        return gap >= 5 ? gap : nil
    }
}
