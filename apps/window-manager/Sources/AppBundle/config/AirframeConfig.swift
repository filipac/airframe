import Common
import Foundation

var airframeConfigURL: URL {
    let home = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config")
    return home.appending(path: "airframe/airframe.json5")
}

var airframeConfigTemplateURL: URL {
    Bundle.main.url(forResource: "airframe", withExtension: "json5")
        ?? defaultConfigUrl.deletingLastPathComponent().appending(path: "airframe.json5")
}

var airframeConfigTemplate: String {
    Result { try String(contentsOf: airframeConfigTemplateURL, encoding: .utf8) }.getOrDie()
}

/// Make unqualified script calls target the running manager only within its own hooks.
func airframeExecEnvironment(_ original: [String: String]) -> [String: String] {
    guard let resources = Bundle.main.resourceURL else { return original }
    let bin = resources.appending(path: "bin")
    let cli = bin.appending(path: "airframe")
    guard FileManager.default.isExecutableFile(atPath: cli.path) else { return original }
    var env = original
    env["AIRFRAME_CLI"] = cli.path
    let companion = resources.deletingLastPathComponent()
        .appending(path: "Helpers/AirframeCompanion.app/Contents/MacOS/aerospace-companion")
    if FileManager.default.isExecutableFile(atPath: companion.path) {
        env["AIRFRAME_COMPANION"] = companion.path
    } else {
        env.removeValue(forKey: "AIRFRAME_COMPANION")
    }
    env["PATH"] = bin.path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
    return env
}

/// Preserve existing bindings while routing only the companion's two known launch actions.
/// Pass the executable to Process directly, without shell expansion or global aliases.
func companionLaunch(_ script: String, environment: [String: String]) -> (URL, String)? {
    guard let path = environment["AIRFRAME_COMPANION"] else { return nil }
    let parts = script.split(whereSeparator: \.isWhitespace).map(String.init)
    guard parts.count == 2, ["toggle", "browser"].contains(parts[1]),
          ["~/.local/bin/aerospace-companion", "aerospace-companion"].contains(parts[0]) else { return nil }
    return (URL(filePath: path), parts[1])
}

private struct ConfigReport: Encodable {
    let path: String
    let startupWorkspace: String?
    struct Switcher: Encodable {
        let enabled: Bool
        let trigger: String
        let allWindowsTrigger: String
        let showBadges: Bool
        let holdMS: Int
        let hoverPreviewMS: Int
        let placement: String
        let scope: String
        let hideWindowlessApps: [String]
    }
    struct Effects: Encodable {
        let enabled: Bool
        let motion: String
        let durationMS: Int
    }
    let switcher: Switcher
    let effects: Effects
    let autoReload, reloadHUD, optionDragGroups, optionDragAnywhere: Bool
    let deskNames: [String]
    let agentTerminal: [String: Int]
    let centerFocus: [String: Int]
    let version: Int
    let workspaces: [String]
    let modes: [String: [String: String]]
    let monitorAssignments: Int
    let rules: Int
    let errors: [String]
    let warnings: [String]
}

@MainActor
func checkConfiguration() -> Never {
    let result = readConfig(forceConfigUrl: nil)
    let parsed = result.parseConfigResult
    let effective = parsed.config
    if serverArgs.json {
        let report = ConfigReport(
            path: result.configUrl.path, startupWorkspace: effective.preferredStartupWorkspace,
            switcher: .init(enabled: effective.switcher.enabled, trigger: effective.switcher.trigger.rawValue,
                            allWindowsTrigger: effective.switcher.allWindowsTrigger?.rawValue ?? "off",
                            showBadges: effective.switcher.showBadges,
                            holdMS: effective.switcher.holdMS, hoverPreviewMS: effective.switcher.hoverPreviewMS,
                            placement: effective.switcher.placement.rawValue,
                            scope: effective.switcher.scope.rawValue,
                            hideWindowlessApps: effective.switcher.hideWindowlessApps),
            effects: .init(enabled: effective.effects.enabled, motion: effective.effects.motion.rawValue, durationMS: effective.effects.durationMS),
            autoReload: effective.autoReloadConfig, reloadHUD: effective.showReloadHUD,
            optionDragGroups: effective.optionDragGroups, optionDragAnywhere: effective.optionDragAnywhere,
            deskNames: effective.desks.enabled ? effective.desks.names : [],
            agentTerminal: ["width-percent": effective.agentTerminal.widthPercent,
                            "height-percent": effective.agentTerminal.heightPercent,
                            "duration-ms": effective.agentTerminal.durationMS,
                            "border-width": effective.agentTerminal.borderWidth,
                            "shadow-opacity": effective.agentTerminal.shadowOpacity],
            centerFocus: ["percent": effective.centerFocus.percent, "small-percent": effective.centerFocus.smallPercent,
                          "small-width": effective.centerFocus.smallWidth], version: effective.configVersion.rawValue,
            workspaces: effective.persistentWorkspaces.sorted(),
            modes: effective.modes.mapValues { mode in
                mode.bindings.mapValues { $0.commands.shellOfCommandsDescription }
            },
            monitorAssignments: effective.workspaceToMonitorForceAssignment.count,
            rules: effective.onWindowDetected.count,
            errors: parsed.errors.map { $0.description(.error) },
            warnings: parsed.warnings.map { $0.description(.warning) }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        do { print(String(decoding: try encoder.encode(report), as: UTF8.self)) }
        catch { exit(EXIT_CODE_TWO, err: error.localizedDescription) }
        exit(parsed.errors.isEmpty ? EXIT_CODE_ZERO : EXIT_CODE_TWO)
    }
    let format = result.configUrl.isJSONConfig ? "Airframe JSON5" : "AeroSpace TOML"
    print("\(format) · \(result.configUrl.path)")
    print("Config v\(effective.configVersion) · \(effective.onWindowDetected.count) window rules · \(effective.workspaceToMonitorForceAssignment.count) monitor assignments")
    let fx = effective.effects
    print("\(effective.persistentWorkspaces.count) persistent workspaces · effects \(fx.enabled ? fx.motion.rawValue : "off") · \(fx.durationMS) ms")
    if let preferred = effective.preferredStartupWorkspace { print("Startup workspace · \(preferred)") }
    let deck = effective.switcher
    let center = effective.centerFocus
    print("Center Focus · \(center.percent)% large · \(center.smallPercent)% built-in or ≤ \(center.smallWidth) pt")
    print("Auto reload \(effective.autoReloadConfig ? "on" : "off") · HUD \(effective.showReloadHUD ? "on" : "off")")
    if effective.desks.enabled { print("Desks · \(effective.desks.names.joined(separator: " / "))") }
    if deck.enabled {
        print("Window Deck · hold \(deck.trigger.label) \(deck.holdMS) ms · \(deck.placement.rawValue) · \(deck.scope.label)")
        if let all = deck.allWindowsTrigger { print("  All Windows · hold \(all.label) \(deck.holdMS) ms") }
        print("  Hover preview · \(deck.hoverPreviewMS == 0 ? "off" : "\(deck.hoverPreviewMS) ms")")
        print("  Dock badges · \(deck.showBadges ? "on" : "off")")
    }
    let execEnvironment = airframeExecEnvironment(effective.execConfig.envVariables)
    for mode in effective.modes.keys.sorted() {
        guard let bindings = effective.modes[mode]?.bindings else { continue }
        print("\(mode) · \(bindings.count) shortcuts")
        for binding in bindings.values.sorted(by: { $0.descriptionWithKeyCode < $1.descriptionWithKeyCode }) {
            for command in binding.commands.flatten() {
                if command.info.kind.rawValue == "agent-terminal" { print("  Agent Terminal · \(binding.descriptionWithKeyNotation)") }
                if command.info.kind.rawValue == "center-focus" { print("  Center Focus · \(binding.descriptionWithKeyNotation)") }
                if command.info.kind.rawValue == "group-zoom" {
                    print("  Group Zoom · \(binding.descriptionWithKeyNotation)")
                }
                guard let exec = command as? ExecAndForgetCommand else { continue }
                if let path = missingScript(in: exec.args.bashScript, environment: execEnvironment) {
                    eprint("[WARNING] \(binding.descriptionWithKeyNotation) references missing script \(path)")
                }
            }
        }
    }
    for diagnostic in parsed.warnings { eprint(diagnostic.description(.warning)) }
    for diagnostic in parsed.errors { eprint(diagnostic.description(.error)) }
    exit(parsed.errors.isEmpty ? EXIT_CODE_ZERO : EXIT_CODE_TWO)
}

// Inspect only simple static paths. A config check must never evaluate a shell expression.
func missingScript(in script: String, environment: [String: String] = [:]) -> String? {
    // Match ExecAndForgetCommand. A legacy Companion binding uses our
    // helper even on a new Mac with no standalone executable in ~/.local.
    if let (url, _) = companionLaunch(script, environment: environment) {
        return FileManager.default.isExecutableFile(atPath: url.path) ? nil : url.path
    }
    let words = script.split(whereSeparator: \.isWhitespace).map(String.init)
    let path: String
    if words.count >= 4, words[0] == "cd", words[2] == "&&", words[3].hasPrefix("./") {
        path = (words[1] as NSString).appendingPathComponent(String(words[3].dropFirst(2)))
    } else if let first = words.first, first.hasPrefix("~/") || first.hasPrefix("/") {
        path = first
    } else { return nil }
    guard !path.contains("$"), !path.contains("'"), !path.contains("\"") else { return nil }
    return FileManager.default.isExecutableFile(atPath: (path as NSString).expandingTildeInPath) ? nil : path
}
