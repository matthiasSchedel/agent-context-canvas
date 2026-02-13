# Context Canvas — Day 9b: Tab System + Code Editor + Split Panes

> **Preface:** Read the full codebase first. Day 9a has been completed — the app now has a startup screen, project lifecycle, and file tree sidebar. This prompt adds the tab system that turns the app from a canvas tool into a spatial code editor.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- Startup screen with recent projects
- Project lifecycle: open/close/switch
- tldraw canvas in WKWebView
- File tree sidebar
- Agent panel on the right

## The core idea

The main content area becomes a **tabbed, splittable workspace** — like VS Code or Blender. The canvas is one tab. Code files open in editor tabs. Agent chats open in agent tabs. Any tab can be split horizontally or vertically.

## Part 1: Tab bar

### Tab bar design

A horizontal tab bar above the main content area:

```
[ 🗺️ Canvas ][ 📄 main.rs × ][ 📄 utils.rs × ][ 🤖 Agent: Review × ][ + ]
```

**Tab types:**
1. **Canvas tab** — always present, cannot be closed (it's the project's canvas). Icon: 🗺️ or the tldraw grid icon. Shows the tldraw WebView.
2. **File tab** — opens when user clicks a file in sidebar or double-clicks a FileNode on canvas. Icon: file type icon (📄). Shows Monaco editor. Has a close button (×).
3. **Agent tab** — opens when an agent task starts, or when user clicks "New Agent Chat." Icon: 🤖. Shows the agent chat/terminal interface. Has a close button but conversation is preserved.

### Tab behavior
- **Click** a tab → switches to that tab's content
- **Middle-click** or click × → closes the tab (except Canvas)
- **Double-click** a file in sidebar → opens in new tab (or focuses existing tab for that file)
- **Single-click** a file in sidebar → opens in "preview mode" (tab title in italic). If user edits or double-clicks the tab, it becomes a permanent tab. (Same as VS Code behavior.)
- **Cmd+W** → closes active tab
- **Cmd+Tab** → cycles through tabs (actually Ctrl+Tab to match editor convention)
- **Drag tabs** to reorder (nice-to-have, skip for MVP if complex)

### Tab data model

```swift
enum TabContent {
    case canvas
    case file(path: String)
    case agent(taskId: String)
}

struct EditorTab: Identifiable {
    let id: UUID
    var content: TabContent
    var isPreview: Bool  // italic title, replaced by next preview
    var isModified: Bool // dot indicator for unsaved changes
    var title: String
}
```

### Implementation

The tab bar is a native SwiftUI `HStack` of tab buttons. The content area below switches based on the active tab:

```swift
@ViewBuilder
func tabContent(for tab: EditorTab) -> some View {
    switch tab.content {
    case .canvas:
        CanvasView()  // existing tldraw WebView
    case .file(let path):
        MonacoEditorView(filePath: path)  // new
    case .agent(let taskId):
        AgentChatView(taskId: taskId)  // refactored from current terminal
    }
}
```

## Part 2: Monaco Editor integration

Embed Microsoft's Monaco Editor (the engine behind VS Code) in a WKWebView for file editing.

### monaco.html

A single HTML file that loads Monaco from CDN and exposes a bridge:

```html
<!DOCTYPE html>
<html>
<head>
    <style>
        body, html { margin: 0; padding: 0; height: 100%; overflow: hidden; }
        #editor { width: 100%; height: 100%; }
    </style>
</head>
<body>
    <div id="editor"></div>
    <script src="https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.45.0/min/vs/loader.min.js"></script>
    <script>
        require.config({ paths: { vs: 'https://cdnjs.cloudflare.com/ajax/libs/monaco-editor/0.45.0/min/vs' } });
        require(['vs/editor/editor.main'], function () {
            const editor = monaco.editor.create(document.getElementById('editor'), {
                value: '',
                language: 'plaintext',
                theme: 'vs-dark',
                fontSize: 13,
                minimap: { enabled: true },
                lineNumbers: 'on',
                wordWrap: 'off',
                automaticLayout: true,
                scrollBeyondLastLine: false
            });

            // Bridge: receive file content from Swift
            window.bridge = {
                receive(msg) {
                    if (msg.type === 'loadFile') {
                        const lang = detectLanguage(msg.fileName);
                        monaco.editor.setModelLanguage(editor.getModel(), lang);
                        editor.setValue(msg.content);
                        editor.revealLine(1);
                    }
                    if (msg.type === 'goToLine') {
                        editor.revealLineInCenter(msg.line);
                        editor.setPosition({ lineNumber: msg.line, column: 1 });
                    }
                    if (msg.type === 'addComment') {
                        // Add a comment decoration (see Part 4)
                    }
                },
                send(msg) {
                    window.webkit.messageHandlers.bridge.postMessage(msg);
                }
            };

            // Send content changes back to Swift (debounced)
            let saveTimer = null;
            editor.onDidChangeModelContent(() => {
                clearTimeout(saveTimer);
                saveTimer = setTimeout(() => {
                    bridge.send({
                        type: 'contentChanged',
                        content: editor.getValue()
                    });
                }, 500);
            });

            bridge.send({ type: 'editorReady' });
        });

        function detectLanguage(fileName) {
            const ext = fileName.split('.').pop().toLowerCase();
            const map = {
                'js': 'javascript', 'ts': 'typescript', 'jsx': 'javascript',
                'tsx': 'typescript', 'py': 'python', 'rs': 'rust',
                'go': 'go', 'rb': 'ruby', 'java': 'java',
                'swift': 'swift', 'c': 'c', 'cpp': 'cpp', 'h': 'c',
                'css': 'css', 'html': 'html', 'json': 'json',
                'md': 'markdown', 'yaml': 'yaml', 'yml': 'yaml',
                'toml': 'toml', 'sql': 'sql', 'sh': 'shell',
                'bash': 'shell', 'dockerfile': 'dockerfile',
                'xml': 'xml', 'csv': 'plaintext'
            };
            return map[ext] || 'plaintext';
        }
    </script>
</body>
</html>
```

### MonacoEditorView.swift

An NSViewRepresentable wrapping a WKWebView that loads monaco.html:

```swift
struct MonacoEditorView: NSViewRepresentable {
    let filePath: String
    @Binding var isModified: Bool
    
    // Creates WKWebView, loads monaco.html
    // On editorReady: sends loadFile with content read from disk
    // On contentChanged: saves to disk (debounced), sets isModified
}
```

### File saving
- Auto-save on content change (500ms debounce after last keystroke)
- **Cmd+S** → immediate save
- Tab shows dot indicator (●) when modified but not yet saved
- Write to the actual file on disk — FSEvents will notify the canvas if the file has a FileNode

### Language detection
- Based on file extension (see map above)
- Monaco handles syntax highlighting, bracket matching, basic autocomplete for free

## Part 3: Split panes

Allow splitting the content area horizontally or vertically, like VS Code or Blender.

### Split model

```swift
indirect enum PaneLayout {
    case single(tabGroupId: UUID)
    case horizontal(left: PaneLayout, right: PaneLayout, splitRatio: CGFloat)
    case vertical(top: PaneLayout, bottom: PaneLayout, splitRatio: CGFloat)
}

struct TabGroup: Identifiable {
    let id: UUID
    var tabs: [EditorTab]
    var activeTabId: UUID?
}
```

### Split actions
- **Right-click tab** → "Split Right" / "Split Down"
- **Cmd+\\** → split right (same as VS Code)
- **Cmd+Shift+\\** → split down

### Split behavior
- Splitting creates a new tab group in the new pane
- The active tab is moved to the new pane (or duplicated for canvas)
- Each pane has its own tab bar
- Dragging a tab from one pane's tab bar to another moves it
- Closing the last tab in a pane (except canvas) collapses the pane
- Split ratio adjustable by dragging the divider

### Canvas in splits
- The Canvas tab can appear in multiple panes (both show the same tldraw state)
- Or more practically: only one Canvas tab exists. If user splits and wants canvas in both, show a "Canvas is open in another pane" placeholder with a "Focus" button

### Practical default
On project open, start with a single pane showing the Canvas tab. As the user opens files and splits, the workspace grows organically.

### Implementation
Use SwiftUI's `HSplitView` and `VSplitView` (or `GeometryReader` with a custom divider for more control). The pane tree is recursive — render it with a recursive SwiftUI view.

## Part 4: Agent tab as chat

Refactor the current agent panel into an **Agent Chat Tab** that can live alongside file tabs.

### Agent chat interface

```
┌─────────────────────────────────────────────┐
│ 🤖 Agent: Review main.rs · ✓ Complete        │  ← tab header
│─────────────────────────────────────────────│
│                                               │
│  User: Review this file for bugs              │
│                                               │
│  Agent: I found 2 issues:                     │
│  1. Line 42: unchecked unwrap...              │
│  2. Line 67: potential overflow...            │
│                                               │
│  User: Fix issue 1                            │
│                                               │
│  Agent: Done. Modified main.rs line 42...     │
│                                               │
│─────────────────────────────────────────────│
│  [Type a message...]              [Send ▶]   │
│  Context: main.rs, utils.rs  [+ Add Files]   │
└─────────────────────────────────────────────┘
```

**Key features:**
- Chat-style conversation (not raw terminal)
- Conversation history preserved — closing and reopening the tab resumes where you left off
- "Context" bar at bottom shows which files are in the agent's context
- "+ Add Files" opens a file picker or lets user drag files from sidebar into the context bar
- Each message shows who sent it (User/Agent) with timestamps
- Agent responses that reference line numbers are clickable → opens the file tab and jumps to that line

### Continuing conversations
- Each agent tab has a conversation ID stored in `.canvas/agents/{id}.json`:
  ```json
  {
    "id": "abc123",
    "title": "Review main.rs",
    "agentType": "reviewer",
    "contextFiles": ["src/main.rs", "src/utils.rs"],
    "messages": [
      { "role": "user", "content": "Review this file", "timestamp": "..." },
      { "role": "agent", "content": "I found 2 issues...", "timestamp": "..." }
    ],
    "status": "complete"
  }
  ```
- When dispatching a follow-up message, include the full conversation history in the Codex prompt
- User can type a new message in a completed conversation → agent resumes with full context

### Creating new agent chats
- **Cmd+Shift+A** → new agent chat tab
- **Right-click file in sidebar** → "Chat about this file" → new agent tab with file in context
- **From canvas:** select nodes → "Send to Agent" → new agent tab with those files in context
- Quick actions (Explain/Review/Refactor) → new agent tab

### Multiple agents
- Each agent chat is a separate tab
- Multiple can be open simultaneously
- Each runs independently (separate Codex processes)
- Agent tabs show status in the tab title: "🤖 Review · Running..." / "🤖 Review · ✓"

## Part 5: Canvas cleanup — remove auto-arrows

The current canvas auto-creates arrows between nodes. Remove this:
- Don't auto-draw arrows when agent outputs appear
- Don't auto-draw arrows between related files
- Users can still use tldraw's arrow tool manually if they want
- The canvas should be clean by default — a spatial workspace, not a graph diagram

**Keep:** User-drawn arrows (tldraw native), spatial arrangement of nodes, all node types.

**Remove:** Auto-generated arrows, arrow labels, any "connection created" bridge logic.

## Constraints
- **New/modified lines: under 500** (this is a big structural day — two prompts' worth)
- Monaco loads from CDN in a separate WKWebView (one per file tab)
- Each file tab creates its own WKWebView with Monaco — they're independent
- Don't try to share a single Monaco instance across tabs (too complex)
- Split panes: start with max 2 splits (4 panes). Deeper nesting later.
- Conversation persistence: simple JSON files in `.canvas/agents/`
- Don't build rich markdown rendering in the chat — plain text with code blocks is fine
- Auto-save debounce: 500ms after last keystroke
- No new Swift packages (Monaco and tldraw both load from CDN)

## Acceptance criteria
1. Open project → Canvas tab active → tab bar shows [🗺️ Canvas]
2. Click file in sidebar → new file tab opens with Monaco editor, syntax highlighted
3. Edit file in Monaco → dot indicator on tab → auto-saves after 500ms pause
4. Cmd+S → immediate save → dot indicator clears
5. Cmd+W → closes active file tab → canvas still there
6. Right-click tab → "Split Right" → two panes side by side
7. Drag divider between split panes → adjustable ratio
8. Close last tab in a split pane → pane collapses
9. Cmd+Shift+A → new agent chat tab → type message → agent responds
10. Type follow-up message in agent chat → agent continues conversation with full history
11. Agent references "line 42" → clickable → opens file tab at line 42
12. "Context: main.rs" bar in agent tab → shows which files agent can see
13. Close agent tab → reopen from history → conversation restored
14. Canvas tab: no auto-generated arrows. Clean spatial workspace.
15. Ctrl+Tab → cycles through open tabs
