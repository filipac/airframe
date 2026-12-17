import Common
import Foundation

struct EffectsConfig: Equatable, Sendable {
    enum Motion: String { case spring, easeOut = "ease-out", none }
    var enabled = true
    var durationMS = 180
    var motion = Motion.spring
    var focusColor = "#61C9BB"
    var borderWidth = 2
}

func parseEffects(_ raw: OrderedJson, _ c: inout ConfigParserContext) -> EffectsConfig {
    let path = ConfigBacktrace.rootKey("effects")
    var result = EffectsConfig()
    guard let settings = raw.asDictOrNil else {
        c.errors.append(.init(path, "Expected an object"))
        return result
    }
    for (name, value) in settings {
        let field = path + .key(name)
        switch name {
            case "enabled":
                result.enabled = parseBool(value, field).getOrNil(appendErrorTo: &c.errors) ?? result.enabled
            case "duration-ms":
                if let ms = value.asIntOrNil, (60...600).contains(ms) { result.durationMS = ms }
                else { c.errors.append(.init(field, "Use a duration between 60 and 600 milliseconds")) }
            case "motion":
                if let motion = value.asStringOrNil.flatMap(EffectsConfig.Motion.init(rawValue:)) { result.motion = motion }
                else { c.errors.append(.init(field, "Expected 'spring', 'ease-out' or 'none'")) }
            case "focus-color":
                if let color = value.asStringOrNil, color.count == 7, color.first == "#",
                   color.dropFirst().allSatisfy(\.isHexDigit), UInt32(color.dropFirst(), radix: 16) != nil {
                    result.focusColor = color
                } else { c.errors.append(.init(field, "Expected an RGB color such as '#61C9BB'")) }
            case "border-width":
                if let width = value.asIntOrNil, (1...6).contains(width) { result.borderWidth = width }
                else { c.errors.append(.init(field, "Use a width between 1 and 6 points")) }
            default: c.errors.append(unknownKeyDiagnostic(field))
        }
    }
    return result
}

/// Desugar repetitive workspace bindings through the normal key/command parser.
/// A collision is a config error, including aliases that share a physical key.
func addWorkspaceShortcuts(_ raw: OrderedJson, to config: inout Config, _ c: inout ConfigParserContext) {
    let path = ConfigBacktrace.rootKey("workspace-shortcuts")
    guard let rows = raw.asArrayOrNil else {
        c.errors.append(.init(path, "Expected an array of shortcut groups"))
        return
    }
    let mapping = config.keyMapping.resolve()
    let actions = ["focus", "move", "follow"]
    for (index, row) in rows.enumerated() {
        let item = path + .index(index)
        guard let fields = row.asDictOrNil else {
            c.errors.append(.init(item, "Expected an object"))
            continue
        }
        for key in fields.keys where !actions.contains(key) && !["keys", "workspaces"].contains(key) {
            c.errors.append(unknownKeyDiagnostic(item + .key(key)))
        }
        guard let keys = fields["keys"] else {
            c.errors.append(.init(item, "Missing 'keys'"))
            continue
        }
        let names: [String]
        if let text = keys.asStringOrNil {
            names = text.map { $0.lowercased() }
        } else if let list = parseArrayOfStrings(keys, item + .key("keys")).getOrNil(appendErrorTo: &c.errors) {
            names = list
        } else { continue }
        var workspaces = names.map { $0.uppercased() }
        if let rawNames = fields["workspaces"] {
            guard let list = parseArrayOfStrings(rawNames, item + .key("workspaces")).getOrNil(appendErrorTo: &c.errors) else { continue }
            workspaces = list
        }
        guard !names.isEmpty, names.count == workspaces.count,
              names.allSatisfy({ !$0.isEmpty && !$0.contains("-") }),
              workspaces.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || "_-".contains($0) } && !$0.hasPrefix("-") })
        else {
            c.errors.append(.init(item, "Use one simple workspace name per key"))
            continue
        }
        guard actions.contains(where: { fields[$0] != nil }) else {
            c.errors.append(.init(item, "Provide at least one of 'focus', 'move' or 'follow'"))
            continue
        }
        for action in actions {
            guard let raw = fields[action] else { continue }
            let field = item + .key(action)
            guard let modifiers = raw.asStringOrNil, !modifiers.isEmpty else {
                c.errors.append(.init(field, "Expected modifiers such as 'alt-shift'"))
                continue
            }
            for (key, workspace) in zip(names, workspaces) {
                let notation = "\(modifiers)-\(key)"
                let command = action == "focus" ? "workspace \(workspace)"
                    : "move-node-to-workspace \(workspace)" + (action == "follow" ? " --focus-follows-window" : "")
                let generated = parseBindings(.dict([notation: .string(command)]), field, &c, mapping)
                for (code, shortcut) in generated {
                    if config.modes[mainModeId]?.bindings[code] != nil {
                        c.errors.append(.init(field, "Shortcut '\(notation)' is already bound"))
                    } else {
                        config.modes[mainModeId, default: .zero].bindings[code] = shortcut
                    }
                }
            }
        }
    }
}
