# Agent Context Canvas

[![Swift](https://img.shields.io/badge/Swift-5.10-orange.svg)](https://swift.org)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey.svg)](https://www.apple.com/macos/)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Issues](https://img.shields.io/github/issues/matthiasSchedel/agent-context-canvas)](https://github.com/matthiasSchedel/agent-context-canvas/issues)
[![Last Commit](https://img.shields.io/github/last-commit/matthiasSchedel/agent-context-canvas)](https://github.com/matthiasSchedel/agent-context-canvas/commits/master)
[![Stars](https://img.shields.io/github/stars/matthiasSchedel/agent-context-canvas?style=social)](https://github.com/matthiasSchedel/agent-context-canvas/stargazers)

Native macOS workspace for coding with AI where files, canvas, and conversations stay connected.

## Why This Exists

Traditional chat UIs lose context as codebases grow. Agent Context Canvas keeps context explicit and file-backed:

- Visual file canvas with persisted layout.
- Project-local agent conversations and outputs.
- File-first editing and review workflows.
- Native performance with Swift, AppKit, and WKWebView.

## Features

- Open any project directory and map key files on a canvas.
- Select canvas files to feed live context into agent prompts.
- Chat with agents in a persistent sidebar.
- Edit files in Monaco-backed editor tabs.
- Save notes/tasks/outputs directly inside `.canvas/`.
- Run task-style workflows and chain results.

## Quickstart

### Prerequisites

- macOS 14+
- Xcode 15+
- Optional for agent execution: Codex CLI

```bash
npm install -g @openai/codex
```

### Build

```bash
make build
```

### Run

```bash
make run
```

### Test

```bash
make test
```

### Package DMG

```bash
make dmg
```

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

## Project Status

Active development focused on:

- clean files-only canvas workflows
- reliable canvas-to-agent context transfer
- robust end-to-end open/edit/chat/save flows

## Roadmap

- Better task dependency visualization on canvas.
- Safer multi-file edit previews before apply.
- Improved onboarding and first-run templates.

## Contributing

Contributions are welcome. Start with `CONTRIBUTING.md` for local setup and PR expectations.

## Community Standards

- Code of Conduct: `CODE_OF_CONDUCT.md`
- Security reporting: `SECURITY.md`
- License: `LICENSE`
