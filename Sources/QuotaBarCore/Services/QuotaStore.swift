import AppKit
import Combine
import Foundation
import ServiceManagement

public enum QuotaAlertLevel: Sendable {
    case normal
    case warning
    case critical
}

@MainActor
public final class QuotaStore: ObservableObject {
    @Published public private(set) var snapshots: [ProviderID: ProviderSnapshot] = [
        .codex: ProviderSnapshot(provider: .codex, status: .idle),
        .antigravity: ProviderSnapshot(provider: .antigravity, status: .idle)
    ]
    @Published public var settings: AppSettings {
        didSet {
            QuotaLogger.configure(
                enabled: settings.loggingEnabled,
                maxSizeMB: settings.logMaxSizeMB,
                maxBackups: settings.logMaxBackups
            )
            persistSettings()
            if oldValue.refreshIntervalMinutes != settings.refreshIntervalMinutes {
                reschedulePollingTimer()
            }
        }
    }
    @Published public private(set) var isRefreshing: Bool = false
    @Published public private(set) var now: Date = Date()
    @Published public private(set) var updateState: AppUpdateState = .idle
    @Published public private(set) var analytics: DashboardAnalytics = .empty()
    @Published public private(set) var isLoadingAnalytics: Bool = false
    @Published public private(set) var launchAtLoginEnabled: Bool = false

    private let tokenScanner = TokenLogScanner()
    private var cachedTokenEvents: [TokenUsageEvent]?
    private var cachedTokenCutoff: Date?

    private var pollTimer: Timer?
    private var clockTimer: Timer?
    private var updateTimer: Timer?
    private var retryTimers: [ProviderID: Timer] = [:]
    private var consecutiveErrorCounts: [ProviderID: Int] = [:]

    private static var configDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("quota", isDirectory: true)
    }

    private static var settingsURL: URL {
        configDirectoryURL.appendingPathComponent("settings.json")
    }

    private static var cacheURL: URL {
        configDirectoryURL.appendingPathComponent("snapshots.json")
    }

    public init() {
        let loaded = Self.loadSettings()
        self.settings = loaded
        QuotaLogger.configure(
            enabled: loaded.loggingEnabled,
            maxSizeMB: loaded.logMaxSizeMB,
            maxBackups: loaded.logMaxBackups
        )
        self.launchAtLoginEnabled = Self.readLaunchAtLoginStatus()
        QuotaLogger.info("QuotaStore initialized (refreshInterval=\(loaded.refreshIntervalMinutes)m, enabled=\(loaded.enabledProviders.map(\.rawValue).joined(separator: ",")))", category: "store")
        if let cached = Self.loadCachedSnapshots() {
            for (k, v) in cached {
                self.snapshots[k] = v
            }
        }
        startClockTimer()
        reschedulePollingTimer()
        startUpdateCheckTimer()

        Task {
            await refreshAll()
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            _ = await self?.checkForUpdates(userInitiated: false)
        }
    }

    public func snapshot(for provider: ProviderID) -> ProviderSnapshot {
        snapshots[provider] ?? ProviderSnapshot(provider: provider, status: .idle)
    }

    public func refreshAll() async {
        guard !isRefreshing else { return }
        let active = settings.activeProviders
        cancelAllRetryTimers()
        guard !active.isEmpty else {
            now = Date()
            return
        }

        isRefreshing = true
        now = Date()

        let codexEnabled = active.contains(.codex)
        let agyEnabled = active.contains(.antigravity)
        let codexPath = settings.customCodexPath
        let agyPath = settings.customAgyPath
        let fetchTime = Date()

        async let codexSnap: ProviderSnapshot? = codexEnabled
            ? CodexProvider.fetchSnapshot(customPath: codexPath, now: fetchTime)
            : nil
        async let agySnap: ProviderSnapshot? = agyEnabled
            ? AntigravityProvider.fetchSnapshot(customPath: agyPath, now: fetchTime)
            : nil

        let (cResult, aResult) = await (codexSnap, agySnap)

        if let cResult { applyFetchResult(cResult) }
        if let aResult { applyFetchResult(aResult) }

        now = Date()
        isRefreshing = false
        persistCache()
    }

    /// Refreshes a single provider (used by exponential-backoff retries and manual per-agent refresh).
    public func refreshProvider(_ provider: ProviderID) async {
        guard settings.isProviderEnabled(provider) else { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        retryTimers[provider]?.invalidate()
        retryTimers[provider] = nil
        now = Date()

        let fetchTime = Date()
        let result: ProviderSnapshot
        switch provider {
        case .codex:
            result = await CodexProvider.fetchSnapshot(customPath: settings.customCodexPath, now: fetchTime)
        case .antigravity:
            result = await AntigravityProvider.fetchSnapshot(customPath: settings.customAgyPath, now: fetchTime)
        }

        applyFetchResult(result)

        now = Date()
        isRefreshing = false
        persistCache()
    }

    // MARK: - Agent Configuration Helpers

    public func setProviderEnabled(_ provider: ProviderID, enabled: Bool) {
        var updated = settings
        if enabled {
            if !updated.enabledProviders.contains(provider) {
                updated.enabledProviders.append(provider)
            }
            if !updated.isProviderEnabled(updated.selectedProvider) {
                updated.selectedProvider = provider
            }
        } else {
            updated.enabledProviders.removeAll { $0 == provider }
            retryTimers[provider]?.invalidate()
            retryTimers[provider] = nil
            consecutiveErrorCounts[provider] = 0
            if updated.selectedProvider == provider, let fallback = updated.activeProviders.first {
                updated.selectedProvider = fallback
            }
        }
        settings = updated

        if enabled {
            Task { @MainActor [weak self] in
                await self?.refreshProvider(provider)
            }
        }
    }

    public func updateCustomPath(_ path: String, for provider: ProviderID) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.customPath(for: provider) != trimmed else { return }
        var updated = settings
        updated.setCustomPath(trimmed, for: provider)
        settings = updated

        if settings.isProviderEnabled(provider) {
            Task { @MainActor [weak self] in
                await self?.refreshProvider(provider)
            }
        }
    }

    public func detectedBinaryPath(for provider: ProviderID) -> String? {
        switch provider {
        case .codex:
            return BinaryLocator.findCodex(customPath: "")
        case .antigravity:
            return BinaryLocator.findAgy(customPath: "")
        }
    }

    public func resolvedBinaryPath(for provider: ProviderID) -> String? {
        switch provider {
        case .codex:
            return BinaryLocator.findCodex(customPath: settings.customCodexPath)
        case .antigravity:
            return BinaryLocator.findAgy(customPath: settings.customAgyPath)
        }
    }

    private func applyFetchResult(_ result: ProviderSnapshot) {
        Self.logFetchResult(result)
        let provider = result.provider
        snapshots[provider] = Self.mergeSnapshot(previous: snapshots[provider], incoming: result)

        switch result.status {
        case .error:
            let count = (consecutiveErrorCounts[provider] ?? 0) + 1
            consecutiveErrorCounts[provider] = count
            scheduleExponentialBackoffRetry(for: provider, failureCount: count)
        case .ready, .needsAuth, .cliMissing:
            consecutiveErrorCounts[provider] = 0
            retryTimers[provider]?.invalidate()
            retryTimers[provider] = nil
        case .idle, .loading:
            break
        }
    }

    private func cancelAllRetryTimers() {
        for timer in retryTimers.values {
            timer.invalidate()
        }
        retryTimers.removeAll()
    }

    private func scheduleExponentialBackoffRetry(for provider: ProviderID, failureCount: Int) {
        retryTimers[provider]?.invalidate()
        let pollSeconds = TimeInterval(max(1, settings.refreshIntervalMinutes) * 60)
        let delay = Self.retryBackoffSeconds(forFailureCount: failureCount, maxIntervalSeconds: pollSeconds)
        QuotaLogger.info(
            "Scheduling \(provider.rawValue) retry #\(failureCount) in \(Int(delay))s (exponential backoff)",
            category: "store"
        )
        retryTimers[provider] = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshProvider(provider)
            }
        }
    }

    /// Exponential backoff schedule for transient `.error` retries:
    /// 1st failure -> 15s, 2nd -> 30s, 3rd -> 60s, 4th -> 120s, 5th+ -> capped at min(300s, pollInterval).
    public nonisolated static func retryBackoffSeconds(
        forFailureCount count: Int,
        maxIntervalSeconds: TimeInterval = 300
    ) -> TimeInterval {
        guard count > 0 else { return 0 }
        let base: TimeInterval = 15
        let exponent = min(count - 1, 5)
        let raw = base * pow(2.0, Double(exponent))
        let cap = min(300.0, max(base, maxIntervalSeconds))
        return min(raw, cap)
    }

    private nonisolated static func logFetchResult(_ snap: ProviderSnapshot) {
        let name = snap.provider.rawValue
        switch snap.status {
        case .ready:
            QuotaLogger.info("\(name) refresh ok (\(snap.windows.count) windows, plan=\(snap.planLabel ?? "nil"))", category: "store")
        case .needsAuth(let msg):
            QuotaLogger.warning("\(name) needsAuth: \(msg)", category: "store")
        case .cliMissing(let hint):
            QuotaLogger.warning("\(name) cliMissing: \(hint)", category: "store")
        case .error(let msg):
            QuotaLogger.error("\(name) error: \(msg)", category: "store")
        case .idle, .loading:
            break
        }
    }

    public func loadAnalytics(
        timeRange: DashboardTimeRange,
        providerFilter: ProviderFilter,
        modelFilter: String? = nil,
        forceRescan: Bool = false
    ) async {
        let currentNow = Date()
        let cutoff = currentNow.addingTimeInterval(-timeRange.durationSeconds)

        // Reuse in-memory scanned token events when switching tabs, time ranges, or models
        // so the UI transitions instantaneously without flashing loading indicators.
        if !forceRescan,
           let cachedEvents = cachedTokenEvents,
           let cachedCutoff = cachedTokenCutoff,
           cachedCutoff <= cutoff {
            let filteredEvents = cachedEvents.filter { $0.timestamp >= cutoff }
            self.analytics = DashboardAnalyticsEngine.buildAnalytics(
                tokenEvents: filteredEvents,
                probeSamples: [],
                timeRange: timeRange,
                providerFilter: providerFilter,
                modelFilter: modelFilter,
                now: currentNow
            )
            return
        }

        isLoadingAnalytics = true
        let scanner = tokenScanner
        // Scan the full 30-day window once so switching between Day / Week / Month is instant
        let scanCutoff = currentNow.addingTimeInterval(-DashboardTimeRange.days30.durationSeconds)

        let scannedEvents = await Task.detached(priority: .userInitiated) {
            scanner.scanEvents(since: scanCutoff)
        }.value

        self.cachedTokenEvents = scannedEvents
        self.cachedTokenCutoff = scanCutoff

        let filteredEvents = scannedEvents.filter { $0.timestamp >= cutoff }
        self.analytics = DashboardAnalyticsEngine.buildAnalytics(
            tokenEvents: filteredEvents,
            probeSamples: [],
            timeRange: timeRange,
            providerFilter: providerFilter,
            modelFilter: modelFilter,
            now: currentNow
        )
        self.isLoadingAnalytics = false
    }

    // MARK: - Menu Bar Weekly Watermark Indicator

    /// Returns the Green / Yellow / Red weekly watermark level for `settings.selectedProvider`,
    /// or `nil` when the indicator option is turned off, the selected provider is disabled, or weekly usage has not loaded yet.
    /// Watermarks (remaining %):
    /// - Green (`.normal`): > 25% remaining (< 75% used)
    /// - Yellow (`.warning`): 11% – 25% remaining (75% – 89% used)
    /// - Red (`.critical`): <= 10% remaining (>= 90% used)
    public var selectedWeeklyWatermark: QuotaAlertLevel? {
        guard settings.showWeeklyIndicator else { return nil }
        guard settings.isProviderEnabled(settings.selectedProvider) else { return nil }
        guard let used = snapshots[settings.selectedProvider]?.peakWeeklyUsedPercent else {
            return nil
        }
        if used >= 90 { return .critical }
        if used >= 75 { return .warning }
        return .normal
    }

    // MARK: - Launch at Login (SMAppService)

    private static func readLaunchAtLoginStatus() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = Self.readLaunchAtLoginStatus()
    }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        launchAtLoginEnabled = Self.readLaunchAtLoginStatus()
        QuotaLogger.info("Launch at Login set to \(launchAtLoginEnabled)", category: "settings")
    }

    // MARK: - Onboarding / Auth Actions

    public func openTerminalToInstallAgy() {
        let cmd = #"curl -fsSL https://antigravity.google/cli/install.sh | bash && echo "" && echo "Installed! Starting agy for sign-in..." && ~/.local/bin/agy"#
        runCommandInTerminalApp(cmd)
    }

    public func openAgyAppOrLogin() {
        let appURL = URL(fileURLWithPath: "/Applications/Antigravity.app")
        if let path = BinaryLocator.findAgy(customPath: settings.customAgyPath) {
            QuotaLogger.info("User triggered manual agy sign-in in Terminal: \(path)", category: "auth")
            runCommandInTerminalApp(path)
        } else if FileManager.default.fileExists(atPath: appURL.path) {
            QuotaLogger.info("User triggered manual Antigravity.app launch for sign-in", category: "auth")
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    public func openLogFile() {
        QuotaLogger.ensureLogFileExists()
        NSWorkspace.shared.open(QuotaLogger.logFileURL)
    }

    public func revealLogFileInFinder() {
        QuotaLogger.ensureLogFileExists()
        NSWorkspace.shared.activateFileViewerSelecting([QuotaLogger.logFileURL])
    }

    public func clearLogs() {
        QuotaLogger.clearLogs()
    }

    public func openChatGPTApp() {
        let codexAppURL = URL(fileURLWithPath: "/Applications/Codex.app")
        let chatGPTAppURL = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        if let path = BinaryLocator.findCodex(customPath: settings.customCodexPath),
           !path.contains(".app/Contents/") {
            runCommandInTerminalApp("\(path) login")
        } else if FileManager.default.fileExists(atPath: codexAppURL.path) {
            NSWorkspace.shared.openApplication(at: codexAppURL, configuration: NSWorkspace.OpenConfiguration())
        } else if FileManager.default.fileExists(atPath: chatGPTAppURL.path) {
            NSWorkspace.shared.openApplication(at: chatGPTAppURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func runCommandInTerminalApp(_ command: String) {
        let tmpDir = FileManager.default.temporaryDirectory
        let scriptURL = tmpDir.appendingPathComponent("quota-helper.command")
        let scriptBody = """
        #!/bin/zsh
        clear
        echo "=== Quota Setup ==="
        \(command)
        """
        do {
            try scriptBody.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            NSWorkspace.shared.open(scriptURL)
        } catch {
            NSSound.beep()
        }
    }

    // MARK: - Resilient Snapshot Merging

    /// Preserves the last known usage windows whenever a refresh fails (whether due to outdated auth
    /// or a temporary CLI/network error), attaches `refreshWarning`, and clears the warning automatically
    /// as soon as a subsequent refresh succeeds.
    public nonisolated static func mergeSnapshot(previous: ProviderSnapshot?, incoming: ProviderSnapshot) -> ProviderSnapshot {
        // Success: clear any prior refreshWarning and preserve known plan tier if incoming fell back to generic "AGY"
        if incoming.status == .ready {
            var clean = incoming
            clean.refreshWarning = nil
            if (clean.planLabel == nil || clean.planLabel == "AGY"),
               let prevPlan = previous?.planLabel,
               prevPlan != "AGY" {
                clean.planLabel = prevPlan
            }
            return clean
        }

        // Failure: if we have previous valid usage windows, keep showing them and surface a warning banner
        if let previous, !previous.windows.isEmpty {
            var retained = previous
            retained.status = .ready
            switch incoming.status {
            case .needsAuth(let message):
                retained.refreshWarning = message
            case .error(let message):
                retained.refreshWarning = Self.conciseErrorWarning(from: message)
            case .cliMissing(let installHint):
                retained.refreshWarning = installHint
            default:
                break
            }
            return retained
        }

        return incoming
    }

    public nonisolated static func conciseErrorWarning(from rawMessage: String) -> String {
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Refresh failed (temporary error). Retrying automatically."
        }
        let lower = trimmed.lowercased()
        if lower.contains("error sending request") || lower.contains("network") || lower.contains("connection") {
            return "Network error fetching usage. Retrying automatically."
        }
        return trimmed
    }

    private func startClockTimer() {
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.now = Date()
            }
        }
    }

    private func reschedulePollingTimer() {
        pollTimer?.invalidate()
        let seconds = TimeInterval(max(1, settings.refreshIntervalMinutes) * 60)
        pollTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshAll()
            }
        }
    }

    // MARK: - Serverless GitHub Releases Update Check & Self-Update

    private func startUpdateCheckTimer() {
        updateTimer?.invalidate()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = await self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    @discardableResult
    public func checkForUpdates(userInitiated: Bool) async -> AppUpdateState {
        if case .updating = updateState {
            return updateState
        }
        let previousAvailable: ReleaseAssetInfo? = {
            if case .updateAvailable(let info) = updateState { return info }
            return nil
        }()

        if userInitiated {
            updateState = .checking
        }

        do {
            if let latest = try await UpdateService.fetchLatestUpdate() {
                updateState = .updateAvailable(latest)
            } else {
                updateState = userInitiated
                    ? .upToDate(version: UpdateService.currentAppVersion)
                    : .idle
            }
        } catch {
            if let previousAvailable {
                updateState = .updateAvailable(previousAvailable)
            } else if userInitiated {
                updateState = .failed(message: error.localizedDescription)
            } else {
                updateState = .idle
            }
        }
        return updateState
    }

    public func installAvailableUpdate(_ release: ReleaseAssetInfo) async throws {
        updateState = .updating(version: release.version)
        do {
            try await UpdateService.stageAndLaunchReplacement(for: release)
            NSApplication.shared.terminate(nil)
        } catch {
            updateState = .updateAvailable(release)
            throw error
        }
    }

    private static func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    private func persistSettings() {
        do {
            try FileManager.default.createDirectory(at: Self.configDirectoryURL, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(settings)
            try data.write(to: Self.settingsURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }

    private static func loadCachedSnapshots() -> [ProviderID: ProviderSnapshot]? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let list = try? decoder.decode([ProviderSnapshot].self, from: data) else { return nil }
        var dict: [ProviderID: ProviderSnapshot] = [:]
        for item in list {
            dict[item.provider] = item
        }
        return dict
    }

    private func persistCache() {
        do {
            try FileManager.default.createDirectory(at: Self.configDirectoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let list = ProviderID.allCases.compactMap { snapshots[$0] }
            let data = try encoder.encode(list)
            try data.write(to: Self.cacheURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }
}
