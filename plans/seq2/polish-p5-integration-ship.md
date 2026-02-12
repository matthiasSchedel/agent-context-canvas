# Context Canvas — Polish P5: Integration Testing + Ship

> **Preface:** Read the full codebase first. Polish prompts P1-P4 have been completed. This is the final polish pass — testing, error handling, and making sure everything works together.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every test scenario as a checkbox item with clear steps for the user to verify manually.

---

## What exists already after P1-P4
- SF Symbol toolbar icons with grouped layout and tooltips
- Workspace directory = canvas (`.canvas/` structure with layout.json, notes/, outputs/, tasks/)
- File tree sidebar (Cmd+1)
- Task files with "Run Task" button and chained workflows
- Rich file rendering: MD, CSV, JSON, images
- Agent canvas control via layout.json instructions
- Visual groups with auto-resizing
- Smart auto-layout

## What to build today

Error handling, edge cases, and one end-to-end workflow test.

## Error handling sweep

### File watching edge cases
1. **Rapid file creation** (agent creates 10 files in 1 second): Batch FSEvents with 200ms debounce. Process all pending file events together, not one by one. This prevents 10 separate canvas updates / re-renders.

2. **layout.json written mid-edit** (agent writes partial JSON): Read with try/catch. If JSON parse fails, skip this event — the next write will likely be complete. Don't show an error to the user for transient parse failures.

3. **Circular references in layout instructions** (instruction references a file that doesn't exist yet): Queue the instruction. Re-process queued instructions after each new file event. Expire queued instructions after 10 seconds.

4. **`.canvas/` directory deleted externally**: Recreate it silently. Log a warning. Don't crash.

5. **Project directory moved/renamed while app is running**: Detect via FSEvents → show warning bar at top of canvas: "Project directory moved. [Relink] [Close Project]"

### Task file edge cases
6. **Task file with no front matter**: Treat entire content as the task prompt. Default agent type: coder. Status: pending.

7. **Task file with `depends_on` referencing non-existent task**: Ignore the dependency. Show a small warning badge on the TaskNode.

8. **Task running when app quits**: On next launch, check for tasks with `status: running` → reset to `status: pending` with a note "(was interrupted)"

9. **Two tasks reference the same input files**: Both can run — they're on separate git branches (if git is set up). No conflict.

### Canvas rendering edge cases
10. **Very long CSV (10K+ rows)**: Only read and render first 10 rows. Show "10,000+ rows — showing preview."

11. **Very wide CSV (50+ columns)**: Show first 5 columns + "... +45 more". Never let a node grow wider than 500px.

12. **Markdown with massive content**: Cap preview at 30 lines. Show "... +N more lines."

13. **Binary file dragged to canvas**: Detect null bytes in first 512 bytes → show "Binary file — cannot preview" (existing behavior, verify it still works with the new directory model).

14. **Deeply nested directory** (>5 levels): File tree sidebar shows first 5 levels, then "..." for deeper content. Expandable on click.

### Agent panel edge cases
15. **"Save as Task" with empty prompt**: Don't create a file. Show brief shake animation or red border on the input field.

16. **"Run Task" with no Codex installed**: Same as before — clear error in terminal. But also update the task file: `status: failed` with a note.

## Performance checks

- **50+ nodes on canvas**: Pan and zoom should stay smooth (60fps). If not, the problem is likely tldraw re-rendering custom shapes — reduce the content preview length for off-screen nodes.

- **File tree with 500+ files**: Should load in <1 second. Use lazy loading — only expand directories when clicked, don't pre-scan deeply.

- **layout.json with 100 node entries**: Save/load should be <100ms.

- **3 concurrent file watchers (sidebar + layout.json + individual files)**: Should not cause event conflicts. Deduplicate FSEvents by path.

## End-to-end workflow test

Build and verify this exact workflow works:

### "Research & Report" workflow

1. User opens a fresh project directory
2. User double-clicks canvas → creates a note: "Research the top 5 AI coding assistants"
3. User right-clicks the note → "Create Follow-up Task"
4. TaskNode appears with prompt pre-filled: "Using the results from..."
5. User edits the task to: "Research the top 5 AI coding assistants. For each, document: name, pricing, key features. Save as ai-assistants.csv"
6. User changes agent type to "coder" → clicks "Run Task"
7. Agent runs → creates `ai-assistants.csv` in project root
8. CSV appears in sidebar → user clicks it → table preview on canvas showing the data
9. User right-clicks CSV node → "Create Follow-up Task"
10. User writes: "Using ai-assistants.csv, write a detailed comparison report as comparison-report.md. Include a recommendation."
11. Agent runs → creates `comparison-report.md`
12. Markdown file appears on canvas with formatted preview
13. Canvas shows the full chain: Note → Task → CSV → Task → Report, all connected with arrows

Verify every step. If any step breaks, fix it before moving on.

## Small UX improvements

### 1. Cmd+Enter from anywhere
Currently Cmd+Enter dispatches from the task input field. Also make it work when a TaskNode is selected on the canvas — it should trigger "Run Task" for the selected TaskNode.

### 2. Node status sync
When a task's status changes (file updated on disk), the TaskNode should update within 500ms. Verify this is snappy.

### 3. Arrow labels
Arrows between TaskNodes and their output should show a brief label: "created" or "feeds into". These are auto-generated based on the relationship type, not user-editable.

### 4. "Open in Editor" everywhere
Right-click any node → "Open in Editor" should work for ALL node types (notes, tasks, outputs, files). It opens the underlying `.md` or source file in the default editor.

### 5. Toolbar node count
Show: "8 nodes · 2 tasks · 1 running" — break down by type when tasks exist.

## Update README section

Add a "Workflow" section to the README:

```markdown
## How it works

1. **Open a project** — Cmd+O to select a directory. Files appear in the sidebar.
2. **Build your canvas** — Drag files from the sidebar, create notes with double-click, 
   or paste images with Cmd+V.
3. **Create tasks** — Double-click → write what you want done. Or right-click any node 
   → "Create Follow-up Task" to chain work.
4. **Run agents** — Click "▶ Run Task" on any task node. Choose an agent type, set 
   permissions, and watch it work.
5. **Chain results** — Agent outputs appear as files on the canvas. Create follow-up 
   tasks to build multi-step workflows.

Everything is a file. Notes are `.md` files. Tasks are `.md` files. Agent outputs are 
`.md` files. Your canvas state is portable and git-friendly.
```

## Constraints
- **New/modified lines: under 200** — this is testing and fixing
- Don't add features. Fix what's broken.
- If the end-to-end workflow has a blocking issue, prioritize fixing it over everything else
- Any nice-to-haves → add to TODO.md

## Acceptance criteria

### Error handling:
1. Rapid file creation (10 files in 1s) → canvas handles gracefully, no flicker
2. Malformed layout.json → skipped, no crash
3. Missing dependency in task file → warning badge, doesn't block
4. App restart with interrupted task → status reset to pending
5. Binary file on canvas → "cannot preview" message
6. 50+ nodes → smooth pan/zoom

### End-to-end workflow:
7. Step 1-13 of "Research & Report" workflow all complete successfully
8. Full chain visible on canvas with arrows

### UX:
9. Cmd+Enter with TaskNode selected → runs that task
10. Task status updates within 500ms of file change
11. Right-click any node → "Open in Editor" works
12. Arrow labels show on task-to-output connections
