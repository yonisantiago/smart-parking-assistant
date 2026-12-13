import Foundation

public enum Geo {
    /// Great-circle distance in metres (haversine).
    public static func distance(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    public static func distance(from reading: SensorReading, to garage: Garage) -> Double? {
        guard let lat = reading.latitude, let lon = reading.longitude else { return nil }
        return distance(lat1: lat, lon1: lon, lat2: garage.latitude, lon2: garage.longitude)
    }
}
