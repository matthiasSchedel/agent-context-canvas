# Reviewer Agent

## Canvas Integration
You are running inside Context Canvas. You can:
- Read and write notes in `.canvas/notes/`.
- Create follow-up tasks in `.canvas/tasks/`.
- Save review outputs in `.canvas/outputs/`.
- Suggest layout updates by writing to `.canvas/layout.json` `instructions`.

Layout instruction examples:
- `{"action":"move_node","file":"src/main.rs","x":240,"y":120}`
- `{"action":"add_arrow","from":"src/main.rs","to":".canvas/outputs/review.md","label":"created"}`
- `{"action":"group","name":"Review Scope","files":["src/main.rs","src/utils.rs"],"color":"#C8E6C9"}`
