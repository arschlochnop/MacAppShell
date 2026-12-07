import Foundation
import Testing
@testable import MacAppShellCore

@Suite("诊断报告、元数据与配置备份")
struct DiagnosticsAndBackupTests {
    @Test("AppMetadata 自动推导仓库相关链接")
    func metadataDefaults() {
        let meta = AppMetadata(
            appName: "LaunchGrid",
            repository: "arschlochnop/LaunchGrid",
            copyright: "Copyright © 2026 arschlochnop"
        )
        #expect(meta.homepageURL?.absoluteString == "https://github.com/arschlochnop/LaunchGrid")
        #expect(meta.releasesURL?.absoluteString == "https://github.com/arschlochnop/LaunchGrid/releases")
        #expect(meta.issuesURL?.absoluteString == "https://github.com/arschlochnop/LaunchGrid/issues")
        #expect(meta.licenseURL?.absoluteString == "https://github.com/arschlochnop/LaunchGrid/blob/main/LICENSE")
        #expect(meta.appBundleName == "LaunchGrid.app")
    }

    @Test("诊断摘要 Markdown 与预填 GitHub Issue 链接生成")
    func diagnosticsFormattingAndIssueURL() throws {
        let snapshot = DiagnosticsSnapshot(
            appName: "LaunchGrid",
            appVersion: "0.4.1",
            buildNumber: "19",
            macOSVersion: "Version 26.7.1",
            architecture: "Apple Silicon (arm64)",
            displays: ["#1 1728×1117@2x"],
            extraFields: [DiagnosticsField(label: "Apps", value: "126")]
        )
        let md = snapshot.formatMarkdown()
        #expect(md.contains("LaunchGrid 0.4.1 (Build 19)"))
        #expect(md.contains("Apple Silicon (arm64)"))
        #expect(md.contains("- **Apps**: 126"))

        let url = try #require(
            DiagnosticsBuilder.makeGitHubIssueURL(
                repository: "arschlochnop/LaunchGrid",
                title: "[Bug]: ",
                snapshot: snapshot
            )
        )
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "github.com")
        #expect(components.path == "/arschlochnop/LaunchGrid/issues/new")
        let body = components.queryItems?.first(where: { $0.name == "body" })?.value ?? ""
        #expect(body.contains("LaunchGrid 0.4.1"))
        #expect(body.contains("#1 1728×1117@2x"))
    }

    @Test("配置备份导出、校验、导入往返与非法包拦截")
    func configBackupRoundtripAndSecurityChecks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("MacAppShellBackupTest-\(UUID().uuidString)", isDirectory: true)
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let dstDir = root.appendingPathComponent("dst", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try Data("{\"iconSize\": 96}".utf8).write(to: srcDir.appendingPathComponent("settings.json"))
        try Data("{\"pages\": []}".utf8).write(to: srcDir.appendingPathComponent("layout.json"))

        let exported = try ConfigBackupEngine.exportBackup(
            appName: "LaunchGrid",
            appVersion: "0.4.1",
            from: srcDir,
            fileNames: ["settings.json", "layout.json", "missing.json"]
        )

        // 导入到目标目录
        let importedNames = try ConfigBackupEngine.importBackup(
            data: exported,
            expectedAppName: "LaunchGrid",
            to: dstDir,
            allowedFileNames: ["settings.json", "layout.json"]
        )
        #expect(Set(importedNames) == ["settings.json", "layout.json"])
        let restoredSettings = try String(contentsOf: dstDir.appendingPathComponent("settings.json"), encoding: .utf8)
        #expect(restoredSettings == "{\"iconSize\": 96}")

        // 跨 App 导入应被拒绝
        #expect(throws: ConfigBackupError.appMismatch(expected: "NetMonitor", actual: "LaunchGrid")) {
            _ = try ConfigBackupEngine.validateBackup(
                data: exported,
                expectedAppName: "NetMonitor",
                allowedFileNames: ["settings.json"]
            )
        }

        // 路径穿越文件名应被拒绝
        let evilEnvelope = BackupEnvelope(
            appName: "LaunchGrid",
            appVersion: "0.4.1",
            files: ["../evil.json": "{}"]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let evilData = try encoder.encode(evilEnvelope)
        #expect(throws: ConfigBackupError.unsafeFileName("../evil.json")) {
            _ = try ConfigBackupEngine.validateBackup(
                data: evilData,
                expectedAppName: "LaunchGrid",
                allowedFileNames: ["../evil.json", "settings.json"]
            )
        }

        // 损坏的 JSON 内容应被拒绝
        let brokenEnvelope = BackupEnvelope(
            appName: "LaunchGrid",
            appVersion: "0.4.1",
            files: ["settings.json": "{not-valid-json"]
        )
        let brokenData = try encoder.encode(brokenEnvelope)
        #expect(throws: ConfigBackupError.invalidJSONFile("settings.json")) {
            _ = try ConfigBackupEngine.validateBackup(
                data: brokenData,
                expectedAppName: "LaunchGrid",
                allowedFileNames: ["settings.json"]
            )
        }
    }
}
