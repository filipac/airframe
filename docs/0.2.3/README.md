# Airframe 0.2.3

[Watch the 32-second phone tour](00-airframe-0.2.3.mp4) · [Watch the seven-second desktop drag](05-option-drag.mp4) · [Run the trial](../../README.md#run-the-trial)

## Try the latest build

[Watch scrolling and the short drag](07-scrolling-and-drag.mp4) · [Try the interactive example](../scrolling-desks.html) · [CLI and config](../scrolling-desks.md)

| Time | Try this |
| --- | --- |
| [00:00 · Scrolling](06-scrolling.png) | On C, open **⌥ Return**. Click **C · Tiling ▾** on the Desks row. Under **This workspace**, choose **Scrolling**. Press **⌥L** twice to reveal the terminal. **⌥H** returns. **⌥J/K** navigates the stack. |
| [00:14 · Short drag](08-short-drag.png) | Start in the front browser in a stack. Drag with **⌥** about 96 points right, still inside your own group. Drop when **New column** appears. |
| [Up to three columns](09-visible-columns.png) | Choose **Up to 3 columns**. Two columns split the screen equally. Open a third for thirds. A stack counts once. |
| [Bottom indicator](10-column-indicator.png) | Scroll horizontally over the bar, click a dot or use **⌥H/L** to focus a neighbor. Shrinking a column reveals another when it fits, up to your limit. |
| [Pin and scroll](12-pin-and-scroll.png) | Choose **Pin left** from the column menu. Select **Skip pinned column** under **⌥H/L and wheel**. Hold **⌥** and turn the horizontal thumb wheel anywhere on that display. |
| [Window tabs](13-window-tabs.png) | In a stack, press **⌥⇧'**. Click the tab titles or use **⌥J/K**. Toggle tabs off to return to your original split. |
| [Pop out](14-pop-out.png) | Use **Stacks and tabs** to pop out to the left or right. Press **⌥⇧[** or **⌥⇧]** to join an adjacent column as a tab. |
| [Center a column](11-center-a-column.png) | In the column menu, try **Center on focus**, **Cycle width** and **Full width**. Click a side preview to bring that column into focus. |

Both Window Deck shortcuts open under the pointer. Companion covers the Agent Terminal tabs. With [Herdr’s clear binding](../../README.md#clear-just-one-herdr-pane), **⌘K** clears just the active pane in a new popup tab.

**Restart safely.** Run `./scripts/try.sh`. It validates the saved layout before quitting and restores surviving windows. The [login item](../../README.md#launch-at-sign-in) uses the installed app.

## Build 14 · Move one tab or the group

Start in **Tiling** with a browser stack on the left and an editor on the right. **Hyper** means **⌃⌥⌘⇧**. The shortcuts in the sample profile also work with Caps Lock mapped to Hyper.

| Example | Try this |
| --- | --- |
| [Tabs in Tiling](18-tiled-tabs.png) | Focus a browser. Use **⌥⇧'** (apostrophe) or **⌥ Return → Tabs → Show as tabs**. Press **⌥J/K** to select a tab. Repeat **⌥⇧'** to restore the split. |
| [Move one or both](19-move-or-pop.png) | **⌥⇧H/L** moves all the tabs together. **Hyper + [** or **Hyper + ]** pops only the selected tab out to the left or right. Use **⌥⇧[** or **⌥⇧]** to add it back. |

In **Scrolling**, pin the focused column with **Hyper + ←** or **Hyper + →**. Press the same shortcut again to release it before moving the group.

## Build 13 preview

Open **⌥ Return → Up to … columns ▾** in a scrolling workspace. These cards use sample windows, the Airframe layout engine and the native indicator with example icons.

| Preview | Try this |
| --- | --- |
| [Move the whole stack](15-move-a-column.png) | Under **Scrolling preferences**, choose **Show app icons in the bar**. Drag an icon onto another to move a whole column. Releasing outside the marks cancels. Dots work too. |
| [Center when needed](16-center-when-needed.png) | Pick **Centering → Center on overflow**. Widen your middle column so its left neighbor no longer fits. Shrink the column to undo the centering. |
| [Keep room for a third](17-fixed-widths.png) | With a maximum of three, close one column. The others take half each. Turn on **Keep widths when windows close** to keep their original thirds instead. |

[Interactive guide](../scrolling-desks.html) · [Configuration and commands](../scrolling-desks.md#try-the-build-13-controls)

## Original 32-second tour

The examples use Airframe’s layout engine and native views with sample windows, a mock shell and simulated input. The Companion example holds the switch response so you can see which windows appear during the slide.

| Time | Try this |
| --- | --- |
| [00:00 · Third column](01-new-column.png) | Hold **⌥** and drag inside a stacked browser. Wait for **New column** at the right edge, then release the mouse. Try the divider to insert it in the middle. **Esc** cancels. Set `'option-drag-anywhere': false` for the title bar only. |
| [00:09 · Hover preview](02-hover-preview.png) | Hold **⌃ ⌥** for All Windows or **⌥ ⌘** for this workspace. Pause over a window for 450 ms. Move away to collapse it or hold **Space** for the larger peek. Thumbnails need Screen Recording access. Set `'hover-preview-ms': 0` under `switcher` for Space only. |
| [00:16 · Desk switching](03-companion-desks.png) | Open Companion with **⌥ Return**. Click **Work** or press **⌃ ]**. Known windows can appear before macOS lands on the desktop. Actions wait for confirmation. A first visit may need a moment to load. |
| [00:25 · Terminal border](04-terminal-border.png) | Press **⌥ Backtick**. The outline uses your focus color. Under `agent-terminal`, adjust `'border-width'` (0–6 points) and `'shadow-opacity'` (0–100 percent). Set either to zero to switch it off. |

<a href="01-new-column.png"><img alt="Dragging a stacked browser to the right edge to create a third column" src="01-new-column.png" width="48%"></a>
<a href="02-hover-preview.png"><img alt="Window Deck with an expanded Safari preview and unread badge" src="02-hover-preview.png" width="48%"></a>
<a href="03-companion-desks.png"><img alt="Companion showing Work windows before the switch completes" src="03-companion-desks.png" width="48%"></a>
<a href="04-terminal-border.png"><img alt="Agent Terminal with a four-point sea-glass border and soft shadow" src="04-terminal-border.png" width="48%"></a>

[Previous walkthrough](../0.2.2/README.md) · [Scrolling desks](../scrolling-desks.md)
