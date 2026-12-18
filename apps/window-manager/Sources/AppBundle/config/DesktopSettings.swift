import Common
import Foundation

struct AgentTerminalConfig: Equatable, Sendable {
    var widthPercent = 64
    var heightPercent = 65
    var durationMS = 160
    var borderWidth = 4
    var shadowOpacity = 45
}

func parseAgentTerminal(_ raw: OrderedJson, _ c: inout ConfigParserContext) -> AgentTerminalConfig {
    var result = AgentTerminalConfig()
    let path = ConfigBacktrace.rootKey("agent-terminal")
    guard let settings = raw.asDictOrNil else {
        c.errors.append(.init(path, "Expected an object"))
        return result
    }
    for (name, value) in settings {
        let field = path + .key(name)
        switch name {
            case "width-percent", "height-percent":
                guard let amount = value.asIntOrNil, (20...100).contains(amount) else {
                    c.errors.append(.init(field, "Choose an integer from 20 to 100"))
                    continue
                }
                if name == "width-percent" { result.widthPercent = amount }
                else { result.heightPercent = amount }
            case "border-width":
                if let pt = value.asIntOrNil, (0...6).contains(pt) { result.borderWidth = pt }
                else { c.errors.append(.init(field, "Choose 0–6 points")) }
            case "shadow-opacity":
                if let percent = value.asIntOrNil, (0...100).contains(percent) { result.shadowOpacity = percent }
                else { c.errors.append(.init(field, "Choose an integer from 0 to 100")) }
            case "duration-ms":
                if let ms = value.asIntOrNil, (0...600).contains(ms) { result.durationMS = ms }
                else { c.errors.append(.init(field, "Choose 0–600 milliseconds")) }
            default: c.errors.append(unknownKeyDiagnostic(field))
        }
    }
    return result
}

struct WindowDeckConfig: Equatable, Sendable {
    enum Trigger: String {
        case option, optionCommand = "option-command", controlOption = "control-option"

        var label: String {
            switch self {
                case .option: "Option"
                case .optionCommand: "Option + Command"
                case .controlOption: "Control + Option"
            }
        }
    }
    var trigger: Trigger = .option
    var allWindowsTrigger: Trigger?
    enum Placement: String { case center, right }
    enum Scope: String, Sendable, CaseIterable {
        case workspace, desk, all
        var label: String {
            switch self {
                case .workspace: "Current workspace"
                case .desk: "Current desk"
                case .all: "All windows"
            }
        }
    }
    var enabled = false
    var holdMS = 1300
    var hoverPreviewMS = 450
    var placement = Placement.center
    var scope: Scope = .workspace
    var showBadges = true
    var includeRunningApps = true
    var hideWindowlessApps: [String] = []
    var allDisplays = false

    func hidesWindowlessApp(name: String, bundleID: String) -> Bool {
        hideWindowlessApps.contains {
            $0.caseInsensitiveCompare(name) == .orderedSame || $0.caseInsensitiveCompare(bundleID) == .orderedSame
        }
    }
}

struct DesksConfig: Equatable, Sendable {
    var enabled = false
    var names = ["Home", "Work"]
    var display = "main"
    var followNativeSpaces = true
    var optionScroll = true
    var invertOptionScroll = false
    var focusPinned = true
    var scrolling = ScrollingOptions()
    var widthPresets = [25, 33, 50, 67, 75]
    var screenModes: [String: DeskScreenModes] = [:]
}

func parseWindowDeck(_ raw: OrderedJson, _ c: inout ConfigParserContext) -> WindowDeckConfig {
    var config = WindowDeckConfig()
    let path = ConfigBacktrace.rootKey("switcher")
    guard let values = raw.asDictOrNil else {
        c.errors.append(.init(path, "Expected an object"))
        return config
    }
    for (name, value) in values {
        let field = path + .key(name)
        switch name {
            case "enabled":
                config.enabled = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.enabled
            case "trigger":
                if let trigger = value.asStringOrNil.flatMap(WindowDeckConfig.Trigger.init(rawValue:)) { config.trigger = trigger }
                else { c.errors.append(.init(field, "Expected 'option', 'option-command' or 'control-option'")) }
            case "all-windows-trigger":
                if value.asStringOrNil == "off" { config.allWindowsTrigger = nil }
                else if let trigger = value.asStringOrNil.flatMap(WindowDeckConfig.Trigger.init(rawValue:)), trigger != .option {
                    config.allWindowsTrigger = trigger
                } else {
                    c.errors.append(.init(field, "Expected 'control-option', 'option-command' or 'off'"))
                }
            case "hold-ms":
                if let delay = value.asIntOrNil, (50...5000).contains(delay) { config.holdMS = delay }
                else { c.errors.append(.init(field, "Use a delay between 50 and 5000 milliseconds")) }
            case "hover-preview-ms":
                if let delay = value.asIntOrNil, delay == 0 || (150...5000).contains(delay) { config.hoverPreviewMS = delay }
                else { c.errors.append(.init(field, "Use 0 to disable or a delay of 150–5000 milliseconds")) }
            case "placement":
                if let placement = value.asStringOrNil.flatMap(WindowDeckConfig.Placement.init(rawValue:)) { config.placement = placement }
                else { c.errors.append(.init(field, "Expected 'center' or 'right'")) }
            case "scope":
                if let scope = value.asStringOrNil.flatMap(WindowDeckConfig.Scope.init(rawValue:)) { config.scope = scope }
                else { c.errors.append(.init(field, "Expected 'workspace', 'desk' or 'all'")) }
            case "show-badges":
                config.showBadges = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.showBadges
            case "include-running-apps":
                config.includeRunningApps = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.includeRunningApps
            case "hide-windowless-apps":
                guard let apps = parseArrayOfStrings(value, field).getOrNil(appendErrorTo: &c.errors) else { continue }
                if let index = apps.firstIndex(where: {
                    $0.isEmpty || $0 != $0.trimmingCharacters(in: .whitespacesAndNewlines) ||
                    $0.rangeOfCharacter(from: .controlCharacters) != nil
                }) {
                    c.errors.append(.init(field + .index(index), "Use an app name or bundle ID without surrounding spaces or control characters"))
                } else {
                    config.hideWindowlessApps = apps
                }
            case "all-displays":
                config.allDisplays = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.allDisplays
            default: c.errors.append(unknownKeyDiagnostic(field))
        }
    }
    if config.allWindowsTrigger == config.trigger {
        c.errors.append(.init(path + .key("all-windows-trigger"), "Choose a different shortcut from switcher.trigger"))
    }
    if config.trigger != .option, values["hold-ms"] == nil { config.holdMS = 100 }
    return config
}

func parseDesks(_ raw: OrderedJson, _ c: inout ConfigParserContext) -> DesksConfig {
    var config = DesksConfig()
    let path = ConfigBacktrace.rootKey("desks")
    guard let values = raw.asDictOrNil else {
        c.errors.append(.init(path, "Expected an object"))
        return config
    }
    for (name, value) in values {
        let field = path + .key(name)
        switch name {
            case "enabled":
                config.enabled = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.enabled
            case "names":
                guard let names = parseArrayOfStrings(value, field).getOrNil(appendErrorTo: &c.errors) else { continue }
                if (2...12).contains(names.count), Set(names).count == names.count, names.allSatisfy({
                    (1...40).contains($0.count) && !$0.hasPrefix("-") && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    $0.rangeOfCharacter(from: .controlCharacters) == nil
                }) {
                    config.names = names
                } else { c.errors.append(.init(field, "Choose 2–12 distinct desk names of 1–40 characters")) }
            case "display":
                if let display = value.asStringOrNil, !display.isEmpty { config.display = display }
                else { c.errors.append(.init(field, "Use 'main' or a display name")) }
            case "scrolling":
                parseScrollingOptions(value, at: field, into: &config, context: &c)
            case "screen-modes":
                config.screenModes = parseScreenModes(value, at: field, context: &c)
            case "focus-pinned":
                config.focusPinned = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.focusPinned
            case "option-scroll":
                config.optionScroll = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.optionScroll
            case "wrap-option-scroll":
                config.scrolling.wrapOptionScroll = parseBool(value, field).getOrNil(appendErrorTo: &c.errors)
            case "invert-option-scroll":
                config.invertOptionScroll = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.invertOptionScroll
            case "follow-native-spaces":
                config.followNativeSpaces = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? config.followNativeSpaces
            default: c.errors.append(unknownKeyDiagnostic(field))
        }
    }
    for desk in config.screenModes.keys.sorted() where !config.names.contains(desk) {
        c.errors.append(.init(path + .key("screen-modes") + .key(desk), "Add this desk to desks.names first"))
    }
    return config
}
