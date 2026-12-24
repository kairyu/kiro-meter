import AppKit
import SwiftUI
import KiroMeterCore

/// Minimized Kiro windows show up too: a row of small tiles near the bottom
/// of the screen, one per minimized window, with the same name, branch and status as the
/// overlays. Click a tile to bring that window back.
///
/// macOS 27's App Exposé no longer shows minimized windows (a regression many users
/// report), and minimized windows have no frame to draw an overlay on, so this is where
/// Kiro Meter shows them. Our own take: no window thumbnails, so no Screen Recording permission;
/// Kiro Meter's status instead. It stays visible above App Exposé (checked on macOS 27).
@MainActor
final class Shelf {
    struct Item: Equatable {
        var model: OverlayModel
        var window: MinimizedKiroWindow

        static func == (a: Item, b: Item) -> Bool { a.model == b.model && a.window.title == b.window.title }
    }

    /// One shelf per screen: each minimized window goes back on the screen it was
    /// minimized from (its frame is still reported), else the screen with the pointer.
    private var panels: [CGDirectDisplayID: ShelfPanel] = [:]
    private var itemsByScreen: [CGDirectDisplayID: [Item]] = [:]
    /// Called when a tile is clicked, before its window is restored, with that window, its
    /// project color and where it comes back (its frame before it was minimized).
    var onClick: ((CGWindowID?, Color, CGRect) -> Void)?
    /// Called after a tile was clicked and its window restored (asked to; it takes macOS a
    /// moment to bring it back on screen).
    var onRestore: ((CGWindowID?) -> Void)?

    var isShowing: Bool { !panels.isEmpty }

    func show(_ items: [Item]) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let pointer = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        var grouped: [CGDirectDisplayID: (NSScreen, [Item])] = [:]
        for item in items {
            let r = Geometry.cocoaRect(fromTopLeft: item.window.frame, primaryScreenHeight: primaryHeight)
            let home = NSScreen.screens.first { $0.frame.contains(NSPoint(x: r.midX, y: r.midY)) } ?? pointer
            guard let screen = home, let id = screen.displayID else { continue }
            grouped[id, default: (screen, [])].1.append(item)
        }
        for (id, panel) in panels where grouped[id] == nil {
            panel.orderOut(nil)
            panels[id] = nil
            itemsByScreen[id] = nil
        }
        for (id, (screen, group)) in grouped {
            let existing = panels[id]
            let p = existing ?? ShelfPanel { [weak self] i in self?.restore(i, on: id) }
            if existing == nil || itemsByScreen[id] != group { p.update(group.map(\.model)) }
            itemsByScreen[id] = group
            p.place(on: screen)
            if existing == nil {
                p.orderFrontRegardless()
                panels[id] = p
            }
        }
    }

    func hide() {
        for p in panels.values { p.orderOut(nil) }
        panels.removeAll()
        itemsByScreen.removeAll()
    }

    private func restore(_ index: Int, on id: CGDirectDisplayID) {
        DebugLog.write("shelf click: tile \(index) on display \(id), \(itemsByScreen[id]?.count ?? 0) tiles")
        guard var group = itemsByScreen[id], group.indices.contains(index) else { return }
        let restored = group[index].window.windowNumber
        onClick?(restored, group[index].model.color, group[index].window.frame)
        group[index].window.restore()
        group.remove(at: index)
        if group.isEmpty {
            panels[id]?.orderOut(nil)
            panels[id] = nil
            itemsByScreen[id] = nil
        } else {
            itemsByScreen[id] = group
            panels[id]?.update(group.map(\.model))
        }
        onRestore?(restored)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

/// Fixed tile size, so a click is mapped to its tile by position alone (see ShelfPanel).
enum ShelfLayout {
    static let tile = CGSize(width: 250, height: 118)
    static let spacing: CGFloat = 14
    static let padding: CGFloat = 16
    static let caption: CGFloat = 26
    static let bottomGap: CGFloat = 96  // above the Dock and App Exposé's own labels

    static func size(count: Int) -> CGSize {
        CGSize(
            width: padding * 2 + CGFloat(count) * tile.width + CGFloat(max(0, count - 1)) * spacing,
            height: padding * 2 + caption + tile.height)
    }

    /// The tile under a point in the panel's content (y up), if any.
    static func index(at p: CGPoint, count: Int) -> Int? {
        guard p.y >= padding, p.y <= padding + tile.height else { return nil }
        let x = p.x - padding
        guard x >= 0 else { return nil }
        let i = Int(x / (tile.width + spacing))
        let within = x - CGFloat(i) * (tile.width + spacing)
        return i < count && within <= tile.width ? i : nil
    }
}

/// Also used by the README demo (Demo.swift).
struct ShelfView: View {
    let models: [OverlayModel]
    private var style: Style { Style.shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "dock.arrow.down.rectangle")
                Text(models.count == 1 ? "Minimized" : "Minimized \u{00B7} \(models.count)")
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .frame(height: ShelfLayout.caption, alignment: .top)
            HStack(spacing: ShelfLayout.spacing) {
                ForEach(Array(models.enumerated()), id: \.offset) { _, m in
                    ShelfTile(model: m)
                }
            }
        }
        .padding(ShelfLayout.padding)
        .frame(width: ShelfLayout.size(count: models.count).width, height: ShelfLayout.size(count: models.count).height)
    }
}

/// A small roll-call tile: the same parts as the overlay, sized for a row.
struct ShelfTile: View {
    let model: OverlayModel
    private var style: Style { Style.shared }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GhostMark(color: model.color, height: 17)
                Text(model.name)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            if let branch = model.branch {
                Label(branch, systemImage: "arrow.triangle.branch")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            pill
        }
        .padding(.horizontal, 14)
        .frame(width: ShelfLayout.tile.width, height: ShelfLayout.tile.height)
        .background(Color.white.opacity(style.tileWhite), in: shape)
        .background(Color.black.opacity(style.tileBlack), in: shape)
        .background(.regularMaterial, in: shape)
        .overlay(GlassRim(shape: shape, strength: style.rimStrength, width: style.rimWidth, glow: style.rimGlow))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
    }

    @ViewBuilder private var pill: some View {
        let (symbol, text, color): (String?, String, Color) =
            model.needsAppUpdate ? ("arrow.down.circle.fill", "app update needed", .orange)
            : model.needsReload ? ("arrow.clockwise.circle.fill", "reload needed", .orange)
            : (nil, model.status.label, model.status.glyphColor)
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(color)
            } else {
                StatusGlyph(status: model.status).foregroundStyle(color)
            }
            Text(text).foregroundStyle(Color.primary)
        }
        .font(.system(size: 14, weight: .semibold, design: .rounded))
        .padding(.horizontal, 11)
        .padding(.vertical, 4)
        .background(Color.white.opacity(style.statusWhite), in: Capsule())
    }
}

/// Unlike the overlays this panel takes clicks. Clicks are read from the raw mouse events,
/// not SwiftUI buttons: the roll-call keys are still held, and a Control-click would
/// otherwise count as a right click.
private final class ShelfPanel: NSPanel {
    private let host = ShelfHostView(rootView: ShelfView(models: []))

    init(onClick: @escaping (Int) -> Void) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        // Above App Exposé's own layers, where it is shown (App Exposé Restore uses the
        // same level for its strip).
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        host.onClick = onClick
        contentView = host
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            DebugLog.write("shelf panel got \(event.type == .leftMouseDown ? "left" : "right") mouseDown")
        }
        super.sendEvent(event)
    }

    func update(_ models: [OverlayModel]) {
        host.rootView = ShelfView(models: models)
        host.count = models.count
        if let screen { place(on: screen) }
        let wanted = Style.shared.appearance.nsAppearance(kiroDark: models.first?.darkTheme ?? KiroTheme.shared.isDark)
        if appearance?.name != wanted?.name { appearance = wanted }
    }

    func place(on screen: NSScreen) {
        let size = ShelfLayout.size(count: host.count)
        let v = screen.visibleFrame
        let target = NSRect(x: v.midX - size.width / 2, y: v.minY + ShelfLayout.bottomGap, width: size.width, height: size.height)
        if frame != target { setFrame(target, display: true) }
    }
}

private final class ShelfHostView: NSHostingView<ShelfView> {
    var onClick: ((Int) -> Void)?
    var count = 0

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override func mouseDown(with event: NSEvent) { click(event) }
    override func rightMouseDown(with event: NSEvent) { click(event) }
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    private func click(_ event: NSEvent) {
        var p = convert(event.locationInWindow, from: nil)
        if isFlipped { p.y = bounds.height - p.y }  // ShelfLayout measures from the bottom
        let i = ShelfLayout.index(at: p, count: count)
        DebugLog.write("shelf mouseDown at \(Int(p.x)),\(Int(p.y)) flipped=\(isFlipped) -> tile \(i.map(String.init) ?? "none")")
        if let i { onClick?(i) }
    }
}
