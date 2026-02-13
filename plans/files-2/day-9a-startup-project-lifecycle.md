# Context Canvas — Day 9a: Startup Screen + Project Lifecycle

> **Preface:** Read the full codebase first. Days 1-8 have been completed. This prompt pivots the app from "canvas-only" to "project-based editor with canvas." The startup screen is the first thing users see — it sets the tone.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- tldraw canvas in WKWebView with file nodes, agent output nodes
- Codex CLI dispatch with terminal
- Basic toolbar and agent panel

## The pivot

The app is becoming a **project-based spatial code editor**. Every session starts by opening a project (directory). The canvas is one view into the project, alongside file editors and agent chats. This prompt establishes the project lifecycle: launch → pick project → work → close/switch.

## Part 1: Startup screen

When the app launches with no active project (or on Cmd+Shift+P "Switch Project"), show a startup screen instead of the canvas.

### Visual design

Dark background (#1E1E1E), centered content, minimal and clean. Inspired by Cursor/VS Code welcome screens but simpler.

```
┌──────────────────────────────────────────────────────┐
│                                                        │
│                    [App Icon]                           │
│                  Context Canvas                        │
│                                                        │
│     ┌─────────────────┐  ┌─────────────────┐          │
│     │  📁              │  │  📂              │          │
│     │  Open Project    │  │  New Project     │          │
│     └─────────────────┘  └─────────────────┘          │
│                                                        │
│     Recent Projects                        View All   │
│                                                        │
│     application-genie     ~/Repos/pocs/app-genie      │
│     mable-tracking        ~/Repos/mable                │
│     context-canvas        ~/Repos/pocs/context-canvas  │
│     rust-playground       ~/Repos/playground           │
│     shopify-webhooks      ~/Repos/mable/webhooks       │
│                                                        │
│                                                        │
│                                            v0.1.0      │
└──────────────────────────────────────────────────────┘
```

### Implementation

This is a **native SwiftUI view**, not a WebView. It replaces the canvas when no project is open.

```swift
struct StartupView: View {
    @State var recentProjects: [RecentProject]
    var onOpenProject: (URL) -> Void
    var onNewProject: (URL) -> Void
    
    var body: some View {
        // Dark background, centered layout
        // Two action cards: Open Project, New Project
        // Recent projects list
    }
}

struct RecentProject: Codable {
    var name: String
    var path: String
    var lastOpened: Date
    var nodeCount: Int?  // optional, shows canvas size
}
```

### "Open Project" button
- Opens NSOpenPanel configured for directories only (`canChooseDirectories: true, canChooseFiles: false`)
- Once selected, creates `.canvas/` directory if it doesn't exist
- Transitions to the main editor view
- Adds to recent projects list

### "New Project" button
- Opens NSSavePanel to create a new directory
- Creates the directory + `.canvas/` inside it
- Opens an empty canvas
- Adds to recent projects

### Recent projects list
- Stored in UserDefaults as JSON array of `RecentProject`
- Shows last 10 projects, sorted by lastOpened descending
- Each row: project name (directory name) + abbreviated path
- Click a row → opens that project (if directory still exists)
- If directory is missing → show in dimmed text with "(not found)", remove on click
- "View All" → scrollable list in a sheet showing all projects with search
- Right-click a project → "Remove from Recent" / "Open in Finder"

### Keyboard shortcuts on startup screen
- **Enter** → opens the first (most recent) project
- **Cmd+O** → same as "Open Project" button
- **Cmd+N** → same as "New Project" button
- **↑/↓ arrows** → navigate recent projects list
- **Type to search** → filters recent projects by name

## Part 2: Project lifecycle

### Opening a project
1. Store the project path in UserDefaults as `currentProject`
2. Create `.canvas/` if missing
3. Scan directory for files (async, with ignore patterns)
4. Load `.canvas/layout.json` for saved canvas state
5. Transition from StartupView to main EditorView
6. Update `lastOpened` in recent projects

### Closing a project
- **Cmd+W** with no file tabs open → closes the project, returns to startup screen
- **Cmd+Shift+P** → "Switch Project" → shows startup screen overlaid (project stays loaded underneath for quick cancel with Escape)
- Auto-save canvas state to `.canvas/layout.json` before closing
- If agents are running, show confirmation: "An agent is still running. Close anyway? [Wait] [Close]"

### Switching projects
- From the menu bar: File → Open Project, File → Recent Projects → (submenu)
- Or Cmd+Shift+P for the startup overlay
- Current project saves state, new project loads
- Only one project open at a time (keep it simple)

### Project state persistence
Save to `.canvas/project.json`:
```json
{
  "lastOpenedFiles": ["src/main.rs", "src/utils.rs"],
  "lastActiveTab": "canvas",
  "windowFrame": { "x": 100, "y": 100, "width": 1200, "height": 800 },
  "sidebarWidth": 220,
  "agentPanelWidth": 350,
  "agentPanelVisible": true
}
```

On reopen, restore: which file tabs were open, which tab was active, window size and position, panel states.

## Part 3: Window title

Update the window title bar to show:
```
ProjectName — Context Canvas
```

When a file tab is active:
```
main.rs — ProjectName — Context Canvas
```

Use SwiftUI's `.navigationTitle()` or `NSWindow.title` directly.

## Part 4: Menu bar structure

Set up a proper menu bar:

```
Context Canvas
├── About Context Canvas
├── Settings... (Cmd+,)
├── ──────
├── Quit (Cmd+Q)

File
├── Open Project... (Cmd+O)
├── New Project... (Cmd+N)
├── Recent Projects →
│   ├── project-1
│   ├── project-2
│   └── Clear Recent
├── Close Project (Cmd+Shift+W)
├── ──────
├── Save (Cmd+S)

Edit
├── Undo (Cmd+Z)
├── Redo (Cmd+Shift+Z)
├── ──────
├── Cut/Copy/Paste/Select All

View
├── Toggle Sidebar (Cmd+1)
├── Toggle Agent Panel (Cmd+E)
├── Toggle Canvas (Cmd+2)
├── ──────
├── Zoom In/Out/Reset
```

## Constraints
- **New/modified lines: under 350**
- Startup screen is native SwiftUI — not a WebView
- Recent projects stored in UserDefaults (not a file — it's app-level, not project-level)
- Only one project open at a time
- Project state saved to `.canvas/project.json` inside the project directory
- Don't build the tab system yet (that's Day 9b) — just the startup and project lifecycle
- No new Swift packages

## Acceptance criteria
1. Launch app with no previous project → startup screen appears with dark theme
2. Click "Open Project" → directory picker → canvas loads → startup disappears
3. Click "New Project" → save panel → new directory created with `.canvas/` → empty canvas
4. Close app → relaunch → startup shows the project in "Recent Projects"
5. Click recent project → opens immediately
6. Recent project directory deleted → shows "(not found)" in dimmed text
7. Cmd+Shift+P while working → startup overlays → Escape to cancel → back to project
8. Window title shows "ProjectName — Context Canvas"
9. Menu bar has File, Edit, View menus with correct shortcuts
10. Agent running + close project → confirmation dialog appears
11. Project state restored on reopen: window size, panel visibility
12. Enter key on startup → opens most recent project
