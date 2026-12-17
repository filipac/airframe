import AirframeProtocol
import AppKit
import Common
import Foundation

/// Airframe can be started by a shell inside Herdr, but none of its child
/// terminals are that pane. NSWorkspace merges a launch configuration with
/// the caller’s environment, so omitting these from its dictionary is not
/// sufficient. Clear just the inherited pane identity before AppKit starts.
func detachFromLauncherPane(environment: [String: String], remove: (String) -> Void) {
    // A noninteractive runner can disable color for its build output. Let
    // interactive terminals and the user's shell choose their own palette.
    if environment["TERM"] == "dumb", environment["NO_COLOR"] != nil {
        remove("NO_COLOR")
    }
    for key in ["HERDR_ENV", "HERDR_BIN_PATH", "HERDR_SOCKET_PATH",
                "HERDR_WORKSPACE_ID", "HERDR_TAB_ID", "HERDR_PANE_ID"] {
        remove(key)
    }
}

/// Resolve CLI modes before SwiftUI creates a menu or requests Accessibility.
@MainActor public func prepareAirframe() {
    detachFromLauncherPane(environment: ProcessInfo.processInfo.environment) { key in unsafe _ = unsetenv(key) }
    unsafe _isUnitTest = false
    initServerArgs()
    if let command = serverArgs.loginItem { command.run() }
    if let path = serverArgs.restoreLayout {
        guard serverArgs.trial && !serverArgs.isReadOnly else {
            exit(EXIT_CODE_TWO, err: "--restore-layout requires a managing --trial")
        }
        do { TrialRestart.prepare(try TrialLayout.read(path)) }
        catch { exit(EXIT_CODE_TWO, err: "Cannot read this trial layout. The backup is incomplete or incompatible.") }
    }
    if serverArgs.checkConfig { checkConfiguration() }
    if serverArgs.onlyPID != nil && !serverArgs.trial {
        exit(EXIT_CODE_TWO, err: "--only-pid requires --trial")
    }
    if LocalClient.fixtureID != nil && !serverArgs.isReadOnly && (!serverArgs.trial || serverArgs.onlyPID == nil || serverArgs.configLocation == nil) {
        exit(EXIT_CODE_TWO, err: "An isolated fixture needs --trial, --only-pid and --config-path")
    }
    let initial = readConfig(forceConfigUrl: nil)
    if !initial.parseConfigResult.errors.isEmpty { checkConfiguration() }
    config = initial.parseConfigResult.config
    configUrl = initial.configUrl
    if !serverArgs.isReadOnly, let issue = managementConflict() {
        exit(EXIT_CODE_TWO, err: issue)
    }
    acquireServerLock()
    unsafe _isCli = false
    initTerminationHandler()
    interceptTermination(SIGINT)
    interceptTermination(SIGTERM)
    if serverArgs.isReadOnly {
        DesktopState.shared.observe()
        startUnixSocketServer()
        RunLoop.main.run()
        exit(EXIT_CODE_ZERO)
    }
    if LocalClient.fixtureID != nil {
        NSApplication.shared.setActivationPolicy(.accessory)
        initAppBundle()
        RunLoop.main.run()
        exit(EXIT_CODE_ZERO)
    }
}

func managementConflict() -> String? {
    switch ManagerProbe.aerospace() {
        case .active: "AeroSpace is managing windows. Save your layout and pause AeroSpace first, or start Airframe with --observe."
        case .unavailable: "Cannot confirm AeroSpace is paused. Airframe will not take over."
        case .disabled, .offline: nil
        case .observing: nil
    }
}

@MainActor public func initAppBundle() {
    Task.startUnstructured {
        if serverArgs.onlyPID != nil && !AXIsProcessTrusted() {
            exit(EXIT_CODE_TWO, err: "A PID-limited trial needs Accessibility permission. No windows were changed.")
        }
        await waitForAccessibilityPermission_nonCancellable()
        // Permission might have been granted long after launch.
        if let issue = managementConflict() { exit(EXIT_CODE_TWO, err: issue) }
        let loaded = await reloadConfig_nonCancellable()
        guard loaded.isOk else { exit(EXIT_CODE_TWO, err: loaded.stdout) }
        DeskTree.active.prepareInitialWorkspaces()
        if LocalClient.fixtureID == nil { GlobalObserver.initObserver() }
        await runHeavyCompleteRefreshSession(
            .startup,
            // It's important for the first initialization to be non cancellable
            // to make sure that isStartup propagates to all places
            assumeCancellable: false,
            layoutWorkspaces: false,
        )
        try await runLightSession(.startup, .forceRun) {
            if !TrialRestart.afterInventory() { smartLayoutAtStartup() }
            if !serverArgs.trial { _ = await config.afterStartupCommand.run(.defaultEnv, .emptyStdin) }
        }
        DesktopState.shared.ready = true
        DesktopState.shared.refresh()
        startUnixSocketServer()
    }
}

@MainActor
private func smartLayoutAtStartup() {
    let workspace = globalFocus.workspace
    let root = workspace.rootTilingContainer
    switch root.children.count <= 3 {
        case true: root.layout = .tiles
        case false: root.layout = .accordion
    }
}

var isStartup: Bool { refreshSessionEvent?.isStartup == true }

struct ServerArgs: Sendable {
    var configLocation: String? = nil
    var isReadOnly: Bool = false
    var trial = false
    var restoreLayout: String?
    var checkConfig = false
    var loginItem: LoginItemCommand?
    var json = false
    var onlyPID: pid_t?
}

private let serverHelp = """
    USAGE: \(CommandLine.arguments.first ?? "Airframe.app/Contents/MacOS/AirframeApp") [<options>]

    OPTIONS:
      -h, --help              Print help
      -v, --version           Print Airframe.app version
      --config-path <path>    Explicit .json5 or .toml config to load instead of
                              ~/.config/airframe/airframe.json5 or AeroSpace TOML
      --check-config [--json] Check the effective configuration and exit
      --login-item status     Print the login status of this app and exit
      --login-item sync       Apply start-at-login from your Airframe config and exit
      --observe, --read-only  Expose status and a display inventory without managing windows
      --trial                 Skip login registration and after-startup commands
      --restore-layout <path> Restore a private restart snapshot during a trial
      --only-pid <pid>        Restrict a trial to windows of one process
    """

nonisolated(unsafe) private var _serverArgs = ServerArgs()
var serverArgs: ServerArgs { unsafe _serverArgs }
private func initServerArgs() {
    let args = CommandLine.arguments.slice(1...) ?? []
    if args.contains(where: { $0 == "-h" || $0 == "--help" }) {
        exit(EXIT_CODE_ZERO, out: serverHelp)
    }
    var index = 0
    while index < args.count {
        let current = args[index]
        index += 1
        switch current {
            case "--version", "-v":
                exit(EXIT_CODE_ZERO, out: "\(aeroSpaceAppVersion) \(gitHash)")
            case "--login-item":
                guard args.count == 2, index == 1, let operation = LoginItemCommand(rawValue: args[1]) else {
                    exit(EXIT_CODE_TWO, err: "Usage: AirframeApp --login-item status|sync")
                }
                unsafe _serverArgs.loginItem = operation
                index += 1
            case "--config-path":
                switch args.getOrNil(atIndex: index) {
                    case let arg?: unsafe _serverArgs.configLocation = arg
                    case nil: exit(EXIT_CODE_TWO, err: "Missing <path> in --config-path flag")
                }
                index += 1
            case "--read-only", "--observe": unsafe _serverArgs.isReadOnly = true
            case "--trial": unsafe _serverArgs.trial = true
            case "--check-config": unsafe _serverArgs.checkConfig = true
            case "--json" where args.contains("--check-config"): unsafe _serverArgs.json = true
            case "--restore-layout":
                guard let path = args.getOrNil(atIndex: index), !path.isEmpty, serverArgs.restoreLayout == nil else {
                    exit(EXIT_CODE_TWO, err: "Supply one layout path for --restore-layout")
                }
                unsafe _serverArgs.restoreLayout = path
                index += 1
            case "--only-pid":
                guard let arg = args.getOrNil(atIndex: index), let pid = pid_t(arg), pid > 0 else {
                    exit(EXIT_CODE_TWO, err: "Expected a positive --only-pid")
                }
                unsafe _serverArgs.onlyPID = pid
                index += 1
            case "-NSDocumentRevisionsDebugMode" where isDebug:
                // Skip Xcode CLI args.
                // Usually it's '-NSDocumentRevisionsDebugMode NO'/'-NSDocumentRevisionsDebugMode YES'
                while args.getOrNil(atIndex: index)?.starts(with: "-") == false { index += 1 }
            default:
                exit(EXIT_CODE_TWO, err: "Unrecognized flag \(current.singleQuoted)")
        }
    }
    if let path = serverArgs.configLocation, !FileManager.default.fileExists(atPath: path) {
        exit(EXIT_CODE_TWO, err: "\(path) doesn't exist")
    }
}
