# Airframe

A Swift window manager for macOS, built on [AeroSpace](https://github.com/nikitabobko/AeroSpace). Keep your familiar shortcuts and layouts. Zoom a whole group, bring one window to the center, or switch between independent desks on every display.

**[Try the interactive playground](https://filipac.github.io/airframe/)** · [68-second overview](docs/tour/highlights.mp4) · [Full tour (17:27)](docs/tour/airframe.mp4) · [Pocket guide](docs/tour/pocket-guide.pdf) · [Transcript](docs/tour/transcript.md)

For offline use, open [`docs/index.html`](docs/index.html) from a local checkout. Try a shortcut with the on-screen buttons, play a guided example or search the 325-entry reference. The 13 topics use sample windows, so you can practice without installing Airframe. Both videos include English captions and chapter markers. [How to rebuild the tour](scripts/tour/README.md)

[0.2.3 walkthrough](docs/0.2.3/README.md) · [Run the trial](#run-the-trial) · [Shortcuts](#shortcuts) · [Drag between groups](#drag-between-groups) · [Scrolling](#scrolling) · [Window Deck](#window-deck) · [Agent Terminal](#agent-terminal) · [Move a layout](#move-a-layout) · [Desks and Spaces](#desks-and-spaces) · [Configuration](#configuration) · [MCP](apps/mcp-server/README.md)

![Window Deck with the Workspace, Desk and All choices, app badges and Hold to peek](docs/window-deck.png)

**New in 0.2.3** · [Pull a window into a third column, hover to peek, preview the next desk and frame the terminal](docs/0.2.3/README.md). **[Scrolling](docs/scrolling-desks.md)** lets Home · C scroll while Work · C stays tiled. [Watch the 21-second demo](docs/0.2.3/07-scrolling-and-drag.mp4).

**Previously in 0.2.2** · [Watch the 45-second tour](docs/0.2.2/00-airframe-0.2.2.mp4) or [browse five illustrated examples](docs/0.2.2/README.md). The tour uses sample windows and simulated input.

## Run the trial

From this checkout, use the same commands for the first run and after signing back in.

```sh
./scripts/try.sh --check
./scripts/try.sh
```

The check validates the signature and config without managing windows. The launcher builds a missing bundle, checks the candidate, saves the current layout information, and asks the running Airframe and its bundled companion to quit. Once they exit, it opens `dist/Airframe.app` with `--trial`. Trial mode skips login registration and after-startup hooks. It still applies window rules, hotkeys and normal layout changes.

- Allow Airframe under **System Settings → Privacy & Security → Accessibility** if prompted. Airframe refuses to take control while AeroSpace is active.
- Use the menu bar item to pause or quit. A normal quit brings parked windows back into view. If the previous instance won't exit, the launcher stops without forcing it to quit.
- Before a restart, the launcher writes a private, title-free layout to `~/Library/Application Support/Airframe/Backups` and checks that the incoming build can read it. A failed check leaves the current manager running. The app restores surviving windows by their native ID, PID and bundle. It preserves groups, ratios, zoom, floating frames and scrolling choices. A linked native desk can finish restoring on first visit. Older trials supply top-level groups and visible dimensions, so deeper splits may be approximate on the first upgrade.
- After launch, the script checks assignments for windows it can still identify on the active desk. It never reopens an app you closed. Logouts and a normal quit without the launcher start a new layout session.
- When a signed update is staged under `.build/next`, the launcher carries forward local config edits if they merge cleanly and saves the previous app and profile under `.build/previous-*`.

### Launch at sign-in

Keep the signed copy you want to open at login in `/Applications/Airframe.app`. Set `'start-at-login': true` in your Airframe JSON5 config. A normal release launch applies that setting. If a trial is already running, the installed app can apply and check it without taking over your desktop.

```sh
/Applications/Airframe.app/Contents/MacOS/AirframeApp --login-item sync
/Applications/Airframe.app/Contents/MacOS/AirframeApp --login-item status
```

If macOS asks for approval, check **System Settings → General → Login Items & Extensions**. To stop opening Airframe at login, set the value to `false` and sync again. Keep using `./scripts/try.sh` for local tests. A trial replaces only the running session and the build under `dist/`. The installed copy stays in Applications for the next sign-in.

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
| **⌥ + drag inside a tile** | Join a group or pull a window out to a divider or edge. |
| **⌥ + backtick** | Toggle Agent Terminal. Hiding it keeps your shells running. |
| **⌥ ⇧ + backtick** | Go to the next Agent Terminal tab waiting for input here. |
| **Hold ⌥ ⌘** | Open Window Deck on the current workspace and desk. |
| **Hold ⌃ ⌥** | Open All Windows across workspaces and known desks. |

**Center Focus** uses 60% of the usable width and height on large external displays, and 90% on a built-in display or one up to 1920 logical points wide. The original tile, floating frame or zoomed group remains available when you exit.

## Workspace Inspector

Open **Airframe → Workspace Inspector…** to rearrange the focused workspace. Click a window in the map to focus it. The **W** number matches Layout Debug, which you can switch on at the bottom of the Inspector.

- Drag a window onto another window to group them. The line shows where it will go. Drag within a group to reorder its windows or tabs.
- Drop on a **+** between groups or at either end to make a separate column or row. Drag a single tile to a **+** to move it. You can pull a window out of the last stack on either side.
- Release outside the map to cancel. A change of workspace or group during the drag also cancels it.

Dragging in the Inspector needs no modifier. Restore Group Zoom, Center Focus or fullscreen before rearranging windows. Unpin a pinned column before editing its contents. Floating windows stay outside the map.

## Layout Debug

Press **⌥ Return**, then **I**, or choose **Layout Debug** from the Airframe menu. Repeat to hide it. The overlay follows the focused workspace and lets clicks pass through. It turns off when you pause or quit Airframe.

The tree lists splits and tab groups as **N** nodes and windows as **W** leaves. Dashed outlines mark containers. The focused window has a solid mint outline and the other visible windows have solid blue outlines. The numbers next to **W** are Airframe window IDs. Dimensions are in points. Hidden tabs and offscreen columns stay in the tree without outlines.

Two default settings explain how the tree changes when you drop a window.

- **`enable-normalization-flatten-containers`** removes a group when only one child remains. Pull one of two windows out of a stack and the remaining window takes its place. The extra **N** disappears.
- **`enable-normalization-opposite-orientation-for-nested-containers`** alternates the split direction at each level. Inside a left/right split, a new group splits top/bottom. The next level splits left/right again.

Run `./dist/airframe debug-layout on`, `off` or `toggle` from the command line. To assign a direct shortcut, bind `debug-layout toggle` in your main mode.

## Drag between groups

Hold **⌥** and drag from inside a tiled window. The highlight shows where the window will land. Release the mouse first to place it. Press **Esc**, release **⌥** first or drop outside a target to cancel.

With two browsers in a left accordion and an editor on the right, grab the front browser.

- **Make a column nearby.** Drag left or right inside your own stack until **New column** appears. On a large display this takes about 96 points. Release for a new adjacent column. Keep dragging into the next group to join it. [Watch the short drag](docs/0.2.3/07-scrolling-and-drag.mp4#t=14).
- **Place a column at the far side.** Move to the right edge until **New column** appears. The other browser stays on the left and the editor sits in the middle. Move to the divider instead to put the browser between them. The left edge works too. With groups arranged in rows, use the top, bottom or a horizontal divider.
- **Join a group.** Drop over the lower half of the editor to put the browser below it. An existing group keeps its tile or accordion layout. [Watch the 7-second example](docs/0.2.2/06-option-drag.mp4).

Use this gesture within the same visible workspace, outside Group Zoom, Center Focus and fullscreen. A short Option-click inside the active app still reaches it. On a tile in another app, a short Option-click focuses that window and keeps the previous app visible. A seven-point rim stays available for native resizing. If the macOS tiling preview gets in the way, turn off **Hold ⌥ key while dragging windows to tile** in System Settings.

Airframe takes priority over in-app Option-drags such as copying files in a managed tile. Set `'option-drag-anywhere': false` for title-bar dragging only, or `'option-drag-groups': false` to turn the entire gesture off. Both default to on in JSON5 and off in legacy TOML.

## Tabs in tiled groups

Keep the workspace in **Tiling**. With two browsers stacked on the left and an editor on the right, focus a browser and press **⌥⇧'** (Option + Shift + apostrophe). The browsers share a tab bar. The editor keeps its size and position.

- Click a tab or press **⌥J/K** to change the selected window. **⌥H/L** leaves the group and returns to the last tab you used.
- Press **⌥⇧'** again to restore the previous split or accordion with its original proportions. The group must contain at least two windows and no subgroups.
- With separate tiles, press **⌥⇧[** or **⌥⇧]** to join the neighbor on the left or right as a tab. Drop another window onto the group with **⌥** to add it.
- **Move both tabs.** Press **⌥⇧H** or **⌥⇧L** to move the whole group left or right. Build 14 keeps the tabs together at the edge, including in Tiling. The focused tab stays selected.
- **Move just one tab.** Press **Hyper + [** or **Hyper + ]** to pop it out into a new tile on the left or right. Hyper is **⌃⌥⌘⇧**. The other windows stay together.
- **Keep a tile tabbed.** When B leaves a pair of tabs, A remembers the tab layout on this workspace. Use **Join with**, move a neighboring tile toward A with **⌥⇧H/L**, or ⌥-drag it over A until **Join tabs** appears. A new window C joins after A. If you bring B straight back, it returns to its original position. Press **⌥⇧'** to restore the split.
- In Companion, open **⌥ Return → Tabs** beside the workspace mode. Choose **Show as tabs**, **Restore split**, **Move group left/right** or **Pop out to left/right**. Available actions depend on the focused window.

See [Tabs in Tiling](docs/0.2.3/18-tiled-tabs.png) and [Move one or both](docs/0.2.3/19-move-or-pop.png). For example, start with **[A, B] [Editor]** and select B. **⌥⇧L** gives you **[Editor] [A, B]**. From the same starting point, **Hyper + ]** gives you **[A] [B] [Editor]**.

Exit Center Focus, Group Zoom or fullscreen before changing tabs. Run `./scripts/try.sh --check` to see which build is available without restarting.

## Scrolling

Go to the workspace you want to change and open **⌥ Return**. On the Desks row, click **C · Tiling ▾** (the letter follows your workspace). Pick **Scrolling** under **This workspace · C on Home**. Work · C keeps its own layout.

- **Up to 2 columns ▾** sets the maximum from 1 to 5. With **Up to 3 columns**, one fills the screen, two split it equally and three get thirds. Scroll to reach a fourth. Two browsers in a stack count as one column. Move between them with **⌥J/K**. Use **⌥H/L** to focus left or right.
- **The bottom indicator** appears by default when there are more columns to see. For example, **2–3 / 5** means columns 2 and 3 of 5 are visible. Scroll horizontally over the indicator, click an arrow, or click a mark to focus that column. Hold **⌥** and turn the horizontal thumb wheel anywhere on the scrolling display to move between columns. To stop at either end, open **⌥ Return → Up to … columns → Scrolling preferences** and uncheck **Loop ⌥ scroll at ends**.
- **Keep a reference visible.** Press **Hyper + ←** or **Hyper + →** to pin the focused column. Press the same shortcut again to release it, or use the other arrow to switch sides. Hyper means **⌃⌥⌘⇧**. The column menu also offers **Pin left** and **Pin right**. In **Pinning → ⌥H/L and wheel**, select **Include pinned column** (default) or **Skip pinned column**. This applies to the current workspace on this desk. [Set a permanent default in JSON5](docs/scrolling-desks.md#save-a-default).
- **Combine apps in tabs.** Use **⌥⇧[** or **⌥⇧]** to join the column next door. Click a tab or press **⌥J/K** to select it. Press **⌥⇧'** to switch between tabs and the original stack. Companion can also pop a window out or move a whole column. [All column commands](docs/scrolling-desks.md#share-one-column-between-apps).
- **Resize a window** to change its column’s width. An adjacent column appears as soon as its full width and the gap fit. With less room, click a partial preview to bring the neighboring column into view. The maximum still applies. Pick a count to evenly size the columns again.
- **Center on focus** with **⌥⇧.**. The column follows focus. Click a neighbor’s clipped preview to focus it. Screen Recording allows one in-memory image of each neighbor. Without it, you still get a clickable app label.
- **Cycle width** with **⌥⇧,** and toggle **Full width** with **⌥⇧/**. Repeat Full width to restore the previous size. In the column menu, **Automatic width** clears the selected column’s custom width.
- **In preview 13**, drag a dot onto another dot to move the entire column, including its tabs. In **⌥ Return → Up to … columns ▾ → Scrolling preferences**, try app icons, a persistent focus border or dimming. **Centering** adds one-time centering and centering when two neighbors won’t fit. [Preview controls and defaults](docs/scrolling-desks.md#try-the-build-13-controls).
- **Switch back** with **C · Scrolling ▾ → Tiling**. Choose **Clear workspace override** to return to the configured mode.

[Watch scrolling in action](docs/0.2.3/07-scrolling-and-drag.mp4) · [Interactive example](docs/scrolling-desks.html) · [Configure by desk, workspace or display](docs/scrolling-desks.md)

## Window Deck

Hold **⌥ ⌘** to open the deck. Keep the keys down and press **1**, **2** or **3** on the number row or numeric keypad, or click a filter. Use arrows or Tab to select a window, then release a modifier to switch. **Esc** cancels.

| Key | Filter | Windows shown |
| --- | --- | --- |
| **1** | Workspace | The focused workspace on the current desk |
| **2** | Desk | All workspaces on the current desk, across displays |
| **3** | All | Every workspace and known windows on other desks |

**⌃ ⌥** opens All directly. **A** toggles between All and Workspace. Changing the filter alone leaves focus where it was.

**Hover to peek.** Rest the pointer on a window for 450 ms. Its card expands to show a thumbnail. Move away to collapse it. Hover uses existing Screen Recording access and skips the preview when a window image is unavailable. Set `'hover-preview-ms'` under `switcher` to 150–5000, or 0 to turn it off.

**Hold Space to peek** once the deck appears. Release Space to return to the list. Releasing a modifier during a peek cancels the switch. A quick **⌃ ⌥ Space** before the deck opens still runs its normal shortcut. Airframe requests one frame of the selected window and keeps it in memory. Without Screen Recording access, or if macOS can’t provide an image, the panel shows window details instead.

The primary hold opens `switcher.scope`, which accepts `'workspace'` (default), `'desk'` or `'all'`. The second hold always opens All Windows and uses the same `'hold-ms'` delay. Add `'all-windows-trigger': 'control-option'` to an older config to enable it. Set it to `'off'` or remove the key to keep Control–Option free.

Both shortcuts open on the display under the pointer. The workspace filter still follows keyboard focus. The deck reserves no screen space. Its default delay is 100 ms. Set `switcher.placement` to `'right'` for a temporary rail or enable `'all-displays'` to show it everywhere.

**Dock badges** appear on the app icon in every view and in the quit review. Each window of an app shares its count, dot or text. Hover over the row to read a longer label. Airframe reads the app’s Dock label when the deck opens and once a second while visible. Apps without an accessible Dock label show no badge. No notification messages are read. Set `'show-badges': false` to turn this off.

With `'include-running-apps'` enabled, selecting an app without a window asks macOS to reopen it. The app decides which window to create. **Quit Windowless Apps** opens a review list before requesting a normal quit. An app qualifies only when Airframe finds no windows across desks and macOS Accessibility reports an empty window list. A background helper left by Chrome after its last window closes can be ignored. Hidden apps, minimized windows, windows on other desktops and uncertain results keep an app off the list. Airframe rechecks the windows and process identity before each quit. To exclude a background app from both lists, add its exact name or bundle ID to `'hide-windowless-apps'`. Its open windows still appear.

## Agent Terminal

Install [Ghostty](https://ghostty.org/) and press **⌥ + backtick**. A dedicated Quick Terminal zooms in above the focused display’s tiles. Start a shell task such as Herdr. Press the shortcut again to hide the panel without ending the task. Reopening it brings back the selected shell and scrollback, even across Airframe restarts while Ghostty stays running.

The terminal has a four-point outline in your focus color and a soft shadow. Under `agent-terminal`, set `'border-width'` to 0–6 points and `'shadow-opacity'` to 0–100 percent. Set either to zero to switch it off. The frame follows the terminal’s zoom and resize without intercepting clicks.

The panel stays above your windows while you use Window Deck. Pick a window on another workspace and hide the panel to keep working in the window you picked.

| In the terminal | Action |
| --- | --- |
| **⌘T** or **+** | Start a new shell in its own Ghostty process, up to nine tabs. |
| **⌃Tab** or **⌃⇧Tab** | Go to the next or previous tab. **⌘⇧]** and **⌘⇧[** also work. |
| **⌘1** through **⌘9** | Select a tab by number. |
| **⌘⇧R**, double-click, or right-click → **Rename Tab…** | Name a tab. Clear the field to restore its numbered label. |
| **Right-click a tab** | Pin it to this desk or workspace, share it across desks, copy its session ID or clear its status. |
| **⌘W** or **×** | Ask to end the selected shell. Confirm with Return or cancel with Escape. Closing a tab selects its neighbor. |

The initial size is 64% × 65% of the usable display. Resizing keeps the panel centered and saves a preference for that display. Set `'duration-ms'` to 0 in `'agent-terminal'` to skip the 160 ms zoom.

Airframe supplies the Quick Terminal launch and positioning options. Your Ghostty config controls fonts, colors and the shell. With auto reload enabled, saving Ghostty’s main config in its XDG or macOS Application Support directory requests a reload in each agent tab. Startup-only changes apply to new tabs. The app never sends commands to the running shells to reload a config.

```sh
./dist/airframe agent-terminal
./dist/airframe agent-terminal new-tab
./dist/airframe agent-terminal rename
./dist/airframe agent-terminal reload-config
```

### Clear just one Herdr pane

In Herdr, put `clear_pane = "cmd+k"` in the `[keys]` section of `~/.config/herdr/config.toml`, then run `herdr server reload-config`. New Agent Terminal tabs let Ghostty forward **⌘K** to Herdr on the alternate screen. Open a new tab with **⌘T** and run `herdr` (or your `h` alias). **⌘K** clears only the focused pane. The other panes keep their output and all shells stay running. The Herdr binding applies to any client that forwards the key.

Existing popup tabs retain their launch options and scrollback. In a regular shell, **⌘K** still clears the terminal. Companion opens above the popup tab strip.

### Pin a shell to a desk

On **Home · Z**, right-click a tab and choose **Pin to Home · Z**. Hide the terminal, switch to **Work · Z**, then reopen it with **⌥ + backtick**. Pin a different tab to **Work** for every workspace on that desk, or to **Work · Z** for just Z. Choose **Share across desks** to remove a pin.

Airframe remembers a selection per desk and workspace. With no remembered selection, it prefers a workspace pin, then a desk pin, then a shared tab. A new tab inherits the current tab’s matching pin. If every tab belongs elsewhere and there is room, opening the panel starts a shell for this desk. A visible shell stays selected when you swipe. Pins guide automatic choices and cycling. You can still select any tab explicitly by clicking it or pressing **⌘1…9**.

### Agent status

In a **new** Agent Terminal tab, run the following command or put it in an agent’s input-request hook.

```sh
"$AIRFRAME_CLI" agent-terminal status needs-input
```

The yellow question mark and menu bar count appear without raising the terminal. **⌥ ⇧ + backtick** jumps to the next waiting tab shared with or pinned to this context. An agent can report `done` (green check), `failed` (red alert) or `clear` to remove its badge. Right-click a tab to clear it manually. Agents must send these signals. Airframe doesn’t read shell output or install hooks.

New shells inherit `AIRFRAME_CLI` and `AIRFRAME_AGENT_TAB`. For an older shell or a detached job, use **Copy Session ID** from the tab menu and pass it with `--tab`. That ID expires when the shell closes. Use a tab number for one-off checks, since numbers can change when a tab closes.

```sh
./dist/airframe agent-terminal status needs-input --tab 1
./dist/airframe agent-terminal next-waiting
./dist/airframe agent-terminal status clear --tab 1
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

Companion shows the destination when you click. It can reuse a recent layout immediately and ask Airframe for the selected desk’s windows while macOS slides. If Airframe has never seen that desk, you’ll see a loading state until the first inventory arrives. Actions stay disabled until Airframe confirms the switch. On failure, Companion returns to the actual desk and shows the error.

Right-click a companion window and choose **Move to Work · Workspace Z**. Just that window moves. You stay on Home, and the window keeps the workspace name and its destination’s monitor assignment.

```sh
./dist/airframe desk list --json
./dist/airframe desk select Work
./dist/airframe desk send Home
./dist/airframe desk send --window-id 21 Home
```

Omit `--window-id` to send the focused window. Native transfers depend on private macOS APIs. For a transfer that macOS cannot confirm, inspect the window in Mission Control before retrying. The trial launcher can transfer links and layouts across a local restart. Normal launches with the default config path persist the desktop links. Airframe does not restore an entire tree after a logout.

## Configuration

Airframe prefers `~/.config/airframe/airframe.json5` (or `$XDG_CONFIG_HOME/airframe/airframe.json5`). It can also read a single AeroSpace TOML file at `~/.aerospace.toml` or `~/.config/aerospace/aerospace.toml`. See the [commented JSON5 template](apps/window-manager/docs/config-examples/airframe.json5) for all sections. An example session could include these settings.

```json5
{
  'config-version': 2,
  'startup-workspace': 'Z',
  'auto-reload-config': true,
  'show-reload-hud': true,
  'option-drag-groups': true,
  'option-drag-anywhere': true,
  effects: { enabled: true, motion: 'spring', 'duration-ms': 220 },
  switcher: {
    enabled: true,
    trigger: 'option-command',
    'all-windows-trigger': 'control-option',
    'hold-ms': 100,
    'hover-preview-ms': 450,
    scope: 'workspace',
    'show-badges': true,
    'hide-windowless-apps': ['24 Hour Wallpaper'],
  },
  'agent-terminal': {
    'width-percent': 64, 'height-percent': 65, 'duration-ms': 160,
    'border-width': 4, 'shadow-opacity': 45,
  },
  desks: { enabled: true, names: ['Home', 'Work'], 'follow-native-spaces': true },
}
```

Startup placement is resolved before Airframe adopts existing windows. Explicit window rules still apply. Saving the file reloads the config and shows a summary on the active display. A failed reload keeps the last valid settings. Run `./dist/airframe doctor` to validate offline.

Choose **Compare with Default Config…** in the Airframe menu bar to open a side-by-side diff in VS Code or VS Code Insiders. The left side is a read-only copy of the bundled JSON5 or TOML defaults. On the right you can edit your active file. If the file changed since the last successful load, Airframe shows a read-only **Last Loaded** copy instead. Without VS Code, Airframe displays a unified diff.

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
