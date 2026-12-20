import SwiftUI
import AppKit

/// Equal widths until the labels need scrolling. The add button never scrolls away; with no `add` there is none (a
/// workspace with nothing to add from the strip).
public struct WorkspaceTabs<Item, ID: Hashable, Content: View>: View {
    private let items: [Item]
    private let id: KeyPath<Item, ID>
    private var ids: [ID] { items.map { $0[keyPath: id] } }
    private let selection: ID?
    private let addLabel: String
    private let add: (() -> Void)?
    private let content: (Item) -> Content
    @State private var position = ScrollPosition(edge: .leading)
    @State private var metrics = Metrics()

    // Wheel events use these values without invalidating the strip on every frame.
    private final class Metrics {
        var offset: CGFloat = 0
        var limit: CGFloat = 0
    }

    public init(_ items: [Item], id: KeyPath<Item, ID>, selection: ID?, addLabel: String, add: (() -> Void)?,
                @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.id = id
        self.selection = selection
        self.addLabel = addLabel
        self.add = add
        self.content = content
    }

    public var body: some View {
        HStack(spacing: 5) {
            if items.isEmpty {
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(items, id: id) { item in
                                content(item).id(item[keyPath: id])
                            }
                        }
                    }
                    .scrollPosition($position)
                    .onScrollGeometryChange(for: [CGFloat].self) { g in
                        [g.contentOffset.x + g.contentInsets.leading, max(0, g.contentSize.width - g.containerSize.width)]
                    } action: { _, v in
                        metrics.offset = v[0]
                        metrics.limit = v[1]
                    }
                    .background {
                        VerticalWheelCatcher { delta in
                            position.scrollTo(x: min(max(0, metrics.offset - delta), metrics.limit))
                        }
                    }
                    .onChange(of: selection, initial: true) { _, selected in
                        if let selected { proxy.scrollTo(selected) }
                    }
                    .onChange(of: ids) { _, _ in
                        if let selection { proxy.scrollTo(selection) }
                    }
                }
                .frame(height: 27)
                .padding(2)
                .background(.primary.opacity(0.10), in: Capsule())
                .clipShape(Capsule())
                .environment(\.workspaceTabCount, items.count)
            }
            if let add { Button(action: add) {
                Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                    .frame(width: 31, height: 31)
                    .background(.primary.opacity(0.035), in: Circle())
                    .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.75))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: addLabel))
            .help(addLabel) }
        }
        .padding(.horizontal, 9)
        .frame(height: 42)
    }
}

private extension EnvironmentValues {
    @Entry var workspaceTabCount: Int = 1
}

/// Symmetric padding keeps the title centered when the close button appears. `leading`: what the app shows before
/// the title (a request's method, a table's icon), centred with it.
public struct WorkspaceTabLabel<Leading: View>: View {
    @Environment(\.workspaceTabCount) private var count
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    private let title: String
    private let detail: String?
    private let active: Bool
    private let preview: Bool
    private let modified: Bool
    private let closeLabel: String
    private let close: () -> Void
    private let leading: Leading

    /// `detail`: a second, quieter text after the title (where the tab comes from, such as its collection), shown
    /// only when the tab has room for it and the whole title.
    public init(_ title: String, detail: String? = nil, active: Bool, preview: Bool = false, modified: Bool = false,
                closeLabel: String, close: @escaping () -> Void, @ViewBuilder leading: () -> Leading) {
        self.leading = leading()
        self.title = title
        self.detail = detail.flatMap { $0.isEmpty ? nil : $0 }
        self.active = active
        self.preview = preview
        self.modified = modified
        self.closeLabel = closeLabel
        self.close = close
    }

    private var titleText: some View {
        Text(verbatim: title)
            .font(.callout).italic(preview).lineLimit(1)
            .foregroundStyle(active ? .primary : .secondary)
    }

    public var body: some View {
        // The detail only when it fits whole beside the whole title; else the title alone, cut short in the middle.
        // The leading view is never squeezed.
        ViewThatFits(in: .horizontal) {
            if let detail {
                HStack(spacing: 5) {
                    leading.fixedSize()
                    titleText
                    Text(verbatim: detail).font(.callout).lineLimit(1).foregroundStyle(.tertiary)
                }
                .fixedSize()
            }
            HStack(spacing: 5) {
                leading.fixedSize()
                titleText.truncationMode(.middle)
            }
        }
            .padding(.horizontal, 25)
            .containerRelativeFrame(.horizontal) { width, _ in max(124, width / CGFloat(max(1, count))) }
            .frame(height: 27)
            .background(active ? Color.white.opacity(scheme == .dark ? 0.19 : 0.96)
                        : Color.primary.opacity(hovering ? 0.055 : 0), in: Capsule())
            .overlay(alignment: .trailing) {
                if modified { Circle().fill(.orange).frame(width: 7, height: 7).padding(.trailing, 10) }
            }
            .overlay(alignment: .leading) {
                if hovering {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                            .frame(width: 22, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.leading, 3)
                    .accessibilityLabel(Text(verbatim: closeLabel))
                }
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .help(detail.map { title + " · " + $0 } ?? title)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: Text(verbatim: closeLabel), close)
    }
}

extension WorkspaceTabLabel where Leading == EmptyView {
    public init(_ title: String, detail: String? = nil, active: Bool, preview: Bool = false, modified: Bool = false,
                closeLabel: String, close: @escaping () -> Void) {
        self.init(title, detail: detail, active: active, preview: preview, modified: modified, closeLabel: closeLabel,
                  close: close) { EmptyView() }
    }
}

/// Reports vertical wheel movement over the view it backs (points, positive = wheel up) and consumes it.
/// Horizontal movement (trackpad) is left to the scroll view. It only reads events; how the scroll view is
/// built underneath does not matter to it.
private struct VerticalWheelCatcher: NSViewRepresentable {
    let onWheel: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelView { let v = WheelView(); v.onWheel = onWheel; return v }
    func updateNSView(_ v: WheelView, context: Context) { v.onWheel = onWheel }

    final class WheelView: NSView {
        var onWheel: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                self?.handle(e) == true ? nil : e
            }
        }

        /// True when the event was used.
        private func handle(_ e: NSEvent) -> Bool {
            guard e.window === window, bounds.contains(convert(e.locationInWindow, from: nil)) else { return false }
            guard abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) else { return false }
            onWheel?(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 12)
            return true
        }
    }
}
