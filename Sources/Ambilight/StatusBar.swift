import AppKit
import SwiftUI

/// Status-bar item whose menu hosts the SwiftUI control panel, so the panel gets the exact
/// system menu chrome (material, corner radius, border, shadow) — like the Sound and Wi-Fi menus.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let app: AppController
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let panelItem = NSMenuItem()
    private var isMenuOpen = false
    /// App that was frontmost before the menu activated us; focus goes back to it on close.
    private var previousApp: NSRunningApplication?
    private var openingSettings = false

    init(app: AppController) {
        self.app = app
    }

    private static func icon(on: Bool) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .medium, scale: .medium)
            .applying(.preferringMonochrome())
        let name = on ? "lightbulb.led.wide.fill" : "lightbulb.led.wide"
        let image = (NSImage(systemSymbolName: name, accessibilityDescription: "Ambilight")
            ?? NSImage(systemSymbolName: on ? "lightbulb.fill" : "lightbulb", accessibilityDescription: "Ambilight"))?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.icon(on: false)
        statusItem = item
        var lastIcon: Bool?
        app.engine.onPowerChange = { [weak self] on in
            guard on != lastIcon else { return }
            lastIcon = on
            self?.statusItem?.button?.image = Self.icon(on: on)
        }

        // The panel view is built when the menu opens and released when it closes,
        // so the SwiftUI view graph only occupies memory while it is visible.
        menu.addItem(panelItem)
        let settings = NSMenuItem(title: "Settings…", action: #selector(settingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Quit Ambilight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        menu.delegate = self
        // The menu is attached on click (see statusItemClicked) so the app can activate *before*
        // menu tracking starts — activation requested from inside menuWillOpen is ignored.
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    @objc private func statusItemClicked() {
        guard let item = statusItem else { return }
        // Activate while the menu is open so the panel's controls draw in their active (tinted) state.
        if !NSApp.isActive {
            previousApp = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
        }
        item.menu = menu
        item.button?.performClick(nil)  // blocks until the menu closes
        item.menu = nil
    }

    @objc private func settingsAction() { openSettings() }

    func openSettings() {
        openingSettings = true
        menu.cancelTracking()
        // Accessory (LSUIElement) app: activate first so the Settings window comes to the front.
        NSApp.activate()
        app.openSettingsAction?()
    }

    // MARK: NSMenuDelegate

    private func makePanelView() -> NSView {
        let box = WeakView()
        let panel = MainPanel(onSizeChange: { size in
            // The panel grows/shrinks with the mode; keep the menu item's view in step.
            guard let view = box.view, view.frame.size != size else { return }
            view.frame.size = size
        })
        .environment(app.engine)
        .environment(app.prefs)
        .environment(app.automation)
        let view = NSHostingView(rootView: AnyView(panel))
        view.frame.size = view.fittingSize
        box.view = view
        return view
    }

    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            if panelItem.view == nil { panelItem.view = makePanelView() }
        }
    }

    nonisolated func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            isMenuOpen = true
            app.engine.previewEnabled = true
            app.engine.recheckCapture()
        }
    }

    nonisolated func menuDidClose(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            isMenuOpen = false
            app.engine.previewEnabled = false
            // Give focus back unless a menu item (Settings…) needs us to stay active.
            // The item's action runs after this callback, hence the short delay.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, !self.isMenuOpen else { return }
                let previous = self.previousApp
                self.previousApp = nil
                if self.openingSettings {
                    self.openingSettings = false
                    return
                }
                guard let previous, !previous.isTerminated, NSApp.isActive else { return }
                NSApp.yieldActivation(to: previous)
                previous.activate()
            }
            // Release after menu tracking fully unwinds.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isMenuOpen else { return }
                self.panelItem.view = nil
            }
        }
    }
}

private final class WeakView {
    weak var view: NSView?
}
