import Charts
import ParkingCore
import SwiftUI

/// Height above the entrance floor during a detection, with the garage's
/// floor ranges behind it, the stretch used as the car's resting height, and
/// the moment walking started. Makes a wrong floor easy to diagnose.
struct TraceChartView: View {
    let trace: DetectionTrace
    let garage: Garage?

    private struct Band: Identifiable {
        let id: UUID
        let name: String
        let low: Double
        let high: Double
    }

    var body: some View {
        let points = trace.heightSeries
        if points.count < 2 {
            Text("No barometer data was recorded for this session.")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            let t0 = points.first!.time, t1 = points.last!.time
            let lo = (points.map(\.height).min() ?? 0) - 1.5
            let hi = (points.map(\.height).max() ?? 0) + 1.5
            Chart {
                ForEach(bands(in: lo...hi)) { band in
                    RectangleMark(xStart: .value("Time", t0), xEnd: .value("Time", t1),
                                  yStart: .value("Height", band.low - 0.25), yEnd: .value("Height", band.high + 0.25))
                        .foregroundStyle(Theme.accent.opacity(0.10))
                        .annotation(position: .overlay, alignment: .leading) {
                            Text(band.name).font(.caption2.weight(.bold)).foregroundStyle(.secondary).padding(.leading, 4)
                        }
                }
                if let start = trace.plateauStart, let end = trace.plateauEnd {
                    RectangleMark(xStart: .value("Time", start), xEnd: .value("Time", max(end, start.addingTimeInterval(2))),
                                  yStart: .value("Height", lo), yEnd: .value("Height", hi))
                        .foregroundStyle(Theme.success.opacity(0.22))
                }
                ForEach(points, id: \.time) { p in
                    LineMark(x: .value("Time", p.time), y: .value("Height", p.height))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                }
                if let walk = trace.walkStartedAt {
                    RuleMark(x: .value("Time", walk))
                        .foregroundStyle(Theme.warning)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("walking").font(.caption2).foregroundStyle(Theme.warning)
                        }
                }
            }
            .chartYScale(domain: lo...hi)
            .chartYAxisLabel("m above entrance")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .frame(height: 220)
            HStack(spacing: 14) {
                legend(color: Theme.success.opacity(0.5), text: "Car at rest (used)")
                legend(color: Theme.accent.opacity(0.3), text: "Floor ranges")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 8)
            Text(text)
        }
    }

    private func bands(in range: ClosedRange<Double>) -> [Band] {
        guard let garage else { return [] }
        return FloorReferenceModel.references(for: garage)
            .filter { $0.high + 0.25 >= range.lowerBound && $0.low - 0.25 <= range.upperBound }
            .map { Band(id: $0.floorID, name: $0.floorName, low: $0.low, high: $0.high) }
    }
}

/// Section for the session detail screen: chart plus CSV export.
struct TraceSection: View {
    let session: ParkingSession
    let garage: Garage?
    @State private var trace: DetectionTrace?
    @State private var csvURL: URL?
    @State private var loaded = false

    var body: some View {
        Section {
            if let trace {
                TraceChartView(trace: trace, garage: garage)
                if let csvURL {
                    ShareLink(item: csvURL) {
                        Label("Export recording (CSV)", systemImage: "square.and.arrow.up")
                    }
                }
            } else if loaded {
                Text("No recording kept for this session. The app keeps the recordings of the last \(TraceStore.keep) automatic detections.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Height recording")
        } footer: {
            if trace != nil {
                Text("If the floor was wrong, check where the green stretch sits. Exporting the recording helps tune detection for your garage.")
            }
        }
        .task(id: session.id) {
            let loadedTrace = AppConfig.store.traces.trace(for: session.id)
            trace = loadedTrace
            loaded = true
            if let loadedTrace {
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("parking-\(session.floorName ?? "trace")-\(Int(session.timestamp.timeIntervalSince1970)).csv")
                try? loadedTrace.csv().write(to: url, atomically: true, encoding: .utf8)
                csvURL = url
            }
        }
    }
}
