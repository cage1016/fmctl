import Foundation

public struct CWDJSONPayload: Codable, Equatable, Sendable {
    public let app: String
    public let bundleId: String
    public let cwd: String
    public let source: ContextSource

    public enum CodingKeys: String, CodingKey {
        case app
        case bundleId = "bundle_id"
        case cwd
        case source
    }
}

public struct SelectionJSONPayload: Codable, Equatable, Sendable {
    public let app: String
    public let bundleId: String
    public let selection: [String]
    public let fallbackUsed: Bool?

    public enum CodingKeys: String, CodingKey {
        case app
        case bundleId = "bundle_id"
        case selection
        case fallbackUsed = "fallback_used"
    }
}

public struct WindowsJSONPayload: Codable, Equatable, Sendable {
    public let app: String?
    public let bundleId: String?
    public let items: [WindowInfo]
    public let windows: [String]

    public enum CodingKeys: String, CodingKey {
        case app
        case bundleId = "bundle_id"
        case items
        case windows
    }
}

public enum OutputFormatter {
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        var data = try makeEncoder().encode(value)
        data.append(0x0A) // trailing newline
        return data
    }

    public static func formatDetect(_ detected: DetectedApp, mode: OutputMode) throws -> Data {
        switch mode {
        case .json:
            return try encodeJSON(detected)
        case .plain:
            return Data("\(detected.app)\n".utf8)
        case .nullDelimited:
            return Data("\(detected.app)\0".utf8)
        }
    }

    public static func formatCWD(
        kind: FileManagerKind,
        cwd: CWDResult,
        mode: OutputMode
    ) throws -> Data {
        switch mode {
        case .json:
            let payload = CWDJSONPayload(
                app: kind.rawValue,
                bundleId: kind.bundleIdentifier,
                cwd: cwd.path,
                source: cwd.source
            )
            return try encodeJSON(payload)
        case .plain:
            return Data("\(cwd.path)\n".utf8)
        case .nullDelimited:
            return Data("\(cwd.path)\0".utf8)
        }
    }

    public static func formatSelection(
        kind: FileManagerKind,
        paths: [String],
        fallbackUsed: Bool,
        mode: OutputMode
    ) throws -> Data {
        switch mode {
        case .json:
            let payload = SelectionJSONPayload(
                app: kind.rawValue,
                bundleId: kind.bundleIdentifier,
                selection: paths,
                fallbackUsed: fallbackUsed ? true : nil
            )
            return try encodeJSON(payload)
        case .plain:
            return Data((paths.joined(separator: "\n") + "\n").utf8)
        case .nullDelimited:
            var data = Data()
            for path in paths {
                data.append(contentsOf: path.utf8)
                data.append(0x00)
            }
            return data
        }
    }

    public static func formatWindows(
        kind: FileManagerKind?,
        items: [WindowInfo],
        mode: OutputMode
    ) throws -> Data {
        let paths = items.map(\.path)
        switch mode {
        case .json:
            let payload = WindowsJSONPayload(
                app: kind?.rawValue,
                bundleId: kind?.bundleIdentifier,
                items: items,
                windows: paths
            )
            return try encodeJSON(payload)
        case .plain:
            return Data((paths.joined(separator: "\n") + "\n").utf8)
        case .nullDelimited:
            var data = Data()
            for path in paths {
                data.append(contentsOf: path.utf8)
                data.append(0x00)
            }
            return data
        }
    }

    public static func formatContext(_ context: FileManagerContext) throws -> Data {
        try encodeJSON(context)
    }
}
