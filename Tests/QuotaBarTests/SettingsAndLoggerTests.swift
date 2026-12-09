import Foundation
import QuotaBarCore
import Testing

@Suite("Settings & Logger Tests")
struct SettingsAndLoggerTests {

    @Test("AppSettings decodes legacy JSON with all providers enabled and logging defaults")
    func appSettingsLegacyDecodingDefaults() throws {
        let legacyJSON = """
        {
            "providerOrder": ["antigravity", "codex"],
            "selectedProvider": "antigravity",
            "showWeeklyIndicator": false,
            "refreshIntervalMinutes": 15,
            "customCodexPath": "/opt/custom/codex",
            "customAgyPath": ""
        }
        """
        let data = try #require(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)

        #expect(decoded.providerOrder == [.antigravity, .codex])
        #expect(decoded.enabledProviders == ProviderID.allCases)
        #expect(decoded.activeProviders == [.antigravity, .codex])
        #expect(decoded.selectedProvider == .antigravity)
        #expect(decoded.showWeeklyIndicator == false)
        #expect(decoded.refreshIntervalMinutes == 15)
        #expect(decoded.customCodexPath == "/opt/custom/codex")
        #expect(decoded.loggingEnabled == true)
        #expect(decoded.logMaxSizeMB == 1)
        #expect(decoded.logMaxBackups == 3)
    }

    @Test("AppSettings preserves manual enabledProviders and logging rotation settings")
    func appSettingsRoundTripWithDisabledProviderAndLogging() throws {
        var settings = AppSettings(
            providerOrder: [.codex, .antigravity],
            enabledProviders: [.codex],
            selectedProvider: .codex,
            showWeeklyIndicator: true,
            refreshIntervalMinutes: 30,
            customCodexPath: "/usr/local/bin/codex",
            customAgyPath: "/usr/local/bin/agy",
            loggingEnabled: false,
            logMaxSizeMB: 5,
            logMaxBackups: 5
        )

        #expect(settings.isProviderEnabled(.codex) == true)
        #expect(settings.isProviderEnabled(.antigravity) == false)
        #expect(settings.activeProviders == [.codex])

        settings.setCustomPath("/tmp/codex", for: .codex)
        #expect(settings.customPath(for: .codex) == "/tmp/codex")

        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded == settings)
    }

    @Test("QuotaLogger rotates multi-generation backups and prunes oldest files")
    func quotaLoggerMultiFileRotationAndClear() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("quota-logger-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let activeURL = tempDir.appendingPathComponent("quota.log")
        let backup1 = QuotaLogger.rotatedLogFileURL(index: 1, directory: tempDir)
        let backup2 = QuotaLogger.rotatedLogFileURL(index: 2, directory: tempDir)
        let backup3 = QuotaLogger.rotatedLogFileURL(index: 3, directory: tempDir)

        // Write generation 1 and rotate (maxBackups = 2)
        try Data("gen-1-payload".utf8).write(to: activeURL)
        QuotaLogger.rotateLogsIfNeeded(in: tempDir, maxBytes: 5, maxBackups: 2)
        #expect(!fm.fileExists(atPath: activeURL.path))
        #expect(try String(contentsOf: backup1, encoding: .utf8) == "gen-1-payload")

        // Write generation 2 and rotate -> gen-2 becomes .1, gen-1 shifts to .2
        try Data("gen-2-payload".utf8).write(to: activeURL)
        QuotaLogger.rotateLogsIfNeeded(in: tempDir, maxBytes: 5, maxBackups: 2)
        #expect(try String(contentsOf: backup1, encoding: .utf8) == "gen-2-payload")
        #expect(try String(contentsOf: backup2, encoding: .utf8) == "gen-1-payload")
        #expect(!fm.fileExists(atPath: backup3.path))

        // Write generation 3 and rotate -> gen-3 becomes .1, gen-2 becomes .2, gen-1 pruned
        try Data("gen-3-payload".utf8).write(to: activeURL)
        QuotaLogger.rotateLogsIfNeeded(in: tempDir, maxBytes: 5, maxBackups: 2)
        #expect(try String(contentsOf: backup1, encoding: .utf8) == "gen-3-payload")
        #expect(try String(contentsOf: backup2, encoding: .utf8) == "gen-2-payload")
        #expect(!fm.fileExists(atPath: backup3.path))

        #expect(QuotaLogger.totalLogBytes(in: tempDir) > 0)

        QuotaLogger.clearLogs(in: tempDir)
        #expect(QuotaLogger.totalLogBytes(in: tempDir) == 0)
    }
}
