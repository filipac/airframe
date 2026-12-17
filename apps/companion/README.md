# Airframe and AeroSpace Companion

Use one overlay with [Airframe](../../README.md) or [AeroSpace](https://github.com/nikitabobko/AeroSpace).
The nonactivating panel leaves your working window focused. The executable, bundle ID, pins, scenes,
widgets, browser shortcuts and `~/.config/aerospace-companion/config.json` stay in their original locations.

## Build and check

Run these commands from `apps/companion` in the monorepo. The local Swift package in
`../../packages/AirframeProtocol` is linked into the executable. Airframe need not be installed.

```sh
swift test
swift build -c release
.build/release/aerospace-companion manager
```

The `manager` command reads the current owner and counts without starting a daemon or printing titles.
Tests use simulated manager sessions. To render the workspace and conflict screens offscreen using
fictional windows, run `AIRFRAME_RENDER_FIXTURE="$PWD/.build" swift test` after the initial build.
The previews are `.build/groups.png` and `.build/conflict.png`.

## Airframe’s bundled copy

When Airframe includes *AirframeCompanion.app* inside its *Contents/Helpers* directory, its
shortcuts use a dedicated daemon. The regular companion can keep running. Both read your original
preferences and configuration. Launching the bundled copy can prompt for its own macOS permissions.
The read-only `identity` command prints the control endpoint that a given executable would use.

| Companion | Control endpoint |
| --- | --- |
| Standalone | `dev.aerospace-companion.control` |
| Bundled in Airframe | `dev.pacurar.airframe.companion.control` |

The bundled copy starts its own exact app path and removes the Airframe compatibility directory
from the environment passed to child processes. Your shell’s global PATH stays unchanged.

## Manager selection

The header names the active manager. The daemon checks ownership when the overlay opens, on app
launch or termination, after waking, when a subscription disconnects and before each command.
Airframe in observer mode leaves AeroSpace in charge. A conflict, timeout or disconnected desktop
pauses window commands. Retry with `⌘R` or wait for reconnection. Browser mode stays available.

Airframe supplies one revisioned snapshot and publishes state changes. AeroSpace uses its existing
socket commands and focus stream. While AeroSpace loads titles, a warm preview from the same
verified process is read-only. Switching managers clears transient selections, drag targets,
recent focus, previews and undo history. A failed batch stops at the first uncertain command.

## Airframe desks

![Airframe desk selector and zoomed groups shown with sample windows](../../docs/companion.png)

When Airframe has desks enabled, the **Desks** row shows the active desk and all
configured names in order. Click **Home**, **Work** or another name to switch all
displays. Use `⌃[` and `⌃]` to cycle while the overlay is open. Your own shortcut
bindings take precedence. Switching keeps the overlay open so you can pick a window
on the new desk. Selections and undo history stay confined to the desk they came from.

On selection, the overlay immediately shows the destination’s last confirmed
layout if available. During the slide it requests just that desk from the same
Airframe instance. The preview stays read-only until a fresh active snapshot
confirms the switch. A first visit to an unknown desk shows a loading state.
The in-memory cache holds up to three recent desks and 24 thumbnails per desk.
Changing managers or display topology clears it.

The row reads the same desk list as `airframe desk list --json` from the current
snapshot. A click asks that Airframe instance to `desk select` the chosen name.
For linked desktops, Airframe uses Mission Control’s `⌃←` and `⌃→` shortcuts
and checks which desktop macOS selected. The link icon identifies the display.
The footer shows any error. When switching is paused, return to a linked desktop.
The row disappears on AeroSpace, offline, or when Airframe doesn’t offer desks.

### Move one window to another desk

Right-click a window preview or row and choose **Move to Work · Workspace Z**.
With more than two desks, open **Move to desk** and pick a destination.
Airframe sends only the window you clicked, even if you marked several windows
or another window has focus. You stay on the original desk with the companion open.

For example, WhatsApp on Home’s workspace **2** lands on Work’s workspace **2**.
Airframe keeps the display when creating the workspace and respects an existing
monitor assignment. The companion uses `airframe desk send --window-id 21 Work`
with the clicked window’s logical ID. If the menu is stale, reopen it to try again.
To move the window back, switch to Work and right-click it there.

This action requires Airframe’s window-specific desk command. It appears for tiled
and floating windows when desks are available and switching is active.

## Move a workspace layout

Right-click a workspace’s heading and choose **Move layout to…**. Pick an empty
workspace on the current desk. Destinations on another display include the display
name. The source is the workspace you clicked, even if a different display has focus.

Airframe moves the split tree, its proportions, floating windows and zoom state
in one operation. The companion uses the same command as
`airframe move-workspace --workspace C -- Notes` and checks the snapshot revision
before applying it. If the menu is out of date, reopen it to see current destinations.

Press `U` to move the layout back. Undo checks that the same windows still occupy
the destination and the original workspace is empty. The menu is hidden on AeroSpace,
on older managers, during a suspended desktop transition, or when there is no
eligible destination.

## Group Zoom

When Airframe advertises group controls, a workspace with siblings shows their relative sizes
and orientation. Click a group to expand it or click the expanded group to restore the split.
The small bars denote a nested stack or tile layout. A dashed rectangle marks windows outside
the expanded group. Selecting a window still focuses it. You can also right-click a window and
choose **Zoom this group**.

| While the overlay is open | Action |
| --- | --- |
| `Z` | Toggle Group Zoom on the current group |
| `⌘[` or `⌘]` | Focus the previous or next group while preserving zoom |
| `U` | Undo the last reversible change, including zoom |

Custom bindings take precedence. Existing `[`, `]` and backslash workspace actions are unchanged.

## Scenes

Scenes record window-to-workspace assignments. They do not capture nested split ratios.
`⇧Y` saves a scene and `Y` restores one. A scene can also be restored with
`aerospace-companion scene "My layout"`. Within the originating session, logical IDs identify
windows. Across sessions, the companion matches app and title first, then unique remaining apps.
It skips and reports unmatched or ambiguous entries. Old scenes remain readable.
The scene command returns 0 on success, 1 for an error and 2 when it skipped entries.

## Install

```sh
make install          # builds ~/Applications/AeroSpaceCompanion.app and links ~/.local/bin/aerospace-companion
```

Keep your existing shortcuts. For a new setup, add these bindings to the active manager’s TOML file and reload its config.

```toml
# Optional warm-up at login
after-startup-command = ['exec-and-forget ~/.local/bin/aerospace-companion start']

[mode.main.binding]
alt-enter = 'exec-and-forget ~/.local/bin/aerospace-companion toggle'
```

`toggle` starts the background process on demand if it is not running. Other subcommands: `show`, `hide`,
`start`, `quit`, `browser`, and `scene <name>` (restore a saved scene without opening the overlay).

## Window previews

Each window is shown as a live preview, including windows on hidden workspaces. This needs the
**Screen Recording** permission, which the app asks for once when it starts
(System Settings → Privacy & Security → Screen & System Audio Recording → AeroSpace Companion).
Without it the overlay still works and lists windows as plain rows.

`make install` signs the app with your first code signing identity so the grant survives rebuilds.
With no identity it falls back to ad-hoc signing and macOS will ask again after each rebuild.

## Native macOS tabs

AeroSpace tracks every native tab it has seen (Finder, Fork, Terminal, Ghostty…) as a separate window
([issue #68](https://github.com/nikitabobko/AeroSpace/issues/68)). The companion hides windows missing from the WindowServer’s on-screen list unless AeroSpace marks
them as minimized, hidden or native fullscreen. A window parked on another native macOS Space looks the same and is
hidden too. Set `"hideBackgroundTabs": false` in `config.json` to list everything. Airframe explicitly marks zoomed-out siblings and keeps them selectable without this heuristic.

## Opening position

When the overlay opens it scrolls the focused window's tile into view and moves the pointer onto it
(or onto the workspace card when the focused workspace is empty). Set `"moveMouse": false` in `config.json`
to leave the pointer alone.

## Pinned workspaces

Right-click a workspace and choose **Pin**. Pinned workspaces sit at the top in order of importance,
drawn larger, and stay visible even when empty. Keys `1`–`9` jump to the pinned workspace of that rank.
Reorder with **Move pin earlier / later** in the same menu. (Workspaces literally named `1`–`9` are still reachable with `w` + name.)

## Keys

Every key is printed next to its command in the overlay. The essentials:

| Keys | Action |
| --- | --- |
| arrows or `h j k l` | move the focused window |
| `⇧` / `⌥` / `⌃` + direction | focus / swap / join with |
| `⌘` / `⇧⌘` / `⌃⌥` + direction | window to monitor / workspace to monitor / focus monitor |
| `1`–`9` | go to the pinned workspace of that rank |
| `⌃[` / `⌃]` | switch to the previous or next Airframe desk |
| `w` + name | go to workspace (closes the overlay) |
| `m` / `⇧m` + name | send window to workspace / send and follow |
| `s` + name | summon workspace to this monitor |
| `g` + label | jump to any window by its label |
| `p` + label | pull any window into the current workspace |
| `v` + labels | select several windows, then `m` `p` `x` `o` `n` `f` act on all of them |
| `⇥` / `⇧⇥`, then `⏎` | walk the most recently used windows, focus the chosen one |
| `/` | find a window by app or title, `⏎` focuses it |
| `space` + key | focus an app, or launch it if it is not running |
| `y` + name / `⇧y` | restore a scene / save the current arrangement as a scene |
| `d` | tidy: send every window to its `on-window-detected` workspace |
| `u` | undo the last move, send, swap, resize, scene or tidy |
| `:` | run a command on the active manager |
| in any typed input | `⌘A` select all, `⌘V` paste, `⌥⌫` delete word, `⌘⌫` clear |
| `esc` or `⏎` | close (`esc` first clears a selection) |

A workspace name commits as soon as it is unambiguous (`w` `z`); otherwise press `⏎` (`w` `i` `⏎` versus `w` `i` `1`).

Undo reverses what it can observe: windows that changed workspace, workspaces that changed monitor,
layout toggles, moves, swaps and resizes. Closing a window and `join-with` cannot be undone.

## Browser tabs

![Sample Ardia and Helium tabs filtered by browser](../../docs/browser-tabs.png)

Press `⇧B` or click **Browser tabs** to search running Ardia, Helium, Safari,
Chrome, Brave, Edge, Vivaldi, Arc and Chromium windows. Each card identifies its
browser, including cards in **Recently used**. Choose **Ardia**, **Helium** or
**All browsers** above the grid, or type a browser name, page title or URL.
Move with the arrow keys, press `⏎` to open a tab or `⌘W` to close it. Use `⌘R`
to refresh. Each press of `esc` clears the search, clears the browser filter,
then returns to workspaces.
The overlay opens in workspace mode unless you use the dedicated command, `aerospace-companion browser`,
which opens straight into browser mode (and closes it when pressed again). Bind it separately:

```toml
alt-shift-enter = 'exec-and-forget ~/.local/bin/aerospace-companion browser'
```

- Tabs you used recently are listed first, most recent first. Browsers do not report this, so the app
  observes it: it notes which tab is active in the front browser window, and when a window's active tab
  changes, on every overlay open and every 30 seconds while a browser is the front app. Tabs it has not seen in use yet
  follow in the browser's own order.
- macOS asks for **Automation** permission separately for each browser the first time it is read.
- Tab actions use the running browser’s bundle identifier and window. With stable tab IDs,
  the companion follows a reordered tab and rejects actions on a tab that has closed.
  Ardia uses its own tab focus command to raise the correct window.
- Browsers only draw the active tab of each window, so a tab has a preview only if it was the active tab
  at some point while the overlay was open. Previews are kept in memory only. Other tabs show the site name.
  Recent use and previews are tracked separately for the same URL in different browsers.

Ardia (`com.ardia.browser`) and Helium (`net.imput.helium`) work by default. Local builds
with different IDs are also recognized by the installed app names Ardia and Helium.
For another build, add its bundle ID or app name to `config.json`. Use `ardia` for
Ardia’s scripting commands, `chromium` or `safari` for compatible browsers, and `off`
to skip a browser. Bundle IDs take precedence over names.

```json
{
  "browsers": {
    "com.example.ardia-beta": "ardia",
    "Helium Nightly": "chromium"
  }
}
```

## Lemon widget

If a `lemon-money` command is on your path, a panel shows this month's lemon.io earnings from
`lemon-money --json`: made, upcoming and total, anything done but not logged yet (highlighted), and the
upcoming interviews. The command takes a couple of seconds, so the panel shows the last known numbers
immediately and refreshes in the background when they are older than 4 hours. Right-click the panel and
choose Refresh to update now. `"lemon": false` in `config.json` hides it.

Upcoming interviews with a Google Meet link (the `meet` field of the JSON) are clickable and open the
call in your default browser. Set `"lemonAuthUser": "you@example.com"` to open it with that Google account.

## Mail widget

If Spark Desktop is installed, a Mail panel shows the unread inbox count per category and the latest
unread messages (recent mail from people first, then newest first). Click it to go to Spark. Spark has no API, so this reads its local
database read-only (`~/Library/Application Support/Spark Mail/core-data/messages.sqlite`); a Spark update
could change that format, in which case the panel disappears. In `config.json`, `"mail": false` turns it
off and `"mailIgnore": ["someone@example.com"]` leaves out whole accounts by their address.

## Unread badges

Windows show their app's Dock badge. This reads the Dock through the **Accessibility** permission,
requested at startup. It is optional; without it badges are simply not shown.

## Apps and custom commands

`~/.config/aerospace-companion/config.json` is re-read every time the overlay opens:

```json
{
  "apps": [
    { "key": "g", "name": "ChatGPT" },
    { "key": "c", "name": "Code - Insiders", "bundleId": "com.microsoft.VSCodeInsiders" }
  ],
  "commands": [
    { "title": "Toggle Iran", "key": "i", "shell": "cd ~/.bin && ./toggle-iran.sh" },
    { "title": "Stack everything", "key": "shift-a", "aerospace": "layout accordion", "close": false }
  ]
}
```

- `apps`: `name` is the app name as AeroSpace shows it. `space` + `key` focuses its most recently used
  window, or launches it. Optional `bundleId` and `args` (passed on launch).
- `commands`: either `shell` (run with bash; closes the overlay unless `"close": false`) or `aerospace`.
  The existing `aerospace` field routes to the active manager. Shell commands still run verbatim.
  `key` accepts forms like `i`, `shift-i`, `cmd-k`, and overrides a built-in key if they collide.

## Tidy windows

The `D` shortcut reads the active manager’s config path. AeroSpace TOML and Airframe JSON5
both support assignments by `app-id` or `app-name-regex-substring`. Tidy ignores rules with
unrecognized conditions. It sends workspace moves directly and never runs scripts from a rule.

## Mouse

- Click a workspace to go there, click a window to focus it.
- `⌘`-click windows to select several; dragging one of them moves them all.
- `⌥`-click a workspace to send the focused window there.
- Drag a window onto a workspace to move it.
- Right-click a window to move it to another Airframe desk. Right-click a workspace for layout and display actions.

Built-in commands live in `Sources/AerospaceCompanion/Commands.swift`; edit `Catalog` to change their keys.
