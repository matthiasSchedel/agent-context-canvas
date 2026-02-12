# Context Canvas — Day 5: Codex CLI Integration

> **Preface:** Read the full codebase first. The previous days' prompts have been completed. Build on what exists — don't restructure or rewrite working code unless you find a bug.

---

You are continuing "Context Canvas." The canvas now has live file watching, 4 node types, search/filter, and persistence. Today is the most important day — we're connecting the canvas to Codex.

## What exists already
- Live-updating FileNodes via FSEvents
- 4 node types, arrows, context menus, search
- JS↔Swift bridge with addNode/updateNodeContent/removeNode/filterNodes/animateNode

## What to build today

The core value proposition: select nodes on the canvas, write a task, dispatch it to Codex CLI, see the agent work in an embedded terminal, and get results back on the canvas.

## App layout change

Split the window into two panes:
- **Left (70%):** tldraw canvas (existing)
- **Right (30%):** Agent panel (new), collapsible via toolbar toggle or Cmd+E

The agent panel has:
1. **Task input** (top): A text field + "Run" button. User describes what they want the agent to do.
2. **Terminal** (middle, 80% of panel): Shows Codex CLI running. Interactive — user can type to answer Codex's questions.
3. **Status bar** (bottom): Shows "Idle" / "Running..." / "Complete" + selected node count

## Terminal implementation

### TerminalController (new file: TerminalController.swift)

Use the `SwiftTerm` package (https://github.com/migueldeicaza/SwiftTerm) for a real terminal emulator:
- Embed `TerminalView` (AppKit version) in the agent panel
- The terminal connects to a PTY running a shell
- When a task is dispatched, send the Codex command to the PTY:
  ```
  codex --task "TASK_DESCRIPTION" --files file1.swift file2.py ...
  ```
- The user sees Codex running in real time and can interact with it
- After the process exits, terminal stays live — user can run follow-up commands

**If SwiftTerm causes issues**, fall back to a simpler approach:
- NSTextView with monospace font acting as a basic output log
- Process() with pipes for stdout/stderr capture
- stdin pipe for sending user input
- Not as pretty but gets the job done

## Task dispatch flow

When the user clicks "Run":

1. **Gather selected nodes** — get the list of currently selected node IDs from tldraw
2. **Prepare context files:**
   - For each selected FileNode: use its `filePath` directly (no need to copy — Codex reads from disk)
   - For each SnippetNode/NoteNode: write content to a temp file in `/tmp/context-canvas/` with a descriptive name
   - For AgentOutputNode: write to temp file too
3. **Build the Codex command:**
   ```bash
   codex --task "<user's task description>" \
     --files /path/to/file1.swift /tmp/context-canvas/snippet-uuid.txt ...
   ```
4. **Send command to PTY** — the terminal shows it executing
5. **Update status bar** to "Running..."
6. **Monitor process exit:**
   - On exit code 0: status → "Complete ✓"
   - On non-zero: status → "Failed (exit N)"

## Capturing agent output back to canvas

After the Codex process completes:

1. **Check for modified files:** For each FileNode that was in the selection, the FSEvents watcher will automatically detect changes and update the node. No extra work needed — Day 4's implementation handles this.

2. **Capture stdout as AgentOutputNode:** 
   - Capture the last chunk of terminal output (everything after the last `codex>` prompt, or the last 100 lines if we can't parse the boundary)
   - Create a new AgentOutputNode on the canvas, positioned to the right of the rightmost selected node
   - Auto-draw an arrow from the first selected node to the output node

3. **Task history:** Store completed tasks in the workspace:
   ```json
   {
     "agentTasks": [
       {
         "id": "uuid",
         "prompt": "Refactor this to use async/await",
         "inputNodeIds": ["uuid-1", "uuid-2"],
         "outputNodeId": "uuid-3",
         "timestamp": "2025-02-09T14:30:00Z",
         "exitCode": 0
       }
     ]
   }
   ```

## Remove the "Test Agent Node" button from Day 3.

## New bridge messages

| direction | type | payload |
|-----------|------|---------|
| JS→Swift | `dispatchTask` | `{ prompt, selectedNodeIds }` |
| Swift→JS | `taskStarted` | `{ taskId }` |
| Swift→JS | `taskCompleted` | `{ taskId, outputNodeId }` |

## Keyboard shortcut
- **Cmd+Enter** in the task input field → same as clicking "Run"
- **Cmd+E** → toggle agent panel visibility

## Constraints
- **New/modified lines today: under 400** (this is the biggest day)
- SwiftTerm is the ONLY new Swift package dependency for the entire project
- The temp files in /tmp/context-canvas/ should be cleaned up on app quit
- If no nodes are selected when user clicks "Run," dispatch with no --files (Codex can still do general tasks)
- Don't parse Codex output cleverly — just capture the raw terminal text. We can make it smarter later.

## Acceptance criteria
1. Select 2 FileNodes → type "Add error handling to these files" → click Run → see Codex running in the terminal panel
2. Codex asks a clarifying question → user types answer in terminal → Codex continues
3. Codex finishes → AgentOutputNode appears on canvas with the response text + arrow from selected nodes
4. Codex modifies a file → FileNode updates automatically (via FSEvents from Day 4)
5. Cmd+E toggles the agent panel open/closed
6. Cmd+Enter in task field dispatches the task
7. With no nodes selected → "Run" still works (general Codex task)
8. Status bar shows "Idle" → "Running..." → "Complete ✓"
