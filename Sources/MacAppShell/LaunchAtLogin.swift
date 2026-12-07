import AppKit
import Carbon
import Foundation
import ServiceManagement
import SwiftUI

public enum LaunchAtLoginState: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval
    case unavailable(String)
}

/// Manages macOS Launch at Login via `SMAppService.mainApp` (macOS 13+) and detects silent login launches.
@MainActor
public final class LaunchAtLoginController: ObservableObject {
    @Published public private(set) var state: LaunchAtLoginState = .disabled
    @Published public private(set) var lastError: String?

    private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
        refresh()
    }

    public var isRunningFromAppBundle: Bool {
        bundle.bundleURL.pathExtension.lowercased() == "app"
    }

    public var isEnabled: Bool {
        switch state {
        case .enabled, .requiresApproval:
            return true
        case .disabled, .unavailable:
            return false
        }
    }

    public func refresh() {
        guard isRunningFromAppBundle else {
            state = .unavailable("请通过打包后的 .app 运行以启用开机自启")
            return
        }
        switch SMAppService.mainApp.status {
        case .enabled:
            state = .enabled
        case .requiresApproval:
            state = .requiresApproval
        case .notRegistered, .notFound:
            state = .disabled
        @unknown default:
            state = .disabled
        }
    }

    public func setEnabled(_ enabled: Bool) {
        lastError = nil
        guard isRunningFromAppBundle else {
            refresh()
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = "设置失败：\(error.localizedDescription)"
        }
        refresh()
    }

    /// Opens macOS System Settings directly to the Login Items pane.
    public func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Detects whether macOS automatically launched this app as a Login Item via AppleEvent.
    public static func isLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication),
              let propData = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData)) else {
            return false
        }
        return propData.enumCodeValue == DescType(keyAELaunchedAsLogInItem)
    }
}

/// Drop-in SwiftUI toggle for Launch at Login with automatic approval hint and System Settings link.
public struct LaunchAtLoginToggle: View {
    @ObservedObject private var controller: LaunchAtLoginController
    private let title: String

    public init(
        _ title: String = "开机自动启动",
        controller: LaunchAtLoginController
    ) {
        self.title = title
        self.controller = controller
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(
                title,
                isOn: Binding(
                    get: { controller.isEnabled },
                    set: { controller.setEnabled($0) }
                )
            )
            .disabled(!controller.isRunningFromAppBundle)

            switch controller.state {
            case .requiresApproval:
                HStack(spacing: 8) {
                    Text("请在「系统设置 → 通用 → 登录项与扩展」中允许自启")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button("打开系统设置") {
                        controller.openLoginItemsSettings()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            case .unavailable(let reason):
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .enabled, .disabled:
                if let lastError = controller.lastError {
                    Text(lastError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .onAppear {
            controller.refresh()
        }
    }
}
