import Foundation

/// Records one finalized usage window: the wall-clock span it covered and the
/// peak percentage of quota consumed during it.
struct LoggedWindow: Codable, Equatable {
    var start: Date
    var end: Date
    var percentUsed: Double
}

/// Tracks the in-progress window for one quota type until it definitively
/// closes, then commits a single finalized row. `resetsAt` uniquely identifies
/// a window, so a change in it (or the clock passing it) signals a rollover.
private struct WindowTracker: Codable {
    var currentResetsAt: Date?
    var peakUsed: Double = 0
    var finalized: Bool = false
}

/// Persisted state for the whole log: the finalized history plus the live
/// trackers, so the log survives app restarts and finalizes windows that closed
/// while the app was quit.
private struct LogState: Codable {
    var fiveHourHistory: [LoggedWindow] = []
    var weeklyHistory: [LoggedWindow] = []
    var fiveHourTracker = WindowTracker()
    var weeklyTracker = WindowTracker()
}

/// Maintains the usage history and regenerates the .xlsx log.
///
/// Event-driven: it samples the live windows on every tick but only writes a
/// finalized row when a window closes. Because `% used` cannot rise without
/// Claude Code activity, the last value seen before close is the correct final
/// value even if the reading is stale.
@MainActor
final class UsageLog {
    static let fiveHourWindow: TimeInterval = 5 * 3600
    static let weeklyWindow: TimeInterval = 7 * 24 * 3600

    /// Project folder — the user asked for the log to live alongside the source.
    private static let projectDir = URL(fileURLWithPath:
        "/Users/bruceschechter/dev/projects/0082-claude usage quota, menu bar widget [c013]")
    static let xlsxURL = projectDir.appendingPathComponent("claude-usage-log.xlsx")
    private static let jsonURL = projectDir.appendingPathComponent("claude-usage-log.json")

    private var state = LogState()

    init() {
        loadState()
    }

    /// Feed the latest reading. Call on every tick; cheap when nothing changes.
    func ingest(snapshot: UsageSnapshot?, now: Date) {
        // Mutate a local copy: `state` is a class-owned property, so the
        // compiler can't prove two `inout` slices of it are distinct (a runtime
        // exclusivity trap). On a local `var` it can, so this is conflict-free.
        var s = state
        var changed = false
        if let five = snapshot?.fiveHour {
            changed = update(&s.fiveHourTracker, history: &s.fiveHourHistory,
                             window: five, duration: Self.fiveHourWindow) || changed
        }
        // Close on time even with no fresh reading (Claude Code idle at rollover).
        changed = closeIfElapsed(&s.fiveHourTracker, history: &s.fiveHourHistory,
                                 duration: Self.fiveHourWindow, now: now) || changed

        if let week = snapshot?.sevenDay {
            changed = update(&s.weeklyTracker, history: &s.weeklyHistory,
                             window: week, duration: Self.weeklyWindow) || changed
        }
        changed = closeIfElapsed(&s.weeklyTracker, history: &s.weeklyHistory,
                                 duration: Self.weeklyWindow, now: now) || changed

        state = s
        if changed { persist() }
    }

    // MARK: - Tracking
    //
    // `tracker` and `history` are passed as two distinct `inout` parameters
    // (each a separate stored property of `state`). Reaching into `state`
    // through a key path while one of its properties was already borrowed
    // `inout` tripped Swift's exclusivity check, so we thread both explicitly.

    /// Apply a fresh reading to a tracker. Returns true if state changed.
    private func update(_ tracker: inout WindowTracker, history: inout [LoggedWindow],
                        window: WindowUsage, duration: TimeInterval) -> Bool {
        let used = window.usedPercentage ?? 0

        guard let current = tracker.currentResetsAt else {
            tracker = WindowTracker(currentResetsAt: window.resetsAt, peakUsed: used, finalized: false)
            return true
        }

        if window.resetsAt == current {
            let newPeak = max(tracker.peakUsed, used)
            if newPeak != tracker.peakUsed {
                tracker.peakUsed = newPeak
                return true
            }
            return false
        }

        // A different reset instant means the previous window rolled over.
        if !tracker.finalized {
            finalize(tracker, into: &history, duration: duration)
        }
        tracker = WindowTracker(currentResetsAt: window.resetsAt, peakUsed: used, finalized: false)
        return true
    }

    /// Finalize a window whose reset instant has passed, even absent a reading.
    private func closeIfElapsed(_ tracker: inout WindowTracker, history: inout [LoggedWindow],
                                duration: TimeInterval, now: Date) -> Bool {
        guard let current = tracker.currentResetsAt,
              !tracker.finalized, now >= current else { return false }
        finalize(tracker, into: &history, duration: duration)
        tracker.finalized = true
        return true
    }

    private func finalize(_ tracker: WindowTracker, into history: inout [LoggedWindow],
                          duration: TimeInterval) {
        guard let end = tracker.currentResetsAt else { return }
        history.append(LoggedWindow(start: end.addingTimeInterval(-duration),
                                    end: end,
                                    percentUsed: tracker.peakUsed))
    }

    // MARK: - Persistence & output

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.jsonURL),
              let decoded = try? JSONDecoder().decode(LogState.self, from: data) else { return }
        state = decoded
    }

    /// Save the JSON source of truth and regenerate the derived .xlsx.
    private func persist() {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: Self.jsonURL, options: .atomic)
        }
        writeXLSX()
    }

    private func writeXLSX() {
        let sheets = [
            XLSXWriter.Sheet(name: "5-Hour Windows", rows: rows(for: state.fiveHourHistory)),
            XLSXWriter.Sheet(name: "Weekly Windows", rows: rows(for: state.weeklyHistory)),
        ]
        try? XLSXWriter.write(sheets: sheets, to: Self.xlsxURL)
    }

    private func rows(for history: [LoggedWindow]) -> [[XLSXWriter.Cell]] {
        var rows: [[XLSXWriter.Cell]] = [[.text("Start"), .text("End"), .text("% Used")]]
        for w in history {
            rows.append([
                .text(Self.stamp.string(from: w.start)),
                .text(Self.stamp.string(from: w.end)),
                .number((w.percentUsed * 10).rounded() / 10),
            ])
        }
        return rows
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}
