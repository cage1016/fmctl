import Foundation

/// Represents a decoded return value from AppleScript without delimiter ambiguity.
public enum ScriptValue: Equatable, Sendable {
    case empty
    case string(String)
    case list([ScriptValue])

    public var stringValue: String? {
        switch self {
        case .string(let s):
            return s
        case .empty, .list:
            return nil
        }
    }

    public var stringArray: [String] {
        switch self {
        case .empty:
            return []
        case .string(let s):
            return s.isEmpty ? [] : [s]
        case .list(let items):
            return items.compactMap { $0.stringValue }
        }
    }
}

public protocol ScriptRunning: Sendable {
    func runAppleScript(_ source: String, timeoutSeconds: Double) throws -> ScriptValue
}

public final class NSAppleScriptRunner: ScriptRunning, @unchecked Sendable {
    public init() {}

    public func runAppleScript(_ source: String, timeoutSeconds: Double) throws -> ScriptValue {
        let clampedTimeout = max(0.5, timeoutSeconds)
        let wholeSeconds = max(1, Int(ceil(clampedTimeout)))
        let wrappedSource = """
        with timeout of \(wholeSeconds) seconds
        \(source)
        end timeout
        """

        // NSAppleScript must run on the main thread; running it on a background GCD thread
        // in a CLI process can stall Apple Event / OSA replies until timeout.
        var errorDict: NSDictionary?
        guard let script = NSAppleScript(source: wrappedSource) else {
            throw FMError.executionFailed("Failed to initialize NSAppleScript")
        }

        let descriptor = script.executeAndReturnError(&errorDict)
        if let errorDict {
            throw Self.mapAppleScriptError(errorDict)
        }
        return Self.decodeDescriptor(descriptor)
    }

    private static func decodeDescriptor(_ descriptor: NSAppleEventDescriptor) -> ScriptValue {
        let type = descriptor.descriptorType
        if type == typeNull || type == 0 {
            return .empty
        }
        if type == typeAEList {
            let count = descriptor.numberOfItems
            if count == 0 {
                return .list([])
            }
            var items: [ScriptValue] = []
            items.reserveCapacity(count)
            for idx in 1...count {
                if let elem = descriptor.atIndex(idx) {
                    items.append(decodeDescriptor(elem))
                }
            }
            return .list(items)
        }
        if let str = descriptor.stringValue {
            return .string(str)
        }
        return .empty
    }

    internal static func mapAppleScriptError(_ errorDict: NSDictionary) -> FMError {
        let number = (errorDict[NSAppleScript.errorNumber] as? Int) ?? 0
        let message = (errorDict[NSAppleScript.errorMessage] as? String)
            ?? (errorDict[NSAppleScript.errorBriefMessage] as? String)
            ?? "Unknown AppleScript error (\(number))"

        switch number {
        case -1743:
            return .permissionDenied(
                "Automation permission denied (-1743): \(message). Grant Automation permission in System Settings > Privacy & Security > Automation."
            )
        case -600:
            return .appNotRunning("Target application is not running (-600): \(message)")
        case -1712:
            return .timeout("Apple Event timed out (-1712): \(message)")
        default:
            return .executionFailed("AppleScript error (\(number)): \(message)")
        }
    }
}
