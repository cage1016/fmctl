import Foundation

public struct QSpaceAdapter: FileManagerAdapter {
    public let kind: FileManagerKind
    private let runner: ScriptRunning

    public init(kind: FileManagerKind, runner: ScriptRunning = NSAppleScriptRunner()) {
        precondition(kind == .qspace || kind == .qspacePro, "QSpaceAdapter only supports qspace and qspace-pro")
        self.kind = kind
        self.runner = runner
    }

    public func cwd(timeoutSeconds: Double) throws -> CWDResult? {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set winCount to count of windows
            try
                set r to urlstr of root item
                if r is not missing value and r is not "" then
                    if winCount > 0 then
                        return {"window", r}
                    else
                        return {"desktop", r}
                    end if
                end if
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
            end try
            return {"none", ""}
        end tell
        """
        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        return parseCWDValue(value)
    }

    public func selection(timeoutSeconds: Double) throws -> [String] {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set urlList to {}
            set hasUnifiedSelection to false
            set currentSelection to {}

            try
                set currentSelection to get selection
                set hasUnifiedSelection to true
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
            end try

            if hasUnifiedSelection then
                if currentSelection is not missing value then
                    repeat with itemRef in currentSelection
                        try
                            set end of urlList to urlstr of itemRef
                        end try
                    end repeat
                end if
            else
                try
                    repeat with itemRef in selected items
                        set end of urlList to urlstr of itemRef
                    end repeat
                end try
                if (count of urlList) = 0 then
                    try
                        repeat with desktopRef in qs desktops
                            repeat with itemRef in selected items of desktopRef
                                set end of urlList to urlstr of itemRef
                            end repeat
                        end repeat
                    end try
                end if
            end if

            return urlList
        end tell
        """
        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        return value.stringArray.compactMap { PathUtils.toPOSIXPath($0) }
    }

    public func windows(timeoutSeconds: Double) throws -> [String] {
        try windowDetails(timeoutSeconds: timeoutSeconds).map(\.path)
    }

    public func windowDetails(timeoutSeconds: Double) throws -> [WindowInfo] {
        // Each workspace window's `root item` is the root location of its activated pane.
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set winItems to {}
            repeat with w in windows
                try
                    set r to urlstr of root item of w
                    if r is not missing value and r is not "" then
                        set wid to ""
                        try
                            set wid to (id of w) as text
                        end try
                        set wname to ""
                        try
                            set wname to (name of w) as text
                        end try
                        set end of winItems to {wid, wname, r}
                    end if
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
            let rawName = fields[1].stringValue ?? ""
            let name = rawName.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : rawName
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
            set winCount to count of windows
            set srcKind to "none"
            set cwdUrl to ""
            try
                set r to urlstr of root item
                if r is not missing value and r is not "" then
                    set cwdUrl to r
                    if winCount > 0 then
                        set srcKind to "window"
                    else
                        set srcKind to "desktop"
                    end if
                end if
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
            end try

            set urlList to {}
            set hasUnifiedSelection to false
            set currentSelection to {}
            try
                set currentSelection to get selection
                set hasUnifiedSelection to true
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
            end try

            if hasUnifiedSelection then
                if currentSelection is not missing value then
                    repeat with itemRef in currentSelection
                        try
                            set end of urlList to urlstr of itemRef
                        end try
                    end repeat
                end if
            else
                try
                    repeat with itemRef in selected items
                        set end of urlList to urlstr of itemRef
                    end repeat
                end try
                if (count of urlList) = 0 then
                    try
                        repeat with desktopRef in qs desktops
                            repeat with itemRef in selected items of desktopRef
                                set end of urlList to urlstr of itemRef
                            end repeat
                        end repeat
                    end try
                end if
            end if

            set winUrls to {}
            repeat with w in windows
                try
                    set wr to urlstr of root item of w
                    if wr is not missing value and wr is not "" then
                        set end of winUrls to wr
                    end if
                end try
            end repeat

            return {srcKind, cwdUrl, urlList, winUrls}
        end tell
        """

        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        guard case .list(let parts) = value, parts.count >= 4 else {
            throw FMError.executionFailed("Unexpected \(kind.displayName) context response")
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
        let rawUrl = parts[1].stringValue ?? ""
        guard let normalized = PathUtils.toPOSIXPath(rawUrl) else {
            return nil
        }
        let source = ContextSource(rawValue: srcStr) ?? .window
        return CWDResult(path: normalized, source: source)
    }
}
