import AppKit
import Common

enum ScreenMode: String, Codable, Sendable {
    case tiling, scrolling
}

struct DeskScreenModes: Equatable, Codable, Sendable {
    var defaultMode: ScreenMode = .tiling
    var displays: [String: ScreenMode] = [:]
    var workspaces: [String: ScreenMode] = [:]
}

struct ScreenModeOverrides: Equatable, Codable, Sendable {
    var all: ScreenMode?
    var displays: [String: ScreenMode] = [:]
    var workspaces: [String: ScreenMode] = [:]
}

extension MonitorInfo {
    @MainActor var screenUUID: String? {
        guard !isUnitTest else { return nil }
        let screens = NSScreen.screens
        let index = monitorAppKitNsScreenScreensId - 1
        return screens.indices.contains(index) ? screens[index].airframeDisplayUUID : nil
    }

    @MainActor var screenModeKey: String { screenUUID ?? name }
}

extension Workspace {
    @MainActor var scrollingDisplayKey: String { workspaceMonitorInfo.screenModeKey }

    @MainActor var scrollingEnabled: Bool {
        guard config.desks.enabled,
              let desk = DeskActions.trees.first(where: { $0.value.workspaces[name] === self })?.key else { return false }
        let settings = config.desks.screenModes[desk]
        let changes = DeskActions.modeOverrides[desk]
        // The workspace belongs to this desk. Its choice follows it between
        // displays without affecting a workspace of the same name elsewhere.
        if let specific = changes?.workspaces[name] ?? settings?.workspaces[name] { return specific == .scrolling }
        if changes?.displays.isEmpty != false && settings?.displays.isEmpty != false {
            return (changes?.all ?? settings?.defaultMode) == .scrolling
        }
        let display = workspaceMonitorInfo
        let key = display.screenModeKey
        let current = changes?.displays[key] ?? changes?.all
        let configured = settings?.displays[key] ?? settings?.displays[display.name] ?? settings?.defaultMode
        return (current ?? configured) == .scrolling
    }
}

extension DeskActions {
    /// A temporary choice never rewrites the JSON5 file. Changing that desk's
    /// configured modes clears its overrides on the next successful reload.
    @discardableResult
    static func setScreenMode(_ mode: ScreenMode?, display: MonitorInfo?, workspace: String? = nil) -> Bool {
        guard let desk = state?.active, canMoveLayout else { return false }
        var changes = modeOverrides[desk] ?? ScreenModeOverrides()
        if let workspace {
            guard display == nil, !workspace.isEmpty else { return false }
            changes.workspaces[workspace] = mode
        } else if let display {
            changes.displays[display.screenModeKey] = mode
        } else {
            changes = ScreenModeOverrides(all: mode, workspaces: mode == nil ? [:] : changes.workspaces)
        }
        modeOverrides[desk] = changes == ScreenModeOverrides() ? nil : changes
        return true
    }
}

func parseScreenModes(
    _ raw: OrderedJson, at path: ConfigBacktrace, context c: inout ConfigParserContext,
) -> [String: DeskScreenModes] {
    guard let desks = raw.asDictOrNil else {
        c.errors.append(.init(path, "Expected an object keyed by desk name"))
        return [:]
    }
    var result: [String: DeskScreenModes] = [:]
    for (name, value) in desks {
        let desk = path + .key(name)
        guard let fields = value.asDictOrNil else {
            c.errors.append(.init(desk, "Expected default, displays or workspaces settings"))
            continue
        }
        var settings = DeskScreenModes()
        for (field, entry) in fields {
            let item = desk + .key(field)
            switch field {
                case "default":
                    if let mode = entry.asStringOrNil.flatMap(ScreenMode.init(rawValue:)) { settings.defaultMode = mode }
                    else { c.errors.append(.init(item, "Use 'tiling' or 'scrolling'")) }
                case "displays", "workspaces":
                    guard let displays = entry.asDictOrNil else {
                        c.errors.append(.init(item, "Expected an object keyed by display or workspace name"))
                        continue
                    }
                    for (key, rawMode) in displays {
                        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              let mode = rawMode.asStringOrNil.flatMap(ScreenMode.init(rawValue:)) else {
                            c.errors.append(.init(item + .key(key), "Choose a name and set 'tiling' or 'scrolling'"))
                            continue
                        }
                        if field == "workspaces" { settings.workspaces[key] = mode }
                        else { settings.displays[UUID(uuidString: key)?.uuidString ?? key] = mode }
                    }
                default: c.errors.append(unknownKeyDiagnostic(item))
            }
        }
        result[name] = settings
    }
    return result
}
