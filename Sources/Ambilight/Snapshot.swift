import AppKit
import SwiftUI

/// `Ambilight --snapshot <dir>`: renders the menu panel and settings tabs to PNGs (for the README
/// and for checking the layout) without touching the serial port, then quits.
@MainActor
enum Snapshot {
    static var directory: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1])
    }

    static func run(to dir: URL, app: AppController) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        app.engine.previewEnabled = true
        Task { @MainActor in
            for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                NSApp.appearance = NSAppearance(named: appearance)
                let suffix = appearance == .darkAqua ? "dark" : "light"
                for mode in LightMode.allCases {
                    app.prefs.mode = mode
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    let panel = MainPanel()
                        .environment(app.engine).environment(app.prefs).environment(app.automation)
                        .background(Color(nsColor: .windowBackgroundColor))
                    render(panel, to: dir.appendingPathComponent("panel-\(mode.rawValue)-\(suffix).png"))
                }
            }
            // Pulse style with its own colour, and the custom spectrum palette in settings.
            let (style, palette) = (app.prefs.musicStyle, app.prefs.musicPalette)
            NSApp.appearance = NSAppearance(named: .darkAqua)
            app.prefs.mode = .music
            app.prefs.musicStyle = .pulse
            app.prefs.musicPalette = .custom
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            render(MainPanel()
                .environment(app.engine).environment(app.prefs).environment(app.automation)
                .background(Color(nsColor: .windowBackgroundColor)),
                to: dir.appendingPathComponent("panel-music-pulse-dark.png"))
            render(LightsSettings()
                .environment(app.engine).environment(app.prefs).environment(app.automation)
                .frame(width: 480, height: 1500)
                .background(Color(nsColor: .windowBackgroundColor)),
                to: dir.appendingPathComponent("settings-lights-full.png"))
            app.prefs.musicStyle = style
            app.prefs.musicPalette = palette
            app.prefs.mode = .color
            if let preset = app.prefs.scenes.first(where: { !$0.isScheduled }) {
                NSApp.appearance = NSAppearance(named: .darkAqua)
                app.engine.select(scene: preset)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let panel = MainPanel()
                    .environment(app.engine).environment(app.prefs).environment(app.automation)
                    .background(Color(nsColor: .windowBackgroundColor))
                render(panel, to: dir.appendingPathComponent("panel-preset-dark.png"))
            }
            let tabs: [(String, AnyView)] = [("lights", AnyView(LightsSettings())), ("device", AnyView(DeviceSettings())),
                                             ("schedule", AnyView(ScheduleSettings())), ("general", AnyView(GeneralSettings()))]
            for (name, view) in tabs {
                let v = view.environment(app.engine).environment(app.prefs).environment(app.automation)
                    .frame(width: 480, height: 620)
                    .background(Color(nsColor: .windowBackgroundColor))
                try? await Task.sleep(nanoseconds: 300_000_000)
                render(v, to: dir.appendingPathComponent("settings-\(name).png"))
            }
            NSApp.terminate(nil)
        }
    }

    private static func render<V: View>(_ view: V, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.frame.size = hosting.fittingSize
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSApp.appearance
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Log.info("Snapshot: \(url.lastPathComponent)")
    }
}
