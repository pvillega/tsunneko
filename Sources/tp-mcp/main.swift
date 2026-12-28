// tp-mcp: a stdio MCP server for Tsunneko (M9). It never opens Reminders or SQLite
// (R2-Q10): every tool call goes to the running app over its local socket (D3), and the app is
// launched first when the socket is missing.
import Foundation
import MCP
import TaskPriorityCore
import TaskPriorityIPC

let client = IPCClient()

// MARK: Tools (Q20; no bulk or destructive tools)

func schema(_ properties: [String: Value], required: [String] = []) -> Value {
  .object([
    "type": "object", "properties": .object(properties),
    "required": .array(required.map { .string($0) }),
  ])
}

func string(_ description: String, values: [String]? = nil) -> Value {
  var object: [String: Value] = ["type": "string", "description": .string(description)]
  if let values { object["enum"] = .array(values.map { .string($0) }) }
  return .object(object)
}

let dateNote = "ISO 8601, such as 2026-12-07T09:30; without an offset it is local time."
let taskID = string("The task id, from capture, now, today or list.")

let tools = [
  Tool(
    name: "capture",
    description: """
      Adds items to the Tsunneko inbox, one per line. Understands dates and times \
      ("tomorrow", "friday at 9:30", "due 2026-12-20"), #project and @area. Items stay in the \
      inbox until clarified.
      """,
    inputSchema: schema(["text": string("One item per line.")], required: ["text"]),
    annotations: .init(title: "Capture", destructiveHint: false)),
  Tool(
    name: "now",
    description: """
      The one thing to do next: a task with why it was picked, or a calendar commitment that \
      takes over. Also lists all-day events, projects waiting for attention and missed appointments.
      """,
    inputSchema: schema([:]),
    annotations: .init(title: "Now", readOnlyHint: true)),
  Tool(
    name: "today",
    description: "Today's commitments and all-day events, and each project's next few tasks.",
    inputSchema: schema([:]),
    annotations: .init(title: "Today", readOnlyHint: true)),
  Tool(
    name: "complete",
    description: "Marks a task done (completes its reminder). It can be reopened with status.",
    inputSchema: schema(
      [
        "id": taskID,
        "feedback": string(
          "Only for estimated tasks: how long it took compared with the estimate. Omit unless the owner answered.",
          values: EstimateFeedback.allCases.map(\.rawValue)),
      ], required: ["id"]),
    annotations: .init(title: "Complete", destructiveHint: false)),
  Tool(
    name: "snooze",
    description: "Hides a task until a time, with an optional ready-to-resume note.",
    inputSchema: schema(
      [
        "id": taskID,
        "preset": string(
          "oneHour, laterToday (+3 h), tomorrow (9:00) or nextWeek (Monday 9:00).",
          values: ["oneHour", "laterToday", "tomorrow", "nextWeek"]),
        "until": string("When the snooze ends, instead of a preset. \(dateNote)"),
        "resumeNote": string("Where you left off, shown when the task comes back."),
      ], required: ["id"]),
    annotations: .init(title: "Snooze", destructiveHint: false)),
  Tool(
    name: "status",
    description: """
      Changes a task's status. waiting and someday move its reminder to those lists; dropped \
      completes it and marks it dropped (nothing is deleted); next brings it back.
      """,
    inputSchema: schema(
      [
        "id": taskID,
        "status": string("The new status.", values: ["next", "waiting", "someday", "dropped"]),
      ],
      required: ["id", "status"]),
    annotations: .init(title: "Change status", destructiveHint: false)),
  Tool(
    name: "list",
    description: """
      Lists tasks (inbox and next actions unless statuses are given), plus the project and area \
      names usable in clarify.
      """,
    inputSchema: schema([
      "statuses": .object([
        "type": "array",
        "items": string("", values: ["inbox", "next", "waiting", "someday", "done", "dropped"]),
      ]),
      "project": string("Only tasks in this project (name or id)."),
    ]),
    annotations: .init(title: "List", readOnlyHint: true)),
  Tool(
    name: "clarify",
    description: """
      Clarifies one inbox item (GTD): next action in a project or area, waiting for someone, \
      someday, already done, or drop. Creates its reminder. Fields left out keep what capture parsed.
      """,
    inputSchema: schema(
      [
        "id": taskID,
        "outcome": string(
          "What the item is.", values: ["next", "waiting", "someday", "done", "drop"]),
        "title": string("The next action, verb first."),
        "project": string("Project name or id."),
        "area": string("Area name or id, for single actions."),
        "waitingFor": string("Who it waits on; needed for waiting."),
        "followUp": string("When to check on a waiting item. \(dateNote)"),
        "deferUntil": string("Hidden until then. \(dateNote)"),
        "deadline": string("A real deadline only. \(dateNote)"),
        "time": string("A time of day it is tied to. \(dateNote)"),
        "timedKind": string(
          "cue: shows from its time; appointment: takes over like a calendar event.",
          values: ["cue", "appointment"]),
        "estimate": .object([
          "type": "object", "description": "Minutes.",
          "properties": [
            "min": ["type": "integer"], "likely": ["type": "integer"], "max": ["type": "integer"],
          ],
          "required": ["min", "likely", "max"],
        ]),
      ], required: ["id", "outcome"]),
    annotations: .init(title: "Clarify", destructiveHint: false)),
  Tool(
    name: "goals",
    description: """
      The owner's goals: outcome (doneWhen), why it matters, area, horizon (thisYear, \
      nextTwoYears, longTerm), target year, status, the projects serving it, minutes worked on \
      them this week and the latest weekly check-in (onTrack, slow, stuck). Read-only. Goals do \
      not change what `now` picks; use them to explain why work matters or which project serves what.
      """,
    inputSchema: schema([:]),
    annotations: .init(title: "Goals", readOnlyHint: true)),
  Tool(
    name: "stats",
    description: """
      The owner's stats for one week, month or year, the same numbers as the app's Stats page. \
      A year runs from one Annual Review to the next; weeks start on the Mac's first weekday. \
      Each metric has `value` for the period so far and `previous` for the same point in the \
      previous period (the whole previous period once this one has ended). null means no data, \
      not 0. Ratios: plan.kept / plan.planned (daily), weeklyPlan.kept / weeklyPlan.planned \
      (next week's plan saved at Weekly Review), picks.finished / picks.shown. plan.unplanned \
      and weeklyPlan.unplanned count completions outside saved plans. Counts of events: \
      one task can be snoozed more than once. `groups` breaks Done and Dropped down by area, \
      project and goal where recorded. Merges are separate. Project groups also include swaps, \
      neglect and recovery. Pick outcomes can overlap; only the first source per outcome counts. \
      Streaks come last in `metrics`: \
      streak.<dailyPlanning|shutdown|taskDone|weeklyReview>.current and .best are the run and \
      best run at the end of the period (or today), in days (weeks for weeklyReview); days off \
      pause them. `goalCheckIns` groups nonzero rating counts by goal ID and local day, oldest \
      day first per goal, for the selected period. No task titles, goal names or notes. Read-only.
      """,
    inputSchema: schema(
      [
        "period": string(
          "week, month or year (the Annual Review year).", values: ["week", "month", "year"]),
        "offset": .object([
          "type": "integer",
          "description": "0 for the current period (default), -1 for the one before, and so on.",
        ]),
      ], required: ["period"]),
    annotations: .init(title: "Stats", readOnlyHint: true)),
]

// MARK: Calls

struct CaptureArgs: Decodable { var text: String }
struct CompleteArgs: Decodable {
  var id: UUID
  var feedback: EstimateFeedback?
}
struct StatusArgs: Decodable {
  var id: UUID
  var status: String
}

func decode<T: Decodable>(_ type: T.Type, _ arguments: [String: Value]?) throws -> T {
  let data = try JSONEncoder().encode(Value.object(arguments ?? [:]))
  return try IPCCoding.decoder().decode(T.self, from: data)
}

func request(_ name: String, _ arguments: [String: Value]?) throws -> IPCRequest {
  switch name {
  case "capture": return .capture(text: try decode(CaptureArgs.self, arguments).text)
  case "now": return .now
  case "today": return .today
  case "complete":
    let args = try decode(CompleteArgs.self, arguments)
    return .complete(id: args.id, feedback: args.feedback)
  case "snooze": return .snooze(try decode(SnoozeRequest.self, arguments))
  case "status":
    let args = try decode(StatusArgs.self, arguments)
    // The app refuses inbox and done with the same message (`IPCHandler`).
    guard let status = TaskItem.Status(rawValue: args.status) else {
      throw IPCError.badMessage("status must be next, waiting, someday or dropped.")
    }
    return .status(id: args.id, status: status)
  case "list": return .list(try decode(ListRequest.self, arguments))
  case "clarify": return .clarify(try decode(ClarifyRequest.self, arguments))
  case "goals": return .goals
  case "stats": return .stats(try decode(StatsRequest.self, arguments))
  default: throw IPCError.badMessage("Unknown tool \(name).")
  }
}

/// Sends the request, launching the app first when it is not running.
func forward(_ request: IPCRequest) throws -> IPCResponse {
  do {
    return try client.send(request)
  } catch IPCError.notRunning {
    try launchApp()
    let deadline = Date().addingTimeInterval(30)
    while true {
      do {
        return try client.send(request)
      } catch IPCError.notRunning where Date() < deadline {
        Thread.sleep(forTimeInterval: 0.5)
      }
    }
  }
}

/// Opens the app that contains this binary (TaskPriority.app/Contents/MacOS/tp-mcp), or the
/// installed app by bundle id. TP_DATA_DIR is passed on so a test instance uses its own data.
func launchApp() throws {
  #if os(macOS)
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let bundle = executable.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    var arguments =
      bundle.pathExtension == "app" ? [bundle.path] : ["-b", "dev.pvillega.taskpriority"]
    if let dataDir = ProcessInfo.processInfo.environment["TP_DATA_DIR"] {
      arguments = ["--env", "TP_DATA_DIR=\(dataDir)"] + arguments
    }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g"] + arguments
    try open.run()
    open.waitUntilExit()
    guard open.terminationStatus == 0 else {
      throw IPCError.badMessage(
        "Could not launch Tsunneko (open exited \(open.terminationStatus)).")
    }
  #else
    throw IPCError.notRunning(client.path)
  #endif
}

func result(_ text: String, isError: Bool = false) -> CallTool.Result {
  .init(content: [.text(text)], isError: isError)
}

func render(_ response: IPCResponse) -> CallTool.Result {
  let encoder = IPCCoding.encoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
  let value: any Encodable
  switch response {
  case .failure(let message): return result(message, isError: true)
  case .tasks(let tasks): value = tasks
  case .task(let task): value = task
  case .list(let list): value = list
  case .now(let now): value = now
  case .today(let today): value = today
  case .goals(let goals): value = goals
  case .stats(let stats): value = stats
  }
  let data = (try? encoder.encode(value)) ?? Data("null".utf8)
  return result(String(decoding: data, as: UTF8.self))
}

// MARK: Server

// Codex reads the first 512 characters of these as server-wide guidance.
let instructions = """
  Tsunneko is the owner's GTD app. For "what should I do now?" call `now` once and answer \
  from its result; for today's plan call `today`. Every tool talks to the running app; never run \
  tp-mcp from a shell. Capture new items with `capture`; use `list` before `clarify`, \
  `complete`, `snooze` or `status` when you need a task id. `goals` lists what the work is for.
  """

let server = Server(
  name: "Tsunneko", version: "0.1.0", instructions: instructions,
  capabilities: .init(tools: .init(listChanged: false)))
await server.setHandler(for: ListTools.self) { _, _ in .init(tools: tools) }
await server.setHandler(for: CallTool.self) { params, _ in
  do {
    return render(try forward(try request(params.name, params.arguments)))
  } catch {
    return result("\(error)", isError: true)
  }
}
try await server.start(transport: StdioTransport())
// Before swift-sdk 1.0 a failed connection ended the loop without an error; keep exiting cleanly.
try? await server.waitUntilFinished()
