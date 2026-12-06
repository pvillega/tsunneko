# task-priority
Tool to help manage load on a GTD style but synced to calendar and reminders

Requirements and research: the Amp document linked from [docs/requirements.md](docs/requirements.md) (v2 items in section 8).

## MCP server (Codex and ChatGPT desktop)

The app bundle contains `tp-mcp`, a stdio MCP server with the tools `capture`, `now`, `today`,
`complete`, `snooze`, `status`, `list` and `clarify` (one item). It has no bulk or destructive
tools. It never opens Reminders or the database itself: it forwards every call to the running app
over a socket at `~/Library/Application Support/TaskPriority/mcp.sock` (readable only by you),
and launches the app first if it isn't running.

Register it in `~/.codex/config.toml`, using the path where the app is installed:

```toml
[mcp_servers.task-priority]
command = "/Applications/TaskPriority.app/Contents/MacOS/tp-mcp"
```

Then start a new Codex session (or restart ChatGPT desktop) and ask, for example, "capture 'renew
passport' in task-priority" or "what should I do now?". Dates in tool arguments are ISO 8601 in
local time, such as `2026-12-07T09:30`.
