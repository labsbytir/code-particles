import AppKit
import CoreText
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        registerBundledFonts()
    }

    private func registerBundledFonts() {
        guard let fontsURL = Bundle.main.url(forResource: "Fonts", withExtension: nil, subdirectory: nil)
            ?? Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts")?.first?.deletingLastPathComponent(),
            let files = try? FileManager.default.contentsOfDirectory(at: fontsURL, includingPropertiesForKeys: nil)
        else {
            // UIAppFonts in Info.plist also registers the font; this is the fallback.
            if let url = Bundle.main.url(forResource: "JetBrainsMono-wght", withExtension: "ttf", subdirectory: "Fonts") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
            return
        }
        for file in files where file.pathExtension == "ttf" {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }
}

@main
struct CodeParticlesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("themeMode") private var themeModeRaw: String = ThemeMode.system.rawValue

    private var themeMode: ThemeMode {
        ThemeMode(rawValue: themeModeRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            RootPlaceholderView()
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(themeMode.preferredColorScheme)
        }
        .windowResizability(.contentMinSize)
    }
}

private struct RootPlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        ZStack {
            palette.background.color.ignoresSafeArea()
            Text("Code Particles")
                .font(.appFont(size: 20, weight: .semibold))
                .foregroundStyle(palette.foreground.color)
        }
    }
}
