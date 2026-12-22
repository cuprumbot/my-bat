import AppKit
import MyBatCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsUIState: ObservableObject {
    @Published var launchAtLogin = LoginItemManager.isEnabled
    @Published var loginError: String?
    @Published var availableApps: [InstalledAppOption] = []
}

struct SettingsView: View {
    @ObservedObject var viewModel: MyBatViewModel
    @ObservedObject var uiState: SettingsUIState
    @Environment(\.dismiss) private var dismiss

    private let thresholdOptions: [Double] = [0.1, 0.5, 1.0]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    watchlistSection
                    Divider()
                    thresholdSection
                    Divider()
                    startupSection
                }
                .padding(18)
            }
        }
        .frame(width: 420, height: 460)
        .onAppear {
            uiState.availableApps = viewModel.availableAppsToAdd()
            uiState.launchAtLogin = LoginItemManager.isEnabled
        }
    }

    private var watchlistSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Always Show If Used")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Menu {
                    ForEach(uiState.availableApps) { app in
                        Button(app.name) {
                            viewModel.addWatchlistBundleId(app.bundleId)
                            uiState.availableApps = viewModel.availableAppsToAdd()
                        }
                    }
                    if !uiState.availableApps.isEmpty {
                        Divider()
                    }
                    Button("Choose App…") {
                        chooseAppFromPanel()
                    }
                } label: {
                    Label("Add App", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Text("Apps listed here bypass the small-spender threshold in the full view whenever they consume energy in the current session.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                if viewModel.settings.watchlistBundleIds.isEmpty {
                    Text("No apps configured.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 10)
                } else {
                    ForEach(Array(viewModel.settings.watchlistBundleIds.enumerated()), id: \.element) { index, bundleId in
                        if index > 0 {
                            Divider()
                        }
                        HStack(spacing: 8) {
                            if let icon = viewModel.icon(forBundleId: bundleId) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 16, height: 16)
                            } else {
                                Image(systemName: "app")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, height: 16)
                            }

                            Text(viewModel.displayName(forBundleId: bundleId))
                                .font(.system(size: 13))
                                .lineLimit(1)

                            Spacer()

                            Button {
                                viewModel.removeWatchlistBundleId(bundleId)
                                uiState.availableApps = viewModel.availableAppsToAdd()
                            } label: {
                                Image(systemName: "minus.circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove from always-show list")
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            )
        }
    }

    private var thresholdSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Hide Small Spenders")
                    .font(.subheadline.weight(.semibold))
                Text("Collapse non-listed apps below this usage in the full view.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            Picker("Hide below", selection: Binding(
                get: { viewModel.settings.hideThresholdPercent },
                set: { viewModel.setHideThreshold($0) }
            )) {
                ForEach(thresholdOptions, id: \.self) { value in
                    Text(String(format: "%.1f%%", value)).tag(value)
                }
            }
            .labelsHidden()
            .frame(width: 86)
        }
    }

    private var startupSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Launch at Login", isOn: Binding(
                get: { uiState.launchAtLogin },
                set: { newValue in
                    uiState.loginError = nil
                    do {
                        try LoginItemManager.setEnabled(newValue)
                        uiState.launchAtLogin = LoginItemManager.isEnabled
                    } catch {
                        uiState.launchAtLogin = LoginItemManager.isEnabled
                        uiState.loginError = error.localizedDescription
                    }
                }
            ))
            .font(.subheadline.weight(.semibold))
            .disabled(!LoginItemManager.isInstalledInApplications)

            if !LoginItemManager.isInstalledInApplications {
                Text("Move MyBat.app to /Applications to enable Launch at Login.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if LoginItemManager.requiresApproval {
                Text("Approve MyBat in System Settings → General → Login Items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let loginError = uiState.loginError {
                Text(loginError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func chooseAppFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add"

        if panel.runModal() == .OK,
           let url = panel.url,
           let bundle = Bundle(url: url),
           let bundleId = bundle.bundleIdentifier {
            viewModel.addWatchlistBundleId(bundleId)
            uiState.availableApps = viewModel.availableAppsToAdd()
        }
    }
}
