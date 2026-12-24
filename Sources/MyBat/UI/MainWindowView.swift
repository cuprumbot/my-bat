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
    @Published var showSystemBreakdown = false
    @Published var showHardwareBreakdown = false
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
                .padding(.horizontal, 26)
                .padding(.top, 22)
                .padding(.bottom, 18)

            Divider()

            columnHeader
                .padding(.horizontal, 26)
                .padding(.vertical, 11)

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
                                    .padding(.vertical, 8)
                                    .padding(.horizontal, 26)
                            }
                            if let system = summary.macOSSystem {
                                macOSSystemSection(system, maxBarPercent: maxBarPercent)
                            }
                            if let hardware = summary.screenAndHardware {
                                if summary.macOSSystem != nil {
                                    rowDivider
                                }
                                screenAndHardwareSection(hardware, maxBarPercent: maxBarPercent)
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .frame(minWidth: 620, minHeight: 480)
        .confirmationDialog(
            "Reset battery usage?",
            isPresented: $uiState.showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                viewModel.resetNow()
                uiState.showSmallSpenders = false
                uiState.showSystemBreakdown = false
                uiState.showHardwareBreakdown = false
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
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(summary.currentBattery.actualPercent)%")
                        .font(.system(size: 42, weight: .semibold))
                        .monospacedDigit()
                    Text(summary.currentBattery.stateLabel.statusDescription)
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(.secondary)
                }

                Text(summarySubtitle)
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            HStack(spacing: 12) {
                Button {
                    uiState.showResetConfirmation = true
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 16))
                }
                .controlSize(.large)

                Button {
                    uiState.showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17))
                }
                .controlSize(.large)
                .help("Settings")
                .accessibilityLabel("Settings")
            }
        }
    }

    private var columnHeader: some View {
        HStack(spacing: 16) {
            Text("App")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                uiState.sortColumn = .used
            } label: {
                HStack(spacing: 4) {
                    Text("Used")
                    if uiState.sortColumn == .used {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(uiState.sortColumn == .used ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 88, alignment: .trailing)

            Button {
                uiState.sortColumn = .rate
            } label: {
                HStack(spacing: 4) {
                    Text("Rate")
                    if uiState.sortColumn == .rate {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(uiState.sortColumn == .rate ? .primary : .secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 102, alignment: .trailing)
        }
    }

    private func usageRow(_ item: AppUsage, maxBarPercent: Double, isMuted: Bool) -> some View {
        let ratio = maxBarPercent > 0 ? min(1, max(0, item.percentOfBattery / maxBarPercent)) : 0

        return HStack(spacing: 16) {
            rowIcon(for: item)

            VStack(alignment: .leading, spacing: 6) {
                Text(item.displayName)
                    .font(.system(size: 19))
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
                                .frame(width: max(3, proxy.size.width * ratio))
                        }
                    }
                }
                .frame(height: 5.5)
            }

            Text(UsageFormatting.percent(item.percentOfBattery))
                .font(.system(size: 19, weight: isMuted ? .regular : .medium))
                .foregroundStyle(isMuted ? .secondary : .primary)
                .monospacedDigit()
                .frame(width: 88, alignment: .trailing)

            Text(UsageFormatting.rate(item.percentPerHour))
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 102, alignment: .trailing)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func rowIcon(for item: AppUsage) -> some View {
        switch item.kind {
        case .app:
            if let icon = viewModel.icon(for: item) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
            } else {
                Image(systemName: "app")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
            }
        case .macOSSystem:
            Image(systemName: "gearshape")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
        case .screenAndHardware:
            Image(systemName: "display")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
        }
    }

    @ViewBuilder
    private func macOSSystemSection(_ system: AppUsage, maxBarPercent: Double) -> some View {
        let items = summary.systemBreakdown
        if items.isEmpty {
            usageRow(system, maxBarPercent: maxBarPercent, isMuted: true)
        } else {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    uiState.showSystemBreakdown.toggle()
                }
            } label: {
                expandableHeaderRow(
                    system,
                    symbolName: "gearshape",
                    isExpanded: uiState.showSystemBreakdown,
                    maxBarPercent: maxBarPercent
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if uiState.showSystemBreakdown {
                ForEach(items) { item in
                    Divider()
                        .padding(.leading, 94)
                        .padding(.trailing, 26)
                    breakdownSubRow(
                        name: item.displayName,
                        symbolName: item.isRemainder ? "ellipsis.circle" : "gearshape.2",
                        percent: item.percentOfBattery,
                        rate: item.percentPerHour,
                        isPrimary: !item.isRemainder,
                        maxBarPercent: max(system.percentOfBattery, 0.1)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func screenAndHardwareSection(_ hardware: AppUsage, maxBarPercent: Double) -> some View {
        let items = summary.hardwareBreakdown
        if items.isEmpty {
            usageRow(hardware, maxBarPercent: maxBarPercent, isMuted: true)
        } else {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    uiState.showHardwareBreakdown.toggle()
                }
            } label: {
                expandableHeaderRow(
                    hardware,
                    symbolName: "display",
                    isExpanded: uiState.showHardwareBreakdown,
                    maxBarPercent: maxBarPercent
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if uiState.showHardwareBreakdown {
                ForEach(items) { item in
                    Divider()
                        .padding(.leading, 94)
                        .padding(.trailing, 26)
                    breakdownSubRow(
                        name: item.displayName,
                        symbolName: item.symbolName,
                        percent: item.percentOfBattery,
                        rate: item.percentPerHour,
                        isPrimary: item.isMeasured,
                        maxBarPercent: max(hardware.percentOfBattery, 0.1)
                    )
                }
            }
        }
    }

    private func expandableHeaderRow(
        _ item: AppUsage,
        symbolName: String,
        isExpanded: Bool,
        maxBarPercent: Double
    ) -> some View {
        let ratio = maxBarPercent > 0 ? min(1, max(0, item.percentOfBattery / maxBarPercent)) : 0

        return HStack(spacing: 16) {
            Image(systemName: symbolName)
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.system(size: 19))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.35))
                        if ratio > 0 {
                            Capsule()
                                .fill(Color.secondary.opacity(0.45))
                                .frame(width: max(3, proxy.size.width * ratio))
                        }
                    }
                }
                .frame(height: 5.5)
            }

            Text(UsageFormatting.percent(item.percentOfBattery))
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 88, alignment: .trailing)

            Text(UsageFormatting.rate(item.percentPerHour))
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 102, alignment: .trailing)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 12)
    }

    private func breakdownSubRow(
        name: String,
        symbolName: String,
        percent: Double,
        rate: Double?,
        isPrimary: Bool,
        maxBarPercent: Double
    ) -> some View {
        let ratio = maxBarPercent > 0 ? min(1, max(0, percent / maxBarPercent)) : 0

        return HStack(spacing: 12) {
            Image(systemName: symbolName)
                .font(.system(size: 15))
                .foregroundStyle(.tertiary)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 5) {
                Text(name)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.28))
                        if ratio > 0 {
                            Capsule()
                                .fill(isPrimary ? Color.secondary.opacity(0.55) : Color.secondary.opacity(0.30))
                                .frame(width: max(2, proxy.size.width * ratio))
                        }
                    }
                }
                .frame(height: 4)
            }

            Text(UsageFormatting.percent(percent))
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 88, alignment: .trailing)

            Text(UsageFormatting.rate(rate))
                .font(.system(size: 15))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .frame(width: 102, alignment: .trailing)
        }
        .padding(.leading, 60)
        .padding(.trailing, 26)
        .padding(.vertical, 9)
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
            HStack(spacing: 8) {
                Image(systemName: uiState.showSmallSpenders ? "chevron.down" : "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 17))
                Spacer()
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .padding(.horizontal, 26)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        Text("No battery drain yet. Usage will appear as apps consume power on battery.")
            .font(.system(size: 18))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 48)
            .padding(.vertical, 80)
            .frame(maxWidth: .infinity)
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 72)
            .padding(.trailing, 26)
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
