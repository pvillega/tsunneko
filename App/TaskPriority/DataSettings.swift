import SwiftUI
import TaskPriorityApple

extension AppModel {
  /// The fake data set, when the app runs on it (Debug builds by default).
  var fakeData: FakeBridge? { bridge as? FakeBridge }

  /// Replaces the fake data set with the sample. Its identifiers are fixed, so tasks stay linked.
  func resetFakeData() -> String {
    guard let fakeData else { return "Not on fake data." }
    do {
      try fakeData.replace(with: .sample(now: AppClock.now))
      return "The fake data is back to the sample set."
    } catch {
      return "Reset failed: \(error)"
    }
  }

  /// Replaces the fake data set with a read-only copy of the real Reminders and Calendar.
  func copyRealDataIntoFake() async -> String {
    guard let fakeData else { return "Not on fake data." }
    do {
      let copy = try await EventKitBridge.copyOfRealData(now: AppClock.now)
      try fakeData.replace(with: copy)
      func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
      return
        "Copied \(count(copy.reminders.count, "reminder")), \(count(copy.lists.count, "list")) and \(count(copy.events.count, "event")). Reminders and Calendar were only read."
    } catch {
      return "Copy failed: \(error)"
    }
  }
}

/// A small badge shown while the app is on fake data.
struct FakeDataBadge: View {
  var body: some View {
    Label("Fake data", systemImage: "testtube.2")
      .font(.caption.weight(.semibold))
      .foregroundStyle(.white)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      // Dark enough behind the white text for 4.5:1 contrast.
      .background(Color.orange.mix(with: .black, by: 0.35), in: Capsule())
      .help(
        "This build uses a fake data set, not your Reminders and Calendar. See Settings > Data.")
  }
}

struct DataSettings: View {
  @Bindable var model: AppModel
  @State private var message: String?
  @State private var confirmCopy = false
  @State private var copying = false
  @State private var rebuilding = false
  @State private var rebuildStatus: LocalizedStringKey?

  var body: some View {
    Form {
      Section("Where your tasks live") {
        Text(
          "Your tasks are reminders, so they show in Reminders on all your devices, Siri can add them, and they don't depend on this app. Tsunneko sends no alerts: Reminders and Calendar do. Help › Why tasks live in Reminders explains why, and which other apps can cause double alerts."
        )
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.secondary)
      }
      if let fake = model.fakeData {
        Section {
          HStack {
            FakeDataBadge()
            Spacer()
          }
          Text(
            "This build uses a fake data set. It never reads or changes your Reminders or Calendar. Creating, completing and moving reminders works and is saved in the fake set."
          )
          .fixedSize(horizontal: false, vertical: true)
          LabeledContent("File") {
            Text(fake.fileURL.path).textSelection(.enabled).font(.caption)
          }
          HStack {
            Button("Show in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([fake.fileURL])
            }
            Button("Reset to sample data") { message = model.resetFakeData() }
            Button("Copy my real data…") { confirmCopy = true }.disabled(copying)
          }
        }
        Section("Real data") {
          Text(
            "To use the real Reminders and Calendar in a Debug build, set TP_REAL_DATA=1 in the scheme's environment (Product > Scheme > Edit Scheme > Run > Arguments). Release builds always use the real data."
          )
          .fixedSize(horizontal: false, vertical: true)
          .foregroundStyle(.secondary)
        }
      } else {
        Section("Data") {
          Text("Reminders and Calendar on this Mac (real data).")
          LabeledContent("Folder") {
            Text(model.dataDirectory.path).textSelection(.enabled).font(.caption)
          }
        }
      }
      #if APP_STORE
        Section("Earlier version") { ImportEarlierVersion(model: model) }
      #endif
      Section("Stats") {
        Text(
          "The CSV includes every day, week, month and Annual Review year, one row per number. It holds totals only, never task titles."
        )
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.secondary)
        HStack {
          Button("Export Stats as CSV…") { model.exportStatsCSV() }
          Button("Rebuild stats") {
            rebuilding = true
            rebuildStatus = "Rebuilding…"
            Task {
              do {
                try await model.rebuildStats()
                rebuildStatus = "Stats rebuilt."
              } catch {
                rebuildStatus = "Couldn’t rebuild stats. Your history is safe."
              }
              rebuilding = false
            }
          }
          .help("Recalculate all stats without changing your history.")
          if let rebuildStatus {
            Text(rebuildStatus).font(.callout).foregroundStyle(.secondary)
          }
          Spacer()
        }
        .disabled(rebuilding)
      }
      if let message {
        Text(message).font(.callout)
      }
    }
    .formStyle(.grouped)
    .confirmationDialog(
      "Replace the fake data with a copy of your real data?", isPresented: $confirmCopy
    ) {
      Button("Copy") {
        copying = true
        Task {
          message = await model.copyRealDataIntoFake()
          copying = false
        }
      }
    } message: {
      Text(
        "Reminders and Calendar are read once and never changed. macOS asks for access the first time. Tasks linked to the sample reminders become orphaned."
      )
    }
  }
}

/// Brings in the areas, projects, goals, history, snapshots and settings of the version of
/// Tsunneko built outside the Mac App Store (`DataImport`). One view for Settings › Data and
/// onboarding, so the action reads and works the same in both.
struct ImportEarlierVersion: View {
  @Bindable var model: AppModel
  @State private var confirm = false
  @State private var message: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(
        "Used Tsunneko before this version? Import its areas, projects, goals, history, snapshots and settings. The earlier version keeps its copy. Your reminders and calendars are already shared, so they are not copied."
      )
      .fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(.secondary)
      HStack {
        Button("Import from an earlier version…") { confirm = true }
        if let message {
          Text(message).font(.callout).foregroundStyle(.secondary)
        }
      }
    }
    .confirmationDialog(
      "Replace Tsunneko's data with the earlier version's?", isPresented: $confirm
    ) {
      Button("Choose Folder…") { choose() }
    } message: {
      Text(
        "Areas, projects, goals, history, snapshots and settings in this version are replaced. Reminders and Calendar are not changed. Tsunneko restarts when the copy is ready."
      )
    }
  }

  func choose() {
    guard !DataImport.otherCopyRunning else {
      message =
        "Quit the other copy of Tsunneko first, so its data doesn't change while it is copied."
      return
    }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.directoryURL = DataImport.earlierFolder
    panel.message =
      "Choose the earlier version's data folder, usually Application Support › TaskPriority."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let folder = panel.url else { return }
    do {
      try DataImport.stage(
        from: folder, into: model.dataDirectory, includeFakeData: model.fakeData != nil)
      DataImport.relaunch()
    } catch {
      message = "Import failed: \(error)"
    }
  }
}
