import SwiftUI

/// File-type gate for the preview pane (pure, tested): markdown-ish text
/// renders as markdown, images render as images, everything else gets a
/// placeholder instead of a UTF-8 decode error or markdown soup.
enum PreviewKind: Equatable {
    case markdown
    case image
    case unsupported

    static func kind(forPath path: String) -> PreviewKind {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "md", "markdown", "txt":
            return .markdown
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "tiff":
            return .image
        default:
            return .unsupported
        }
    }
}

/// Native markdown preview: block parser (MarkdownParser) + inline
/// AttributedString rendering. Frontmatter is stripped by the parser.
struct MarkdownPreview: View {
    let fileURL: URL
    @Environment(\.colorScheme) private var colorScheme
    @State private var blocks: [MarkdownBlock] = []
    @State private var loadError: String?

    var body: some View {
        let palette = AppPalette.resolve(colorScheme)
        switch PreviewKind.kind(forPath: fileURL.path) {
        case .image:
            ScrollView {
                imageView(path: fileURL.path, alt: fileURL.lastPathComponent, palette: palette)
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.background.color)
        case .unsupported:
            VStack(spacing: 10) {
                Image(systemName: "doc")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(palette.mutedForeground.color)
                Text(fileURL.lastPathComponent)
                    .font(.appFont(size: 14, weight: .medium))
                    .foregroundStyle(palette.foreground.color)
                Text("Preview available in a later phase.")
                    .font(.appFont(size: 13))
                    .foregroundStyle(palette.mutedForeground.color)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background.color)
        case .markdown:
            markdownBody(palette: palette)
        }
    }

    private func markdownBody(palette: AppPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let loadError {
                    Text(loadError)
                        .font(.appFont(size: 13))
                        .foregroundStyle(palette.mutedForeground.color)
                } else {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        blockView(block, palette: palette)
                    }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.background.color)
        .task(id: fileURL) { reload() }
    }

    private func reload() {
        do {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            blocks = MarkdownParser.parse(source)
            loadError = nil
        } catch {
            blocks = []
            loadError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, palette: AppPalette) -> some View {
        switch block {
        case let .heading(level, text):
            Text(attributed(text))
                .font(.appFont(size: headingSize(level), weight: level <= 2 ? .bold : .semibold))
                .foregroundStyle(palette.foreground.color)
                .padding(.top, level == 1 ? 8 : 4)
        case let .paragraph(text):
            Text(attributed(text))
                .font(.appFont(size: 14.5))
                .foregroundStyle(palette.foreground.color)
                .lineSpacing(5)
        case let .list(items, ordered):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text(ordered ? "\(index + 1)." : "•")
                            .font(.appFont(size: 14.5))
                            .foregroundStyle(palette.mutedForeground.color)
                        Text(attributed(item))
                            .font(.appFont(size: 14.5))
                            .foregroundStyle(palette.foreground.color)
                    }
                }
            }
        case let .code(code, _):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.monoFont(size: 12.5))
                    .foregroundStyle(palette.foreground.color)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(palette.muted.color.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case let .table(headers, rows):
            VStack(spacing: 0) {
                tableRow(headers, palette: palette, isHeader: true)
                Rectangle().fill(palette.border.color).frame(height: 1)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    tableRow(padded(row, count: headers.count), palette: palette, isHeader: false)
                    Rectangle().fill(palette.border.color.opacity(0.6)).frame(height: 1)
                }
            }
            .border(palette.border.color, width: 1)
        case let .quote(text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(palette.primary.color)
                    .frame(width: 3)
                Text(attributed(text))
                    .font(.appFont(size: 14.5))
                    .italic()
                    .foregroundStyle(palette.mutedForeground.color)
            }
        case .divider:
            Rectangle().fill(palette.border.color).frame(height: 1)
        case let .image(path, alt):
            imageView(path: path, alt: alt, palette: palette)
        }
    }

    private func padded(_ row: [String], count: Int) -> [String] {
        var row = row
        while row.count < count { row.append("") }
        return Array(row.prefix(count))
    }

    private func tableRow(_ cells: [String], palette: AppPalette, isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(attributed(cell))
                    .font(.appFont(size: 13.5, weight: isHeader ? .semibold : .regular))
                    .foregroundStyle(palette.foreground.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
        .background(isHeader ? palette.muted.color.opacity(0.7) : Color.clear)
    }

    private func imageView(path: String, alt: String, palette: AppPalette) -> some View {
        let resolved = fileURL.deletingLastPathComponent().appendingPathComponent(path)
        return Group {
            if let image = NSImage(contentsOf: resolved) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 760)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Text(alt.isEmpty ? path : alt)
                    .font(.appFont(size: 13))
                    .foregroundStyle(palette.mutedForeground.color)
            }
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 28
        case 2: return 23
        case 3: return 19
        case 4: return 16.5
        default: return 15
        }
    }

    /// Inline markdown via AttributedString, with [[wikilinks]] mapped to
    /// accent-colored links (navigation lands with the wiki views).
    private func attributed(_ markdown: String) -> AttributedString {
        let palette = AppPalette.resolve(colorScheme)
        var source = markdown
        if let regex = try? NSRegularExpression(pattern: "\\[\\[([^\\]|]+)(?:\\|([^\\]]+))?\\]\\]") {
            let ns = source as NSString
            var result = ""
            var lastIndex = 0
            for match in regex.matches(in: source, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: lastIndex, length: match.range.location - lastIndex))
                let slug = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                let label = match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound
                    ? ns.substring(with: match.range(at: 2))
                    : slug
                result += "[\(label)](wikilink://\(slug))"
                lastIndex = match.range.location + match.range.length
            }
            result += ns.substring(from: lastIndex)
            source = result
        }
        var attributed = (try? AttributedString(markdown: source)) ?? AttributedString(source)
        for run in attributed.runs {
            if let url = run.link, url.scheme == "wikilink" {
                attributed[run.range].foregroundColor = palette.primary.color
                attributed[run.range].underlineStyle = .single
            }
        }
        return attributed
    }
}
