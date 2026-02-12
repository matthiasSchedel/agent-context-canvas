# Context Canvas — Day 4: Live File Watching

> **Preface:** Read the full codebase first. The previous days' prompts have been completed. Build on what exists — don't restructure or rewrite working code unless you find a bug.

---

You are continuing "Context Canvas." The canvas now has 4 node types (File, Snippet, Note, AgentOutput), arrows, context menus, and persistence.

## What exists already
- 4 custom node types with shared base rendering
- Arrows between nodes persist across sessions
- Right-click context menu with Open/Copy/Remove actions
- tldraw snapshot-based persistence

## What to build today

Live file watching so FileNodes stay in sync with disk, plus content enhancements that make nodes more useful for reading code.

## File watching with FSEvents

### FileWatcher (new file: FileWatcher.swift)

- Uses DispatchSource.makeFileSystemObjectSource to watch individual files
- Watches for: `.write`, `.rename`, `.delete` flags
- On change detected:
  1. Re-read file content
  2. Send `updateNodeContent` through the bridge
  3. Flash a subtle highlight on the node (send an `animateNode` message → JS shows a brief green border pulse, 500ms CSS transition)
- On file deleted:
  - Node gets a visual "missing file" state: red-tinted header, "(file deleted)" subtitle
  - Node stays on canvas — user might want to keep the last-known content
- On file moved/renamed:
  - Same "missing" state (we watch by file descriptor, so rename = gone)
  - Context menu gains "Relink File..." option to pick new path

### Registration lifecycle
- When a FileNode is added → register watcher
- When a FileNode is removed → deregister watcher
- On app launch + workspace restore → register watchers for all existing FileNodes
- Keep a dictionary `[String: DispatchSourceFileSystemObject]` in a FileWatcher class

### Content display improvements

Enhance the FileNode rendering in canvas.html:

1. **Syntax hint:** Based on file extension, add a subtle language badge in the header (e.g., ".swift", ".py", ".json"). Just the extension as text, no actual syntax highlighting (keep it simple).

2. **Line count:** Show total line count in the header (e.g., "main.swift · 142 lines")

3. **Content truncation:** Show first 15 lines. If more, show "... +N more lines" as a dimmed last line.

4. **File size guard:** If file is >100KB, show "Large file — showing first 15 lines" and don't store the full content in the tldraw shape (keep only the preview). Store full path in nodeMeta for the agent to read directly later.

5. **Binary file detection:** If file content contains null bytes in the first 512 bytes, show "Binary file — cannot preview" in the body instead of garbled content.

## Search / filter (lightweight)

Add a search field to the toolbar:
- As user types, nodes that DON'T match get dimmed (opacity 0.3)
- Matches against: filename, file path, content text, note text, snippet title
- Search is fuzzy-ish: split query by spaces, all terms must match (AND)
- Empty search field → all nodes full opacity
- Implement entirely in JS — Swift sends the search string, JS handles the dimming
- Add bridge message: `{ type: "filterNodes", query: "string" }`

## Constraints
- **New/modified lines today: under 250**
- FileWatcher should be a single, self-contained Swift class — no reactive frameworks
- Don't over-engineer the file watcher. DispatchSource on the file descriptor is fine. No need for recursive directory watching.
- The search filter is purely visual — it doesn't hide nodes, just dims them

## Acceptance criteria
1. Open a file in the canvas → edit it in an external editor → save → canvas node updates within 1 second, brief green flash
2. Delete a watched file → node shows red "missing" state with "(file deleted)"
3. App launch with workspace containing 5 file refs → all watchers registered, files show current content
4. Large file (>100KB) → node shows first 15 lines + "Large file" notice
5. Binary file (e.g., .png) → node shows "Binary file — cannot preview"
6. Type in search bar "main" → only nodes with "main" in filename/content stay full opacity
7. Clear search → all nodes return to full opacity
