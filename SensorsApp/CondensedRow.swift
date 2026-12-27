import SwiftUI

struct RowColors {
    var title: Color
    var label: Color
    var value: Color
}

/// A reading in narrow capitals, for the science fiction looks.
struct CondensedRow: View {
    let reading: Reading
    let value: ReadingValue
    let isOn: Binding<Bool>?
    let colors: RowColors

    var body: some View {
        HStack(alignment: isOn == nil ? .firstTextBaseline : .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(reading.title.uppercased())
                    .condensedFont(.subheadline, weight: .medium)
                    .foregroundStyle(colors.title)
                if value.parts.count > 1 {
                    HStack {
                        ForEach(value.parts, id: \.label) { part in
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(part.label.uppercased())
                                    .condensedFont(.caption)
                                    .foregroundStyle(colors.label)
                                Text(part.text)
                                    .condensedFont(.title3)
                                    .monospacedDigit()
                                    .foregroundStyle(colors.value)
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if value.parts.count > 1 {
                Text(value.unit)
                    .condensedFont(.subheadline)
                    .foregroundStyle(colors.label)
            } else {
                Text(value.parts[0].text)
                    .condensedFont(.title3)
                    .monospacedDigit()
                    .foregroundStyle(colors.value)
                    .multilineTextAlignment(.trailing)
            }
            if let isOn {
                Toggle(reading.title, isOn: isOn).labelsHidden().padding(.trailing, 2)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: isOn == nil ? .combine : .contain)
    }
}
