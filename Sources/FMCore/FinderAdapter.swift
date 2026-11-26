import Foundation

public struct FinderAdapter: FileManagerAdapter {
    public let kind: FileManagerKind = .finder
    private let runner: ScriptRunning

    public init(runner: ScriptRunning = NSAppleScriptRunner()) {
        self.runner = runner
    }

    public func cwd(timeoutSeconds: Double) throws -> CWDResult? {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            if (count of Finder windows) > 0 then
                set u to URL of (target of front Finder window)
                return {"window", u}
            else
                try
                    set u to URL of (insertion location)
                    return {"desktop", u}
                on error errMsg number errNum
                    if errNum is -10000 then
                        return {"none", ""}
                    else
                        error errMsg number errNum
                    end if
                end try
            end if
        end tell
        """
        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        return parseCWDValue(value)
    }

    public func selection(timeoutSeconds: Double) throws -> [String] {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set selPaths to {}
            try
                set sel to get selection
                if sel is not missing value then
                    if class of sel is list then
                        repeat with i from 1 to (count of sel)
                            set itm to item i of sel
                            try
                                set end of selPaths to (URL of itm)
                            on error
                                try
                                    set end of selPaths to POSIX path of (itm as alias)
                                end try
                            end try
                        end repeat
                    else
                        try
                            set end of selPaths to (URL of sel)
                        on error
                            try
                                set end of selPaths to POSIX path of (sel as alias)
                            end try
                        end try
                    end if
                end if
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
            end try
            return selPaths
        end tell
        """
        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        return value.stringArray.compactMap { PathUtils.toPOSIXPath($0) }
    }

    public func windows(timeoutSeconds: Double) throws -> [String] {
        try windowDetails(timeoutSeconds: timeoutSeconds).map(\.path)
    }

    public func windowDetails(timeoutSeconds: Double) throws -> [WindowInfo] {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set winItems to {}
            set n to count of Finder windows
            repeat with i from 1 to n
                set w to Finder window i
                try
                    set u to URL of (target of w)
                    set wid to (id of w) as text
                    set wname to (name of w) as text
                    set end of winItems to {wid, wname, u}
                end try
            end repeat
            return winItems
        end tell
        """
        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        return parseWindowDetails(value)
    }

    private func parseWindowDetails(_ value: ScriptValue) -> [WindowInfo] {
        guard case .list(let entries) = value else {
            return []
        }
        var result: [WindowInfo] = []
        for entry in entries {
            guard case .list(let fields) = entry, fields.count >= 3,
                  let path = PathUtils.toPOSIXPath(fields[2].stringValue ?? "") else {
                continue
            }
            let id = fields[0].stringValue ?? ""
            let name = fields[1].stringValue ?? URL(fileURLWithPath: path).lastPathComponent
            result.append(
                WindowInfo(
                    app: kind.rawValue,
                    appName: kind.displayName,
                    bundleId: kind.bundleIdentifier,
                    id: id,
                    name: name,
                    path: path
                )
            )
        }
        return result
    }

    public func context(timeoutSeconds: Double) throws -> FileManagerContext {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set srcKind to "none"
            set cwdPath to ""
            set n to count of Finder windows
            if n > 0 then
                try
                    set cwdPath to URL of (target of front Finder window)
                    set srcKind to "window"
                end try
            else
                try
                    set cwdPath to URL of (insertion location)
                    set srcKind to "desktop"
                on error errMsg number errNum
                    if errNum is -1743 or errNum is -600 or errNum is -1712 then
                        error errMsg number errNum
                    end if
                end try
            end if

            set selPaths to {}
            try
                set sel to get selection
                if sel is not missing value then
                    if class of sel is list then
                        repeat with i from 1 to (count of sel)
                            set itm to item i of sel
                            try
                                set end of selPaths to (URL of itm)
                            on error
                                try
                                    set end of selPaths to POSIX path of (itm as alias)
                                end try
                            end try
                        end repeat
                    else
                        try
                            set end of selPaths to (URL of sel)
                        on error
                            try
                                set end of selPaths to POSIX path of (sel as alias)
                            end try
                        end try
                    end if
                end if
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
            end try

            set winPaths to {}
            repeat with i from 1 to n
                set w to Finder window i
                try
                    set end of winPaths to URL of (target of w)
                end try
            end repeat

            return {srcKind, cwdPath, selPaths, winPaths}
        end tell
        """

        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        guard case .list(let parts) = value, parts.count >= 4 else {
            throw FMError.executionFailed("Unexpected Finder context response")
        }

        let sourceStr = parts[0].stringValue ?? "none"
        let rawCWD = parts[1].stringValue ?? ""
        let cwdPath = PathUtils.toPOSIXPath(rawCWD)
        let source: ContextSource = cwdPath == nil ? .none : (ContextSource(rawValue: sourceStr) ?? .none)
        let sel = parts[2].stringArray.compactMap { PathUtils.toPOSIXPath($0) }
        let wins = parts[3].stringArray.compactMap { PathUtils.toPOSIXPath($0) }

        return FileManagerContext(
            app: kind.rawValue,
            bundleId: kind.bundleIdentifier,
            cwd: cwdPath,
            selection: sel,
            windows: wins,
            source: source
        )
    }

    private func parseCWDValue(_ value: ScriptValue) -> CWDResult? {
        guard case .list(let parts) = value, parts.count >= 2 else {
            return nil
        }
        let srcStr = parts[0].stringValue ?? "none"
        let rawPath = parts[1].stringValue ?? ""
        guard let normalized = PathUtils.toPOSIXPath(rawPath) else {
            return nil
        }
        let source = ContextSource(rawValue: srcStr) ?? .window
        return CWDResult(path: normalized, source: source)
    }
}
