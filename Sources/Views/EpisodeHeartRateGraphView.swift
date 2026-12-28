import Charts
import SwiftUI

struct EpisodeHeartRateGraphView: View {
    @Environment(\.dismiss) private var dismiss

    let summary: EpisodeHeartRateSummary
    var onSeekToTimestamp: ((Double) -> Void)? = nil

    private var minBPM: Double {
        let rawMin = summary.samples.map(\.bpm).min() ?? 55
        return max(35, floor((rawMin - 6) / 5) * 5)
    }

    private var maxBPM: Double {
        let rawMax = summary.samples.map(\.bpm).max() ?? 120
        return ceil((rawMax + 8) / 5) * 5
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerCard
                    summaryBadgesRow
                    chartCard
                    if !summary.topSpikes.isEmpty {
                        spikesSection
                    }
                }
                .padding(16)
            }
            .navigationTitle("Episode Pulse Graph")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .font(.title2.weight(.bold))
                .foregroundStyle(.pink)
                .frame(width: 44, height: 44)
                .background(Color.pink.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.animeTitle)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                Text("Episode \(summary.episodeNumber) · \(summary.samples.count) readings")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var summaryBadgesRow: some View {
        HStack(spacing: 10) {
            metricBadge(title: "Avg BPM", value: "\(Int(summary.averageBPM.rounded()))", tint: .blue)
            metricBadge(title: "Peak BPM", value: "\(Int(summary.peakBPM.rounded()))", tint: .pink)
            metricBadge(
                title: "Biggest Spike",
                value: summary.biggestSpike.map { "+\(Int($0.deltaAboveBaseline.rounded()))" } ?? "—",
                tint: .orange
            )
        }
    }

    private func metricBadge(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.3), lineWidth: 0.7)
        )
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Heart Rate Timeline")
                .font(.subheadline.weight(.bold))

            Chart {
                ForEach(summary.samples) { sample in
                    AreaMark(
                        x: .value("Time", sample.timestampSeconds),
                        y: .value("BPM", sample.bpm)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.pink.opacity(0.45), Color.pink.opacity(0.03)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Time", sample.timestampSeconds),
                        y: .value("BPM", sample.bpm)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(Color.pink)
                }

                ForEach(summary.topSpikes) { spike in
                    PointMark(
                        x: .value("Spike Time", spike.timestampSeconds),
                        y: .value("Spike BPM", spike.bpm)
                    )
                    .symbolSize(95)
                    .foregroundStyle(Color.orange)
                    .annotation(position: .top, spacing: 4) {
                        Text("\(Int(spike.bpm.rounded()))")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
            }
            .chartYScale(domain: minBPM...maxBPM)
            .chartXScale(domain: 0...max(60, summary.durationSeconds))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let sec = value.as(Double.self) {
                            Text(formatTimestamp(sec))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let onSeekToTimestamp else { return }
                            let plotFrame = proxy.plotFrame.map { geo[$0] } ?? .zero
                            let xInPlot = location.x - plotFrame.origin.x
                            guard let tappedTime: Double = proxy.value(atX: xInPlot) else { return }
                            if let nearest = summary.topSpikes.min(by: {
                                abs($0.timestampSeconds - tappedTime) < abs($1.timestampSeconds - tappedTime)
                            }) {
                                onSeekToTimestamp(nearest.timestampSeconds)
                                dismiss()
                            } else {
                                onSeekToTimestamp(max(0, tappedTime))
                                dismiss()
                            }
                        }
                }
            }
            .frame(height: 230)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
        )
    }

    private var spikesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(onSeekToTimestamp != nil ? "Hype Moments (Tap to Rewatch)" : "Top Hype Moments")
                .font(.subheadline.weight(.bold))

            ForEach(Array(summary.topSpikes.enumerated()), id: \.element.id) { index, spike in
                Button {
                    guard let onSeekToTimestamp else { return }
                    onSeekToTimestamp(spike.timestampSeconds)
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        Text("#\(index + 1)")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.orange, in: Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Int(spike.bpm.rounded())) BPM (+\(Int(spike.deltaAboveBaseline.rounded())) above baseline)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("at \(formatTimestamp(spike.timestampSeconds))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if onSeekToTimestamp != nil {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(onSeekToTimestamp == nil)
            }
        }
    }

    private func formatTimestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}
