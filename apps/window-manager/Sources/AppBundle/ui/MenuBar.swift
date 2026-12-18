import Common
import SwiftUI

@MainActor
public func menuBar(viewModel: TrayMenuModel) -> some Scene {
    MenuBarExtra {
        AirframeMenu(model: viewModel)
    } label: {
        switch (viewModel.axPermissionStatus, viewModel.isEnabled) {
            case (.granted, true):
                MenuBarLabel().environmentObject(viewModel)
            case (.granted, false):
                Image(systemName: "pause.circle.fill").accessibilityLabel("Airframe paused")
            default:
                Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Airframe requires Accessibility access")
        }
    }
}

private struct AirframeMenu: View {
    @ObservedObject var model: TrayMenuModel
    @ObservedObject private var effects = AirframeEffects.shared
    @ObservedObject private var layoutDebug = LayoutDebugOverlay.shared

    var body: some View {
        if model.axPermissionStatus == .granted {
            if model.isEnabled {
                if let overview = model.overview {
                    groupControls(overview)
                }
                if serverArgs.onlyPID == nil {
                    if model.waitingAgents > 0 {
                        Button("Next Waiting Agent (\(model.waitingAgents))", systemImage: "bubble.left.and.exclamationmark.bubble.right") {
                            AgentTerminal.shared.request(.nextWaiting)
                        }
                    }
                    Button("Toggle Agent Terminal", systemImage: "terminal") {
                        Task.startUnstructured {
                            if let issue = await AgentTerminal.shared.toggle() {
                                ConfigReloadHUD.shared.show(title: "Agent Terminal", details: [issue], isError: true)
                            }
                        }
                    }
                }
                Button("Workspace Inspector…", systemImage: "macwindow.on.rectangle") {
                    WorkspaceInspectorPanel.shared.show()
                }
                .keyboardShortcut("i")
                if serverArgs.onlyPID == nil && !serverArgs.isReadOnly {
                    Toggle("Layout Debug", systemImage: "point.3.connected.trianglepath.dotted",
                           isOn: $layoutDebug.isEnabled)
                }
                workspaceMenu
                if let desks = model.desks {
                    DesksMenu(state: desks)
                }
                Divider()
            }
            Button(model.isEnabled ? "Pause Airframe" : "Resume Airframe",
                   systemImage: model.isEnabled ? "pause.circle" : "play.circle") {
                Task.startUnstructured {
                    try await runLightSession(.menuBarButton, .forceRun) {
                        let result = await EnableCommand(args: EnableCmdArgs(rawArgs: [], targetState: .toggle))
                            .run(.defaultEnv, .emptyStdin)
                        if !result.stderr.isEmpty {
                            MessageModel.shared.message = Message(
                                type: .management, description: "Airframe could not change management state",
                                body: result.stderr.joined(separator: "\n"), containsWarnings: false,
                            )
                        }
                    }
                }
            }
            .keyboardShortcut("e")
            Toggle("Window Effects", isOn: $effects.isEnabled)
            getExperimentalUISettingsMenu(viewModel: model)
            Divider()
            openConfigButton()
            Button("Compare with Default Config…", systemImage: "doc.on.doc") {
                Task.startUnstructured { await ConfigComparison.show() }
            }
            if hasSeparateConfig {
                Button("Create Airframe Config…") { openAirframeConfig() }
            }
            if model.lastReloadConfigContainedWarnings {
                reloadConfigButton(warningsAsErrors: true)
            }
            reloadConfigButton(warningsAsErrors: false)
        } else {
            Text("Allow Accessibility access to manage windows.")
            Button("Grant Accessibility Access…") { model.axPermissionStatus = .waitingWithPrompt }
        }
        Divider()
        MCPMenu()
        Menu("About Airframe") {
            Text("Airframe \(aeroSpaceAppVersion) · \(gitShortHash)")
            Button("Copy Version") { "Airframe \(aeroSpaceAppVersion) \(gitHash)".copyToClipboard() }
                .keyboardShortcut("c")
            Button("Sponsor AeroSpace on GitHub") {
                NSWorkspace.shared.open(URL(string: "https://github.com/sponsors/nikitabobko").orDie())
            }
        }
        Button("Quit Airframe") {
            Task.startUnstructured {
                terminationHandler?.beforeTermination()
                terminateApp()
            }
        }
        .keyboardShortcut("q")
    }

    @ViewBuilder private func groupControls(_ overview: GroupOverview) -> some View {
        Text("Workspace \(overview.workspace) · \(overview.display)")
        Button(overview.centerLabel, systemImage: overview.centerSymbol) { overview.toggleCenterFocus() }
            .disabled(overview.centerTarget == nil)
            .keyboardShortcut(overview.hasCenterShortcut ? KeyboardShortcut("\\", modifiers: [.option, .shift]) : nil)
        if let group = overview.activeGroup, overview.canZoom {
            Button(overview.isZoomed ? "Restore Split" : "Zoom Group \(group.number)",
                   systemImage: overview.isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                overview.toggleZoom()
            }
        }
        if overview.canNavigate {
            Button("Previous Group", systemImage: "arrow.left") { overview.step(forward: false) }
            Button("Next Group", systemImage: "arrow.right") { overview.step(forward: true) }
            Menu("Focus Group") {
                ForEach(overview.groups) { branch in
                    Button(branch.label, systemImage: overview.isSelected(branch) ? "checkmark" : "square") {
                        overview.select(branch)
                    }
                }
            }
        }
        Divider()
    }

    private var workspaceMenu: some View {
        Menu("Switch Workspace") {
            workspaceItems(model.workspaces.filter { $0.isVisible || !$0.isEffectivelyEmpty })
            let remaining = model.workspaces.filter { !$0.isVisible && $0.isEffectivelyEmpty }
            if !remaining.isEmpty {
                Divider()
                Menu("Empty Workspaces") { workspaceItems(remaining) }
            }
        }
    }

    private func workspaceItems(_ entries: [WorkspaceViewModel]) -> some View {
        ForEach(entries, id: \.name) { workspace in
            Button(workspace.name + workspace.suffix, systemImage: workspace.isFocused ? "checkmark" : "rectangle") {
                Task.startUnstructured {
                    guard let token = RunSessionGuard.isServerEnabled else { return }
                    try await runLightSession(.menuBarButton, token) {
                        _ = Workspace.get(byName: workspace.name).focusWorkspace()
                    }
                }
            }
        }
    }
}

@MainActor private var hasSeparateConfig: Bool {
    configUrl != defaultConfigUrl && configUrl.standardizedFileURL != airframeConfigURL.standardizedFileURL
}

@MainActor private func openAirframeConfig() {
    let config = airframeConfigURL
    do {
        if !FileManager.default.fileExists(atPath: config.path) {
            if hasSeparateConfig, serverArgs.configLocation == nil {
                // A new JSON5 profile takes precedence over existing AeroSpace shortcuts on reload.
                let alert = NSAlert()
                alert.messageText = "Create a new Airframe configuration?"
                alert.informativeText = """
                    Airframe will use the default shortcuts in \(config.lastPathComponent) on the next reload. \
                    Your existing \(configUrl.lastPathComponent) will stay unchanged. Choose Cancel to keep using it.
                    """
                alert.addButton(withTitle: "Create Config")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(airframeConfigTemplate.utf8).write(to: config, options: .withoutOverwriting)
        }
        config.open(with: editor(for: config))
    } catch {
        MessageModel.shared.message = Message(body: "\(config.path)\n\(error.localizedDescription)", containsWarnings: false)
    }
}

@MainActor @ViewBuilder
func openConfigButton(showShortcutGroup: Bool = false) -> some View {
    let button = Button(hasSeparateConfig ? "Open Active Config…" : "Open Airframe Config…") {
        if hasSeparateConfig {
            configUrl.open(with: editor(for: configUrl))
        } else {
            openAirframeConfig()
        }
    }
    .keyboardShortcut(",")
    switch showShortcutGroup {
        case true: shortcutGroup(label: Text("⌘ ,"), content: button)
        case false: button
    }
}

@MainActor @ViewBuilder
func reloadConfigButton(showShortcutGroup: Bool = false, warningsAsErrors: Bool) -> some View {
    if let token: RunSessionGuard = .isServerEnabled {
        let button = Button(warningsAsErrors ? "Review Configuration Warnings…" : "Reload Configuration") {
            Task.startUnstructured {
                try await runLightSession(.menuBarButton, token) {
                    let args: ReloadConfigCmdArgs = ReloadConfigCmdArgs(rawArgs: []).with(\.warningsAsErrors, warningsAsErrors)
                    _ = await reloadConfig_nonCancellable(args: args)
                }
            }
        }
        .keyboardShortcut("r", modifiers: warningsAsErrors ? [.command, .shift] : .command)
        switch showShortcutGroup {
            case true: shortcutGroup(label: Text(warningsAsErrors ? "⇧ ⌘ R" : "⌘ R"), content: button)
            case false: button
        }
    }
}

func shortcutGroup(label: some View, content: some View) -> some View {
    GroupBox {
        VStack(alignment: .trailing, spacing: 6) {
            label.foregroundStyle(Color.secondary)
            content
        }
    }
}

private func editor(for config: URL) -> URL {
    NSWorkspace.shared.urlForApplication(toOpen: config)?
        .takeIf { $0.lastPathComponent != "Xcode.app" }
        ?? URL(filePath: "/System/Applications/TextEdit.app")
}

