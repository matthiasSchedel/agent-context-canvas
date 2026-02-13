# Day 9c Line Comments Testing Checklist

- [ ] 1. Add a single-line user comment from Monaco context menu.
  Steps: Open a file tab, right-click line 42, choose `Add Comment`, type text, press Enter; verify inline thread appears and a gutter marker is shown on line 42.
- [ ] 2. Add a comment using keyboard shortcut.
  Steps: Place cursor on a line in Monaco, press `Cmd+Shift+M`, enter comment text, submit; verify behavior matches context-menu flow.
- [ ] 3. Add a range comment.
  Steps: Select lines 67-70, create a comment, submit; verify comment stores `line=67`, `endLine=70`, and renders range marker/thread correctly.
- [ ] 4. Verify comment JSON file naming and location.
  Steps: After creating comments on `src/routes/users.rs`, confirm file `.canvas/comments/src--routes--users.rs.json` exists and includes expected payload shape.
- [ ] 5. Verify thread display metadata.
  Steps: Expand a comment thread; confirm author label, timestamp, and content are visible and stable after collapsing/reopening.
- [ ] 6. Verify user vs agent marker styling.
  Steps: Create one user comment and one agent comment on different lines; verify distinct glyph/icon styling and unresolved marker color differences.
- [ ] 7. Toggle thread visibility from gutter marker.
  Steps: Click the same gutter marker repeatedly; verify the thread consistently expands/collapses without duplicate widgets.
- [ ] 8. Add a reply and persist it.
  Steps: Click `Reply`, type response, submit; verify reply appears immediately and is saved in `replies[]` in the comment JSON file.
- [ ] 9. Resolve a comment and verify collapsed resolved state.
  Steps: Click `Resolve ✓`; verify thread dims, collapses to resolved summary row, and remains in file data instead of being deleted.
- [ ] 10. Re-open resolved comment thread.
  Steps: Click the resolved row; verify full thread expands and remains marked resolved.
- [ ] 11. Agent output line parsing auto-creates comments.
  Steps: In agent chat, send a prompt that returns lines like `Line 42: ...` and `Lines 67-70: ...`; verify comments are created on referenced lines.
- [ ] 12. `file:line` agent references auto-attach to the correct file.
  Steps: Produce agent text containing `src/main.rs:42: ...`; verify comment is created under `src/main.rs` comment file.
- [ ] 13. Existing comments are included in agent context.
  Steps: Add several comments, dispatch an agent task, inspect generated context artifacts; verify `_comments.md` includes file sections, line numbers, author, and resolved state.
- [ ] 14. Agent-created comment files are picked up by file watcher.
  Steps: Manually write/update `.canvas/comments/<file>.json` while app is running; verify Monaco updates without restart.
- [ ] 15. File tab shows both user and agent comments after reopen.
  Steps: Close and reopen a file tab with mixed comments; verify all threads rehydrate and render with correct styling/state.
- [ ] 16. Canvas FileNode comment badge shows unresolved count.
  Steps: Create 3 unresolved comments and 1 resolved comment for a file; verify badge displays `💬 3`.
- [ ] 17. Clicking canvas badge opens first unresolved comment.
  Steps: Click a FileNode comment badge; verify file tab opens/focuses and first unresolved thread is expanded.
- [ ] 18. Sidebar comments section aggregates unresolved comments.
  Steps: Expand sidebar `Comments`; verify unresolved total and grouped list by file are accurate.
- [ ] 19. Sidebar comment jump opens correct file and line.
  Steps: Click a sidebar comment entry; verify target file opens and editor scrolls to the exact line.
- [ ] 20. Robustness: malformed comment JSON does not crash editor.
  Steps: Temporarily write invalid JSON in a comment file; verify app remains responsive, surfaces failure safely, and recovers after JSON is fixed.
