import Testing

@testable import TaskPriorityCore

@Test func moduleLoads() {
  #expect(TaskPriorityCore.version == "0.1.0")
}
