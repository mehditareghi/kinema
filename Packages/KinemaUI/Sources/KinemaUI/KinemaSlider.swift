import SwiftUI

/// A native slider everywhere SwiftUI provides one, with a focusable remote-friendly
/// equivalent on tvOS where `Slider` is unavailable.
struct KinemaSlider: View {
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double?
    private let onEditingChanged: (Bool) -> Void

    init(
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double? = nil,
        onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        _value = value
        self.range = range
        self.step = step
        self.onEditingChanged = onEditingChanged
    }

    var body: some View {
        #if os(tvOS)
        HStack(spacing: 16) {
            adjustmentButton(systemImage: "minus", direction: -1)

            ProgressView(
                value: min(max(value, range.lowerBound), range.upperBound) - range.lowerBound,
                total: max(range.upperBound - range.lowerBound, 0.001)
            )
            .progressViewStyle(.linear)

            adjustmentButton(systemImage: "plus", direction: 1)
        }
        #else
        if let step {
            Slider(value: $value, in: range, step: step, onEditingChanged: onEditingChanged)
        } else {
            Slider(value: $value, in: range, onEditingChanged: onEditingChanged)
        }
        #endif
    }

    #if os(tvOS)
    private func adjustmentButton(systemImage: String, direction: Double) -> some View {
        Button {
            onEditingChanged(true)
            value = min(max(value + direction * resolvedStep, range.lowerBound), range.upperBound)
            onEditingChanged(false)
        } label: {
            Image(systemName: systemImage)
                .frame(width: 44, height: 30)
        }
        .buttonStyle(.bordered)
        .disabled(direction < 0 ? value <= range.lowerBound : value >= range.upperBound)
    }

    private var resolvedStep: Double {
        if let step { return step }
        let span = range.upperBound - range.lowerBound
        switch span {
        case ...2: return 0.05
        case ...10: return 0.1
        case ...100: return 1
        default: return max(1, span / 100)
        }
    }
    #endif
}
