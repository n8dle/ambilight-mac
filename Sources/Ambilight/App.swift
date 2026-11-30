import AppKit
import SwiftUI

@MainActor
final class AppController {
    static let shared = AppController()
    let prefs = Preferences()
    lazy var engine = LightEngine(prefs: prefs)
    lazy var automation = Automation(engine: engine, prefs: prefs)
    /// Created on first use only (CoreLocation is not loaded otherwise).
    lazy var location = LocationProvider()
    lazy var statusBar = StatusBarController(app: self)
    /// Captured from the panel's SwiftUI environment; opens the Settings scene.
    var openSettingsAction: OpenSettingsAction?
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Log.info("App launched")
            let app = AppController.shared
            // First launch: take over the settings of an existing Prismatik install.
            if !app.prefs.didImportPrismatik, let p = PrismatikSettings.load() {
                Log.info("Prismatik: \(app.prefs.apply(p))")
            }
            app.prefs.importLocationFromSoundSticks()
            app.prefs.didImportPrismatik = true
            if let dir = Snapshot.directory {
                AdalightDevice.dryRun = true
                app.engine.start()
                app.automation.start()
                Snapshot.run(to: dir, app: app)
                return
            }
            app.statusBar.install()
            app.engine.start()
            app.automation.start()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            if Snapshot.directory != nil { return }
            Log.info("Quit: switching off")
            AppController.shared.engine.shutdown()
        }
        return .terminateNow
    }
}

@main
struct AmbilightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // The control panel lives in the status-bar menu (StatusBarController).
    var body: some Scene {
        Settings {
            SettingsView()
                .environment(AppController.shared.engine)
                .environment(AppController.shared.prefs)
                .environment(AppController.shared.automation)
        }
    }
}
