import Foundation

public struct ParsedLineReference: Equatable {
    public let file: String
    public let line: Int

    public init(file: String, line: Int) {
        self.file = file
        self.line = line
    }
}

public struct ParsedAgentComment: Equatable {
    public let file: String
    public let line: Int
    public let endLine: Int
    public let content: String

    public init(file: String, line: Int, endLine: Int, content: String) {
        self.file = file
        self.line = line
        self.endLine = endLine
        self.content = content
    }
}

public struct ApplyFixTarget: Equatable {
    public let file: String
    public let startLine: Int
    public let endLine: Int
    public let replacement: String

    public init(file: String, startLine: Int, endLine: Int, replacement: String) {
        self.file = file
        self.startLine = startLine
        self.endLine = endLine
        self.replacement = replacement
    }
}

public struct CommentReplyContext: Equatable {
    public let author: String
    public let content: String

    public init(author: String, content: String) {
        self.author = author
        self.content = content
    }
}

public struct CommentThreadContext: Equatable {
    public let line: Int
    public let endLine: Int
    public let author: String
    public let content: String
    public let resolved: Bool
    public let replies: [CommentReplyContext]

    public init(
        line: Int,
        endLine: Int,
        author: String,
        content: String,
        resolved: Bool,
        replies: [CommentReplyContext]
    ) {
        self.line = line
        self.endLine = endLine
        self.author = author
        self.content = content
        self.resolved = resolved
        self.replies = replies
    }
}

public enum IntegrationHeuristics {
    public static func parseLineReferences(in text: String, contextFiles: [String])
        -> [ParsedLineReference]
    {
        var refs: [ParsedLineReference] = []
        var seen = Set<String>()

        let pathWithLine = regexMatches(
            pattern: #"([A-Za-z0-9_./-]+\.[A-Za-z0-9]+):(\d+)"#,
            in: text
        )
        for match in pathWithLine {
            guard match.count >= 3 else { continue }
            let file = match[1]
            guard let line = Int(match[2]), line > 0 else { continue }
            appendRef(file: file, line: line, refs: &refs, seen: &seen)
        }

        let linePattern =
            #"(?i)(?:([A-Za-z0-9_./-]+\.[A-Za-z0-9]+)\s*[:,]?\s*)?lines?\s+(\d+)(?:\s*[-–]\s*(\d+))?"#
        for match in regexMatches(pattern: linePattern, in: text) {
            guard match.count >= 3 else { continue }
            guard let line = Int(match[2]), line > 0 else { continue }
            let file = match[1].isEmpty ? (contextFiles.first ?? "") : match[1]
            guard !file.isEmpty else { continue }
            appendRef(file: file, line: line, refs: &refs, seen: &seen)
        }

        return refs
    }

    public static func extractAgentComments(from text: String, contextFiles: [String])
        -> [ParsedAgentComment]
    {
        var comments: [ParsedAgentComment] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if let parsed = parseRangeCommentLine(line, contextFiles: contextFiles) {
                comments.append(parsed)
                continue
            }
            if let parsed = parseSingleCommentLine(line, contextFiles: contextFiles) {
                comments.append(parsed)
                continue
            }
            if let parsed = parseFileColonCommentLine(line, contextFiles: contextFiles) {
                comments.append(parsed)
                continue
            }
        }
        return comments
    }

    public static func parseApplyFixTargets(in text: String, contextFiles: [String])
        -> [ApplyFixTarget]
    {
        let pattern =
            #"(?is)((?:replace|change)[^\n`]*line[^\n`]*?)\n```[A-Za-z0-9_+\-]*\n(.*?)\n```"#
        var targets: [ApplyFixTarget] = []

        for match in regexMatches(pattern: pattern, in: text) {
            guard match.count >= 3 else { continue }
            let header = match[1]
            let replacement = match[2].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !replacement.isEmpty else { continue }

            guard let (start, end) = extractLineRange(header) else { continue }
            let file = extractFilePath(header) ?? contextFiles.first ?? ""
            guard !file.isEmpty else { continue }

            targets.append(
                ApplyFixTarget(
                    file: file,
                    startLine: start,
                    endLine: end,
                    replacement: replacement
                ))
        }

        return targets
    }

    public static func quickOpenFuzzyMatch(query: String, candidate: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        let c = candidate.lowercased()
        var index = c.startIndex
        for ch in q {
            if let found = c[index...].firstIndex(of: ch) {
                index = c.index(after: found)
            } else {
                return false
            }
        }
        return true
    }

    public static func commentFileName(for relativePath: String) -> String {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        let escaped = normalized.replacingOccurrences(of: "/", with: "--")
        return escaped + ".json"
    }

    public static func commentFilePath(for relativePath: String) -> String {
        ".canvas/comments/" + commentFileName(for: relativePath)
    }

    public static func relativePath(fromCommentFileName fileName: String) -> String? {
        guard fileName.hasSuffix(".json") else { return nil }
        let base = String(fileName.dropLast(".json".count))
        return base.replacingOccurrences(of: "--", with: "/")
    }

    public static func makeCommentsMarkdown(byFile commentsByFile: [String: [CommentThreadContext]])
        -> String
    {
        var lines: [String] = ["# Code Comments", ""]
        let files = commentsByFile.keys.sorted()
        for file in files {
            lines.append("## \(file)")
            let comments = commentsByFile[file] ?? []
            for comment in comments.sorted(by: { $0.line < $1.line }) {
                let lineLabel =
                    comment.line == comment.endLine
                    ? "Line \(comment.line)"
                    : "Lines \(comment.line)-\(comment.endLine)"
                let resolvedLabel = comment.resolved ? "resolved" : "unresolved"
                lines.append(
                    "- \(lineLabel) (\(comment.author), \(resolvedLabel)): \(comment.content)")
                for reply in comment.replies {
                    lines.append("  - Reply (\(reply.author)): \(reply.content)")
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseRangeCommentLine(_ line: String, contextFiles: [String])
        -> ParsedAgentComment?
    {
        let pattern = #"(?i)^lines\s+(\d+)\s*[-–]\s*(\d+)\s*:\s*(.+)$"#
        guard let match = regexMatches(pattern: pattern, in: line).first, match.count >= 4 else {
            return nil
        }
        guard let start = Int(match[1]), let end = Int(match[2]), start > 0, end >= start else {
            return nil
        }
        let file = contextFiles.first ?? ""
        guard !file.isEmpty else { return nil }
        return ParsedAgentComment(file: file, line: start, endLine: end, content: match[3])
    }

    private static func parseSingleCommentLine(_ line: String, contextFiles: [String])
        -> ParsedAgentComment?
    {
        let pattern = #"(?i)^line\s+(\d+)\s*:\s*(.+)$"#
        guard let match = regexMatches(pattern: pattern, in: line).first, match.count >= 3 else {
            return nil
        }
        guard let value = Int(match[1]), value > 0 else { return nil }
        let file = contextFiles.first ?? ""
        guard !file.isEmpty else { return nil }
        return ParsedAgentComment(file: file, line: value, endLine: value, content: match[2])
    }

    private static func parseFileColonCommentLine(_ line: String, contextFiles: [String])
        -> ParsedAgentComment?
    {
        _ = contextFiles
        let pattern = #"^([A-Za-z0-9_./-]+\.[A-Za-z0-9]+):(\d+)(?:\s*[-–]\s*(\d+))?\s*:\s*(.+)$"#
        guard let match = regexMatches(pattern: pattern, in: line).first, match.count >= 5 else {
            return nil
        }
        guard let start = Int(match[2]), start > 0 else { return nil }
        let end = Int(match[3]) ?? start
        guard end >= start else { return nil }
        return ParsedAgentComment(file: match[1], line: start, endLine: end, content: match[4])
    }

    private static func extractFilePath(_ text: String) -> String? {
        let pattern = #"([A-Za-z0-9_./-]+\.[A-Za-z0-9]+)"#
        return regexMatches(pattern: pattern, in: text).first?[1]
    }

    private static func extractLineRange(_ text: String) -> (Int, Int)? {
        let pattern = #"(?i)line(?:s)?\s+(\d+)(?:\s*[-–]\s*(\d+))?"#
        guard let match = regexMatches(pattern: pattern, in: text).first, match.count >= 3 else {
            return nil
        }
        guard let start = Int(match[1]), start > 0 else { return nil }
        let end = Int(match[2]) ?? start
        guard end >= start else { return nil }
        return (start, end)
    }

    private static func appendRef(
        file: String,
        line: Int,
        refs: inout [ParsedLineReference],
        seen: inout Set<String>
    ) {
        let key = "\(file)#\(line)"
        guard seen.insert(key).inserted else { return }
        refs.append(ParsedLineReference(file: file, line: line))
    }

    private static func regexMatches(pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            match in
            (0..<match.numberOfRanges).map { idx in
                let range = match.range(at: idx)
                guard range.location != NSNotFound else { return "" }
                return ns.substring(with: range)
            }
        }
    }
}
