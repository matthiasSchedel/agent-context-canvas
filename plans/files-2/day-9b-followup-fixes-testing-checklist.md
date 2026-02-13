# Day 9b Follow-up Fixes Testing Checklist

- [ ] 1. Arrows are fully disabled/removed.
  Steps: Open canvas with existing data that previously had arrows and confirm arrows do not render; create/run tasks and confirm no arrows appear.
- [ ] 2. New file creation from tab-bar plus menu works.
  Steps: Click `+` in a pane tab bar, choose `New File...`, create a file inside the project, confirm file appears in sidebar and opens in a file tab.
- [ ] 3. Split does not duplicate active tab by default.
  Steps: Open a file tab, run `Split Right` or `Split Down`, confirm original pane does not keep a duplicate of the same tab.
- [ ] 4. Agent chat shows runtime feedback and always returns a visible completion/failure message.
  Steps: Send a chat prompt, confirm `Running command...` message appears quickly plus running indicator, then confirm it transitions to final response (or failure/timeout message).
- [ ] 5. Toolbar folder picker is hidden.
  Steps: Confirm there is no "Add file/folder" toolbar button that opens folder/file picker.
- [ ] 6. Drag-and-drop tabs between panes works.
  Steps: Split into two panes, drag a non-canvas tab from right pane tab bar to left pane tab bar, confirm tab moves and focuses in destination pane.
- [ ] 7. Node boxes expand to double width for long lines.
  Steps: Open/create content with long single lines (file/snippet/agent/task) and confirm node boxes render wider by default.
- [ ] 8. Terminal tab type is available and usable.
  Steps: Open `New Terminal Tab` (shortcut or plus menu), run a shell command, confirm output appears in terminal tab and send input works.
- [ ] 9. Bridge update spam is eliminated and SwiftUI publish warnings are gone or significantly reduced.
  Steps: Run the app, open project/canvas, move/select nodes for ~30-60s, confirm console no longer floods with repeated `Publishing changes from within view updates is not allowed` lines.
- [ ] 10. Expected platform-only logs are non-blocking.
  Steps: If `RBSServiceErrorDomain ... runningboard.assertions.webkit` or `NSViewBridgeErrorCanceled` appears occasionally, confirm app remains responsive and features above still pass; treat these as environment noise unless behavior breaks.
- [ ] 11. Manually created files open from the file tree.
  Steps: Create a file outside the app inside project root, wait for tree refresh, click the file row, and confirm it opens in an editor tab.
- [ ] 12. Terminal tab opens reliably from menu/shortcut.
  Steps: Use `New Terminal Tab` (Cmd+Shift+T) and confirm a `Terminal` tab appears in the active pane every time.
- [ ] 13. Terminal no longer requires a separate command text field.
  Steps: In terminal tab or bottom terminal, click terminal output area, type a command directly, press Enter, and confirm command executes.
- [ ] 14. Canvas can be revisited reliably after opening files.
  Steps: Open multiple file/agent tabs, return to `Canvas` tab repeatedly, and confirm canvas renders consistently (no blank/frozen pane).
- [ ] 15. Agent tab running indicator clears when execution completes.
  Steps: Send an agent message, wait for completion, and confirm tab title/status changes from `Running...` to `✓` or `Failed`.
- [ ] 16. New file creation auto-opens the file.
  Steps: Use `New File...` from tab plus menu or folder context menu and confirm newly created file opens immediately in a tab.
- [ ] 17. Bottom terminal toggle and sidebar shortcut match requested keys.
  Steps: Press Cmd+J to toggle bottom terminal visibility; press Cmd+B to toggle file explorer/sidebar.
- [ ] 18. Agent input has terminal-style command entry.
  Steps: Open an agent tab, confirm the input is monospaced with prompt-style styling, and send with Enter or Send button.
- [ ] 19. Cmd+Enter submits commands in agent chat and terminal.
  Steps: In agent chat, type a prompt and press Cmd+Enter; in terminal area, type a command and press Cmd+Enter; confirm both submit.
- [ ] 20. Bottom terminal is only under workspace pane (not under file explorer).
  Steps: Show sidebar and bottom terminal together, confirm terminal starts at the right edge of sidebar and does not render beneath sidebar width.
- [ ] 21. Agent command area shows submitted/selected file counts.
  Steps: Select files on canvas, open agent tab, confirm line under command bar shows total submitting files and a breakdown for pinned vs canvas-selected files.
