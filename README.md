# Agent Context Canvas

Agent Context Canvas is a native macOS workspace for coding with AI where files, canvas, and conversations stay connected.

## Why This Project Exists

Traditional AI chat windows lose context as soon as your codebase grows. Agent Context Canvas keeps context explicit and local:

- Spatial file canvas: map important project files visually and work from that map.
- Persistent agent conversations: keep threads in your project, not in disposable tabs.
- File-first workflow: open, edit, and review code with real project files as the source of truth.
- Native performance: Swift + AppKit + WKWebView (tldraw canvas bridge).

## Core Experience

- Open any project directory.
- See files on the canvas with previews and persisted layout.
- Select files on canvas to feed live context into agent requests.
- Chat with agents in the right sidebar with history and continuity.
- Open and edit files in Monaco-backed editor tabs.

## Tech Stack

- Swift / AppKit
- WKWebView bridge to a tldraw-based canvas
- Monaco editor integration
- File watching + project-local `.canvas/` state

## Repository Layout

```text
.
├── ContextCanvas/                 # macOS app project
│   ├── ContextCanvas.xcodeproj
│   ├── ContextCanvas/             # Swift sources + web resources
│   ├── agents/                    # agent role definitions
│   └── scripts/                   # packaging scripts
├── plans/                         # implementation plans/checklists
└── Makefile
```

## Quick Start

### Prerequisites

- macOS
- Xcode 15+
- Optional for agent execution: Codex CLI (`npm install -g @openai/codex`)

### Build

```bash
make build
```

### Run

```bash
make run
```

### Tests

```bash
make test
```

### Package DMG

```bash
make dmg
```

## Current Status

The project is under active iteration with a strong focus on:

- files-only canvas clarity
- reliable context handoff from canvas to agent execution
- clean agent sidebar workflow and history
- end-to-end stability across open, edit, chat, and save flows

## Contributing

1. Create a branch.
2. Keep changes focused and file-backed.
3. Run relevant checks (`make test`).
4. Open a PR with verification steps.

