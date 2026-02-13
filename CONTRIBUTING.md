# Contributing

Thanks for contributing to Agent Context Canvas.

## Development Setup

1. Install prerequisites:
   - macOS 14+
   - Xcode 15+
   - Optional: `npm install -g @openai/codex`
2. Clone and enter the repo.
3. Build and run checks:

```bash
make build
make test
```

## Branch and PR Workflow

1. Create a focused branch from `master`.
2. Keep changes scoped to one concern.
3. Add or update tests when behavior changes.
4. Run relevant checks before opening a PR.
5. Open a PR with:
   - problem statement
   - implementation summary
   - verification steps
   - screenshots/GIFs for UI changes (if applicable)

## Commit Style

Use clear, imperative commit messages:

- `Add integration heuristics for canvas context ranking`
- `Fix sidebar keyboard navigation regression`

## Reporting Issues

Please include:

- expected behavior
- actual behavior
- reproduction steps
- macOS + Xcode versions
- logs or screenshots when helpful

## Code Review Expectations

Reviews prioritize correctness, regressions, and test coverage.
