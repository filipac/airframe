# aerospace-companion

A full-screen, semi-transparent control overlay for [AeroSpace](https://github.com/nikitabobko/AeroSpace).
It shows every workspace and window per monitor, and puts every AeroSpace command one key or one click away.

The overlay is a non-activating panel: the window you were working in stays focused in AeroSpace,
so commands act on it and you can watch it move behind the overlay.

## Install

```sh
make install          # builds ~/Applications/AeroSpaceCompanion.app and links ~/.local/bin/aerospace-companion
```

Add to `~/.aerospace.toml` (pick any free shortcut), then `aerospace reload-config`:

```toml
# optional: start the background process with AeroSpace so the first open is instant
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
([issue #68](https://github.com/nikitabobko/AeroSpace/issues/68)). The overlay hides those background tabs:
a tracked window the window server is not drawing, and that AeroSpace does not mark as minimized, hidden
or native fullscreen, is dropped. A window parked on another native macOS Space looks the same and is
hidden too. Set `"hideBackgroundTabs": false` in `config.json` to list everything.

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
| `:` | run any `aerospace` command |
| in any typed input | `⌘A` select all, `⌘V` paste, `⌥⌫` delete word, `⌘⌫` clear |
| `esc` or `⏎` | close (`esc` first clears a selection) |

A workspace name commits as soon as it is unambiguous (`w` `z`); otherwise press `⏎` (`w` `i` `⏎` versus `w` `i` `1`).

Undo reverses what it can observe: windows that changed workspace, workspaces that changed monitor,
layout toggles, moves, swaps and resizes. Closing a window and `join-with` cannot be undone.

## Browser tabs

`⇧B` (or the button at the top right) switches the overlay to browser mode: every tab of every running
Safari, Helium, Chrome, Brave, Edge, Vivaldi, Arc or Chromium window. Type to filter by title or URL,
move with the arrows, `⏎` switches to the tab, `⌘W` closes it, `esc` returns to workspaces.
The overlay opens in workspace mode unless you use the dedicated command, `aerospace-companion browser`,
which opens straight into browser mode (and closes it when pressed again). Bind it separately:

```toml
alt-shift-enter = 'exec-and-forget ~/.local/bin/aerospace-companion browser'
```

- Tabs you used recently are listed first, most recent first. Browsers do not report this, so the app
  observes it: it notes which tab is active in the front browser window, and when a window's active tab
  changes, on every overlay open and every 30 seconds while a browser is the front app. Tabs it has not seen in use yet
  follow in the browser's own order.
- Needs the **Automation** permission per browser; macOS asks the first time that browser is read.
- Browsers only draw the active tab of each window, so a tab has a preview only if it was the active tab
  at some point while the overlay was open. Previews are kept in memory only. Other tabs show the site name.
- Add other Chromium or WebKit browsers in `config.json`: `"browsers": { "com.example.browser": "chromium" }`.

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
  `key` accepts forms like `i`, `shift-i`, `cmd-k`, and overrides a built-in key if they collide.

## Mouse

- Click a workspace to go there, click a window to focus it.
- `⌘`-click windows to select several; dragging one of them moves them all.
- `⌥`-click a workspace to send the focused window there.
- Drag a window onto a workspace to move it.
- Right-click a window or workspace for more.

Built-in commands live in `Sources/AerospaceCompanion/Commands.swift`; edit `Catalog` to change their keys.
