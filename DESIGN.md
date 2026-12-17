# Airframe design study

> This is the original pre-build plan. See the [README](README.md) for what ships in the current build.

A macOS tiling window manager built around the way you already use AeroSpace. The first release should let you expand **a whole group**, keep switching between groups, then return to the exact split you started with.

**Design study · 17 December 2026** · [Try Group Zoom in a browser](group-zoom.html) · [Build order](#build-order) · [Performance](#what-to-measure) · [Companion](#one-companion-two-window-managers)

The [companion](apps/companion/README.md) is the existing working Swift app. Airframe itself and dual-manager detection are planned. The preview uses fictional content and simulated windows. Open the HTML file directly. Its shortcuts work inside the page without touching the desktop.

## Monorepo

| Path | Purpose |
| --- | --- |
| [`apps/companion/`](apps/companion/) | Existing AeroSpace Companion. Build from the repository root with `make -C apps/companion build`. This leaves the installed app alone. |
| [`apps/window-manager/`](apps/window-manager/) | Reserved for the Airframe fork and its CLI. The original AeroSpace checkout stays independent. |
| `packages/AirframeProtocol/` | Planned Swift package for manager status, snapshots, events and typed IDs. Keep this independent of AppKit and the server's mutable tree. |

Keep the apps independently buildable. The companion must continue to work on a Mac with only AeroSpace installed. Preserve its executable name, app identifier, configuration location and installation paths.

The companion moved here without source edits. Its release build passed with Apple Swift 6.4.4. One existing warning in [Overlay.swift](apps/companion/Sources/AerospaceCompanion/Overlay.swift#L104) concerns reading AppKit subviews from a local function without main-actor isolation. Address that when updating the overlay.

## What it should feel like

On workspace **C**, put the two Helium windows in a vertical accordion on the left and Code Insiders on the right. Focus the second browser. The following bindings are proposals for Airframe.

| Action | Result on C |
| --- | --- |
| **⌥ \\** | Expand the left group across the usable display. Helium 2 stays on top, Helium 1 remains in the accordion. If the group uses tiles, both remain visible. |
| **⌥ J / K** | Change the active browser inside the vertical group. Keep its presentation and padding. |
| **⌥ L** | Give the editor the full area in one step. No intermediate split or Space transition. |
| **⌥ H** | Bring back the browser group with its most recently focused window. |
| **⌥ \\** again | Restore the previous split, weights and gaps. Keep focus where you left it. |
| **⌥ Enter** or **⇧ ⌥ Enter** | Open the existing companion in workspace or browser mode. Picking a window in another group takes zoom with it. |

Only the toggle needs a new binding. `alt-backslash` is unused in the inspected TOML. Check global registration before offering it. No global Escape override. Keep the existing keypad shortcuts for window fullscreen and native macOS fullscreen.

### How Group Zoom works

The [AeroSpace fullscreen command](https://nikitabobko.github.io/AeroSpace/commands#fullscreen) belongs to one window and ends on a change of tiled focus. Airframe will store a **view of one branch of the workspace tree**. The full tree remains available for navigation and restoration.

1. Start at the first tiling container with two or more inhabited children, skipping single-child wrappers. The child containing the focused window is the group. A lone editor counts just as much as a nested accordion. With no siblings, return a harmless no-op. No manual tagging.
2. Keep the zoom scope on the workspace. Resolve the active child from the focused logical window after normalization. Track the last focused leaf of each sibling. Never use a child index or native window number as durable identity.
3. Lay out the chosen subtree in the monitor's usable rectangle with its configured gaps. Ignore the outer 16∶9 width cap **during zoom only** so the editor and accordion really fill the screen. Preserve inner spacing and the 5-point accordion reveal. Keep normal 16∶9 behavior everywhere else.
4. Route existing directional focus through the original tree, including workspace wrap. Moving within a group updates its active leaf. Crossing to another group restores its last live leaf. A direct window selection always wins. Offer `airframe group-zoom toggle|on|off` and `airframe focus-group next|prev` for explicit group traversal, independent of nesting.
5. Present only the selected branch. Compute the final frame changes together, reveal incoming windows, then park outgoing siblings using the existing workspace mechanism. Never hide an entire application. Track workspace hiding and zoom suppression separately, so a hidden workspace cannot accidentally reappear. Exclude suppressed windows from mouse hit testing, keep them in the companion.

**A critical implementation detail** is that the current tile layout writes back weights as it runs. Passing a bigger rectangle straight into that routine could change the saved split. Calculate projected frames with temporary weights. Keep normal tree geometry separate from on-screen hit regions. Toggling zoom alone must leave the structural state identical, even after 100 cycles.

| While zoomed | Proposed behavior |
| --- | --- |
| A window opens, closes or moves | Apply the usual detection rules. Re-resolve the group after flattening. If the active group disappears, choose the next live sibling. Clear zoom if fewer than two groups remain. |
| A dialog, floating panel or native tab appears | Keep dialogs usable and do not switch groups for a utility panel. Rebind native tab previews to the new native ID. |
| The user resizes or edits the tree | Apply intentional edits to the underlying layout. For an edit spanning hidden groups, show the full split before editing. Never undo real changes by restoring an old tree. |
| A workspace changes or a display disconnects | Retain zoom per workspace. Recompute the display rectangle and fallback assignment. Other displays keep their current layouts. |
| Window or native fullscreen is requested | End Group Zoom before handing off to existing fullscreen semantics. On disable or clean exit, unpark every suppressed window. |

## Baseline and architecture

**Start from the local Swift fork** at `~/Code-Play/AeroSpace`, commit `e4d2649a3b64dd7c3c8baca6285a420e7af21bc5`. The installed CLI, running server and local build metadata agree. Import only the committed source and retain the MIT notice. Review local build-script differences independently. Give Airframe its own app identity, signing, CLI, settings, login item and per-user socket.

Stay with the pinned Swift 6.4.2 toolchain, SwiftPM and Xcode. Use AppKit for hotkeys, display integration and nonactivating panels, SwiftUI for settings and the layout inspector. Keep the existing per-app Accessibility threads. Separate pure layout calculations from macOS effects so we can replay inputs without moving real windows. A Rust or C core would still need the same cross-process Accessibility calls. Consider a narrower port only if profiling identifies a CPU-bound routine.

### Source map for the first implementation

Paths below are relative to the local AeroSpace checkout. Proposed changes belong in Airframe.

| Existing source | Observation and next change |
| --- | --- |
| `Sources/AppBundle/config/Config.swift` and `parseConfig.swift` | Missing `config-version` means v1. Persistent workspaces are inferred from bindings and assignments. Keep both fork-specific aspect keys and this behavior. |
| `Sources/AppBundle/command/impl/{Fullscreen,Focus,JoinWith}Command.swift` | Fullscreen sets a window flag. Directional focus walks ancestors. Reuse that traversal with a group boundary and a remembered child. |
| `Sources/AppBundle/tree/{Workspace,TreeNode,normalizeContainers}.swift` | Normalization removes single-child containers. Re-resolve the zoom target after each change. Extend the existing frozen-tree model for structural comparisons. |
| `Sources/AppBundle/layout/layoutRecursive.swift` and `tree/MacWindow.swift` | Separate frame calculation from weight updates, corner parking and mouse geometry. Keep the existing multi-display sizing workaround. |
| `Sources/AppBundle/server.swift` and `layout/refresh.swift` | Ordinary socket reads enter a light session that can relayout all visible workspaces, revisit hidden ones and schedule a full refresh. Give pure reads a side-effect-free path. |
| `Sources/AppBundle/tree/MacApp.swift` and `util/accessibility.swift` | Existing jobs cancel superseded writes. Skip unchanged frames too. Keep the size → position → size sequence for real changes where apps require it. |
| `Sources/Common/cmdArgs`, `Sources/Cli`, `grammar`, `docs` | Extend the shared parser, server dispatch, help, completion and manuals together. Existing commands keep their formats, environment and exit behavior. |

### Compatibility contract

Use the existing `~/.aerospace.toml` as a read-only base. Load Airframe additions from an optional `~/.config/airframe/airframe.toml`. Merge bindings by mode and key, flag collisions before activation, and retain the last valid configuration on reload failure. Keep `config --config-path` pointing to the base for existing tools. Expose both paths and effective rules through a new inspector.

- The inspected base contains **143 main bindings, 15 service bindings, 17 monitor assignments and 15 detection rules**. Preserve startup on Z, QWERTY keypad bindings, service joins, wrapping, swaps, command arrays, both normalizations, external commands and per-monitor gap precedence.
- Reproduce `single-window-aspect-ratio = '16 9'` and `apply-aspect-to-accordion = 'all'`. Test the horizontal C workspace, a lone editor, a full accordion and a mixed tree. The snapshot showed four connected displays, 35 workspaces and 16 managed windows. Include laptop-only, portable display, Sidecar and TV fallback cases.
- Keep `AEROSPACE_*` command context, JSON field types, custom format strings, stdout, stderr and exit codes. Offer a scoped compatibility executable for scripts. Leave the installed AeroSpace binary and socket intact. No global PATH replacement.
- Add `airframe doctor` to validate the effective mapping without running startup actions or shell hooks. Report missing executables separately. The current keypad and companion commands reference `~/.bin/toggle-iran.sh` and `~/.bin/toggle-warp-monitor.sh`. Both files were absent at inspection. Preserve their commands and report the existing issue.

## One companion, two window managers

Extend [the companion](apps/companion/Sources/AerospaceCompanion/) in place. Keep its app identity, settings, pins, scenes, previews, widgets and browser support. Both managers can invoke the same `toggle` and `browser` commands. Show the current manager beside workspace C. Display group outlines, zoom state and group controls only when supported.

**Detection belongs in the long-lived daemon.** In `Sources/AerospaceCompanion/Aerospace.swift`, replace the cached binary choice with a provider for snapshots, commands, subscriptions and capabilities. Let `Store.swift`, `Support.swift`, `Overlay.swift` and the standalone scene command in `main.swift` share it. The current resolver prefers `/opt/homebrew/bin/aerospace` over PATH. An alias cannot reliably change it.

Probe independently with bounded timeouts. Airframe should return a versioned status with role, capabilities and an instance ID. For AeroSpace, require a server-backed read such as `list-modes --current` to succeed with a valid result. Its CLI can return success for `--version` with no server, and handles `true` locally. Treat observer, disabled and unreachable states separately.

| Result | Companion behavior |
| --- | --- |
| Only AeroSpace manages windows | Use the current CLI, format fallback and `subscribe focus-changed` stream. Hide Airframe-only actions. |
| Only Airframe manages windows | Use the native snapshot and event stream. Enable group actions. Keep common commands and browser mode working. |
| AeroSpace active, Airframe observing | Stay on AeroSpace. An observer never receives writes. |
| Both claim ownership | Show the conflict and pause mutations until a single manager owns the desktop. Never broadcast a command. Airframe should normally refuse to activate in this state. |
| Neither responds | Keep the overlay available with a disconnected state and retry. Never start a manager or replay an old command implicitly. |

Watch launches, terminations and subscription disconnects. Recheck on overlay open and after a failed read. Bind each action or batch to one manager instance. On change, cancel old subscriptions and polling, discard late responses, clear session-specific selections, recent IDs and undo, then fetch a fresh snapshot. Keep saved scenes, but re-match by app and title across sessions and surface ambiguous matches. Never reuse IDs across managers or retry an uncertain write on the other one.

The logical `window-id` targets commands. `window-id-native` targets macOS previews and tab matching. Keep the existing fallback for older AeroSpace versions. Replace the companion's on-screen heuristic with an explicit suppression reason on Airframe, so a zoomed-out sibling is still selectable.

**Ctrl+Alt+Space** has a separate dependency. `~/Code-Play/aerospace-workspace-switcher/Sources/WorkspaceSwitcherCore/AeroSpaceCLI.swift` also prefers an absolute CLI path. Add the same selection behavior there or pass an explicit manager path from the invoking process. Test its four list queries, tab-delimited output and workspace action.

## What to measure

The companion's `Aero.fetch()` starts seven parallel CLI processes. `Overlay.swift` waits for that snapshot before presenting, then polls every 1.5 seconds while open. The local server routes most commands through the same refresh machinery. `ListWindowsCommand.swift` also resolves requested titles one window at a time.

| Local read-only probe on macOS 27.0.1, arm64 | Elapsed time |
| --- | --- |
| Seven concurrent queries as in `Aero.fetch()`, one warm-up then 12 batches at 1.5-second intervals | Median **353 ms**, range 318–419 ms |
| Four additional alternating pairs, same batch with and without the all-windows title field | Median **347 ms with**, **315 ms without** |
| Two individual `list-modes --current` queries | 97–103 ms |

These are wall times from a Python subprocess harness through output parsing. They exclude the companion UI and do not isolate the cost of AX, process startup or scheduling. The smaller query still took most of the time. Reproduce in a signed release build before promising a speedup.

1. Serve one immutable, revisioned `airframe snapshot --json` over the existing style of Unix transport. Publish changes for focus, layout, windows, monitors, mode and group zoom. An instance change or revision gap requires a fresh snapshot. Reuse the last verified state for first paint, then fill titles, badges and previews asynchronously. Keep legacy reads fresh where required.
2. Instrument input, model commit, AX enqueue/completion, observed focus and first paint using the existing signposts. Coalesce redundant notifications, mark affected workspaces, and skip confirmed identical writes. Invalidate on external resize, failed write, native tab swap and display changes. Reconcile fully on wake, missed events and inconsistent state. A stalled app must not delay an unrelated group.
3. Compare equal release workloads on one and four displays. Record p50/p95 over 200 warm operations, cold opens separately, plus five-minute idle CPU, wakeups, memory and AX counts. Compare existing focus, workspace switches and companion openings against the fork. Measure Group Zoom separately.

**Provisional release targets** are p95 under 20 ms for a warm snapshot, 80 ms to first useful companion paint and 100 ms to observed group focus with stable frames on responsive apps. Require zero layout writes for snapshot reads, zero unnecessary writes to other displays, no idle regression and no lost windows. These are goals to validate.

## What comes after Group Zoom

| Priority | Feature | What changes for the user |
| --- | --- | --- |
| Next | **Group map** | The companion shows a tiny, live drawing of the actual split. Select a branch to zoom, move or swap it as a unit. Offer a brief nonactivating indicator such as “C · Browsers · 1 of 2” with Reduce Motion and an off switch. |
| Next | **Layout undo and named layouts** | Extend the companion's workspace scenes and command undo to include nested groups, ratios, orientation and focus. Preview a restore, flag unmatched windows and undo a join or flatten without reopening closed apps. |
| Next | **Rule inspector** | Select a window to see which TOML rule, monitor fallback, gap and aspect constraint determined its placement. Preview a change before reloading. |
| Later | **Display profiles** | Remember the workspace arrangement for desk, laptop and portable setups. Preview the changes on reconnect. Keep explicit monitor assignments authoritative. |
| Experiment | **Native Spaces and sticky utilities** | Try a floating reference window across native Spaces or moving an entire group to a native Space. Keep virtual workspaces as the default. |

### Where SIP matters

This Mac reports SIP disabled. Group Zoom, the inspector and the companion can use the existing window-management path. The fork already uses the private `_AXUIElementGetWindow` bridge for native IDs alongside [Apple Accessibility](https://developer.apple.com/documentation/applicationservices/axuielement). Isolate that dependency and test it separately.

[yabai's manual](https://github.com/asmvik/yabai/blob/master/doc/yabai.asciidoc) describes window zoom operations. Its [scripting addition notes](https://github.com/asmvik/yabai/wiki/Disabling-System-Integrity-Protection) explain the additional privileges behind native Space management, window layering and sticky windows. Keep any such integration optional, off by default and isolated behind capability checks for the exact macOS build. SIP being off does not establish compatibility. If the helper is unavailable, disable only those actions. No privileged component in the first release.

## Build order

- [ ] **1 · Establish parity.** Import the pinned source with attribution, isolate app and socket identities, run the Swift tests and create sanitized fixtures. Compare the real TOML locally without copying it or window titles into the repo.
- [ ] **2 · Make observation safe.** Add a no-effects mode that cannot register shortcuts, write AX state, change login items or run commands. Bypass the debug path that toggles the release server and the startup path that runs hooks. Replay recorded layouts offline.
- [ ] **3 · Add manager discovery.** Implement status and the companion provider, including scene commands, focus subscriptions and the separate switcher. Test the five states above, delayed responses, restarts and overlapping window IDs.
- [ ] **4 · Build Group Zoom.** Start with C in the pure layout tests. Cover accordion and tiles, a singleton editor, uneven widths, nested groups, wrap, explicit window focus and 100 zoom cycles. Add the CLI commands and binding opt-in.
- [ ] **5 · Connect real windows.** Test parking, keyboard and mouse focus, native tabs, dialogs, minimization, app termination, lock/wake and display removal. Verify normal fullscreen, physical geometry and companion previews after every exit path.
- [ ] **6 · Optimize from traces.** Add atomic snapshots, event-driven companion refresh and measured layout invalidation. Run the performance comparisons and retain a full reconciliation fallback.
- [ ] **7 · Trial and roll back.** Run `./swift-test.sh` and the fork's adapted `./test.sh` in the new checkout. Test signed builds and the companion with each manager. Save a scene and record the original layout before an explicit handoff. Keep login unchanged until the trial succeeds.

For rollback, release Airframe's hotkeys, restore parked windows, quit Airframe cleanly and reopen the original AeroSpace. Verify the companion reconnects. Restore workspace assignments from the saved scene and check C manually. The current companion scene format cannot reconstruct nested splits or ratios. Do not promise exact cross-manager restoration until structural export and import pass a round trip.
