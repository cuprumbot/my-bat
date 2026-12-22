import MyBatCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var viewModel: MyBatViewModel
    let onOpenFullView: () -> Void
    let onQuit: () -> Void

    private var summary: UsageSummary { viewModel.summary }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

            Divider()

            appsSection
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

            if summary.macOSSystem != nil || summary.screenAndHardware != nil {
                Divider()

                overheadSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }

            Divider()

            footerSection
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
        .frame(width: 316)
    }

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Battery")
                    .font(.headline)
                Text(subtitleText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 1) {
                Text("\(summary.currentBattery.displayPercent)%")
                    .font(.system(size: 20, weight: .semibold))
                    .monospacedDigit()
                Text(UsageFormatting.dropPercent(summary.batteryDropPercent))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var appsSection: some View {
        VStack(spacing: 6) {
            if summary.topApps.isEmpty {
                Text("No app usage recorded yet on battery.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                ForEach(summary.topApps) { app in
                    usageRow(
                        name: app.displayName,
                        icon: viewModel.icon(for: app),
                        systemSymbol: "app",
                        percent: app.percentOfBattery,
                        rate: app.percentPerHour,
                        isMuted: false
                    )
                }
            }
        }
    }

    private var overheadSection: some View {
        VStack(spacing: 6) {
            if let system = summary.macOSSystem {
                usageRow(
                    name: system.displayName,
                    icon: nil,
                    systemSymbol: "gearshape",
                    percent: system.percentOfBattery,
                    rate: system.percentPerHour,
                    isMuted: true
                )
            }
            if let hardware = summary.screenAndHardware {
                usageRow(
                    name: hardware.displayName,
                    icon: nil,
                    systemSymbol: "display",
                    percent: hardware.percentOfBattery,
                    rate: hardware.percentPerHour,
                    isMuted: true
                )
            }
        }
    }

    private func usageRow(
        name: String,
        icon: NSImage?,
        systemSymbol: String,
        percent: Double,
        rate: Double?,
        isMuted: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: systemSymbol)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }

            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(isMuted ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Text(UsageFormatting.percent(percent))
                .font(.system(size: 13, weight: isMuted ? .regular : .medium))
                .foregroundStyle(isMuted ? .secondary : .primary)
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)

            Text(UsageFormatting.rate(rate))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 60, alignment: .trailing)
        }
    }

    private var footerSection: some View {
        HStack {
            Button("Open Full View…", action: onOpenFullView)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.primary)

            Spacer()

            Button("Quit", action: onQuit)
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var subtitleText: String {
        let start = UsageFormatting.sessionStartTime(summary.sessionStart)
        let elapsed = UsageFormatting.duration(summary.elapsedSessionSeconds)
        switch summary.currentBattery.stateLabel {
        case .battery:
            return "Since \(start) · \(elapsed)"
        case .charging:
            return "Charging · since \(start)"
        case .plugged:
            return "Plugged in · since \(start)"
        }
    }
}
