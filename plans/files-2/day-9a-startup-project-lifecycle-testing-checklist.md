# Day 9a Testing Checklist

- [ ] 1. Launch app with no previous project and verify startup screen appears with dark background.
  Steps: Clear `currentProject` in UserDefaults (or close project), relaunch app, confirm startup view is shown instead of canvas.
- [ ] 2. Verify Open Project flow loads editor.
  Steps: Click **Open Project**, pick an existing directory, confirm `.canvas/` exists and main editor replaces startup.
- [ ] 3. Verify New Project flow creates directory and canvas structure.
  Steps: Click **New Project**, choose a new folder name/location, confirm folder is created with `.canvas/`, and editor opens.
- [ ] 4. Verify recents persist across relaunch.
  Steps: Open/close app after opening a project, relaunch, confirm project appears in **Recent Projects**.
- [ ] 5. Verify clicking a recent project opens it immediately.
  Steps: On startup screen click a valid recent row, confirm editor opens that project.
- [ ] 6. Verify missing recent project behavior.
  Steps: Delete one recent project folder in Finder, return to startup, confirm row shows `(not found)` in dimmed style; click it and confirm it is removed from recents.
- [ ] 7. Verify switch-project overlay and escape cancel.
  Steps: With a project open press `Cmd+Shift+P`, confirm startup overlay appears; press `Escape`, confirm overlay closes and project remains open.
- [ ] 8. Verify window title format.
  Steps: Open a project and confirm title is `ProjectName — Context Canvas`.
- [ ] 9. Verify menu structure and shortcuts.
  Steps: Confirm File/Edit/View menus exist; check File has Open/New Project, Recent Projects submenu, Close Project, Save; check View has sidebar/agent/canvas/zoom items and shortcuts.
- [ ] 10. Verify running-agent close confirmation.
  Steps: Start an agent task, attempt to close project (`Cmd+W` or File > Close Project), confirm dialog appears with **Wait** and **Close** options.
- [ ] 11. Verify project state restoration.
  Steps: Open multiple file tabs and select one, resize window, toggle sidebar/agent panel visibility, close app, relaunch and reopen same project, confirm active/open tabs, window size, and panel visibility are restored.
- [ ] 12. Verify Enter key opens most recent project from startup.
  Steps: On startup with at least one recent project, press `Enter`, confirm first recent project opens.
