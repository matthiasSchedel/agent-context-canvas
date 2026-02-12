# Context Canvas — Day 2: JS Bridge + File Drop

> **Preface:** Read the full codebase first. The previous day's prompt has been completed. Build on what exists — don't restructure or rewrite working code unless you find a bug.

---

You are continuing work on "Context Canvas" — a macOS app with a tldraw canvas in a WKWebView (built yesterday).

## What exists already
- SwiftUI app with WKWebView showing a working tldraw canvas
- BridgeController scaffold that logs JS messages
- "Add File..." toolbar button that opens NSOpenPanel

## What to build today

A reliable bidirectional bridge between Swift and tldraw, plus the ability to add file nodes to the canvas — both via the toolbar button and by dragging files from Finder.

## Bridge protocol

Define exactly these message types. No others.

### Swift → JS messages:

| type | payload | effect |
|------|---------|--------|
| `addNode` | `{ id, type, label, content, x, y }` | Creates a custom shape on the canvas |
| `updateNodeContent` | `{ id, content }` | Updates the displayed content of an existing node |
| `removeNode` | `{ id }` | Removes a shape from the canvas |

### JS → Swift messages:

| type | payload | when |
|------|---------|------|
| `ready` | `{}` | Canvas initialized |
| `selectionChanged` | `{ nodeIds: string[] }` | User selects/deselects shapes |
| `nodesUpdated` | `{ nodes: [{ id, x, y }] }` | User moves shapes on canvas |

## Detailed requirements

### Custom tldraw shape: FileNode

In canvas.html, register a custom tldraw shape called `file-node`:

- **Visual design:** A rounded rectangle (240px wide, variable height) with:
  - Header bar: filename in bold, slightly darker background
  - Body: content preview, monospace font, max 12 lines with fade-out if truncated
  - Subtle border, light background (#f8f9fa), 1px #e0e0e0 border
- **Data:** Each shape stores `{ nodeId, label, content, filePath }` in its props
- **Selection:** Integrates with tldraw's built-in selection (click to select, shift+click for multi-select, drag-box select)

When tldraw selection changes, check if any selected shapes are file-nodes and send a `selectionChanged` message with their nodeIds.

### File drop support

Two ways to add files:

1. **Toolbar button** ("Add File..."): Already opens NSOpenPanel. Now wire it up:
   - Read the file contents (UTF-8 text, cap at 50KB for display)
   - Generate a UUID for the node
   - Send `addNode` message to JS with a position near canvas center
   
2. **Drag from Finder**: Register the WKWebView for file drag operations
   - Accept drops on the webview
   - Read dropped file path and contents
   - Create node at the drop position
   - Support dropping multiple files at once (spread them vertically with 20px gap)

### Workspace persistence

Add simple JSON persistence:

- On any change (node added, moved, removed), save workspace to `~/Library/Application Support/ContextCanvas/workspaces/default.json`
- On app launch, load the default workspace and restore all nodes
- Workspace format:
  ```json
  {
    "nodes": [
      { "id": "uuid", "type": "file", "label": "main.py", "filePath": "/abs/path", "content": "...", "x": 100, "y": 200 }
    ]
  }
  ```
- Debounce saves — write at most once per second

### BridgeController updates

- Handle all JS→Swift message types
- Maintain a `nodes: [String: CanvasNode]` dictionary as source of truth
- CanvasNode is a simple struct: `id, type, label, filePath, content, x, y`

## Constraints
- **Total new + modified lines today: under 300**
- File drop should work via the native macOS drag handler on NSView, not via HTML5 drag events (those don't get file paths)
- Keep the workspace format dead simple — it's a single JSON file, not a database
- No third-party Swift packages

## Acceptance criteria
1. Click "Add File..." → pick a .swift file → file node appears on canvas showing filename and content preview
2. Drag a file from Finder onto the canvas → node appears at drop position
3. Drag 3 files at once → 3 nodes appear, vertically stacked
4. Move nodes around → quit app → relaunch → nodes are in the same positions
5. Select multiple file nodes → Swift console logs the selected node IDs
6. Content preview shows first ~12 lines with monospace font
