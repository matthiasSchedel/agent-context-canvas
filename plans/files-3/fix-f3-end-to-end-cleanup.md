# Context Canvas — Fix F3: End-to-End Workflow + Cleanup

> **Preface:** Read the full codebase first. Fix F1 and F2 have been completed. The canvas shows files only with auto-layout, and agents live in the right sidebar with conversation history. This prompt makes sure everything actually works together.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every test scenario as a checkbox item with clear step-by-step instructions to verify.

---

## What should work now
- Startup screen → open project → canvas shows files in columns
- File tree sidebar (left) → click to open in editor tab
- Canvas → select files → context bar updates
- Agent sidebar (right) → chat with agents → conversation history
- Monaco editor tabs → edit code → auto-save

## What this prompt fixes

Anything that's broken, flaky, or confusing in the flow between these pieces. No new features.

## Test Scenario 1: "Open and Explore"

Run through this exact sequence. Fix anything that breaks.

1. Launch app → startup screen
2. Click "Open Project" → select a directory with 10-20 files
3. Canvas appears with files organized in columns by directory
4. File tree sidebar shows the full directory structure
5. Click a file in sidebar → editor tab opens with syntax highlighting
6. Double-click a FileNode on canvas → same file opens in editor tab (or focuses existing tab)
7. Edit the file in Monaco → dot appears on tab → wait 500ms → dot clears (auto-saved)
8. Check: the FileNode on canvas shows updated content preview

**Common issues to fix:**
- FileNode preview not refreshing after edit → ensure FSEvents on the file triggers a bridge `updateNodeContent` message
- Double-click on canvas not reaching Swift → check the bridge message for `fileNodeDoubleClicked`
- Monaco not loading for certain file types → ensure `detectLanguage` handles the file extension

## Test Scenario 2: "Select and Chat"

1. On canvas, click a FileNode → it's selected (blue highlight)
2. Shift+click two more FileNodes → 3 selected
3. Context bar at bottom of agent panel shows: "3 selected on canvas"
4. Type: "Explain what these files do" → click Send
5. Agent type defaults to "Coder" (or last used type)
6. Agent response appears in the conversation view
7. Response references filenames → they're clickable → open editor tabs
8. Type follow-up: "Now add error handling to the main function" → Send
9. Agent receives full conversation + same 3 files → responds with code changes
10. If agent modified a file → FileNode on canvas updates within 1 second

**Common issues to fix:**
- Canvas selection not reaching the agent panel → verify the `canvasSelectionChanged` bridge message is firing and Swift is receiving it
- Context bar not updating → ensure the agent panel view is observing the selection state
- Agent not receiving files → check that the Codex `--files` argument includes the selected file paths
- File references in agent output not clickable → verify regex detection of file paths

## Test Scenario 3: "Conversation Continuity"

1. Start a conversation: "Review main.rs"
2. Agent responds with findings
3. Click "History" tab in agent panel → see the conversation listed
4. Start a NEW conversation with [+] → type something different
5. Go back to History → click the first conversation → it loads fully
6. Type a follow-up in the old conversation → agent continues with full context
7. Close the agent panel (Cmd+E) → reopen → last active conversation still there
8. Quit the app → relaunch → open same project → History still shows conversations

**Common issues to fix:**
- Conversation JSON not saving → check write to `.canvas/agents/{id}.json`
- History not loading on reopen → check scan of `.canvas/agents/` directory on project load
- Follow-up losing context → verify full message history is included in the Codex prompt
- Switching conversations not updating the view → ensure conversation load triggers UI refresh

## Test Scenario 4: "Agent Creates Files"

1. Select no files on canvas
2. Type: "Create a Python script that fetches the latest Bitcoin price and saves it to bitcoin.py"
3. Agent runs → creates `bitcoin.py` in project directory
4. Check: file appears in sidebar within 2 seconds
5. Check: file appears on canvas (if there's room, or if auto-add for new files is enabled)
6. Click the file in sidebar → opens in editor → code is there
7. Select the new file on canvas → send: "Add error handling and logging to this"
8. Agent modifies the file → editor tab updates → canvas node updates

**Common issues to fix:**
- New file not appearing in sidebar → verify FSEvents is watching the project directory
- New file not appearing on canvas → decide: should new agent-created files auto-appear on canvas? YES — add them at a position to the right of the rightmost existing node.
- File modification not reflecting in open editor tab → Monaco needs to receive updated content via bridge when FSEvents detects change

## Cleanup Tasks

### 1. Remove dead code
Search the codebase for and remove:
- AgentOutputNode shape registration and rendering (replaced by sidebar)
- TaskNode shape registration and rendering
- NoteNode shape registration (notes are just FileNodes for .md files)
- Any "Reopen:" persistence logic that's creating ghost entries
- Terminal tab creation code
- Agent tab creation code
- Any auto-arrow logic

### 2. Fix the + menu
The + button in the tab bar dropdown should contain exactly:
```
Open File...      (Cmd+O)
New File...       (Cmd+N)
```
Nothing else. Remove all other entries. Clear any stored menu state.

### 3. Fix window title
Should show:
- No file focused: `ProjectName — Context Canvas`
- File focused: `filename.rs — ProjectName — Context Canvas`

### 4. Fix status bar
The top-right status text should show:
```
N files · M conversations · K running
```
Not "N nodes · M tasks · K running" (no more tasks concept).

### 5. Agent-created files on canvas
When an agent creates a new file in the project:
1. FSEvents detects it
2. File appears in sidebar (already working)
3. File also added to canvas — positioned at: rightmost existing node X + 300px, same Y as canvas center
4. The new node gets a brief green flash (same as file-change animation)

### 6. Error states
- Codex not installed → agent panel shows: "Codex CLI not found. Run: npm install -g @openai/codex" (not in a terminal tab)
- Agent times out (5 min no output) → show "Agent may be stuck. [Cancel]" in conversation view
- File too large for preview (>100KB) → show "Large file" in FileNode, still openable in editor

### 7. Keyboard shortcut conflicts
Verify these don't conflict:
- Cmd+O: Open file (when in project) / Open project (when on startup)
- Cmd+N: New file (when in project) / New project (when on startup)  
- Cmd+W: Close active editor tab (never closes canvas tab)
- Cmd+E: Toggle agent sidebar
- Cmd+1: Toggle file sidebar
- Cmd+2: Focus canvas tab

## Constraints
- **Modified lines: under 300** — this is fixing and removing, not adding
- Remove dead code aggressively — less code = fewer bugs
- Every fix must be verified by running the corresponding test scenario
- Don't add features. If something "would be nice" → TODO.md
- No new Swift packages

## Acceptance criteria

### Scenario 1 (Open and Explore):
1. Project opens → canvas shows files in columns → sidebar shows tree
2. Click sidebar file → editor opens with syntax highlighting
3. Double-click canvas node → editor opens (or focuses)
4. Edit in editor → canvas preview updates

### Scenario 2 (Select and Chat):
5. Select files on canvas → context bar shows count → updates live
6. Send message → agent receives selected files → responds
7. File references in response are clickable
8. Follow-up message includes full history

### Scenario 3 (Conversation Continuity):
9. History shows all conversations
10. Click history entry → conversation loads → can continue
11. Quit → relaunch → history preserved

### Scenario 4 (Agent Creates Files):
12. Agent creates file → appears in sidebar within 2s
13. New file auto-added to canvas with green flash
14. Select new file → dispatch to agent → works

### Cleanup:
15. + menu shows only "Open File..." and "New File..."
16. No ghost "Reopen:" entries anywhere
17. No AgentOutputNodes, TaskNodes, or NoteNodes on canvas
18. Status bar shows files/conversations/running count
19. Codex not installed → clear error in agent panel (not a crashed tab)
