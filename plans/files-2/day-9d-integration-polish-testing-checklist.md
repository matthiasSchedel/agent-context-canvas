# Day 9d Integration Polish Testing Checklist

- [ ] 1. Core flow: open project and edit file.
  Steps: Open a project, click a sidebar file, edit content in Monaco, wait for autosave; verify persisted file content on disk.
- [ ] 2. Canvas file node double-click opens editor tab.
  Steps: On canvas, double-click a FileNode; verify file tab opens (or focuses existing tab).
- [ ] 3. Canvas file node single-click still selects node.
  Steps: Single-click FileNode used for dispatch selection; verify selection behavior remains unchanged.
- [ ] 4. Agent chat line references are clickable.
  Steps: Produce agent output with `line 42` and click link; verify file opens at line 42.
- [ ] 5. Agent chat `path/to/file.rs:42` references are clickable.
  Steps: Click a file:line link in chat; verify correct file opens at the referenced line.
- [ ] 6. Sidebar/task/comment file references open in editor.
  Steps: Click file references from sidebar comments/task brief; verify navigation opens/focuses expected file.
- [ ] 7. Apply Fix appears for unambiguous suggestion.
  Steps: Ask agent to return `Replace line N in file` with code block; verify `Apply` button appears.
- [ ] 8. Apply Fix updates file content correctly.
  Steps: Click `Apply`, inspect Monaco content and disk file; verify specified line/range replaced exactly by code block text.
- [ ] 9. Ambiguous fix suggestions do not show Apply.
  Steps: Generate vague code block response (no clear line/file), verify only `Copy` appears.
- [ ] 10. Agent context chips can remove files.
  Steps: In agent tab context bar, click `×` on a chip; verify file is removed from context immediately.
- [ ] 11. Add context file from picker.
  Steps: Click `+ Add`, choose files, verify each appears as a context chip.
- [ ] 12. Drag sidebar file into agent context.
  Steps: Drag file row from sidebar into agent tab context bar; verify chip is added.
- [ ] 13. Drag FileNode from canvas into agent tab.
  Steps: Drag a canvas FileNode to agent context area; verify file is added to context.
- [ ] 14. Sidebar `Open Files` section lists active file tabs.
  Steps: Open several files, inspect sidebar top section; verify list matches open tabs and focuses tab when clicked.
- [ ] 15. Sidebar modified indicator matches tab dirty indicator.
  Steps: Edit open file; verify sidebar row indicator appears while dirty and clears after save.
- [ ] 16. Sidebar context menu `Open in Editor` works.
  Steps: Right-click file row, choose `Open in Editor`; verify file opens/focuses.
- [ ] 17. Sidebar context menu `Show on Canvas` works.
  Steps: Right-click file row, choose `Show on Canvas`; verify app pans to existing node or creates + pans.
- [ ] 18. Sidebar context menu `Chat About This File` works.
  Steps: Right-click file row, choose `Chat About This File`; verify new agent tab opens with file preloaded in context.
- [ ] 19. Shortcut check: `Cmd+W` closes active tab.
  Steps: Open multiple tabs and press `Cmd+W`; verify active non-canvas tab closes.
- [ ] 20. Shortcut check: `Cmd+Shift+A` opens new agent chat.
  Steps: Press shortcut from file tab and canvas tab; verify new agent tab opens in each case.
- [ ] 21. Shortcut check: `Cmd+1` toggles sidebar.
  Steps: Press `Cmd+1` repeatedly; verify sidebar visibility toggles reliably.
- [ ] 22. Shortcut check: `Cmd+2` focuses canvas tab.
  Steps: From another tab, press `Cmd+2`; verify canvas tab becomes active.
- [ ] 23. Shortcut check: split shortcuts.
  Steps: Press `Cmd+\` and `Cmd+Shift+\`; verify split right and split down behaviors.
- [ ] 24. Shortcut check: tab cycling.
  Steps: Open 3+ tabs, use `Ctrl+Tab` and `Ctrl+Shift+Tab`; verify forward/backward cycling.
- [ ] 25. Shortcut check: quick open.
  Steps: Press `Cmd+P`, type query, press Enter; verify selected file opens; press Escape to dismiss.
- [ ] 26. Quick open performance with large tree.
  Steps: Use a project with 500+ files, type several queries; verify result refresh feels <200ms and remains responsive.
- [ ] 27. Settings panel opens via `Cmd+,`.
  Steps: Press `Cmd+,`; verify settings sheet opens with grouped sections and editable controls.
- [ ] 28. Monaco settings apply live.
  Steps: Change font size/tab size/word wrap/minimap/theme in settings; verify open Monaco tabs update without restart.
- [ ] 29. Ignore patterns update project tree.
  Steps: Add/remove ignore patterns in settings, verify sidebar tree refreshes and hidden files update accordingly.
- [ ] 30. Monaco CDN failure fallback.
  Steps: Simulate offline first-load Monaco failure, open file tab; verify fallback message with `Retry` appears and retry recovers when network returns.
- [ ] 31. File deleted while tab is open.
  Steps: Open file tab, delete file externally, return to tab; verify deleted-state message, editing disabled, and recovery action path works.
- [ ] 32. Agent hang timeout behavior.
  Steps: Run long/no-output agent command, wait timeout threshold; verify stuck/cancel guidance is surfaced and chat remains usable.
- [ ] 33. Large file behavior.
  Steps: Open file >1MB; verify warning banner shows and expensive Monaco features are disabled per policy.
- [ ] 34. Many tabs behavior.
  Steps: Open >15 tabs; verify overflow UI appears and tabs remain accessible/focusable.
- [ ] 35. Stability sanity check after heavy usage.
  Steps: Open 10+ tabs, switch rapidly, run chats, open/close quick open repeatedly for 2-3 minutes; verify no crashes and no major UI lag.
