import SwiftUI

struct BatteryCard: View {
    let battery: BatteryReading

    private var charging: Bool { battery.status == .charging }

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: charging ? "battery.100percent.bolt" : "battery.100percent")
                .font(.system(size: 21))
                .foregroundStyle(ocean)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text("Battery").font(.system(size: 14, weight: .semibold))
                Text(battery.status.rawValue)
                    .font(.system(size: 12))
                    .foregroundStyle(charging ? ocean : Color.secondary)
            }

            Spacer()

            if let percent = battery.percent {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(percent, format: .percent.scale(1))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    ProgressView(value: Double(percent), total: 100)
                        .frame(width: 84)
                        .accessibilityHidden(true)
                }
                .accessibilityLabel("Battery level")
                .accessibilityValue("\(percent) percent")
            }

            if charging {
                Divider().frame(height: 30)
                VStack(alignment: .trailing, spacing: 5) {
                    Text(battery.wattsLabel ?? "Unavailable")
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ocean)
                    Text("Charging power").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .help("Estimated power going into the battery")
            }
        }
        .padding(16)
        .background(panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(ocean.opacity(0.15)))
    }
}
