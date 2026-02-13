# Context Canvas — Fix F2: Agent Sidebar + Kill Agent Tab Spam

> **Preface:** Read the full codebase first. Fix F1 has been completed — the canvas now shows files only with smart auto-layout and working selection → context. This prompt fixes the agent experience: too many agent chat tabs, broken reopen entries, and no way to manage agents.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps to verify.

---

## Problems to fix

1. Every agent dispatch creates a new tab → "Reopen: New Agent Chat" × 8 spam
2. Agent chats aren't named meaningfully
3. No way to see all agents or manage them
4. Agent tabs compete with file tabs for space
5. Context from canvas selection is broken (fixed in F1, but the agent dispatch side needs work)

## The fix: Agents live in the right sidebar

**Kill all agent chat tabs.** Agents are not tabs. Agents live in a dedicated right sidebar panel — always accessible, never cluttering the tab bar.

### Remove from the app:
- ❌ Agent chat tabs in the tab bar
- ❌ "New Agent Chat" in the + menu
- ❌ "Reopen: New Agent Chat" entries (all of them)
- ❌ Terminal tabs
- ❌ Any agent-related entries in the tab bar

### The tab bar should ONLY contain:
- Canvas tab (always present)
- File editor tabs (opened from sidebar or canvas)
- Nothing else

## Right sidebar: Agent Panel

The right side of the app (toggled with Cmd+E) becomes the permanent home for agents.

### Panel layout

```
┌──────────────────────────────────────────┐
│  Agents  ·  History                  [+] │  ← two tabs + new chat button
│─────────────────────────────────────────│
│                                          │
│  [Active Conversation Area]              │
│                                          │
│  User: Review main.rs for bugs           │
│                                          │
│  Agent (Reviewer):                       │
│  I found 2 issues:                       │
│  1. Line 42: unchecked unwrap...         │
│  2. Line 67: potential overflow...       │
│                                          │
│  User: Fix issue 1 please                │
│                                          │
│  Agent (Coder):                          │
│  Done. Modified main.rs:42              │
│  Changed unwrap() to map_err()...        │
│                                          │
│─────────────────────────────────────────│
│  [Type a message...]          [Send ▶]  │
│  Context: [main.rs ×] [utils.rs ×]      │
│           + 2 selected on canvas         │
│                                  [+ Add] │
└──────────────────────────────────────────┘
```

### Two tabs in the panel header:

**Tab 1: "Agents"** — Shows the active conversation. One conversation at a time in the main view.

**Tab 2: "History"** — Shows a list of all past and current agent conversations:

```
┌──────────────────────────────────────────┐
│  Agents  ·  History                  [+] │
│─────────────────────────────────────────│
│                                          │
│  ● Review main.rs           🔍 Reviewer │
│    Running · 45s                         │
│                                          │
│  ✓ Fix authentication bug   🔧 Coder    │
│    Complete · 12m ago · 3 files changed  │
│                                          │
│  ✓ Explain database schema  💡 Reviewer  │
│    Complete · 1h ago                     │
│                                          │
│  ✗ Migrate to async         🔧 Coder    │
│    Failed · 2h ago                       │
│                                          │
└──────────────────────────────────────────┘
```

- Click a conversation → switches to "Agents" tab showing that conversation
- Conversations are named by their first message (truncated to 30 chars)
- Status: ● Running (blue), ✓ Complete (green), ✗ Failed (red)
- Shows agent type icon
- Shows time and file change summary for completed conversations

### The [+] button
Creates a new empty conversation. Focuses the "Agents" tab with an empty chat. User types the first message and sends.

### Agent type selection
When starting a new conversation (or sending the first message), show a small agent type picker **above** the message input:

```
│  Agent type: [🔧 Coder ▾]               │
│  [Type a message...]          [Send ▶]  │
```

Dropdown: Coder, Reviewer, Planner, Tester, or any custom agent .md files. Default: Coder. Can be changed before sending.

### Context bar (bottom of panel)

Shows which files the agent can see:

```
│  Context: [main.rs ×] [utils.rs ×]      │
│           + 2 selected on canvas         │
│                                  [+ Add] │
```

**Three sources of context:**
1. **Pinned files** — explicitly added via "+ Add" button or right-click "Pin to Context" on canvas. Shown as chips with ×.
2. **Canvas selection** — dynamically updates as user selects/deselects nodes on canvas. Shown as "+ N selected on canvas" text.
3. **Chat-referenced files** — if the user mentions a filename in their message, auto-add it.

When sending a message, the agent receives ALL of these files as context.

### Conversation continuity

Each conversation is stored in `.canvas/agents/{id}.json`:

```json
{
  "id": "abc123",
  "title": "Review main.rs",
  "agentType": "reviewer",
  "status": "complete",
  "contextFiles": ["src/main.rs", "src/utils.rs"],
  "createdAt": "2025-02-13T10:00:00Z",
  "messages": [
    {
      "role": "user",
      "content": "Review this file for bugs",
      "timestamp": "2025-02-13T10:00:00Z"
    },
    {
      "role": "assistant",
      "content": "I found 2 issues:\n1. Line 42: unchecked unwrap...",
      "timestamp": "2025-02-13T10:00:15Z"
    }
  ]
}
```

- Sending a new message in a completed conversation → appends to messages → dispatches agent with FULL history as context
- The agent sees the whole conversation thread, maintaining continuity
- Old conversations are never deleted — just scroll down in History

### Conversation → Codex dispatch

When user sends a message:

1. Read all messages from the conversation JSON
2. Build a prompt that includes:
   - The agent definition .md (based on agentType)
   - All context files (pinned + selected + referenced)
   - The full conversation history formatted as:
     ```
     User: Review this file for bugs
     
     Assistant: I found 2 issues...
     
     User: Fix issue 1 please
     ```
   - The new message
3. Dispatch to Codex CLI with `--task` containing the formatted prompt
4. Capture output → append as assistant message → update JSON → update UI

### Only ONE agent runs at a time

Simplify: one agent process at a time. If user sends a message while an agent is running:
- Show: "Agent is busy. [Cancel current] or wait."
- Don't queue silently — make it explicit.

This avoids the "8 agent tabs" problem entirely. One conversation is active, others are in history.

## Quick actions update

The quick actions (Explain, Review, Refactor) should:
1. Create a new conversation in the sidebar
2. Set the agent type based on the action
3. Use canvas-selected files as context
4. Send the pre-filled prompt immediately
5. Switch to "Agents" tab to show the conversation

No new tabs created. Everything happens in the sidebar.

## Remove the + menu agent entries

The + button in the tab bar should ONLY show:
- Open File...
- New File...

Remove:
- ❌ New Agent Chat
- ❌ New Terminal Tab
- ❌ All "Reopen: New Agent Chat" entries

Clean the tab history storage so these ghost entries don't come back.

## Agent references to files

When an agent mentions a filename or line number in its response, make it clickable:
- `src/main.rs` → click opens the file in a new editor tab
- `line 42` or `main.rs:42` → opens file at that line
- Code blocks with a filename header → show "Open in Editor" link

Parse with simple regex: look for strings matching known project file paths.

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| Cmd+E | Toggle right sidebar (agent panel) |
| Cmd+Shift+A | New agent conversation (focuses panel, starts empty chat) |
| Cmd+Enter | Send message (when cursor is in message input) |
| Escape | Cancel running agent |

## Constraints
- **Modified lines: under 400**
- ONE agent at a time. No parallelism. Keep it simple.
- Kill all agent-related tabs. Agents live in the sidebar only.
- Conversation JSON files in `.canvas/agents/` — file-watched for consistency
- The + menu in the tab bar: only file operations, nothing else
- History list shows ALL conversations (no limit for now — can add pagination later)
- Agent type selector is a simple dropdown, not a modal
- No new Swift packages

## Acceptance criteria
1. No agent tabs in the tab bar. Only Canvas + file editor tabs.
2. Cmd+E → right sidebar appears with "Agents" and "History" tabs
3. Type a message → send → agent response appears in conversation view
4. Send follow-up message → agent receives full conversation history → responds in context
5. Switch to "History" tab → see all past conversations with status/time
6. Click a history entry → conversation loads in "Agents" tab → can continue it
7. [+] button → new empty conversation → cursor in message input
8. Quick action "Review" with files selected → new conversation in sidebar, not a tab
9. Context bar shows pinned files + "N selected on canvas" → updates live as canvas selection changes
10. Select files on canvas → send message → agent receives those files
11. Agent mentions "main.rs:42" → clickable → opens file tab at line 42
12. Agent is running → send another message → "Agent is busy" message shown
13. + menu in tab bar: only "Open File..." and "New File..." — no agent entries
14. No "Reopen: New Agent Chat" ghost entries anywhere
15. Close sidebar → reopen → last conversation still visible
