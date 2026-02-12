# Context Canvas — Day 6: Agent Results + Polish

> **Preface:** Read the full codebase first. The previous days' prompts have been completed. Build on what exists — don't restructure or rewrite working code unless you find a bug.

---

You are continuing "Context Canvas." The app now dispatches tasks to Codex CLI, shows an interactive terminal, and captures output back as AgentOutputNodes. Today is about making the results useful and polishing the experience.

## What exists already
- Full collect → arrange → select → dispatch → receive loop working
- Interactive terminal with Codex CLI
- AgentOutputNodes created from terminal output
- Task history stored in workspace

## What to build today

Better output handling, quick actions for common tasks, and visual polish.

## Smarter output capture

Replace the "grab last 100 lines" approach with something slightly better:

1. **Detect file changes by diffing:** After Codex exits, scan all selected FileNode paths. If any file's content differs from what we had cached, create an updated `updateNodeContent` AND also create a small "diff summary" AgentOutputNode that shows what changed:
   ```
   Modified: main.swift
   +3 lines, -1 line
   ```
   Keep this minimal — don't try to compute a real diff, just compare line counts and note if content changed.

2. **Separate stdout capture from file changes:** The AgentOutputNode from stdout should only contain Codex's conversational output (explanations, questions, summaries), not the raw file edits. If possible, trim any obvious code blocks from the captured output to keep it focused on the agent's reasoning.

3. **Auto-position output nodes:** Place new output nodes in a column to the right of the selected input nodes. If multiple outputs from the same task, stack them vertically with 20px gap.

## Quick action buttons

Add 3 preset task buttons below the task text field (in the agent panel). These pre-fill the task field with a template:

1. **"Explain"** → `"Explain what this code does. Be concise."`
2. **"Review"** → `"Review this code for bugs, edge cases, and improvements."`
3. **"Refactor"** → `"Refactor this code to be cleaner and more idiomatic. Explain changes."`

Clicking a quick action pre-fills the text field. User can edit before running. If nodes are selected, the button also dispatches immediately (one click to go).

## Visual polish

### Canvas improvements (in canvas.html):
1. **Selection glow:** When nodes are selected, add a subtle blue glow/shadow (0 0 0 4px rgba(74,144,217,0.3)) instead of just tldraw's default selection box
2. **Agent-created badge:** AgentOutputNodes show a small "✦" icon in the header to visually distinguish them
3. **Connection labels:** When an arrow connects to an AgentOutputNode, show the task prompt (truncated to 30 chars) as a label on the arrow. Use tldraw's arrow label feature if available, otherwise skip this.

### App chrome:
1. **Node count in toolbar:** Show "N nodes" count in the toolbar, updates live
2. **Keyboard shortcuts help:** Cmd+/ shows a small overlay with keyboard shortcuts:
   - Cmd+E: Toggle agent panel
   - Cmd+Enter: Run task
   - Cmd+V: Paste as snippet
   - Cmd+F: Focus search (add this — clicking search field)
   - Delete/Backspace: Remove selected nodes
3. **Window title:** Show workspace name or "Untitled Canvas" in the title bar

### Delete shortcut:
- When nodes are selected on canvas and user presses Delete/Backspace → remove selected nodes
- Send a bridge message `deleteSelected` from JS to Swift
- Swift removes nodes from its dictionary, saves workspace

## Task history panel

Add a collapsible "History" section at the bottom of the agent panel (below terminal):
- Shows last 10 tasks as a simple list: timestamp + first 40 chars of prompt + status icon (✓/✗)
- Clicking a task in history highlights the corresponding input/output nodes on the canvas
- This helps the user trace what the agent did

## Constraints
- **New/modified lines today: under 300**
- Quick actions are just text templates — no special logic
- Don't over-polish. Focus on things that make the tool more usable, not prettier.
- The history panel can be a simple HTML list in the agent panel webview area, or a native NSTableView — whichever is fewer lines

## Acceptance criteria
1. Run a Codex task that modifies a file → FileNode updates + small "Modified: filename" AgentOutputNode appears
2. Click "Explain" with nodes selected → task dispatches immediately with explanation prompt
3. Click "Review" with no selection → pre-fills text field, waits for user to select nodes and hit Run
4. Selected nodes show blue glow
5. Cmd+/ shows shortcut overlay → press any key to dismiss
6. Delete key removes selected nodes
7. Task history shows last completed tasks, clicking one highlights relevant nodes
8. Node count in toolbar updates as nodes are added/removed
