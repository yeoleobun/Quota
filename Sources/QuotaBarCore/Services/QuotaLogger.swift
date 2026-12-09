import Foundation
import OSLog

/// Lightweight thread-safe file + OSLog logger for Quota.
/// Writes rotated logs to `~/.config/quota/quota.log`.
public enum QuotaLogger {
    private static let lock = NSLock()
    private static var _isFileLoggingEnabled: Bool = true
    private static var _maxLogBytes: UInt64 = 1_048_576 // 1 MB
    private static var _maxRotatedFiles: Int = 3
    private static let osLogger = Logger(subsystem: "local.quota.app", category: "Quota")

    private static let timestampFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static var logDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("quota", isDirectory: true)
    }

    public static var logFileURL: URL {
        logDirectoryURL.appendingPathComponent("quota.log")
    }

    public static var rotatedLogFileURL: URL {
        rotatedLogFileURL(index: 1)
    }

    public static func rotatedLogFileURL(index: Int, directory: URL? = nil) -> URL {
        let dir = directory ?? logDirectoryURL
        return dir.appendingPathComponent("quota.log.\(index)")
    }

    /// Updates runtime file logging and rotation parameters.
    public static func configure(enabled: Bool, maxSizeMB: Int, maxBackups: Int) {
        lock.lock()
        _isFileLoggingEnabled = enabled
        _maxLogBytes = UInt64(max(1, maxSizeMB)) * 1_048_576
        _maxRotatedFiles = max(1, maxBackups)
        lock.unlock()
    }

    public static var isFileLoggingEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isFileLoggingEnabled
    }

    public static func info(_ message: String, category: String = "app") {
        osLogger.info("[\(category, privacy: .public)] \(message, privacy: .public)")
        appendLine(level: "INFO", category: category, message: message)
    }

    public static func warning(_ message: String, category: String = "app") {
        osLogger.warning("[\(category, privacy: .public)] \(message, privacy: .public)")
        appendLine(level: "WARN", category: category, message: message)
    }

    public static func error(_ message: String, category: String = "app") {
        osLogger.error("[\(category, privacy: .public)] \(message, privacy: .public)")
        appendLine(level: "ERROR", category: category, message: message)
    }

    /// Ensures the log file exists on disk so it can be opened from the UI.
    public static func ensureLogFileExists() {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logFileURL.path) {
            fm.createFile(atPath: logFileURL.path, contents: nil)
        }
    }

    /// Removes the active log file and all rotated backup files.
    public static func clearLogs(in directory: URL? = nil) {
        lock.lock()
        defer { lock.unlock() }
        let dir = directory ?? logDirectoryURL
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in entries where url.lastPathComponent == "quota.log" || url.lastPathComponent.hasPrefix("quota.log.") {
            try? fm.removeItem(at: url)
        }
    }

    /// Returns total disk usage in bytes across `quota.log` and all rotated backups.
    public static func totalLogBytes(in directory: URL? = nil) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let dir = directory ?? logDirectoryURL
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: UInt64 = 0
        for url in entries where url.lastPathComponent == "quota.log" || url.lastPathComponent.hasPrefix("quota.log.") {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += UInt64(max(0, size))
            }
        }
        return total
    }

    /// Rotates `quota.log` into `quota.log.1`, shifting older backups up to `maxBackups`.
    public static func rotateLogsIfNeeded(
        in directory: URL,
        maxBytes: UInt64,
        maxBackups: Int
    ) {
        let fm = FileManager.default
        let activeURL = directory.appendingPathComponent("quota.log")
        guard let attrs = try? fm.attributesOfItem(atPath: activeURL.path),
              let size = attrs[.size] as? UInt64,
              size >= maxBytes else {
            return
        }

        let keep = max(1, maxBackups)
        // Remove oldest backup and any stale backups beyond `keep`
        if let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in entries where url.lastPathComponent.hasPrefix("quota.log.") {
                let suffix = url.lastPathComponent.dropFirst("quota.log.".count)
                if let idx = Int(suffix), idx >= keep {
                    try? fm.removeItem(at: url)
                }
            }
        }

        // Shift backups from (keep - 1) down to 1 -> (idx + 1)
        if keep > 1 {
            for idx in stride(from: keep - 1, through: 1, by: -1) {
                let src = rotatedLogFileURL(index: idx, directory: directory)
                let dst = rotatedLogFileURL(index: idx + 1, directory: directory)
                if fm.fileExists(atPath: src.path) {
                    try? fm.removeItem(at: dst)
                    try? fm.moveItem(at: src, to: dst)
                }
            }
        }

        let firstBackup = rotatedLogFileURL(index: 1, directory: directory)
        try? fm.removeItem(at: firstBackup)
        try? fm.moveItem(at: activeURL, to: firstBackup)
    }

    private static func appendLine(level: String, category: String, message: String) {
        lock.lock()
        let enabled = _isFileLoggingEnabled
        let maxBytes = _maxLogBytes
        let maxBackups = _maxRotatedFiles
        lock.unlock()

        guard enabled else { return }

        let sanitized = message
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        let ts = timestampFormatter.string(from: Date())
        let line = "[\(ts)] [\(level)] [\(category)] \(sanitized)\n"
        guard let data = line.data(using: .utf8) else { return }

        lock.lock()
        defer { lock.unlock() }

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
            rotateLogsIfNeeded(in: logDirectoryURL, maxBytes: maxBytes, maxBackups: maxBackups)

            if !fm.fileExists(atPath: logFileURL.path) {
                fm.createFile(atPath: logFileURL.path, contents: data)
            } else {
                let handle = try FileHandle(forWritingTo: logFileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        } catch {
            // Logging must never crash the app
        }
    }
}
