/* The buttons, keyboard help, guided examples and film all use the same actions. */
(() => {
  'use strict';
  function chapter(id, title, description, actions) {
    return {id, title, description, actions: actions.map(([id,label,keys,help])=>({id,label,keys,help}))};
  }
  const directions = ['left','down','up','right'];
  const directional = (family, label, modifiers, help) => directions.map((name,i) =>
    [family+'-'+name, label+' '+name, modifiers+['H','J','K','L'][i], help]);
  const focus = directional('focus','Focus','⌥ ','Follow the nearest window in this direction.');
  const sizing = [
    ['grow','Grow','⌥ ⇧ =','Give the current window 80 more points.'],
    ['shrink','Shrink','⌥ ⇧ −','Return 80 points to the adjacent tile.']
  ];
  const full = ['fullscreen','Fullscreen','⌥ ⇧ F','Fill the workspace with one window. Repeat to restore.'];
  const tabActions = [
    ['next-tab','Next tab','⌥ J','Focus the next tab or the window below.'],
    ['prev-tab','Previous tab','⌥ K','Focus the previous tab or the window above.'],
    ["toggle-tabs","Tabs or split","⌥ ⇧ '","Restore the original split or bring the tabs back."],
    ['move-group-left','Move group left','⌥ ⇧ H','Move the whole group with its selection.'],
    ['move-group-right','Move group right','⌥ ⇧ L','Move the whole group with its selection.'],
    ['pop-right','Pop out right','Hyper ]','Give the active tab a new tile on the right.'],
    ['pop-left','Pop out left','Hyper [','Give the active tab a new tile on the left.'],
    ['tab-left','Join left as tab','⌥ ⇧ [','Add this window to the tile on its left.'],
    ['tab-right','Join right as tab','⌥ ⇧ ]','Add this window to the tile on its right.']
  ];
  const scrolling = [
    ['scroll-left','Focus left','⌥ H','Follow focus to the previous column.'],
    ['scroll-right','Focus right','⌥ L','Follow focus to the next column.'],
    ['scroll-down','Focus down','⌥ J','Go down a stack or select the next tab.'],
    ['scroll-up','Focus up','⌥ K','Go up a stack or select the previous tab.']
  ];
  const pins=[
    ['pin-left','Pin left','Hyper ←','Hold this column on the left. Repeat to release it.'],
    ['pin-right','Pin right','Hyper →','Move the pin to the right, or press again to release.'],
    ['wheel-right','Scroll right','⌥ wheel →','Move one step with a horizontal wheel on this display.'],
    ['wheel-left','Scroll left','⌥ wheel ←','Step in the opposite direction.'],
    ['include-pin','Include or skip pin','','Choose whether the wheel and ⌥ H / L visit the pin.'],
    ['loop','Loop at ends','','Toggle wrapping for the Option wheel only.'],
    ['invert','Reverse wheel','','Change the horizontal gesture direction.'],
    ['unpin','Release pin','','Return the reference column to the scrolling strip.']
  ];
  const chapters=[
    chapter('zoom','Group Zoom','Expand a group of windows together. Switch groups, then return to the exact split you started with.',[
      ['zoom','Zoom group','⌥ \\','Fill the screen with a whole group. Press again to restore.'],
      ['next-group','Next group','⌥ ]','Carry zoom to the next group.'],
      ['prev-group','Previous group','⌥ [','Return to the previous group and its last focused window.'],
      ['center-focus','Center one window','⌥ ⇧ \\','Isolate one window, then restore the group.'],
      focus[1],focus[2],full, ...sizing
    ]),
    chapter('tiles','Tiling','Use H, J, K and L to move focus. Add Shift to move a window, or change the split into an accordion.',[
      ...focus, ...sizing,
      ['split','Rotate tiles','⌥ /','Toggle the axis inside the active split.'],
      ['accordion','Accordion','⌥ ,','Keep the edges of neighboring windows in view.'],
      full,
      ...directional('move','Move','⌥ ⇧ ','Move a window or shift a floating frame by 80 points.'),
      ['service','Service mode','⌥ ⇧ ;','The next service command returns you to main mode.'],
      ['float','Float or tile','F','Use service mode, then F. The other tiles fill the space.'],
      ['flatten','Flatten groups','R','In service mode remove nested splits and return to main.'],
      ...directional('join','Join','⌥ ⇧ ','After entering service mode, join with a neighbor.'),
      ['exit-service','Reload and exit','Esc','Escape from service mode reloads your configuration.']
    ]),
    chapter('drag','Option drag','Drag any tile in this demo. Drop onto another window to group them, or use a divider to give it its own column.',[
      ['drop-between','New column','⌥ drag','Pull a window out of a split into the gap between groups.'],
      ['drop-on','Join a group','⌥ drag','Drop inside another tile. The line shows the insertion point.'],
      ['short-drag','Short pull','⌥ drag','A short pull toward an edge of your group creates a new column.'],
      ['drop-edge','Move to edge','⌥ drag','Drop near the outer edge to place this tile last.'],
      ['cancel-drag','Cancel a drag','Esc','Cancel before releasing to leave the workspace intact.'],
      ['reorder','Reorder columns','','Use a title bar to swap two tiles.']
    ]),
    chapter('tabs','Window tabs','Give different apps one shared tile. Move all the tabs together or pull just the selected tab out.',[
      ...tabActions,
      ['tab-back','Rejoin the pair','','Pop one tab out and join it again. The old tab order returns.'],
      ['tab-fresh','Join a new app','','Replace a tab by joining a different window to the surviving tile.'],
      ['mode','Switch layout','','Keep a tab group together across tiling and scrolling.']
    ]),
    chapter('scroll','Scrolling','Set a maximum number of columns. Move sideways to reveal more windows, or resize a column to make room.',[
      scrolling[0],scrolling[1],
      ['limit','Column limit','','Choose one to five visible columns. Automatic widths share the available space.'],
      ['cycle-width','Cycle width','⌥ ⇧ ,','Cycle through 25, 33, 50, 67 and 75 percent.'],
      ['center','Center on focus','⌥ ⇧ .','Keep the current column centered as you move.'],
      ['full','Full width','⌥ ⇧ /','Fill the moving area. Repeat to restore the previous width.'],
      ['scroll-resize','Resize by hand','','Make one column narrower and reveal part of the next.'],
      ['preview','Open a preview','','Bring a clipped neighbor fully into view.'],
      ['auto-width','Automatic width','','Clear the chosen column’s width override.'],
      ['fixed','Fixed widths','','Reserve the chosen fraction even with fewer windows open.'],
      ['less','Close a column','','Close a sample column to see how the others share the freed space.'],
      ['more','Open a column','','Add another window to this workspace.'],
      ['reorder-column','Move a column','','Drag one mark onto another to reorder the strip.'],
      ['icons','Icons or dots','','Use app icons to keep the indicator visible whenever two columns are open.'],
      ['border','Focus border','','Toggle a persistent focus outline.'],
      ['dim','Dim other tiles','','Tint inactive windows by 22 percent.'],
      ['center-policy','Centering policy','','Try centering only when both neighbors cannot fit.'],
      ['center-once','Center once','','Center this window until focus moves away.'],
      ['stack','Stack with neighbor','','Share one column with a second app.'],
      ['balance','Equal heights','','Divide a stack into equal heights.'],
      ...scrolling.slice(2),...tabActions,
      ['mode','Tiling or scrolling','','Change this workspace only. Other desks keep their mode.'],
      ...pins
    ]),
    chapter('pin','Pinned columns','Keep one reference visible as the rest scroll by. Hyper means Control, Option, Command and Shift together.',[
      ...pins, ...scrolling, ...tabActions.slice(0,7),
      ['full','Full width','⌥ ⇧ /','Use the available width next to a pin.'],
      ['cycle-width','Cycle width','⌥ ⇧ ,','Keep space for a moving column beside your reference.']
    ]),
    chapter('spaces','Desks & displays','Give Home and Work independent layouts. Move a window, switch displays, or send an entire layout to an empty workspace.',[
      ['switch-desk','Switch desk','⌃ ]','From Companion, visit the other desk. Desks are enabled in this demo.'],
      ['workspace','Open workspace','⌥ 1–9','Visit another numbered workspace on the current desk.'],
      ['back','Back and forth','⌥ ⇥','Toggle between this workspace and the previous one.'],
      ['send','Send window','⌥ ⇧ 1–9','Move one window to a different workspace and stay here.'],
      ['follow','Send and follow','⌃ ⇧ 1–9','Move the focused window and follow it.'],
      ['send-desk','Send to other desk','','Keep the workspace name when moving across desks.'],
      ['transfer','Move whole layout','','Use an empty destination and keep the groups intact.'],
      ['undo','Undo layout move','U','Undo a supported Companion move while the windows still match.'],
      ['monitor','Switch display','','Aim the next command at the other display.'],
      ['display-mode','Switch display mode','','Try scrolling on one display without changing the other desk.'],
      ['link-space','Link a Space','','Link the current native macOS desktop from the Desks menu.'],
      ['space-swipe','Swipe Spaces','','Follow a linked native desktop as it changes.']
    ]),
    ...window.AirframePanels.chapters,
    chapter('inspect','Inspector & debug','See the layout as Airframe sees it. Drag a window inside the map without a modifier, or trace the splits with Layout Debug.',[
      ['inspector','Workspace Inspector','','Open or close the editable workspace map from the menu bar.'],
      ['debug','Layout Debug','⌥ ↵ → I','Show the tree and window numbers over your real tiles.'],
      ['tree-focus','Select a leaf','','Click a window in the map to focus it.'],
      ['tree-join','Group windows','','Drag one leaf onto another to make a stack.'],
      ['tree-split','New group','','Drop a leaf on a plus sign. The remaining tile takes its place.'],
      ['tree-reorder','Reorder leaves','','Swap two windows in one group.'],
      ['tree-tabs','Toggle tabs',"⌥ ⇧ '",'Hidden members stay in the tree.'],
      ['tree-zoom','Zoom from map','⌘ ↵','Zoom the selected branch from the Inspector.'],
      ['tree-cancel','Cancel drop','','A drop outside the map cancels the move.'],
      ['normalize','Show normalization','','One-child containers collapse. Nested splits alternate their directions.']
    ]),
    chapter('config','Configuration','Compare your profile with the shipped defaults. Save a change, try an invalid edit and see which settings stay active.',[
      ['diff','Compare with defaults','','Open a side-by-side comparison from the Airframe menu.'],
      ['open-config','Open configuration','','Edit the active profile in your usual editor.'],
      ['reload','Save a change','','A valid edit reloads the config and updates the HUD.'],
      ['invalid','Try a broken edit','','An invalid save keeps the last working setup.'],
      ['rules','Apply a window rule','','Open Finder as a floating window with the sample rule.'],
      ['effects','Toggle effects','','Try motion and the focus outline without editing the profile.'],
      ['login','Launch at sign-in','','Use the installed signed copy for a normal sign-in.'],
      ['recover','Restore trial','','Restart a trial with the saved layout of surviving windows.'],
      ['pause','Pause or resume','','Suspend window management from the menu bar.']
    ]),
    chapter('automation','CLI & MCP','Check the profile, subscribe to layout changes and explore the two access levels available to local agents.',[
      ['doctor','Check configuration','','Run the offline doctor against a sample profile.'],
      ['snapshot','Inspect desktop','','Read the desk, displays, groups and logical window identifiers.'],
      ['observe','Subscribe to events','','Subscribe to state changes while the manager is running.'],
      ['cli','Control a group','','Request Group Zoom from the command line.'],
      ['mcp','Read-only MCP','','Copy the default integration with two tools. Titles are omitted.'],
      ['mcp-control','Allow window control','','Opt in to 15 more tools. Read state before changing it.'],
      ['hook','Report a waiting task','','A shell explicitly reports its state through a hook.'],
      ['trial','Safe trial restart','','Preflight, save windows and then reopen the trial.']
    ])
  ];
  const walkthroughs={
    zoom:['zoom','focus-down','center-focus','center-focus','next-group','prev-group','zoom'],
    tiles:['focus-down','grow','accordion','focus-up','split','focus-left','move-right','fullscreen','fullscreen','service','float','float','flatten'],
    drag:['drop-between','drop-on','short-drag','cancel-drag','drop-edge'],
    tabs:['next-tab','move-group-left','pop-right','tab-back','tab-fresh','toggle-tabs','toggle-tabs','mode'],
    scroll:['scroll-right','cycle-width','center','scroll-right','full','full','center','limit','stack','balance','icons','dim'],
    pin:['pin-left','wheel-right','include-pin','wheel-right','loop','wheel-right','wheel-left','unpin'],
    spaces:['switch-desk','switch-desk','workspace','back','follow','back','transfer','undo','monitor','display-mode'],
    deck:['deck-all','deck-next','deck-hover','deck-peek','deck-release-space','deck-release','deck-open','deck-review'],
    companion:['companion-desk','companion-workspace','companion-desk','companion-browser','companion-search','companion-activate'],
    terminal:['terminal-new','terminal-rename','terminal-pin-workspace','terminal-next','terminal-needs-input','terminal-toggle','terminal-waiting'],
    inspect:['debug','tree-focus','tree-split','tree-join','tree-tabs','inspector'],
    config:['diff','reload','invalid','diff','rules','recover'],
    automation:['snapshot','observe','mcp','mcp-control','hook','trial']
  };
  window.TourChapters=chapters.map(c=>({...c, walk:walkthroughs[c.id]}));
})();
