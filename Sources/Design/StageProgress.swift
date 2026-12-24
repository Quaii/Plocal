import SwiftUI

/// A bar when the work can be measured, and a spinner when it can't.
struct StageProgress: View {
    let stage: TranscribingStage

    var body: some View {
        if let part = stage.part {
            ProgressView(value: min(max(part, 0), 1)) {
                HStack { StatusLine(text: stage.label); Spacer(); Text(part, format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary).monospacedDigit() }
            }
            .animation(.steady, value: part)
        } else { StatusLine(text: stage.label) }
    }
}
