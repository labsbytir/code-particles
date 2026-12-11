import SwiftUI

/// Placeholder screens for views whose native implementations land in
/// later phases (V2+). Settings and wiki preview get real bodies in
/// Tasks 5–6 of the V1 plan.
struct PlaceholderView: View {
    let view: AppView
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        VStack(spacing: 12) {
            Image(systemName: view.symbolName)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(palette.mutedForeground.color)
            Text(view.title)
                .font(.appFont(size: 18, weight: .semibold))
                .foregroundStyle(palette.foreground.color)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background.color)
    }
}
