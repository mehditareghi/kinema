import SwiftUI

/// Keeps watch-date editing useful on Apple TV, where SwiftUI's DatePicker is unavailable.
struct KinemaDatePicker: View {
    let title: String
    @Binding var selection: Date
    let range: ClosedRange<Date>?

    init(_ title: String, selection: Binding<Date>, in range: ClosedRange<Date>? = nil) {
        self.title = title
        _selection = selection
        self.range = range
    }

    var body: some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                Spacer()
                Text(selection.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Button("Previous day") { adjustDay(by: -1) }
                    .disabled(!canAdjustDay(by: -1))
                Button("Now") { selection = clamped(Date()) }
                Button("Next day") { adjustDay(by: 1) }
                    .disabled(!canAdjustDay(by: 1))
            }
            .buttonStyle(.bordered)
        }
        #else
        if let range {
            DatePicker(
                title,
                selection: $selection,
                in: range,
                displayedComponents: [.date, .hourAndMinute]
            )
        } else {
            DatePicker(
                title,
                selection: $selection,
                displayedComponents: [.date, .hourAndMinute]
            )
        }
        #endif
    }

    #if os(tvOS)
    private func canAdjustDay(by amount: Int) -> Bool {
        guard let date = Calendar.current.date(byAdding: .day, value: amount, to: selection) else { return false }
        return range?.contains(date) ?? true
    }

    private func adjustDay(by amount: Int) {
        guard let date = Calendar.current.date(byAdding: .day, value: amount, to: selection) else { return }
        selection = clamped(date)
    }

    private func clamped(_ date: Date) -> Date {
        guard let range else { return date }
        return min(max(date, range.lowerBound), range.upperBound)
    }
    #endif
}
