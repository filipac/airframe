import AppKit
import Common

struct ReloadConfigCommand: Command {
    let args: ReloadConfigCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let result = await reloadConfig_nonCancellable(args: args)
        if !result.stdout.isEmpty {
            io.out(result.stdout)
        }
        if !result.stderr.isEmpty {
            io.err(result.stderr)
        }
        return .from(bool: result.isOk)
    }
}

struct ReloadConfigResult {
    let isOk: Bool
    var appliedChanges = false
    let stdout: String
    let stderr: String
}

@MainActor func reloadConfig_nonCancellable(
    args: ReloadConfigCmdArgs = ReloadConfigCmdArgs(rawArgs: []),
    forceConfigUrl: URL? = nil,
    observed: Data? = nil,
) async -> ReloadConfigResult {
    let automatic = observed != nil
    let previous = config
    let result = readConfig(forceConfigUrl: forceConfigUrl, observed: observed)
    let parseResult = result.parseConfigResult
    let warningsAsErrors = args.warningsAsErrors

    var errors = parseResult.errors.map { $0.description(.error) }
    if errors.isEmpty, let issue = DeskActions.validationError(for: parseResult.config.desks) { errors.append(issue) }
    var warnings = parseResult.warnings.map { $0.description(.warning) }
    let containsWarnings = !parseResult.warnings.isEmpty

    if !args.noGui && !automatic {
        let lines = errors + warnings
        switch true {
            case !errors.isEmpty:
                let msg = failedToParseMsg(configUrl: result.configUrl, errorsCount: errors.count, warningsCount: parseResult.warnings.count, lines: lines)
                MessageModel.shared.message = Message(body: msg, containsWarnings: containsWarnings)
            case warningsAsErrors && !warnings.isEmpty:
                let msg = parsedWithWarningsMsg(configUrl: result.configUrl, warningsCount: parseResult.warnings.count, lines: lines)
                MessageModel.shared.message = Message(body: msg, containsWarnings: containsWarnings)
            default:
                MessageModel.shared.message = nil
        }
    }
    let valid = errors.isEmpty && (!warningsAsErrors || !containsWarnings)
    let differences = valid && automatic ? ConfigChanges.describe(from: previous, to: parseResult.config) : []
    let apply = valid && !args.dryRun && (!automatic || !differences.isEmpty)
    // A comment-only save changes the file we compare without needing to
    // rebind shortcuts or lay out windows. Never accept a dry run or a failed edit.
    if valid && !args.dryRun && !apply && configUrl == result.configUrl {
        config.sourceText = parseResult.config.sourceText
    }
    if apply {
        let keysChanged = !automatic || previous.modes != parseResult.config.modes
        TrayMenuModel.shared.lastReloadConfigContainedWarnings = containsWarnings
        if keysChanged { resetHotKeys() }
        config = parseResult.config
        configUrl = result.configUrl
        if !automatic || previous.desks != config.desks { DeskActions.configure() }
        if !isUnitTest {
            GroupDrag.shared.cancel()
            GroupDragInput.configure()
            if !automatic || previous.agentTerminal != config.agentTerminal ||
                previous.effects.focusColor != config.effects.focusColor || previous.autoReloadConfig != config.autoReloadConfig {
                AgentTerminal.shared.configure()
            }
            if !automatic || previous.effects != config.effects { AirframeEffects.shared.isEnabled = config.effects.enabled }
            if !automatic || previous.switcher != config.switcher { WindowDeck.shared.configure() }
        }
        if keysChanged {
            await activateMode_nonCancellable(activeMode.flatMap { config.modes[$0] == nil ? mainModeId : $0 })
        }
        if !automatic || previous.airframeLogin != config.airframeLogin { syncStartAtLogin() }
        syncFocusFollowsMouse(config)
        syncConfigFileWatcher()
    }
    if automatic && config.showReloadHUD && !isUnitTest {
        if valid {
            let details = differences.isEmpty ? ["No settings changed"] : differences
            ConfigReloadHUD.shared.show(title: "Config reloaded", details: details, isError: false)
        } else {
            let details = ConfigChanges.problem(parseResult.errors.first, count: errors.count)
            ConfigReloadHUD.shared.show(title: "Couldn’t reload config", details: details, isError: true)
        }
    }

    if warningsAsErrors {
        errors += warnings
        warnings = []
    }

    return ReloadConfigResult(
        isOk: errors.isEmpty,
        appliedChanges: apply,
        stdout: errors.joined(separator: "\n\n"),
        stderr: warnings.joined(separator: "\n\n"),
    )
}

private func failedToParseMsg(configUrl: URL, errorsCount: Int, warningsCount: Int, lines: [String]) -> String {
    let path = configUrl.absoluteURL.path.singleQuoted
    let header = "Failed to parse \(path). \(errorsCount) error(s). \(warningsCount) warning(s)"
    return "\(header)\n\n\(lines.joined(separator: "\n\n"))"
}

private func parsedWithWarningsMsg(configUrl: URL, warningsCount: Int, lines: [String]) -> String {
    let path = configUrl.absoluteURL.path.singleQuoted
    let header = "Parsed \(path) with \(warningsCount) warning(s). Feel free to close this window."
    return "\(header)\n\n\(lines.joined(separator: "\n\n"))"
}
