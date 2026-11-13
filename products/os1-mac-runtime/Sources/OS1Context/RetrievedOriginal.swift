import CryptoKit
import Foundation

/// How the "자료 원문" body of a verified local retrieval card is shown: the
/// files its receipt lists, each as what it is, and OS-1's own prose around
/// them. Display only; the stored output, its hash and full copy stay as
/// retrieved.
///
/// Owner report 2026-11-13 ("왜 깨져?"): the body went through the chat
/// renderer line by line, so a hard-wrapped Markdown document fell apart into
/// short lines, and JSON and Python files read as prose (`__future__` turned
/// into bold "future").
public enum RetrievedOriginal {
    /// A receipt source record: the path the output's "### path" header names,
    /// and, when recorded, the file's exact size and content hash.
    public struct Source: Equatable, Sendable {
        public let path: String
        public let size: Int?
        public let sha256: String?

        public init(path: String, size: Int? = nil, sha256: String? = nil) {
            self.path = path; self.size = size; self.sha256 = sha256
        }

        public init?(record: [String: Any]) {
            guard let path = record["source_path"] as? String, !path.isEmpty else { return nil }
            let size = (record["source_size"] as? String).flatMap(Int.init) ?? record["source_size"] as? Int
            let hash = (record["source_content_sha256"] ?? record["retrieved_content_sha256"]) as? String
            self.init(path: path, size: size, sha256: hash?.lowercased())
        }
    }

    public enum Kind: Equatable, Sendable {
        case markdown
        /// Shown verbatim. The language names the block; "" when unknown.
        case code(String)
    }

    public enum Part: Equatable, Sendable {
        /// OS-1's own Markdown between the files.
        case prose(String)
        case file(path: String, kind: Kind, text: String)
    }

    public static func kind(forPath path: String) -> Kind {
        let name = (path as NSString).lastPathComponent.lowercased()
        switch (name as NSString).pathExtension {
        case "md", "markdown", "mdown", "mdx": return .markdown
        case "py": return .code("python")
        case "json", "jsonl", "geojson", "ipynb": return .code("json")
        case "swift": return .code("swift")
        case "js", "mjs", "cjs": return .code("javascript")
        case "jsx": return .code("jsx")
        case "ts", "mts", "cts": return .code("typescript")
        case "tsx": return .code("tsx")
        case "sh", "bash", "zsh": return .code("shell")
        case "yml", "yaml", "cff": return .code("yaml")
        case "toml": return .code("toml")
        case "rb": return .code("ruby")
        case "go": return .code("go")
        case "rs": return .code("rust")
        case "java": return .code("java")
        case "kt", "kts": return .code("kotlin")
        case "c", "h": return .code("c")
        case "cc", "cpp", "cxx", "hpp", "hh": return .code("c++")
        case "m", "mm": return .code("objective-c")
        case "sql": return .code("sql")
        case "html", "htm": return .code("html")
        case "css": return .code("css")
        case "xml", "plist", "svg": return .code("xml")
        case "ini", "cfg", "conf": return .code("ini")
        case "csv": return .code("csv")
        case "tsv": return .code("tsv")
        case "txt", "log", "text": return .code("text")
        default:
            switch name {
            case "dockerfile": return .code("dockerfile")
            case "makefile": return .code("makefile")
            default: return .code("")
            }
        }
    }

    /// Splits `original` at the "### path" headers of the receipt's sources.
    /// A source whose recorded hash matches takes exactly its bytes (by its
    /// recorded size, or at the line end where the hash matches), so OS-1's
    /// own section after a file is not read as part of it. Otherwise a file
    /// runs to the next source header, or to a shortened excerpt's closing
    /// "…" line, and what follows reads as OS-1 prose.
    public static func parts(_ original: String, sources: [Source]) -> [Part] {
        var known: [String: Source] = [:]
        for source in sources where known[source.path] == nil { known[source.path] = source }
        guard !known.isEmpty else { return [.prose(original)] }
        func headerPath(_ line: Substring) -> String? {
            guard line.hasPrefix("### ") else { return nil }
            var title = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
            if title.count > 2, title.hasPrefix("`"), title.hasSuffix("`") { title = String(title.dropFirst().dropLast()) }
            return known[title] == nil ? nil : title
        }
        func nextLine(after end: String.Index) -> String.Index {
            end == original.endIndex ? end : original.index(after: end)
        }
        func digest(_ start: String.Index, _ end: String.Index) -> String {
            SHA256.hash(data: Data(original.utf8[start..<end])).map { String(format: "%02x", $0) }.joined()
        }
        /// The end of the file that starts at `start`, when its hash proves it.
        func provenEnd(_ source: Source, from start: String.Index, before limit: String.Index) -> String.Index? {
            guard let hash = source.sha256 else { return nil }
            if let size = source.size {
                guard let end = original.utf8.index(start, offsetBy: size, limitedBy: original.utf8.endIndex),
                      digest(start, end) == hash else { return nil }
                return end
            }
            // No recorded size: try the line ends from the region's end back,
            // a bounded number of times, with and without the final newline.
            var candidates = [limit], probe = limit
            while candidates.count < 240, probe > start,
                  let newline = original[start..<probe].lastIndex(of: "\n") {
                candidates.append(original.index(after: newline)); candidates.append(newline)
                probe = newline
            }
            return candidates.first { $0 >= start && $0 <= limit && digest(start, $0) == hash }
        }
        var parts: [Part] = []
        var prose = ""
        func flushProse() {
            let text = prose.trimmingCharacters(in: .newlines)
            if !text.isEmpty { parts.append(.prose(text)) }
            prose = ""
        }
        var cursor = original.startIndex
        while cursor < original.endIndex {
            let lineEnd = original[cursor...].firstIndex(of: "\n") ?? original.endIndex
            guard let path = headerPath(original[cursor..<lineEnd]), let source = known[path] else {
                prose += original[cursor..<nextLine(after: lineEnd)]
                cursor = nextLine(after: lineEnd)
                continue
            }
            flushProse()
            var start = nextLine(after: lineEnd)
            if start < original.endIndex, original[start] == "\n" { start = original.index(after: start) }
            var limit = original.endIndex, scan = start
            while scan < original.endIndex {
                let stop = original[scan...].firstIndex(of: "\n") ?? original.endIndex
                if headerPath(original[scan..<stop]) != nil { limit = scan; break }
                scan = nextLine(after: stop)
            }
            var end = limit, proven = false
            if let exact = provenEnd(source, from: start, before: limit) {
                end = exact; proven = true
            } else {
                // A shortened excerpt closes with a line holding only "…".
                var line = start
                while line < limit {
                    let stop = original[line..<limit].firstIndex(of: "\n") ?? limit
                    if original[line..<stop] == "…", line > start { end = nextLine(after: stop) < limit ? nextLine(after: stop) : limit; break }
                    line = nextLine(after: stop)
                }
            }
            var text = proven ? String(data: Data(original.utf8[start..<end]), encoding: .utf8) ?? String(original[start..<end])
                : String(original[start..<end])
            if !proven { while text.last?.isNewline == true { text.removeLast() } }
            parts.append(.file(path: path, kind: kind(forPath: path), text: text))
            cursor = end
        }
        flushProse()
        return parts
    }

    /// CommonMark soft line breaks for a retrieved document: a paragraph,
    /// list item or quote written across several source lines becomes one
    /// line, which the chat renderer then wraps to the window. Code fences,
    /// display math, tables, headings, rules, HTML and indented blocks keep
    /// their lines, as do lines ending in a hard break (two spaces or "\").
    public static func reflowed(_ markdown: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var output: [String] = []
        var fence: String?, math: String?
        // The last output line is text that a following line continues.
        var open = false
        func leadingSpaces(_ line: String) -> Int {
            var count = 0
            for character in line {
                if character == " " { count += 1 } else if character == "\t" { count += 4 } else { break }
            }
            return count
        }
        func hardBreak(_ line: String) -> Bool { line.hasSuffix("  ") || line.hasSuffix("\\") }
        func listItem(_ trimmed: String) -> Bool {
            trimmed.range(of: #"^(?:[-*+]|\d{1,9}[.)])(?:\s|$)"#, options: .regularExpression) != nil
        }
        func blockStart(_ trimmed: String) -> Bool {
            listItem(trimmed)
                || trimmed.range(of: #"^#{1,6}(?:\s|$)"#, options: .regularExpression) != nil
                || trimmed.range(of: #"^(?:(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,})$"#, options: .regularExpression) != nil
                || trimmed.hasPrefix("|") || trimmed.hasPrefix("$$") || trimmed.hasPrefix(#"\["#)
                || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
                || trimmed.range(of: #"^<(?:[A-Za-z][A-Za-z0-9-]*|/|!)"#, options: .regularExpression) != nil
        }
        /// Inside a paragraph only an ordered list starting at 1 begins a
        /// list (CommonMark); "2026. The" on a wrapped line stays text.
        func interrupts(_ trimmed: String) -> Bool {
            guard blockStart(trimmed) else { return false }
            guard open, let last = output.last, !listItem(last.trimmingCharacters(in: .whitespaces)),
                  !last.trimmingCharacters(in: .whitespaces).hasPrefix(">"),
                  let number = trimmed.range(of: #"^\d{1,9}(?=[.)])"#, options: .regularExpression) else { return true }
            return Int(trimmed[number]) == 1
        }
        func join(_ text: String) {
            var previous = output.removeLast()
            while previous.last == " " || previous.last == "\t" { previous.removeLast() }
            output.append(previous + " " + text)
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = fence {
                output.append(line)
                if trimmed.hasPrefix(marker) { fence = nil }
                continue
            }
            if let close = math {
                output.append(line)
                if trimmed == close { math = nil }
                continue
            }
            if trimmed.isEmpty { output.append(line); open = false; continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3)); output.append(line); open = false; continue
            }
            if trimmed == "$$" || trimmed == #"\["# {
                math = trimmed == "$$" ? "$$" : #"\]"#; output.append(line); open = false; continue
            }
            if trimmed.hasPrefix(">") {
                let content = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if open, let last = output.last, last.trimmingCharacters(in: .whitespaces).hasPrefix(">"),
                   !content.isEmpty, !blockStart(content), !content.hasPrefix(">"), !hardBreak(last) {
                    join(content)
                } else {
                    output.append(line); open = !content.isEmpty && !blockStart(content)
                }
                continue
            }
            if interrupts(trimmed) {
                output.append(line)
                open = listItem(trimmed)
                continue
            }
            if trimmed.range(of: #"^=+$"#, options: .regularExpression) != nil, open, let last = output.last,
               !listItem(last.trimmingCharacters(in: .whitespaces)), !last.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                output[output.count - 1] = "# " + last.trimmingCharacters(in: .whitespaces)
                open = false
                continue
            }
            let wasOpen = open
            if wasOpen, let last = output.last, !hardBreak(last) {
                join(trimmed)
                continue
            }
            if wasOpen, let last = output.last, last.hasSuffix("\\") { output[output.count - 1] = String(last.dropLast()) }
            output.append(line)
            // After a blank line, a line indented as code keeps its own line
            // and starts no paragraph.
            open = wasOpen || leadingSpaces(line) < 4
        }
        return output.joined(separator: "\n")
    }
}
