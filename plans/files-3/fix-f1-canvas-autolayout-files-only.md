# Context Canvas — Fix F1: Canvas Auto-Layout + Files-Only Canvas

> **Preface:** Read the full codebase first. The app has accumulated features but the core experience is broken. This prompt fixes the canvas so it's useful on project load, and simplifies it to show files only — no task nodes, no agent output nodes, no clutter.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps to verify.

---

## Problems to fix

1. Canvas is empty when opening a project — user sees nothing
2. Canvas has too many node types (files, tasks, agent outputs, notes) creating visual noise
3. No sensible auto-layout — nodes placed randomly or not at all
4. Canvas selection doesn't feed into agent context

## Decisions (follow these strictly)

### Files only on the canvas

The canvas shows **files and only files**. Remove from the canvas:
- ❌ AgentOutputNode — agent results go to the right sidebar (Fix F2)
- ❌ TaskNode — tasks go to the right sidebar (Fix F2)  
- ❌ NoteNode — notes are just .md files, shown as regular file nodes

Keep:
- ✅ FileNode — any file in the project
- ✅ tldraw native tools (arrows, shapes, freehand, text) — for user annotations
- ✅ User-drawn connections between files

Every file is represented the same way. A `.md` file, a `.rs` file, a `.csv` file — they're all FileNodes with content preview. The canvas is a **spatial file explorer**, nothing more.

### Auto-populate canvas on project load

When a project is opened:

1. **If `.canvas/layout.json` exists with node positions:** Restore saved layout. Done.

2. **If no layout exists (first open):** Auto-populate with a smart layout:

#### Smart initial layout algorithm

```
Step 1: Collect files
  - Scan project directory (respecting ignore patterns)
  - Group files by top-level directory
  
Step 2: Filter what goes on canvas
  - Include: files in the top 2 directory levels
  - Include: all files in directories with ≤ 20 files
  - Exclude: directories with > 20 files (show as a collapsed folder node instead)
  - Exclude: common non-essential files (LICENSE, .gitignore, etc.)
  - Cap at 30 nodes total (prioritize by: entry points first, then config, then source)

Step 3: Layout by directory
  - Each top-level directory gets a column
  - Within each column, files are stacked vertically with 20px gap
  - Columns are spaced 300px apart
  - Entry point files (main.*, index.*, app.*) placed at the top of their column
  
Step 4: Directory labels
  - Above each column, place a tldraw text shape with the directory name
  - Style: bold, slightly larger, acts as a visual header
```

#### Example layout for a Rust project:

```
    src/                    tests/              config/
   ┌──────────┐           ┌──────────┐        ┌──────────┐
   │ main.rs  │           │ test_    │        │ Cargo.   │
   │          │           │ api.rs   │        │ toml     │
   └──────────┘           └──────────┘        └──────────┘
   ┌──────────┐           ┌──────────┐        ┌──────────┐
   │ lib.rs   │           │ test_    │        │ .env.    │
   │          │           │ utils.rs │        │ example  │
   └──────────┘           └──────────┘        └──────────┘
   ┌──────────┐
   │ utils.rs │
   │          │
   └──────────┘
```

#### File priority for the 30-node cap

When there are more than 30 files, prioritize:
1. Entry points: `main.*`, `index.*`, `app.*`, `server.*`
2. Config: `Cargo.toml`, `package.json`, `Dockerfile`, `docker-compose.*`
3. README, CHANGELOG
4. Source files by directory breadth (files in dirs with fewer files first — they're more likely to be important)
5. Alphabetical as tiebreaker

Files not on the canvas are still accessible via sidebar — the canvas shows the most important ones.

### Folder nodes for large directories

If a directory has > 20 files, represent it as a **collapsed folder node** instead of individual files:

```
┌──────────────────────────┐
│ 📁 src/components · 47 files │
│ Click to expand in sidebar   │
└──────────────────────────┘
```

Clicking it doesn't expand on canvas — it opens the sidebar and scrolls to that directory. Keep the canvas clean.

## Fix canvas selection → agent context

This is currently broken ("0 pinned + 0 selected on canvas"). Fix it:

### Selection detection

When the user selects shapes on the tldraw canvas, detect which are FileNodes and send their file paths to Swift:

```javascript
editor.on('change', () => {
    const selectedShapes = editor.getSelectedShapes();
    const selectedFiles = selectedShapes
        .filter(s => s.type === 'file-node')
        .map(s => s.props.filePath);
    
    bridge.send({
        type: 'canvasSelectionChanged',
        files: selectedFiles
    });
});
```

In Swift, update the agent context bar:
- "Submitting N files (M pinned + K selected on canvas)"
- **Pinned** = files manually added to context via "+ Add Files"
- **Selected** = files currently selected on the canvas (dynamic — changes as selection changes)
- When dispatching to an agent, include both pinned and selected files

### Pin from canvas

Right-click a FileNode → "Pin to Agent Context" → adds it to the pinned files list. Pinned files show a small 📌 badge on their canvas node.

Unpin: right-click → "Unpin from Context" or click × on the chip in the context bar.

## Fix FileNode content preview

Make FileNodes more useful at a glance:

### Current issues:
- Content might not be loading
- No file type visual differentiation

### Fix:
- On project load / node creation: read first 12 lines of file content
- Show in the node body: monospace, truncated
- File extension badge in header: ".rs", ".md", ".py", ".json"
- Line count in header: "main.rs · 142 lines · .rs"
- Color-code the header by file type:
  - Rust/Go/C: blue-gray (#B0BEC5)
  - JavaScript/TypeScript: yellow (#FFF176)
  - Python: green (#A5D6A7)
  - Markdown: purple (#CE93D8)
  - Config (json/yaml/toml): orange (#FFCC02)
  - Default: neutral gray (#E0E0E0)

### Double-click → edit
Double-click a FileNode → opens the file in a Monaco editor tab (existing behavior, verify it works).

## Persistence

Save canvas state on every change (debounced 1s) to `.canvas/layout.json`:

```json
{
  "version": 1,
  "camera": { "x": 0, "y": 0, "z": 1.0 },
  "nodes": {
    "src/main.rs": { "x": 100, "y": 200 },
    "src/utils.rs": { "x": 100, "y": 460 },
    "Cargo.toml": { "x": 700, "y": 200 }
  },
  "pinnedContext": ["src/main.rs"]
}
```

On project reopen: restore exact positions. No re-layout.

## Remove dead node types

Delete or disable the code for:
- AgentOutputNode shape definition
- TaskNode shape definition
- NoteNode shape definition (notes are just .md FileNodes now)
- Any auto-arrow generation between nodes
- Any "Test Agent Node" buttons

If removing code is risky (might break things), just prevent these types from being created. Don't render them. A `.md` file in `.canvas/notes/` is just a FileNode with markdown preview.

## Constraints
- **Modified lines: under 300**
- Canvas shows files only — no other node types
- Auto-layout only on first open (no saved layout). After that, respect saved positions.
- Selection → context must work reliably. This is the #1 fix.
- File content preview: first 12 lines, truncated. Read from disk, not cached.
- The 30-node cap and priority list keeps the canvas usable for large projects
- No new Swift packages

## Acceptance criteria
1. Open a project with 15 files → canvas shows all files, organized by directory in columns
2. Open a project with 100 files → canvas shows ~30 most important files, rest accessible via sidebar
3. Large directory (>20 files) → shows as a single folder node, not 20 individual nodes
4. Close project → reopen → canvas positions exactly restored
5. Select 3 FileNodes on canvas → context bar shows "3 selected on canvas"
6. Dispatch agent with files selected → agent receives those files as context
7. Pin a file → 📌 badge on canvas node → file stays in context even when deselected
8. Double-click FileNode → opens in Monaco editor tab
9. FileNodes show: filename, line count, extension badge, colored header, 12-line preview
10. No AgentOutputNodes, TaskNodes, or NoteNodes visible on canvas
11. No auto-generated arrows anywhere
12. `.md` files show as regular FileNodes with markdown content preview
