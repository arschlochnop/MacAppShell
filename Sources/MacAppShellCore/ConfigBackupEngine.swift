import Foundation

public struct BackupEnvelope: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var appName: String
    public var appVersion: String
    public var exportedAt: Date
    /// Map of relative single-segment filename (e.g. `"settings.json"`) to UTF-8 text contents.
    public var files: [String: String]

    public init(
        schemaVersion: Int = BackupEnvelope.currentSchemaVersion,
        appName: String,
        appVersion: String,
        exportedAt: Date = Date(),
        files: [String: String]
    ) {
        self.schemaVersion = schemaVersion
        self.appName = appName
        self.appVersion = appVersion
        self.exportedAt = exportedAt
        self.files = files
    }
}

public enum ConfigBackupError: LocalizedError, Equatable, Sendable {
    case noFilesToExport
    case invalidBackupFormat
    case appMismatch(expected: String, actual: String)
    case unsafeFileName(String)
    case invalidJSONFile(String)
    case noAllowedFilesInBackup

    public var errorDescription: String? {
        switch self {
        case .noFilesToExport:
            return "当前数据目录中没有可导出的配置文件。"
        case .invalidBackupFormat:
            return "备份文件格式无效，无法解析。"
        case .appMismatch(let expected, let actual):
            return "该备份属于「\(actual)」，不能导入到「\(expected)」。"
        case .unsafeFileName(let name):
            return "备份包含非法文件名：\(name)"
        case .invalidJSONFile(let name):
            return "备份中的 \(name) 不是有效的 JSON 内容。"
        case .noAllowedFilesInBackup:
            return "备份中没有匹配当前应用的有效配置文件。"
        }
    }
}

public enum ConfigBackupEngine {
    /// Exports existing files from `directory` matching `fileNames` into a single portable JSON payload.
    public static func exportBackup(
        appName: String,
        appVersion: String,
        from directory: URL,
        fileNames: [String],
        now: Date = Date()
    ) throws -> Data {
        let fm = FileManager.default
        var collected: [String: String] = [:]

        for name in fileNames {
            guard isSafeFileName(name) else {
                throw ConfigBackupError.unsafeFileName(name)
            }
            let fileURL = directory.appendingPathComponent(name, isDirectory: false)
            guard fm.fileExists(atPath: fileURL.path) else { continue }
            let raw = try Data(contentsOf: fileURL)
            guard let text = String(data: raw, encoding: .utf8) else { continue }
            collected[name] = text
        }

        guard !collected.isEmpty else {
            throw ConfigBackupError.noFilesToExport
        }

        let envelope = BackupEnvelope(
            appName: appName,
            appVersion: appVersion,
            exportedAt: now,
            files: collected
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    /// Validates a backup JSON payload without writing anything to disk.
    public static func validateBackup(
        data: Data,
        expectedAppName: String,
        allowedFileNames: Set<String>
    ) throws -> BackupEnvelope {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: BackupEnvelope
        do {
            envelope = try decoder.decode(BackupEnvelope.self, from: data)
        } catch {
            throw ConfigBackupError.invalidBackupFormat
        }

        guard envelope.appName == expectedAppName else {
            throw ConfigBackupError.appMismatch(expected: expectedAppName, actual: envelope.appName)
        }

        var filteredFiles: [String: String] = [:]
        for (name, content) in envelope.files {
            guard isSafeFileName(name) else {
                throw ConfigBackupError.unsafeFileName(name)
            }
            guard allowedFileNames.contains(name) else { continue }
            if name.lowercased().hasSuffix(".json") {
                guard let contentData = content.data(using: .utf8),
                      (try? JSONSerialization.jsonObject(with: contentData)) != nil else {
                    throw ConfigBackupError.invalidJSONFile(name)
                }
            }
            filteredFiles[name] = content
        }

        guard !filteredFiles.isEmpty else {
            throw ConfigBackupError.noAllowedFilesInBackup
        }

        return BackupEnvelope(
            schemaVersion: envelope.schemaVersion,
            appName: envelope.appName,
            appVersion: envelope.appVersion,
            exportedAt: envelope.exportedAt,
            files: filteredFiles
        )
    }

    /// Atomically imports validated backup files into `directory`, rolling back if any write fails.
    @discardableResult
    public static func importBackup(
        data: Data,
        expectedAppName: String,
        to directory: URL,
        allowedFileNames: Set<String>
    ) throws -> [String] {
        let validated = try validateBackup(
            data: data,
            expectedAppName: expectedAppName,
            allowedFileNames: allowedFileNames
        )

        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        // Snapshot existing files for rollback on partial failure
        var previousContents: [String: Data?] = [:]
        for name in validated.files.keys {
            let target = directory.appendingPathComponent(name, isDirectory: false)
            previousContents[name] = fm.fileExists(atPath: target.path) ? (try? Data(contentsOf: target)) : nil
        }

        var writtenNames: [String] = []
        do {
            for (name, content) in validated.files.sorted(by: { $0.key < $1.key }) {
                let target = directory.appendingPathComponent(name, isDirectory: false)
                let fileData = Data(content.utf8)
                try fileData.write(to: target, options: .atomic)
                writtenNames.append(name)
            }
        } catch {
            // Rollback previously modified files
            for name in writtenNames {
                let target = directory.appendingPathComponent(name, isDirectory: false)
                if let oldData = previousContents[name] ?? nil {
                    try? oldData.write(to: target, options: .atomic)
                } else {
                    try? fm.removeItem(at: target)
                }
            }
            throw error
        }

        return writtenNames
    }

    private static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.contains("/"),
              !name.contains("\\"),
              name != ".",
              name != "..",
              !name.contains("..") else {
            return false
        }
        return true
    }
}
