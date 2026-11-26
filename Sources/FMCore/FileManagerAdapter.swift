import Foundation

public struct CWDResult: Equatable, Sendable {
    public let path: String
    public let source: ContextSource

    public init(path: String, source: ContextSource) {
        self.path = path
        self.source = source
    }
}

public protocol FileManagerAdapter: Sendable {
    var kind: FileManagerKind { get }
    func cwd(timeoutSeconds: Double) throws -> CWDResult?
    func selection(timeoutSeconds: Double) throws -> [String]
    func windows(timeoutSeconds: Double) throws -> [String]
    func windowDetails(timeoutSeconds: Double) throws -> [WindowInfo]
    func context(timeoutSeconds: Double) throws -> FileManagerContext
}
