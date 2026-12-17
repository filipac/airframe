# Scrolling desks

**Proposal for a future build.** Keep Home and Work tiled. Add a desk called Studio, choose **Screen mode → Scrolling**, and try it on one display or all four. The existing ⌥ H/J/K/L bindings navigate within Studio. macOS keeps its own desktop gestures for switching linked desks across displays. Moving through columns on Studio changes only the display you’re using.

On **Studio · Z**, put two browsers in an accordion beside an editor. Open a terminal from the editor. It gets a new column on the right, with both previous widths intact. On a display that fits two columns, the star marks focus.

```text
Before       [  Browsers ][ *Editor   ]
Open         [  Editor   ][ *Terminal ]
⌥ H          [ *Editor   ][  Terminal ]
⌥ H again    [ *Browsers ][  Editor   ]
```

The first move left only changes focus. The second brings the browsers back. Switching to Work and returning restores that view.

## What to borrow

[ChainYourMac](https://chainyourmac.com/) documents independent strips per display and Space, focus-driven scrolling, adjustable widths, stacks, tabs and pinned columns. Its [setup guide](https://chainyourmac.com/setup) recommends separate Spaces and warns about conflicting swipes and windows crossing into adjacent displays. Airframe should keep [shared Spaces](https://support.apple.com/guide/mac-help/change-desktop-dock-settings-mchlp1119/mac) for synchronized desk changes. Use whole columns and keyboard navigation. Leave all trackpad gestures to macOS and the focused app. The trade-off is occasional unused space at an edge.

## Add a desk

**Available today.** With desks enabled, add `'Studio'` to `desks.names` in JSON5. An unlinked desk works on the current desktop. For native swipes, enable `follow-native-spaces`, use the **+** in [Mission Control](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac) if a third desktop is needed, open it and check **Airframe → Desk → Link Current Space to Desk → Studio**. Verify with `./dist/airframe desk list --json`. Normal launches with the default config path persist explicit links. Trial links last for the process.

**Proposed UI.** In Companion, **Add desk** asks for a name and a screen mode, then offers to link an existing ordinary desktop. Show the previous link before rebinding. Allow per-display overrides. Preserve comments when editing the config and show the effective mode in the reload HUD.

**Future JSON5 only.** The current parser rejects `screen-modes`. Omitted desks keep the existing layout. Match display overrides by UUID, with a friendly name in the picker.

```json5
{
  desks: {
    enabled: true,
    names: ['Home', 'Work', 'Studio'],
    'follow-native-spaces': true,
    'screen-modes': {
      Studio: {
        default: 'scrolling',
        // Optional exception for a presentation screen.
        displays: { '<display-uuid>': 'tiling' },
      },
    },
  },
}
```

## Controls

Keep the existing `focus left`, `focus down`, `focus up` and `focus right` commands and keybindings. Moving focus scrolls just enough to reveal the new selection. No new gesture recognizer or shortcut layer is needed.

| Action | Proposed behavior |
| --- | --- |
| ⌥ H / L | Navigate within a nested horizontal split first, then reveal the adjacent column’s most recent window. At the ends, honor existing focus boundary, wrap and monitor rules. Never change desks implicitly. |
| ⌥ J / K | Navigate the stack or accordion within a column. Preserve nested splits. |
| ⌥ [ / ] and Group Zoom | Navigate columns directly. Zoom temporarily fills the display with one column. Center Focus takes priority. Restore the previous view on exit, revealing the new focus if needed. |
| Horizontal resize | Adjust only that column. Offer ⅓, ½, ⅔ and full width presets. Vertical resize keeps adjusting the inner split. |
| Option-drag | Drag from anywhere in a tile. Drop inside a visible column to join it, or on a divider or outer edge to create a column. Preview the result. Cancel on Escape, desk change or stale target. Respect `option-drag-groups`. |
| Window Deck / Companion | Include offscreen columns in the workspace list. Choosing a window reveals it. Keep ⌥⌘ and ⌃⌥ free for Deck. |

## Implementation path

1. **Model the viewport in Swift.** Keep one [workspace](../apps/window-manager/Sources/AppBundle/tree/Workspace.swift) tree per desk and workspace. Store preferred column fractions there, plus the first visible column per display UUID. Derive order from the first horizontal tile split. Treat a vertical root or root accordion as one column. [GroupScope](../apps/window-manager/Sources/AppBundle/tree/GroupScope.swift) can descend into a lone stack, so retain the column boundary through normalization. Insert new tiled windows beside the focused column after applying window rules. Background arrivals keep focus and scroll position. Move layout state with `move-workspace`. Recompute frames on the destination display.
2. **Project visible columns.** A pure planner takes usable bounds, gaps, minimum sizes and focus. Choose the smallest shift that reveals the target. For a 1,600-point area and a 12-point gap, two half-width columns get 794 points each. Extend [WorkspaceProjection](../apps/window-manager/Sources/AppBundle/tree/CenterFocus.swift) and [refresh](../apps/window-manager/Sources/AppBundle/layout/refresh.swift) to reveal visible branches and park the rest. Bypass outer [tile redistribution](../apps/window-manager/Sources/AppBundle/layout/layoutRecursive.swift) and preserve ordinary split weights. Keep floating dialogs and Agent Terminal independent.
3. **Prove safe motion.** Use existing Accessibility frame writes, effects and Reduce Motion. Animate only within the display. Never interpolate from a parking corner. Cancel stale writes during native slides and wait for [desk confirmation](../apps/window-manager/Sources/AppBundle/desks/DeskActions.swift). Skip unchanged frames. Test parking on every monitor edge before enabling scrolling there. If a window refuses to fit or parking spills, restore ordinary tiling on that display and explain why. No new privileged helper or screen capture is planned.
4. **Expose state, then polish.** Add optional mode, column and viewport fields to [desktop snapshots](../packages/AirframeProtocol/Sources/AirframeProtocol/State.swift). Keep [MCP](../apps/mcp-server/README.md) read-only by default, titles opt-in and mutations revision-checked. Keep previews local and scoped to the selected desk. Start with session-only strip state. Later evaluate an icon strip, pinning and restart recovery.

## Acceptance checks

- Use only ⌥ H/J/K/L to traverse a long strip and its stacked windows. Check that the viewport stays still while the destination is visible and other displays stay put.
- Open, resize, reorder, stack and close columns. Verify exact widths, deterministic successor focus and unchanged tile ratios after toggling modes.
- Switch Studio → Work → Studio with the same workspace names on both. Check independent anchors on four displays, no writes during the native slide and no second animation afterward.
- Test side-by-side and stacked displays, negative origins, mixed scaling, disconnect/reconnect, rapid reversals, fullscreen and minimum-size apps. Confirm no parked window appears on a neighbor.
- Verify idle refreshes issue zero frame writes, stale MCP actions fail, and a rejected config reload preserves the previous mode and all windows.
