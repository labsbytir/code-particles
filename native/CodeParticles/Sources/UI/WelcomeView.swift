import SwiftUI

/// Shown when no project is open: recents, open-existing, and create-new
/// (name + parent folder + template + output language, English default),
/// mirroring the Tauri welcome/create flow.
struct WelcomeView: View {
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var recents: [WikiProject] = []
    @State private var name: String = ""
    @State private var parentPath: String = ""
    @State private var templateID: String = "general"
    @State private var outputLanguage: String = "English"
    @State private var errorText: String?

    private let languages = ["English", "Chinese", "Japanese", "Korean", "French", "German", "Spanish"]

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Code Particles")
                            .font(.appFont(size: 24, weight: .bold))
                            .foregroundStyle(palette.foreground.color)
                        Text("A personal knowledge base that builds itself.")
                            .font(.appFont(size: 13))
                            .foregroundStyle(palette.mutedForeground.color)
                    }
                }

                if !recents.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent projects")
                            .font(.appFont(size: 14, weight: .semibold))
                            .foregroundStyle(palette.foreground.color)
                        ForEach(recents, id: \.path) { project in
                            HStack {
                                Button {
                                    open(path: project.path)
                                } label: {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(project.name)
                                            .font(.appFont(size: 14, weight: .medium))
                                        Text(project.path)
                                            .font(.monoFont(size: 11))
                                            .foregroundStyle(palette.mutedForeground.color)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Button {
                                    ProjectStore.removeRecent(path: project.path)
                                    recents = ProjectStore.recents()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(palette.mutedForeground.color)
                            }
                            .padding(10)
                            .background(palette.card.color)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border.color, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Create a project")
                        .font(.appFont(size: 14, weight: .semibold))
                        .foregroundStyle(palette.foreground.color)

                    LabeledField("Name") {
                        TextField("My Wiki", text: $name)
                    }
                    HStack(alignment: .bottom, spacing: 8) {
                        LabeledField("Folder") {
                            TextField("/path/to/parent folder", text: $parentPath)
                                .font(.monoFont(size: 13))
                        }
                        Button("Browse…") { pickParentFolder() }
                    }
                    HStack(spacing: 16) {
                        LabeledField("Template") {
                            Picker("", selection: $templateID) {
                                ForEach(ProjectTemplates.all, id: \.id) { template in
                                    Text("\(template.icon) \(template.name)").tag(template.id)
                                }
                            }
                            .labelsHidden()
                        }
                        LabeledField("Output language") {
                            Picker("", selection: $outputLanguage) {
                                ForEach(languages, id: \.self) { lang in
                                    Text(lang).tag(lang)
                                }
                            }
                            .labelsHidden()
                        }
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.appFont(size: 12.5))
                            .foregroundStyle(palette.destructive.color)
                    }

                    HStack(spacing: 10) {
                        Button("Create project") { create() }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || parentPath.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Open existing…") { pickExisting() }
                    }
                }
                .padding(16)
                .background(palette.card.color)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border.color, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.background.color)
        .task { recents = ProjectStore.recents() }
    }

    private func LabeledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        let palette = AppPalette.resolve(colorScheme)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.appFont(size: 12, weight: .medium))
                .foregroundStyle(palette.mutedForeground.color)
            content()
        }
    }

    private func open(path: String) {
        Task {
            do {
                try await appState.openProject(atPath: path)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func create() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedParent = parentPath.trimmingCharacters(in: .whitespaces)
        let template = templateID
        let language = outputLanguage
        Task {
            do {
                try await appState.createProject(
                    name: trimmedName,
                    parentPath: trimmedParent,
                    templateID: template,
                    outputLanguage: language
                )
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func pickParentFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            parentPath = url.path
            BookmarkStore.saveBookmark(forPath: url.path)
        }
    }

    private func pickExisting() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url {
            BookmarkStore.saveBookmark(forPath: url.path)
            open(path: url.path)
        }
    }
}
