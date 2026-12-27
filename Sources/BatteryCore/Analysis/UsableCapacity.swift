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
        guard let counter = chargeCounterMAh, counter > 0, (1...100).contains(levelPercent) else { return nil }
        let fromCounter = counter / (Double(levelPercent) / 100)
        let counterReading = plausible(fromCounter, designMAh)
            ? Reading(mAh: fromCounter, source: .chargeCounter) : nil
        if counterLevels.contains(levelPercent) { return counterReading }

        if levelPercent >= 10, let last = lastFullChargeMAh, plausible(last, designMAh),
           !looksLikeFactoryDefault(last, designMAh), abs(last / fromCounter - 1) <= 0.12 {
            return Reading(mAh: last, source: .lastFullCharge)
        }
        // At 100% the counter is itself the charge a full battery holds.
        return levelPercent == 100 ? counterReading : nil
    }

    /// Until the first full charge after a stats reset, Android reports the power profile's
    /// factory capacity instead of a measurement. The two can't be told apart near the design
    /// value, and a worn battery must never read as new, so such values are not used.
    private static func looksLikeFactoryDefault(_ mAh: Double, _ design: Int?) -> Bool {
        guard let design, design > 0 else { return true }
        return mAh >= 0.95 * Double(design)
    }

    /// Some devices report a counter relative to boot or to the last charge; those land far
    /// outside any real capacity.
    static func plausible(_ mAh: Double, _ design: Int?) -> Bool {
        guard let design, design > 0 else { return (500...15_000).contains(mAh) }
        return (0.3...1.15).contains(mAh / Double(design))
    }
}

public extension BatterySample {
    /// Re-derives capacity for readings taken by versions ≤ 1.3, which stored the learned cell
    /// capacity as health. Those readings kept the charge counter, so the usable capacity can
    /// be recovered; without this, history would show a false drop at the upgrade.
    /// Only call for devices whose health used to come from the learned capacity. Readings from
    /// 1.4 on always carry a ``HealthSource`` with their capacity, so they pass through.
    func rederivingUsableCapacity(designMAh: Int?) -> BatterySample {
        guard learnedCapacityMAh == nil,
              healthSource == .batterystatsLearned || healthSource == nil,
              chargeCounterMAh != nil else { return self }
        let usable = UsableCapacity.estimate(levelPercent: levelPercent, chargeCounterMAh: chargeCounterMAh,
                                             lastFullChargeMAh: nil, designMAh: designMAh)
        return with(fullMAh: usable?.mAh, learnedMAh: estimatedFullCapacityMAh, source: usable?.source,
                    health: usable.flatMap { Self.health($0.mAh, designMAh) })
    }

    /// Health as a share of `designMAh`, for readings where it is a capacity ratio. The mAh is
    /// what was measured; the design capacity may be corrected by the user at any time.
    func applyingDesignCapacity(_ designMAh: Int?) -> BatterySample {
        switch healthSource {
        case .chargeCounter, .lastFullCharge, .batterystatsLearned:
            guard let full = estimatedFullCapacityMAh, let health = Self.health(full, designMAh) else { return self }
            return with(fullMAh: full, learnedMAh: learnedCapacityMAh, source: healthSource, health: health)
        case .samsungASOC, .sysfsChargeFull, .derived, nil:
            return self
        }
    }

    internal static func health(_ fullMAh: Double, _ designMAh: Int?) -> Double? {
        guard let designMAh, designMAh > 0 else { return nil }
        return min(100, fullMAh / Double(designMAh) * 100)
    }

    private func with(fullMAh: Double?, learnedMAh: Double?, source: HealthSource?, health: Double?) -> BatterySample {
        BatterySample(id: id, deviceSerial: deviceSerial, timestamp: timestamp,
                      levelPercent: levelPercent, voltage: voltage, temperatureC: temperatureC,
                      chargeCounterMAh: chargeCounterMAh, currentNowMA: currentNowMA,
                      healthPercent: health, healthSource: source, bsoh: bsoh, cycleCount: cycleCount,
                      estimatedFullCapacityMAh: fullMAh, learnedCapacityMAh: learnedMAh)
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
