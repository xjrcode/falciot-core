import AppKit
import SwiftUI

/// The card a date shows when the pointer rests on it (`DateHint`): how long ago or in how long, the moment in UTC,
/// in the Mac's time zone and as a timestamp, each on a line that is copied with a click. It is a small panel of its
/// own, not a tooltip, so the pointer can go into it; it leaves when the pointer leaves both the date and the card,
/// and on a scroll, a key or a click elsewhere.
@MainActor
public final class DateHintPanel {
    /// Each app owns its translations and relative-time policy.
    public struct Labels {
        let relative, seconds, milliseconds, noZone, copy: String
        let locale: Locale

        public init(relative: String, seconds: String, milliseconds: String, noZone: String,
                    copy: String, locale: Locale = .current) {
            self.relative = relative
            self.seconds = seconds
            self.milliseconds = milliseconds
            self.noZone = noZone
            self.copy = copy
            self.locale = locale
        }
    }

    private let labels: @MainActor (DateHint.Moment) -> Labels

    public init(labels: @escaping @MainActor (DateHint.Moment) -> Labels) {
        self.labels = labels
    }

    private var panel: NSPanel?
    private var host: FirstMouseHost?
    private var inside: InsideTracker?
    private weak var owner: AnyObject?
    private var showWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var monitor: Any?

    private var visible: Bool { panel?.isVisible == true }

    /// The pointer is on a date: `rect` is the date's place on screen (the card goes under it).
    public func enter(_ who: AnyObject, _ moment: DateHint.Moment, at rect: NSRect) {
        hideWork?.cancel()
        if visible, owner === who { return }
        owner = who
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.show(moment, rect) }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (visible ? 0.12 : 0.5), execute: work)
    }

    /// The pointer left the date: the card stays a moment, for the pointer to reach it.
    public func leave(_ who: AnyObject) {
        guard owner === who else { return }
        showWork?.cancel()
        scheduleHide()
    }

    fileprivate func pointerInside(_ on: Bool) {
        if on { hideWork?.cancel() } else { scheduleHide() }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    public func hide() {
        showWork?.cancel()
        hideWork?.cancel()
        panel?.orderOut(nil)
        owner = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Development aid (a picture scene): the card at once under `rect`, near its left edge, as a child of `window`
    /// so that a capture of the window has it, and shown also when the app is not the active one.
    public func showForPicture(_ moment: DateHint.Moment, at rect: NSRect, in window: NSWindow) {
        show(moment, rect, at: NSPoint(x: rect.minX + 40, y: rect.midY))
        if let panel {
            window.addChildWindow(panel, ordered: .above)
            print("screenshot: date card at \(panel.frame), visible \(panel.isVisible), window \(window.frame)")
        }
    }

    /// `at`: where the pointer is taken to be (nil: where it is).
    private func show(_ moment: DateHint.Moment, _ rect: NSRect, at point: NSPoint? = nil) {
        // The card comes a moment after the pointer reached the date: if by then the pointer has left it (an exit
        // that never came, a view moved under it), the card would sit away from any date.
        if point == nil, !rect.insetBy(dx: -3, dy: -3).contains(NSEvent.mouseLocation) { return }
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .popUpMenu
            p.isReleasedWhenClosed = false
            panel = p
            return p
        }()
        p.hidesOnDeactivate = point == nil
        let text = labels(moment)
        let card = DateHintCard(moment: moment, labels: text).environment(\.locale, text.locale)
        let h = FirstMouseHost(rootView: AnyView(card))
        host = h
        p.contentView = h
        let tracker = InsideTracker()
        tracker.controller = self
        h.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                         owner: tracker, userInfo: nil))
        inside = tracker
        let size = h.fittingSize
        let mouse = point ?? NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var x = mouse.x - 28, y = rect.minY - size.height + 2
        if y < screen.minY { y = rect.maxY - 2 }   // no room under the date: over it
        x = max(screen.minX + 4, min(x, screen.maxX - size.width - 4))
        p.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        p.orderFront(nil)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] e in
                if let self, e.window !== self.panel { self.hide() }
                return e
            }
        }
    }

    /// The card answers the first click: its panel is never the key window.
    private final class FirstMouseHost: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    @MainActor
    private final class InsideTracker: NSObject {
        weak var controller: DateHintPanel?
        @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { controller?.pointerInside(true) }
        @objc(mouseExited:) func mouseExited(with event: NSEvent) { controller?.pointerInside(false) }
    }
}

private struct DateHintCard: View {
    let moment: DateHint.Moment
    let labels: DateHintPanel.Labels
    @State private var copied: String?

    var body: some View {
        let l = DateHint.lines(moment.ms)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                // A plain clock: the moment can be ahead as well as behind.
                Image(systemName: "clock").foregroundStyle(.secondary).frame(width: 18)
                Text(verbatim: labels.relative).font(.system(size: 12.5, weight: .semibold))
            }
            .padding(.horizontal, 8).padding(.top, 3).padding(.bottom, 5)
            Divider().padding(.horizontal, 6).padding(.bottom, 3)
            line("globe", "UTC", l.utc)
            line("location.fill", l.zone, l.local)
            line("timer", labels.seconds, l.seconds)
            line("timer", labels.milliseconds, l.milliseconds)
            if !moment.zoned {
                Text(verbatim: labels.noZone)
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.top, 4)
            }
        }
        .padding(8)
        .fixedSize()
        .glassEffect(.regular, in: .rect(cornerRadius: 13))
        .padding(1)
    }

    private func line(_ symbol: String, _ label: String, _ value: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
            copied = label
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copied == label { copied = nil } }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18)
                Text(verbatim: label).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 18)
                Text(verbatim: value).font(.system(size: 12, design: .monospaced))
                Image(systemName: copied == label ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(copied == label ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    .frame(width: 14)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(labels.copy)
    }
}
