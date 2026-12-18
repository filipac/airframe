@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct AirframeConfigTest {
    init() { setUpWorkspacesForTests() }

    @Test func templateAndTomlDefaults() throws {
        let template = parseConfig(airframeConfigTemplate, json5: true)
        #expect(template.errors.isEmpty)
        #expect(template.warnings.isEmpty)
        #expect(template.config.switcher.enabled)
        #expect(template.config.switcher.scope == .workspace)
        #expect(template.config.switcher.trigger == .optionCommand)
        #expect(template.config.switcher.allWindowsTrigger == .controlOption)
        #expect(template.config.switcher.hideWindowlessApps.isEmpty)
        #expect(template.config.startupWorkspace == "1")
        #expect(template.config.autoReloadConfig && template.config.showReloadHUD)
        #expect(parseConfig("{}", json5: true).config.autoReloadConfig)
        #expect(!parseConfig("").config.autoReloadConfig)
        #expect(!parseConfig("{'auto-reload-config':false}", json5: true).config.autoReloadConfig)
        #expect(!parseConfig("{'show-reload-hud':false}", json5: true).config.showReloadHUD)
        #expect(parseConfig("start-at-login = true").config.airframeLogin == nil)
        #expect(parseConfig("{'start-at-login':false}", json5: true).config.airframeLogin == false)
    }

    @Test func groupDraggingDefaultsToAirframeOnlyAndCanBeReloaded() {
        let template = parseConfig(airframeConfigTemplate, json5: true)
        #expect(template.config.optionDragGroups)
        let before = parseConfig("{}", json5: true).config
        #expect(before.optionDragGroups)
        #expect(!parseConfig("").config.optionDragGroups)
        #expect(parseConfig("option-drag-groups = true").config.optionDragGroups)
        let after = parseConfig("{'option-drag-groups':false}", json5: true).config
        #expect(!after.optionDragGroups)
        #expect(ConfigChanges.describe(from: before, to: after) == ["Option-drag between groups off"])
        #expect(!parseConfig("{'option-drag-groups':'yes'}", json5: true).errors.isEmpty)
    }

    @Test func dragAnywhereAndHoverPreviewsHaveIndependentSettings() {
        let defaults = parseConfig("{}", json5: true).config
        #expect(defaults.optionDragAnywhere && defaults.switcher.hoverPreviewMS == 450)
        #expect(!parseConfig("").config.optionDragAnywhere)
        let off = parseConfig("{'option-drag-anywhere':false, switcher:{'hover-preview-ms':0}}", json5: true)
        #expect(off.errors.isEmpty && off.config.optionDragGroups && !off.config.optionDragAnywhere)
        #expect(off.config.switcher.hoverPreviewMS == 0)
        let changes = ConfigChanges.describe(from: defaults, to: off.config)
        #expect(changes.contains("Option-drag anywhere off"))
        #expect(changes.contains { $0.contains("Hover preview") })
        #expect(!parseConfig("{'option-drag-anywhere':1}", json5: true).errors.isEmpty)
        for value in [150, 750, 5000] {
            let config = parseConfig("{switcher:{'hover-preview-ms':\(value)}}", json5: true)
            #expect(config.errors.isEmpty && config.config.switcher.hoverPreviewMS == value)
        }
        for value in ["true", "-1", "149", "5001", "'50'"] {
            #expect(!parseConfig("{switcher:{'hover-preview-ms':\(value)}}", json5: true).errors.isEmpty)
        }
    }

    @Test func terminalCommandCanBeBoundButNeverLaunchesInTests() async {
        let template = parseConfig(airframeConfigTemplate, json5: true)
        let binding = template.config.modes["main"]?.bindings["alt-backtick"]
        #expect(binding?.commands.flatten().first?.info.kind == .agentTerminal)
        #expect(parseCommand("agent-terminal --window-id 4").errorOrNil != nil)
        for value in ["exec", "0", "10", "next 2", "new-tab prev"] {
            #expect(parseCommand("agent-terminal \(value)").errorOrNil != nil)
        }
        for value in ["new-tab", "next", "prev", "1", "9", "rename", "reload-config"] {
            #expect(parseCommand("agent-terminal \(value)").errorOrNil == nil)
        }
        let outcome = await parseCommand("agent-terminal").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(outcome.exitCode.rawValue != 0)
    }

    @Test func agentTerminalGeometryAndAnimationAreValidatedAndReloadable() {
        let before = parseConfig("{}", json5: true)
        let updated = parseConfig("{'agent-terminal':{'width-percent':72,'height-percent':80,'duration-ms':0}}", json5: true)
        #expect(updated.errors.isEmpty)
        #expect(updated.config.agentTerminal == AgentTerminalConfig(widthPercent: 72, heightPercent: 80, durationMS: 0))
        #expect(ConfigChanges.describe(from: before.config, to: updated.config).count == 3)
        for value in ["{'width-percent':19}", "{'height-percent':101}", "{'duration-ms':-1}", "{'duration-ms':601}",
                      "{size:50}", "false"] {
            #expect(!parseConfig("{'agent-terminal':\(value)}", json5: true).errors.isEmpty)
        }
    }

    @Test func agentTerminalBorderAndShadowCanBeDisabledSeparately() {
        let defaults = parseConfig("{}", json5: true).config
        #expect(defaults.agentTerminal.borderWidth == 4 && defaults.agentTerminal.shadowOpacity == 45)
        for width in [0, 6] {
            for opacity in [0, 100] {
                let next = parseConfig("{'agent-terminal':{'border-width':\(width),'shadow-opacity':\(opacity)}}", json5: true)
                #expect(next.errors.isEmpty)
                #expect(next.config.agentTerminal.borderWidth == width)
                #expect(next.config.agentTerminal.shadowOpacity == opacity)
                #expect(ConfigChanges.describe(from: defaults, to: next.config).count == 2)
            }
        }
        for field in ["'border-width':-1", "'border-width':7", "'border-width':false", "'shadow-opacity':-1",
                      "'shadow-opacity':101", "'shadow-opacity':0.5"] {
            #expect(!parseConfig("{'agent-terminal':{\(field)}}", json5: true).errors.isEmpty)
        }
    }

    @Test func migrationKeepsRealHotkeysAndFallbackGap() {
        let toml = parseConfig("""
            config-version = 2
            auto-reload-config = true
            option-drag-groups = true
            option-drag-anywhere = true
            [gaps]
            outer.right = [{ monitor."retina" = 6 }, 40]
            [mode.main.binding]
            alt-1 = 'workspace 1'
            alt-shift-1 = 'move-node-to-workspace 1'
            alt-backslash = 'fullscreen'
            """, implicitToggle: true)
        let json = parseConfig("""
            { // comment
              'config-version': 2, /* inline */
              gaps: { outer: { right: [{ monitor: { retina: 6 } }, 40], } },
              mode: { main: { binding: {'alt-backslash':'fullscreen'} } },
              'workspace-shortcuts': [{keys:'1', focus:'alt', move:'alt-shift'}],
            }
            """, json5: true)
        #expect(toml.errors.isEmpty)
        #expect(json.errors.isEmpty)
        #expect(toml.config.modes == json.config.modes)
        #expect(ConfigChanges.describe(from: toml.config, to: json.config).isEmpty)
    }

    @Test func json5ValidatesWithoutEvaluatingJavaScript() {
        for input in [
            "{'startup-workspace':123}", "{'startup-workspace':''}", "{'startup-workspace':' 1 '}",
            "{'center-focus':{percent:0}}", "{'center-focus':{'small-percent':101}}",
            "{'center-focus':{'small-width':-1}}", "{'center-focus':{size:90}}",
            "{effects:{motion:'slide'}}", "{effects:{'duration-ms':0}}", "{effects:{'focus-color':'#bad'}}",
            "{effects:{enabled:1}}", "{effects:{enabled:false,'enabled':true}}", "{effects:{foo:true}}",
            "{desks:{names:['Home','Home']}}", "{switcher:{'hold-ms':49}}", "{switcher:{placement:'top'}}",
            "{'auto-reload-config':'false'}", "{'show-reload-hud':null}", "{'accordion-padding':0.42}",
            "{effects:{enabled:eval('test')}}", "{'workspace-shortcuts':[{keys:'11',focus:'alt'}]}",
            "{'workspace-shortcuts':[{keys:'1',workspaces:['1; exit'],focus:'alt'}]}",
            "{'workspace-shortcuts':[{keys:'1',focus:'alt'}],mode:{main:{binding:{'alt-1':'workspace 2'}}}}",
        ] {
            #expect(!parseConfig(input, json5: true).errors.isEmpty, "\(input)")
        }
        let escaped = parseConfig(#"{effects:{'enabled':true,'\u0065nabled':false}}"#, json5: true)
        #expect(escaped.errors.first?.message.contains("duplicate key") == true)
        #expect(parseConfig("{ /*x*/ effects:{enabled:true}, desks:{enabled:false}}", json5: true).errors.isEmpty)
    }

    @Test func fastChordIsExplicitAndSingleOptionStaysCompatible() {
        let chord = parseConfig("{switcher:{trigger:'option-command'}}", json5: true)
        #expect(chord.errors.isEmpty)
        #expect(chord.config.switcher.trigger == .optionCommand && chord.config.switcher.holdMS == 100)
        let option = parseConfig("{switcher:{enabled:true}}", json5: true)
        #expect(option.config.switcher.trigger == .option && option.config.switcher.holdMS == 1300)
        let custom = parseConfig("{switcher:{trigger:'option-command','hold-ms':75}}", json5: true)
        #expect(custom.errors.isEmpty && custom.config.switcher.holdMS == 75)
        #expect(!parseConfig("{switcher:{trigger:'cmd'}}", json5: true).errors.isEmpty)
    }

    @Test func allWindowsShortcutIsExplicitAndCanBeDisabled() {
        let custom = parseConfig("{switcher:{trigger:'option-command','all-windows-trigger':'control-option','hold-ms':300}}", json5: true)
        let toml = parseConfig("[switcher]\ntrigger = 'option-command'\nall-windows-trigger = 'control-option'\nhold-ms = 300")
        #expect(custom.errors.isEmpty && toml.errors.isEmpty)
        #expect(custom.config.switcher == toml.config.switcher)
        #expect(custom.config.switcher.allWindowsTrigger == .controlOption)
        #expect(custom.config.switcher.holdMS == 300 && custom.config.switcher.scope == .workspace)
        let disabled = parseConfig("{switcher:{trigger:'option-command','all-windows-trigger':'off','hold-ms':300}}", json5: true)
        #expect(disabled.errors.isEmpty && disabled.config.switcher.allWindowsTrigger == nil)
        #expect(ConfigChanges.describe(from: custom.config, to: disabled.config) == ["All Windows shortcut · Control + Option → Off"])
        #expect(parseConfig("{switcher:{trigger:'option-command'}}", json5: true).config.switcher.allWindowsTrigger == nil)
        let swapped = parseConfig("{switcher:{trigger:'control-option','all-windows-trigger':'option-command'}}", json5: true)
        #expect(swapped.errors.isEmpty && swapped.config.switcher.holdMS == 100)
        for invalid in ["'control-command'", "true", "'option-command'", "'option'", "''"] {
            let parsed = parseConfig("{switcher:{'all-windows-trigger':\(invalid),trigger:'option-command'}}", json5: true)
            #expect(parsed.errors.first?.backtrace.description == "switcher.all-windows-trigger")
        }
    }

    @Test func dockBadgeSettingDefaultsOnAndCanBeDisabled() {
        let template = parseConfig(airframeConfigTemplate, json5: true)
        let enabled = parseConfig("{switcher:{}}", json5: true)
        #expect(template.config.switcher.showBadges && enabled.config.switcher.showBadges)
        let disabled = parseConfig("{switcher:{'show-badges':false}}", json5: true)
        let toml = parseConfig("[switcher]\nshow-badges = false")
        #expect(disabled.errors.isEmpty && toml.errors.isEmpty)
        #expect(!disabled.config.switcher.showBadges && disabled.config.switcher == toml.config.switcher)
        #expect(ConfigChanges.describe(from: enabled.config, to: disabled.config) == ["Dock badges off"])
        let invalid = parseConfig("{switcher:{'show-badges':'yes'}}", json5: true)
        #expect(invalid.errors.first?.backtrace.description == "switcher.show-badges")
    }

    @Test func windowDeckDefaultsToWorkspaceAndSupportsAllDesks() {
        #expect(parseConfig("{}", json5: true).config.switcher.scope == .workspace)
        #expect(parseConfig("{switcher:{enabled:true}}", json5: true).config.switcher.scope == .workspace)
        let toml = parseConfig("[switcher]\nscope = 'all'")
        #expect(toml.errors.isEmpty && toml.config.switcher.scope == .all)
        for invalid in ["'desktop'", "''", "true", "42", "['all']"] {
            let parsed = parseConfig("{switcher:{scope:\(invalid)}}", json5: true)
            #expect(parsed.errors.first?.backtrace.description == "switcher.scope", "\(invalid)")
        }
    }

    @Test func switchingDeckScopeAloneAppliesOnAutomaticReload() async {
        let original = configUrl
        let previous = config
        defer { config = previous; configUrl = original }
        let url = URL(filePath: "/tmp/airframe-test.json5")
        let workspace = parseConfig("{switcher:{scope:'workspace'}}", json5: true).config
        config = workspace
        let all = Data("{switcher:{scope:'all'}}".utf8)
        let applied = await reloadConfig_nonCancellable(forceConfigUrl: url, observed: all)
        #expect(applied.isOk && applied.appliedChanges)
        #expect(config.switcher.scope == .all)
        #expect(ConfigChanges.describe(from: workspace, to: config) == ["Window Deck · Current workspace → All windows"])
        let reset = await reloadConfig_nonCancellable(forceConfigUrl: url, observed: Data("{switcher:{}}".utf8))
        #expect(reset.isOk && reset.appliedChanges)
        #expect(config.switcher.scope == .workspace)
    }

    @Test func windowlessExclusionsMatchOnlyWholeNamesAndBundleIDs() {
        let parsed = parseConfig("{switcher:{'hide-windowless-apps':['24 Hour Wallpaper','org.example.Tray']}}", json5: true)
        let toml = parseConfig("[switcher]\nhide-windowless-apps = ['24 Hour Wallpaper', 'org.example.Tray']")
        #expect(parsed.errors.isEmpty && toml.errors.isEmpty)
        let deck = parsed.config.switcher
        #expect(deck == toml.config.switcher)
        #expect(deck.hidesWindowlessApp(name: "24 HOUR WALLPAPER", bundleID: "com.example.wallpaper"))
        #expect(deck.hidesWindowlessApp(name: "Menu", bundleID: "org.example.tray"))
        #expect(!deck.hidesWindowlessApp(name: "24 Hour Wallpaper Pro", bundleID: "org.example.Tray.Helper"))
        #expect(!deck.hidesWindowlessApp(name: "Wallpaper", bundleID: "orgXexampleXTray"))
    }

    @Test func malformedWindowlessExclusionsReportTheOffendingEntry() {
        for invalid in ["''", "'  '", "' padding'", "'trailing '", #"'line\nbreak'"#, "42", "true", "{}"] {
            let parsed = parseConfig("{switcher:{'hide-windowless-apps':['Valid',\(invalid)]}}", json5: true)
            #expect(parsed.errors.first?.backtrace.description == "switcher.hide-windowless-apps[1]", "\(invalid)")
        }
        #expect(!parseConfig("{switcher:{'hide-windowless-apps':'Wallpaper'}}", json5: true).errors.isEmpty)
    }

    @Test func replacingOneWindowlessExclusionReloadsWithoutListingAppsInHUD() async {
        let original = configUrl
        let previous = config
        defer { config = previous; configUrl = original }
        let url = URL(filePath: "/tmp/airframe-test.json5")
        let input = "{switcher:{'hide-windowless-apps':['24 Hour Wallpaper']}}"
        let before = parseConfig(input, json5: true).config
        config = before
        let updated = input.replacingOccurrences(of: "24 Hour Wallpaper", with: "org.example.Tray")
        let applied = await reloadConfig_nonCancellable(forceConfigUrl: url, observed: Data(updated.utf8))
        #expect(applied.isOk && applied.appliedChanges)
        #expect(config.switcher.hideWindowlessApps == ["org.example.Tray"])
        #expect(ConfigChanges.describe(from: before, to: config) == ["Windowless app exclusions updated · 1 total"])
        let invalid = Data("{switcher:{'hide-windowless-apps':['']}}".utf8)
        let rejected = await reloadConfig_nonCancellable(forceConfigUrl: url, observed: invalid)
        #expect(!rejected.isOk && !rejected.appliedChanges)
        #expect(config.switcher.hideWindowlessApps == ["org.example.Tray"])
    }

    @Test func summaryCountsEditedShortcutsWithoutRevealingTheirCommands() {
        let a = parseConfig("""
            {mode:{main:{binding:{'alt-h':'focus left','alt-j':'focus down'}}},
             gaps:{outer:{right:[{monitor:{retina:6}},40]}}}
            """, json5: true)
        let b = parseConfig("""
            {mode:{main:{binding:{'alt-h':'exec-and-forget echo secret','alt-j':'focus up'}}},
             gaps:{outer:{right:[{monitor:{retina:6}},7]}}}
            """, json5: true)
        #expect(a.errors.isEmpty)
        #expect(b.errors.isEmpty)
        #expect(ConfigChanges.describe(from: a.config, to: b.config) == ["2 shortcuts changed", "Right gap 40 → 7"])
        #expect(ConfigChanges.describe(from: b.config, to: b.config).isEmpty)
    }

    @Test func summaryIncludesOnlyTheChangedSettings() {
        var a = Config()
        a.gaps.outer.right = .constant(14)
        var b = a
        b.switcher.holdMS = 1500
        b.effects.durationMS = 220
        b.gaps.outer.right = .constant(6)
        b.execConfig.envVariables["EXAMPLE"] = "do not show this"
        #expect(ConfigChanges.describe(from: a, to: b) ==
                ["Right gap 14 → 6", "Option hold 1300 → 1500 ms", "Animation 180 → 220 ms", "Command environment changed"])
    }

    @Test func hudShowsUsefulLocationOnFailure() throws {
        let error = try #require(parseConfig("{effects:{'duration-ms':42}}", json5: true).errors.first)
        #expect(ConfigChanges.problem(error, count: 1).first?.contains("effects.duration-ms") == true)
        let duplicate = try #require(parseConfig("{effects:{enabled:true,\n enabled:false}}", json5: true).errors.first)
        #expect(ConfigChanges.problem(duplicate, count: 1).first?.contains("line 2") == true)
    }

    @Test func invalidEditKeepsLastGoodConfigThenCorrectedSaveTakesEffect() async {
        let url = URL(filePath: "/tmp/airframe-test.json5")
        let original = configUrl
        let previous = config
        defer { config = previous; configUrl = original }
        func edit(_ body: String) async -> ReloadConfigResult {
            await reloadConfig_nonCancellable(forceConfigUrl: url, observed: Data(body.utf8))
        }
        let valid = "{'config-version':2,effects:{'duration-ms':320}}"
        let initial = await edit(valid)
        #expect(initial.isOk && initial.appliedChanges)
        #expect(config.sourceText == valid)
        #expect(config.effects.durationMS == 320)
        for invalid in ["{", "{effects:{'duration-ms':1}}", "{mode:{main:{binding:{'alt-5':'unknown-command'}}}}"] {
            let result = await edit(invalid)
            #expect(!result.isOk && !result.appliedChanges)
            #expect(config.effects.durationMS == 320)
            #expect(configUrl == url && config.sourceText == valid)
        }
        var dryRun = ReloadConfigCmdArgs(rawArgs: [])
        dryRun.dryRun = true
        let checked = await reloadConfig_nonCancellable(args: dryRun, forceConfigUrl: url, observed: Data("{}".utf8))
        #expect(checked.isOk && !checked.appliedChanges && config.sourceText == valid)
        let noOp = await edit(valid + " // same")
        #expect(noOp.isOk && !noOp.appliedChanges)
        #expect(config.sourceText == valid + " // same")
        let next = await edit(valid.replacingOccurrences(of: "320", with: "190"))
        #expect(next.isOk && next.appliedChanges)
        #expect(config.sourceText == valid.replacingOccurrences(of: "320", with: "190"))
        #expect(config.effects.durationMS == 190)
    }

    @Test func companionRoutingUsesOnlyExplicitInvocations() {
        let environment = ["AIRFRAME_COMPANION": "/a path/companion"]
        #expect(companionLaunch("~/.local/bin/aerospace-companion toggle", environment: environment)?.1 == "toggle")
        #expect(companionLaunch("aerospace-companion browser", environment: environment)?.0.path == "/a path/companion")
        #expect(companionLaunch("aerospace-companion toggle; ls", environment: environment) == nil)
        #expect(companionLaunch("aerospace-companion toggle", environment: [:]) == nil)
    }

    @Test func doctorChecksTheCompanionThatAnExistingBindingActuallyLaunches() {
        let missing = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        let bundled = ["AIRFRAME_COMPANION": "/usr/bin/true"]
        for action in ["toggle", "browser"] {
            let script = "~/.local/bin/aerospace-companion " + action
            #expect(missingScript(in: script, environment: bundled) == nil)
            #expect(missingScript(in: script, environment: ["AIRFRAME_COMPANION": missing]) == missing)
        }
        #expect(missingScript(in: missing + " toggle", environment: bundled) == missing)
    }

    @Test func watcherFollowsAtomicReplacementRemovalAndInPlaceWrites() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "airframe.json5")
        let link = dir.appending(path: "config")
        try FileManager.default.createDirectory(at: link, withIntermediateDirectories: true)
        let url = link.appending(path: "link.json5")
        try Data("old".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: file)
        var received: [String] = []
        let watcher = ConfigFileWatcher(url: url, delay: .milliseconds(45)) {
            received.append($0.flatMap { String(data: $0, encoding: .utf8) } ?? "missing")
        }
        defer { watcher.stop() }
        func waitFor(_ value: String) async throws {
            for _ in 0..<120 {
                if received.last == value { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            Issue.record("Missing \(value) after \(received)")
        }
        try Data("partial".utf8).write(to: file, options: .atomic)
        try Data("complete".utf8).write(to: file, options: .atomic)
        try await waitFor("complete")
        try Data("complete".utf8).write(to: file, options: .atomic)
        try Data().write(to: dir.appending(path: "unrelated"))
        try await Task.sleep(for: .milliseconds(130))
        try Data("in place".utf8).write(to: file)
        try await waitFor("in place")
        try FileManager.default.removeItem(at: file)
        try await waitFor("missing")
        try Data("fixed".utf8).write(to: file, options: .atomic)
        try await waitFor("fixed")
        watcher.stop()
        try Data("after stop".utf8).write(to: file)
        try await Task.sleep(for: .milliseconds(90))
        #expect(received == ["complete", "in place", "missing", "fixed"])
    }
}

