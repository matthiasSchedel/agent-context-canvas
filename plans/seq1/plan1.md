# Context Canvas — Day 1: App Shell + tldraw Canvas

> **Preface:** Read the full codebase first before writing any code. If this is the first day, create the project from scratch.

---

You are building a native macOS app called "Context Canvas" — a spatial canvas for organizing code/text references and dispatching them to AI agents.

## What to build today

A minimal SwiftUI macOS app that embeds tldraw (v2) in a WKWebView. The user sees a full-window canvas they can draw on.

## Architecture (follow strictly)

The app has exactly 3 layers. Do not add more:

1. **Swift app shell** — SwiftUI window + WKWebView + toolbar
2. **Bundled HTML page** — loads tldraw from CDN, initializes the editor
3. **Bridge** — a simple JS↔Swift message channel (scaffold only today, full implementation tomorrow)

## File structure

```
ContextCanvas/
├── ContextCanvas.xcodeproj
├── ContextCanvas/
│   ├── App.swift                  # @main, single WindowGroup
│   ├── CanvasView.swift           # NSViewRepresentable wrapping WKWebView
│   ├── BridgeController.swift     # WKScriptMessageHandler (scaffold: logs messages)
│   └── Resources/
│       └── canvas.html            # Single HTML file that loads tldraw
├── README.md
```

## Detailed requirements

### App.swift
- Single window, title "Context Canvas", minimum size 900x600
- No tabs, no sidebar, no preferences — just the canvas filling the window
- Toolbar with one button: "Add File..." that opens an NSOpenPanel (file picker). For today, just print the selected file path to console. We'll wire it up tomorrow.

### CanvasView.swift
- NSViewRepresentable that creates a WKWebView
- Loads canvas.html from the app bundle
- Registers a WKScriptMessageHandler named "bridge" on the content controller
- The WKWebView should fill its entire frame with no insets

### BridgeController.swift
- Conforms to WKScriptMessageHandler
- For today: receives messages from JS and prints them to console
- Has a reference to the WKWebView so it can call evaluateJavaScript later
- One public method: `func send(_ message: [String: Any])` that JSON-serializes and calls `window.bridge.receive(JSON)` in JS

### canvas.html
- Single self-contained HTML file
- Loads tldraw v2 from CDN (use @tldraw/tldraw UMD bundle or the standalone editor bundle)
- Renders the tldraw editor fullscreen (100vw x 100vh, no overflow)
- Sets up the bridge listener:
  ```js
  window.bridge = {
    receive(msg) { /* handle messages from Swift — just console.log today */ },
    send(msg) { window.webkit.messageHandlers.bridge.postMessage(msg); }
  };
  ```
- On editor mount, sends a test message: `bridge.send({ type: 'ready' })`
- Hide tldraw's built-in menus/panels — we want a clean canvas. Keep the tools toolbar (select, draw, arrow, text, etc.)

### Important constraints
- **No package managers in the Swift project** — load tldraw from CDN in the HTML
- **No node_modules** — this is a Swift project with one embedded HTML file
- **Keep total lines of code under 250** across all files
- **No abstractions you don't need yet** — no protocols, no generics, no dependency injection
- Use modern Swift concurrency (@MainActor) where needed
- Target macOS 14+

## Acceptance criteria
1. `cmd+R` in Xcode → app launches with full-screen tldraw canvas
2. User can select tool, draw shapes, use arrows, add text — all tldraw features work
3. "Add File..." button opens a file picker (selection prints to console)
4. Swift console shows `{ type: "ready" }` when canvas loads
5. No build warnings
