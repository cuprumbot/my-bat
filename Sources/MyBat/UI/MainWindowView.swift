import MyBatCore
import SwiftUI

enum UsageSortColumn {
    case used
    case rate
}

@MainActor
final class MainWindowUIState: ObservableObject {
    @Published var sortColumn: UsageSortColumn = .used
    @Published var showSmallSpenders = false
    @Published var showResetConfirmation = false
    @Published var showSettingsSheet = false
}

struct MainWindowView: View {
    @ObservedObject var viewModel: MyBatViewModel
    @ObservedObject var uiState: MainWindowUIState
    @ObservedObject var settingsState: SettingsUIState

    private var summary: UsageSummary { viewModel.summary }

    var body: some View {
        let partition = viewModel.fullViewPartition()
        let visibleApps = sorted(partition.visible)
        let hiddenApps = sorted(partition.hidden)
        let maxBarPercent = maxBarReference(visibleApps: visibleApps, hiddenApps: hiddenApps)

        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 14)

            Divider()

            columnHeader
                .padding(.horizontal, 20)
                .padding(.vertical, 8)

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    if visibleApps.isEmpty && hiddenApps.isEmpty && summary.macOSSystem == nil && summary.screenAndHardware == nil {
                        emptyState
                    } else {
                        ForEach(Array(visibleApps.enumerated()), id: \.element.id) { index, app in
                            if index > 0 {
                                rowDivider
                            }
                            usageRow(app, maxBarPercent: maxBarPercent, isMuted: false)
                        }

                        if !hiddenApps.isEmpty {
                            if !visibleApps.isEmpty {
                                rowDivider
                            }
                            smallSpendersToggle(count: hiddenApps.count)
                            if uiState.showSmallSpenders {
                                ForEach(hiddenApps) { app in
                                    rowDivider
                                    usageRow(app, maxBarPercent: maxBarPercent, isMuted: false)
                                }
                            }
                        }

                        if summary.macOSSystem != nil || summary.screenAndHardware != nil {
                            if !visibleApps.isEmpty || !hiddenApps.isEmpty {
                                Divider()
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 20)
                            }
                            if let system = summary.macOSSystem {
                                usageRow(system, maxBarPercent: maxBarPercent, isMuted: true)
                            }
                            if let hardware = summary.screenAndHardware {
                                if summary.macOSSystem != nil {
                                    rowDivider
                                }
                                usageRow(hardware, maxBarPercent: maxBarPercent, isMuted: true)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .frame(minWidth: 460, minHeight: 380)
        .confirmationDialog(
            "Reset battery usage?",
            isPresented: $uiState.showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                viewModel.resetNow()
                uiState.showSmallSpenders = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears current session totals and starts tracking from now.")
        }
        .sheet(isPresented: $uiState.showSettingsSheet) {
            SettingsView(viewModel: viewModel, uiState: settingsState)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(summary.currentBattery.displayPercent)%")
                        .font(.system(size: 28, weight: .semibold))
                        .monospacedDigit()
                    Text(summary.currentBattery.stateLabel.statusDescription)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Text(summarySubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    uiState.showResetConfirmation = true
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
                .controlSize(.regular)

                Button {
                    uiState.showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .controlSize(.regular)
                .help("Settings")
                .accessibilityLabel("Settings")
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 12) {
            Text("App")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                uiState.sortColumn = .used
            } label: {
                HStack(spacing: 3) {
                    Text("Used")
                    if uiState.sortColumn == .used {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(uiState.sortColumn == .used ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 60, alignment: .trailing)

            Button {
                uiState.sortColumn = .rate
            } label: {
                HStack(spacing: 3) {
                    Text("Rate")
                    if uiState.sortColumn == .rate {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(uiState.sortColumn == .rate ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 68, alignment: .trailing)
        }
    }

    private func usageRow(_ item: AppUsage, maxBarPercent: Double, isMuted: Bool) -> some View {
        let ratio = maxBarPercent > 0 ? min(1, max(0, item.percentOfBattery / maxBarPercent)) : 0

        return HStack(spacing: 12) {
            rowIcon(for: item)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .font(.system(size: 13))
                    .foregroundStyle(isMuted ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.35))
                        if ratio > 0 {
                            Capsule()
                                .fill(isMuted ? Color.secondary.opacity(0.45) : Color.accentColor.opacity(0.75))
                                .frame(width: max(2, proxy.size.width * ratio))
                        }
                    }
                }
                .frame(height: 3.5)
            }

            Text(UsageFormatting.percent(item.percentOfBattery))
                .font(.system(size: 13, weight: isMuted ? .regular : .medium))
                .foregroundStyle(isMuted ? .secondary : .primary)
                .monospacedDigit()
                .frame(width: 60, alignment: .trailing)

            Text(UsageFormatting.rate(item.percentPerHour))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func rowIcon(for item: AppUsage) -> some View {
        switch item.kind {
        case .app:
            if let icon = viewModel.icon(for: item) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "app")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
        case .macOSSystem:
            Image(systemName: "gearshape")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
        case .screenAndHardware:
            Image(systemName: "display")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
        }
    }

    private func smallSpendersToggle(count: Int) -> some View {
        let thresholdText = String(format: "%.1f%%", viewModel.settings.hideThresholdPercent)
        let label = uiState.showSmallSpenders
            ? "Hide \(count) small \(count == 1 ? "spender" : "spenders")"
            : "Show \(count) small \(count == 1 ? "spender" : "spenders") (< \(thresholdText))"

        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                uiState.showSmallSpenders.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: uiState.showSmallSpenders ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 12)
                Text(label)
                    .font(.system(size: 12))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        Text("No battery drain yet. Usage will appear as apps consume power on battery.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 36)
            .padding(.vertical, 64)
            .frame(maxWidth: .infinity)
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 52)
            .padding(.trailing, 20)
    }

    private var summarySubtitle: String {
        let start = UsageFormatting.sessionStartTime(summary.sessionStart)
        let elapsed = UsageFormatting.duration(summary.elapsedSessionSeconds)
        let drop = UsageFormatting.dropPercent(summary.batteryDropPercent)
        return "\(drop) used since \(start) · \(elapsed) awake"
    }

    private func sorted(_ apps: [AppUsage]) -> [AppUsage] {
        switch uiState.sortColumn {
        case .used:
            return apps.sorted {
                if $0.percentOfBattery != $1.percentOfBattery {
                    return $0.percentOfBattery > $1.percentOfBattery
                }
                return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        case .rate:
            return apps.sorted {
                switch ($0.percentPerHour, $1.percentPerHour) {
                case let (a?, b?) where a != b:
                    return a > b
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    if $0.percentOfBattery != $1.percentOfBattery {
                        return $0.percentOfBattery > $1.percentOfBattery
                    }
                    return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                }
            }
        }
    }

    private func maxBarReference(visibleApps: [AppUsage], hiddenApps: [AppUsage]) -> Double {
        let apps = uiState.showSmallSpenders ? visibleApps + hiddenApps : visibleApps
        let maxApp = apps.map(\.percentOfBattery).max() ?? 0
        let maxSys = summary.macOSSystem?.percentOfBattery ?? 0
        let maxHw = summary.screenAndHardware?.percentOfBattery ?? 0
        return max(maxApp, maxSys, maxHw, 0.1)
    }
}
