import Foundation

/// The sensor recording behind one parking session, kept so a wrong floor can
/// be understood (height chart in the app, CSV export).
public struct DetectionTrace: Codable, Hashable, Identifiable, Sendable {
    /// Same as the parking session's id.
    public var id: UUID
    public var garageID: UUID
    public var createdAt: Date
    public var baselineRelativeAltitude: Double?
    public var readings: [SensorReading]
    public var stoppedAt: Date?
    public var walkStartedAt: Date?
    public var plateauStart: Date?
    public var plateauEnd: Date?
    /// Height relative to the entrance floor used for the estimate.
    public var parkedHeight: Double?

    public static let maxReadings = 900

    public init(sessionID: UUID, garageID: UUID, createdAt: Date = Date(), baselineRelativeAltitude: Double?,
                readings: [SensorReading], stoppedAt: Date?, walkStartedAt: Date?,
                plateauStart: Date?, plateauEnd: Date?, parkedHeight: Double?) {
        self.id = sessionID
        self.garageID = garageID
        self.createdAt = createdAt
        self.baselineRelativeAltitude = baselineRelativeAltitude
        let sorted = readings.sorted { $0.timestamp < $1.timestamp }
        if sorted.count > Self.maxReadings {
            let stride = Int((Double(sorted.count) / Double(Self.maxReadings)).rounded(.up))
            self.readings = sorted.enumerated().filter { $0.offset % stride == 0 }.map(\.element)
        } else {
            self.readings = sorted
        }
        self.stoppedAt = stoppedAt
        self.walkStartedAt = walkStartedAt
        self.plateauStart = plateauStart
        self.plateauEnd = plateauEnd
        self.parkedHeight = parkedHeight
    }

    public init(checkpoint: DetectionCheckpoint, result: DetectionAnalyzer.Result, conclusion: ParkDetector.Conclusion?) {
        self.init(sessionID: checkpoint.sessionID, garageID: checkpoint.garageID,
                  baselineRelativeAltitude: result.baseline?.relativeAltitude,
                  readings: checkpoint.readings, stoppedAt: conclusion?.stoppedAt,
                  walkStartedAt: conclusion?.walkStartedAt, plateauStart: result.plateau?.start,
                  plateauEnd: result.plateau?.end, parkedHeight: result.parkedHeight)
    }

    public struct Point: Hashable, Sendable {
        public var time: Date
        /// Metres above the entrance floor.
        public var height: Double
        public var onFoot: Bool
    }

    /// Height above the entrance floor over time.
    public var heightSeries: [Point] {
        guard let base = baselineRelativeAltitude else { return [] }
        return readings.compactMap { r in
            r.relativeAltitude.map { Point(time: r.timestamp, height: $0 - base, onFoot: r.isOnFoot) }
        }
    }

    public func csv() -> String {
        let iso = ISO8601DateFormatter()
        let start = readings.first?.timestamp ?? createdAt
        func f(_ v: Double?, _ digits: Int = 2) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "" }
        var lines = ["time,seconds,height_m,pressure_hpa,motion,stepping,speed_mps,gps_accuracy_m,latitude,longitude,event"]
        for r in readings {
            var event = ""
            if let s = stoppedAt, abs(r.timestamp.timeIntervalSince(s)) < 0.5 { event = "stopped" }
            if let s = plateauStart, abs(r.timestamp.timeIntervalSince(s)) < 0.5 { event = "rest_start" }
            if let s = walkStartedAt, abs(r.timestamp.timeIntervalSince(s)) < 0.5 { event = "walk_start" }
            let height = r.relativeAltitude.flatMap { rel in baselineRelativeAltitude.map { rel - $0 } }
            lines.append([
                iso.string(from: r.timestamp), f(r.timestamp.timeIntervalSince(start), 1), f(height),
                f(r.pressure.map { $0 * 10 }, 3), r.motionState.rawValue, r.stepping.map { $0 ? "1" : "0" } ?? "",
                f(r.speed, 1), f(r.horizontalAccuracy, 0), f(r.latitude, 6), f(r.longitude, 6), event,
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Keeps the most recent traces in their own file next to the main store, so
/// the widget never has to read them.
public final class TraceStore: @unchecked Sendable {
    public static let keep = 10
    public let fileURL: URL
    private let lock = NSLock()

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("DetectionTraces.json")
    }

    public func load() -> [DetectionTrace] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    public func trace(for sessionID: UUID) -> DetectionTrace? {
        load().first { $0.id == sessionID }
    }

    public func save(_ trace: DetectionTrace) {
        lock.lock(); defer { lock.unlock() }
        var all = read().filter { $0.id != trace.id }
        all.insert(trace, at: 0)
        all.sort { $0.createdAt > $1.createdAt }
        write(Array(all.prefix(Self.keep)))
    }

    public func remove(sessionID: UUID) {
        lock.lock(); defer { lock.unlock() }
        write(read().filter { $0.id != sessionID })
    }

    private func read() -> [DetectionTrace] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? ParkingStore.decoder.decode([DetectionTrace].self, from: data)) ?? []
    }

    private func write(_ traces: [DetectionTrace]) {
        if let data = try? ParkingStore.encoder.encode(traces) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}

public extension ParkingStore {
    var traces: TraceStore { TraceStore(directory: fileURL.deletingLastPathComponent()) }
}
