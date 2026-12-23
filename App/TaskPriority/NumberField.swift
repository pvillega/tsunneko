import SwiftUI

/// The one way to enter a number: a field to type it and a stepper to nudge it, kept in `range`,
/// with an optional unit after them. Put its label beside it as plain text, so it lays out the
/// same in any Form, and pass the same words as `label`, which VoiceOver reads.
struct NumberField<Format: ParseableFormatStyle>: View
where Format.FormatOutput == String, Format.FormatInput: Strideable {
  typealias Value = Format.FormatInput
  @Binding var value: Value
  let range: ClosedRange<Value>
  var step: Value.Stride
  let format: Format
  var unit: String?
  let label: Text

  init(
    _ label: Text, value: Binding<Value>, in range: ClosedRange<Value>, step: Value.Stride, format: Format,
    unit: String? = nil
  ) {
    _value = value
    self.range = range
    self.step = step
    self.format = format
    self.unit = unit
    self.label = label
  }

  var body: some View {
    HStack(spacing: 4) {
      TextField(
        value: Binding(
          get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
        format: format
      ) { label }
      .textFieldStyle(.roundedBorder)
      .labelsHidden()
      .frame(width: 56)
      .multilineTextAlignment(.trailing)
      Stepper(value: $value, in: range, step: step) { label }.labelsHidden()
      if let unit { Text(unit).foregroundStyle(.secondary) }
    }
    .fixedSize()
  }
}
