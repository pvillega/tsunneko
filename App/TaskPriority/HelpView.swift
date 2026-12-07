import SwiftUI

/// The Help window: a sidebar of topics from `HelpContent.swift` and the selected topic's text.
struct HelpView: View {
  @Binding var selection: HelpTopic.ID?

  var body: some View {
    NavigationSplitView {
      List(selection: $selection) {
        section("Start here", HelpTopic.tutorialTopics)
        section("Guide", HelpTopic.guideTopics)
        section("Reference", HelpTopic.referenceTopics)
      }
      .navigationSplitViewColumnWidth(min: 220, ideal: 250)
    } detail: {
      if let selection {
        HelpTopicView(topic: HelpTopic.topic(selection))
      }
    }
    .frame(minWidth: 760, minHeight: 520)
    .onAppear { if selection == nil { selection = .tutorial } }
  }

  func section(_ title: LocalizedStringKey, _ topics: [HelpTopic]) -> some View {
    Section(title) {
      ForEach(topics) { topic in
        Label(topic.title, systemImage: topic.symbol).tag(topic.id)
      }
    }
  }
}

struct HelpTopicView: View {
  let topic: HelpTopic

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(topic.title).font(.title.weight(.semibold))
        ForEach(Array(topic.blocks.enumerated()), id: \.offset) { _, block in
          view(block)
        }
      }
      .frame(maxWidth: 620, alignment: .leading)
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
      .textSelection(.enabled)
    }
    .id(topic.id)
  }

  @ViewBuilder func view(_ block: HelpTopic.Block) -> some View {
    switch block {
    case .heading(let text):
      Text(text).font(.title3.weight(.semibold)).padding(.top, 6)
    case .text(let text):
      Text(text).fixedSize(horizontal: false, vertical: true)
    case .steps(let items):
      VStack(alignment: .leading, spacing: 6) {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
          row(Text("\(index + 1).").monospacedDigit(), item)
        }
      }
    case .bullets(let items):
      VStack(alignment: .leading, spacing: 6) {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in row(Text("•"), item) }
      }
    case .term(let term, let definition):
      VStack(alignment: .leading, spacing: 2) {
        Text(term).font(.headline)
        Text(definition).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  func row(_ marker: Text, _ text: LocalizedStringKey) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      marker.foregroundStyle(.secondary).frame(minWidth: 16, alignment: .trailing)
      Text(text).fixedSize(horizontal: false, vertical: true)
    }
  }
}
