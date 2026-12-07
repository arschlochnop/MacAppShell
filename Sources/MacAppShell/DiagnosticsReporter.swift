import AppKit
import Foundation
import MacAppShellCore
import SwiftUI

/// Collects macOS runtime environment info, copies Markdown diagnostics, and opens pre-filled GitHub Issues.
@MainActor
public enum DiagnosticsReporter {
    public static func captureSnapshot(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        extraFields: [DiagnosticsField] = []
    ) -> DiagnosticsSnapshot {
        #if arch(arm64)
        let arch = "Apple Silicon (arm64)"
        #elseif arch(x86_64)
        let arch = "Intel (x86_64)"
        #else
        let arch = "Unknown"
        #endif

        let displays: [String] = NSScreen.screens.enumerated().map { idx, screen in
            let w = Int(screen.frame.width)
            let h = Int(screen.frame.height)
            let scale = Int(screen.backingScaleFactor)
            return "#\(idx + 1) \(w)×\(h)@\(scale)x"
        }

        return DiagnosticsSnapshot(
            appName: metadata.appName,
            appVersion: AppMetadata.currentAppVersion(in: bundle),
            buildNumber: AppMetadata.currentBuildNumber(in: bundle),
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: arch,
            displays: displays,
            extraFields: extraFields
        )
    }

    @discardableResult
    public static func copyDiagnosticsToPasteboard(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        extraFields: [DiagnosticsField] = []
    ) -> String {
        let text = captureSnapshot(
            metadata: metadata,
            bundle: bundle,
            extraFields: extraFields
        ).formatMarkdown()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return text
    }

    public static func openGitHubIssue(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        title: String = "",
        labels: [String] = ["bug"],
        extraFields: [DiagnosticsField] = []
    ) {
        let snapshot = captureSnapshot(
            metadata: metadata,
            bundle: bundle,
            extraFields: extraFields
        )
        if let url = DiagnosticsBuilder.makeGitHubIssueURL(
            repository: metadata.repository,
            title: title,
            labels: labels,
            snapshot: snapshot
        ) {
            NSWorkspace.shared.open(url)
        } else if let fallback = metadata.issuesURL {
            NSWorkspace.shared.open(fallback)
        }
    }
}

/// Ready-to-embed SwiftUI buttons for copying diagnostics and filing a pre-filled GitHub Issue.
public struct DiagnosticsButtonsView: View {
    public let metadata: AppMetadata
    public var bundle: Bundle
    public var extraFields: () -> [DiagnosticsField]

    @State private var copied = false

    public init(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        extraFields: @escaping () -> [DiagnosticsField] = { [] }
    ) {
        self.metadata = metadata
        self.bundle = bundle
        self.extraFields = extraFields
    }

    public var body: some View {
        HStack(spacing: 10) {
            Button {
                DiagnosticsReporter.copyDiagnosticsToPasteboard(
                    metadata: metadata,
                    bundle: bundle,
                    extraFields: extraFields()
                )
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                    copied = false
                }
            } label: {
                Label(copied ? "已复制环境信息" : "复制诊断信息", systemImage: copied ? "checkmark" : "doc.on.doc")
            }

            Button {
                DiagnosticsReporter.openGitHubIssue(
                    metadata: metadata,
                    bundle: bundle,
                    extraFields: extraFields()
                )
            } label: {
                Label("在 GitHub 反馈问题", systemImage: "ladybug")
            }
        }
    }
}
