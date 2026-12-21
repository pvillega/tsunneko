import Foundation
import PropertyBased
import Testing

/// Runs `body` on `count` generated inputs, like PropertyBased's `propertyCheck`.
///
/// Normal runs call `propertyCheck` itself: a fresh seed each run, shrinking and a seed to replay.
/// When `TP_PROPERTY_SEED` holds a number, as in mutation runs (`.github/mutation.sh`), every
/// property draws the same inputs from that seed on every run, so a mutant is killed only by a
/// failure that repeats, never by a lucky draw. A failure then reports the input as drawn.
func checkRule<Value, Shrink: SendableSequenceType>(
  count: Int,
  input: Generator<Value, Shrink>,
  perform body: (Value) async throws -> Void,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  guard let seed = fixedPropertySeed else {
    await propertyCheck(count: count, input: input, perform: body, sourceLocation: sourceLocation)
    return
  }
  var rng = seed
  for _ in 0..<count {
    let value = input.run(using: &rng)
    do {
      try await body(value)
    } catch {
      Issue.record(
        error, "Failure with input \(value) (TP_PROPERTY_SEED)", sourceLocation: sourceLocation)
      return
    }
  }
}

/// The generator `TP_PROPERTY_SEED` asks for, its number spread over the four words with SplitMix64.
private let fixedPropertySeed: Xoshiro? = {
  guard let text = ProcessInfo.processInfo.environment["TP_PROPERTY_SEED"] else { return nil }
  guard var state = UInt64(text) else { preconditionFailure("TP_PROPERTY_SEED must be a number") }
  func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
  return Xoshiro(seed: (next(), next(), next(), next()))
}()
