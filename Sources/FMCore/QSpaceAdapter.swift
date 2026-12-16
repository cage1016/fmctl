import Foundation

public struct QSpaceAdapter: FileManagerAdapter {
    public let kind: FileManagerKind
    private let runner: ScriptRunning
    private let isDirectory: @Sendable (String) -> Bool

    public init(
        kind: FileManagerKind,
        runner: ScriptRunning = NSAppleScriptRunner(),
        isDirectory: @escaping @Sendable (String) -> Bool = PathUtils.defaultIsDirectory
    ) {
        precondition(kind == .qspace || kind == .qspacePro, "QSpaceAdapter only supports qspace and qspace-pro")
        self.kind = kind
        self.runner = runner
        self.isDirectory = isDirectory
    }

    public func cwd(timeoutSeconds: Double) throws -> CWDResult? {
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set winCount to count of windows
            set srcKind to "none"
            set rootUrl to ""
            set firstSelUrl to ""

            try
                set r to urlstr of root item
                if r is not missing value and r is not "" then
                    set rootUrl to r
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

            try
                set sels to get selection
                if sels is not missing value and (count of sels) > 0 then
                    set firstSelUrl to urlstr of (item 1 of sels)
                end if
            on error errMsg number errNum
                if errNum is -1743 or errNum is -600 or errNum is -1712 then
                    error errMsg number errNum
                end if
                try
                    set sels to selected items
                    if (count of sels) > 0 then
                        set firstSelUrl to urlstr of (item 1 of sels)
                    end if
                end try
            end try

            if firstSelUrl is not "" and srcKind is "none" then
                if winCount > 0 then
                    set srcKind to "window"
                else
                    set srcKind to "desktop"
                end if
            end if

            return {srcKind, rootUrl, firstSelUrl}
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
        // Each workspace window resolves to:
        // 1. Selected folder (if a folder is selected in the active pane)
        // 2. Parent folder of selected file (if a file is selected in the active pane)
        // 3. Root location of the activated pane (if nothing is selected)
        let script = """
        tell application id "\(kind.bundleIdentifier)"
            set winItems to {}
            set n to count of windows
            repeat with i from 1 to n
                set w to window i
                try
                    set r to ""
                    try
                        set rr to urlstr of root item of w
                        if rr is not missing value then
                            set r to rr
                        end if
                    end try
                    set firstSel to ""
                    try
                        set sels to selected items of w
                        if (count of sels) > 0 then
                            set ss to urlstr of (item 1 of sels)
                            if ss is not missing value then
                                set firstSel to ss
                            end if
                        end if
                    end try
                    if r is not "" or firstSel is not "" then
                        set wid to ""
                        try
                            set wid to (id of w) as text
                        end try
                        set wname to ""
                        try
                            set wname to (name of w) as text
                        end try
                        set end of winItems to {wid, wname, r, firstSel}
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
            guard case .list(let fields) = entry, fields.count >= 3 else {
                continue
            }
            let rootRaw = fields[2].stringValue ?? ""
            let selRaw = fields.count >= 4 ? (fields[3].stringValue ?? "") : ""
            let rootPath = PathUtils.toPOSIXPath(rootRaw)
            guard let path = resolveWindowFolder(rootRaw: rootRaw, firstSelectionRaw: selRaw) else {
                continue
            }
            let id = fields[0].stringValue ?? ""
            let rawName = fields[1].stringValue ?? ""
            let name = resolveWindowName(rawName: rawName, rootPath: rootPath, resolvedPath: path)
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

    private func resolveWindowName(rawName: String, rootPath: String?, resolvedPath: String) -> String {
        let folderName = resolvedPath == "/" ? "/" : URL(fileURLWithPath: resolvedPath).lastPathComponent
        guard !rawName.isEmpty else {
            return folderName
        }
        guard let rootPath, resolvedPath != rootPath else {
            return rawName
        }
        if let separatorRange = rawName.range(of: " - ") {
            let prefix = rawName[..<separatorRange.upperBound]
            return "\(prefix)\(folderName)"
        }
        return folderName
    }

    private func resolveWindowFolder(rootRaw: String, firstSelectionRaw: String) -> String? {
        if let selPath = PathUtils.toPOSIXPath(firstSelectionRaw),
           let folder = PathUtils.resolveFolderPath(selPath, isDirectory: isDirectory) {
            return folder
        }
        return PathUtils.toPOSIXPath(rootRaw)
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

            set winEntries to {}
            set n to count of windows
            repeat with i from 1 to n
                set w to window i
                try
                    set wr to ""
                    try
                        set rr to urlstr of root item of w
                        if rr is not missing value then
                            set wr to rr
                        end if
                    end try
                    set ws to ""
                    try
                        set sels to selected items of w
                        if (count of sels) > 0 then
                            set ss to urlstr of (item 1 of sels)
                            if ss is not missing value then
                                set ws to ss
                            end if
                        end if
                    end try
                    if wr is not "" or ws is not "" then
                        set end of winEntries to {wr, ws}
                    end if
                end try
            end repeat

            return {srcKind, cwdUrl, urlList, winEntries}
        end tell
        """

        let value = try runner.runAppleScript(script, timeoutSeconds: timeoutSeconds)
        guard case .list(let parts) = value, parts.count >= 4 else {
            throw FMError.executionFailed("Unexpected \(kind.displayName) context response")
        }

        let sourceStr = parts[0].stringValue ?? "none"
        let rawCWD = parts[1].stringValue ?? ""
        let sel = parts[2].stringArray.compactMap { PathUtils.toPOSIXPath($0) }
        let cwdPath = resolveWindowFolder(rootRaw: rawCWD, firstSelectionRaw: sel.first ?? "")
        let source: ContextSource = cwdPath == nil ? .none : (ContextSource(rawValue: sourceStr) ?? .none)

        var wins: [String] = []
        if case .list(let winEntries) = parts[3] {
            for entry in winEntries {
                switch entry {
                case .list(let pair) where pair.count >= 2:
                    let wr = pair[0].stringValue ?? ""
                    let ws = pair[1].stringValue ?? ""
                    if let resolved = resolveWindowFolder(rootRaw: wr, firstSelectionRaw: ws) {
                        wins.append(resolved)
                    }
                case .string(let wr):
                    if let resolved = PathUtils.toPOSIXPath(wr) {
                        wins.append(resolved)
                    }
                default:
                    continue
                }
            }
        }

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
        let rawSel = parts.count >= 3 ? (parts[2].stringValue ?? "") : ""
        guard let normalized = resolveWindowFolder(rootRaw: rawUrl, firstSelectionRaw: rawSel) else {
            return nil
        }
        let source = ContextSource(rawValue: srcStr) ?? .window
        return CWDResult(path: normalized, source: source)
    }
}
