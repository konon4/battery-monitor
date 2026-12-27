import SwiftUI
import BatteryCore

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; return f
    }()
    static let dateTime: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
    }()

    static func pct(_ v: Double?, digits: Int = 0) -> String {
        guard let v else { return "—" }
        return String(format: "%.\(digits)f%%", v)
    }
    static func mAh(_ v: Double?) -> String {
        guard let v else { return "—" }
        return String(format: "%.0f mAh", v)
    }
    static func volts(_ v: Double?) -> String { v.map { String(format: "%.3f V", $0) } ?? "—" }
    static func milliamps(_ v: Double?) -> String { v.map { String(format: "%.0f mA", $0) } ?? "—" }

    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full; return f
    }()

    /// Elapsed duration as a plain span without "ago", e.g. "10 months", "1.8 years".
    static func duration(since date: Date, to now: Date = Date()) -> String {
        let days = max(0, now.timeIntervalSince(date) / 86_400)
        if days < 60 { return "\(Int(days.rounded())) days" }
        if days < 365 { return "\(Int((days / 30.44).rounded())) months" }
        return String(format: "%.1f years", days / 365.25)
    }
    static func temp(_ v: Double?) -> String { v.map { String(format: "%.1f °C", $0) } ?? "—" }
    static func days(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v >= 365 { return String(format: "%.1f yr", v / 365.25) }
        return String(format: "%.0f days", v)
    }
}

extension WearProjection.Confidence {
    var label: String { rawValue.capitalized }
    var color: Color {
        switch self { case .low: return .orange; case .medium: return .yellow; case .high: return .green }
    }
}

/// Color ramp for a health/level percentage.
func healthColor(_ pct: Double?) -> Color {
    guard let pct else { return .secondary }
    switch pct {
    case 90...:   return .green
    case 80..<90: return .mint
    case 60..<80: return .yellow
    case 40..<60: return .orange
    default:      return .red
    }
}

extension ADBDevice.State {
    var badge: (text: String, color: Color) {
        switch self {
        case .device:       return ("Connected", .green)
        case .unauthorized: return ("Unauthorized", .orange)
        case .offline:      return ("Offline", .red)
        case .unknown:      return ("Unknown", .secondary)
        }
    }
}

/// Wording for capacity figures, shared by the window and the PDF report.
enum CapacityText {
    static func title(_ sample: BatterySample?) -> String {
        switch sample?.healthSource {
        case .chargeCounter, .lastFullCharge: return "Usable capacity"
        default: return "Full capacity"
        }
    }

    /// Explains a gap between usable capacity and the gauge's cell rating, or why there is
    /// no health figure. `nil` when there is nothing to explain.
    static func note(_ sample: BatterySample?, design: Int?) -> String? {
        guard let sample else { return nil }
        if sample.healthPercent == nil, sample.learnedCapacityMAh != nil, design != nil {
            return sample.levelPercent < 50
                ? "No reliable capacity reading at \(sample.levelPercent)%. Charge above 50% and capture again."
                : "This phone's charge counter gives no usable capacity figure."
        }
        guard let gap = sample.unusedCellPercent(designMAh: design) else { return nil }
        return "100% on this phone holds about \(Fmt.mAh(sample.estimatedFullCapacityMAh)), while its fuel gauge "
            + "rates the cell at \(Fmt.mAh(sample.learnedCapacityMAh)). The phone is not using about "
            + "\(Fmt.pct(gap)) of the design capacity, for example because firmware limits the charging voltage. "
            + "A new battery may not bring that part back."
    }

    /// One-line description of how health was measured, for the report footer.
    static func method(_ sample: BatterySample) -> String {
        switch sample.healthSource {
        case .samsungASOC: return "Samsung ASOC, the phone's own health figure"
        case .chargeCounter: return "usable capacity (charge counter ÷ charge level) ÷ design capacity"
        case .lastFullCharge: return "charge held at the last full charge ÷ design capacity"
        case .sysfsChargeFull, .batterystatsLearned: return "fuel-gauge learned capacity ÷ design capacity"
        case .derived: return "full capacity ÷ design capacity"
        case nil: return sample.healthPercent == nil ? "no reliable reading this time" : "the phone's battery statistics"
        }
    }
}
