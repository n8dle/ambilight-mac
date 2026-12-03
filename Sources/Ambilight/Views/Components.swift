import AppKit
import SwiftUI

extension Color {
    init(rgb: RGB) {
        self.init(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

extension RGB {
    /// sRGB components of a SwiftUI colour.
    init?(_ color: Color) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
    }
}

/// 0…100 slider drawn over a gradient track (same look as the SoundSticks app).
/// Reports every change while dragging.
struct GradientSlider<Track: ShapeStyle>: View {
    let value: Double
    let track: Track
    var enabled = true
    let onChange: (Double) -> Void

    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            // Knob matches the system slider at regular size on macOS 26: a 20×16 pt capsule.
            let knob: CGFloat = 20
            let shown = dragValue ?? value
            let x = (width - knob) * shown / 100
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                    .frame(height: 6)  // same track height as the system slider
                    .overlay(Capsule().strokeBorder(.black.opacity(0.12)))
                Capsule()
                    .fill(.white)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                    .frame(width: knob, height: 16)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let v = min(100, max(0, (g.location.x - knob / 2) / (width - knob) * 100))
                        dragValue = v
                        onChange(v)
                    }
                    .onEnded { _ in
                        dragValue = nil
                    }
            )
        }
        .frame(height: 17)  // same height as the system slider, so rows line up with it
        .opacity(enabled ? 1 : 0.4)
        .allowsHitTesting(enabled)
    }
}

/// A setting's value at the right of its row. Click it to type or paste a new value; Return or
/// clicking elsewhere applies it, Esc cancels. Input `commit` rejects is dropped with a beep.
struct EditableValue: View {
    let text: String
    let commit: (String) -> Bool

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                TextField("", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 76)
                    .focused($focused)
                    .onSubmit { finish(apply: true) }
                    .onExitCommand { finish(apply: false) }
                    .onChange(of: focused) { _, now in if !now { finish(apply: true) } }
                    .onAppear { focused = true }
            } else {
                Text(text)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        draft = text
                        editing = true
                    }
                    .help("Click to type a value")
            }
        }
        .font(.subheadline.monospaced())  // fixed width: the value does not shift as it changes
        .frame(height: 18)
    }

    private func finish(apply: Bool) {
        guard editing else { return }
        editing = false
        if apply, draft != text, !commit(draft) { NSSound.beep() }
    }
}

/// System NSSegmentedControl with segments filling the full width.
struct SegmentedControl: NSViewRepresentable {
    let labels: [String]
    let selected: Int
    let onSelect: (Int) -> Void

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: labels, trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.segmentDistribution = .fillEqually
        control.selectedSegmentBezelColor = .secondaryLabelColor  // match the panel tint instead of the accent colour
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.onSelect = onSelect
        if control.selectedSegment != selected { control.selectedSegment = selected }
        control.isEnabled = context.environment.isEnabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    final class Coordinator: NSObject {
        var onSelect: (Int) -> Void
        init(onSelect: @escaping (Int) -> Void) { self.onSelect = onSelect }
        @objc func changed(_ control: NSSegmentedControl) { onSelect(control.selectedSegment) }
    }
}

/// Label and controls centred vertically. The default form row aligns them by text baseline,
/// which leaves extra space under rows that hold bordered buttons.
struct CenteredRowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center) {
            configuration.label
            Spacer()
            configuration.content
        }
    }
}

extension LabeledContentStyle where Self == CenteredRowLabeledContentStyle {
    static var centeredRow: CenteredRowLabeledContentStyle { .init() }
}

extension View {
    /// Same height for every settings row (that of a row holding a regular button), for an even rhythm.
    func settingsRow() -> some View { frame(minHeight: 24) }
}

extension AdalightDevice.Status {
    var text: String {
        switch self {
        case .closed: "Off"
        case .connecting: "Connecting…"
        case .connected: "Connected"
        case .busy: "Port in use"
        case .notFound: "Not found"
        case .failed: "Error"
        }
    }

    var color: Color {
        switch self {
        case .connected: .green
        case .connecting: .orange
        case .closed: .gray
        case .busy, .notFound, .failed: .red
        }
    }

    var detail: String? {
        switch self {
        case .busy(let path): "\(path) is open in another app (Prismatik?). Quit it to take over."
        case .notFound: "No LED controller found. Check the USB cable or pick the port in Settings."
        case .failed(let message): message
        default: nil
        }
    }
}
