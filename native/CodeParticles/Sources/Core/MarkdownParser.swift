import Foundation

/// Block-level markdown model for the native preview. Inline styling is
/// applied later via `AttributedString(markdown:)` per text segment.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(items: [String], ordered: Bool)
    case code(String, language: String?)
    case table(headers: [String], rows: [[String]])
    case quote(String)
    case divider
    case image(path: String, alt: String)
}

public enum MarkdownParser {
    /// Parse markdown source into blocks. YAML frontmatter (a leading
    /// `---` fence) is stripped. This is a deliberately small parser
    /// covering the constructs the wiki pages actually use.
    public static func parse(_ source: String) -> [MarkdownBlock] {
        var lines = source.components(separatedBy: "\n")
        if firstNonEmptyIsFence(lines) {
            lines = dropFrontmatter(lines)
        }

        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var listItems: [String] = []
        var listOrdered: Bool? = nil
        var inComment = false

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                blocks.append(.paragraph(text))
            }
            paragraph = []
        }

        func flushList() {
            guard let ordered = listOrdered, !listItems.isEmpty else {
                listItems = []
                listOrdered = nil
                return
            }
            blocks.append(.list(items: listItems, ordered: ordered))
            listItems = []
            listOrdered = nil
        }

        func flushAll() {
            flushParagraph()
            flushList()
        }

        var i = 0
        while i < lines.count {
            let raw = lines[i]
            var line = raw.trimmingCharacters(in: .whitespaces)
            i += 1

            if line.isEmpty {
                flushAll()
                continue
            }

            // Fenced code block.
            if line.hasPrefix("```") {
                flushAll()
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                i += 1 // closing fence (or EOF)
                blocks.append(.code(codeLines.joined(separator: "\n"), language: language.isEmpty ? nil : language))
                continue
            }

            // Strip HTML comments outside fences (shipped templates use
            // <!-- --> hints that should not render as content).
            if inComment {
                if let end = line.range(of: "-->") {
                    inComment = false
                    line = String(line[end.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if line.isEmpty { continue }
                } else {
                    continue
                }
            }
            if line.contains("<!--") {
                var stripped = ""
                var rest = line[...]
                while let start = rest.range(of: "<!--") {
                    stripped += rest[..<start.lowerBound]
                    if let end = rest.range(of: "-->", range: start.upperBound..<rest.endIndex) {
                        rest = rest[end.upperBound...]
                    } else {
                        inComment = true
                        rest = ""
                        break
                    }
                }
                stripped += rest
                line = stripped.trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
            }

            // Heading.
            if let heading = parseHeading(line) {
                flushAll()
                blocks.append(heading)
                continue
            }

            // Horizontal rule.
            if line == "---" || line == "***" || line == "___" {
                flushAll()
                blocks.append(.divider)
                continue
            }

            // Table: header row followed by a |---| separator row.
            // Outer pipes are optional (GFM allows omitting them).
            if line.contains("|"), i < lines.count, isTableSeparator(lines[i]) {
                flushAll()
                let headers = splitTableRow(line)
                i += 1 // consume separator
                var rows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !rowLine.contains("|") { break }
                    rows.append(splitTableRow(rowLine))
                    i += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            // Blockquote (merge consecutive lines).
            if line.hasPrefix(">") {
                flushAll()
                var quoteLines = [String(line.dropFirst(1)).trimmingCharacters(in: .whitespaces)]
                while i < lines.count {
                    let next = lines[i].trimmingCharacters(in: .whitespaces)
                    if next.hasPrefix(">") {
                        quoteLines.append(String(next.dropFirst(1)).trimmingCharacters(in: .whitespaces))
                        i += 1
                    } else { break }
                }
                blocks.append(.quote(quoteLines.joined(separator: " ")))
                continue
            }

            // List items.
            if let item = parseListItem(line) {
                flushParagraph()
                if listOrdered == nil {
                    listOrdered = item.ordered
                }
                if listOrdered == item.ordered {
                    listItems.append(item.text)
                } else {
                    flushList()
                    listOrdered = item.ordered
                    listItems = [item.text]
                }
                continue
            }

            // Standalone image.
            if let image = parseImageLine(line) {
                flushAll()
                blocks.append(image)
                continue
            }

            flushList()
            paragraph.append(line)
        }
        flushAll()
        return blocks
    }

    private static func firstNonEmptyIsFence(_ lines: [String]) -> Bool {
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            return trimmed == "---"
        }
        return false
    }

    private static func dropFrontmatter(_ lines: [String]) -> [String] {
        var index = 0
        // Skip leading blank lines to the opening fence.
        while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty { index += 1 }
        index += 1 // opening ---
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            if trimmed == "---" { break }
        }
        return Array(lines[index...])
    }

    private static func parseHeading(_ line: String) -> MarkdownBlock? {
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard level >= 1, level <= 6 else { return nil }
        let rest = String(line.dropFirst(level))
        guard rest.hasPrefix(" ") || rest.isEmpty else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        // Strip optional closing hashes.
        let cleaned = text.hasSuffix("#") ? text.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) : text
        return .heading(level: level, text: cleaned)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") || trimmed.contains("-") else { return false }
        let cells = splitTableRow(trimmed)
        return !cells.isEmpty && cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            return !c.isEmpty && c.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var cells = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        if let first = cells.first, first.isEmpty { cells.removeFirst() }
        if let last = cells.last, last.isEmpty { cells.removeLast() }
        return cells
    }

    private static func parseListItem(_ line: String) -> (ordered: Bool, text: String)? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return (false, String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
        }
        // "1. item" / "12. item"
        var idx = line.startIndex
        var sawDigit = false
        while idx < line.endIndex, line[idx].isNumber {
            sawDigit = true
            idx = line.index(after: idx)
        }
        if sawDigit, idx < line.endIndex, line[idx] == "." {
            let after = line.index(after: idx)
            if after < line.endIndex, line[after] == " " {
                return (true, String(line[after...]).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private static func parseImageLine(_ line: String) -> MarkdownBlock? {
        // ![alt](path)
        guard line.hasPrefix("!["), let closeBracket = line.firstIndex(of: "]") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<closeBracket])
        let rest = line[line.index(after: closeBracket)...]
        guard rest.hasPrefix("("), rest.hasSuffix(")") else { return nil }
        let path = String(rest.dropFirst().dropLast())
        return .image(path: path, alt: alt)
    }
}
