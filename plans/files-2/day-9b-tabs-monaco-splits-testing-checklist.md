# Day 9b Testing Checklist

- [ ] 1. Open project and verify initial tab bar state.
  Steps: Open any project, confirm the main workspace shows a tab bar with a Canvas tab active (`Canvas`).
- [ ] 2. Open file tab from sidebar and verify Monaco appears.
  Steps: Single-click any source file in the sidebar, confirm a file tab opens and syntax highlighting matches file type.
- [ ] 3. Verify dirty dot + auto-save behavior.
  Steps: Edit file content in Monaco, confirm a dot (`●`) appears on the tab while typing, pause for at least 500ms, confirm file saves and dot clears.
- [ ] 4. Verify Cmd+S immediate save.
  Steps: Edit a file and immediately press `Cmd+S`, confirm content is written and dirty dot clears immediately.
- [ ] 5. Verify Cmd+W closes active file tab but keeps canvas.
  Steps: Open at least one file tab, select it, press `Cmd+W`, confirm only that tab closes and Canvas tab remains.
- [ ] 6. Verify split right from tab context menu.
  Steps: Right-click a tab and choose **Split Right**, confirm workspace shows two side-by-side panes with their own tab bars.
- [ ] 7. Verify split divider resizing.
  Steps: Drag the divider between panes left/right (or up/down for split down), confirm pane sizes update smoothly.
- [ ] 8. Verify pane collapse when last tab closes.
  Steps: In secondary split pane, close all tabs there, confirm split collapses back to one pane.
- [ ] 9. Verify new agent chat and response.
  Steps: Press `Cmd+Shift+A`, type a prompt in the agent tab, click Send, confirm status becomes running then an agent response message appears.
- [ ] 10. Verify follow-up messages use prior history.
  Steps: In same agent tab, send a follow-up referencing prior response, confirm agent continues contextually (not as a fresh chat).
- [ ] 11. Verify line reference links open file at line.
  Steps: In an agent response containing `line 42` (or similar), click the generated "Open ... line ..." link, confirm file tab opens/focuses and cursor jumps to that line.
- [ ] 12. Verify context bar in agent tab.
  Steps: In agent tab footer, confirm `Context:` list is visible; click **+ Add Files**, add project files, verify they appear in context list.
- [ ] 13. Verify conversation restore after tab close.
  Steps: Close an agent tab, click `+` in tab bar and reopen the same conversation from the history/reopen list, confirm prior messages are restored.
- [ ] 14. Verify no auto-generated arrows on canvas.
  Steps: Run agent tasks and create outputs/tasks, confirm no new arrows are automatically added between nodes unless you draw them manually.
- [ ] 15. Verify Ctrl+Tab tab cycling.
  Steps: Open multiple tabs in one pane and press `Ctrl+Tab` repeatedly, confirm focus cycles through tabs.
