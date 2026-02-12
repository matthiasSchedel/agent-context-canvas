# Context Canvas — Polish P2: Workspace Directory as Canvas

> **Preface:** Read the full codebase first. The app is functional with file nodes, agent output nodes, and Codex dispatch. This prompt introduces a foundational shift: the workspace directory IS the canvas. Every file in the directory becomes a node.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- tldraw canvas with file nodes (added individually) and agent output nodes
- "Project: ContextCanvas" in toolbar showing a project root
- File watching on individual files
- Agent dispatch to Codex CLI with results captured as nodes

## The core idea

**The project directory IS the canvas.** When the user sets a project root (already shown as "Project: ContextCanvas" in toolbar), all files in that directory are automatically available as nodes. The canvas becomes a live, visual file explorer with spatial arrangement.

This means:
- When an agent creates a file → it appears on the canvas automatically
- When an agent deletes a file → the node disappears
- When an agent edits a file → the node updates (already works)
- Notes/post-its are just `.md` files in a `.canvas/notes/` directory
- Agent output logs are just files in `.canvas/outputs/`

**The filesystem is the API.** Agents don't need MCP or a CLI to manipulate the canvas — they just create files.

## What to build today

### Part 1: Project directory watching

Replace the current "add files one by one" model with directory-level awareness.

**When a project root is set** (via toolbar "Project: X" or Cmd+O to open a directory):

1. Scan the project directory recursively (respecting ignore patterns)
2. Build a file tree in memory (don't create nodes for everything yet — that would flood the canvas)
3. Watch the entire directory tree for changes using a recursive DispatchSource or FSEvents stream
4. When a NEW file is created inside the project:
   - If it's inside `.canvas/notes/` → auto-create a NoteNode on the canvas
   - If it's inside `.canvas/outputs/` → auto-create an AgentOutputNode on the canvas
   - If it's anywhere else → add to the file tree sidebar (see Part 3), but DON'T auto-create a canvas node (user drags from sidebar when they want it on canvas)
5. When a file is DELETED:
   - If it has a corresponding node on canvas → remove the node, save layout
   - If not → just update the file tree sidebar

**Ignore patterns** (hardcoded for now):
```
.git, node_modules, .DS_Store, __pycache__, .next, dist, build, 
.canvas (except .canvas/notes and .canvas/outputs),
*.pyc, *.o, *.class, .env
```

### Part 2: The `.canvas/` directory

Inside the project root, create a `.canvas/` directory that stores all canvas-specific data:

```
project-root/
├── src/
│   └── ...              ← project files (user's code)
├── .canvas/
│   ├── layout.json      ← node positions and canvas state
│   ├── notes/           ← post-it notes as .md files
│   │   ├── welcome.md
│   │   └── todo.md
│   ├── outputs/         ← agent output logs as .md files
│   │   ├── review-a1b2c3.md
│   │   └── explain-d4e5f6.md
│   └── config.json      ← canvas settings (ignore patterns, etc.)
└── .gitignore           ← should include .canvas/ (suggest to user)
```

### layout.json

Stores node positions and visual state. Updated on every node move/add/remove.

```json
{
  "canvasState": {
    "camera": { "x": 0, "y": 0, "z": 1.0 }
  },
  "nodes": {
    "src/main.rs": {
      "x": 100, "y": 200,
      "width": 240,
      "collapsed": false
    },
    ".canvas/notes/todo.md": {
      "x": 400, "y": 100,
      "width": 200
    },
    ".canvas/outputs/review-a1b2c3.md": {
      "x": 600, "y": 200,
      "width": 280
    }
  },
  "arrows": [
    { "from": "src/main.rs", "to": ".canvas/outputs/review-a1b2c3.md", "label": "review" }
  ]
}
```

**Key design:** Node IDs are relative file paths from the project root. This means:
- Moving the project folder doesn't break layout
- Git-friendly (relative paths work across machines)
- File renames naturally orphan the old layout entry (cleaned up on save)

### Part 3: File tree sidebar

Add a collapsible **file tree sidebar** on the LEFT side of the canvas (not the right — that's the agent panel):

```
┌──────────────────┐
│ 📁 ContextCanvas  │  ← project name
│ ▼ src/            │
│   ▼ routes/       │
│     users.rs      │
│     orders.rs     │
│   main.rs     ●   │  ← ● means "on canvas"
│ ▼ .canvas/        │
│   ▼ notes/        │
│     todo.md   ●   │
│   ▼ outputs/      │
│     review... ●   │
│ Cargo.toml        │
│ Dockerfile        │
└──────────────────┘
```

**Behavior:**
- Toggle with **Cmd+1** or a toolbar button (use `sidebar.left` SF Symbol)
- Shows the full project file tree (filtered by ignore patterns)
- Files that are already on the canvas show a "●" indicator
- **Click a file** → if on canvas, pan to it. If not on canvas, create a FileNode at canvas center.
- **Drag a file from sidebar onto canvas** → create FileNode at drop position
- **Right-click a file** → "Open in Editor" / "Add to Canvas" / "Copy Path"
- The sidebar is a native SwiftUI `List` with `OutlineGroup` for tree structure — not HTML

### Part 4: Notes as files

Reimplement NoteNodes (the yellow sticky notes from earlier) as `.canvas/notes/*.md` files:

**Creating a note:**
- Double-click empty canvas → creates a new file `.canvas/notes/{uuid-short}.md` with placeholder content "New note"
- NoteNode appears at click position
- Inline editing on the canvas writes to the file (debounced, 500ms)

**Note file format:**
```markdown
---
title: My Todo
color: yellow
---
Remember to add error handling to the API routes
```

The YAML front matter stores display properties. The body is the note content. If no front matter, defaults apply (title = filename, color = yellow).

**Colors:** Notes support a small palette: yellow (#FFF9C4), blue (#BBDEFB), green (#C8E6C9), pink (#F8BBD0), white. Set via right-click → "Color" submenu.

**Why this matters:** Agents can create notes by writing .md files to `.canvas/notes/`. No special API needed. An agent could write:
```bash
echo "---\ntitle: Bug Found\ncolor: pink\n---\nThe auth middleware has a race condition" > .canvas/notes/bug-auth.md
```
And a pink note appears on the canvas automatically.

### Part 5: Agent outputs as files

Reimplement AgentOutputNodes as `.canvas/outputs/*.md` files:

**After an agent task completes:**
1. Write the output to `.canvas/outputs/{agentType}-{taskId-short}.md`:
   ```markdown
   ---
   task: "Review main.rs for bugs"
   agent: reviewer
   timestamp: 2025-02-10T22:53:00Z
   status: complete
   exit_code: 0
   input_files:
     - src/main.rs
   ---
   
   The code looks good overall. Two issues found:
   
   1. Line 42: unchecked unwrap on user input...
   2. Line 67: potential integer overflow...
   ```
2. The file watcher detects the new file in `.canvas/outputs/` → creates an AgentOutputNode on the canvas
3. Auto-position: to the right of the input files, connected with arrows
4. The arrows are stored in `layout.json`

**Why this matters:** Agent outputs are now persistent files, not ephemeral canvas objects. They survive app restarts. They can be git-committed. Other agents can read them as context. And an agent that creates a file in `.canvas/outputs/` automatically gets a canvas node.

### Part 6: Agent creates files → canvas updates

This is the keystone behavior. When Codex creates any file inside the project directory during a task:

1. FSEvents detects the new file
2. If it's in `.canvas/notes/` → NoteNode auto-created
3. If it's in `.canvas/outputs/` → AgentOutputNode auto-created
4. If it's anywhere else (e.g., agent creates `src/utils/helpers.rs`) → the file tree sidebar updates with a brief highlight on the new file. The file is NOT auto-added to the canvas (too noisy) but the sidebar makes it immediately discoverable.
5. For files explicitly in the agent's `--files` context that get modified → the existing FileNode updates (already works)

**Special case: CSV files.** If an agent creates a `.csv` file anywhere in the project:
- If the file is added to the canvas (via sidebar click or auto-add), show a simple table preview:
  - First 10 rows
  - Columns auto-sized
  - Header row in bold
  - "... +N more rows" footer
- This enables the workflow: agent does research → creates results.csv → user clicks it in sidebar → table appears on canvas

## Migration from current approach

The current app adds files individually and stores workspace state in `~/Library/Application Support/ContextCanvas/`. Migrate to the new model:

1. When the user opens a project directory, create `.canvas/` if it doesn't exist
2. Migrate any existing workspace data from Application Support to `.canvas/layout.json`
3. Existing file nodes → entries in layout.json keyed by relative path
4. If no project is open, the app should prompt to open one (or create a new project directory)

## Constraints
- **New/modified lines: under 400** (this is the biggest polish prompt — it's foundational)
- The file tree sidebar is native SwiftUI, not HTML
- layout.json saves are debounced (1 second)
- Directory scanning is async — don't block UI on large projects
- Don't auto-create canvas nodes for every file in the project — only for `.canvas/notes/` and `.canvas/outputs/`
- CSV preview is read-only (no editing)
- The `.canvas/` directory should be suggested for `.gitignore` (show a one-time hint if `.gitignore` exists but doesn't include `.canvas/`)
- No new Swift packages

## Acceptance criteria
1. Open a project directory → file tree sidebar shows project structure
2. Click file in sidebar → FileNode created on canvas (or pans to existing)
3. Drag file from sidebar to canvas → FileNode at drop position
4. Files on canvas show ● indicator in sidebar
5. Cmd+1 toggles sidebar visibility
6. Double-click empty canvas → note file created in `.canvas/notes/` → NoteNode appears
7. Edit note on canvas → `.canvas/notes/{name}.md` updates on disk
8. Agent runs and creates a new file → sidebar highlights it
9. Agent output written to `.canvas/outputs/` → AgentOutputNode auto-appears on canvas
10. Agent creates a `.canvas/notes/bug.md` → NoteNode auto-appears on canvas
11. Delete a file on disk → corresponding canvas node disappears
12. Node positions survive app restart (stored in `.canvas/layout.json`)
13. CSV file added to canvas → shows table preview with first 10 rows
14. `.gitignore` hint shown once if `.canvas/` not in gitignore
