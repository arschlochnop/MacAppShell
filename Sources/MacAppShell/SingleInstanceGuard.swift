import AppKit
import Foundation

/// Prevents duplicate launches of the same macOS app bundle and wakes the already-running instance.
@MainActor
public final class SingleInstanceGuard {
    private let bundleIdentifier: String
    private let notificationName: Notification.Name
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    public init(bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
        let resolvedID = bundleIdentifier ?? ProcessInfo.processInfo.processName
        self.bundleIdentifier = resolvedID
        self.notificationName = Notification.Name("\(resolvedID).MacAppShell.activateExistingInstance")
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    /// Checks whether another process with the same bundle identifier is already running.
    /// - Returns: `true` if this is the primary instance; `false` if another instance was found and signaled.
    @discardableResult
    public func ensureSingleInstance() -> Bool {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        let others = running.filter { $0.processIdentifier != currentPID && !$0.isTerminated }

        guard let existing = others.first else {
            return true
        }

        existing.activate(options: [.activateIgnoringOtherApps])
        DistributedNotificationCenter.default().postNotificationName(
            notificationName,
            object: bundleIdentifier,
            userInfo: nil,
            deliverImmediately: true
        )
        return false
    }

    /// Convenience helper: signals the existing instance and exits immediately if a duplicate is running.
    public func terminateIfDuplicate() -> Bool {
        guard ensureSingleInstance() else {
            NSApp.terminate(nil)
            return true
        }
        return false
    }

    /// Subscribes the primary instance to wake requests posted by duplicate launches.
    public func observeActivationRequests(onActivate: @escaping @MainActor () -> Void) {
        stopObserving()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: notificationName,
            object: bundleIdentifier,
            queue: .main
        ) { _ in
            Task { @MainActor in
                onActivate()
            }
        }
    }

    public func stopObserving() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.observer = nil
        }
    }
}
