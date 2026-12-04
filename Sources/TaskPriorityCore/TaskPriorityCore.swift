/// Platform-independent core of task-priority.
///
/// Models, prioritization, and scheduling rules live here. Do not import
/// Apple-only frameworks in this module; the macOS and iOS apps adapt
/// Calendar and Reminders data to these types.
public enum TaskPriorityCore {
  public static let version = "0.1.0"
}
