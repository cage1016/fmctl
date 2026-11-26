import Foundation

public let fmctlVersion = "0.1.0"

public enum FileManagerKind: String, Codable, CaseIterable, Sendable {
    case finder = "finder"
    case qspace = "qspace"
    case qspacePro = "qspace-pro"

    public var bundleIdentifier: String {
        switch self {
        case .finder:
            return "com.apple.finder"
        case .qspace:
            return "com.jinghaoshe.qspace"
        case .qspacePro:
            return "com.jinghaoshe.qspace.pro"
        }
    }

    public var displayName: String {
        switch self {
        case .finder:
            return "Finder"
        case .qspace:
            return "QSpace"
        case .qspacePro:
            return "QSpace Pro"
        }
    }

    public static func from(bundleIdentifier: String) -> FileManagerKind? {
        allCases.first { $0.bundleIdentifier == bundleIdentifier }
    }
}

public enum AppSelector: String, Sendable {
    case auto = "auto"
    case all = "all"
    case finder = "finder"
    case qspace = "qspace"
    case qspacePro = "qspace-pro"

    public var explicitKind: FileManagerKind? {
        switch self {
        case .auto, .all:
            return nil
        case .finder:
            return .finder
        case .qspace:
            return .qspace
        case .qspacePro:
            return .qspacePro
        }
    }
}

public struct WindowInfo: Codable, Equatable, Sendable {
    public let app: String
    public let appName: String
    public let bundleId: String
    public let id: String
    public let name: String
    public let path: String

    public enum CodingKeys: String, CodingKey {
        case app
        case appName = "app_name"
        case bundleId = "bundle_id"
        case id
        case name
        case path
    }

    public init(
        app: String,
        appName: String,
        bundleId: String,
        id: String,
        name: String,
        path: String
    ) {
        self.app = app
        self.appName = appName
        self.bundleId = bundleId
        self.id = id
        self.name = name
        self.path = path
    }
}

public enum ContextSource: String, Codable, Sendable {
    case window = "window"
    case desktop = "desktop"
    case none = "none"
}

public struct DetectedApp: Codable, Equatable, Sendable {
    public let app: String
    public let bundleId: String
    public let name: String
    public let isRunning: Bool
    public let isFrontmost: Bool

    public enum CodingKeys: String, CodingKey {
        case app
        case bundleId = "bundle_id"
        case name
        case isRunning = "is_running"
        case isFrontmost = "is_frontmost"
    }

    public init(
        app: String,
        bundleId: String,
        name: String,
        isRunning: Bool,
        isFrontmost: Bool
    ) {
        self.app = app
        self.bundleId = bundleId
        self.name = name
        self.isRunning = isRunning
        self.isFrontmost = isFrontmost
    }
}

public struct FileManagerContext: Codable, Equatable, Sendable {
    public let app: String
    public let bundleId: String
    public let cwd: String?
    public let selection: [String]
    public let windows: [String]
    public let source: ContextSource

    public enum CodingKeys: String, CodingKey {
        case app
        case bundleId = "bundle_id"
        case cwd
        case selection
        case windows
        case source
    }

    public init(
        app: String,
        bundleId: String,
        cwd: String?,
        selection: [String],
        windows: [String],
        source: ContextSource
    ) {
        self.app = app
        self.bundleId = bundleId
        self.cwd = cwd
        self.selection = selection
        self.windows = windows
        self.source = source
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(app, forKey: .app)
        try container.encode(bundleId, forKey: .bundleId)
        try container.encode(cwd, forKey: .cwd)
        try container.encode(selection, forKey: .selection)
        try container.encode(windows, forKey: .windows)
        try container.encode(source, forKey: .source)
    }
}

public enum OutputMode: Sendable, Equatable {
    case plain
    case json
    case nullDelimited
}

public enum FMError: Error, Equatable, Sendable, LocalizedError {
    case emptyResult(String)
    case unsupportedApp(String)
    case appNotRunning(String)
    case permissionDenied(String)
    case timeout(String)
    case executionFailed(String)
    case usageError(String)

    public var exitCode: Int32 {
        switch self {
        case .emptyResult:
            return 2
        case .unsupportedApp:
            return 3
        case .appNotRunning:
            return 4
        case .permissionDenied:
            return 5
        case .timeout, .executionFailed:
            return 6
        case .usageError:
            return 64
        }
    }

    public var errorDescription: String? {
        switch self {
        case .emptyResult(let msg),
             .unsupportedApp(let msg),
             .appNotRunning(let msg),
             .permissionDenied(let msg),
             .timeout(let msg),
             .executionFailed(let msg),
             .usageError(let msg):
            return msg
        }
    }
}
