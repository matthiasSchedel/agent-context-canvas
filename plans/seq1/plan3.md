# Context Canvas — Day 3: Rich Nodes + Connections

> **Preface:** Read the full codebase first. The previous days' prompts have been completed. Build on what exists — don't restructure or rewrite working code unless you find a bug.

---

You are continuing "Context Canvas" — the app now has a tldraw canvas with file nodes that can be added via button/drag, persisted to disk, and selected.

## What exists already
- Working JS↔Swift bridge with addNode/updateNodeContent/removeNode + selection events
- FileNode custom shape on tldraw canvas
- Drag & drop files from Finder
- Workspace persistence (JSON)

## What to build today

Three new node types, manual connections between nodes, and a right-click context menu. This makes the canvas actually useful for organizing context.

## New node types

Add these as additional custom tldraw shapes alongside the existing file-node:

### 1. SnippetNode
For arbitrary text the user pastes or types. Same visual frame as FileNode but:
- Header shows "Snippet" + a user-editable title (double-click to rename)
- Body shows the text content, monospace
- Created by: Cmd+V when no node is selected (paste from clipboard)
- Also created by: selecting text inside a FileNode and choosing "Extract Snippet" from context menu (copies the selected text into a new SnippetNode positioned nearby)

### 2. NoteNode  
A sticky-note style node for freeform thoughts:
- Warm yellow background (#FFF9C4), no header bar
- Proportional font (system font), not monospace
- Created by: double-clicking empty canvas area
- Editable inline (click to type)
- Smaller default size: 200x150

### 3. AgentOutputNode
For results from agent tasks (will be used on Day 5+):
- Distinct visual: left border accent in blue (#4A90D9), light blue-tint background
- Header: "Agent Output" + timestamp
- Body: monospace content
- Not user-creatable — only created programmatically when agent returns results
- For today: add the shape definition and a test button in toolbar ("Test Agent Node") that creates one with dummy content. Remove the test button on Day 5.

## Manual connections

Use tldraw's built-in arrow tool for connections between nodes. No custom connection logic needed — the arrow tool already snaps to shapes. But add this:

- When the workspace is saved, also persist arrow connections (tldraw shape IDs of the two endpoints)
- When the workspace is loaded, restore the arrows too
- This means the persistence layer needs to also save/restore tldraw's arrow shapes

The simplest approach: save the full tldraw editor snapshot (`editor.store.getSnapshot()`) alongside our node data. This preserves all arrows, positions, and visual state for free.

**Refactor persistence:** Replace the custom JSON workspace format with tldraw's snapshot plus a sidecar of our node metadata:
```json
{
  "canvasSnapshot": { /* tldraw store snapshot */ },
  "nodeMeta": {
    "uuid-1": { "filePath": "/abs/path", "type": "file" },
    "uuid-2": { "type": "snippet" }
  }
}
```

## Context menu

Right-click on any node shows a native-feeling context menu (implement in the tldraw HTML layer, not as a native NSMenu — it's simpler):

- **FileNode:** "Open in Default Editor" | "Copy File Path" | "Refresh Content" | "Remove"
- **SnippetNode:** "Copy Content" | "Rename" | "Remove"  
- **NoteNode:** "Copy Content" | "Remove"
- **AgentOutputNode:** "Copy Content" | "Remove"

"Open in Default Editor" sends a message to Swift, which calls `NSWorkspace.shared.open(url)`.
"Refresh Content" re-reads the file from disk and updates the node.
"Remove" deletes the node from canvas and persistence.

## Constraints
- **New/modified lines today: under 350**
- All custom shapes share as much rendering code as possible — extract a shared `BaseNode` rendering function with header + body + border, parameterized by colors and font
- The NoteNode inline editing should use a simple contenteditable div or tldraw's built-in text editing if possible
- No new Swift packages

## Acceptance criteria
1. Cmd+V with text in clipboard → SnippetNode appears at canvas center
2. Double-click empty area → NoteNode appears, cursor ready to type
3. Type in NoteNode → quit → relaunch → text is preserved
4. Draw an arrow from FileNode to SnippetNode → quit → relaunch → arrow is preserved
5. Right-click FileNode → "Open in Default Editor" → file opens in VS Code/TextEdit
6. Right-click FileNode → "Copy File Path" → path is in clipboard
7. Right-click any node → "Remove" → node disappears, workspace saves
8. "Test Agent Node" button → blue-accented AgentOutputNode appears with placeholder text
