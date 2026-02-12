# Context Canvas — Day 7: Integration Testing + Ship

> **Preface:** Read the full codebase first. The previous days' prompts have been completed. Build on what exists — don't restructure or rewrite working code unless you find a bug. Today is about robustness, NOT new features.

---

You are finalizing "Context Canvas" for first release. The full feature set is built. Today is about making it reliable and shippable.

## What exists already
- Complete app: canvas with 4 node types, file watching, arrows, persistence
- Codex CLI integration with interactive terminal
- Quick actions, task history, keyboard shortcuts, search/filter
- Visual polish: selection glow, agent badges, node counts

## What to build today

Robustness, error handling, and the handful of missing pieces that would make a first user session frustrating without them.

## Error handling sweep

Go through every interaction and add graceful error handling:

1. **File operations:**
   - File read fails (permissions) → show error in node body: "Cannot read: permission denied"
   - File path contains special characters → ensure proper escaping in Codex command
   - Workspace directory doesn't exist → create it on first launch

2. **Codex CLI:**
   - `codex` command not found → show clear message in terminal: "Codex CLI not found. Install it with: npm install -g @anthropic/codex"
   - Codex crashes mid-task → status bar shows "Failed" + terminal shows the error
   - User cancels mid-task (Ctrl+C in terminal) → status → "Cancelled", no output node created

3. **Bridge:**
   - If canvas.html fails to load (no internet for CDN) → show a native Swift error view with "Cannot load canvas. Check your internet connection." 
   - JS bridge message has unexpected format → log warning, don't crash
   - Bundle a fallback: download tldraw assets on first successful load and cache them in Application Support. On subsequent launches, load from cache if CDN fails.

4. **Workspace:**
   - Corrupt workspace JSON → start fresh with empty canvas, log warning. Move corrupt file to `.backup`
   - Workspace refers to files that no longer exist → nodes show "missing" state (already handled by Day 4, verify it works)

## Onboarding experience

On first launch (no workspace exists), show a brief welcome state:

1. Create 3 pre-placed NoteNodes on the canvas:
   - "👋 Welcome to Context Canvas" (center) — explains the core loop in 2 sentences
   - "Drop files here" (left) — "Drag files from Finder or click Add File in the toolbar"  
   - "Select → Dispatch" (right) — "Select nodes, write a task, press Cmd+Enter to send to Codex"
2. These are regular NoteNodes the user can delete
3. Set a `hasSeenOnboarding: true` flag in UserDefaults so they only appear once

## Performance check

- Test with 30+ nodes on canvas — should still be smooth
- If file watcher count exceeds 50, log a warning (macOS has per-process limits but they're high ~10K)
- Debounce file change events: if the same file fires multiple events within 200ms, only process the last one
- Large workspace JSON (>1MB): warn in console but still save/load

## Final keyboard shortcut: Cmd+N
- Creates a new empty workspace (prompts to save current if unsaved)
- Save current workspace: Cmd+S (should already work via persistence, but make it explicit)
- Open workspace: Cmd+O → open panel for .contextcanvas JSON files

## Package as distributable
- Set the app icon (create a simple one: a canvas frame with 3 overlapping colored squares)
- Set the bundle identifier: com.contextcanvas.app
- Product name: "Context Canvas"
- Create a DMG or just document how to build from Xcode for now
- Add a README.md with:
  - One-paragraph description
  - Screenshot placeholder
  - Prerequisites: macOS 14+, Codex CLI installed
  - Build instructions: "Open in Xcode, Cmd+R"
  - Keyboard shortcuts list

## Constraints
- **New/modified lines today: under 200** — this is mostly testing and fixing, not new features
- Don't add features today. If you find something that "would be nice," add it to a TODO.md instead.
- Focus on: does every happy path work? Does every error path not crash?

## Acceptance criteria

### Happy path (do each of these end-to-end):
1. Fresh launch (no workspace) → see welcome notes → delete them → they don't come back
2. Drop 5 files onto canvas → arrange them → draw arrows between related files → quit → relaunch → everything restored exactly
3. Select 3 files → click "Review" → Codex runs → interact with it in terminal → output node appears with review feedback → file nodes update if Codex made changes
4. Edit a file externally → canvas updates within 1s → green flash
5. Delete a watched file → node shows missing state → right-click "Relink" → pick new file → node recovers
6. Search "test" → only matching nodes stay bright → clear search → all nodes visible
7. Cmd+E opens/closes agent panel → Cmd+/ shows shortcuts → Cmd+Enter runs task

### Error paths (verify each doesn't crash):
8. Drop a 200MB binary file → "Binary file" or "Large file" shown, app doesn't freeze
9. Paste empty clipboard → nothing happens (no empty snippet created)
10. Run task with Codex not installed → clear error message in terminal
11. Kill Codex mid-task → status shows "Failed", app remains functional
12. Corrupt the workspace JSON manually → app launches with empty canvas + .backup file created
13. Run task with no nodes selected → Codex runs with no file context (general task)

### Ship gate
- All 13 checks pass
- No Xcode build warnings
- App cold-launches in under 2 seconds
- README.md exists with build instructions
