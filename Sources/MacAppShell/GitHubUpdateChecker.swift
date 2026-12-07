import AppKit
import CryptoKit
import Foundation
import MacAppShellCore
import SwiftUI

/// Zero-dependency GitHub Releases updater supporting periodic silent checks, popup alerts,
/// SHA-256 verification (via `.sha256` sidecar or GitHub API `digest`), Bundle ID / version / codesign checks,
/// and rollback-safe atomic `.app` self-replacement.
@MainActor
public final class GitHubUpdateChecker: ObservableObject {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(GitHubRelease)
        case downloading
        case installing
        case failed(String)
    }

    public let metadata: AppMetadata
    public let bundle: Bundle

    @Published public private(set) var state: State = .idle
    @Published public private(set) var latest: GitHubRelease?
    @Published public private(set) var lastChecked: Date?

    @Published public var autoCheck: Bool {
        didSet { defaults.set(autoCheck, forKey: keyPrefix + "autoCheck") }
    }
    @Published public var autoInstall: Bool {
        didSet { defaults.set(autoInstall, forKey: keyPrefix + "autoInstall") }
    }
    @Published public private(set) var skippedVersion: String? {
        didSet { defaults.set(skippedVersion, forKey: keyPrefix + "skippedVersion") }
    }

    /// Optional hook invoked right before terminating to install an update (e.g. flush state to disk).
    public var onBeforeTerminate: (() -> Void)?
    /// Optional hook invoked when a background check discovers a newer release (if popup disabled).
    public var onUpdateAvailable: ((GitHubRelease) -> Void)?
    /// Whether background update checks automatically present an alert dialog when a newer version is found.
    public var presentAlertOnBackgroundMatch: Bool

    private let defaults: UserDefaults
    private let keyPrefix: String
    private let checkInterval: TimeInterval
    private let initialDelay: TimeInterval
    nonisolated(unsafe) private var timer: Timer?

    public init(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        defaults: UserDefaults = .standard,
        checkInterval: TimeInterval = 6 * 3600,
        initialDelay: TimeInterval = 30,
        presentAlertOnBackgroundMatch: Bool = true
    ) {
        self.metadata = metadata
        self.bundle = bundle
        self.defaults = defaults
        self.keyPrefix = "MacAppShell.update.\(metadata.repository)."
        self.checkInterval = checkInterval
        self.initialDelay = initialDelay
        self.presentAlertOnBackgroundMatch = presentAlertOnBackgroundMatch

        self.autoCheck = defaults.object(forKey: keyPrefix + "autoCheck") as? Bool ?? true
        self.autoInstall = defaults.object(forKey: keyPrefix + "autoInstall") as? Bool ?? false
        self.skippedVersion = defaults.string(forKey: keyPrefix + "skippedVersion")
        self.lastChecked = defaults.object(forKey: keyPrefix + "lastChecked") as? Date
    }

    deinit {
        timer?.invalidate()
    }

    public var currentVersionString: String {
        AppMetadata.currentAppVersion(in: bundle)
    }

    public var currentVersion: SemanticVersion {
        SemanticVersion(currentVersionString) ?? SemanticVersion("0.0.0")!
    }

    /// Only bundled `.app` processes can safely self-replace.
    public var canInstall: Bool {
        bundle.bundleURL.pathExtension.lowercased() == "app"
    }

    /// Starts periodic background update checking.
    public func startScheduledChecks() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkIfDue()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + initialDelay) { [weak self] in
            Task { @MainActor [weak self] in
                self?.checkIfDue()
            }
        }
    }

    public func stopScheduledChecks() {
        timer?.invalidate()
        timer = nil
    }

    private func checkIfDue() {
        guard autoCheck else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < checkInterval {
            return
        }
        Task { await check(userInitiated: false, presentAlert: presentAlertOnBackgroundMatch) }
    }

    // MARK: - Check

    public func check(userInitiated: Bool, presentAlert: Bool = false) async {
        switch state {
        case .checking, .downloading, .installing:
            return
        default:
            break
        }

        state = .checking
        do {
            guard let url = URL(string: "https://api.github.com/repos/\(metadata.repository)/releases/latest") else {
                throw UpdateError("无效的 GitHub 仓库地址：\(metadata.repository)")
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("\(metadata.appName)/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            lastChecked = Date()
            defaults.set(lastChecked, forKey: keyPrefix + "lastChecked")

            guard code == 200 else {
                let message = code == 404
                    ? "仓库尚未发布正式 Release，或仓库非公开"
                    : "GitHub 返回 HTTP \(code)"
                state = .failed(message)
                if presentAlert && userInitiated {
                    presentInfoAlert(title: "检查更新失败", message: message)
                }
                return
            }

            let release = try GitHubRelease.decode(data)
            latest = release

            switch UpdatePolicy.decide(
                current: currentVersion,
                release: release,
                assetPrefix: metadata.releaseAssetPrefix,
                skippedVersion: userInitiated ? nil : skippedVersion
            ) {
            case .upToDate, .skipped:
                state = .upToDate
                if presentAlert && userInitiated {
                    presentInfoAlert(
                        title: "已是最新版本",
                        message: "\(metadata.appName) \(currentVersionString) 目前已是最新版本。"
                    )
                }
            case .unusable(let reason):
                state = .failed(reason)
                if presentAlert && userInitiated {
                    presentInfoAlert(title: "无法获取更新", message: reason)
                }
            case .available:
                state = .available(release)
                if autoInstall && canInstall && !userInitiated {
                    await downloadAndInstall(release)
                } else {
                    onUpdateAvailable?(release)
                    if presentAlert {
                        presentUpdateAvailableAlert(for: release)
                    }
                }
            }
        } catch {
            let message = "检查更新失败：\(error.localizedDescription)"
            state = .failed(message)
            if presentAlert && userInitiated {
                presentInfoAlert(title: "检查更新失败", message: message)
            }
        }
    }

    public func skip(_ release: GitHubRelease) {
        skippedVersion = release.version?.description ?? release.tagName
        state = .upToDate
    }

    // MARK: - Download, Verify & Atomic Install

    public func downloadAndInstall(_ release: GitHubRelease) async {
        guard canInstall else {
            state = .failed("当前不是以 .app 方式运行，无法自动替换安装")
            return
        }
        guard let package = release.packageAsset(prefix: metadata.releaseAssetPrefix) else {
            state = .failed("Release 中未找到 .zip 安装包")
            return
        }

        state = .downloading
        do {
            let expectedChecksum = try await resolveExpectedChecksum(release: release, package: package)

            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(metadata.appName)Update-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

            let (tempFile, response) = try await URLSession.shared.download(from: package.browserDownloadURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw UpdateError("安装包下载失败")
            }

            let zipURL = work.appendingPathComponent(package.name)
            try FileManager.default.moveItem(at: tempFile, to: zipURL)

            let actualChecksum = SHA256.hash(data: try Data(contentsOf: zipURL))
                .map { String(format: "%02x", $0) }
                .joined()
            guard actualChecksum == expectedChecksum else {
                throw UpdateError("安装包 SHA-256 校验不一致，已中止安装")
            }

            // Unpack & verify bundle identity + version + code signature
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try run("/usr/bin/ditto", ["-x", "-k", zipURL.path, unpacked.path])

            guard let newApp = findAppBundle(in: unpacked) else {
                throw UpdateError("安装包中未找到 \(metadata.appBundleName)")
            }

            let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist"))
            if let currentID = bundle.bundleIdentifier,
               let incomingID = info?["CFBundleIdentifier"] as? String,
               incomingID != currentID {
                throw UpdateError("安装包的 Bundle ID（\(incomingID)）与当前程序不一致")
            }
            if let incomingVersion = (info?["CFBundleShortVersionString"] as? String).flatMap(SemanticVersion.init),
               let releaseVersion = release.version,
               incomingVersion != releaseVersion {
                throw UpdateError("安装包版本 \(incomingVersion) 与 Release \(releaseVersion) 不一致")
            }

            try run("/usr/bin/codesign", ["--verify", "--deep", newApp.path])
            try installAndRelaunch(newApp: newApp, workDirectory: work)
        } catch {
            state = .failed((error as? UpdateError)?.message ?? "更新失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Native Popup Alerts

    public func presentUpdateAvailableAlert(for release: GitHubRelease) {
        let versionLabel = release.version?.description ?? release.tagName
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "发现 \(metadata.appName) 新版本 \(versionLabel)"

        var infoParts: [String] = ["当前版本：\(currentVersionString) → 最新版本：\(versionLabel)"]
        if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            let preview = body.count > 420 ? String(body.prefix(420)) + "…" : body
            infoParts.append(preview)
        }
        alert.informativeText = infoParts.joined(separator: "\n\n")

        if canInstall {
            alert.addButton(withTitle: "立即下载并安装")
            alert.addButton(withTitle: "在 GitHub 查看")
            alert.addButton(withTitle: "跳过此版本")
            alert.addButton(withTitle: "稍后")
        } else {
            alert.addButton(withTitle: "前往 GitHub 下载")
            alert.addButton(withTitle: "跳过此版本")
            alert.addButton(withTitle: "稍后")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()

        if canInstall {
            switch response {
            case .alertFirstButtonReturn:
                Task { await downloadAndInstall(release) }
            case .alertSecondButtonReturn:
                NSWorkspace.shared.open(release.htmlURL)
            case .alertThirdButtonReturn:
                skip(release)
            default:
                break
            }
        } else {
            switch response {
            case .alertFirstButtonReturn:
                NSWorkspace.shared.open(release.htmlURL)
            case .alertSecondButtonReturn:
                skip(release)
            default:
                break
            }
        }
    }

    private func presentInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Helpers

    private func resolveExpectedChecksum(
        release: GitHubRelease,
        package: GitHubRelease.Asset
    ) async throws -> String {
        // 1. Prefer explicit `<package>.sha256` sidecar asset
        if let checksumAsset = release.checksumAsset(for: package) {
            let (sumData, sumResponse) = try await URLSession.shared.data(from: checksumAsset.browserDownloadURL)
            if (sumResponse as? HTTPURLResponse)?.statusCode == 200,
               let parsed = UpdatePolicy.parseChecksum(String(decoding: sumData, as: UTF8.self)) {
                return parsed
            }
        }
        // 2. Fall back to GitHub REST API's built-in SHA-256 asset digest
        if let apiDigest = UpdatePolicy.parseAssetDigest(package.digest) {
            return apiDigest
        }
        throw UpdateError("Release 缺少 SHA-256 校验值，为安全起见已放弃自动安装")
    }

    private func installAndRelaunch(newApp: URL, workDirectory: URL) throws {
        let current = bundle.bundleURL
        let parent = current.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError("没有写入 \(parent.path) 的权限，请手动下载安装")
        }

        state = .installing
        let script = """
        #!/bin/bash
        PID="$1"; OLD="$2"; NEW="$3"
        for _ in $(seq 1 100); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
        rm -rf "$OLD.updating-old"
        if mv "$OLD" "$OLD.updating-old" && /usr/bin/ditto "$NEW" "$OLD"; then
          rm -rf "$OLD.updating-old"
        else
          rm -rf "$OLD"; mv "$OLD.updating-old" "$OLD"
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$OLD" 2>/dev/null
        /usr/bin/open "$OLD"
        rm -rf "$(dirname "$0")"
        """
        let scriptURL = workDirectory.appendingPathComponent("install.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            current.path,
            newApp.path
        ]
        try process.run()

        onBeforeTerminate?()
        NSApp.terminate(nil)
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if url.lastPathComponent == metadata.appBundleName {
                return url
            }
        }
        return nil
    }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError("\((tool as NSString).lastPathComponent) 执行失败（退出码 \(process.terminationStatus)）")
        }
    }
}

private struct UpdateError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// MARK: - Reusable SwiftUI Update Settings View

public struct UpdateSettingsView: View {
    @ObservedObject private var updater: GitHubUpdateChecker

    public init(updater: GitHubUpdateChecker) {
        self.updater = updater
    }

    public var body: some View {
        Form {
            Section("版本") {
                LabeledContent("当前版本", value: updater.currentVersionString)
                LabeledContent("最新版本") {
                    Text(updater.latest.map { $0.version?.description ?? $0.tagName } ?? "—")
                }
                if let date = updater.lastChecked {
                    LabeledContent("上次检查", value: Self.dateFormatter.string(from: date))
                }
                HStack {
                    Button("检查更新") {
                        Task { await updater.check(userInitiated: true, presentAlert: false) }
                    }
                    .disabled(isBusy)

                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer()
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                }
            }

            if case .available(let release) = updater.state {
                Section("新版本 \(release.version?.description ?? release.tagName)") {
                    if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                        ScrollView {
                            Text(body)
                                .font(.callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 150)
                    }

                    HStack {
                        Button("下载并安装") {
                            Task { await updater.downloadAndInstall(release) }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!updater.canInstall)

                        Button("跳过此版本") {
                            updater.skip(release)
                        }

                        Button("在 GitHub 查看") {
                            NSWorkspace.shared.open(release.htmlURL)
                        }
                    }

                    if !updater.canInstall {
                        Text("当前不是以 .app 方式运行，请前往 GitHub 手动下载。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("自动更新") {
                Toggle("自动检查更新（每 6 小时）", isOn: $updater.autoCheck)
                Toggle("发现新版本后自动下载并安装", isOn: $updater.autoInstall)
                    .disabled(!updater.autoCheck)
                Text("更新来源为 GitHub Releases（\(updater.metadata.repository)）。安装前会自动核对 SHA-256、Bundle ID、版本号与代码签名，校验失败不会安装。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var isBusy: Bool {
        switch updater.state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    private var statusText: String {
        switch updater.state {
        case .idle: return ""
        case .checking: return "正在检查…"
        case .upToDate: return "已是最新版本"
        case .available: return "有新版本可用"
        case .downloading: return "正在下载并校验…"
        case .installing: return "正在安装，即将重启…"
        case .failed(let message): return message
        }
    }

    private var statusColor: Color {
        switch updater.state {
        case .failed: return .orange
        case .available: return .accentColor
        case .upToDate: return .green
        default: return .secondary
        }
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()
}
