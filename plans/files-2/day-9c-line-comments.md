# Context Canvas — Day 9c: Line Comments + File Annotations

> **Preface:** Read the full codebase first. Days 9a-9b have been completed — the app now has a startup screen, project lifecycle, tab system with Monaco editor, split panes, and agent chat tabs.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- Tabbed editor: Canvas tab + file tabs (Monaco) + agent chat tabs
- Split panes (horizontal/vertical)
- Agent conversations with persistence
- File tree sidebar, project lifecycle

## What to build today

Comments on code lines — from both users and agents. These are review-style annotations that persist, are visible in the editor, and are part of the agent context. Think GitHub PR review comments, but local and AI-native.

## Comment system design

Comments are stored as JSON files in `.canvas/comments/`, one file per source file:

```
.canvas/comments/
├── src--main.rs.json      (-- replaces / in path)
├── src--utils.rs.json
└── src--routes--users.rs.json
```

### Comment file format

```json
{
  "file": "src/main.rs",
  "comments": [
    {
      "id": "c1",
      "line": 42,
      "endLine": 42,
      "author": "user",
      "content": "This unwrap will panic on invalid input",
      "timestamp": "2025-02-11T10:30:00Z",
      "resolved": false,
      "replies": [
        {
          "id": "c1-r1",
          "author": "agent:reviewer",
          "content": "Agreed. Replace with `ok_or_else` and propagate the error. Here's the fix:\n```rust\nlet value = input.parse::<u32>().map_err(|_| AppError::InvalidInput)?;\n```",
          "timestamp": "2025-02-11T10:30:15Z"
        }
      ]
    },
    {
      "id": "c2",
      "line": 67,
      "endLine": 70,
      "author": "agent:reviewer",
      "content": "Potential integer overflow when `count` exceeds u32::MAX. Consider using checked_add().",
      "timestamp": "2025-02-11T10:30:15Z",
      "resolved": false,
      "replies": []
    }
  ]
}
```

### Fields:
- `line` / `endLine`: single line or range (for multi-line comments)
- `author`: `"user"` or `"agent:{agentType}"` (e.g., `"agent:reviewer"`)
- `resolved`: user can mark comments as resolved (dimmed, collapsed)
- `replies`: threaded replies to a comment

## Part 1: Comment display in Monaco

Show comments as inline decorations in the Monaco editor.

### Comment gutter markers

In the Monaco editor gutter (left margin), show colored markers for lines with comments:
- 💬 (speech bubble) for user comments
- 🤖 for agent comments
- Orange dot for unresolved, gray for resolved

### Inline comment display

When user clicks a gutter marker (or hovers), show the comment thread inline:

```
  41 │ fn process_input(input: &str) -> u32 {
  42 │     let value = input.parse().unwrap();
     │ ┌─ 💬 user · 2m ago ──────────────────────────────
     │ │ This unwrap will panic on invalid input
     │ │
     │ │ 🤖 reviewer · 2m ago
     │ │ Agreed. Replace with ok_or_else and propagate
     │ │ the error. Here's the fix:
     │ │   let value = input.parse::<u32>()
     │ │       .map_err(|_| AppError::InvalidInput)?;
     │ │
     │ │ [Reply]  [Resolve ✓]
     │ └──────────────────────────────────────────────
  43 │     value * 2
```

**Implementation in Monaco:**

Use Monaco's decorations API and a content widget:

```javascript
// Gutter decoration
editor.createDecorationsCollection([{
    range: new monaco.Range(42, 1, 42, 1),
    options: {
        isWholeLine: true,
        linesDecorationsClassName: 'comment-gutter-marker',
        glyphMarginClassName: 'comment-glyph'
    }
}]);

// Inline widget (shown on click/hover)
class CommentWidget {
    constructor(lineNumber, comments) {
        this.lineNumber = lineNumber;
        this.comments = comments;
    }
    // Render as a content widget below the line
}
```

The comment widget is an HTML overlay positioned below the commented line. Style it to look like a GitHub-style review comment: subtle background, border, rounded corners.

### Comment interaction
- **Click gutter marker** → toggle comment thread visibility (show/hide)
- **Click "Reply"** → text input appears at bottom of thread → type reply → Enter to submit
- **Click "Resolve ✓"** → marks the comment as resolved → dimmed, collapsed to single line: "✓ Resolved: This unwrap will panic..."
- **Click resolved comment** → expands to show full thread

## Part 2: Creating comments

### User creates a comment
1. **Select a line (or range)** in Monaco → right-click → "Add Comment" (or Cmd+Shift+M)
2. A comment input appears inline below the selected line
3. User types their comment → Enter to submit
4. Comment written to `.canvas/comments/{file}.json`
5. Gutter marker appears

### Agent creates comments

When an agent task completes and the agent's output references specific line numbers, auto-create comments:

**Detection heuristic:** Parse agent output for patterns like:
- "Line 42:" or "line 42"
- "on line 42"
- "`main.rs:42`"
- "lines 67-70"

For each detected line reference with associated text:
1. Create a comment in `.canvas/comments/`
2. Author: `"agent:{agentType}"`
3. Content: the agent's text about that line
4. If the agent chat tab is open alongside the file tab, the comment appears in both places

**Agent instruction in agent definition .md files:**

Add to all built-in agent definitions:
```markdown
## Comment Format
When reviewing code, reference specific lines using the format:
Line N: your comment
Lines N-M: your comment

These will be automatically converted to inline code comments.
```

### Agent creates comments via files

An agent can also directly create comment files. If Codex writes to `.canvas/comments/src--main.rs.json`, the comments appear in the editor automatically (via file watching). This is the "filesystem is the API" pattern again.

## Part 3: Comments in agent context

When dispatching an agent task, include existing comments in the context. Generate a `_comments.md` file:

```markdown
# Code Comments

## src/main.rs
- Line 42 (user, unresolved): This unwrap will panic on invalid input
  - Reply (agent:reviewer): Agreed. Replace with ok_or_else...
- Line 67 (agent:reviewer, unresolved): Potential integer overflow

## src/utils.rs
- Line 12 (user, resolved): Consider caching this lookup
```

This means: user leaves comments → dispatches "fix these issues" → agent sees all the comments with line numbers → agent fixes the code and can resolve the comments.

## Part 4: Comments on canvas

On the canvas, FileNodes could show a comment badge:

```
┌──────────────────────────────────────┐
│ main.rs · 142 lines         💬 3     │  ← "3 comments"
│                                       │
│ fn generate_secret_number...          │
│ ...                                   │
└──────────────────────────────────────┘
```

- Badge shows count of unresolved comments
- Click the badge → opens the file tab and shows the first unresolved comment
- If 0 unresolved comments, no badge

## Part 5: Comment panel (optional, lightweight)

In the sidebar, add a collapsible "Comments" section below the file tree:

```
▼ Comments (5 unresolved)
  📄 main.rs
    L42: This unwrap will panic... (user)
    L67: Potential overflow... (agent)
  📄 utils.rs
    L12: Missing error handling (agent)
```

Click an entry → opens the file tab at that line.

This gives a global view of all comments across the project — like a "Problems" panel in VS Code.

## Constraints
- **New/modified lines: under 350**
- Comments stored as JSON files in `.canvas/comments/` — file-watched
- Monaco decorations for gutter markers and inline widgets
- Comment parsing from agent output is best-effort (regex on "line N" patterns)
- Don't build a full review system — no "approve/request changes" workflow
- Resolved comments stay in the file (just dimmed) — not deleted
- The comment panel in sidebar is a simple list, not a rich view
- No new Swift packages

## Acceptance criteria
1. Right-click line in Monaco → "Add Comment" → inline comment input → submit → gutter marker appears
2. Click gutter marker → comment thread expands inline → shows content + timestamp + author
3. Reply to a comment → reply appears in thread → saved to file
4. "Resolve ✓" → comment dims and collapses
5. Agent reviews a file → agent output mentions "Line 42: ..." → comment auto-created on line 42
6. Open file tab → see both user and agent comments with distinct styling
7. Dispatch agent with file that has comments → agent receives `_comments.md` with all comments
8. Agent creates `.canvas/comments/` file directly → comments appear in editor
9. FileNode on canvas shows comment badge: "💬 3"
10. Click badge on canvas → opens file tab at first unresolved comment
11. Sidebar "Comments" section lists all unresolved comments across project
12. Click comment in sidebar → opens correct file at correct line
