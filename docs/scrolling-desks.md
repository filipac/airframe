# Scrolling one workspace

[Watch the phone demo](0.2.3/07-scrolling-and-drag.mp4) · [Open the interactive example](scrolling-desks.html) · [Back to Airframe](../README.md)

Keep your browser stack and editor side by side. When you need a terminal, bring it into view without making either of the other columns narrower. Airframe borrows the focus-driven navigation of [ChainYourMac](https://chainyourmac.com/) and keeps your existing groups and shortcuts.

## Start with Home · C

1. On Home, open C. With the example letter bindings, press **⌥C**.
2. Open Companion with **⌥ Return**. Find **C · Tiling ▾** on the Desks row.
3. Under **This workspace · C on Home**, choose **Scrolling**. Work · C keeps its own layout.
4. Focus an editor next to a stack of browsers. Open a regular terminal window. The popup Agent Terminal stays outside the strip.
5. Press **⌥H** twice. The first press focuses the visible editor. The second brings the browsers back. Try **⌥J/K** inside the stack and **⌥L** to move right.

<a href="0.2.3/06-scrolling.png"><img alt="The Companion mode control and the two successive views of a three-column workspace" src="0.2.3/06-scrolling.png" width="370"></a>

To switch back, choose **Tiling** in **C · Scrolling ▾**. **Clear workspace override** follows the screen or desk default again. The same menu lets you set the focused display or a desk default. It appears when desks are enabled and both Airframe and Companion support screen modes.

### Keep a column in the middle

Choose **Center on focus** in the column menu. In build 13, open **Centering** first. On a two-column layout, the editor can sit in the middle with part of the previous and next columns on either side. **⌥H/L** keeps the new focus in the middle. Select the same command again to return to ordinary placement.

Only complete columns are real interactive windows. A partial column is a clickable snapshot of its most recent window. It stays inside this screen even when another monitor touches its edge. No screen image goes to disk. If Screen Recording permission is unavailable or the app cannot be captured, click the icon or label to focus it.

| Action | Key | CLI |
| --- | --- | --- |
| Center on focus | **⌥⇧.** | `airframe column center` |
| Cycle width | **⌥⇧,** | `airframe column cycle-width` |
| Full width or restore | **⌥⇧/** | `airframe column full-width` |
| Automatic width | Column menu | `airframe column reset-width` |

Full width applies to one column and keeps its stack together. The original size is still there when you toggle it off. This works independently of macOS full screen.

### Choose the visible columns

Next to **C · Scrolling**, choose **Up to 2 columns ▾**. Pick a maximum from 1 to 5. At **Up to 3 columns**, your browser fills the display. Open an editor and each takes half. Open a terminal and each takes a third. Stack two browsers and both share the same column. Close the terminal and the two remaining columns return to halves.

If there are more columns than fit, a small indicator appears at the bottom of that display. **2–3 / 5** means you’re looking at columns 2 and 3 of 5. The bright mark identifies the focused column. Click a mark to focus a column directly, click an arrow, or scroll horizontally over the indicator. A trackpad gesture advances once. Hold **⌥** to cycle columns with the horizontal wheel anywhere on that display. By default the indicator hides when everything fits, when you change to tiling, or during Group Zoom and Center Focus.

A manual resize keeps that column’s preferred width. The limit still applies. As soon as there’s enough room, Airframe reveals the next whole column, including its gap. If the next is too wide, it checks the preceding one. It won't skip a wide neighbor or shrink another column to make it fit. Choose a count to reset the widths. An app’s own minimum size may limit how narrow a window can get.

### What changes

- Each branch of the top horizontal tile split becomes one column. A vertical split or accordion at the root stays together as a single column. Use a horizontal tile split to see several columns.
- The default limit is two columns. A horizontal resize changes a column’s preferred width between 20% and 100%. Airframe remembers ordinary tile proportions separately. A resize can reveal a clipped preview in the room left over. Center on focus can show one on both sides.
- Focus moves the strip only as far as necessary. A stack can contain tiles or an accordion. Group Zoom and Center Focus temporarily cover the view. Horizontal navigation uses your normal focus bindings. Native desktop swipes still belong to macOS.
- Each desk has its own choices. A workspace rule travels with the workspace across displays. The same workspace name on another desk is independent. A new window that normally floats still floats.
- The interactive HTML example uses Airframe’s sample artwork and a simplified two-column model. It runs locally and can’t change your desktop. The video uses frames from the native layout engine and the Companion control, with simulated inputs.

### Pin a reference and keep moving

Focus a column and press **Hyper + ←** or **Hyper + →**. Repeat to unpin, or press the opposite arrow with Hyper to move the pin across. The example profile uses **⌃⌥⌘⇧** for Hyper. A Caps Lock key mapped to those four modifiers works too.

You can also open **⌥ Return → Up to 2 columns ▾ → Pinning**. Pick **Pin left** or **Pin right** on the window you want to keep. A pin occupies one slot. On a two-column display you now have one fixed column and a moving strip. The bottom indicator counts the moving columns.

Under **⌥H/L and wheel**, choose how focus moves on this desk and workspace.

| Choice | Pin on the left, editor and terminal in the strip |
| --- | --- |
| **Include pinned column** (default) | With wrap enabled, **⌥L** goes from the editor to the terminal, then the pin, then the editor. |
| **Skip pinned column** | **⌥H/L** stays in the strip. Click the pin to work there. Either direction takes you back to the last moving column. |
| **Use configuration** | Remove this workspace’s temporary selection and follow the JSON5 preference. |

**Hold ⌥ and turn the horizontal thumb wheel** over any app on a scrolling display to move one column at a time in either direction. The pointer chooses the display. Ordinary scrolling, vertical movement and other modifier combinations stay with the app. You can still scroll horizontally over the bottom indicator without a modifier.

The wheel loops by default. From build 23, uncheck **⌥ Return → Up to … columns → Scrolling preferences → Loop ⌥ scroll at ends** to stop at the first and last columns. If you skip the pin, the first and last moving columns are the limits. **⌥H/L** keeps its own boundary behavior. Set `'wrap-option-scroll': false` under `desks` to make this the default.

The menu changes take effect immediately and survive a trial restart. They leave the JSON5 file alone. For a permanent default, set `'focus-pinned'` in `desks`. A named workspace can override that value as shown below. The corresponding commands are `airframe column focus-pinned include`, `skip` and `config`.

### Tabs in a tiled workspace

From build 13, focus a group of two or more windows and press **⌥⇧'** to show its tabs. A group can contain windows from different apps. If it contains a nested group, focus a simpler group inside it or join a neighbor with **⌥⇧[** or **⌥⇧]**. The tab strip stays in the same tile when you switch between tiling and scrolling.

Open **⌥ Return → Tabs** next to **Tiling** to see the actions for the focused window. Use **⌥J/K** within the group and **⌥H/L** to move between tiles. **Restore split** returns to the previous proportions. **Move group left/right** (build 14) carries all its tabs past the next tile, while **Pop out to left/right** gives the selected tab its own tile. Leave zoom, Center Focus and fullscreen before editing the group.

| With a tab selected | Keyboard | Command |
| --- | --- | --- |
| Move the group | **⌥⇧H** or **⌥⇧L** | `airframe column move left` or `airframe column move right` |
| Pop out one tab | **Hyper + [** or **Hyper + ]** | `airframe column pop-left` or `airframe column pop-right` |

Both layouts support these actions. In scrolling mode, release the pin before moving a pinned group. A group at an edge stays together.

### Share one column between apps

Open the column menu in Companion. **Stacks and tabs** lets a browser and an editor share a column, even though they are separate apps. A stack counts once toward the limit. **Move and focus** works on entire columns.

| Action | Key or menu | Command after `airframe column` |
| --- | --- | --- |
| Join an adjacent column as a tab | **⌥⇧[** or **⌥⇧]** | `tab-left` / `tab-right` |
| Switch a stack between tabs and its previous layout | **⌥⇧'** or **Show as tabs** | `tabs` |
| Select another tab | Click its title or use **⌥J/K** | `airframe focus down` / `airframe focus up` |
| Stack with a neighbor | **Stack with left/right** | `stack-left` / `stack-right` |
| Give the current window its own column | **Hyper + [** or **Hyper + ]** | `pop-left` / `pop-right` |
| Match the heights in a vertical stack | **Equal heights** | `balance` |
| Move a whole column | **⌥⇧H/L** or **Move and focus** | `move first`, `move last` or `move 3` |
| Go to a column | **Move and focus** | `focus first`, `focus last` or `focus 3` |

When B leaves a pair of tabs, A keeps its column and the tab bar disappears. Use `join-with left` or `join-with right` to bring any window into A’s column, or hold **⌥** and drag it over A until **Join tabs** appears. A new window C becomes the second tab. If B comes straight back, the pair keeps its original order. This preference stays with A on this workspace across a trial restart. Choose **Stack with left/right** for a vertical split. **⌥⇧H/L** continues to move whole columns in scrolling mode.

Positions start at 1 and exclude the pin. The tab strip remembers the active window. Returning to the stack restores its split proportions. These controls leave browser tabs, macOS tabs and Agent Terminal sessions alone.

### Try the build 13 controls

**Move a whole stack.** Click a dot on the bottom bar to focus it. Drag the dot onto another position to move the column there. Releasing outside the marks cancels the drag. The selected tab, stack proportions and custom width travel together. Pins keep their own slots.

**Open ⌥ Return → Up to … columns ▾** on the workspace you want to change. The choices apply to this desk and workspace. They survive a trial restart. Editing one setting in the config resets just that preference to its new default.

| Menu | What happens | CLI after `airframe column` |
| --- | --- | --- |
| Centering → Center once | Centers the current column until you focus a different moving column. | `center-once` |
| Centering → Center on overflow | Centers when the focused column and its left neighbor are too wide to fit together. | `center-overflow` |
| Scrolling preferences → Show app icons in the bar | Replaces the dots with app icons. Keeps the bar available when two or more moving columns all fit. | `icons` |
| Loop ⌥ scroll at ends | Toggle whether the horizontal wheel with Option wraps to the opposite end of the strip. | `wrap-option-scroll` |
| Keep widths when windows close | With a limit of three, two automatic columns each use a third. Switch this off for the usual halves. | `fixed-widths` |
| Keep focus border visible | Leaves the outline on the focused tile after motion finishes. | `focus-border` |
| Dim inactive windows | Darkens the other visible tiles on this workspace. They remain clickable. | `dim-inactive` |
| Use configured preferences | Resets centering, automatic sizing, appearance, wheel and pin navigation. Keeps the layout, pin and manual sizes. | `reset-options` |

The width shortcut **⌥⇧,** steps through the configured percentages. Use 1 to 12 increasing values from 20 to 100. The values 33 and 67 use exact thirds. A pin can occupy up to two thirds.

## Save a default

In `~/.config/airframe/airframe.json5`, add `'screen-modes'` inside your existing `desks` block. Keep your desk names. If your first desk is Personal, use `Personal` instead of `Home` in the rule.

```json5
{
  desks: {
    enabled: true,
    names: ['Home', 'Work'],
    'follow-native-spaces': true,

    // Navigation defaults for scrolling workspaces
    'option-scroll':        true,   // Hold Option and use the horizontal wheel
    'invert-option-scroll': false,  // Reverse just this shortcut
    'wrap-option-scroll':   true,   // Build 23+. Set to false to stop at either end
    'focus-pinned':         true,   // Include pins in the cycle

    // Optional in build 13. Leave this block out on earlier builds.
    scrolling: {
      center:          'never',   // 'never', 'overflow' or 'always'
      'fixed-widths':  false,
      'width-presets': [25, 33, 50, 67, 75],
      icons:           false,
      'focus-border':  false,
      'dim-inactive':  0,         // 0–75%. The menu uses 22% when set to zero.
    },

    'screen-modes': {
      Home: {
        default: 'tiling',
        workspaces: { C: 'scrolling' },
        'focus-pinned': { C: false },  // Skip pins only on Home · C
        columns:    { C: 3 },  // Optional. Two is the default.
        // Optional. A UUID from snapshot --json also works here.
        // displays: { 'Studio Display': 'scrolling' },
      },
    },
  },
}
```

A workspace choice takes precedence over a display rule. A temporary desk default replaces temporary display choices and keeps workspace rules. **Reset all overrides on this desk** restores the whole desk’s config. Updating the configured modes for one desk clears its temporary overrides on the next successful reload. Other config edits leave them alone.

## Use the CLI

Commands target the current desk. They don’t edit the config. `try.sh` can carry temporary choices through a local restart. Use JSON5 to make them survive a new login.

```sh
# Just workspace C
./dist/airframe desk mode scrolling --workspace C
./dist/airframe desk mode scrolling --workspace C --columns 3
./dist/airframe desk mode config --workspace C

# Just one display. A one-based monitor number also works.
./dist/airframe desk mode scrolling --monitor focused
./dist/airframe desk mode tiling --monitor mouse

# Set a desk default, then return the whole desk to the config
./dist/airframe desk mode scrolling
./dist/airframe desk mode config
```

There’s no default global mode toggle. To add your own keys, put two free bindings in `mode.main.binding`. These examples target C on whichever desk is active.

```json5
'ctrl-alt-s': 'desk mode scrolling --workspace C',
'ctrl-alt-t': 'desk mode tiling --workspace C',
```

## Check the result

Run `./dist/airframe snapshot --json`. Each workspace reports `screenMode`. With an active scrolling layout, `scrollingFirst` is a zero-based column index, `scrollingVisibleCount` and `scrollingColumnCount` describe the range, and `scrollingWidths` reports width preferences. `scrollingCapacity` reports the maximum number of whole columns, even after you resize one or close some of your windows. Monitor UUIDs appear when macOS supplies them. The sample walkthrough uses three columns, so moving to the last column changes the range from 1–2 to 2–3.
