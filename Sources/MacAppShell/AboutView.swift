import AppKit
import MacAppShellCore
import SwiftUI

/// Native macOS About view displaying app icon, version/build, copyright, open-source license,
/// project links, and optional update / diagnostics actions.
public struct AboutView: View {
    public let metadata: AppMetadata
    public var bundle: Bundle
    public var extraDiagnostics: () -> [DiagnosticsField]
    public var onCheckForUpdates: (() -> Void)?

    @State private var copiedVersion = false
    @State private var showingLicenseSheet = false

    public init(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        extraDiagnostics: @escaping () -> [DiagnosticsField] = { [] },
        onCheckForUpdates: (() -> Void)? = nil
    ) {
        self.metadata = metadata
        self.bundle = bundle
        self.extraDiagnostics = extraDiagnostics
        self.onCheckForUpdates = onCheckForUpdates
    }

    private var versionText: String {
        let ver = AppMetadata.currentAppVersion(in: bundle)
        let build = AppMetadata.currentBuildNumber(in: bundle)
        return "版本 \(ver) (Build \(build))"
    }

    public var body: some View {
        VStack(spacing: 14) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 76, height: 76)
                    .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 4)
            }

            VStack(spacing: 4) {
                Text(metadata.appName)
                    .font(.system(size: 20, weight: .bold))

                if let tagline = metadata.tagline, !tagline.isEmpty {
                    Text(tagline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }

            Button {
                let ver = AppMetadata.currentAppVersion(in: bundle)
                let build = AppMetadata.currentBuildNumber(in: bundle)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(metadata.appName) \(ver) (\(build))", forType: .string)
                copiedVersion = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    copiedVersion = false
                }
            } label: {
                HStack(spacing: 6) {
                    Text(copiedVersion ? "已复制版本信息" : versionText)
                        .font(.system(size: 12.5, design: .monospaced))
                    Image(systemName: copiedVersion ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }
            .buttonStyle(.plain)
            .help("点击复制版本号")

            HStack(spacing: 10) {
                if let onCheckForUpdates {
                    Button("检查更新") {
                        onCheckForUpdates()
                    }
                }
                if let homepageURL = metadata.homepageURL {
                    Button("GitHub 主页") {
                        NSWorkspace.shared.open(homepageURL)
                    }
                }
                Button("反馈问题") {
                    DiagnosticsReporter.openGitHubIssue(
                        metadata: metadata,
                        bundle: bundle,
                        extraFields: extraDiagnostics()
                    )
                }
            }
            .padding(.top, 2)

            Divider()
                .padding(.horizontal, 12)

            VStack(spacing: 6) {
                Text(metadata.copyright)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    Text("开源协议：")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if metadata.licenseText != nil {
                        Button(metadata.licenseName) {
                            showingLicenseSheet = true
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    } else if let licenseURL = metadata.licenseURL {
                        Button(metadata.licenseName) {
                            NSWorkspace.shared.open(licenseURL)
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    } else {
                        Text(metadata.licenseName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let privacyNote = metadata.privacyNote, !privacyNote.isEmpty {
                    Text(privacyNote)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(minWidth: 380)
        .sheet(isPresented: $showingLicenseSheet) {
            LicenseSheetView(
                title: "\(metadata.appName) — \(metadata.licenseName)",
                text: metadata.licenseText ?? ""
            )
        }
    }
}

private struct LicenseSheetView: View {
    let title: String
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                Text(text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
        }
        .frame(width: 520, height: 380)
    }
}

/// Manages a reusable standalone macOS About window suitable for wiring to the App menu.
@MainActor
public final class AboutWindowController: NSObject {
    private let metadata: AppMetadata
    private let bundle: Bundle
    private let extraDiagnostics: () -> [DiagnosticsField]
    private let onCheckForUpdates: (() -> Void)?
    private var window: NSWindow?

    public init(
        metadata: AppMetadata,
        bundle: Bundle = .main,
        extraDiagnostics: @escaping () -> [DiagnosticsField] = { [] },
        onCheckForUpdates: (() -> Void)? = nil
    ) {
        self.metadata = metadata
        self.bundle = bundle
        self.extraDiagnostics = extraDiagnostics
        self.onCheckForUpdates = onCheckForUpdates
        super.init()
    }

    public func showWindow() {
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = AboutView(
            metadata: metadata,
            bundle: bundle,
            extraDiagnostics: extraDiagnostics,
            onCheckForUpdates: onCheckForUpdates
        )
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.title = "关于 \(metadata.appName)"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.center()

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}
