import SwiftUI
import AppKit
import Combine

@main
struct ClaudeUsageBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No real window scene — the app lives entirely in the menu bar. The
        // status item is created by AppDelegate. Settings is an inert placeholder
        // so SwiftUI has a Scene to satisfy the App protocol.
        Settings { EmptyView() }
    }
}

/// Creates the menu bar status item with AppKit (reliable, unlike MenuBarExtra in
/// a SwiftPM executable) and shows the SwiftUI panel in a popover on click.
///
/// The status item is a live hourglass: the sand level reflects how much of the
/// 5-hour window remains, and the color (green→amber→red) reflects the scarcer of
/// the two quotas, so it warns when either limit runs low.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = UsageStore()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()

    /// Full length of the rolling 5-hour window, used to pick the hourglass fill.
    private static let fiveHourWindow: TimeInterval = 5 * 3600

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.action = #selector(togglePopover)
            button.target = self
        }

        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = NSHostingController(rootView: ContentView(store: store))

        // Redraw the icon every tick so it stays live with the panel closed.
        store.$now
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &cancellables)
        updateIcon()
    }

    // MARK: - Live icon

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let snap = store.snapshot
        let now = store.now
        let five = snap?.fiveHour

        let usedPct = five?.usedPercentage ?? 0
        var elapsedPct: Double? = nil
        if UserDefaults.standard.bool(forKey: "showElapsedInBar"),
           let five, !five.hasResetSince(now: now) {
            let elapsedFraction = (Self.fiveHourWindow - five.timeRemaining(now: now)) / Self.fiveHourWindow
            elapsedPct = max(0, min(100, elapsedFraction * 100))
        }

        let mode = UserDefaults.standard.string(forKey: "menuBarDisplayMode") ?? "bars"
        if mode == "text" {
            let pctText = Int(usedPct.rounded())
            let text: String
            if let elapsedPct {
                text = "\(pctText)%/\(Int(elapsedPct.rounded()))%"
            } else {
                text = "\(pctText)%"
            }
            // The button's `title` (plain or attributed) measures out to the
            // right width but never draws — the item reserves its slot in the
            // menu bar and shows nothing. Images do draw, so the text goes
            // through the same path the bars use, as a template image that
            // macOS tints for the current menu bar appearance.
            button.image = Self.textIcon(text)
            button.title = ""
            button.imagePosition = .imageOnly
        } else {
            button.image = Self.barsIcon(usedPct: usedPct, elapsedPct: elapsedPct, usedColor: Self.barColor(usedPct: usedPct))
            button.title = ""
            button.imagePosition = .imageOnly
        }
    }

    /// Renders the percentage readout as a template image. Monospaced digits keep
    /// the item's width steady as the numbers tick.
    private static func textIcon(_ text: String) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black,
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let size = NSSize(width: ceil(textSize.width), height: 16)

        let image = NSImage(size: size, flipped: false) { rect in
            let y = (rect.height - textSize.height) / 2
            (text as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func barColor(usedPct: Double) -> NSColor {
        switch usedPct {
        case ..<50: return .systemGreen
        case 50..<80: return .systemOrange
        default: return .systemRed
        }
    }

    // The real Claude sunburst mark, kept for a possible future variant that
    // draws it behind/over the bars. Currently unused — the icon is bars only.
    // To bring it back: add `claude-logo.png` to Sources/ClaudeUsageBar (and
    // un-ignore it in .gitignore), restore `resources: [.copy("claude-logo.png")]`
    // on the target in Package.swift, then uncomment the block below.
    // private static let claudeLogo: NSImage? = {
    //     guard let url = Bundle.module.url(forResource: "claude-logo", withExtension: "png") else { return nil }
    //     return NSImage(contentsOf: url)
    // }()

    /// Draws one or two solid usage bars. Each bar always renders at full width
    /// as a faint track, with a solid overlay spanning only the current
    /// percentage — so the bar's total length never changes, only how much of it
    /// reads as "filled". Bar 1 is the 5-hour window's tokens-used %, always
    /// shown. Bar 2 (when present) is the % of the 5-hour window's time elapsed.
    private static func barsIcon(usedPct: Double, elapsedPct: Double?, usedColor: NSColor) -> NSImage {
        // `baseSize` sets the icon height and the bar-width basis; the bars
        // extend 2.5x wider than that. (It also defined the old logo's square.)
        let baseSize: CGFloat = 20
        let barWidth = baseSize * 2.5
        let width = barWidth
        let height = baseSize
        let barHeight: CGFloat = elapsedPct == nil ? 9.5 : 6.5
        let barGap: CGFloat = 2
        // How opaque the (currently disabled) foreground logo would be.
        // let logoAlpha: CGFloat = 0.55

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            // Dark grey outline so the bars stay legible against light,
            // coloured, or translucent menu bar backgrounds.
            let borderWidth: CGFloat = 1
            let inset = borderWidth / 2

            func drawBar(fractionPct: Double, y: CGFloat, color: NSColor) {
                // Inset by half the stroke width so the outline sits inside the
                // bar's footprint rather than being clipped at the icon edge.
                let barRect = NSRect(x: 0, y: y, width: barWidth, height: barHeight).insetBy(dx: inset, dy: inset)
                let radius = barRect.height / 2
                let track = NSBezierPath(roundedRect: barRect, xRadius: radius, yRadius: radius)
                NSColor.white.withAlphaComponent(0.45).setFill()
                track.fill()

                let fillWidth = barRect.width * CGFloat(max(0, min(1, fractionPct / 100)))
                if fillWidth > 0.5 {
                    let fillRect = NSRect(x: barRect.minX, y: barRect.minY, width: fillWidth, height: barRect.height)
                    let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
                    color.setFill()
                    fill.fill()
                }

                NSColor.darkGray.setStroke()
                track.lineWidth = borderWidth
                track.stroke()
            }

            if let elapsedPct {
                let totalBarsHeight = barHeight * 2 + barGap
                let bottomY = (rect.height - totalBarsHeight) / 2
                drawBar(fractionPct: elapsedPct, y: bottomY, color: .white)
                drawBar(fractionPct: usedPct, y: bottomY + barHeight + barGap, color: usedColor)
            } else {
                drawBar(fractionPct: usedPct, y: (rect.height - barHeight) / 2, color: usedColor)
            }

            // Logo overlay disabled — retained for reference in case it returns:
            // if let logo = claudeLogo {
            //     let logoRect = NSRect(x: (rect.width - baseSize) / 2, y: (rect.height - baseSize) / 2,
            //                            width: baseSize, height: baseSize)
            //     logo.draw(in: logoRect, from: .zero, operation: .sourceOver, fraction: logoAlpha)
            // }
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - Popover

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
