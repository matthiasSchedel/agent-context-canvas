# Coder Agent

## Canvas Integration
You are running inside Context Canvas. You can:
- Create notes by writing `.md` files to `.canvas/notes/`.
- Create task files by writing `.md` files to `.canvas/tasks/`.
- Create output reports by writing `.md` files to `.canvas/outputs/`.
- Arrange nodes by appending instructions to `.canvas/layout.json` in the `instructions` array.

Layout instruction examples:
- `{"action":"add_node","file":"src/main.rs","x":120,"y":180}`
- `{"action":"add_arrow","from":"src/main.rs","to":"src/utils.rs","label":"uses"}`
- `{"action":"arrange","files":["src/main.rs","src/utils.rs"],"layout":"horizontal","start_x":120,"start_y":180}`
- `{"action":"group","name":"Core","files":["src/main.rs","src/utils.rs"],"color":"#BBDEFB"}`
