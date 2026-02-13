# Context Canvas — Day 9d: Integration Polish + First Usable Build

> **Preface:** Read the full codebase first. Days 9a-9c have been completed. The app now has: startup screen, tabbed editor with Monaco, canvas, split panes, agent chat tabs with conversation continuity, and line comments from both users and agents. This prompt makes it all work together smoothly for daily use.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every test scenario as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- Startup screen with recent projects
- Tab system: Canvas + File (Monaco) + Agent Chat tabs
- Split panes (H/V)
- Agent conversations with persistence and continuity
- Line comments (user + agent) with inline display
- File tree sidebar

## What to build today

Wire everything together so the core loop works smoothly: open project → browse files on canvas or sidebar → edit code → chat with agents → see comments → continue working. Fix the gaps between features.

## Part 1: Canvas ↔ Editor integration

### Double-click FileNode → opens file tab
Currently, FileNodes on the canvas are view-only. Make them interactive:
- **Double-click** a FileNode → opens (or focuses) the file tab in Monaco
- **Single-click** → selects the node (existing behavior for dispatch)
- Visual hint: cursor changes to pointer on FileNode hover

### "Open in Editor" on all file references
- Agent chat mentions a filename → make it clickable → opens file tab
- Agent chat mentions "line 42" → clickable → opens file tab at line 42
- Comment in sidebar → clickable → opens file tab at line
- Task brief references files → clickable

### Regex for clickable references
In agent chat and comment text, detect and make clickable:
- `path/to/file.rs` → opens file tab
- `path/to/file.rs:42` → opens file tab at line 42
- `line 42` / `Line 42` → opens current file at line 42 (if in context)
- `` `function_name` `` → if unique in context files, opens file at that function

Keep it simple: just file paths and line numbers. Function jump is nice-to-have.

## Part 2: Sidebar enhancements

### Modified file indicator
Files that have been modified (unsaved or recently saved) show a dot in the sidebar tree, matching the tab indicator.

### Open files section
At the top of the sidebar (above the file tree), show a collapsible "Open Files" section:
```
▼ Open Files
    main.rs          ← click to focus tab
    utils.rs
▼ Project
    📁 src/
    ...
```

### File tree → Canvas connection
Right-click file in sidebar:
- "Open in Editor" (Cmd+click) → file tab
- "Show on Canvas" → if FileNode exists, pan to it; if not, create it and pan
- "Chat About This File" → new agent tab with file in context

## Part 3: Agent chat → Editor flow

### "Apply Fix" button
When an agent suggests a code change with a code block, show an "Apply" button:

```
🤖 Agent:
Replace line 42 with:
```rust
let value = input.parse::<u32>().map_err(|_| AppError::InvalidInput)?;
```
[Apply to main.rs]  [Copy]
```

"Apply to main.rs" opens the file tab (if not open) and replaces the specified line(s). This is a simple heuristic:
1. Agent mentions a file + line number + code block → associate the code block with that file:line
2. "Apply" replaces the line range with the code block content
3. Monaco shows the change (content update triggers)
4. The change is auto-saved (existing debounce)

For MVP, this works if the agent clearly specifies "Replace line N" or "Change line N to:". If the format is ambiguous, just show "Copy" (no "Apply").

### File context display
The agent chat's "Context" bar at the bottom should be more functional:
- Shows each file as a chip/tag: `[main.rs ×] [utils.rs ×]`
- Click × to remove a file from context
- Click "+ Add" to open file picker
- **Drag file from sidebar** into the context bar → adds it
- **Drag FileNode from canvas** into an agent tab → adds to context

## Part 4: Keyboard shortcuts unified

Ensure all shortcuts work globally and don't conflict:

| Shortcut | Action | Scope |
|----------|--------|-------|
| Cmd+O | Open project (startup) / Open file (in project) | Context-dependent |
| Cmd+N | New project (startup) / New file (in project) | Context-dependent |
| Cmd+W | Close active tab | Always |
| Cmd+S | Save active file | File tab |
| Cmd+Shift+A | New agent chat | Always |
| Cmd+1 | Toggle sidebar | Always |
| Cmd+2 | Focus canvas tab | Always |
| Cmd+E | Focus agent tab (last active or create new) | Always |
| Cmd+\\ | Split right | Always |
| Cmd+Shift+\\ | Split down | Always |
| Ctrl+Tab | Next tab | Always |
| Ctrl+Shift+Tab | Previous tab | Always |
| Cmd+Shift+M | Add comment on current line | File tab |
| Cmd+P | Quick open file (fuzzy search) | Always |

### Quick open (Cmd+P)
VS Code-style quick file picker:
- Overlay centered on screen
- Text input with fuzzy search across all project files
- Results update as user types
- Enter → opens file tab
- Escape → dismisses

Implementation: native SwiftUI overlay with `TextField` and filtered `List`. Fuzzy match: check if each character in the query appears in order in the filename.

## Part 5: Project settings

Create a settings view (Cmd+, or menu → Settings):

Store in `.canvas/config.json`:

```json
{
  "editor": {
    "fontSize": 13,
    "tabSize": 4,
    "wordWrap": false,
    "theme": "vs-dark",
    "minimap": true
  },
  "canvas": {
    "showFilePreview": true,
    "maxPreviewLines": 15,
    "nodeWidth": 240
  },
  "agent": {
    "defaultAgentType": "coder",
    "commandApproval": "ask",
    "autoSaveConversations": true
  },
  "project": {
    "ignorePatterns": [
      ".git", "node_modules", ".DS_Store", "__pycache__",
      ".next", "dist", "build", "*.pyc", ".env"
    ],
    "watchEnabled": true
  }
}
```

Settings UI: a simple form view in a sheet. Group by category. Changes save immediately and take effect without restart.

Monaco settings (fontSize, tabSize, etc.) → send to all open Monaco WebViews via bridge.

## Part 6: Error handling for daily use

1. **Monaco CDN fails:** Show a fallback message in the tab: "Editor requires internet on first load. [Retry]". Cache Monaco files in Application Support after first successful load.
2. **File deleted while tab is open:** Show "This file has been deleted" in the tab. Disable editing. Option to "Save As..." to recover content.
3. **Agent process hangs:** After 5 minutes of no output, show a "Agent may be stuck. [Cancel]" message in the chat.
4. **Large file open:** Files >1MB → Monaco loads fine but show a warning: "Large file — some features disabled." Turn off minimap and word wrap.
5. **Many tabs open (>15):** Don't prevent it, but show oldest inactive tabs with a "..." overflow menu in the tab bar.

## Constraints
- **New/modified lines: under 400** (this is integration, not new features)
- "Apply Fix" is best-effort — works for clear "replace line N" patterns, otherwise shows Copy only
- Quick Open fuzzy search is a simple character-by-character match, not a scoring algorithm
- Settings UI is a basic SwiftUI Form — not a rich settings editor
- Don't rewrite existing features — wire them together
- No new Swift packages

## Acceptance criteria

### Core flow:
1. Open project → see files in sidebar → click file → Monaco editor opens in tab → edit → saves
2. Double-click FileNode on canvas → file opens in editor tab
3. Agent chat: ask "review main.rs" → agent responds with line references → click "line 42" → file opens at line 42
4. Agent suggests fix with code block → "Apply to main.rs" → code replaced in editor
5. Add comment on line → visible in editor + sidebar comments section + canvas badge
6. Cmd+P → quick open → type "main" → select → file opens

### Integration:
7. Drag file from sidebar into agent chat context bar → file added
8. Right-click sidebar → "Chat About This File" → new agent tab with file
9. Right-click sidebar → "Show on Canvas" → canvas pans to node
10. "Open Files" section in sidebar lists all open tabs

### Settings:
11. Cmd+, → settings panel → change font size → Monaco updates live
12. Change ignore patterns → sidebar refreshes file tree

### Robustness:
13. Open 10 file tabs → switch between them → no lag
14. File deleted externally while tab open → tab shows "deleted" message
15. Cmd+P with 500+ files → search results appear within 200ms
