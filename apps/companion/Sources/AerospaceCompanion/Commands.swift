import AppKit

struct Mods: OptionSet, Hashable {
    let rawValue: Int
    static let ctrl = Mods(rawValue: 1)
    static let alt = Mods(rawValue: 2)
    static let shift = Mods(rawValue: 4)
    static let cmd = Mods(rawValue: 8)

    init(rawValue: Int) { self.rawValue = rawValue }

    init(_ flags: NSEvent.ModifierFlags) {
        var mods: Mods = []
        if flags.contains(.control) { mods.insert(.ctrl) }
        if flags.contains(.option) { mods.insert(.alt) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.cmd) }
        self = mods
    }

    var label: String {
        (contains(.ctrl) ? "⌃" : "") + (contains(.alt) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.cmd) ? "⌘" : "")
    }
}

/// A key as the overlay understands it: the unshifted character (or a name like "left", "tab") plus modifiers.
struct Key: Hashable {
    let name: String
    let mods: Mods

    init(_ name: String, _ mods: Mods = []) {
        self.name = name
        self.mods = mods
    }

    /// Parses config syntax such as "i", "shift-i" or "cmd-shift-k".
    init?(config: String) {
        var parts = config.lowercased().split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.popLast() else { return nil }
        let name = last.isEmpty ? "-" : last
        var mods: Mods = []
        for part in parts where !part.isEmpty {
            switch part {
            case "cmd", "command": mods.insert(.cmd)
            case "shift": mods.insert(.shift)
            case "alt", "opt", "option": mods.insert(.alt)
            case "ctrl", "control": mods.insert(.ctrl)
            default: return nil
            }
        }
        self.init(name, mods)
    }

    var label: String {
        let names = ["left": "←", "right": "→", "up": "↑", "down": "↓", "tab": "⇥", "space": "␣"]
        return mods.label + (names[name] ?? name.uppercased())
    }
}

enum HintAction: Equatable {
    case focus, pull, mark
}

enum PendingKind: Equatable {
    case goWorkspace, moveToWorkspace, moveAndFollow, summon, search, raw
    case hint(HintAction), recent, launch, saveScene, restoreScene

    var prompt: String {
        switch self {
        case .goWorkspace: "Go to workspace"
        case .moveToWorkspace: "Send to workspace"
        case .moveAndFollow: "Send to workspace and follow"
        case .summon: "Summon workspace to this monitor"
        case .search: "Find window"
        case .raw: "Run command"
        case .hint(.focus): "Jump to window"
        case .hint(.pull): "Pull window here"
        case .hint(.mark): "Select windows"
        case .recent: "Recent windows"
        case .launch: "Launch or raise"
        case .saveScene: "Save scene as"
        case .restoreScene: "Restore scene"
        }
    }

    var hint: String {
        switch self {
        case .search: "type to filter · ⏎ focus first match · esc cancel"
        case .raw: "type a manager command · ⏎ run · esc cancel"
        case .hint(.mark): "type a label to toggle · ⏎ done, then M send · P pull · X close · O float · N minimize"
        case .hint: "type the label shown on a window · esc cancel"
        case .recent: "⇥ next · ⇧⇥ previous · ⏎ focus · esc cancel"
        case .launch: "press the app's key · esc cancel"
        case .saveScene: "type a name · ⏎ save (overwrites a scene with the same name)"
        case .restoreScene: "type the scene name · commits when unambiguous · esc cancel"
        default: "type the workspace name · ⏎ confirm (creates it if new) · esc cancel"
        }
    }

    var isWorkspace: Bool {
        switch self {
        case .goWorkspace, .moveToWorkspace, .moveAndFollow, .summon: true
        default: false
        }
    }
}

/// Actions that need more than one aerospace command or state the store owns.
enum Special {
    case undo, tidy, pull
    case recent(Int)
    case browser
    case shell(String, closes: Bool)
}

enum Action {
    /// Run an aerospace command. `closes` hides the overlay first.
    case run([String], closes: Bool = false)
    case pending(PendingKind)
    case special(Special)
}

struct Command: Identifiable {
    let id: String
    let title: String
    let key: Key?
    let action: Action
    /// Command that reverses this one, when it is not derivable from the state change.
    var inverse: [String]?
    /// Template applied to each selected window ("{id}" is replaced) when a selection exists.
    var batch: String?

    init(_ title: String, _ key: Key? = nil, _ action: Action) {
        self.id = title
        self.title = title
        self.key = key
        self.action = action
    }

    init(_ title: String, _ key: Key? = nil, _ args: String, inverse: String? = nil, batch: String? = nil) {
        self.init(title, key, .run(args.split(separator: " ").map(String.init)))
        self.inverse = inverse?.split(separator: " ").map(String.init)
        self.batch = batch
    }
}

struct CommandGroup: Identifiable {
    let title: String
    let commands: [Command]
    var id: String { title }
}

/// One row of the directional pad: a modifier combination plus the command it runs for each direction.
struct DirectionRow: Identifiable {
    let title: String
    let mods: Mods
    /// True when running the same command in the opposite direction undoes it.
    var reversible = false
    let make: (String) -> [String]
    var id: String { title }

    func commandId(_ direction: String) -> String { "\(title) \(direction)" }
}

enum Catalog {
    static let directions = ["left", "down", "up", "right"]
    static let opposite = ["left": "right", "right": "left", "up": "down", "down": "up"]
    static let vim = ["h": "left", "j": "down", "k": "up", "l": "right"]

    static let directionRows: [DirectionRow] = [
        DirectionRow(title: "Move window", mods: [], reversible: true) { ["move", $0] },
        DirectionRow(title: "Focus", mods: .shift) {
            ["focus", "--boundaries-action", "wrap-around-the-workspace", $0]
        },
        DirectionRow(title: "Swap", mods: .alt, reversible: true) { ["swap", $0] },
        DirectionRow(title: "Join with", mods: .ctrl) { ["join-with", $0] },
        DirectionRow(title: "Window → monitor", mods: .cmd) {
            ["move-node-to-monitor", "--focus-follows-window", $0]
        },
        DirectionRow(title: "Workspace → monitor", mods: [.cmd, .shift]) { ["move-workspace-to-monitor", $0] },
        DirectionRow(title: "Focus monitor", mods: [.ctrl, .alt]) { ["focus-monitor", $0] },
    ]

    static let sceneCommands = [
        Command("Restore…", Key("y"), .pending(.restoreScene)),
        Command("Save current…", Key("y", .shift), .pending(.saveScene)),
    ]

    static let groupCommands = [
        Command("Previous group", Key("[", .cmd), "focus-group prev"),
        Command("Zoom group", Key("z"), "group-zoom toggle"),
        Command("Next group", Key("]", .cmd), "focus-group next"),
    ]

    static func groups(modes: [String], managerName: String, custom: [CustomCommand], layoutDebug: Bool = false) -> [CommandGroup] {
        var groups = [
            CommandGroup(title: "Workspace", commands: [
                Command("Go to…", Key("w"), .pending(.goWorkspace)),
                Command("Send window to…", Key("m"), .pending(.moveToWorkspace)),
                Command("Send + follow…", Key("m", .shift), .pending(.moveAndFollow)),
                Command("Summon here…", Key("s"), .pending(.summon)),
                Command("Back and forth", Key("b"), "workspace-back-and-forth"),
                Command("Tidy windows", Key("d"), .special(.tidy)),
                Command("Next", Key("]"), "workspace --wrap-around next"),
                Command("Previous", Key("["), "workspace --wrap-around prev"),
                Command("Send window to next", Key("]", .shift),
                        "move-node-to-workspace --wrap-around --focus-follows-window next"),
                Command("Send window to prev", Key("[", .shift),
                        "move-node-to-workspace --wrap-around --focus-follows-window prev"),
                Command("To next monitor", Key("\\"), "move-workspace-to-monitor --wrap-around next"),
            ]),
            CommandGroup(title: "Layout", commands: [
                Command("Tiles ↔", Key("t"), "layout tiles horizontal vertical"),
                Command("Accordion ↔", Key("a"), "layout accordion horizontal vertical"),
                Command("Float / tile", Key("o"), "layout floating tiling",
                        batch: "layout --window-id {id} floating tiling"),
                Command("Flatten tree", Key("r"), "flatten-workspace-tree"),
                Command("Horizontal", nil, "layout horizontal"),
                Command("Vertical", nil, "layout vertical"),
                Command("Split horizontal", nil, "split horizontal"),
                Command("Split vertical", nil, "split vertical"),
                Command("Split opposite", nil, "split opposite"),
            ]),
            CommandGroup(title: "Window", commands: [
                Command("Find…", Key("/"), .pending(.search)),
                Command("Browser tabs", Key("b", .shift), .special(.browser)),
                Command("Jump to…", Key("g"), .pending(.hint(.focus))),
                Command("Pull here…", Key("p"), .special(.pull)),
                Command("Select…", Key("v"), .pending(.hint(.mark))),
                Command("Recent", Key("tab"), .special(.recent(1))),
                Command("Recent, backwards", Key("tab", .shift), .special(.recent(-1))),
                Command("Last focused", Key("`"), "focus-back-and-forth"),
                Command("Focus next", Key("."), "focus --boundaries-action wrap-around-the-workspace dfs-next"),
                Command("Focus previous", Key(","), "focus --boundaries-action wrap-around-the-workspace dfs-prev"),
                Command("Swap with next", Key(".", .shift), "swap --wrap-around dfs-next",
                        inverse: "swap --wrap-around dfs-prev"),
                Command("Swap with prev", Key(",", .shift), "swap --wrap-around dfs-prev",
                        inverse: "swap --wrap-around dfs-next"),
                Command("Close", Key("x"), "close", batch: "close --window-id {id}"),
                Command("Close others", Key("x", .shift), "close-all-windows-but-current"),
                Command("Minimize", Key("n"), "macos-native-minimize",
                        batch: "macos-native-minimize --window-id {id}"),
                Command("Mouse to window", Key("c"), "move-mouse window-lazy-center"),
                Command("Mouse to monitor", Key("c", .shift), "move-mouse monitor-lazy-center"),
            ]),
            CommandGroup(title: "Size", commands: [
                Command("Grow", Key("="), "resize smart +50", inverse: "resize smart -50"),
                Command("Shrink", Key("-"), "resize smart -50", inverse: "resize smart +50"),
                Command("Grow more", Key("=", .shift), "resize smart +200", inverse: "resize smart -200"),
                Command("Shrink more", Key("-", .shift), "resize smart -200", inverse: "resize smart +200"),
                Command("Balance sizes", Key("0"), "balance-sizes"),
                Command("Fullscreen", Key("f"), "fullscreen", inverse: "fullscreen",
                        batch: "fullscreen --window-id {id}"),
                Command("Native fullscreen", Key("f", .shift), "macos-native-fullscreen",
                        inverse: "macos-native-fullscreen"),
                Command("Width +", nil, "resize width +50", inverse: "resize width -50"),
                Command("Width −", nil, "resize width -50", inverse: "resize width +50"),
                Command("Height +", nil, "resize height +50", inverse: "resize height -50"),
                Command("Height −", nil, "resize height -50", inverse: "resize height +50"),
            ]),
            CommandGroup(title: managerName, commands: [
                Command("Undo", Key("u"), .special(.undo)),
                Command("Run command…", Key(";", .shift), .pending(.raw)),
                Command("Reload config", Key("r", .cmd), "reload-config"),
                Command("Enable / disable", nil, "enable toggle"),
            ] + (layoutDebug ? [Command("Layout debug", Key("i"), .run(["debug-layout", "toggle"], closes: true))] : [])
                + modes.map { Command("Mode: \($0)", nil, .run(["mode", $0])) }),
        ]
        let customCommands = custom.compactMap { entry -> Command? in
            let key = entry.key.flatMap(Key.init(config:))
            if let shell = entry.shell {
                return Command(entry.title, key, .special(.shell(shell, closes: entry.close ?? true)))
            }
            if let aerospace = entry.aerospace {
                return Command(entry.title, key,
                               .run(Store.tokenize(aerospace), closes: entry.close ?? false))
            }
            return nil
        }
        if !customCommands.isEmpty { groups.append(CommandGroup(title: "Custom", commands: customCommands)) }
        return groups
    }
}
