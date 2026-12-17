import Common
import Foundation

/// Compare the effective settings after validation and shortcut expansion. Summaries
/// never include shell commands, environment variables, window titles or rule patterns.
enum ConfigChanges {
    static func describe(from old: Config, to new: Config) -> [String] {
        var lines: [String] = []
        func toggle(_ name: String, _ a: Bool, _ b: Bool) {
            if a != b { lines.append("\(name) \(b ? "on" : "off")") }
        }
        func setting<T: Equatable>(_ name: String, _ a: T, _ b: T, _ unit: String = "") {
            if a != b { lines.append("\(name) \(a) → \(b)\(unit)") }
        }
        var keys: [String] = []
        for mode in Set(old.modes.keys).union(new.modes.keys).sorted() {
            let a = old.modes[mode]?.bindings ?? [:]
            let b = new.modes[mode]?.bindings ?? [:]
            for key in Set(a.keys).union(b.keys).sorted() where a[key] != b[key] {
                guard let binding = b[key] ?? a[key] else { continue }
                let verb = a[key] == nil ? "added" : (b[key] == nil ? "removed" : "changed")
                keys.append("\(binding.descriptionWithKeyNotation) \(verb)" + (mode == mainModeId ? "" : " in \(mode)"))
            }
        }
        if keys.count == 1 { lines += keys }
        else if !keys.isEmpty { lines.append("\(keys.count) shortcuts changed") }
        else if old.modes.keys != new.modes.keys { lines.append("Binding modes changed") }
        if old.keyMapping != new.keyMapping { lines.append("Keyboard mapping changed") }

        let gaps: [(String, DynamicConfigValue<Int>, DynamicConfigValue<Int>)] = [
            ("Left", old.gaps.outer.left, new.gaps.outer.left),
            ("Right", old.gaps.outer.right, new.gaps.outer.right),
            ("Top", old.gaps.outer.top, new.gaps.outer.top),
            ("Bottom", old.gaps.outer.bottom, new.gaps.outer.bottom),
            ("Horizontal", old.gaps.inner.horizontal, new.gaps.inner.horizontal),
            ("Vertical", old.gaps.inner.vertical, new.gaps.inner.vertical),
        ]
        for (name, a, b) in gaps where a != b {
            let delta = GapChange(a, b)
            if delta.before != delta.after {
                lines.append("\(name) gap \(delta.before) → \(delta.after)" + (delta.rulesChanged ? " · displays updated" : ""))
            } else {
                lines.append("\(name) gap changed per display")
            }
        }
        setting("Accordion padding", old.accordionPadding, new.accordionPadding)
        if old.startupWorkspace != new.startupWorkspace { lines.append("Startup workspace changed · applies next launch") }
        if old.persistentWorkspaces != new.persistentWorkspaces { lines.append("Workspace list changed") }
        let a = old.workspaceToMonitorForceAssignment, b = new.workspaceToMonitorForceAssignment
        let changed = Set(a.keys).union(b.keys).count { a[$0] != b[$0] }
        if changed != 0 { lines.append("\(changed) display assignment\(changed == 1 ? "" : "s") changed") }
        if old.onWindowDetected != new.onWindowDetected {
            let count = new.onWindowDetected.count
            lines.append("Window rules updated · \(count) total")
        }
        if old.desks != new.desks {
            if old.desks.enabled != new.desks.enabled { toggle("Desks", old.desks.enabled, new.desks.enabled) }
            else if old.desks.scrolling != new.desks.scrolling || old.desks.widthPresets != new.desks.widthPresets {
                lines.append("Scrolling preferences updated")
            } else if old.desks.focusPinned != new.desks.focusPinned {
                lines.append(new.desks.focusPinned ? "Include pinned columns" : "Skip pinned columns")
            } else if old.desks.screenModes != new.desks.screenModes {
                for desk in new.desks.names where new.desks.screenModes[desk] != old.desks.screenModes[desk] {
                    let modes = new.desks.screenModes[desk] ?? DeskScreenModes()
                    let changes = Set((old.desks.screenModes[desk]?.workspaces ?? [:]).keys).union(modes.workspaces.keys)
                    let names = changes.filter { old.desks.screenModes[desk]?.workspaces[$0] != modes.workspaces[$0] }
                    let before = old.desks.screenModes[desk]?.columns ?? [:]
                    let sizes = modes.columns ?? [:]
                    let resized = Set(before.keys).union(sizes.keys).filter { before[$0] != sizes[$0] }
                    if resized.count == 1, let space = resized.first, names.isEmpty || names == [space] {
                        let count = sizes[space] ?? 2
                        let label = count == 1 ? "column" : "columns"
                        lines.append("\(desk) · \(space) → \(count) \(label)")
                    } else if names.count == 1, let space = names.first, resized.isEmpty {
                        let mode = modes.workspaces[space]?.rawValue.capitalized ?? "Default"
                        lines.append("\(desk) · \(space) → \(mode)")
                    } else {
                        let count = modes.displays.count + modes.workspaces.count + sizes.count
                        let detail = count == 0 ? "" : " · \(count) overrides"
                        lines.append("\(desk) · \(modes.defaultMode.rawValue.capitalized)\(detail)")
                    }
                }
            } else if old.desks.optionScroll != new.desks.optionScroll {
                toggle("Option scrolling", old.desks.optionScroll, new.desks.optionScroll)
            } else if old.desks.invertOptionScroll != new.desks.invertOptionScroll {
                lines.append(new.desks.invertOptionScroll ? "Option scroll reversed" : "Option scroll follows system")
            } else { lines.append("Desk settings changed") }
        }
        let deck = old.switcher, next = new.switcher
        toggle("Window Deck", deck.enabled, next.enabled)
        setting("Window Deck shortcut", deck.trigger.label, next.trigger.label)
        setting("All Windows shortcut ·", deck.allWindowsTrigger?.label ?? "Off", next.allWindowsTrigger?.label ?? "Off")
        setting("\(next.trigger.label) hold", deck.holdMS, next.holdMS, " ms")
        setting("Window Deck", deck.placement.rawValue, next.placement.rawValue)
        setting("Window Deck ·", deck.scope.label, next.scope.label)
        toggle("Deck on all displays", deck.allDisplays, next.allDisplays)
        setting("Hover preview", deck.hoverPreviewMS, next.hoverPreviewMS, " ms")
        toggle("Dock badges", deck.showBadges, next.showBadges)
        toggle("Show running apps", deck.includeRunningApps, next.includeRunningApps)
        if deck.hideWindowlessApps != next.hideWindowlessApps {
            lines.append("Windowless app exclusions updated · \(next.hideWindowlessApps.count) total")
        }

        setting("Agent terminal width", old.agentTerminal.widthPercent, new.agentTerminal.widthPercent, "%")
        setting("Agent terminal height", old.agentTerminal.heightPercent, new.agentTerminal.heightPercent, "%")
        setting("Agent terminal border", old.agentTerminal.borderWidth, new.agentTerminal.borderWidth, " pt")
        setting("Agent terminal shadow", old.agentTerminal.shadowOpacity, new.agentTerminal.shadowOpacity, "%")
        setting("Agent terminal zoom", old.agentTerminal.durationMS, new.agentTerminal.durationMS, " ms")
        setting("Center Focus", old.centerFocus.percent, new.centerFocus.percent, "%")
        setting("Center Focus on small screens", old.centerFocus.smallPercent, new.centerFocus.smallPercent, "%")
        setting("Small display limit", old.centerFocus.smallWidth, new.centerFocus.smallWidth, " pt")
        let fx = old.effects, target = new.effects
        toggle("Effects", fx.enabled, target.enabled)
        setting("Motion", fx.motion.rawValue, target.motion.rawValue)
        setting("Animation", fx.durationMS, target.durationMS, " ms")
        setting("Focus border", fx.borderWidth, target.borderWidth, " pt")
        setting("Focus color", fx.focusColor, target.focusColor)
        if old.singleWindowAspectRatio != new.singleWindowAspectRatio || old.applyAspectToAccordion != new.applyAspectToAccordion {
            lines.append("Aspect ratio settings changed")
        }
        if old.defaultRootContainerLayout != new.defaultRootContainerLayout ||
            old.defaultRootContainerOrientation != new.defaultRootContainerOrientation { lines.append("Default layout changed") }
        if old.enableNormalizationFlattenContainers != new.enableNormalizationFlattenContainers ||
            old.enableNormalizationOppositeOrientationForNestedContainers != new.enableNormalizationOppositeOrientationForNestedContainers {
            lines.append("Layout normalization changed")
        }
        toggle("Option-drag between groups", old.optionDragGroups, new.optionDragGroups)
        toggle("Option-drag anywhere", old.optionDragAnywhere, new.optionDragAnywhere)
        toggle("Focus follows mouse", old.focusFollowsMouse.enabled, new.focusFollowsMouse.enabled)
        toggle("Unhide apps", old.automaticallyUnhideMacosHiddenApps, new.automaticallyUnhideMacosHiddenApps)
        if old.startAtLogin != new.startAtLogin || old.airframeLogin != new.airframeLogin { lines.append("Login settings changed") }
        if !old.onFocusChanged.strictEquals(new.onFocusChanged) ||
            !old.onFocusedMonitorChanged.strictEquals(new.onFocusedMonitorChanged) ||
            !old.onModeChanged.strictEquals(new.onModeChanged) ||
            !old.afterStartupCommand.strictEquals(new.afterStartupCommand) ||
            old.execOnWorkspaceChange != new.execOnWorkspaceChange { lines.append("Event commands changed") }
        if old.execConfig != new.execConfig { lines.append("Command environment changed") }
        setting("Config version", old.configVersion, new.configVersion)
        toggle("Auto reload", old.autoReloadConfig, new.autoReloadConfig)
        toggle("Reload HUD", old.showReloadHUD, new.showReloadHUD)
        return lines
    }

    private struct GapChange {
        let before, after: Int
        let rulesChanged: Bool

        init(_ a: DynamicConfigValue<Int>, _ b: DynamicConfigValue<Int>) {
            func parts(_ value: DynamicConfigValue<Int>) -> (Int, [PerMonitorValue<Int>]) {
                switch value {
                    case .constant(let n): (n, [])
                    case .perMonitor(let rules, let n): (n, rules)
                }
            }
            let x = parts(a), y = parts(b)
            before = x.0
            after = y.0
            rulesChanged = x.1 != y.1
        }
    }

    /// Keep a useful location in the HUD without echoing raw values from the config.
    static func problem(_ first: ConfigParseDiagnostic?, count: Int) -> [String] {
        guard let first else { return ["A desk is still in use", "Kept your previous settings"] }
        let field = first.backtrace.description
        let text = first.message
        var hint = field.isEmpty ? "Check the config syntax" : String(field.prefix(94))
        if let match = text.firstMatch(of: /(?i)\bline\s+(\d+)(?:\s*,?\s*(?:column|character)\s+(\d+))?/) {
            hint += " · line \(match.1)"
            if let column = match.2 { hint += ", column \(column)" }
        }
        let additional = count > 1 ? " · \(count - 1) more" : ""
        return [hint + additional, "Kept your previous settings"]
    }
}

