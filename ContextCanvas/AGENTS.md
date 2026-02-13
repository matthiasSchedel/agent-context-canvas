# Context Canvas Agent Guide

This repository uses file-backed canvas state. Update files directly instead of trying to drive the UI.

## Board Operations

Use `.canvas/layout.json` for board changes.

1. Keep existing `nodes`, `arrows`, and `groups` entries intact unless the task explicitly asks to rewrite them.
2. Add one-shot operations by appending objects to the `instructions` array.
3. Supported instruction actions:
   - `{"action":"add_node","file":"path","x":120,"y":180}`
   - `{"action":"move_node","file":"path","x":300,"y":220}`
   - `{"action":"remove_node","file":"path"}`
   - `{"action":"add_arrow","from":"path-a","to":"path-b","label":"uses"}`
   - `{"action":"remove_arrow","from":"path-a","to":"path-b"}`
   - `{"action":"arrange","files":["a","b"],"layout":"horizontal"}`
   - `{"action":"group","name":"Core","files":["a","b"],"color":"#BBDEFB"}`
   - `{"action":"add_note","title":"Idea","content":"...","x":500,"y":240,"color":"yellow"}`

The app consumes `instructions`, applies them, and clears the array.

## Canvas Artifacts

- Notes: `.canvas/notes/*.md`
- Tasks: `.canvas/tasks/*.md`
- Outputs: `.canvas/outputs/*.md`

## Project Scan Rules

- `.canvas/config.json` controls ignored paths.
- Add files under the project root so they appear in the sidebar and can be added to the canvas.
