import Foundation
import XCTest
@testable import FMCore

// MARK: - Mocks

private struct MockWorkspace: WorkspaceProviding {
    let frontmost: RunningAppInfo?
    let running: [String: [RunningAppInfo]]

    func frontmostApplication() -> RunningAppInfo? {
        frontmost
    }

    func runningApplications(bundleIdentifier: String) -> [RunningAppInfo] {
        running[bundleIdentifier] ?? []
    }
}

private struct MockScriptRunner: ScriptRunning {
    let handler: @Sendable (String, Double) throws -> ScriptValue

    func runAppleScript(_ source: String, timeoutSeconds: Double) throws -> ScriptValue {
        try handler(source, timeoutSeconds)
    }
}

final class FMCoreTests: XCTestCase {
    private let finderApp = RunningAppInfo(bundleIdentifier: "com.apple.finder", localizedName: "Finder", isActive: true)
    private let qspaceProApp = RunningAppInfo(bundleIdentifier: "com.jinghaoshe.qspace.pro", localizedName: "QSpace Pro", isActive: false)
    private let terminalApp = RunningAppInfo(bundleIdentifier: "com.apple.Terminal", localizedName: "Terminal", isActive: true)

    // MARK: - PathUtils

    func testDecodesFileURLs() {
        XCTAssertEqual(PathUtils.toPOSIXPath("file:///Users/test/Downloads/hello%20world.pdf"), "/Users/test/Downloads/hello world.pdf")
        XCTAssertEqual(PathUtils.toPOSIXPath("file:///Users/test/%E4%B8%AD%E6%96%87/%E6%AA%94%E6%A1%88%231%3F.txt"), "/Users/test/中文/檔案#1?.txt")
        XCTAssertEqual(PathUtils.toPOSIXPath("file://localhost/Users/test/Desktop/"), "/Users/test/Desktop")
        XCTAssertEqual(PathUtils.toPOSIXPath("file:///"), "/")
        XCTAssertEqual(PathUtils.toPOSIXPath("file:///Users/test/line1%0Aline2.txt"), "/Users/test/line1\nline2.txt")
    }

    func testNormalizesPOSIXPaths() {
        XCTAssertEqual(PathUtils.toPOSIXPath("/Users/test/Downloads/"), "/Users/test/Downloads")
        XCTAssertEqual(PathUtils.toPOSIXPath("/"), "/")
        XCTAssertNil(PathUtils.toPOSIXPath(""))
    }

    // MARK: - AppDetector

    func testAutoFrontmostQSpacePro() throws {
        let ws = MockWorkspace(
            frontmost: qspaceProApp,
            running: [
                "com.apple.finder": [finderApp],
                "com.jinghaoshe.qspace.pro": [qspaceProApp],
            ]
        )
        let detector = AppDetector(workspace: ws)
        let (kind, detected) = try detector.resolve(selector: .auto)
        XCTAssertEqual(kind, .qspacePro)
        XCTAssertEqual(detected.bundleId, "com.jinghaoshe.qspace.pro")
        XCTAssertTrue(detected.isFrontmost)
    }

    func testRejectsUnsupportedFrontmost() {
        let ws = MockWorkspace(
            frontmost: terminalApp,
            running: [
                "com.apple.finder": [finderApp],
                "com.jinghaoshe.qspace.pro": [qspaceProApp],
            ]
        )
        let detector = AppDetector(workspace: ws)
        XCTAssertThrowsError(try detector.resolve(selector: .auto)) { error in
            XCTAssertEqual((error as? FMError)?.exitCode, 3)
        }
    }

    func testRespectsFrontmostOverride() throws {
        let ws = MockWorkspace(
            frontmost: terminalApp,
            running: ["com.jinghaoshe.qspace.pro": [qspaceProApp]]
        )
        let detector = AppDetector(workspace: ws)
        let (kind, _) = try detector.resolve(selector: .auto, frontmostBundleIdOverride: "com.jinghaoshe.qspace.pro")
        XCTAssertEqual(kind, .qspacePro)
    }

    func testKeepsQSpaceEditionsSeparate() {
        let ws = MockWorkspace(
            frontmost: terminalApp,
            running: ["com.jinghaoshe.qspace.pro": [qspaceProApp]]
        )
        let detector = AppDetector(workspace: ws)
        XCTAssertThrowsError(try detector.resolve(selector: .qspace)) { error in
            XCTAssertEqual((error as? FMError)?.exitCode, 4)
        }
    }

    // MARK: - Adapters & CLI

    func testQSpaceSelectionOutputs() throws {
        let ws = MockWorkspace(
            frontmost: qspaceProApp,
            running: ["com.jinghaoshe.qspace.pro": [qspaceProApp]]
        )
        let runner = MockScriptRunner { _, _ in
            .list([
                .string("file:///Users/kcchung/Downloads/a%20b.pdf"),
                .string("file:///Users/kcchung/Downloads/line1%0Aline2.txt"),
            ])
        }
        let cli = CLI(detector: AppDetector(workspace: ws), runner: runner)

        let nullRes = cli.run(arguments: ["selection", "--null"])
        XCTAssertEqual(nullRes.exitCode, 0)
        XCTAssertTrue(nullRes.stderr.isEmpty)
        let expectedNull = Data("/Users/kcchung/Downloads/a b.pdf\0/Users/kcchung/Downloads/line1\nline2.txt\0".utf8)
        XCTAssertEqual(nullRes.stdout, expectedNull)

        let jsonRes = cli.run(arguments: ["selection", "--json"])
        XCTAssertEqual(jsonRes.exitCode, 0)
        let decoded = try JSONDecoder().decode(SelectionJSONPayload.self, from: jsonRes.stdout)
        XCTAssertEqual(decoded.app, "qspace-pro")
        XCTAssertEqual(decoded.bundleId, "com.jinghaoshe.qspace.pro")
        XCTAssertEqual(decoded.selection, ["/Users/kcchung/Downloads/a b.pdf", "/Users/kcchung/Downloads/line1\nline2.txt"])
    }

    func testEmptySelectionAndOptInFallback() {
        let ws = MockWorkspace(
            frontmost: qspaceProApp,
            running: ["com.jinghaoshe.qspace.pro": [qspaceProApp]]
        )
        let runner = MockScriptRunner { source, _ in
            if source.contains("urlstr of root item") {
                return .list([.string("window"), .string("file:///Users/kcchung/Downloads")])
            }
            return .list([])
        }
        let cli = CLI(detector: AppDetector(workspace: ws), runner: runner)

        let emptyRes = cli.run(arguments: ["selection"])
        XCTAssertEqual(emptyRes.exitCode, 2)
        XCTAssertTrue(emptyRes.stdout.isEmpty)
        XCTAssertFalse(emptyRes.stderr.isEmpty)

        let fallbackRes = cli.run(arguments: ["selection", "--fallback-cwd"])
        XCTAssertEqual(fallbackRes.exitCode, 0)
        XCTAssertEqual(String(data: fallbackRes.stdout, encoding: .utf8), "/Users/kcchung/Downloads\n")
    }

    func testFinderNoWindowContext() throws {
        let ws = MockWorkspace(
            frontmost: finderApp,
            running: ["com.apple.finder": [finderApp]]
        )
        let runner = MockScriptRunner { _, _ in
            .list([.string("none"), .string(""), .list([]), .list([])])
        }
        let cli = CLI(detector: AppDetector(workspace: ws), runner: runner)

        let ctxRes = cli.run(arguments: ["context", "--json"])
        XCTAssertEqual(ctxRes.exitCode, 0)
        let ctx = try JSONDecoder().decode(FileManagerContext.self, from: ctxRes.stdout)
        XCTAssertEqual(ctx.app, "finder")
        XCTAssertNil(ctx.cwd)
        XCTAssertEqual(ctx.source, .none)
        XCTAssertTrue(ctx.selection.isEmpty)
        XCTAssertTrue(ctx.windows.isEmpty)
    }

    func testErrorExitCodes() {
        let ws = MockWorkspace(
            frontmost: qspaceProApp,
            running: ["com.jinghaoshe.qspace.pro": [qspaceProApp]]
        )
        let permCLI = CLI(
            detector: AppDetector(workspace: ws),
            runner: MockScriptRunner { _, _ in
                throw FMError.permissionDenied("Automation permission denied (-1743)")
            }
        )
        XCTAssertEqual(permCLI.run(arguments: ["cwd"]).exitCode, 5)

        let timeoutCLI = CLI(
            detector: AppDetector(workspace: ws),
            runner: MockScriptRunner { _, _ in
                throw FMError.timeout("Timed out")
            }
        )
        XCTAssertEqual(timeoutCLI.run(arguments: ["cwd"]).exitCode, 6)
    }

    func testUsageErrors() {
        let ws = MockWorkspace(frontmost: nil, running: [:])
        let cli = CLI(detector: AppDetector(workspace: ws), runner: MockScriptRunner { _, _ in .empty })

        XCTAssertEqual(cli.run(arguments: ["selection", "--json", "--null"]).exitCode, 64)
        XCTAssertEqual(cli.run(arguments: ["cwd", "--fallback-cwd"]).exitCode, 64)
        XCTAssertEqual(cli.run(arguments: ["cwd", "--all"]).exitCode, 64)
        XCTAssertEqual(cli.run(arguments: ["cwd", "--app", "all"]).exitCode, 64)
        XCTAssertEqual(cli.run(arguments: ["cwd", "--app", "invalid"]).exitCode, 64)
        XCTAssertEqual(cli.run(arguments: ["unknown"]).exitCode, 64)
    }

    func testWindowsAllAcrossApps() throws {
        let ws = MockWorkspace(
            frontmost: terminalApp,
            running: [
                "com.jinghaoshe.qspace.pro": [qspaceProApp],
                "com.apple.finder": [finderApp],
            ]
        )
        let runner = MockScriptRunner { source, _ in
            if source.contains("com.jinghaoshe.qspace.pro") {
                return .list([
                    .list([.string("UUID-1"), .string("Default - Downloads"), .string("file:///Users/kcchung/Downloads")]),
                ])
            }
            if source.contains("com.apple.finder") {
                return .list([
                    .list([.string("42"), .string("Documents"), .string("/Users/kcchung/Documents/")]),
                ])
            }
            return .list([])
        }
        let cli = CLI(detector: AppDetector(workspace: ws), runner: runner)

        let res = cli.run(arguments: ["windows", "--all", "--json"])
        XCTAssertEqual(res.exitCode, 0)
        let payload = try JSONDecoder().decode(WindowsJSONPayload.self, from: res.stdout)
        XCTAssertNil(payload.app)
        XCTAssertNil(payload.bundleId)
        XCTAssertEqual(payload.windows, ["/Users/kcchung/Downloads", "/Users/kcchung/Documents"])
        XCTAssertEqual(payload.items.count, 2)
        XCTAssertEqual(payload.items[0].app, "qspace-pro")
        XCTAssertEqual(payload.items[0].appName, "QSpace Pro")
        XCTAssertEqual(payload.items[0].name, "Default - Downloads")
        XCTAssertEqual(payload.items[0].id, "UUID-1")
        XCTAssertEqual(payload.items[1].app, "finder")
        XCTAssertEqual(payload.items[1].appName, "Finder")
        XCTAssertEqual(payload.items[1].name, "Documents")
        XCTAssertEqual(payload.items[1].path, "/Users/kcchung/Documents")
    }

    func testQSpaceResolvesSelectedFolderOrFileParent() throws {
        let dirSet: Set<String> = [
            "/Users/kcchung/Project",
            "/Users/kcchung/Project/09.",
            "/Users/kcchung/Downloads",
            "/Users/kcchung/Downloads/sub",
        ]
        let mockIsDir: @Sendable (String) -> Bool = { dirSet.contains($0) }

        XCTAssertEqual(PathUtils.resolveFolderPath("/Users/kcchung/Project/09.", isDirectory: mockIsDir), "/Users/kcchung/Project/09.")
        XCTAssertEqual(PathUtils.resolveFolderPath("/Users/kcchung/Downloads/sub/report.pdf", isDirectory: mockIsDir), "/Users/kcchung/Downloads/sub")
        XCTAssertEqual(PathUtils.resolveFolderPath("/Users/kcchung/Downloads/video.mp4", isDirectory: mockIsDir), "/Users/kcchung/Downloads")

        let runner = MockScriptRunner { source, _ in
            if source.contains("set winItems to {}") {
                return .list([
                    // Selected folder -> should return selected folder
                    .list([
                        .string("W1"),
                        .string("* - Project"),
                        .string("file:///Users/kcchung/Project"),
                        .string("file:///Users/kcchung/Project/09."),
                    ]),
                    // Selected file inside subfolder -> should return subfolder
                    .list([
                        .string("W2"),
                        .string("Default - Downloads"),
                        .string("file:///Users/kcchung/Downloads"),
                        .string("file:///Users/kcchung/Downloads/sub/report.pdf"),
                    ]),
                    // No selection -> should return root item
                    .list([
                        .string("W3"),
                        .string("Plain - Downloads"),
                        .string("file:///Users/kcchung/Downloads"),
                        .string(""),
                    ]),
                ])
            }
            // cwd query
            return .list([
                .string("window"),
                .string("file:///Users/kcchung/Project"),
                .string("file:///Users/kcchung/Project/09."),
            ])
        }

        let adapter = QSpaceAdapter(kind: .qspacePro, runner: runner, isDirectory: mockIsDir)
        let wins = try adapter.windowDetails(timeoutSeconds: 3.0)
        XCTAssertEqual(wins.count, 3)
        XCTAssertEqual(wins[0].path, "/Users/kcchung/Project/09.")
        XCTAssertEqual(wins[0].name, "* - 09.")
        XCTAssertEqual(wins[1].path, "/Users/kcchung/Downloads/sub")
        XCTAssertEqual(wins[1].name, "Default - sub")
        XCTAssertEqual(wins[2].path, "/Users/kcchung/Downloads")
        XCTAssertEqual(wins[2].name, "Plain - Downloads")

        let cwd = try adapter.cwd(timeoutSeconds: 3.0)
        XCTAssertEqual(cwd?.path, "/Users/kcchung/Project/09.")
        XCTAssertEqual(cwd?.source, .window)
    }
}
