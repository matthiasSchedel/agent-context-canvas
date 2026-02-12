# Context Canvas — Polish P4: Agent Canvas Control + Smart Layout

> **Preface:** Read the full codebase first. The app now uses workspace directory as canvas, has task files, chained workflows, file tree sidebar, and rich file rendering.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- Workspace directory = canvas (`.canvas/` structure)
- Task files in `.canvas/tasks/` rendered as TaskNodes with "Run" buttons
- Chained workflows: output files → follow-up tasks
- File tree sidebar, rich rendering for MD/CSV/JSON/images
- Agent outputs as files in `.canvas/outputs/`

## What to build today

Give agents the ability to control the canvas layout — position nodes, create groups, draw connections — all via a simple JSON file. Plus, smart auto-layout for common arrangements.

## Part 1: Canvas control via `.canvas/layout.json`

The `layout.json` file already stores node positions. Extend it so agents can write to it to control the canvas.

### Agent-writable layout instructions

Add an `instructions` array to layout.json that the app processes and then clears:

```json
{
  "nodes": { /* existing position data */ },
  "arrows": [ /* existing */ ],
  "instructions": [
    {
      "action": "add_node",
      "file": ".canvas/notes/architecture-overview.md",
      "x": 500, "y": 100,
      "width": 350
    },
    {
      "action": "add_arrow",
      "from": "src/main.rs",
      "to": "src/utils.rs",
      "label": "imports"
    },
    {
      "action": "group",
      "name": "API Layer",
      "files": ["src/routes/users.rs", "src/routes/orders.rs", "src/middleware/auth.rs"],
      "color": "#BBDEFB"
    },
    {
      "action": "arrange",
      "files": ["src/main.rs", "src/routes/users.rs", "src/routes/orders.rs"],
      "layout": "horizontal",
      "start_x": 100, "start_y": 200
    }
  ]
}
```

**Processing flow:**
1. App watches `layout.json` for changes (via FSEvents)
2. On change, read the `instructions` array
3. Process each instruction in order
4. Clear the `instructions` array and save back (so instructions run once)
5. Update the canvas via the existing bridge

### Supported instructions

| action | fields | effect |
|--------|--------|--------|
| `add_node` | `file, x, y, width?` | Create a node for the file at the given position |
| `remove_node` | `file` | Remove the node from canvas (doesn't delete the file) |
| `move_node` | `file, x, y` | Reposition an existing node |
| `add_arrow` | `from, to, label?` | Draw an arrow between two file nodes |
| `remove_arrow` | `from, to` | Remove an arrow |
| `group` | `name, files, color?` | Visual grouping — draw a labeled rectangle behind the listed nodes |
| `arrange` | `files, layout, start_x, start_y, gap?` | Auto-arrange listed files in a pattern |
| `add_note` | `title, content, color?, x, y` | Create a note (writes .md file AND positions it) |

### `arrange` layouts

| layout value | behavior |
|-------------|----------|
| `horizontal` | Left to right, default gap 260px |
| `vertical` | Top to bottom, default gap 200px |
| `grid` | Grid with sqrt(n) columns, gap 260×200 |
| `radial` | Circle arrangement around center point |

### Groups

A group is a visual container — a large, semi-transparent rectangle drawn BEHIND the member nodes with a label at the top. It's purely visual (doesn't affect behavior). Stored in layout.json:

```json
{
  "groups": [
    {
      "name": "API Layer",
      "files": ["src/routes/users.rs", "src/routes/orders.rs"],
      "color": "#BBDEFB",
      "bounds": { "x": 80, "y": 180, "width": 560, "height": 250 }
    }
  ]
}
```

Bounds are auto-calculated from the member nodes' positions + padding (40px each side). When member nodes move, the group rectangle adjusts.

**In tldraw:** Implement groups as a custom shape drawn at a lower z-index than file nodes. The group shape auto-resizes based on its member positions.

### How agents use this

An agent that wants to create an architecture diagram:
1. Creates note files for each component
2. Writes layout.json instructions to position them and draw arrows
3. Canvas updates automatically

Example — agent creates a visual map:
```bash
# Agent creates the content
echo "---\ntitle: Database\n---\nPostgreSQL with read replicas" > .canvas/notes/db.md
echo "---\ntitle: API Server\n---\nExpress.js on port 3000" > .canvas/notes/api.md
echo "---\ntitle: Frontend\n---\nReact SPA on Vercel" > .canvas/notes/frontend.md

# Agent arranges them on the canvas
cat > .canvas/layout.json << 'EOF'
{
  "instructions": [
    { "action": "arrange", "files": [".canvas/notes/db.md", ".canvas/notes/api.md", ".canvas/notes/frontend.md"], "layout": "horizontal", "start_x": 100, "start_y": 200 },
    { "action": "add_arrow", "from": ".canvas/notes/frontend.md", "to": ".canvas/notes/api.md", "label": "REST API" },
    { "action": "add_arrow", "from": ".canvas/notes/api.md", "to": ".canvas/notes/db.md", "label": "queries" },
    { "action": "group", "name": "Backend", "files": [".canvas/notes/api.md", ".canvas/notes/db.md"], "color": "#C8E6C9" }
  ]
}
EOF
```

Canvas shows: three notes arranged horizontally, arrows showing data flow, "Backend" group around the API and DB nodes. All from file operations only.

## Part 2: Smart auto-layout for users

Add layout actions to the toolbar and context menu so users can quickly organize nodes.

### Toolbar layout buttons

The existing "Space H" and "Space V" buttons are a start. Replace them with a layout dropdown:

```
[📐 ▾] → dropdown:
  ├── Space Horizontally      (Cmd+Shift+H)
  ├── Space Vertically        (Cmd+Shift+V)
  ├── Arrange in Grid         
  ├── Arrange by File Type    (groups .rs together, .md together, etc.)
  ├── ─────────────
  ├── Auto-Layout (Smart)     (Cmd+Shift+L)
  └── Group Selected          (Cmd+G)
```

### "Auto-Layout (Smart)"

When triggered (with nodes selected or all nodes if none selected):

1. Group nodes by type: FileNodes by directory, NoteNodes in a cluster, AgentOutputNodes near their source
2. Arrange each group in a compact grid
3. Draw group rectangles around each directory cluster
4. Position groups left-to-right: source files → tasks → outputs
5. Preserve existing arrows

This uses the same layout engine as the `arrange` instruction — just triggered by the user.

### "Group Selected"

Select 3+ nodes → Cmd+G → prompt for group name → creates a visual group around them. Stored in layout.json.

### Ungroup

Right-click a group label → "Ungroup" → removes the visual group (nodes stay in place).

## Part 3: Telling agents about canvas capabilities

Update the agent definition markdown files to inform agents they can create files and control the canvas:

Add a section to each built-in agent definition:

```markdown
## Canvas Integration
You are running inside Context Canvas. You can:
- Create notes by writing .md files to `.canvas/notes/` (they appear as visual sticky notes)
- Create task files in `.canvas/tasks/` (they appear as actionable task cards)
- Arrange your outputs by writing instructions to `.canvas/layout.json`
- Any file you create in the project directory will appear in the file tree

Layout instruction format (append to .canvas/layout.json "instructions" array):
- Position a node: {"action": "add_node", "file": "path", "x": N, "y": N}
- Draw an arrow: {"action": "add_arrow", "from": "path1", "to": "path2", "label": "text"}
- Arrange nodes: {"action": "arrange", "files": [...], "layout": "horizontal|vertical|grid"}
- Group nodes: {"action": "group", "name": "Label", "files": [...], "color": "#hex"}
```

This is included in every agent's context. Agents can choose to use it or ignore it.

## Constraints
- **New/modified lines: under 300**
- Layout instructions are processed once and cleared — they're commands, not state
- Groups are purely visual — no behavioral effect on dispatch or permissions
- layout.json must be robust to malformed instructions (skip bad ones, log warning)
- Auto-layout should not move nodes that are part of a user-created group
- The layout dropdown uses a native SwiftUI `Menu` in the toolbar
- No new Swift packages

## Acceptance criteria
1. Agent writes layout.json instructions → nodes move/appear/connect on canvas
2. Agent creates notes + arranges them + draws arrows → visual diagram appears automatically
3. Instructions processed once → cleared from file → same instruction doesn't re-trigger
4. Malformed instruction → skipped with console warning → other instructions still process
5. Toolbar layout dropdown → "Space Horizontally" → selected nodes spread out
6. "Auto-Layout" → nodes organized by type/directory into groups
7. Cmd+G with 3 nodes selected → group name prompt → visual group rectangle appears
8. Move a grouped node → group rectangle auto-adjusts
9. Right-click group → "Ungroup" → rectangle removed, nodes stay
10. Agent definition files include canvas integration instructions
