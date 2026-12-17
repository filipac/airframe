# Scrolling workspaces

Airframe applies a strip to one workspace on one desk. A vertical stack is one column. The focused window stays a real macOS window. Moving between columns keeps the ordinary tile tree available for switching back.

## What to try first

1. Open a browser stack, an editor and a terminal on Home · C. Choose **Scrolling** and **Up to 2 columns** in Companion.
2. Focus the editor and use **Center on focus**. Click the preview at an edge to focus that column, or use **⌥H/L**. **⌥J/K** stays inside the stack.
3. Try **Cycle width**, then **Full width** twice. The original size returns. **Automatic width** puts this column back on the equal split.
4. Choose **Up to 3 columns** with centering off. Close the terminal. The browsers and editor each take half the screen. Work · C keeps its own layout.

## Feature comparison and decisions

The [interactive example](https://chainyourmac.com/#demo) is a useful starting point. The [release notes](https://chainyourmac.com/changelog) cover additional controls. This inventory separates the documented interactions from the decisions for Airframe.

| Area | Reference | Airframe direction |
| --- | --- | --- |
| Focus and placement | [Moving along the strip](https://chainyourmac.com/docs/navigating-the-strip) | Keep the current HJKL keys, wrap policy and insertion after focus. Offer centered, overflow-only and ordinary positioning. One-shot centering should release on the next horizontal focus change. |
| Width | [Width presets](https://chainyourmac.com/docs/column-widths) | Keep the maximum-column picker and automatic fill. Offer fixed fractions separately. Full width must restore an exact manual width or resume automatic sizing. |
| Stacking | [Stack controls](https://chainyourmac.com/docs/stacks-and-tabs) | Keep vertical tiles and accordions. Move a single leaf into its neighbor or pop it back out. Swapping a whole column should keep its members and their most recent focus together. |
| Tabs | [Grouped windows](https://chainyourmac.com/docs/stacks-and-tabs) | Click a tab to switch apps inside a column or use ⌥J/K. Toggle the strip to recover the original stack. Preserve ordinary macOS app tabs and avoid stealing shortcuts from the popup terminal. |
| Position and pins | [Pinning](https://chainyourmac.com/docs/pinning-and-floating) | Pin a reference at either edge. Choose whether ⌥H/L and Option + horizontal wheel cycle through it or skip it. Keep floating windows independent. |
| Overview | [Keyboard and pointer navigation](https://chainyourmac.com/docs/keyboard-shortcuts) | Retain the small bottom bar, add column reordering and make it possible to target a specific position without counting individual windows in stacks. |
| Focus styling | [Appearance settings](https://chainyourmac.com/docs/settings) | Make a persistent focus outline and dimming optional. Never intercept clicks on a real window. Respect reduced motion. |
| Input | [Gestures](https://chainyourmac.com/docs/navigating-the-strip) | Prioritize the keyboard and pointer over the indicator. Keep normal scrolling inside apps. Keep ⌃⌥ available for All Windows and ⌥-drag for grouping. Do not change macOS gestures. |
| Displays | [Multiple displays and Spaces](https://chainyourmac.com/docs/multiple-displays-and-spaces) | Preserve independent layouts, display assignments and state across native Space switches. Clip previews to the visible frame so a neighboring display remains usable. |
| Rules | [Window management](https://chainyourmac.com/docs/pinning-and-floating) | Reuse existing floating rules and dialog detection. Consider fixed app positions, top-aligned windows, unmanaged displays and respecting stubborn minimum sizes. |
| Tools | [Automation](https://chainyourmac.com/docs/automation) and [recent releases](https://chainyourmac.com/changelog) | Reuse Companion, Window Deck, the CLI and the local MCP server. Candidates include named layouts, undoable width recipes, search and an in-app shortcut sheet. |

## Build 13 preview

[Try the controls](scrolling-desks.md#try-the-build-13-controls) on one workspace. Drag a bottom-bar mark or icon to reorder a stack, choose one-time or overflow centering, and try optional fixed widths, dimming and a persistent outline. The defaults still fill the available space and keep the compact indicator. The app-specific rules and extra tools above remain ideas.

## Guardrails for a preview

- Keep application images in memory only. If Screen Recording permission is unavailable, the edge remains clickable with the app icon and name.
- Validate a click against the current window, desk, display, workspace and column. Ignore a stale preview during an intervening drag or desk change.
- Exercise odd screen widths, negative monitor origins, gaps, one more window than the maximum, and unplug/replug. Verify layout restore across both Home and Work.
- Keep the user's own desktop out of the media. Use synthetic windows and the same geometry and drawing code as the app.
