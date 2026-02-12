# Context Canvas — Polish P1: Toolbar Icons + UI Polish

> **Preface:** Read the full codebase first. The app is functional with agent output nodes, file nodes, task dispatch, history, and a canvas. This is a polish pass — improve what exists without changing architecture.
>
> **IMPORTANT:** After completing all work, output a `## Manual Checklist` section at the end of your final message. List every acceptance criterion as a checkbox item with clear steps for the user to verify manually.

---

## What exists already
- Working tldraw canvas in WKWebView with file nodes and agent output nodes
- Right panel with task input, Explain/Review/Refactor quick actions, history
- Toolbar with text-only buttons: Undo, Redo, Space H, Space V, Add File..., Project: ContextCanvas, Refresh Files, Hide Agent
- Functional Codex CLI dispatch with results appearing on canvas

## What to build today

Replace all text-only toolbar items with SF Symbol icons + short labels, and polish the toolbar layout for a professional native Mac feel.

## Toolbar redesign

The current toolbar uses plain text buttons. Replace with SF Symbols (Apple's built-in icon set, available in SwiftUI via `Image(systemName:)`).

### Icon mapping

| Current text | SF Symbol | Short label | Tooltip (on hover) |
|-------------|-----------|-------------|-------------------|
| Undo | `arrow.uturn.backward` | (none, icon only) | "Undo (Cmd+Z)" |
| Redo | `arrow.uturn.forward` | (none, icon only) | "Redo (Cmd+Shift+Z)" |
| Space H | `arrow.left.and.right` | (none, icon only) | "Space nodes horizontally" |
| Space V | `arrow.up.and.down` | (none, icon only) | "Space nodes vertically" |
| Add File... | `plus.rectangle.on.folder` | "Add" | "Add file or folder (Cmd+O)" |
| Project: X | `folder` | "{project name}" | "Current project root" |
| Refresh Files | `arrow.clockwise` | (none, icon only) | "Refresh all file nodes" |
| Hide Agent | `sidebar.right` | (none, icon only) | "Toggle agent panel (Cmd+E)" |

### Toolbar layout

Group the icons logically with dividers:

```
[ ← ] [ → ]  |  [ ↔ ] [ ↕ ]  |  [ +📁 Add ]  |  📁 ProjectName  |  [ ⟳ ]  |  [ ⊏ ]    •  8 nodes · 1 selected
```

- **Group 1:** Undo/Redo (edit actions)
- **Group 2:** Space H / Space V (layout actions)
- **Group 3:** Add file/folder
- **Group 4:** Project name (not a button — just a label with folder icon)
- **Group 5:** Refresh
- **Group 6:** Toggle agent panel
- **Right-aligned:** Node count + selection count (existing)

### Implementation

Use SwiftUI's `.toolbar` modifier with `ToolbarItemGroup` for grouping:

```swift
ToolbarItemGroup(placement: .navigation) {
    Button(action: undo) {
        Image(systemName: "arrow.uturn.backward")
    }
    .help("Undo (Cmd+Z)")
    // etc.
}
```

Use `.help()` modifier for native macOS tooltips.

### Dividers between groups

Use `Divider()` between ToolbarItemGroups, or place groups in separate `ToolbarItemGroup` placements. If SwiftUI toolbar doesn't support clean dividers, use a thin vertical `Rectangle()` as a visual separator.

### Active state for toggle buttons

- **Hide Agent** button: when the agent panel is visible, use `sidebar.right` filled variant or tint the icon blue. When hidden, use outline variant.
- **Space H / Space V**: briefly highlight (blue tint, 300ms) after clicking to confirm the action happened.

## Additional toolbar polish

### Search field
The search field ("Search nodes") should use `Image(systemName: "magnifyingglass")` as the leading icon inside the text field. This is standard macOS search field behavior.

### Dark mode support
Verify that all toolbar icons and the canvas work correctly in both light and dark macOS appearance modes. SF Symbols automatically adapt, but:
- Check that the tldraw canvas background contrasts properly in dark mode
- Check that node colors (file node headers, agent output blue accent) are readable in both modes
- If tldraw's default theme clashes with macOS dark mode, force tldraw to use its dark theme when `@Environment(\.colorScheme) == .dark`

## Right panel polish

### Quick action buttons (Explain / Review / Refactor)
Add icons before the text:
- Explain: `lightbulb` → "💡 Explain"
- Review: `magnifyingglass` → "🔍 Review"  
- Refactor: `wrench` → "🔧 Refactor"

Use SF Symbols, not emoji, for consistency:
- `lightbulb` for Explain
- `eye` for Review
- `wrench.and.screwdriver` for Refactor

### History section
- Each history entry should have a status icon:
  - ✓ complete (green `checkmark.circle.fill`)
  - ● running (blue `circle.fill` with pulse animation)
  - ✗ failed (red `xmark.circle.fill`)
- Timestamp should be relative: "2m ago" instead of "22:53"

### Status bar (bottom of right panel)
- "Complete ✓" → use `checkmark.circle.fill` SF Symbol in green
- "Shell ready" → use `terminal` SF Symbol
- "1 selected" → use `selection.pin.in.out` or just keep as text

## Constraints
- **Modified lines: under 200** — this is a visual polish pass, not a feature build
- Use only SF Symbols (built into macOS, no asset files needed)
- Every interactive element must have a `.help()` tooltip
- Don't change any functionality — only visual presentation
- Test in both light and dark mode

## Acceptance criteria
1. All toolbar buttons have SF Symbol icons instead of (or alongside) text
2. Toolbar groups are visually separated
3. Hover over any toolbar button → native macOS tooltip appears
4. Toggle agent panel → button icon changes to reflect state (filled/outline)
5. Quick action buttons show icons: lightbulb, eye, wrench
6. History entries show colored status icons
7. Dark mode: toolbar, canvas, and nodes all render correctly
8. Light mode: no regressions from current appearance
9. Node count + selection count still visible and updating
10. All existing keyboard shortcuts still work
