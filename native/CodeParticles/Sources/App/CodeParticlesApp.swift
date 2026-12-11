import AppKit
import CoreText
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.registerBundledFonts()
        if ProcessInfo.processInfo.environment["CODEPARTICLES_BACKGROUND_TEST"] == "1" {
            // Automated testing: stay behind every other window and never
            // activate, so the app can be driven via AX/screenshots
            // without stealing focus from the user's foreground app.
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NSApp.windows.forEach { $0.orderBack(nil) }
            }
        }
    }

    static func registerBundledFonts() {
        // UIAppFonts in Info.plist also registers the font; this explicit
        // per-process registration covers both layouts (Fonts/ subdir or
        // flat Resources) across build configurations.
        var urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        if urls.isEmpty {
            urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        }
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        if let url = Bundle.main.url(forResource: "JetBrainsMono-wght", withExtension: "ttf", subdirectory: "Fonts") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

@main
struct CodeParticlesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Register before the first scene renders so Font.custom resolves.
        AppDelegate.registerBundledFonts()
    }

    @AppStorage("themeMode") private var themeModeRaw: String = ThemeMode.system.rawValue

    private var themeMode: ThemeMode {
        ThemeMode(rawValue: themeModeRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            ShellView()
                .frame(minWidth: 680, minHeight: 480)
                .preferredColorScheme(themeMode.preferredColorScheme)
        }
        .windowResizability(.contentMinSize)
    }
}
