import SwiftUI

/// The container-boundary permission prompt. Shown as a sheet whenever the
/// app needs to touch something outside its sandbox container: a project
/// folder, the OpenCode binary/config/data folders, executing the binary,
/// or running an installer/upgrade command. Nothing crosses the boundary
/// without an explicit decision here.
struct PermissionPromptView: View {
    let request: AccessRequest
    let onDecide: (PermissionDecision) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 22))
                    .foregroundStyle(palette.primary.color)
                Text(request.title)
                    .font(.appFont(size: 16, weight: .semibold))
                    .foregroundStyle(palette.foreground.color)
            }

            Text(request.message)
                .font(.appFont(size: 13))
                .foregroundStyle(palette.mutedForeground.color)
                .fixedSize(horizontal: false, vertical: true)

            if !request.paths.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(request.paths, id: \.self) { path in
                        Text(path)
                            .font(.monoFont(size: 11.5))
                            .foregroundStyle(palette.foreground.color)
                            .lineLimit(2)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.muted.color)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if let command = request.command {
                Text(command)
                    .font(.monoFont(size: 12))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.muted.color)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .textSelection(.enabled)
            }

            HStack(spacing: 10) {
                Spacer()
                Button("Deny") { onDecide(.denied) }
                    .foregroundStyle(palette.destructive.color)
                if request.consentKey != nil {
                    Button("Allow always") { onDecide(.always) }
                }
                Button("Allow once") { onDecide(.once) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 440)
        .background(palette.card.color)
    }
}
