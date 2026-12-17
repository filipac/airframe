@testable import AppBundle
import Common
import Foundation
import HotKey
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ConfigCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        assertNil(parseCommand("config --major-keys").errorOrNil)
        assertNil(parseCommand("config --all-keys").errorOrNil)
        assertNil(parseCommand("config --config-path").errorOrNil)
        assertNil(parseCommand("config --get foo").errorOrNil)
        assertNil(parseCommand("config --get foo --keys").errorOrNil)
        assertNil(parseCommand("config --get foo --json").errorOrNil)
        assertNil(parseCommand("config --get foo --keys --json").errorOrNil)

        assertEquals(
            parseCommand("config").errorOrNil,
            "Mandatory flag is not specified (--get|--major-keys|--all-keys|--config-path)",
        )
        // --keys/--json alone still trigger the mandatory-flag check first because they don't
        // contribute to the mandatory-flag set.
        assertEquals(
            parseCommand("config --keys").errorOrNil,
            "Mandatory flag is not specified (--get|--major-keys|--all-keys|--config-path)",
        )
        assertEquals(
            parseCommand("config --json").errorOrNil,
            "Mandatory flag is not specified (--get|--major-keys|--all-keys|--config-path)",
        )
        assertEquals(parseCommand("config --major-keys --keys").errorOrNil, "--keys flag requires --get flag")
        assertEquals(parseCommand("config --major-keys --json").errorOrNil, "--json flag requires --get flag")

        // Two mandatory flags are mutually exclusive. The collection of conflicting flag names
        // comes from a Set so we can't rely on the order, only the message shape.
        let conflictErr = parseCommand("config --major-keys --all-keys").errorOrNil
        assertTrue(conflictErr?.hasPrefix("Conflicting flags are specified:") == true)
        assertTrue(conflictErr?.contains("--major-keys") == true)
        assertTrue(conflictErr?.contains("--all-keys") == true)
    }

    @Test func testConfigPath() async {
        let result = await parseCommand("config --config-path").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, [configUrl.absoluteURL.path])
    }

    @Test func testMajorKeys() async {
        config.modes = [
            "main": Mode(bindings: [:]),
            "service": Mode(bindings: [:]),
        ]
        let result = await parseCommand("config --major-keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        // The whole listing comes back as one stdout entry separated by newlines.
        // Dict iteration order isn't stable, so sort before asserting.
        let lines = (result.stdout.singleOrNil() ?? "").split(separator: "\n").map(String.init).sorted()
        assertEquals(lines, [".", "agent-terminal", "auto-reload-config", "center-focus", "desks", "effects", "mode", "mode.main.binding", "mode.service.binding", "option-drag-anywhere", "option-drag-groups", "show-reload-hud", "startup-workspace", "switcher"])
    }

    @Test func testAllKeys() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --all-keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        // All keys are sorted so clients can compare consecutive dumps.
        assertEquals(
            result.stdout,
            [[
                ".", "agent-terminal", "agent-terminal.border-width", "agent-terminal.duration-ms",
                "agent-terminal.height-percent", "agent-terminal.shadow-opacity", "agent-terminal.width-percent",
                "auto-reload-config", "center-focus", "center-focus.percent", "center-focus.small-percent",
                "center-focus.small-width", "desks", "desks.display", "desks.enabled", "desks.follow-native-spaces",
                "desks.names", "desks.names.0", "desks.names.1", "desks.screen-modes", "effects", "effects.border-width",
                "effects.duration-ms", "effects.enabled", "effects.focus-color", "effects.motion", "mode",
                "mode.main", "mode.main.binding", "mode.main.binding.alt-h", "option-drag-anywhere", "option-drag-groups", "show-reload-hud",
                "startup-workspace", "switcher", "switcher.all-displays", "switcher.all-windows-trigger", "switcher.enabled",
                "switcher.hide-windowless-apps", "switcher.hold-ms", "switcher.hover-preview-ms",
                "switcher.include-running-apps", "switcher.placement", "switcher.scope", "switcher.show-badges", "switcher.trigger",
            ].joined(separator: "\n")],
        )
    }

    @Test func testGetWindowlessExclusions() async {
        config.switcher.hideWindowlessApps = ["24 Hour Wallpaper", "org.example.Tray"]
        let result = await parseCommand("config --get switcher.hide-windowless-apps --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, [JSONEncoder.aeroSpaceDefault.encodeToString(config.switcher.hideWindowlessApps)])
    }

    @Test func testGetAllWindowsTrigger() async {
        config.switcher.allWindowsTrigger = .controlOption
        let result = await parseCommand("config --get switcher.all-windows-trigger").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["control-option"])
    }

    @Test func testGetWindowDeckScope() async {
        config.switcher.scope = .all
        let result = await parseCommand("config --get switcher.scope").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stdout, ["all"])
    }

    @Test func testGetRoot_complexObject_fails() async {
        let result = await parseCommand("config --get .").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(
            result.stderr,
            ["Complicated objects can be printed only with --json flag. Alternatively, you can try to inspect keys of the object with --keys flag"],
        )
    }

    @Test func testGetRoot_keys() async {
        config.modes = ["main": Mode(bindings: [:])]
        let result = await parseCommand("config --get . --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, ["agent-terminal\nauto-reload-config\ncenter-focus\ndesks\neffects\nmode\noption-drag-anywhere\noption-drag-groups\nshow-reload-hud\nstartup-workspace\nswitcher"])
    }

    @Test func testGetRoot_json() async {
        config.modes = ["main": Mode(bindings: [:])]
        let expectedMap: ConfigMapValue = .map([
            "mode": .map(["main": .map(["binding": .map([:])])]),
            "auto-reload-config": .scalar(.bool(false)),
            "agent-terminal": .map([
                "width-percent": .scalar(.int(64)), "height-percent": .scalar(.int(65)), "duration-ms": .scalar(.int(160)),
                "border-width": .scalar(.int(4)), "shadow-opacity": .scalar(.int(45)),
            ]),
            "center-focus": .map([
                "percent": .scalar(.int(60)), "small-percent": .scalar(.int(90)), "small-width": .scalar(.int(1920)),
            ]),
            "startup-workspace": .scalar(.string("")),
            "option-drag-anywhere": .scalar(.bool(false)),
            "option-drag-groups": .scalar(.bool(false)),
            "show-reload-hud": .scalar(.bool(true)),
            "desks": .map([
                "enabled": .scalar(.bool(false)), "display": .scalar(.string("main")),
                "follow-native-spaces": .scalar(.bool(true)), "screen-modes": .map([:]),
                "names": .array([.scalar(.string("Home")), .scalar(.string("Work"))]),
            ]),
            "switcher": .map([
                "all-windows-trigger": .scalar(.string("off")), "show-badges": .scalar(.bool(true)),
                "enabled": .scalar(.bool(false)), "hold-ms": .scalar(.int(1300)), "hover-preview-ms": .scalar(.int(450)), "trigger": .scalar(.string("option")),
                "placement": .scalar(.string("center")), "include-running-apps": .scalar(.bool(true)),
                "scope": .scalar(.string("workspace")), "all-displays": .scalar(.bool(false)), "hide-windowless-apps": .array([]),
            ]),
            "effects": .map([
                "enabled": .scalar(.bool(true)), "motion": .scalar(.string("spring")),
                "duration-ms": .scalar(.int(180)), "focus-color": .scalar(.string("#61C9BB")),
                "border-width": .scalar(.int(2)),
            ]),
        ])
        let expectedJson = JSONEncoder.aeroSpaceDefault.encodeToString(expectedMap)

        let result = await parseCommand("config --get . --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, [expectedJson])
    }

    @Test func testGetRoot_keysJson() async {
        config.modes = ["main": Mode(bindings: [:])]
        // --keys converts the map into an array of string-scalar keys, which is then JSON-encoded.
        let expected = JSONEncoder.aeroSpaceDefault.encodeToString(
            ConfigMapValue.array(["agent-terminal", "auto-reload-config", "center-focus", "desks", "effects", "mode", "option-drag-anywhere", "option-drag-groups", "show-reload-hud", "startup-workspace", "switcher"]
                .map { .scalar(.string($0)) }),
        )

        let result = await parseCommand("config --get . --keys --json").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, [expected])
    }

    @Test func testGetMode_keys_sortedOutput() async {
        config.modes = [
            "main": Mode(bindings: [:]),
            "service": Mode(bindings: [:]),
        ]
        let result = await parseCommand("config --get mode --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        // Plain (non-json) array output is sorted before printing.
        assertEquals(result.stdout, ["main\nservice"])
    }

    @Test func testGetScalar() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --get mode.main.binding.alt-h").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, [])
        assertEquals(result.stdout, [command.shellOfCommandsDescription])
    }

    @Test func testGetScalar_keys_fails() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --get mode.main.binding.alt-h --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        // The error message interpolates the enum directly, yielding the default Swift case repr.
        assertEquals(result.stderr, ["--keys flag cannot be applied to scalar object 'string(\"\(command.shellOfCommandsDescription)\")'"])
    }

    @Test func testGetScalar_dereference_fails() async {
        let command = parseCommand("focus left").cmdOrDie
        let binding = HotkeyBinding(.option, .h, command)
        config.modes = ["main": Mode(bindings: [binding.descriptionWithKeyCode: binding])]

        let result = await parseCommand("config --get mode.main.binding.alt-h.foo").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Can't dereference scalar value '\(command.shellOfCommandsDescription)'"])
    }

    @Test func testGetMissingKey_fails() async {
        let result = await parseCommand("config --get nonExistent").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["No value at key token 'nonExistent'"])
    }

    @Test func testGetInvalidPath_emptyKey() async {
        let result = await parseCommand("config --get ''").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Invalid empty key"])
    }

    @Test func testGetInvalidPath_doubleDot() async {
        let result = await parseCommand("config --get a..b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Invalid key 'a..b'"])
    }

    @Test func testGetInvalidPath_trailingDot() async {
        let result = await parseCommand("config --get a.").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stdout, [])
        assertEquals(result.stderr, ["Invalid key 'a.'"])
    }

    // The naturally-built configMap (buildConfigMap) never produces arrays, so the array branches
    // of ConfigMapValue.find/dumpAllKeysRecursive are exercised directly here.
    @Test func testFindArrayIndex_success() {
        let arr: ConfigMapValue = .array([.scalar(.string("a")), .scalar(.string("b"))])
        switch arr.find(keyPath: ["1"].slice) {
            case .success(.scalar(.string(let s))): assertEquals(s, "b")
            default: Issue.record(Comment(rawValue: "expected .scalar(.string(\"b\"))"))
        }
    }

    @Test func testFindArrayIndex_outOfBounds() {
        let arr: ConfigMapValue = .array([.scalar(.string("a"))])
        assertFail(arr.find(keyPath: ["5"].slice), "Index out of bounds. Index: 5, Size: 1")
    }

    @Test func testFindArrayIndex_notInt() {
        let arr: ConfigMapValue = .array([.scalar(.string("a"))])
        assertFail(arr.find(keyPath: ["foo"].slice), "Can't convert key token 'foo' to Int")
    }

    @Test func testDumpAllKeys_array() {
        let value: ConfigMapValue = .array([.scalar(.string("a")), .map(["k": .scalar(.int(1))])])
        var result: [String] = []
        value.dumpAllKeysRecursive(path: ".", result: &result)
        assertEquals(result, [".", "0", "1", "1.k"])
    }
}
