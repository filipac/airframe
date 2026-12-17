# Airframe 0.2.2

[Watch the 45-second tour](00-airframe-0.2.2.mp4) · [Watch just the group drag](06-option-drag.mp4) · [Run the trial](../../README.md#run-the-trial)

The first video is silent and formatted for a phone. The second shows the full desktop layout for seven seconds. Both use Airframe’s native views with sample windows and simulated input. The group example runs the layout and animation code and checks the final frame against the preview. No personal desktop, live agent session or private browser content appears in the tour.

| Jump to | Try it | What to look for |
| --- | --- | --- |
| [00:00 · Groups](01-groups.png) | Option-drag a browser by its title bar over the bottom of the editor. Release the mouse first. | The browser lands below the editor. The other browser stays on the left. Esc cancels before the drop. |
| [00:09 · Window Deck](02-window-deck.png) | Hold **⌥⌘**, then press **1**, **2** or **3**. | The list expands from workspace Z to the entire Home desk and then to every known desk. Hold **⌃⌥** for All directly. |
| [00:19 · Peek](03-peek.png) | With the deck visible, highlight a window with Tab and hold Space. Keep the modifiers down. | The preview disappears when you release Space. Press Esc to stay in the original app. Images require Screen Recording access for Airframe. |
| [00:28 · Pinned tabs](04-pinned-tabs.png) | Right-click a shell, pin it to Home · Z, then hide the terminal and reopen it on Work · Z with **⌥ + backtick**. | Each desk can recall its own shell. A swipe leaves a visible shell alone. |
| [00:35 · Agent status](05-agent-status.png) | In a new tab, run the command below. Select another tab, then press **⌥ ⇧ + backtick**. | The shortcut returns you to the tab marked with a yellow question mark. It skips unrelated pins. |

```sh
"$AIRFRAME_CLI" agent-terminal status needs-input
```

Right-click the tab to clear the badge. Status reporting requires an explicit command or hook. See [Agent status](../../README.md#agent-status) for existing shells, detached agents and other states.

## Quick reference

Open any card for the full phone-sized image.

[<img src="01-groups.png" width="290" alt="Option-drag preview over the editor and the resulting layout">](01-groups.png)
[<img src="02-window-deck.png" width="290" alt="Window Deck showing multiple workspaces from Home">](02-window-deck.png)
[<img src="03-peek.png" width="290" alt="Preview of a selected route map before switching">](03-peek.png)
[<img src="04-pinned-tabs.png" width="290" alt="Pinned Home and Work shells on two workspaces named Z">](04-pinned-tabs.png)
[<img src="05-agent-status.png" width="290" alt="Done, failed and needs-input indicators on three different tabs">](05-agent-status.png)
