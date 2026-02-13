import XCTest

@testable import ContextCanvasIntegration

final class IntegrationHeuristicsTests: XCTestCase {
    func testParseLineReferencesFindsPathAndContextFallback() {
        let text = """
            Line 42: handle parsing safely.
            src/main.rs:18 should use Result.
            On line 7 we can remove this clone.
            """

        let refs = IntegrationHeuristics.parseLineReferences(
            in: text,
            contextFiles: ["src/main.rs"]
        )

        XCTAssertEqual(
            refs,
            [
                ParsedLineReference(file: "src/main.rs", line: 18),
                ParsedLineReference(file: "src/main.rs", line: 42),
                ParsedLineReference(file: "src/main.rs", line: 7),
            ]
        )
    }

    func testParseLineReferencesSupportsRangesAndDedupes() {
        let text = """
            Lines 67-70: possible overflow
            line 67: duplicated mention
            src/lib.rs:67 duplicate mention again
            """

        let refs = IntegrationHeuristics.parseLineReferences(
            in: text,
            contextFiles: ["src/lib.rs"]
        )

        XCTAssertEqual(
            refs,
            [ParsedLineReference(file: "src/lib.rs", line: 67)]
        )
    }

    func testExtractAgentCommentsParsesSupportedFormats() {
        let text = """
            Line 42: This unwrap can panic.
            Lines 67-70: Prefer checked_add here.
            src/utils.rs:12: Missing error handling.
            src/lib.rs:14-15: Move this into a helper.
            """
        let parsed = IntegrationHeuristics.extractAgentComments(
            from: text,
            contextFiles: ["src/main.rs"]
        )

        XCTAssertEqual(
            parsed,
            [
                ParsedAgentComment(
                    file: "src/main.rs",
                    line: 42,
                    endLine: 42,
                    content: "This unwrap can panic."
                ),
                ParsedAgentComment(
                    file: "src/main.rs",
                    line: 67,
                    endLine: 70,
                    content: "Prefer checked_add here."
                ),
                ParsedAgentComment(
                    file: "src/utils.rs",
                    line: 12,
                    endLine: 12,
                    content: "Missing error handling."
                ),
                ParsedAgentComment(
                    file: "src/lib.rs",
                    line: 14,
                    endLine: 15,
                    content: "Move this into a helper."
                ),
            ]
        )
    }

    func testExtractAgentCommentsIgnoresInvalidLines() {
        let text = """
            Line nope: ignored
            Lines 70-67: invalid reverse range
            Random sentence.
            """
        let parsed = IntegrationHeuristics.extractAgentComments(
            from: text,
            contextFiles: ["src/main.rs"]
        )
        XCTAssertTrue(parsed.isEmpty)
    }

    func testParseApplyFixTargetWithExplicitFileAndLine() {
        let text = """
            Replace line 42 in src/main.rs with:
            ```rust
            let value = input.parse::<u32>().map_err(|_| AppError::InvalidInput)?;
            ```
            """

        let targets = IntegrationHeuristics.parseApplyFixTargets(
            in: text,
            contextFiles: []
        )

        XCTAssertEqual(
            targets,
            [
                ApplyFixTarget(
                    file: "src/main.rs",
                    startLine: 42,
                    endLine: 42,
                    replacement:
                        "let value = input.parse::<u32>().map_err(|_| AppError::InvalidInput)?;"
                )
            ]
        )
    }

    func testParseApplyFixTargetWithContextFallbackAndRange() {
        let text = """
            Change lines 67-70 to:
            ```ts
            const next = checkedAdd(count, value)
            if (!next.ok) throw new Error("overflow")
            ```
            """

        let targets = IntegrationHeuristics.parseApplyFixTargets(
            in: text,
            contextFiles: ["src/counter.ts"]
        )

        XCTAssertEqual(
            targets,
            [
                ApplyFixTarget(
                    file: "src/counter.ts",
                    startLine: 67,
                    endLine: 70,
                    replacement:
                        """
                        const next = checkedAdd(count, value)
                        if (!next.ok) throw new Error("overflow")
                        """
                )
            ]
        )
    }

    func testParseApplyFixTargetSkipsAmbiguousSuggestions() {
        let text = """
            Consider this change:
            ```swift
            let x = 1
            ```
            """
        let targets = IntegrationHeuristics.parseApplyFixTargets(
            in: text,
            contextFiles: ["App.swift"]
        )
        XCTAssertTrue(targets.isEmpty)
    }

    func testQuickOpenFuzzyMatchIsCaseInsensitiveAndOrdered() {
        XCTAssertTrue(
            IntegrationHeuristics.quickOpenFuzzyMatch(
                query: "mnrs",
                candidate: "src/main.rs"
            )
        )
        XCTAssertTrue(
            IntegrationHeuristics.quickOpenFuzzyMatch(
                query: "MAIN",
                candidate: "src/main.rs"
            )
        )
        XCTAssertFalse(
            IntegrationHeuristics.quickOpenFuzzyMatch(
                query: "rsmain",
                candidate: "src/main.rs"
            )
        )
    }

    func testCommentFileMappingRoundTrip() {
        let relativePath = "src/routes/users.rs"
        let fileName = IntegrationHeuristics.commentFileName(for: relativePath)
        XCTAssertEqual(fileName, "src--routes--users.rs.json")
        XCTAssertEqual(
            IntegrationHeuristics.commentFilePath(for: relativePath),
            ".canvas/comments/src--routes--users.rs.json"
        )
        XCTAssertEqual(
            IntegrationHeuristics.relativePath(fromCommentFileName: fileName),
            relativePath
        )
    }

    func testCommentsMarkdownGeneration() {
        let markdown = IntegrationHeuristics.makeCommentsMarkdown(
            byFile: [
                "src/main.rs": [
                    CommentThreadContext(
                        line: 42,
                        endLine: 42,
                        author: "user",
                        content: "This unwrap can panic",
                        resolved: false,
                        replies: [
                            CommentReplyContext(
                                author: "agent:reviewer",
                                content: "Use map_err and propagate."
                            )
                        ]
                    )
                ],
                "src/utils.rs": [
                    CommentThreadContext(
                        line: 12,
                        endLine: 12,
                        author: "agent:reviewer",
                        content: "Consider caching this lookup",
                        resolved: true,
                        replies: []
                    )
                ],
            ]
        )

        XCTAssertTrue(markdown.contains("# Code Comments"))
        XCTAssertTrue(markdown.contains("## src/main.rs"))
        XCTAssertTrue(markdown.contains("Line 42 (user, unresolved): This unwrap can panic"))
        XCTAssertTrue(markdown.contains("Reply (agent:reviewer): Use map_err and propagate."))
        XCTAssertTrue(markdown.contains("## src/utils.rs"))
        XCTAssertTrue(
            markdown.contains("Line 12 (agent:reviewer, resolved): Consider caching this lookup"))
    }
}
