# Airframe window manager

[Trial and keyboard guide](../../README.md) · [Configuration](docs/config-examples/airframe.json5) · [Design study](../../DESIGN.md) · [License](LICENSE.txt)

Airframe is a macOS application and CLI derived from AeroSpace. The starting revision was `e4d2649a3b64dd7c3c8baca6285a420e7af21bc5` on the local `local/aspect-and-tabs` branch. This preserves the custom single-window aspect ratio, accordion behavior and native tab handling. The checkout builds independently of the original project.

## Build and inspect

Build the whole signed application from the [monorepo root](../../) with `make build`. The app, CLI, companion and MCP server share the output directory. For a manager-only development build here, run `./build-release.sh`. The default output is `.release/`. The standalone build omits the optional helper executables.

```sh
swiftly run swift test --disable-automatic-resolution
.release/airframe doctor --config-path "$PWD/docs/config-examples/airframe.json5"
.release/airframe move-workspace --help
```

The manager works with Accessibility permission. Use `--observe` for the display inventory and a read-only socket without acquiring windows or shortcuts. The observer publishes no window titles or workspace data. The `--trial` mode manages windows. It skips startup hooks, login-item changes and permanent desk-link changes.

## Finding a behavior

| Area | Source |
| --- | --- |
| Startup workspace and initial window placement | [StartupPlacement](Sources/AppBundle/desks/StartupPlacement.swift) |
| Group selection, zoom and centering | [GroupScope](Sources/AppBundle/tree/GroupScope.swift), [CenterFocus](Sources/AppBundle/tree/CenterFocus.swift) |
| Move a whole layout to an empty workspace | [MoveWorkspaceCommand](Sources/AppBundle/command/impl/MoveWorkspaceCommand.swift) |
| Tiling, floating frames and transitions | [Layout](Sources/AppBundle/layout/layoutRecursive.swift), [Effects](Sources/AppBundle/AirframeEffects.swift), [App queues](Sources/AppBundle/tree/MacApp.swift) |
| Per-desk trees and native desktop checks | [Desks](Sources/AppBundle/desks/) |
| Window Deck and app review | [Switcher](Sources/AppBundle/switcher/) |
| Configuration, validation and reload | [Config](Sources/AppBundle/config/) |
| CLI parsing, dispatch and clients | [Command parsers](Sources/Common/cmdArgs/), [Server](Sources/AppBundle/server.swift), [AirframeProtocol](../../packages/AirframeProtocol/) |

A group is a projection of the underlying tiling tree. Zoom and Center Focus preserve the rest of the layout. Whole-workspace moves reparent the existing containers in one main-actor operation. Desk transfers move a single window into a different tree and keep the workspace name.

The local socket lives under `~/Library/Caches/dev.pacurar.airframe/`. Clients can use `status`, `snapshot` and `subscribe state-changed` to avoid polling. A control request may include the current launch UUID and revision to reject a stale selection.

## Integration checks

At the repository root, `make test` runs the offline suites. `python3 scripts/check-observer.py --isolated` verifies a separate observer socket and read-only behavior.

`scripts/test-live.py` is an opt-in desktop test. Run it only on an idle, disposable desktop with both managers inactive. It creates three real AppKit windows and applies layouts to that process. An isolated socket cannot prevent another window manager from adopting the fixture windows. The script checks for a running manager before creating any fixtures.
