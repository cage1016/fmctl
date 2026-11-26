import Foundation

public enum CommandKind: String, Sendable, Equatable {
    case detect
    case cwd
    case selection
    case windows
    case context
    case version
    case help
}

public struct ParsedArguments: Equatable, Sendable {
    public let command: CommandKind
    public let appSelector: AppSelector
    public let frontmostBundleId: String?
    public let outputMode: OutputMode
    public let fallbackToCWD: Bool
    public let timeoutSeconds: Double
}

public struct CLIResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: String

    public init(exitCode: Int32, stdout: Data = Data(), stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public struct CLI: Sendable {
    private let detector: AppDetector
    private let adapterFactory: @Sendable (FileManagerKind) -> FileManagerAdapter
    private let environment: [String: String]

    public init(
        detector: AppDetector = AppDetector(),
        runner: ScriptRunning = NSAppleScriptRunner(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.detector = detector
        self.environment = environment
        self.adapterFactory = { kind in
            switch kind {
            case .finder:
                return FinderAdapter(runner: runner)
            case .qspace, .qspacePro:
                return QSpaceAdapter(kind: kind, runner: runner)
            }
        }
    }

    public init(
        detector: AppDetector,
        adapterFactory: @escaping @Sendable (FileManagerKind) -> FileManagerAdapter,
        environment: [String: String] = [:]
    ) {
        self.detector = detector
        self.adapterFactory = adapterFactory
        self.environment = environment
    }

    public func run(arguments: [String]) -> CLIResult {
        do {
            let parsed = try parse(arguments: arguments)
            return try execute(parsed)
        } catch let error as FMError {
            let msg = (error.errorDescription ?? "Unknown error") + "\n"
            return CLIResult(exitCode: error.exitCode, stdout: Data(), stderr: msg)
        } catch {
            return CLIResult(exitCode: 6, stdout: Data(), stderr: "\(error.localizedDescription)\n")
        }
    }

    public func parse(arguments: [String]) throws -> ParsedArguments {
        if arguments.isEmpty {
            return ParsedArguments(
                command: .help,
                appSelector: .auto,
                frontmostBundleId: nil,
                outputMode: .plain,
                fallbackToCWD: false,
                timeoutSeconds: 3.0
            )
        }

        var command: CommandKind?
        var appSelector: AppSelector = .auto
        var frontmostBundleId: String? = environment["FMCTL_FRONTMOST_BUNDLE_ID"]
        var outputMode: OutputMode = .plain
        var hasJSON = false
        var hasNull = false
        var fallbackToCWD = false
        var timeoutSeconds = 3.0

        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "-h", "--help":
                return ParsedArguments(
                    command: .help,
                    appSelector: .auto,
                    frontmostBundleId: nil,
                    outputMode: .plain,
                    fallbackToCWD: false,
                    timeoutSeconds: 3.0
                )
            case "-v", "--version":
                return ParsedArguments(
                    command: .version,
                    appSelector: .auto,
                    frontmostBundleId: nil,
                    outputMode: .plain,
                    fallbackToCWD: false,
                    timeoutSeconds: 3.0
                )
            case "--json", "-j":
                hasJSON = true
                outputMode = .json
            case "--null", "-0":
                hasNull = true
                outputMode = .nullDelimited
            case "--fallback-cwd":
                fallbackToCWD = true
            case "--all", "-a":
                appSelector = .all
            case "--app":
                i += 1
                guard i < arguments.count else {
                    throw FMError.usageError("Missing value for --app (expected: auto|all|finder|qspace|qspace-pro)")
                }
                guard let sel = AppSelector(rawValue: arguments[i]) else {
                    throw FMError.usageError("Invalid value for --app: '\(arguments[i])' (expected: auto|all|finder|qspace|qspace-pro)")
                }
                appSelector = sel
            case "--frontmost-bundle-id":
                i += 1
                guard i < arguments.count else {
                    throw FMError.usageError("Missing value for --frontmost-bundle-id")
                }
                frontmostBundleId = arguments[i]
            case "--timeout":
                i += 1
                guard i < arguments.count, let ms = Double(arguments[i]), ms > 0 else {
                    throw FMError.usageError("Invalid value for --timeout (expected positive milliseconds)")
                }
                timeoutSeconds = ms / 1000.0
            default:
                if arg.hasPrefix("-") {
                    throw FMError.usageError("Unknown option: \(arg)")
                }
                if command == nil {
                    guard let cmd = CommandKind(rawValue: arg) else {
                        throw FMError.usageError("Unknown command: \(arg). Run 'fmctl --help' for usage.")
                    }
                    command = cmd
                } else {
                    throw FMError.usageError("Unexpected positional argument: \(arg)")
                }
            }
            i += 1
        }

        if hasJSON && hasNull {
            throw FMError.usageError("--json and --null cannot be used together")
        }

        guard let resolvedCommand = command else {
            throw FMError.usageError("Missing command. Run 'fmctl --help' for usage.")
        }

        if fallbackToCWD && resolvedCommand != .selection {
            throw FMError.usageError("--fallback-cwd is only valid with the 'selection' command")
        }

        if appSelector == .all && resolvedCommand != .windows {
            throw FMError.usageError("--all / --app all is only valid with the 'windows' command")
        }

        return ParsedArguments(
            command: resolvedCommand,
            appSelector: appSelector,
            frontmostBundleId: frontmostBundleId,
            outputMode: outputMode,
            fallbackToCWD: fallbackToCWD,
            timeoutSeconds: timeoutSeconds
        )
    }

    private func execute(_ parsed: ParsedArguments) throws -> CLIResult {
        switch parsed.command {
        case .help:
            return CLIResult(exitCode: 0, stdout: Data(Self.usageText.utf8))
        case .version:
            return CLIResult(exitCode: 0, stdout: Data("fmctl \(fmctlVersion)\n".utf8))
        case .detect:
            let (_, detected) = try detector.resolve(
                selector: parsed.appSelector,
                frontmostBundleIdOverride: parsed.frontmostBundleId
            )
            let data = try OutputFormatter.formatDetect(detected, mode: parsed.outputMode)
            return CLIResult(exitCode: 0, stdout: data)

        case .cwd:
            let (kind, _) = try detector.resolve(
                selector: parsed.appSelector,
                frontmostBundleIdOverride: parsed.frontmostBundleId
            )
            let adapter = adapterFactory(kind)
            guard let cwd = try adapter.cwd(timeoutSeconds: parsed.timeoutSeconds) else {
                throw FMError.emptyResult("No active window or desktop path in \(kind.displayName).")
            }
            let data = try OutputFormatter.formatCWD(kind: kind, cwd: cwd, mode: parsed.outputMode)
            return CLIResult(exitCode: 0, stdout: data)

        case .selection:
            let (kind, _) = try detector.resolve(
                selector: parsed.appSelector,
                frontmostBundleIdOverride: parsed.frontmostBundleId
            )
            let adapter = adapterFactory(kind)
            var paths = try adapter.selection(timeoutSeconds: parsed.timeoutSeconds)
            var fallbackUsed = false
            if paths.isEmpty && parsed.fallbackToCWD {
                if let cwd = try adapter.cwd(timeoutSeconds: parsed.timeoutSeconds) {
                    paths = [cwd.path]
                    fallbackUsed = true
                }
            }
            guard !paths.isEmpty else {
                throw FMError.emptyResult("No items selected in \(kind.displayName).")
            }
            let data = try OutputFormatter.formatSelection(
                kind: kind,
                paths: paths,
                fallbackUsed: fallbackUsed,
                mode: parsed.outputMode
            )
            return CLIResult(exitCode: 0, stdout: data)

        case .windows:
            if parsed.appSelector == .all {
                let running = detector.runningFileManagers(frontmostBundleIdOverride: parsed.frontmostBundleId)
                guard !running.isEmpty else {
                    throw FMError.appNotRunning("No supported file manager is currently running.")
                }
                var allItems: [WindowInfo] = []
                var firstError: Error?
                var anySucceeded = false
                for (kind, _) in running {
                    let adapter = adapterFactory(kind)
                    do {
                        let items = try adapter.windowDetails(timeoutSeconds: parsed.timeoutSeconds)
                        allItems.append(contentsOf: items)
                        anySucceeded = true
                    } catch {
                        if firstError == nil {
                            firstError = error
                        }
                    }
                }
                if !anySucceeded, let err = firstError {
                    throw err
                }
                guard !allItems.isEmpty else {
                    throw FMError.emptyResult("No open windows across running file managers.")
                }
                let data = try OutputFormatter.formatWindows(kind: nil, items: allItems, mode: parsed.outputMode)
                return CLIResult(exitCode: 0, stdout: data)
            }

            let (kind, _) = try detector.resolve(
                selector: parsed.appSelector,
                frontmostBundleIdOverride: parsed.frontmostBundleId
            )
            let adapter = adapterFactory(kind)
            let items = try adapter.windowDetails(timeoutSeconds: parsed.timeoutSeconds)
            guard !items.isEmpty else {
                throw FMError.emptyResult("No open windows in \(kind.displayName).")
            }
            let data = try OutputFormatter.formatWindows(kind: kind, items: items, mode: parsed.outputMode)
            return CLIResult(exitCode: 0, stdout: data)

        case .context:
            let (kind, _) = try detector.resolve(
                selector: parsed.appSelector,
                frontmostBundleIdOverride: parsed.frontmostBundleId
            )
            let adapter = adapterFactory(kind)
            let ctx = try adapter.context(timeoutSeconds: parsed.timeoutSeconds)
            let data = try OutputFormatter.formatContext(ctx)
            return CLIResult(exitCode: 0, stdout: data)
        }
    }

    public static let usageText = """
    fmctl \(fmctlVersion) — Universal File Manager CLI for macOS

    USAGE:
      fmctl <command> [options]

    COMMANDS:
      detect      Detect target file manager (finder | qspace | qspace-pro)
      cwd         Get active window/pane directory path
      selection   Get selected file/folder paths (no implicit cwd fallback)
      windows     Get directory paths of open windows (active pane per window)
      context     Get full file manager context as JSON
      version     Print version
      help        Show this help message

    OPTIONS:
      --app <auto|all|finder|qspace|qspace-pro>
                  Target file manager (default: auto; 'all' is valid for windows)
      --all, -a   (windows only) List windows across all running file managers
      --frontmost-bundle-id <bundle_id>
                  Override frontmost app bundle ID (env: FMCTL_FRONTMOST_BUNDLE_ID)
      --json, -j  Output structured JSON
      --null, -0  Output NUL-delimited paths (safe for filenames with newlines)
      --fallback-cwd
                  (selection only) Opt-in fallback to cwd when selection is empty
      --timeout <ms>
                  Apple Event timeout in milliseconds (default: 3000)
      -v, --version
                  Print version
      -h, --help  Show help

    EXIT CODES:
      0   Success
      2   Empty result (no selection / no open window)
      3   Unsupported or non-file-manager frontmost app
      4   Target file manager is not running
      5   Automation / TCC permission denied
      6   Execution failure or timeout
      64  Invalid CLI arguments
    """
}
