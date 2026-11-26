import AppKit
import Foundation

public struct RunningAppInfo: Equatable, Sendable {
    public let bundleIdentifier: String
    public let localizedName: String
    public let isActive: Bool

    public init(bundleIdentifier: String, localizedName: String, isActive: Bool) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.isActive = isActive
    }
}

public protocol WorkspaceProviding: Sendable {
    func frontmostApplication() -> RunningAppInfo?
    func runningApplications(bundleIdentifier: String) -> [RunningAppInfo]
}

public struct SystemWorkspaceProvider: WorkspaceProviding {
    public init() {}

    public func frontmostApplication() -> RunningAppInfo? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleId = app.bundleIdentifier else {
            return nil
        }
        return RunningAppInfo(
            bundleIdentifier: bundleId,
            localizedName: app.localizedName ?? bundleId,
            isActive: app.isActive
        )
    }

    public func runningApplications(bundleIdentifier: String) -> [RunningAppInfo] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).map { app in
            RunningAppInfo(
                bundleIdentifier: app.bundleIdentifier ?? bundleIdentifier,
                localizedName: app.localizedName ?? bundleIdentifier,
                isActive: app.isActive
            )
        }
    }
}

public struct AppDetector: Sendable {
    private let workspace: WorkspaceProviding

    public init(workspace: WorkspaceProviding = SystemWorkspaceProvider()) {
        self.workspace = workspace
    }

    public func resolve(
        selector: AppSelector,
        frontmostBundleIdOverride: String? = nil
    ) throws -> (kind: FileManagerKind, detected: DetectedApp) {
        let frontmost = workspace.frontmostApplication()

        if let explicitKind = selector.explicitKind {
            let running = workspace.runningApplications(bundleIdentifier: explicitKind.bundleIdentifier)
            guard !running.isEmpty else {
                throw FMError.appNotRunning(
                    "\(explicitKind.displayName) (\(explicitKind.bundleIdentifier)) is not running."
                )
            }
            let isFrontmost = frontmost?.bundleIdentifier == explicitKind.bundleIdentifier
                || frontmostBundleIdOverride == explicitKind.bundleIdentifier
            let detected = DetectedApp(
                app: explicitKind.rawValue,
                bundleId: explicitKind.bundleIdentifier,
                name: running.first?.localizedName ?? explicitKind.displayName,
                isRunning: true,
                isFrontmost: isFrontmost
            )
            return (explicitKind, detected)
        }

        // selector == .auto
        let candidateBundleId: String
        let candidateName: String
        let isFrontmost: Bool

        if let overrideId = frontmostBundleIdOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overrideId.isEmpty {
            candidateBundleId = overrideId
            candidateName = overrideId
            isFrontmost = true
        } else if let front = frontmost {
            candidateBundleId = front.bundleIdentifier
            candidateName = front.localizedName
            isFrontmost = true
        } else {
            throw FMError.unsupportedApp(
                "Could not determine frontmost application. Specify one explicitly with --app finder|qspace-pro|qspace."
            )
        }

        guard let kind = FileManagerKind.from(bundleIdentifier: candidateBundleId) else {
            throw FMError.unsupportedApp(
                "Frontmost application '\(candidateName)' (\(candidateBundleId)) is not a supported file manager. Use --app finder|qspace-pro|qspace or --frontmost-bundle-id."
            )
        }

        let running = workspace.runningApplications(bundleIdentifier: kind.bundleIdentifier)
        guard !running.isEmpty else {
            throw FMError.appNotRunning(
                "\(kind.displayName) (\(kind.bundleIdentifier)) is not running."
            )
        }

        let detected = DetectedApp(
            app: kind.rawValue,
            bundleId: kind.bundleIdentifier,
            name: running.first?.localizedName ?? kind.displayName,
            isRunning: true,
            isFrontmost: isFrontmost
        )
        return (kind, detected)
    }

    /// Return all currently running supported file managers, ordered with the frontmost
    /// file manager first (if any), followed by QSpace Pro, QSpace, and Finder.
    public func runningFileManagers(
        frontmostBundleIdOverride: String? = nil
    ) -> [(kind: FileManagerKind, detected: DetectedApp)] {
        let frontmostId: String?
        if let overrideId = frontmostBundleIdOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !overrideId.isEmpty {
            frontmostId = overrideId
        } else {
            frontmostId = workspace.frontmostApplication()?.bundleIdentifier
        }

        let defaultOrder: [FileManagerKind] = [.qspacePro, .qspace, .finder]
        var orderedKinds: [FileManagerKind] = []
        if let fid = frontmostId, let frontKind = FileManagerKind.from(bundleIdentifier: fid) {
            orderedKinds.append(frontKind)
        }
        for kind in defaultOrder where !orderedKinds.contains(kind) {
            orderedKinds.append(kind)
        }

        var results: [(kind: FileManagerKind, detected: DetectedApp)] = []
        for kind in orderedKinds {
            let running = workspace.runningApplications(bundleIdentifier: kind.bundleIdentifier)
            guard !running.isEmpty else { continue }
            let detected = DetectedApp(
                app: kind.rawValue,
                bundleId: kind.bundleIdentifier,
                name: running.first?.localizedName ?? kind.displayName,
                isRunning: true,
                isFrontmost: frontmostId == kind.bundleIdentifier
            )
            results.append((kind, detected))
        }
        return results
    }
}
