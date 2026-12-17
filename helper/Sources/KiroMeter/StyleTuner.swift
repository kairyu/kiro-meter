import AppKit
import SwiftUI
import KiroMeterCore

/// Temporary window for finding the overlay style by hand. Every change applies live to the
/// overlay, which stays visible while the window is open, and is saved immediately.
struct StyleTunerView: View {
    @Bindable var style = Style.shared
    let kiroTheme = KiroTheme.shared
    let preview: PreviewState
    /// Plain @State needs the SwiftUIMacros plugin, which the Command Line Tools lack.
    let copyState = CopyState()
    private var copied: Bool { copyState.copied }
    private typealias D = Style.Defaults

    var body: some View {
        Form {
            Section {
                Toggle("Overlay", isOn: Binding(get: { preview.on }, set: { preview.on = $0 }))
                    .toggleStyle(.switch)
                    .help("Turn the overlay off to compare with the plain Kiro window (⌘O)")
                Picker("Kiro theme", selection: themeBinding) {
                    Text("Light").tag(KiroTheme.light)
                    Text("Dark").tag(KiroTheme.dark)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Kiro")
            } footer: {
                Text(kiroTheme.error ?? "Switches workbench.colorTheme for every Kiro window.")
                    .font(.caption)
                    .foregroundStyle(kiroTheme.error == nil ? .secondary : Color.red)
            }
            Section("Backdrop (the Kiro window behind)") {
                number("Blur radius", $style.blurRadius, D.blurRadius, 0...30, step: 0.5, unit: "pt")
                number("Dim (black)", $style.dimAlpha, D.dimAlpha, 0...0.8, step: 0.01)
                number("Wash (white)", $style.washAlpha, D.washAlpha, 0...0.8, step: 0.01)
                row(style.hideMaterialTint == D.hideMaterialTint, reset: { style.hideMaterialTint = D.hideMaterialTint }) {
                    Toggle("Hide macOS material tint", isOn: $style.hideMaterialTint)
                }
                number("Window corner radius", $style.windowCornerRadius, D.windowCornerRadius, 0...30, step: 0.5, unit: "pt")
            }
            Section("Tile") {
                row(style.tileGlass == D.tileGlass, reset: { style.tileGlass = D.tileGlass }) {
                    Picker("Glass", selection: $style.tileGlass) {
                        ForEach(Style.TileGlass.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                row(style.appearance == D.appearance, reset: { style.appearance = D.appearance }) {
                    Picker("Appearance", selection: $style.appearance) {
                        ForEach(Style.Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                number("White fill", $style.tileWhite, D.tileWhite, 0...1, step: 0.01)
                number("Black fill", $style.tileBlack, D.tileBlack, 0...1, step: 0.01)
                number("Corner radius", $style.tileRadius, D.tileRadius, 8...60, step: 1, unit: "pt")
            }
            Section("Tile edge") {
                number("Rim strength", $style.rimStrength, D.rimStrength, 0...1.5, step: 0.05)
                number("Rim width", $style.rimWidth, D.rimWidth, 0...4, step: 0.1, unit: "pt")
                number("Inner glow", $style.rimGlow, D.rimGlow, 0...1, step: 0.01)
                number("Shadow", $style.shadowOpacity, D.shadowOpacity, 0...0.8, step: 0.01)
                number("Shadow radius", $style.shadowRadius, D.shadowRadius, 0...40, step: 1, unit: "pt")
            }
            Section("Status") {
                row(style.statusLook == D.statusLook, reset: { style.statusLook = D.statusLook }) {
                    Picker("Look", selection: $style.statusLook) {
                        ForEach(Style.StatusLook.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                number("White fill", $style.statusWhite, D.statusWhite, 0...1, step: 0.01)
                    .disabled(style.statusLook == .solid)
                row(style.statusOverride == nil, reset: { style.statusOverride = nil }) {
                    Picker("Show status", selection: $style.statusOverride) {
                        Text("real").tag(KiroMeterStatus?.none)
                        Divider()
                        ForEach(KiroMeterStatus.allCases, id: \.self) { Text($0.label).tag(KiroMeterStatus?.some($0)) }
                    }
                    .help("Testing only: show this status on every window and on the menu-bar status indicator. Not saved.")
                }
            }
            Section {
                HStack {
                    Button("Reset to Defaults") { style.reset() }
                    Spacer()
                    Button(copied ? "Copied" : "Copy Settings") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(style.summary, forType: .string)
                        copyState.copied = true
                        let state = copyState
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            MainActor.assumeIsolated { state.copied = false }
                        }
                    }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    // Hidden button so ⌘O flips the overlay switch from anywhere in the window.
                    Button("") { preview.on.toggle() }
                        .keyboardShortcut("o", modifiers: .command)
                        .frame(width: 0, height: 0)
                        .opacity(0)
                }
            } footer: {
                Text("Values are saved as you go. Paste the copied settings into the chat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { kiroTheme.reload() }
    }

    private var themeBinding: Binding<String> {
        Binding(get: { kiroTheme.current ?? "" }, set: { kiroTheme.set($0) })
    }

    /// Slider, a number field with up/down arrows for exact values, and a reset button.
    private func number(
        _ title: String, _ value: Binding<Double>, _ fallback: Double, _ range: ClosedRange<Double>,
        step: Double, unit: String = ""
    ) -> some View {
        // Typed values are clamped to the slider range, and rounded to 3 places to avoid noise.
        let clamped = Binding<Double>(
            get: { value.wrappedValue },
            set: { value.wrappedValue = (min(max($0, range.lowerBound), range.upperBound) * 1000).rounded() / 1000 })
        return row(abs(value.wrappedValue - fallback) < 0.0005, reset: { value.wrappedValue = fallback }) {
            LabeledContent {
                HStack(spacing: 6) {
                    Slider(value: clamped, in: range)
                    TextField("", value: clamped, format: .number.precision(.fractionLength(step < 0.1 ? 2 : 1)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 52)
                    Stepper("", value: clamped, in: range, step: step)
                        .labelsHidden()
                    Text(unit)
                        .foregroundStyle(.secondary)
                        .frame(width: 16, alignment: .leading)
                }
            } label: {
                Text(title)
            }
        }
    }

    /// A row with a small reset button at the end, dimmed while the value is the default.
    private func row(_ isDefault: Bool, reset: @escaping () -> Void, @ViewBuilder content: () -> some View)
        -> some View
    {
        HStack(spacing: 8) {
            content()
            Button(action: reset) {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .help("Reset to default")
            .disabled(isDefault)
            .opacity(isDefault ? 0.25 : 1)
        }
    }
}

/// The tuner's overlay on/off switch.
@MainActor
@Observable
final class PreviewState {
    var on = true { didSet { if on != oldValue { apply(on) } } }
    private let apply: (Bool) -> Void
    init(apply: @escaping (Bool) -> Void) { self.apply = apply }
}

@MainActor
@Observable
final class CopyState {
    var copied = false
}

/// Owns the tuner window and keeps the overlay on screen while it is open.
@MainActor
final class StyleTunerController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var preview: PreviewState?
    private let overlays: OverlayController

    init(overlays: OverlayController) {
        self.overlays = overlays
    }

    func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Kiro Meter Style Tuner"
            let overlays = overlays
            preview = PreviewState { overlays.setPreviewVisible($0) }
            w.contentViewController = NSHostingController(rootView: StyleTunerView(preview: preview!))
            // Above the overlays, which sit at normal level right on top of the Kiro windows.
            w.level = .floating
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        preview?.on = true
        overlays.show()
        overlays.pinned = true
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Style.shared.statusOverride = nil  // the test status never outlives the tuner
        overlays.pinned = false  // also hides the overlay
    }
}
