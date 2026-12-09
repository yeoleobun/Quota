import AppKit
import Combine
import QuotaBarCore
import SwiftUI

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var launchAtLoginError: String? = nil
    @Published var logSizeBytes: UInt64 = QuotaLogger.totalLogBytes()
    @Published var isCheckingUpdates: Bool = false
    @Published var updateMessage: String? = nil
    @Published var draftPaths: [ProviderID: String] = [:]
    @Published var detectedPaths: [ProviderID: String?] = [:]

    func sync(with store: QuotaStore) {
        store.refreshLaunchAtLoginStatus()
        refreshLogSize()
        for provider in ProviderID.allCases {
            draftPaths[provider] = store.settings.customPath(for: provider)
            detectedPaths[provider] = store.detectedBinaryPath(for: provider)
        }
    }

    func refreshLogSize() {
        logSizeBytes = QuotaLogger.totalLogBytes()
    }

    func refreshDetectedPath(for provider: ProviderID, store: QuotaStore) {
        detectedPaths[provider] = store.detectedBinaryPath(for: provider)
    }

    func draftPath(for provider: ProviderID, store: QuotaStore) -> String {
        draftPaths[provider] ?? store.settings.customPath(for: provider)
    }
}

private struct IntChoice: Hashable, Identifiable {
    let value: Int
    let title: String
    var id: Int { value }
}

private let refreshIntervalChoices: [IntChoice] = [
    IntChoice(value: 2, title: "2m"),
    IntChoice(value: 5, title: "5m"),
    IntChoice(value: 15, title: "15m"),
    IntChoice(value: 30, title: "30m")
]

private let logMaxSizeChoices: [IntChoice] = [
    IntChoice(value: 1, title: "1 MB"),
    IntChoice(value: 5, title: "5 MB"),
    IntChoice(value: 10, title: "10 MB")
]

private let logBackupChoices: [IntChoice] = [
    IntChoice(value: 1, title: "1"),
    IntChoice(value: 3, title: "3"),
    IntChoice(value: 5, title: "5")
]

struct SettingsView: View {
    @ObservedObject var store: QuotaStore
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                agentsSection
                generalSection
                loggingSection
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.sync(with: store)
        }
    }

    // MARK: - Agents Section

    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AGENTS")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.4)
                Spacer()
                Text("\(store.settings.activeProviders.count) of \(ProviderID.allCases.count) enabled")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 12) {
                ForEach(store.settings.providerOrder) { provider in
                    AgentConfigCard(store: store, viewModel: viewModel, provider: provider)
                }
            }
        }
    }

    // MARK: - General Section

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GENERAL")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.4)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                // Refresh Interval
                settingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Refresh Interval")
                            .font(.subheadline.weight(.medium))
                        Text("How often Quota polls enabled agents for usage updates")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    SlidingPillPicker(
                        options: refreshIntervalChoices,
                        selection: Binding(
                            get: {
                                refreshIntervalChoices.first(where: { $0.value == store.settings.refreshIntervalMinutes })
                                    ?? refreshIntervalChoices[1]
                            },
                            set: { store.settings.refreshIntervalMinutes = $0.value }
                        ),
                        label: { $0.title },
                        segmentWidth: 48,
                        segmentHeight: 24
                    )
                }

                rowDivider

                // Launch at Login
                settingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Launch at Login")
                            .font(.subheadline.weight(.medium))
                        Text("Automatically start Quota when you log in to macOS")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let err = viewModel.launchAtLoginError {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.launchAtLoginEnabled },
                        set: { newValue in
                            viewModel.launchAtLoginError = nil
                            do {
                                try store.setLaunchAtLogin(newValue)
                            } catch {
                                viewModel.launchAtLoginError = "Could not update login item: \(error.localizedDescription)"
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                rowDivider

                // Weekly Indicator Dot
                settingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Menu Bar Weekly Indicator")
                            .font(.subheadline.weight(.medium))
                        Text("Show a green, yellow, or red dot on the menu bar icon for weekly quota")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.settings.showWeeklyIndicator },
                        set: { store.settings.showWeeklyIndicator = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                rowDivider

                // App Version & Updates
                settingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Updates")
                            .font(.subheadline.weight(.medium))
                        Text(updateSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    updateActionButton
                }
            }
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }

    // MARK: - Logging Section

    private var loggingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("LOGGING")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(0.4)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                // Enable File Logging
                settingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable File Logging")
                            .font(.subheadline.weight(.medium))
                        Text("Write diagnostic logs to ~/.config/quota/quota.log")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.settings.loggingEnabled },
                        set: { store.settings.loggingEnabled = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if store.settings.loggingEnabled {
                    rowDivider

                    // Max Log File Size
                    settingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rotation Size Limit")
                                .font(.subheadline.weight(.medium))
                            Text("Rotate quota.log once it reaches this size")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        SlidingPillPicker(
                            options: logMaxSizeChoices,
                            selection: Binding(
                                get: {
                                    logMaxSizeChoices.first(where: { $0.value == store.settings.logMaxSizeMB })
                                        ?? logMaxSizeChoices[0]
                                },
                                set: { store.settings.logMaxSizeMB = $0.value }
                            ),
                            label: { $0.title },
                            segmentWidth: 56,
                            segmentHeight: 24
                        )
                    }

                    rowDivider

                    // Max Rotated Backups
                    settingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Rotated Backups to Keep")
                                .font(.subheadline.weight(.medium))
                            Text("Number of archived log files (quota.log.1 … .N) retained on disk")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        SlidingPillPicker(
                            options: logBackupChoices,
                            selection: Binding(
                                get: {
                                    logBackupChoices.first(where: { $0.value == store.settings.logMaxBackups })
                                        ?? logBackupChoices[1]
                                },
                                set: { store.settings.logMaxBackups = $0.value }
                            ),
                            label: { $0.title },
                            segmentWidth: 44,
                            segmentHeight: 24
                        )
                    }
                }

                rowDivider

                // Log File Actions
                settingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Log Files")
                            .font(.subheadline.weight(.medium))
                        Text("Current size: \(ByteCountFormatter.string(fromByteCount: Int64(viewModel.logSizeBytes), countStyle: .file))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Button("Open Log") {
                            store.openLogFile()
                            viewModel.refreshLogSize()
                        }
                        .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 10, cornerRadius: 7))

                        Button("Reveal") {
                            store.revealLogFileInFinder()
                        }
                        .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 10, cornerRadius: 7))

                        Button("Clear") {
                            store.clearLogs()
                            viewModel.refreshLogSize()
                        }
                        .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 10, cornerRadius: 7))
                        .disabled(viewModel.logSizeBytes == 0)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
    }

    // MARK: - Helpers

    private func settingsRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            content()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var rowDivider: some View {
        Divider()
            .opacity(0.45)
            .padding(.leading, 16)
    }

    private var updateSubtitle: String {
        if let updateMessage = viewModel.updateMessage {
            return updateMessage
        }
        switch store.updateState {
        case .updateAvailable(let release):
            return "Quota v\(release.version) is available (current: v\(UpdateService.currentAppVersion))"
        case .updating(let version):
            return "Downloading and installing v\(version)…"
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate(let version):
            return "You’re up to date (v\(version))"
        case .failed(let message):
            return "Update check failed: \(message)"
        case .idle:
            return "Current version: v\(UpdateService.currentAppVersion)"
        }
    }

    @ViewBuilder
    private var updateActionButton: some View {
        switch store.updateState {
        case .updateAvailable(let release):
            Button("Update to v\(release.version)") {
                Task {
                    do {
                        try await store.installAvailableUpdate(release)
                    } catch {
                        viewModel.updateMessage = "Update failed: \(error.localizedDescription)"
                    }
                }
            }
            .buttonStyle(AccentPillButtonStyle(height: 26, horizontalPadding: 11, cornerRadius: 7))

        case .checking, .updating:
            ProgressView()
                .controlSize(.small)

        default:
            Button("Check for Updates") {
                viewModel.updateMessage = nil
                viewModel.isCheckingUpdates = true
                Task {
                    _ = await store.checkForUpdates(userInitiated: true)
                    viewModel.isCheckingUpdates = false
                }
            }
            .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 10, cornerRadius: 7))
            .disabled(viewModel.isCheckingUpdates)
        }
    }
}

// MARK: - Per-Agent Configuration Card

private struct AgentConfigCard: View {
    @ObservedObject var store: QuotaStore
    @ObservedObject var viewModel: SettingsViewModel
    let provider: ProviderID

    private var isEnabled: Bool {
        store.settings.isProviderEnabled(provider)
    }

    private var snapshot: ProviderSnapshot {
        store.snapshot(for: provider)
    }

    private var detectedPath: String? {
        viewModel.detectedPaths[provider] ?? nil
    }

    private var draftPathBinding: Binding<String> {
        Binding(
            get: { viewModel.draftPath(for: provider, store: store) },
            set: { viewModel.draftPaths[provider] = $0 }
        )
    }

    private var currentDraftPath: String {
        viewModel.draftPath(for: provider, store: store)
    }

    private var accentColor: Color {
        provider == .codex
            ? Color(red: 0.14, green: 0.68, blue: 0.46)
            : Color(red: 0.25, green: 0.47, blue: 0.96)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top Row: Icon + Name + Status Pill + Enable Toggle
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isEnabled ? accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                        .frame(width: 32, height: 32)
                    Image(systemName: provider == .codex ? "terminal.fill" : "sparkles")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isEnabled ? accentColor : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(provider.displayName)
                            .font(.subheadline.weight(.semibold))

                        statusBadge

                        if isEnabled, let plan = snapshot.planLabel, !plan.isEmpty {
                            Text(plan)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(accentColor.opacity(0.12), in: Capsule())
                        }
                    }

                    if isEnabled {
                        if let email = snapshot.accountEmail, !email.isEmpty {
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let bin = snapshot.binaryPath ?? detectedPath {
                            Text(bin)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else {
                            Text("CLI not detected automatically")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Disabled — hidden from menu bar and usage dashboard")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if isEnabled {
                    Button {
                        Task {
                            await store.refreshProvider(provider)
                            viewModel.refreshDetectedPath(for: provider, store: store)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 0, minWidth: 26, cornerRadius: 7))
                    .disabled(store.isRefreshing)
                    .help("Refresh \(provider.displayName) status")
                }

                Toggle("", isOn: Binding(
                    get: { isEnabled },
                    set: { store.setProviderEnabled(provider, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            if isEnabled {
                Divider().opacity(0.45)

                // Auth / Error Warning Banner with inline resolution action
                if let issue = activeIssue {
                    HStack(spacing: 10) {
                        Image(systemName: issue.isWarning ? "exclamationmark.triangle.fill" : "person.crop.circle.badge.exclamationmark")
                            .font(.system(size: 13))
                            .foregroundStyle(issue.isWarning ? .orange : .red)

                        Text(issue.message)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 8)

                        Button(issue.actionTitle) {
                            handleIssueAction(issue.action)
                        }
                        .buttonStyle(AccentPillButtonStyle(tint: issue.isWarning ? .orange : accentColor, height: 26, horizontalPadding: 11, cornerRadius: 7))
                    }
                    .padding(10)
                    .background((issue.isWarning ? Color.orange : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke((issue.isWarning ? Color.orange : Color.red).opacity(0.22), lineWidth: 0.75)
                    )
                }

                // CLI Binary Path (Auto-detected + Manual Override)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("CLI Binary Path")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let detected = detectedPath {
                            Text("Auto: \(detected)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    HStack(spacing: 6) {
                        TextField(
                            detectedPath ?? "Auto-detect from PATH",
                            text: draftPathBinding
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit {
                            commitPath()
                        }

                        if currentDraftPath.trimmingCharacters(in: .whitespacesAndNewlines) != store.settings.customPath(for: provider) {
                            Button("Apply") {
                                commitPath()
                            }
                            .buttonStyle(AccentPillButtonStyle(tint: accentColor, height: 26, horizontalPadding: 11, cornerRadius: 7))
                        }

                        Button("Browse…") {
                            browseForBinary()
                        }
                        .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 10, cornerRadius: 7))

                        if !store.settings.customPath(for: provider).isEmpty || !currentDraftPath.isEmpty {
                            Button("Auto") {
                                viewModel.draftPaths[provider] = ""
                                store.updateCustomPath("", for: provider)
                                viewModel.refreshDetectedPath(for: provider, store: store)
                            }
                            .buttonStyle(SubtlePillButtonStyle(height: 26, horizontalPadding: 10, cornerRadius: 7))
                            .help("Reset to automatic CLI detection")
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - Status & Auth Helpers

    private enum IssueAction {
        case signInCodex
        case signInAgy
        case installAgy
        case retryRefresh
    }

    private struct ActiveIssue {
        let message: String
        let actionTitle: String
        let action: IssueAction
        let isWarning: Bool
    }

    private var activeIssue: ActiveIssue? {
        switch snapshot.status {
        case .needsAuth(let msg):
            return ActiveIssue(
                message: msg,
                actionTitle: provider == .codex ? "Sign In" : "Sign in via Terminal",
                action: provider == .codex ? .signInCodex : .signInAgy,
                isWarning: false
            )
        case .cliMissing(let hint):
            if provider == .antigravity {
                return ActiveIssue(
                    message: hint,
                    actionTitle: "Install agy CLI",
                    action: .installAgy,
                    isWarning: true
                )
            } else {
                return ActiveIssue(
                    message: hint,
                    actionTitle: "Open ChatGPT.app",
                    action: .signInCodex,
                    isWarning: true
                )
            }
        case .error(let msg):
            return ActiveIssue(
                message: QuotaStore.conciseErrorWarning(from: msg),
                actionTitle: "Retry",
                action: .retryRefresh,
                isWarning: true
            )
        case .ready:
            if let warning = snapshot.refreshWarning, !warning.isEmpty {
                let lower = warning.lowercased()
                if lower.contains("sign in") || lower.contains("auth") || lower.contains("login") {
                    return ActiveIssue(
                        message: warning,
                        actionTitle: provider == .codex ? "Sign In" : "Sign in via Terminal",
                        action: provider == .codex ? .signInCodex : .signInAgy,
                        isWarning: false
                    )
                }
                return ActiveIssue(
                    message: warning,
                    actionTitle: "Retry",
                    action: .retryRefresh,
                    isWarning: true
                )
            }
            return nil
        case .idle, .loading:
            return nil
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        let (label, color): (String, Color) = {
            guard isEnabled else { return ("Disabled", .secondary) }
            switch snapshot.status {
            case .ready where snapshot.refreshWarning == nil:
                return ("Connected", .green)
            case .ready:
                return ("Warning", .orange)
            case .needsAuth:
                return ("Auth Required", .red)
            case .cliMissing:
                return ("CLI Missing", .orange)
            case .error:
                return ("Error", .orange)
            case .idle, .loading:
                return ("Checking…", .secondary)
            }
        }()

        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
    }

    private func handleIssueAction(_ action: IssueAction) {
        switch action {
        case .signInCodex:
            store.openChatGPTApp()
        case .signInAgy:
            store.openAgyAppOrLogin()
        case .installAgy:
            store.openTerminalToInstallAgy()
        case .retryRefresh:
            Task { await store.refreshProvider(provider) }
        }
    }

    private func commitPath() {
        store.updateCustomPath(currentDraftPath, for: provider)
        viewModel.refreshDetectedPath(for: provider, store: store)
    }

    private func browseForBinary() {
        let panel = NSOpenPanel()
        panel.title = "Select \(provider.displayName) CLI Binary"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let existing = store.resolvedBinaryPath(for: provider) {
            panel.directoryURL = URL(fileURLWithPath: existing).deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.draftPaths[provider] = url.path
            commitPath()
        }
    }
}
