import AppKit
import Foundation
import MacAppShellCore
import SwiftUI
import UniformTypeIdentifiers

public struct ConfigBackupConfiguration: Sendable {
    public var appName: String
    public var appVersion: String
    public var dataDirectory: URL
    public var fileNames: [String]

    public init(
        appName: String,
        appVersion: String = AppMetadata.currentAppVersion(),
        dataDirectory: URL,
        fileNames: [String]
    ) {
        self.appName = appName
        self.appVersion = appVersion
        self.dataDirectory = dataDirectory
        self.fileNames = fileNames
    }
}

/// Drop-in SwiftUI panel for exporting JSON backups, importing & validating backups, and opening the data folder in Finder.
public struct ConfigBackupPanel: View {
    public let configuration: ConfigBackupConfiguration
    public var onDidImport: (([String]) -> Void)?

    @State private var statusMessage: String?
    @State private var statusIsError = false

    public init(
        configuration: ConfigBackupConfiguration,
        onDidImport: (([String]) -> Void)? = nil
    ) {
        self.configuration = configuration
        self.onDidImport = onDidImport
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    exportBackup()
                } label: {
                    Label("导出配置…", systemImage: "square.and.arrow.up")
                }

                Button {
                    importBackup()
                } label: {
                    Label("导入配置…", systemImage: "square.and.arrow.down")
                }

                Button {
                    revealDataDirectory()
                } label: {
                    Label("打开数据目录", systemImage: "folder")
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(statusIsError ? Color.orange : Color.green)
            }
        }
    }

    @MainActor
    private func exportBackup() {
        do {
            let data = try ConfigBackupEngine.exportBackup(
                appName: configuration.appName,
                appVersion: configuration.appVersion,
                from: configuration.dataDirectory,
                fileNames: configuration.fileNames
            )

            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = defaultBackupFilename()
            panel.title = "导出 \(configuration.appName) 配置备份"

            guard panel.runModal() == .OK, let destination = panel.url else { return }
            try data.write(to: destination, options: .atomic)
            statusIsError = false
            statusMessage = "已导出备份到 \(destination.lastPathComponent)"
        } catch {
            statusIsError = true
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "选择 \(configuration.appName) 配置备份文件"

        guard panel.runModal() == .OK, let source = panel.url else { return }

        do {
            let data = try Data(contentsOf: source)
            let imported = try ConfigBackupEngine.importBackup(
                data: data,
                expectedAppName: configuration.appName,
                to: configuration.dataDirectory,
                allowedFileNames: Set(configuration.fileNames)
            )
            statusIsError = false
            statusMessage = "已恢复 \(imported.count) 个配置文件（\(imported.joined(separator: "、"))）"
            onDidImport?(imported)
        } catch {
            statusIsError = true
            statusMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func revealDataDirectory() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: configuration.dataDirectory.path) {
            try? fm.createDirectory(at: configuration.dataDirectory, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(configuration.dataDirectory)
    }

    private func defaultBackupFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let stamp = formatter.string(from: Date())
        return "\(configuration.appName)-backup-\(stamp).json"
    }
}
