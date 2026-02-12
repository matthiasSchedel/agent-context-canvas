# Context Canvas

Context Canvas is a native macOS app for agent-driven software workflows.
It combines a visual canvas, a live project file tree, and task files so that
planning, execution, and outputs all stay in your repository as normal files.

## Highlights

- Native macOS toolbar with SF Symbols, grouped actions, and tooltips.
- Workspace directory as source of truth:
  - Project files live in your repo.
  - Canvas artifacts live in `.canvas/`.
- Left file tree sidebar (`Cmd+1`) with:
  - click-to-add / click-to-focus
  - drag-to-canvas
  - context actions (open, add, copy path)
  - on-canvas indicator (`●`)
- Right agent panel with:
  - quick actions (Explain / Review / Refactor)
  - Save as Task
  - task history with running/complete/failed status icons
- Task nodes from `.canvas/tasks/*.md` with `▶ Run Task`.
- Notes from `.canvas/notes/*.md` with editable content and note colors.
- Agent outputs persisted as `.canvas/outputs/*.md` and auto-linked on canvas.
- Rich previews by file type:
  - Markdown, CSV, JSON, images, and fallback code view.
- Layout automation:
  - toolbar layout menu
  - smart auto-layout
  - grouping / ungrouping
  - agent-writable `.canvas/layout.json` instructions
- Robust file watching and project syncing with debounced updates.

## Requirements

- macOS 14+
- Xcode 15+
- Codex CLI:
  - `npm install -g @anthropic/codex`

## Build and Run

1. Open `ContextCanvas/ContextCanvas.xcodeproj`.
2. Select the `Context Canvas` scheme.
3. Run (`Cmd+R`).

## Package DMG

- `make dmg`
- Output: `ContextCanvas/dist/ContextCanvas-v<version>.dmg`

## Project Model

When a project root is opened, Context Canvas creates and uses:

```text
project-root/
├── your-source-files...
├── .canvas/
│   ├── layout.json
│   ├── config.json
│   ├── notes/
│   ├── tasks/
│   └── outputs/
└── .gitignore
```

Everything important is file-backed:

- notes: `.canvas/notes/*.md`
- tasks: `.canvas/tasks/*.md`
- agent outputs: `.canvas/outputs/*.md`
- positions/groups/arrows/instructions: `.canvas/layout.json`

## Workflow

1. Open a project (`Cmd+O`).
2. Add context to the canvas from the file tree.
3. Create tasks:
   - right-click empty canvas -> `New Task`
   - or from agent panel -> `Save as Task`
4. Run tasks:
   - click `▶ Run Task`
   - or select a task node and press `Cmd+Enter`
5. Chain work:
   - create follow-up tasks from files/notes/outputs/tasks
   - outputs and created files appear in the sidebar and can be added back to canvas
6. Arrange:
   - layout menu, smart auto-layout, grouping, or layout instructions file

## Task File Format

Task files are markdown with YAML front matter:

```md
---
status: pending
agent: coder
input_files:
  - src/main.rs
depends_on:
  - previous-task.md
---

Describe the task here.
```

Handled fields:

- `status`: `pending | running | complete | failed`
- `agent`: free-form role hint (e.g. `coder`, `reviewer`, `tester`)
- `input_files`: context files
- `output_files`: populated after completion
- `depends_on`: metadata; missing refs are shown as warning badge

## Layout Instructions

Agents (or users) can write one-shot instructions to `.canvas/layout.json`:

- `add_node`
- `remove_node`
- `move_node`
- `add_arrow`
- `remove_arrow`
- `group`
- `arrange`
- `add_note`

Instructions are processed, applied, and then cleared.

## Keyboard Shortcuts

- `Cmd+O`: Open project directory
- `Cmd+S`: Save workspace snapshot
- `Cmd+E`: Toggle agent panel
- `Cmd+1`: Toggle file tree
- `Cmd+F`: Focus search
- `Cmd+Enter`: Run prompt or selected TaskNode
- `Cmd+Shift+H`: Space horizontally
- `Cmd+Shift+V`: Space vertically
- `Cmd+Shift+L`: Auto-layout (smart)
- `Cmd+G`: Group selected nodes
- `Cmd+Z` / `Cmd+Shift+Z`: Undo / Redo
- `Cmd+/`: Shortcut overlay
- `Delete` / `Backspace`: Remove selected nodes

## Agent Definitions

Canvas integration guidance for built-in roles lives in:

- `ContextCanvas/agents/coder.md`
- `ContextCanvas/agents/reviewer.md`
- `ContextCanvas/agents/tester.md`

## Workspace Snapshot Format

The app still supports `.contextcanvas.json` workspace snapshots for app state
and metadata, alongside the project-backed `.canvas/` model.

## Troubleshooting

- If Codex is missing, task runs fail with a clear terminal hint.
- If `layout.json` is temporarily malformed, it is skipped until valid.
- If project directory moves while app is running, use `Relink` from the warning bar.
- If `.gitignore` exists but lacks `.canvas/`, the app shows a one-time hint.
