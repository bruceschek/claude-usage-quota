import SwiftUI
import ServiceManagement
import AppKit

private func barColor(forUsed pct: Double) -> Color {
    switch pct {
    case ..<50: return .green
    case 50..<80: return .orange
    default: return .red
    }
}

private func formatCountdown(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return "\(h)h \(m)m" }
    if m > 0 { return "\(m)m \(s)s" }
    return "\(s)s"
}

private let clockFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateStyle = .none
    f.timeStyle = .short
    return f
}()

private func formatClockTime(_ date: Date) -> String {
    clockFormatter.string(from: date)
}

private func formatAge(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    if total < 60 { return "\(total)s ago" }
    if total < 3600 { return "\(total / 60)m ago" }
    if total < 86_400 { return "\(total / 3600)h ago" }
    return "\(total / 86_400)d ago"
}

/// Progress bar with an optional tick mark showing expected proportional usage.
/// Tick position = fraction of the window's time elapsed, so if 40% of
/// the window has elapsed the tick sits at the 40% mark. Bar to the left of
/// the tick means you're under-pacing (good); bar to the right means over-pacing.
private struct TrackedBar: View {
    let actual: Double       // 0–100 used %, drives the fill
    var expected: Double? = nil  // 0–100 expected used % at this point in time
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.2))
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * CGFloat(actual / 100))
                if let exp = expected {
                    // Tick: clamped so it never clips outside the track bounds.
                    let x = max(0, min(geo.size.width - 2, geo.size.width * CGFloat(exp / 100) - 1))
                    Rectangle()
                        .fill(Color.primary.opacity(0.75))
                        .frame(width: 2)
                        .offset(x: x)
                }
            }
        }
        .frame(height: 6)
    }
}

private enum MenuBarDisplayMode: String, CaseIterable, Identifiable {
    case bars, text

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bars: return "Bar chart"
        case .text: return "Percentage text"
        }
    }
}

struct ContentView: View {
    @ObservedObject var store: UsageStore
    @AppStorage("showElapsedInBar") private var showElapsedInBar = false
    @AppStorage("menuBarDisplayMode") private var menuBarDisplayMode: MenuBarDisplayMode = .bars
    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Claude Usage Quota")
                .font(.headline)

            if let snap = store.snapshot {
                metrics(for: snap)
            } else {
                noData
            }

            Divider()
            footer
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([UsageLog.xlsxURL])
            } label: {
                Label("Reveal log in Finder", systemImage: "tablecells")
                    .font(.caption)
            }
            .buttonStyle(.link)

            Picker("Menu bar style", selection: $menuBarDisplayMode) {
                ForEach(MenuBarDisplayMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
            .font(.caption)
            .padding(.top, 2)

            Toggle("Also show time elapsed %", isOn: $showElapsedInBar)
                .font(.caption)
                .toggleStyle(.checkbox)
            Toggle("Launch at login", isOn: $launchAtLogin)
                .font(.caption)
                .toggleStyle(.checkbox)
                .onChange(of: launchAtLogin) { _, newValue in
                    do {
                        if newValue {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        // Revert to the real state if registration failed.
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }

            Divider()
            colorKey

            Divider()
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.link)
            .font(.body.weight(.medium))
        }
        .padding(16)
        .frame(width: 280)
        // The popover chrome is forced dark (see AppDelegate), but without this
        // the content view computes .secondary/.tertiary against the system's
        // actual light/dark setting, producing light-mode gray text on the dark
        // background — unreadably low contrast on a light-mode system.
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func metrics(for snap: UsageSnapshot) -> some View {
        let now = store.now
        let fiveHourTotal: Double = 5 * 3600
        let weekTotal: Double = 7 * 24 * 3600

        if let five = snap.fiveHour {
            let fiveUsed = 100 - five.remainingPercentage(now: now)
            // Expected: if usage tracked time linearly, used % = time elapsed %.
            let fiveExpected: Double? = five.hasResetSince(now: now) ? nil
                : max(0, min(100, (fiveHourTotal - five.timeRemaining(now: now)) / fiveHourTotal * 100))

            MetricRow(
                title: five.hasResetSince(now: now) ? "5-hour window" : "5-hour window resets in",
                value: five.hasResetSince(now: now) ? "ready" : formatCountdown(five.timeRemaining(now: now)),
                percent: nil,
                tag: five.hasResetSince(now: now) ? "already reset" : "at \(formatClockTime(five.resetsAt))"
            )

            MetricRow(
                title: "5-hour used",
                value: "\(Int(fiveUsed.rounded()))%",
                percent: fiveUsed,
                expectedPercent: fiveExpected,
                tag: five.hasResetSince(now: now) ? "after reset" : nil
            )
        }

        if let week = snap.sevenDay {
            let weekUsed = 100 - week.remainingPercentage(now: now)
            let weekExpected: Double? = week.hasResetSince(now: now) ? nil
                : max(0, min(100, (weekTotal - week.timeRemaining(now: now)) / weekTotal * 100))

            MetricRow(
                title: "Weekly used",
                value: "\(Int(weekUsed.rounded()))%",
                percent: weekUsed,
                expectedPercent: weekExpected,
                tag: week.hasResetSince(now: now) ? "after reset" : nil
            )
        }
    }

    private var noData: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No reading yet")
                .font(.subheadline.weight(.medium))
            Text("Run a Claude Code session to capture the first usage reading.")
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.75))
        }
    }

    /// Legend explaining how the used-% bar changes color as usage grows.
    private var colorKey: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Used bar color")
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.75))
            HStack(spacing: 12) {
                colorKeyItem(color: barColor(forUsed: 0), label: "0–49%")
                colorKeyItem(color: barColor(forUsed: 50), label: "50–79%")
                colorKeyItem(color: barColor(forUsed: 80), label: "80–100%")
            }
        }
    }

    private func colorKeyItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 12, height: 8)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.primary.opacity(0.85))
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch store.freshness() {
        case .live(let age):
            Label("Live — updated \(formatAge(age))", systemImage: "circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
                .labelStyle(DotLabelStyle())
        case .stale(let age):
            Label("Claude Code idle/closed — \(formatAge(age))", systemImage: "circle")
                .foregroundStyle(.primary.opacity(0.65))
                .font(.caption)
                .labelStyle(DotLabelStyle())
        case .missing:
            Label("Waiting for first reading", systemImage: "circle")
                .foregroundStyle(.primary.opacity(0.65))
                .font(.caption)
                .labelStyle(DotLabelStyle())
        }
    }
}

private struct MetricRow: View {
    let title: String
    let value: String
    let percent: Double?
    var expectedPercent: Double? = nil
    var tag: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.75))
                Spacer()
                if let tag {
                    Text(tag)
                        .font(.caption2)
                        .foregroundStyle(.primary.opacity(0.55))
                }
            }
            HStack(alignment: .center, spacing: 8) {
                Text(value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(percent.map(barColor(forUsed:)) ?? .primary)
                if let percent {
                    TrackedBar(
                        actual: percent,
                        expected: expectedPercent,
                        color: barColor(forUsed: percent)
                    )
                }
            }
        }
    }
}

private struct DotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7))
            configuration.title
        }
    }
}
