# Tsunneko
Tool to help manage load on a GTD style but synced to calendar and reminders.

Tsunneko was called task-priority until December 2026. The repository, Xcode project, bundle id
(`dev.pvillega.taskpriority`), app file (`TaskPriority.app`) and data folders keep that name, so
Calendar and Reminders permission and existing data carry over.

Requirements and research: the Amp document linked from [docs/requirements.md](docs/requirements.md) (v2 items in section 8).

Regression safety (test integrity check, requirement invariants, mutation testing, app snapshots and UI tests):
what shipped, the decisions behind it and links to the original proposals are in
[docs/regression-safety.md](docs/regression-safety.md).

Achievements (the badge engine, art and guide reactions): what shipped, the decisions behind it and
links to the research and launch catalogue are in [docs/achievements.md](docs/achievements.md).

## Building and running it yourself

Tsunneko is a demo codebase: it is not on the Mac App Store and there are no published builds.
You need a Mac with macOS 27 and Xcode 27, plus [XcodeGen](https://github.com/yonaskolb/XcodeGen),
which generates the Xcode project from `App/project.yml`:

```sh
brew install xcodegen
cd App && xcodegen && open TaskPriority.xcodeproj
```

The project has two app schemes built from the same sources.

| | `TaskPriority` (personal build) | `TaskPriorityAppStore` (store build) |
| --- | --- | --- |
| Sandbox | No | Yes, with Reminders and Calendar, location, an app group and read-only access to a folder you pick |
| Data folder | `~/Library/Application Support/TaskPriority/` | The app's container, `~/Library/Containers/dev.pvillega.taskpriority/` |
| MCP socket | In the data folder | In the app group's container, `~/Library/Group Containers/<team id>.dev.pvillega.taskpriority/` |
| Codex estimates and duplicates | Yes, if `codex` is installed | No; only Apple's on-device model |
| Calendar's own travel time | Read through a private API | Not read; Apple Maps estimates only |
| Privacy policy in Help | No | Yes |

**Personal build.** In Xcode, pick the `TaskPriority` scheme, set your team (a free Personal Team
works) under Signing & Capabilities so macOS keeps the Reminders and Calendar permission across
rebuilds, and run. Debug builds run on fake data (below); a Release build uses your real
Reminders and Calendar. From the command line:

```sh
xcodebuild -project App/TaskPriority.xcodeproj -scheme TaskPriority -configuration Release build
```

**Store build.** Pick the `TaskPriorityAppStore` scheme and set a team, since the app group's name
starts with the team id. Build it into its own derived-data folder, since its app file can have the
same name as the personal build's. Without a team, as in an ad-hoc build, pass the group yourself:

```sh
xcodebuild -project App/TaskPriority.xcodeproj -scheme TaskPriorityAppStore -configuration Release \
  CODE_SIGN_IDENTITY=- TP_APP_GROUP=ABCDE12345.dev.pvillega.taskpriority \
  -derivedDataPath build/appstore build
```

The store build can't see the personal build's data folder. To carry your areas, projects, goals,
history, snapshots and settings over, quit the personal build, then use Settings › Data ›
**Import from an earlier version…** (also offered on the first setup screen) and pick
`~/Library/Application Support/TaskPriority`. The personal build keeps its copy; Reminders and
Calendar are shared and not copied.

**Purchases.** Nothing is sold through Apple. `App/Tsunneko.storekit` defines the products
(mascots, yearly Supporter items and tips) in Xcode's local store, and the `TaskPriorityAppStore`
scheme uses it when run from Xcode, so purchases and restores go to that local store, with no Apple
account or App Store Connect setup (Debug › StoreKit › Manage Transactions shows and refunds them). Builds
started outside Xcode don't load it. The `StoreKitTests` scheme checks the products against the
same file:

```sh
xcodebuild -project App/TaskPriority.xcodeproj -scheme StoreKitTests CODE_SIGN_IDENTITY=- test
```

## MCP server (Codex and ChatGPT desktop)

The app bundle contains `tp-mcp`, a stdio MCP server with the tools `capture`, `now`, `today`,
`complete`, `snooze`, `status`, `list` and `clarify` (one item). It has no bulk or destructive
tools. It never opens Reminders or the database itself: it forwards every call to the running app
over a socket at `~/Library/Application Support/TaskPriority/mcp.sock` (readable only by you),
and launches the app first if it isn't running.

Register it in `~/.codex/config.toml` (the ChatGPT desktop app, Codex CLI and IDE extension share
this file), using the path where the app is installed:

```toml
[mcp_servers.tsunneko]
command = "/Applications/TaskPriority.app/Contents/MacOS/tp-mcp"
# Fail loudly at startup if the server can't start, instead of leaving Codex to improvise.
required = true
# Read-only tools (now, today, list) run without asking; the others ask first.
default_tools_approval_mode = "writes"
```

Or run `codex mcp add tsunneko -- /Applications/TaskPriority.app/Contents/MacOS/tp-mcp`.
Then start a new Codex session (or select Restart in ChatGPT desktop's MCP settings), check that
`/mcp` lists tsunneko with its tools, and ask, for example, "capture 'renew passport' in
Tsunneko" or "what should I do now in Tsunneko?". The second should be a single `now`
call. Dates in tool arguments are ISO 8601 in local time, such as `2026-12-07T09:30`.

### No sandbox setting is needed

Codex starts stdio MCP servers outside its sandbox, so `tp-mcp` can reach the app's socket with
no extra permission. Codex's sandbox applies to shell commands the model runs. If the server
isn't registered, or the session started before it was, Codex may try to run `tp-mcp` from its
shell instead; the sandbox then blocks the socket ("Operation not permitted") and Codex asks to
escalate. In that case `tp-mcp`'s error tells the model to use the MCP tools. The fix is to
register the server as above and start a new session; don't allowlist the socket for shell
commands.

## Fake data in development builds

Debug builds, such as running from Xcode, never read or write your Reminders or Calendar. They use
a fake data set (work, home, errands, someday and waiting lists; work, personal, holiday and birthday
calendars) in `~/Library/Application Support/TaskPriority-Fake/fake-data.json`, show an orange
"Fake data" badge, and keep their own preferences (bundle id `dev.pvillega.taskpriority.debug`).
Creating, completing and moving reminders works and is saved in that file.
Fake-data runs keep their preferences (list roles, settings) apart from real-data runs too.

- Settings > Data can reset the fake set to the sample, or replace it with a copy of your real
  data. The copy only reads Reminders and Calendar.
- To use the real data in a Debug build, add `TP_REAL_DATA=1` to the scheme's environment
  (Product > Scheme > Edit Scheme > Run > Arguments). It then uses
  `~/Library/Application Support/TaskPriority-Debug/`.
- Release builds always use the real data; `TP_FAKE_DATA=1` puts any build on fake data.
- To talk to a Debug build over MCP, run `tp-mcp` with
  `TP_DATA_DIR="$HOME/Library/Application Support/TaskPriority-Fake"`.
