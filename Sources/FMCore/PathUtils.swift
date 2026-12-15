import Foundation

public enum PathUtils {
    /// Convert a `file://` URL string or POSIX path into a normalized POSIX path.
    /// Preserves Unicode, spaces, `#`, `?`, `%`, and newlines. Strips trailing `/` except for `/`.
    public static func toPOSIXPath(_ raw: String) -> String? {
        let trimmed = raw
        if trimmed.isEmpty {
            return nil
        }

        let resolved: String
        if trimmed.hasPrefix("file://") {
            if let url = URL(string: trimmed), url.isFileURL {
                resolved = url.path(percentEncoded: false)
            } else {
                // Fallback for partially unencoded file:// URLs
                var stripped = String(trimmed.dropFirst("file://".count))
                if stripped.hasPrefix("localhost/") {
                    stripped = String(stripped.dropFirst("localhost".count))
                }
                resolved = stripped.removingPercentEncoding ?? stripped
            }
        } else {
            resolved = trimmed
        }

        return normalizePath(resolved)
    }

    public static func normalizePath(_ path: String) -> String? {
        guard !path.isEmpty else { return nil }
        if path == "/" {
            return "/"
        }
        var result = path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    /// Resolve a path to a folder:
    /// - If `path` is a directory, returns `path`.
    /// - Otherwise (e.g. a file), returns its parent directory.
    public static func resolveFolderPath(
        _ path: String,
        isDirectory: (String) -> Bool = defaultIsDirectory
    ) -> String? {
        guard let normalized = normalizePath(path) else { return nil }
        if isDirectory(normalized) {
            return normalized
        }
        let parent = (normalized as NSString).deletingLastPathComponent
        return normalizePath(parent)
    }

    public static func defaultIsDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        return exists && isDir.boolValue
    }
}
