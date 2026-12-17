# Airframe

A Swift window manager for macOS, built on [AeroSpace](https://github.com/nikitabobko/AeroSpace). Keep your familiar shortcuts and layouts. Zoom a whole group, bring one window to the center, or switch between independent desks on every display.

[Run the trial](#run-the-trial) · [Shortcuts](#shortcuts) · [Window Deck](#window-deck) · [Agent Terminal](#agent-terminal) · [Move a layout](#move-a-layout) · [Desks and Spaces](#desks-and-spaces) · [Configuration](#configuration) · [MCP](apps/mcp-server/README.md) · [Next iteration](#next-iteration)

![Window Deck showing Dock badges, group and workspace labels, and the button to review windowless apps](docs/window-deck.png)

## Run the trial

From this checkout, use the same commands for the first run and after signing back in.

```sh
./scripts/try.sh --check
./scripts/try.sh
```

The check validates the signature and config without managing windows. The launcher builds a missing bundle, checks the candidate, saves the current layout information, and asks the running Airframe and its bundled companion to quit. Once they exit, it opens `dist/Airframe.app` with `--trial`. Trial mode skips login registration and after-startup hooks. It still applies window rules, hotkeys and normal layout changes.

- Allow Airframe under **System Settings → Privacy & Security → Accessibility** if prompted. Airframe refuses to take control while AeroSpace is active.
- Use the menu bar item to pause or quit. A normal quit brings parked windows back into view. If the previous instance won't exit, the launcher stops without forcing it to quit.
- The private backups in `~/Library/Application Support/Airframe/Backups` include visible frames and, when available, the active desk snapshot with titles removed. These files help diagnose changes. Restarting a trial can reset workspace assignments and split ratios.
- When a signed update is staged under `.build/next`, the launcher carries forward local config edits if they merge cleanly and saves the previous app and profile under `.build/previous-*`.

## Shortcuts

In the [example profile](apps/window-manager/docs/config-examples/airframe.json5), each group is a branch of the first populated split. An accordion with two browsers can be one group and a single editor the other.

| Keys | Action |
| --- | --- |
| **⌥ \\** | Zoom the focused group. Press again to restore the original split. |
| **⌥ [** and **⌥ ]** | Go to the previous or next group. Zoom follows the selected group. |
| **⌥ H J K L** | Focus a neighbor, including windows inside the zoomed group. |
| **⌥ ⇧ \\** | Center the focused window by itself. Press again to restore the group and any prior zoom. |
| **⌥ ⇧ −** and **⌥ ⇧ =** | Shrink or grow the focused window. |
| **⌥ Return** | Open the companion for workspaces, desks and groups. |
| **⌥ ⇧ Return** | Find Helium and Ardia tabs. macOS may request Automation access for each browser. |
| **⌥ + backtick** | Toggle Agent Terminal. Hiding it keeps your shells running. |
| **Hold ⌥ ⌘** | Open Window Deck on the current workspace and desk. |
| **Hold ⌃ ⌥** | Open All Windows across workspaces and known desks. |

**Center Focus** uses 60% of the usable width and height on large external displays, and 90% on a built-in display or one up to 1920 logical points wide. The original tile, floating frame or zoomed group remains available when you exit.

## Window Deck

Hold **⌥ ⌘** for the focused workspace or **⌃ ⌥** for all workspaces and known windows on other desks. Press **A** to switch views. Select with arrows or Tab and release either modifier to switch. Escape cancels. A quick shortcut like **⌃ ⌥ Space** still runs its usual command.

The primary hold opens `switcher.scope`, which defaults to `'workspace'`. The second hold always opens All Windows and uses the same `'hold-ms'` delay. Add `'all-windows-trigger': 'control-option'` to an older config to enable it. Set it to `'off'` or remove the key to keep Control–Option free.

The deck reserves no screen space. Its default delay is 100 ms. Set `switcher.placement` to `'right'` for a temporary rail or enable `'all-displays'` to show it everywhere.

**Dock badges** appear on the app icon in either view and in the quit review. Each window of an app shares its count, dot or text. Hover over the row to read a longer label. Airframe reads the app’s Dock label when the deck opens and once a second while visible. Apps without an accessible Dock label show no badge. No notification messages are read. Set `'show-badges': false` to turn this off.

With `'include-running-apps'` enabled, selecting an app without a window asks macOS to reopen it. The app decides which window to create. **Quit Windowless Apps** opens a review list before requesting a normal quit. Airframe rechecks each candidate and skips apps with hidden or minimized windows, uncertain window state, or changed process identity. To exclude a background app from both lists, add its exact name or bundle ID to `'hide-windowless-apps'`. Its open windows still appear.

## Agent Terminal

Install [Ghostty](https://ghostty.org/) and press **⌥ + backtick**. A dedicated Quick Terminal zooms in above the focused display’s tiles. Start a shell task such as Herdr. Press the shortcut again to hide the panel without ending the task. Reopening it brings back the selected shell and scrollback, even across Airframe restarts while Ghostty stays running.

The panel stays above your windows while you use Window Deck. Pick a window on another workspace and hide the panel to keep working in the window you picked.

| In the terminal | Action |
| --- | --- |
| **⌘T** or **+** | Start a new shell in its own Ghostty process, up to nine tabs. |
| **⌃Tab** or **⌃⇧Tab** | Go to the next or previous tab. **⌘⇧]** and **⌘⇧[** also work. |
| **⌘1** through **⌘9** | Select a tab by number. |
| **⌘⇧R**, double-click, or right-click → **Rename Tab…** | Name a tab. Clear the field to restore its numbered label. |
| **⌘W** or **×** | Ask to end the selected shell. Confirm with Return or cancel with Escape. Closing a tab selects its neighbor. |

The initial size is 64% × 65% of the usable display. Resizing keeps the panel centered and saves a preference for that display. Set `'duration-ms'` to 0 in `'agent-terminal'` to skip the 160 ms zoom.

Airframe supplies the Quick Terminal launch and positioning options. Your Ghostty config controls fonts, colors and the shell. With auto reload enabled, saving Ghostty’s main config in its XDG or macOS Application Support directory requests a reload in each agent tab. Startup-only changes apply to new tabs. The app never sends commands to the running shells to reload a config.

```sh
./dist/airframe agent-terminal
./dist/airframe agent-terminal new-tab
./dist/airframe agent-terminal rename
./dist/airframe agent-terminal reload-config
```

## Move a layout

To move every window and its groups from workspace **3** to empty **Z**, right-click **3** in the [companion](apps/companion/README.md#move-a-workspace-layout), select **Move layout to… → Z**, or run

```sh
./dist/airframe move-workspace --workspace 3 Z
```

Omit `--workspace 3` to move the focused workspace. An occupied destination causes the command to fail before the tree changes. Nested tiles, accordion order, split ratios, floating windows and zoom move together. The destination keeps its monitor assignment. A visible layout moving on the same display stays visible even if another display has focus.

Press **U** in the companion to undo when the same set of windows is still there and the source is empty. The CLI equivalent is `./dist/airframe move-workspace --workspace Z 3`.

## Desks and Spaces

A **desk** has its own Airframe workspaces on every display. **Home** and **Work** can each have a workspace called **2**, with the same monitor rule and different windows. A swipe changes which desk you see. Moving a selected window to another desk keeps its workspace name.

1. Enable `desks.enabled` in JSON5. For one swipe across all displays, turn off **Displays have separate Spaces** in Mission Control settings and sign out and back in if macOS asks. See [Apple’s Desktop & Dock settings](https://support.apple.com/guide/mac-help/change-desktop-dock-settings-mchlp1119/mac).
2. In [Mission Control](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac), create a second ordinary desktop if needed. Drag it to the left if you want Work on the left.
3. On each desktop, check **Airframe → Desk → Link Current Space to Desk**. Link the original desktop to **Home** and the other to **Work**. Verify the current mapping with `./dist/airframe desk list --json`.
4. Click a desk in the companion or press **⌃[** and **⌃]** while it is open. For linked desktops, enable Mission Control’s **⌃←** and **⌃→** shortcuts. Airframe waits for macOS to confirm the destination and checks the existing frames as the slide ends. Swiping and the native shortcuts also work. For a global shortcut, bind `'ctrl-alt-backslash'` to `'desk next'`.

Right-click a companion window and choose **Move to Work · Workspace Z**. Just that window moves. You stay on Home, and the window keeps the workspace name and its destination’s monitor assignment.

```sh
./dist/airframe desk list --json
./dist/airframe desk select Work
./dist/airframe desk send Home
./dist/airframe desk send --window-id 21 Home
```

Omit `--window-id` to send the focused window. Native transfers depend on private macOS APIs. For a transfer that macOS cannot confirm, inspect the window in Mission Control before retrying. Trial links and layouts live for the current process. Normal launches with the default config path persist the desktop links. Airframe does not restore an entire tree after a logout.

## Configuration

Airframe prefers `~/.config/airframe/airframe.json5` (or `$XDG_CONFIG_HOME/airframe/airframe.json5`). It can also read a single AeroSpace TOML file at `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`. See the [commented JSON5 template](apps/window-manager/docs/config-examples/airframe.json5) for all sections. An example session could include these settings.

```json5
{
  'config-version': 2,
  'startup-workspace': 'Z',
  'auto-reload-config': true,
  'show-reload-hud': true,
  effects: { enabled: true, motion: 'spring', 'duration-ms': 220 },
  switcher: {
    enabled: true,
    trigger: 'option-command',
    'all-windows-trigger': 'control-option',
    'hold-ms': 100,
    scope: 'workspace',
    'show-badges': true,
    'hide-windowless-apps': ['24 Hour Wallpaper'],
  },
  'agent-terminal': { 'width-percent': 64, 'height-percent': 65, 'duration-ms': 160 },
  desks: { enabled: true, names: ['Home', 'Work'], 'follow-native-spaces': true },
}
```

Startup placement is resolved before Airframe adopts existing windows. Explicit window rules still apply. Saving the file reloads the config and shows a summary on the active display. A failed reload keeps the last valid settings. Run `./dist/airframe doctor` to validate offline.

For instant window changes set `effects.motion` to `'none'`. To hide the focus outline as well, set `effects.enabled` to `false`. **Window Effects** in the menu toggles a temporary override. Airframe respects Reduce Motion. Mouse drags stay direct.

## Development

Use macOS with Xcode, a Swift 6.4 toolchain and Python 3. The manager targets macOS 14 and the MCP server targets macOS 15. The window manager uses the pinned toolchain through Swiftly when installed.

```sh
make test
make test-release
make build
```

Builds stay under `dist/`. Set `SIGN_ID` to an Apple Development signing identity for repeatable local builds. Without it the build is signed ad hoc. When testing code while a trial is running, build elsewhere with `AIRFRAME_RELEASE_DIR="$PWD/.build/candidate" ./scripts/build.sh`.

| Component | Purpose |
| --- | --- |
| [Window manager](apps/window-manager/README.md) | Layout engine, animation, config, menu bar, shortcuts and CLI |
| [Companion](apps/companion/README.md) | Workspace editor and browser tabs for Airframe or AeroSpace |
| [Workspace switcher](apps/workspace-switcher/) | Keyboard workspace picker |
| [AirframeProtocol](packages/AirframeProtocol/) | Local transport, manager detection and revisioned desktop state |
| [MCP server](apps/mcp-server/README.md) | Read-only by default, with optional typed window controls |

The [design study](DESIGN.md) and [interactive Group Zoom prototype](group-zoom.html) document the original plan. The AeroSpace-derived code retains its [MIT license](apps/window-manager/LICENSE.txt).

## Next iteration

**Option-drag between groups.** Hold ⌥ while dragging a window to another group. Highlight the destination and preview where the window will land. For example, drag one browser out of a vertical accordion and into a horizontal tile group with the editor. The browser joins the destination’s layout. The remaining windows keep their source layout. Dropping outside a valid group or pressing Escape leaves both groups unchanged.
