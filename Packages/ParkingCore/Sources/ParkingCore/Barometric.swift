import Foundation

/// Barometric helper functions.
public enum Barometric {
    static let gasConstant = 8.314_462_618 // J/(mol*K)
    static let molarMassAir = 0.028_964_4 // kg/mol
    static let gravity = 9.806_65 // m/s^2

    /// Height difference (metres) from pressure `p1` up to pressure `p2` using the
    /// hypsometric equation. Positive when p2 < p1 (p2 is higher up).
    /// Pressures may be in any unit as long as both use the same one.
    public static func heightDifference(from p1: Double, to p2: Double, temperatureCelsius: Double = 15) -> Double {
        guard p1 > 0, p2 > 0 else { return 0 }
        let t = temperatureCelsius + 273.15
        return (gasConstant * t) / (gravity * molarMassAir) * log(p1 / p2)
    }

    /// Approximate metres per kPa near sea level (about 83 m/kPa, 8.3 m/hPa).
    public static func metresPerKilopascal(atPressure p: Double = 101.325, temperatureCelsius: Double = 15) -> Double {
        heightDifference(from: p + 0.05, to: p - 0.05, temperatureCelsius: temperatureCelsius) / 0.1
    }
}
