# Context Canvas — Polish P3: Chained Agent Workflows via Files

> **Preface:** Read the full codebase first. The app now uses the workspace directory as the canvas source of truth: files in `.canvas/notes/` become NoteNodes, files in `.canvas/outputs/` become AgentOutputNodes, and a file tree sidebar shows the full project.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- Project directory watching with `.canvas/` structure
- File tree sidebar with click-to-add and drag-to-canvas
- Notes as `.md` files, agent outputs as `.md` files
- Codex CLI dispatch with task input and quick actions
- CSV file preview on canvas (basic table)

## What to build today

Enable chained workflows where an agent's output files become the next agent's input — all orchestrated visually on the canvas. Plus, richer file rendering so the canvas can display more than just code.

## Part 1: Task files — defining work as files

Introduce a convention: a **task file** is a markdown file in `.canvas/tasks/` that describes work to be done. It's like a post-it with a "Run" button.

### Task file format

```markdown
---
status: pending
agent: coder
input_files:
  - src/main.rs
  - src/utils.rs
---

Refactor the error handling in main.rs to use a custom AppError type.
Ensure all functions in utils.rs return Result<T, AppError> instead of panicking.
```

**YAML front matter:**
- `status`: pending | running | complete | failed
- `agent`: which agent type to use (coder, reviewer, tester, or custom)
- `input_files`: relative paths of files to include as context (optional — if omitted, user selects on canvas)
- `output_files`: filled in after completion — list of files the agent created/modified
- `depends_on`: other task filenames that must complete first (optional)

### TaskNode — new visual on canvas

When a file appears in `.canvas/tasks/`, render it as a TaskNode:

```
┌──────────────────────────────────────────┐
│ 📋 Refactor error handling    ○ Pending   │
│ 🔧 Coder · 2 input files                 │
│──────────────────────────────────────────│
│ Refactor the error handling in main.rs    │
│ to use a custom AppError type...          │
│                                           │
│ Input: src/main.rs, src/utils.rs          │
│                                           │
│              [▶ Run Task]                 │
└──────────────────────────────────────────┘
```

**Design:**
- Width: 300px
- Header: task title (first line of body, truncated), status badge, agent type icon
- Body: task description preview (first 4 lines)
- Input files listed (linked — click to pan to that FileNode)
- "Run Task" button: dispatches using the front matter config
- Status colors: gray=pending, blue=running, green=complete, red=failed
- Auto-draw arrows from input_file nodes to the TaskNode

### "Run Task" flow

When user clicks "▶ Run Task":
1. Read the task file's front matter for agent type and input files
2. If `input_files` specified: use those. If not: use currently selected nodes on canvas.
3. Open permission dialog (pre-filled from agent type defaults)
4. Launch agent with the task body as the prompt
5. Update the task file's front matter: `status: running`
6. On completion:
   - `status: complete`
   - `output_files:` list of files the agent created/modified
   - Write agent output to `.canvas/outputs/task-{name}-output.md`
   - The output node auto-appears on canvas (via file watching)
   - Auto-draw arrow from TaskNode to output node

### Creating task files

Three ways:
1. **From canvas:** Right-click empty area → "New Task" → creates `.canvas/tasks/{uuid-short}.md` with template front matter → TaskNode appears, inline-editable
2. **From agent panel:** Type a task in the input field → click a new "Save as Task" button (next to "Run") → writes to `.canvas/tasks/` instead of dispatching immediately
3. **From an agent:** An agent can create task files! An orchestrator/planner agent writes `.canvas/tasks/step-1.md`, `.canvas/tasks/step-2.md`, etc. → TaskNodes appear on canvas → user reviews and runs each one

## Part 2: Output-to-input chaining

The key workflow: one agent's output becomes another agent's input, all visible as connected nodes on the canvas.

### Automatic chain detection

When an AgentOutputNode is on the canvas and the user creates a new TaskNode:
- If the new task's `input_files` references a file that was created by a previous agent (listed in that agent's output front matter `output_files`), auto-draw a chain arrow between the output and the new task
- Visual: dotted arrow with label "feeds into"

### "Chain from this" quick action

Right-click an AgentOutputNode or any file node → "Create Follow-up Task":
1. Creates a new task file in `.canvas/tasks/`
2. Pre-fills `input_files` with the clicked node's file
3. Pre-fills the body with: "Using the results from {filename}, ..."
4. TaskNode appears next to the source node, connected with an arrow
5. User fills in the rest of the task description and clicks Run

### Example chained workflow

This sequence should work end-to-end:

1. User creates TaskNode: "Research the top 10 Rust web frameworks and their GitHub stars. Save as a CSV."
   - Agent type: coder (Codex can create files)
   - Input: none
2. Agent runs → creates `rust-frameworks.csv` in the project directory
3. CSV appears in sidebar → user clicks it → table preview on canvas
4. User right-clicks the CSV node → "Create Follow-up Task"
5. New TaskNode: "Using the results from rust-frameworks.csv, create a comparison report as a markdown file analyzing pros/cons of each framework."
   - Input: rust-frameworks.csv (auto-filled)
6. Agent runs → creates `framework-comparison.md`
7. Markdown file appears on canvas as a formatted node

The canvas now shows the full chain: TaskNode → CSV → TaskNode → Report, all connected with arrows.

## Part 3: Richer file rendering

Different file types should render differently on the canvas. Extend the node rendering in the tldraw HTML:

### Markdown files (.md)
- Render with basic formatting: headers bold, `code` in monospace, bullet points shown
- Don't need full markdown rendering — just the key visual cues
- If the file has YAML front matter, show it as a small muted header section

### CSV files (.csv)
- Table preview: header row bold, first 10 data rows, column alignment
- Show row count: "42 rows × 5 columns"
- Columns auto-width based on content (cap at 120px per column)
- If more than 6 columns, show first 5 + "... +N more"
- Right-click → "Open as Spreadsheet" (opens in Numbers/Excel)

### JSON files (.json)
- Syntax-highlighted preview (just key coloring: keys in one color, strings in another, numbers in a third)
- Collapsed by default if >20 lines, showing first 5 + last 5
- Object/array structure visible

### Image files (.png, .jpg, .gif, .svg)
- Render the image inline (already works if ImageNode exists — ensure images in the project directory also render)
- Max width 400px, maintain aspect ratio

### Everything else
- Current FileNode rendering: filename, line count, content preview in monospace
- This is the fallback and it works fine

### Rendering implementation

In canvas.html, the node rendering function should check the file extension and switch rendering mode:

```javascript
function renderNodeContent(node) {
    const ext = node.label.split('.').pop().toLowerCase();
    switch(ext) {
        case 'md': return renderMarkdown(node.content);
        case 'csv': return renderCSV(node.content);
        case 'json': return renderJSON(node.content);
        case 'png': case 'jpg': case 'jpeg': case 'gif': case 'svg':
            return renderImage(node.filePath);
        default: return renderCode(node.content);
    }
}
```

Keep each renderer under 30 lines. Simplicity > completeness.

## Part 4: "Save as Task" in agent panel

Add a button next to "Run" in the task input area:

```
┌──────────────────────────────────────────────┐
│ [Task prompt text field                     ]│
│                                              │
│ Explain  Review  Refactor                    │
│                                              │
│            [Save as Task]  [▶ Run]           │
└──────────────────────────────────────────────┘
```

"Save as Task" writes the prompt to `.canvas/tasks/{uuid-short}.md` with the currently selected nodes as `input_files`, sets status to `pending`, and selects the agent type based on the prompt content (or uses "coder" as default).

The TaskNode appears on canvas. User can review and modify before running.

## Constraints
- **New/modified lines: under 350**
- Task files are plain markdown with YAML front matter — parseable by any tool
- Don't build a task dependency engine — `depends_on` is just metadata for now (enforced manually by the user)
- CSV rendering doesn't need to be perfect — readable is enough
- Markdown rendering is minimal: bold headers, code spans, bullets. No images or links.
- JSON rendering: just color keys vs values. No collapsible tree.
- No new Swift packages

## Acceptance criteria
1. Create `.canvas/tasks/test.md` manually → TaskNode appears on canvas
2. Click "▶ Run Task" → agent dispatches with correct type and input files
3. Agent completes → task file updates to `status: complete` → TaskNode turns green
4. Agent creates a new file → appears in sidebar → click to add to canvas
5. Right-click any node → "Create Follow-up Task" → new TaskNode linked to source
6. Chain workflow: task → agent creates CSV → CSV on canvas → follow-up task → agent creates report → report on canvas
7. CSV node shows table preview with headers and first 10 rows
8. Markdown node shows basic formatting (bold headers, code, bullets)
9. JSON node shows colored key-value preview
10. "Save as Task" in agent panel → task file created → TaskNode on canvas
11. Arrows auto-drawn: input files → TaskNode → output files
12. Agent creates `.canvas/tasks/step-1.md` → TaskNode appears automatically
