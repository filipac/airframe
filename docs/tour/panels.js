/* Synthetic Airframe panels. All changes, including quit and shell actions, are local to the tour. */
(() => {
  'use strict';

  const chapter = (id, title, description, actions) => ({
    id, title, description,
    actions: actions.map(([name, label, keys, help]) => ({ id: id + '-' + name, label, keys, help }))
  });
  const chapters = [
    chapter('deck', 'Window Deck', 'Hold two keys, narrow the list and peek at a window before switching to it.', [
      ['open', 'Open Window Deck', '⌥ ⌘', 'Hold both keys for 100 ms to see windows in the focused workspace.'],
      ['open-all', 'Open all windows', '⌃ ⌥', 'Start with every known window across desks and displays.'],
      ['workspace', 'Current workspace', '1', 'Use the number row or keypad to show the focused workspace.'],
      ['desk', 'Current desk', '2', 'Include windows on other workspaces and displays on this desk.'],
      ['all', 'All windows', '3', 'Add known windows on other desks. Filtering alone leaves focus in place.'],
      ['toggle', 'Toggle scope', 'A', 'Switch between All and Workspace while keeping the deck open.'],
      ['next', 'Next window', '⇥', 'Advance one item. The arrows also navigate the grid.'],
      ['prev', 'Previous window', '⇧ ⇥', 'Step back one item, wrapping from the first to the last.'],
      ['hover', 'Hover to peek', '', 'Rest on a row for 450 ms to see a thumbnail. Move away to collapse it.'],
      ['peek', 'Hold to peek', 'Space', 'See one frame of the highlighted window. Use arrows to compare windows.'],
      ['release-space', 'Release Space', '', 'Return to the list with your selection intact.'],
      ['release', 'Release modifiers', '', 'Switch after navigating. Releasing during a Space peek cancels the switch.'],
      ['activate', 'Choose window', '↵', 'Focus the highlighted window, switching desks if needed.'],
      ['cancel', 'Cancel switch', 'Esc', 'Dismiss the deck and leave the original window focused.'],
      ['rail', 'Right rail', '', 'Toggle the switcher’s temporary right-edge placement without resizing tiles.'],
      ['badges', 'Dock badges', '', 'Toggle shared app badges on window rows and the quit review.'],
      ['fallback', 'Preview access', '', 'Compare Space previews with the details shown without Screen Recording access.'],
      ['review', 'Review windowless apps', '', 'Check eligible running apps. Hidden, minimized and unverified apps are excluded.'],
      ['confirm', 'Confirm quit', '', 'Request a normal quit only for reviewed apps that still have no windows.'],
      ['reopen', 'Reopen an app', '', 'Choose a running app without a window to ask it to open one.']
    ]),
    chapter('companion', 'Companion', 'Switch desks, arrange groups, move whole layouts and search browser tabs in one overlay.', [
      ['open', 'Toggle Companion', '⌥ ↵', 'Open the workspace editor without taking focus from the working window.'],
      ['desk', 'Switch desks', '⌃ ]', 'Preview the next desk while it switches. Use ⌃[ for the previous desk.'],
      ['workspace', 'Next workspace', ']', 'Step through workspaces on this desk. Use [ to go back.'],
      ['zoom', 'Zoom group', 'Z', 'Expand the current group or restore its original split.'],
      ['next-group', 'Next group', '⌘ ]', 'Focus the next group and carry the zoom with you.'],
      ['prev-group', 'Previous group', '⌘ [', 'Focus the previous group while keeping its internal stack intact.'],
      ['tabs', 'Group tab options', '', 'Show a stack as tabs, restore the split, move a group or pop a window out.'],
      ['move-layout', 'Move whole layout', '', 'Move the workspace tree, proportions, floating windows and zoom to an empty workspace.'],
      ['move-desk', 'Send across desks', '', 'Move one window to the other desk and keep its workspace name.'],
      ['undo', 'Undo last change', 'U', 'Reverse the last eligible change on this desk when the windows still match.'],
      ['find', 'Find a window', '/', 'Search by title or app, then press Return to focus a match.'],
      ['mark', 'Select windows', 'V', 'Mark several windows by label or ⌘-click, then send them together.'],
      ['send', 'Send to workspace', 'M', 'Move the focused window or selection to another workspace and stay here.'],
      ['follow', 'Send and follow', '⇧ M', 'Move the selection and switch to its new workspace.'],
      ['pull', 'Pull window here', 'P', 'Bring a window from another workspace here by its label.'],
      ['pin', 'Pin workspace', '', 'Keep a workspace visible when empty. Press its rank from 1 through 9 to jump.'],
      ['recent', 'Recent windows', '⇥', 'Visit recently focused windows in order. Press Return to switch.'],
      ['save', 'Save scene', '⇧ Y', 'Record which workspace holds each window. Split ratios are separate.'],
      ['restore', 'Restore scene', 'Y', 'Restore saved assignments and skip windows that are no longer available.'],
      ['tidy', 'Tidy windows', 'D', 'Apply the sample app-to-workspace rules on this desk.'],
      ['commands', 'More commands', '', 'Explore direction keys, layout, sizing, scenes and manager commands.'],
      ['browser', 'Browser tabs', '⌥ ⇧ ↵', 'Open browser search directly, or use ⇧B inside Companion.'],
      ['filter', 'Filter by browser', '', 'Cycle between Ardia, Helium and all browsers.'],
      ['search', 'Search tabs', '', 'Search for “lake” or type a browser name, page title or URL.'],
      ['next', 'Next result', '→', 'Use arrow keys to navigate matching browser tabs or windows.'],
      ['prev', 'Previous result', '←', 'Move back through matching results.'],
      ['activate', 'Open result', '↵', 'Raise the selected window or activate the chosen tab in its own browser.'],
      ['close-tab', 'Close browser tab', '⌘ W', 'Close only the selected browser tab in this simulation.'],
      ['refresh', 'Refresh inventory', '⌘ R', 'Read the browser list again or reload the active manager’s configuration.'],
      ['escape', 'Step back', 'Esc', 'Clear the search, then the browser filter, then return to workspaces.']
    ]),
    chapter('terminal', 'Agent Terminal', 'Keep Ghostty shells running above the tiles and jump to the next agent that needs you.', [
      ['toggle', 'Toggle terminal', '⌥ `', 'Hide or restore the Quick Terminal without losing its shells or scrollback.'],
      ['new', 'New shell', '⌘ T', 'Start a separate Ghostty process with the current matching pin. Limit of nine tabs.'],
      ['next', 'Next tab', '⌃ ⇥', 'Cycle through matching and shared shells. ⌘⇧] also works.'],
      ['prev', 'Previous tab', '⌃ ⇧ ⇥', 'Cycle backwards, skipping tabs pinned elsewhere. ⌘⇧[ also works.'],
      ['select', 'Choose by number', '⌘ 1–9', 'Select any tab directly, even a shell pinned to another desk.'],
      ['rename', 'Rename tab', '⌘ ⇧ R', 'Double-click a tab to name it. An empty name restores its numbered label.'],
      ['menu', 'Tab menu', '', 'Right-click a tab for pins, session ID, status and rename actions.'],
      ['pin-workspace', 'Pin to workspace', '', 'Prefer this tab when reopening on this exact desk and workspace.'],
      ['pin-desk', 'Pin to desk', '', 'Make this tab available across all workspaces on this desk.'],
      ['share', 'Share across desks', '', 'Remove the pin so this tab participates in cycling everywhere.'],
      ['desk', 'Switch desks', '', 'A visible shell stays selected. Hide and reopen to follow the new desk’s pins.'],
      ['deck', 'Window Deck', '⌥ ⌘', 'Keep the shell visible while choosing a different window underneath it.'],
      ['companion', 'Open Companion', '⌥ ↵', 'Arrange windows above the tab strip. Close Companion to return to the same shell.'],
      ['browser', 'Find browser tabs', '⌥ ⇧ ↵', 'Open a page under the terminal. Hide the shell to see the page.'],
      ['workspace', 'Change workspace', '', 'Compare workspace and desk pins by changing the workspace under the panel.'],
      ['needs-input', 'Request input', '', 'An explicit agent signal raises a yellow question mark without raising a hidden terminal.'],
      ['waiting', 'Next waiting agent', '⌥ ⇧ `', 'Jump to a waiting tab shared with or pinned to this context.'],
      ['done', 'Report success', '', 'Send the done signal to mark this shell with a green check.'],
      ['failed', 'Report failure', '', 'Send the failed signal to mark this shell with a red alert.'],
      ['clear', 'Clear status', '', 'Remove a badge from the tab menu or send the clear signal.'],
      ['resize', 'Resize terminal', '', 'Drag the lower corner to resize around the center. Each display remembers its size.'],
      ['frame', 'Adjust frame', '', 'Try a 0–6 pt outline and a 0–100% shadow. Zero disables either effect.'],
      ['session', 'View session ID', '', 'Use a tab’s stable session ID with --tab until that shell closes.'],
      ['reload', 'Reload Ghostty', '', 'Request a configuration reload in each tab, leaving the shells running.'],
      ['herdr', 'Run Herdr', '', 'Start the sample two-pane session with clear_pane bound to cmd+k.'],
      ['clear-pane', 'Clear focused pane', '⌘ K', 'Clear only the focused Herdr pane or clear a regular shell’s screen.'],
      ['close', 'End shell', '⌘ W', 'Ask to end the selected shell and expire its session ID.'],
      ['confirm', 'Confirm close', '↵', 'End the shell only after confirmation, then select an eligible neighbor.'],
      ['cancel', 'Cancel action', 'Esc', 'Leave the tab running and dismiss the current prompt.']
    ])
  ];

  const names = { browser:'Ardia', helium:'Helium', code:'Code', notes:'Notes', mail:'Mail', design:'Figma', chat:'Messages',
    terminal:'Ghostty', calendar:'Calendar', music:'Music', photos:'Photos', files:'Finder' };
  const badges = { notes:'•', mail:'12', chat:'3', calendar:'1', photos:'2' };
  const workspaces = ['Z', '3', 'C'];
  const desks = ['Home', 'Work'];
  const otherDesk = s => desks[1 - desks.indexOf(s.desk)];
  const windows = [
    ['lake','browser','Granite Lake loop','Home','Z',1],
    ['code','code','TrailCard.swift','Home','Z',2],
    ['notes','notes','Field guide','Home','Z',2],
    ['inbox','mail','Trail reports','Home','3',1],
    ['kit','design','Sierra · Components','Home','3',2],
    ['chat','chat','Release review','Work','Z',1],
    ['tests','terminal','Sierra tests','Work','Z',2],
    ['route','helium','Route planner','Work','3',1],
    ['review','calendar','Design review','Work','3',2]
  ].map(([id, app, title, desk, workspace, group]) =>
    ({id, app, title, desk, workspace, group, display:names[app], home:workspace}));
  const tabs = [
    ['lake','browser','Granite Lake loop','sierra.guide/trails/granite-lake','now'],
    ['route','helium','Route planner','maps.sierra.guide/routes','2m ago'],
    ['guide','browser','Field guide · first draft','journal.sierra.guide/guide','7m ago'],
    ['sunset','helium','Sunset at the lake','photos.sierra.guide/lake','16m ago'],
    ['tokens','browser','Design tokens','studio.sierra.guide/tokens',''],
    ['issues','helium','Trail reports','issues.sierra.guide/open','']
  ].map(([id, app, title, url, age]) => ({id, app, browser:names[app], title, url, age, active:['lake','route'].includes(id)}));

  const copy = value => JSON.parse(JSON.stringify(value));
  const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;'})[c]);
  const wrap = (index, length) => length ? (index % length + length) % length : 0;
  const clamp = (n, low, high) => Math.min(high, Math.max(low, n));
  const context = s => s.desk + ' · ' + s.workspace;
  const here = (s, ws = s.workspace) => s.windows.filter(w => w.desk === s.desk && w.workspace === ws);
  const win = (s, id = s.focus) => s.windows.find(w => w.id === id);
  const badge = (app, show = true) => show && badges[app] ? `<span class="afp-badge">${badges[app]}</span>` : '';
  const icon = (app, size, show = false) => `<span class="afp-icon" style="width:${size}px;height:${size}px">${window.appIcon(app,size)}${badge(app,show)}</span>`;
  const keycap = key => `<kbd class="afp-key">${esc(key)}</kbd>`;
  const button = (action, text, value, cls = '', title = '', attrs = '') =>
    `<button type="button" class="afp-btn ${cls}" data-action="${action}"${value == null ? '' : ` data-value="${esc(value)}"`}${title ? ` title="${esc(title)}" aria-label="${esc(title)}"` : ''} ${attrs}>${text}</button>`;
  const on = active => active ? ' afp-on' : '';
  const row = (label, key = '') => `<span>${esc(label)}</span>${key ? keycap(key) : ''}`;
  const dialog = (title, body, buttons = '', subtitle = '') =>
    `<div class="afp-shade"><div class="afp-dialog afp-glass" role="dialog" aria-modal="true" aria-label="${esc(title)}">
      <strong>${esc(title)}</strong>${subtitle ? `<p>${esc(subtitle)}</p>` : ''}${body}
      ${buttons ? `<div class="afp-actions">${buttons}</div>` : ''}</div></div>`;
  const glyph = (kind, size = 21) => {
    const paths = {
      pin:'M8 3h8l-1 7 4 4v1H5v-1l4-4zM12 15v7', power:'M12 2v10 M6.5 5.5a9 9 0 1 0 11 0',
      find:'M17 17l5 5 M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0', browse:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2q-9 10 0 20 9-10 0-20',
      display:'M2 4h20v13H2zM12 17v4M7 21h10', desk:'M2 4h10v7H2zM15 4h7v16h-7zM2 14h10v6H2z',
      shell:'M2 4h20v16H2zM6 9l3 3-3 3M12 15h5', refresh:'M20 5v6h-6M20 11a8 8 0 1 0-1 6',
      stack:'M2 7l10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5', check:'M5 12l5 5L20 6',
      resize:'M5 20L20 5M12 20l8-8M19 20l1-1', arrow:'M6 18L18 6M8 6h10v10', clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 6v6l4 2'
    };
    return `<svg class="afp-glyph" aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[kind]}"/></svg>`;
  };

  function focus(s, item) {
    if (!item) { s.focus = null; return; }
    s.focus = item.id;
    s.desk = item.desk;
    s.workspace = item.workspace;
    s.recent = [item.id, ...s.recent.filter(id => id !== item.id)];
  }

  // The transient overlays share the current desktop but keep their own prompts and history.
  function shareWindows(from,to) {
    for (const field of ['desk','workspace','focus','recent','windows']) to[field]=from[field];
  }

  function sync(s) {
    if (s.companion) {
      shareWindows(s,s.companion);
      sync(s.companion);
      for (const field of ['groups','zoom','axis','accordion','fullscreen']) s[field]=s.companion[field];
    }
    // Undoing a window move preserves the browser's current page.
    if (s.id==='companion') {
      for (const w of s.windows) {
        if (isBrowser(w.app)) w.title = s.tabs.find(t=>t.active && t.app===w.app)?.title || 'New tab';
      }
    }
    const items = here(s);
    if (!items.some(w => w.id === s.focus)) focus(s, items[0]);
    s.app = win(s)?.app || '';
    s.title = win(s)?.title || '';
    s.apps = items.map(w => w.app);
    if (s.id === 'companion') {
      const current = layout(s);
      const groups=groupIDs(s);
      if (current.zoom && (groups.length<2 || !groups.includes(current.zoom))) current.zoom=0;
      s.zoom=!!current.zoom;
      s.axis=current.vertical ? 'y' : 'x';
      s.accordion=current.mode==='accordion';
      s.fullscreen=!!(win(s)?.full || win(s)?.native);
      s.groups = groups.map((group,i) => {
        const members = items.filter(w=>w.group===group);
        const last = localRecent(s).find(w=>members.includes(w)) || members[0];
        const weight = groups.length===2 ? 1 + (current.width || 0)*(i ? -1 : 1)/500 : 1;
        return {apps:members.map(w=>w.app),last:last.app,tabs:!!last.tabs && members.length>1,weight,
          axis:current.vertical ? 'x' : 'y'};
      });
    }
    if (s.id === 'terminal') s.waitingCount = s.shells.filter(t => t.status === 'needs-input' && matches(s,t)).length;
  }

  function init(id) {
    const s = {id, desk:'Home', workspace:'Z', open:true, focus:'lake', windows:copy(windows), recent:windows.map(w => w.id)};
    if (id === 'deck') Object.assign(s, {
      scope:'workspace', selection:'lake', trigger:'⌥ or ⌘', badges:true, access:true, rail:false,
      windowless:['music','photos'], navigated:false, peek:false, hover:false
    });
    if (id === 'companion') Object.assign(s, {
      view:'workspaces', category:0, marked:[], tabs:copy(tabs), filter:'All browsers', query:'', index:0,
      pins:{Home:[], Work:[]}, scenes:{}, layouts:{}, history:{Home:[],Work:[]}, last:{}, desks:{}, preview:true
    });
    if (id === 'terminal') Object.assign(s, {
      shells:[shell(1,'Shell','done','Home'), shell(2,'Agents','','','herdr'), shell(3,'Build','needs-input'), shell(4,'Deploy','failed','Work')],
      selected:2, counter:4, remembered:{[context(s)]:2}, width:819, height:499, border:4, shadow:45, reloads:0
    });
    sync(s);
    return s;
  }

  function act(s, id, value) {
    if (typeof id !== 'string') return '';
    if (s.companion?.open && (id.startsWith('companion-') || id==='terminal-cancel')) {
      const message=act(s.companion,id==='terminal-cancel' ? 'companion-escape' : id,value);
      shareWindows(s.companion,s);
      sync(s);
      return message;
    }
    if (s.id === 'terminal' && s.deck && id.startsWith('deck-')) id='terminal-via-'+id.slice(5);
    if (!id.startsWith(s.id + '-')) return '';
    const action = id.slice(s.id.length + 1);
    if (action === 'focus-app') {
      const w = here(s).find(t=>t.app===value);
      if (!w) return '';
      if (s.id==='companion') visit(s,s.workspace,w);
      else focus(s,w);
      sync(s);
      return 'Focused ' + w.display + '.';
    }
    const handler = {deck:deckAction, companion:companionAction, terminal:terminalAction}[s.id];
    const message = handler(s, action, value);
    sync(s);
    return message || '';
  }

  function render(s) {
    const panel = {deck:deckView, companion:companionView, terminal:terminalView}[s.id];
    const layered=s.companion?.open;
    return `<div class="afp-root afp-${s.id}"${layered ? ' inert' : ''}>${panel(s)}</div>` +
      (layered ? render(s.companion) : '');
  }

  function launcher(s, title, keys, other = '') {
    return `<div class="afp-launch afp-glass">${icon(s.id === 'terminal' ? 'terminal' : 'airframe',34)}
      <span>${esc(context(s))}</span>${other}
      ${button(s.id + (s.id === 'terminal' ? '-toggle' : '-open'),row(title,keys),null,'afp-on')}</div>`;
  }

  // Page previews and the destination window share the same simulated content.
  function browserContent(tab) {
    if (!window.AirframeArt || !window.AirframeWindows || ['lake','route'].includes(tab?.id)) return '';
    const {asset,icon:ic}=window.AirframeArt;
    const host=tab?.url.split('/')[0];
    const chrome=window.AirframeWindows.bar(`<div class="sim-pair">${ic('left',16)}${ic('right',16)}</div>
      <div class="sim-url">${host ? ic('lock',13)+' '+host : 'New tab'}</div>${ic('share',18)}${ic('plus',18)}`);
    if (!tab) return chrome+`<div class="afp-blank">${ic('search',42)} New tab</div>`;
    const section={guide:'Journal',sunset:'Photography',tokens:'Studio',issues:'Trail conditions'}[tab.id];
    const brand=`<div class="sim-brand"><b>${ic('peaks',32)}Sierra</b><span>${section}</span>${ic('search',21)}</div>`;
    let body;
    if (tab.id==='guide' || tab.id==='sunset') {
      const guide=tab.id==='guide';
      body=`<div class="sim-land"><img draggable="false" alt="" src="${asset(guide ? 'river.jpg' : 'camp.jpg')}">
        <div><small>${guide ? 'FIRST DRAFT' : 'GRANITE LAKE'}</small><strong>${guide ? 'Field guide' : tab.title}</strong></div>
        </div><div class="afp-caption"><b>${guide ? 'The quiet route' : 'North Ridge · 8:42 PM'}</b>
          <p>${guide ? 'Take the east path at first light. Follow the shoreline past the boat house and meet at the overlook.'
            : 'From camp, the last light caught the ridgeline for a few minutes before it dropped into the mist.'}</p></div>`;
    } else {
      const palette=[['Pine','#003A36'],['Lake','#0A997D'],['Sage','#ADD9C3'],['Sand','#FDECBB'],['Clay','#EE865C']];
      const reports=[['North Ridge','A fallen pine blocks the upper switchback.'],['Granite Lake','Water covers the last two steps down to the dock.'],
        ['East trail','The bridge is open again after repairs.']];
      body=`<div class="afp-ledger"><strong>${tab.title}</strong>${tab.id==='tokens'
        ? palette.map(([name,color])=>`<div><i style="background:${color}"></i>${name}<code>${color}</code></div>`).join('')
        : reports.map(([place,note])=>`<div><p><b>${place}</b>${note}</p></div>`).join('')}</div>`;
    }
    return chrome+`<div class="sim-journal afp-page">${brand}${body}</div>`;
  }

  const isBrowser = app => app==='browser' || app==='helium';
  function windowContent(s,app) {
    if (s.companion) return windowContent(s.companion,app);
    if (s.id!=='companion' || !isBrowser(app)) return '';
    return browserContent(s.tabs.find(t=>t.active && t.app===app));
  }

  function thumbnail(app, title) {
    if (!window.AirframeWindows) return icon(app,44);
    const page=isBrowser(app) && browserContent(tabs.find(t=>t.app===app && t.title===title));
    return `<svg class="afp-thumb" viewBox="0 0 820 470" role="img" aria-label="${esc(title)} preview" xmlns="http://www.w3.org/2000/svg">
      <foreignObject width="820" height="470"><div xmlns="http://www.w3.org/1999/xhtml" class="sim-frame sim-app-${app}" style="inset:0;white-space:normal;letter-spacing:normal;font:500 19px/1.2 var(--ui,system-ui)">
        <div class="sim-inside">${page || window.AirframeWindows.render(app)}</div></div></foreignObject></svg>`;
  }

  // Window Deck ----------------------------------------------------------------
  function deckItems(s) {
    const inventory = s.recent.map(id => win(s,id)).filter(w => w && w.desk === s.desk &&
      (s.scope !== 'workspace' || w.workspace === s.workspace));
    if (s.scope === 'all') inventory.push(...s.windows.filter(w => w.desk !== s.desk));
    return inventory.concat(s.windowless.map(app => ({id:app, app, display:names[app], title:names[app], empty:true})));
  }
  const deckCols = (s, n) => !s.rail && n >= 7 ? 2 : 1;
  function deckAction(s, a, value) {
    s.pending=false;
    const items = deckItems(s);
    let at = Math.max(0, items.findIndex(w => w.id === s.selection));
    const selected = items[at];
    if (['open','open-all'].includes(a)) {
      Object.assign(s,{open:true,scope:a === 'open' ? 'workspace' : 'all',selection:s.focus,navigated:false,pending:value==='held',
        trigger:a === 'open' ? '⌥ or ⌘' : '⌃ or ⌥',held:value === 'held',peek:false,hover:false,review:false});
      return a === 'open' ? `Showing ${context(s)}. Hold Space for a larger preview.` : 'All Windows includes known windows on the other desk.';
    }
    if (['cancel','release','activate','reopen'].includes(a)) {
      const target = a === 'reopen' ? items.find(w=>w.empty) : items.find(w=>w.id === value) || selected;
      if (a === 'reopen' && !target) return 'All available apps have a window or have already quit.';
      const choose = a !== 'cancel' && !s.peek && !s.review && (a !== 'release' || s.navigated);
      const wasPeeking = s.peek;
      Object.assign(s,{open:false,review:false,peek:false,hover:false,held:false,navigated:false});
      if (!choose || !target) return wasPeeking ? 'Released during a peek. Focus stayed in place.' : 'Deck dismissed. Focus stayed in place.';
      if (target.empty) {
        s.windowless = s.windowless.filter(app => app !== target.app);
        const item = {...target,empty:false,desk:s.desk,workspace:s.workspace,group:1,
          title:target.app === 'music' ? 'On the trail' : 'Field photos'};
        s.windows.push(item);
        focus(s,item);
        return `${item.display} reopened a window on ${context(s)}.`;
      }
      focus(s,target);
      return `Focused ${target.title} on ${context(s)}.`;
    }
    if (s.review) {
      if (a === 'back') { s.review = false; return 'Review cancelled. All apps are still running.'; }
      if (a === 'confirm' && Array.isArray(s.review)) {
        const eligible = s.review.filter(app => s.windowless.includes(app) && !s.windows.some(w => w.app === app));
        s.windowless = s.windowless.filter(app => !eligible.includes(app));
        s.review = `Asked ${eligible.length} ${eligible.length === 1 ? 'app' : 'apps'} to quit`;
        s.selection = s.focus;
        return s.review + ' in the simulation.';
      }
      return 'Dismiss the review before choosing another window.';
    }
    if (a === 'confirm') return 'Review windowless apps before confirming.';
    if (!s.open) { s.open = true; s.selection = s.focus; }
    if (['workspace','desk','all','toggle'].includes(a)) {
      s.scope = a === 'toggle' ? (s.scope === 'all' ? 'workspace' : 'all') : a;
      const filtered=deckItems(s);
      if (!filtered.some(w => w.id === s.selection)) s.selection = s.focus || filtered[0]?.id;
      if (!filtered.length) s.peek=false;
      s.navigated = s.hover = false;
      return `${filtered.length} entries. Filtering keeps ${win(s)?.title || 'this workspace'} focused.`;
    }
    if (!selected && ['next','prev','hover','highlight','peek','fallback'].includes(a)) return 'No windows here. Try All.';
    if (['next','prev','hover','highlight'].includes(a)) {
      const width = deckCols(s,items.length);
      const column = at % width;
      if (value === 'up') at = at >= width ? at-width : column + Math.floor((items.length-column-1)/width)*width;
      else if (value === 'down') at = at + width < items.length ? at + width : column;
      else if (a === 'next' || a === 'prev') at = wrap(at + (a === 'next' ? 1 : -1),items.length);
      else if (value) at = Math.max(0,items.findIndex(w => w.id === value));
      const target = items[at];
      s.selection = target.id;
      s.navigated = true;
      s.hover = a === 'hover' && !target.empty && s.access && !s.peek;
      if (a === 'hover' && !s.hover) return 'No window image is available for this entry.';
      return s.hover ? `${target.title} · 450 ms hover preview.` : `${target.title} · ${at + 1} of ${items.length}.`;
    }
    s.hover = false;
    switch (a) {
      case 'leave': return '';
      case 'peek': s.peek = true; return s.access && !selected.empty ? 'Release Space to return. Releasing a modifier now cancels the switch.' : 'No image available. The deck still shows window details.';
      case 'release-space': s.peek = false; return 'Back to the list. Release a modifier after selecting to switch.';
      case 'rail': s.rail = !s.rail; s.peek = false; return s.rail ? 'Temporary right rail. Your tiles keep their sizes.' : 'Restored the centered deck.';
      case 'badges': s.badges = !s.badges; s.peek = false; return s.badges ? 'Dock badges are shared by all windows of an app.' : 'Dock badges hidden in the list and review.';
      case 'fallback': s.access = !s.access; s.peek = true; return s.access ? 'Window images available again.' : 'Screen Recording off. Space shows details and hover skips the thumbnail.';
      case 'review':
        if (!s.windowless.length) return 'No verified windowless apps to review.';
        s.peek = false; s.review = [...s.windowless]; s.navigated = false;
        return 'Only verified windowless apps qualify. Release a modifier to cancel.';
    }
  }

  function deckView(s) {
    if (!s.open) return launcher(s,'Window Deck','⌥ ⌘',button('deck-open-all',row('All windows','⌃ ⌥')));
    const items = deckItems(s);
    const at = Math.max(0,items.findIndex(w => w.id === s.selection));
    const selected = items[at];
    if (s.peek) {
      const detail = selected.empty ? 'Running · No open window' :
        `${selected.display}  ·  ${selected.desk}  ·  Workspace ${selected.workspace}  ·  Group ${selected.group}`;
      return `<section class="afp-peek afp-center afp-glass">
        <div class="afp-row">${icon(selected.app,44,s.badges)}<div class="afp-grow"><strong>${esc(selected.title)}</strong><small>${esc(detail)}</small></div>
        ${button('deck-release-space',row('Release','Space'))}</div>
        ${s.access && !selected.empty ? thumbnail(selected.app,selected.title) : `<div class="afp-details">${icon(selected.app,94)}
          <strong>${esc(selected.title)}</strong><span>${esc(detail)}</span>
          <small>${selected.empty ? 'Choose this app to reopen a window.' : 'Screen Recording is off. Window details are still available.'}</small></div>`}</section>`;
    }
    const cols = deckCols(s,items.length);
    const scope = s.scope === 'all' ? 'All Windows' : s.desk + ' · ' + (s.scope === 'workspace' ? 'Workspace ' + s.workspace : 'All workspaces');
    const card = (item,i) => {
      const hover = s.hover && i === at;
      const label = item.empty ? 'Reopen window' : (s.scope === 'all' ? item.desk + ' · ' : '') + item.display;
      const thumb = hover ? `<span class="afp-inline">${thumbnail(item.app,item.title)}${icon(item.app,23,s.badges)}</span>` : icon(item.app,s.rail ? 35 : 44,s.badges);
      const group = !item.empty && item.desk === s.desk ? `<small>Group ${item.group}</small>` : '';
      return button('deck-activate',`${thumb}<span class="afp-grow"><strong>${esc(item.title)}</strong>
        <small>${esc(label)}${hover && group ? ' · Group ' + item.group : ''}</small></span>${hover ? '' : group}
        ${item.empty ? glyph('arrow') : keycap(item.workspace)}`,item.id,'afp-entry' + on(i === at),item.title + (s.badges && badges[item.app] ? ' · Dock badge ' + badges[item.app] : ''),
        `data-hover="${item.id}" aria-pressed="${i === at}"`);
    };
    const quit = button('deck-review',`${glyph('power',18)} Quit Windowless Apps ${keycap(s.windowless.length)}  ›`,null,'afp-quit','Review apps without windows',s.windowless.length ? '' : 'disabled');
    const filters = ['workspace','desk','all'].map((name,i) => button('deck-' + name,keycap(i+1) + ['Workspace','Desk','All'][i],null,on(name===s.scope))).join('');
    const review = Array.isArray(s.review) ? dialog('Quit Windowless Apps?',s.review.map(app =>
      `<div class="afp-review-row">${icon(app,36,s.badges)}<b>${names[app]}</b><span>com.apple.${names[app]}</span></div>`).join(''),
      button('deck-back','Cancel') + button('deck-confirm',`Quit ${s.review.length} ${s.review.length === 1 ? 'App' : 'Apps'}`,null,'afp-danger'),
      'Apps with windows will be skipped.') : s.review ? dialog(s.review,'',button('deck-release','Dismiss',null,'afp-on')) : '';
    return `<section class="afp-list afp-center afp-glass ${s.rail ? 'afp-rail' : cols === 2 ? 'afp-wide' : ''}">
      <div class="afp-row">${icon('airframe',45)}<div class="afp-grow"><strong>Window Deck</strong><small>${scope}</small></div>
        ${s.rail ? '' : quit}<span class="afp-counter">${items.length ? at+1 : 0} <span>/ ${items.length}</span></span></div>
      ${s.rail ? quit : ''}<div class="afp-entries">${items.map(card).join('') || '<span class="afp-empty">No windows in this view</span>'}</div>
      <div class="afp-row afp-filters"><div class="afp-segments">${filters}</div>
        ${cols===2 ? button('deck-next',keycap('⇥') + ' Next') : ''}
        ${button('deck-peek',keycap('Space')+' Hold to peek')}
        ${button('deck-release','Release ' + s.trigger)}${button('deck-cancel',keycap('Esc'),'','', 'Cancel switch')}</div></section>${review}`;
  }

  // Companion ------------------------------------------------------------------
  const sampleCommands = new Map([
    ['group-zoom toggle','zoom'], ['focus-group next','next-group'],
    ['balance-sizes','balance'], ['reload-config','refresh']
  ]);
  const directions = [
    ['Move window',''], ['Focus','⇧'], ['Swap','⌥'], ['Join with','⌃'],
    ['Window → monitor','⌘'], ['Workspace → monitor','⇧⌘'], ['Focus monitor','⌃⌥']
  ];
  const categories = [
    ['Workspace', [
      ['go','Go to…','W'],['send','Send window…','M'],['follow','Send + follow','⇧M'],['summon','Summon here…','S'],
      ['back','Back and forth','B'],['tidy','Tidy windows','D'],['move-layout','Move layout…',''],['undo','Undo','U']
    ]],
    ['Window', [
      ['find','Find…','/'],['jump','Jump to…','G'],['pull','Pull here…','P'],['mark','Select…','V'],
      ['recent','Recent','⇥'],['minimize','Minimize','N'],['close','Close','X'],['others','Close others','⇧X']
    ]],
    ['Layout', [
      ['tiles','Tiles','T'],['accordion','Accordion','A'],['float','Float / tile','O'],['flatten','Flatten tree','R'],
      ['grow','Grow','='],['shrink','Shrink','−'],['balance','Balance sizes','0'],['full','Fullscreen','F']
    ]],
    ['More', [
      ['save','Save scene…','⇧Y'],['restore','Restore scene…','Y'],['pin','Toggle pin',''],['launch','Launch app…','␣'],
      ['raw','Run command…',':'],['refresh','Reload config','⌘R'],['preview','Previews',''],['native','Native full','⇧F']
    ]]
  ];
  const workspaceKey = (s, ws = s.workspace) => s.desk + ':' + ws;
  const layout = (s, ws = s.workspace) => s.layouts[workspaceKey(s,ws)] || {};
  const changeLayout = (s, ws = s.workspace) => s.layouts[workspaceKey(s,ws)] ||= {};
  const monitor = (s,ws) => layout(s,ws).monitor || (ws === '3' ? 'MacBook Pro' : 'Studio Display');
  const deskItems = s => s.windows.filter(w => w.desk === s.desk);
  const localRecent = s => s.recent.map(id=>win(s,id)).filter(w => w?.desk === s.desk);
  const groupIDs = (s,ws) => [...new Set(here(s,ws).map(w=>w.group))].sort((a,b)=>a-b);
  const markedItems = s => s.marked.length ? deskItems(s).filter(w => s.marked.includes(w.id)) : [win(s)].filter(Boolean);
  const orderedWS = s => [...s.pins[s.desk], ...workspaces.filter(ws=>!s.pins[s.desk].includes(ws))];
  const nextWS = (s,back = false) => workspaces[wrap(workspaces.indexOf(s.workspace)+(back ? -1 : 1),workspaces.length)];
  const hint = (s,w) => 'ASDFGHJKLQWERTYUIOPZXCVBNM'[deskItems(s).indexOf(w)];
  const matched = s => (s.view === 'browser' ? s.tabs : localRecent(s)).filter(item =>
    (s.view !== 'browser' || s.filter === 'All browsers' || item.browser === s.filter) &&
    [item.title,item.display,item.browser,item.url].join(' ').toLowerCase().includes(s.query.toLowerCase()));
  function visit(s, ws, item) {
    if (item && s.desk!==item.desk) {
      s.desks[s.desk]={ws:s.workspace,focus:s.focus,marked:s.marked};
      s.desk=item.desk;
      const saved=s.desks[s.desk];
      s.workspace=saved?.ws || ws;
      s.marked=(saved?.marked || []).filter(id=>win(s,id)?.desk===s.desk);
    }
    if (s.workspace !== ws) s.last[s.desk] = s.workspace;
    s.workspace = ws;
    const target = item || localRecent(s).find(w=>w.workspace === ws);
    if (target) {
      target.minimized = false;
      if (layout(s,ws).zoom) changeLayout(s,ws).zoom = target.group;
    }
    focus(s,target);
  }

  // Undo snapshots are confined to the active desk and discarded when its inventory changes.
  function remember(s) {
    const history = s.history[s.desk];
    history.push(copy({workspace:s.workspace, focus:s.focus, items:deskItems(s),
      layouts:Object.fromEntries(workspaces.map(ws=>[ws,layout(s,ws)]))}));
    if (history.length > 12) history.shift();
  }

  function assign(s, items, ws, follow = false) {
    if (!workspaces.includes(ws) || !items.length) return 'Choose a window and a destination.';
    const moving = items.filter(w=>w.workspace !== ws);
    if (!moving.length) return 'These windows are already on workspace ' + ws + '.';
    remember(s);
    for (const w of moving) {
      w.group = Math.max(0,...groupIDs(s,ws)) + 1;
      w.workspace = ws;
      w.tabs = false;
    }
    if (follow) visit(s,ws,moving[0]);
    s.marked = [];
    return `Moved ${moving.length === 1 ? moving[0].title : moving.length + ' windows'} to ${s.desk} · ${ws}.`;
  }

  function direction(s, kind, dir) {
    const active = win(s);
    const prev = ['left','up'].includes(dir);
    const step = prev ? -1 : 1;
    const items = here(s).sort((a,b)=>a.group-b.group);
    const hereMonitor = monitor(s,s.workspace);
    const elsewhere = orderedWS(s).find(ws=>monitor(s,ws)!==hereMonitor);
    const otherDisplay = hereMonitor === 'Studio Display' ? 'MacBook Pro' : 'Studio Display';
    if (kind === 5) {
      remember(s);
      changeLayout(s).monitor = otherDisplay;
      return `Workspace ${s.workspace} moved to ${otherDisplay}.`;
    }
    if (kind === 6 || kind === 4) {
      if (!elsewhere) return 'There are no workspaces on the other display.';
      if (kind === 4) return assign(s,[active].filter(Boolean),elsewhere,true);
      visit(s,elsewhere);
      return 'Focused ' + otherDisplay + '.';
    }
    if (!active || items.length < 2) return 'Choose a workspace with neighboring windows.';
    const horizontal = ['left','right'].includes(dir);
    const groups = groupIDs(s);
    const idx = groups.indexOf(active.group);
    const peers = items.filter(w=>w.group===active.group);
    const order = dir.startsWith('order');
    const across = !order && horizontal !== !!layout(s).vertical;
    // At right angles to a stack, moving one window detaches it. A tab group travels together.
    if (kind===0 && across && peers.length>1 && !active.tabs) {
      remember(s);
      const position=active.group+(prev ? 0 : 1);
      items.forEach(w=>{ if (w.group>=position) w.group++; });
      active.group=position;
      changeLayout(s).zoom=0;
      return active.title + ' moved into a separate tile.';
    }
    let target;
    if (order) target = items[wrap(items.indexOf(active)+(dir==='order-prev' ? -1 : 1),items.length)];
    else if (across) {
      const group = groups[kind === 1 ? wrap(idx+step,groups.length) : idx+step];
      target = localRecent(s).find(w => w.workspace === s.workspace && w.group === group);
    } else {
      const pool = peers.length > 1 ? peers : items;
      target = pool[kind === 1 ? wrap(pool.indexOf(active)+step,pool.length) : pool.indexOf(active)+step];
    }
    if (!target || target===active) return 'No neighbor in that direction.';
    if (kind === 1) { visit(s,s.workspace,target); return 'Focused ' + target.title + '.'; }
    if (kind === 3) {
      if (active.group === target.group) return 'Both windows already share a group.';
      active.group = target.group;
      active.tabs = target.tabs;
      s.history[s.desk] = [];
      return 'Joined ' + target.title + '. Join cannot be undone.';
    }
    remember(s);
    if (active.group!==target.group) changeLayout(s).zoom=0;
    if (kind===0 && across && active.tabs) {
      const from = active.group, to = target.group;
      for (const w of items) {
        if (w.group === from) w.group = to;
        else if (w.group === to) w.group = from;
      }
    } else if (kind===0 && across && (target.tabs || items.filter(w=>w.group===target.group).length>1)) {
      active.group=target.group;
      active.tabs=target.tabs;
      s.windows.splice(s.windows.indexOf(active),1);
      s.windows.splice(s.windows.indexOf(target)+1,0,active);
      return active.title + ' moved into the neighboring group.';
    } else {
      [active.group,target.group] = [target.group,active.group];
      [active.tabs,target.tabs] = [target.tabs,active.tabs];
      const i = s.windows.indexOf(active), j = s.windows.indexOf(target);
      [s.windows[i],s.windows[j]] = [target,active];
    }
    if (layout(s).zoom) changeLayout(s).zoom = active.group;
    return kind === 0 ? 'Moved ' + active.title + ' ' + dir + '.' : 'Swapped with ' + target.title + '.';
  }

  function tabCommand(s,w,a) {
    const group = here(s).filter(item=>item.group===w.group);
    const groups = groupIDs(s);
    const side = a.endsWith('left') ? -1 : 1;
    if (layout(s).zoom || w.full) return 'Leave zoom or fullscreen before changing tabs.';
    if (a === 'tab-toggle') {
      if (group.length < 2) return 'Select a group of at least two windows.';
      remember(s);
      const show = !w.tabs;
      group.forEach(item=>{ item.tabs = show; });
      return show ? 'The group now shares one tab bar.' : 'Restored the original split.';
    }
    if (a.startsWith('tab-pop')) {
      if (!w.tabs || group.length < 2) return 'Choose a tab in a shared group.';
      remember(s);
      const index = w.group + (side === 1 ? 1 : 0);
      here(s).forEach(item => { if (item.group >= index) item.group++; });
      w.group = index;
      w.tabs = false;
      return 'Popped ' + w.title + ' into a new tile.';
    }
    const next = groups[groups.indexOf(w.group)+side];
    if (!next) return 'There is no group on that side.';
    remember(s);
    const previous = w.group;
    here(s).forEach(item => {
      if (item.group === previous) item.group = next;
      else if (item.group === next) item.group = previous;
    });
    return 'Moved the entire group ' + (side === 1 ? 'right.' : 'left.');
  }

  function companionAction(s,a,value) {
    const item = win(s);
    const ws = s.workspace;
    const modal = s.modal;
    const browser = s.view === 'browser';
    const closePrompt = () => { s.modal = null; s.query = ''; s.index = 0; };
    const reset = () => { closePrompt(); s.view = 'workspaces'; s.filter = 'All browsers'; s.mode = ''; };
    const prompt = (kind,source = ws) => { s.modal = {kind,source}; };
    const last = s.last[s.desk] || nextWS(s);
    const current = layout(s);
    const targets = markedItems(s);
    s.switching = false;
    s.pointer = '';
    if (a === 'open') {
      s.open = !s.open; reset(); s.marked = [];
      return s.open ? 'Companion opened with the working window still focused.' : 'Closed Companion.';
    }
    if (a === 'escape') {
      if (modal) { closePrompt(); return 'Dismissed the menu.'; }
      if (s.query) { s.query=''; s.index=0; return 'Cleared the search.'; }
      if (s.filter !== 'All browsers') { s.filter='All browsers'; s.index=0; return 'Showing all browsers.'; }
      if (s.mode || s.view !== 'workspaces') { reset(); return 'Back to workspaces.'; }
      if (s.marked.length) { s.marked=[]; return 'Selection cleared.'; }
      s.open = false;
      return 'Closed Companion.';
    }
    s.open = true;
    if (a==='browser-menu') {
      s.index=matched(s).findIndex(t=>t.id===value);
      if (s.index<0) { s.index=0; return 'This tab has already closed.'; }
      prompt(a,value);
      return 'Choose a browser tab action.';
    }
    if (modal?.kind==='browser-menu') s.modal=null;
    if (a === 'browser' || a === 'workspaces') {
      reset();
      if (a === 'browser' && value==='toggle' && browser) { s.open=false; return 'Closed browser search.'; }
      if (a === 'browser') { s.view='browser'; return 'Type a browser, title or URL. Recently used tabs come first.'; }
      return 'Back to workspaces.';
    }
    if (a === 'search' || a === 'filter' || a === 'close-tab') {
      if (!browser) reset();
      s.view = 'browser';
      if (a === 'filter') {
        const choices = ['All browsers','Ardia','Helium'];
        s.filter = choices.includes(value) ? value : choices[(choices.indexOf(s.filter)+1)%3];
        s.index = 0;
        return s.filter + ' · ' + matched(s).length + ' matches.';
      }
      if (a === 'search') {
        s.query = String(value ?? (s.query ? '' : 'lake')).slice(0,100); s.index = 0;
        return `${matched(s).length} matching tabs in ${s.filter}.`;
      }
      const tab = s.tabs.find(t=>t.id===value) || matched(s)[s.index];
      if (!tab) return 'No matching tab to close.';
      s.tabs = s.tabs.filter(t=>t.id!==tab.id);
      s.index = Math.min(s.index,Math.max(0,matched(s).length-1));
      if (tab.active) {
        const next = s.tabs.find(t=>t.browser===tab.browser);
        if (next) next.active=true;
      }
      return 'Closed ' + tab.title + ' in ' + tab.browser + '.';
    }
    if (a === 'refresh') {
      s.refreshCount = (s.refreshCount || 0)+1;
      return browser ? `Refreshed ${s.tabs.length} tabs from Ardia and Helium.` : 'Reloaded the sample Airframe configuration.';
    }
    if (a === 'find' || a === 'recent' || a === 'query') {
      if (a === 'recent' && s.view === 'recent') return companionAction(s,value === 'prev' ? 'prev' : 'next');
      reset(); s.view = a === 'recent' ? 'recent' : 'find';
      if (a !== 'recent') s.query = String(value ?? '').slice(0,100);
      else s.index = wrap(value === 'prev' ? -1 : 1,matched(s).length);
      return a === 'recent' ? 'Tab through recent windows, then press Return.' : `${matched(s).length} windows match on ${s.desk}.`;
    }
    if (a === 'next' || a === 'prev' || a === 'activate') {
      if (s.view === 'workspaces') {
        if (a === 'activate') { s.mode=''; s.open=false; return 'Closed Companion.'; }
        s.view = 'browser';
      }
      const results = matched(s);
      if (!results.length) return 'No matches. Clear the query or change the filter.';
      if (a !== 'activate') {
        const jump = value === 'row' ? (browser ? 3 : 1) : 1;
        s.index = wrap(s.index + (a === 'prev' ? -jump : jump),results.length);
        return results[s.index].title + ' · ' + (s.index + 1) + ' of ' + results.length;
      }
      const result = results.find(w=>w.id === value) || results[s.index];
      if (!result) return 'Choose a matching result.';
      if (browser) {
        let w = s.windows.find(w=>w.display===result.browser);
        if (!w) {
          w = {...windows.find(w=>w.display===result.browser),desk:s.desk,workspace:ws};
          s.windows.push(w);
        }
        for (const t of s.tabs) {
          if (t.browser===result.browser) t.active = t.id === result.id;
          if (t.age === 'now') t.age='1m ago';
        }
        result.age='now';
        s.tabs=[result,...s.tabs.filter(t=>t!==result)];
        visit(s,w.workspace,w);
      } else visit(s,result.workspace,result);
      reset(); s.open=false;
      return 'Focused ' + result.title + ' in ' + (result.browser || result.display) + '.';
    }
    if (s.view !== 'workspaces') reset();
    s.modal = null;
    if (a === 'desk') {
      const next = desks.includes(value) ? value : otherDesk(s);
      if (next === s.desk) return 'Already on ' + next + '.';
      s.desks[s.desk] = {ws,focus:s.focus,marked:s.marked};
      s.desk = next;
      const saved = s.desks[next] || {ws:'Z',marked:[]};
      s.workspace = saved.ws;
      s.marked = saved.marked.filter(id=>win(s,id)?.desk===next);
      const target = win(s,saved.focus);
      visit(s,saved.ws,target?.desk===next && target.workspace===saved.ws ? target : null);
      s.switching = true; s.mode='';
      return `Previewing ${next}. Commands resume when Airframe confirms the switch.`;
    }
    if (a === 'workspace' || a === 'back' || a === 'go' || a === 'summon' || a === 'rank') {
      if (a === 'rank') {
        value = s.pins[s.desk][Number(value)-1];
        if (!value) return 'No workspace pinned at that rank.';
      }
      if (['go','summon'].includes(a) && !value) {
        prompt(a); return 'Choose a workspace by name.';
      }
      const dest = a === 'back' ? last : workspaces.includes(value) ? value : nextWS(s,value==='prev');
      if (a === 'summon') {
        remember(s); changeLayout(s,dest).monitor = monitor(s,ws);
      }
      visit(s,dest);
      if (['go','rank'].includes(a)) s.open = false;
      return `Workspace ${dest} on ${monitor(s,dest)}.`;
    }
    if (a === 'workspace-menu' || a === 'window-menu') {
      prompt(a,value); return a === 'workspace-menu' ? 'Workspace actions for ' + value + '.' : 'Choose an action for this window.';
    }
    if (a === 'pin' || a === 'reorder-pin') {
      const pins = s.pins[s.desk], source = modal?.source || ws;
      const index = pins.indexOf(source);
      if (a==='reorder-pin' && index !== -1) {
        pins.splice(index,1);
        pins.splice(clamp(index+Number(value),0,pins.length),0,source);
        return 'Updated workspace pin order.';
      }
      if (index !== -1) { pins.splice(index,1); return 'Unpinned ' + source + '.'; }
      pins.push(source);
      return `Pinned ${source}. Press ${pins.length} to jump to it.`;
    }
    if (a === 'move-layout') {
      const from = modal?.source || ws;
      const empty = workspaces.filter(w=>w!==from && !here(s,w).length);
      if (!here(s,from).length || !empty.length) return 'Choose a populated workspace with an empty destination.';
      if (!value) {
        prompt(a,from); return 'Choose an empty workspace. The zoom and split proportions travel with the layout.';
      }
      if (!empty.includes(value)) return 'That destination is no longer empty.';
      remember(s);
      const display = monitor(s,value);
      here(s,from).forEach(w => { w.workspace=value; });
      s.layouts[workspaceKey(s,value)] = {...layout(s,from),monitor:display};
      s.layouts[workspaceKey(s,from)] = {monitor:monitor(s,from)};
      if (from === ws) visit(s,value,item);
      return `Moved the layout from ${from} to ${value}. Press U to move it back.`;
    }
    if (a === 'move-desk') {
      const w = win(s,value || (modal?.kind==='window-menu' ? modal.source : s.focus));
      if (!w) return 'Choose one window to send.';
      const dest = otherDesk(s);
      w.group = 1+Math.max(0,...s.windows.filter(t=>t.desk===dest && t.workspace===w.workspace).map(t=>t.group));
      w.desk = dest; w.tabs = false;
      s.marked = s.marked.filter(id=>id!==w.id);
      return `Sent only ${w.title} to ${dest} · ${w.workspace}. You stayed on ${s.desk}.`;
    }
    if (a === 'undo') {
      const entry = s.history[s.desk].pop();
      if (!entry) return 'No reversible changes on this desk.';
      if (entry.items.length !== deskItems(s).length || entry.items.some(old=>win(s,old.id)?.desk!==s.desk)) {
        s.history[s.desk] = [];
        return 'The set of windows changed. Airframe skipped this undo.';
      }
      s.windows = [...s.windows.filter(w=>w.desk!==s.desk),...entry.items];
      workspaces.forEach(key => {s.layouts[workspaceKey(s,key)] = entry.layouts[key];});
      s.workspace=entry.workspace; s.focus=entry.focus; s.marked=[];
      return 'Undid the last change on ' + s.desk + '.';
    }
    if (a === 'zoom' || a === 'next-group' || a === 'prev-group') {
      const groups = groupIDs(s);
      if (!item || groups.length < 2) return 'Group Zoom needs at least two groups.';
      const group = a==='zoom' ? Number(value || item.group) : groups[wrap(groups.indexOf(item.group)+(a==='next-group' ? 1 : -1),groups.length)];
      const target = localRecent(s).find(w=>w.workspace===ws && w.group===group);
      if (!target) return 'This group is no longer available.';
      if (a==='zoom') {
        remember(s);
        changeLayout(s).zoom = current.zoom===group ? 0 : group;
      }
      visit(s,ws,target);
      return layout(s).zoom ? `Group ${groups.indexOf(group)+1} fills the workspace. Its siblings are parked.` :
        (a==='zoom' ? 'Restored the original split.' : 'Focused ' + target.title + '.');
    }
    if (a === 'tabs') {
      if (!item) return 'Select a window first.';
      prompt('tabs'); return 'Edit the group around ' + item.title + '.';
    }
    if (a.startsWith('tab-') && item) return tabCommand(s,item,a);
    if (['mark','jump','pull'].includes(a)) {
      if (a === 'pull' && s.marked.length) return assign(s,targets,ws);
      s.mode = s.mode===a ? '' : a;
      return s.mode ? 'Choose a labeled window. Press Esc to leave this mode.' : 'Finished choosing windows.';
    }
    if (a === 'select' || a === 'mark-one') {
      const w = win(s,value);
      if (!w) return 'Choose a window.';
      if (s.mode==='mark' || a==='mark-one') {
        s.marked = s.marked.includes(w.id) ? s.marked.filter(id=>id!==w.id) : [...s.marked,w.id];
        return `${s.marked.length} marked. ${s.mode==='mark' ? 'Press Return, then M' : 'Press M'} to send the selection.`;
      }
      if (s.mode==='pull') { s.mode=''; return assign(s,[w],ws); }
      visit(s,w.workspace,w); s.open=false; s.mode='';
      return 'Focused ' + w.title + '.';
    }
    if (a === 'send' || a === 'follow' || a === 'drop') {
      s.mode='';
      if (!value) { prompt(a); return 'Choose the destination workspace.'; }
      const [to,fromID] = String(value).split(':');
      const moving = fromID && !s.marked.includes(fromID) ? [win(s,fromID)].filter(Boolean) : targets;
      return assign(s,moving,to,a==='follow');
    }
    if (a === 'save' || a === 'restore' || a === 'tidy') {
      if (a === 'save') {
        if (value == null) { prompt('save'); return 'Name this scene to save the window assignments.'; }
        const name = String(value).trim().slice(0,36) || 'Sierra';
        s.scenes[s.desk] ??= {};
        s.scenes[s.desk]['scene:' + name] = deskItems(s).map(w=>[w.id,w.workspace]);
        return `Saved “${name}” on ${s.desk}. Split ratios stay independent.`;
      }
      const scenes = s.scenes[s.desk] || {};
      if (a === 'restore' && !value) {
        if (!Object.keys(scenes).length) return 'Save a scene on this desk first with ⇧Y.';
        prompt('restore'); return 'Choose a saved scene.';
      }
      const entries = a==='tidy' ? deskItems(s).map(w=>[w.id,w.home]) : scenes['scene:' + value];
      if (!entries) return 'This scene is unavailable.';
      remember(s);
      let skipped=0, moved=0;
      for (const [id,dest] of entries) {
        const w = win(s,id);
        if (w?.desk!==s.desk) { skipped++; continue; }
        if (w.workspace!==dest) { w.group=Math.max(0,...groupIDs(s,dest))+1; w.workspace=dest; w.tabs=false; moved++; }
      }
      return `${a==='tidy' ? 'Tidy' : 'Scene restored'} · ${moved} moved, ${skipped} skipped.`;
    }
    if (a === 'commands' || a === 'category') {
      s.category = a === 'commands' ? (s.category + 1) % categories.length : Number(value);
      return categories[s.category][0] + ' commands. The arrows also accept H J K L.';
    }
    if (a === 'direction') {
      const [kind,dir] = value.split(':');
      return direction(s,Number(kind),dir);
    }
    if (a === 'pointer') {
      s.pointer = value; return 'Centered the sample pointer on the ' + value + '.';
    }
    if (a === 'preview') {
      s.preview=!s.preview; return s.preview ? 'Restored window previews.' : 'Showing window rows without Screen Recording access.';
    }
    if (a === 'raw' || a === 'launch') {
      if (!value) { prompt(a); return a==='raw' ? 'Choose a sample Airframe command.' : 'Choose a configured app shortcut.'; }
      if (a==='raw') {
        const command = sampleCommands.get(String(value).trim().replace(/\s+/g,' '));
        if (command) return companionAction(s,command);
        prompt(a);
        return 'Try one of the four sample commands.';
      }
      if (!['browser','helium','code','notes','mail','music'].includes(value)) return 'Choose a configured app.';
      // The fixture uses one window per app. Raise its existing instance even across desks.
      let w=s.windows.find(w=>w.app===value);
      if (!w) {
        const preset=windows.find(w=>w.app===value);
        w = {id:preset?.id || 'launch-'+value,app:value,display:names[value],title:preset?.title || 'On the trail',
          desk:s.desk,workspace:ws,home:preset?.home || ws,group:Math.max(0,...groupIDs(s))+1};
        s.windows.push(w);
      }
      visit(s,w.workspace,w); s.open=false;
      return 'Raised ' + w.display + '.';
    }
    if (a === 'last-focus') {
      const prev = localRecent(s)[1];
      if (!prev) return 'No previous window on this desk.';
      visit(s,prev.workspace,prev); return 'Focused ' + prev.title + '.';
    }
    if (a==='balance' || a==='flatten') {
      const source=modal?.kind==='workspace-menu' ? modal.source : ws;
      const members=here(s,source);
      if (!members.length) return 'Choose a populated workspace first.';
      remember(s);
      const l=changeLayout(s,source);
      l.zoom=0;
      l.width=0;
      if (a==='balance') return 'Balanced the groups on workspace ' + source + '.';
      members.sort((a,b)=>a.group-b.group).forEach((w,i)=>{w.group=i+1;w.tabs=false;});
      return 'Flattened workspace ' + source + ' into individual tiles.';
    }
    if (!targets.length) return 'Choose a populated workspace first.';
    if (a === 'close' || a === 'others') {
      const removed = a==='close' ? targets : here(s).filter(w=>w!==item);
      s.windows = s.windows.filter(w=>!removed.includes(w));
      s.history[s.desk]=[]; s.marked=[];
      return `Closed ${removed.length} sample windows. Closing cannot be undone.`;
    }
    if (['float','full','native','minimize','tiles','accordion','grow','shrink'].includes(a)) {
      remember(s);
      const l = changeLayout(s);
      if (['float','full','native','minimize'].includes(a)) {
        const field = a==='minimize' ? 'minimized' : a;
        targets.forEach(w=>{ w[field]=!w[field]; });
        if (a==='full') l.zoom=0;
        return `Updated ${targets.length} ${targets.length===1 ? 'window' : 'windows'} · ${a}.`;
      }
      if (a==='tiles' || a==='accordion') {
        l.vertical = l.mode === a || (!l.mode && a==='tiles') ? !l.vertical : false;
        l.mode = a;
        return (l.vertical ? 'Vertical ' : 'Horizontal ') + a + '.';
      }
      const amount = (a==='grow' ? 1 : -1)*Number(value || 50);
      l.width = clamp((l.width || 0) + (item?.group===groupIDs(s)[0] ? amount : -amount),-300,300);
      return `Adjusted the split by ${amount} points.`;
    }
    return '';
  }

  const compButton = (a,text,...rest) => button('companion-' + a,text,...rest);
  const input = (action, label, value='', props='') =>
    `<input class="afp-input" data-input="${action}" aria-label="${esc(label)}" placeholder="${esc(label)}" value="${esc(value)}" autocomplete="off" spellcheck="false" ${props}>`;
  function compDialog(s) {
    if (!s.modal) return '';
    const {kind,source} = s.modal;
    const w = kind === 'window-menu' ? win(s,source) : win(s);
    const cancel = compButton('escape','Cancel');
    const entry = (a,title,val,key='') => compButton(a,row(title,key),val,'afp-menu-choice');
    const menu = (title,controls,sub='') => dialog(title,`<div class="afp-menu">${controls}</div>`,cancel,sub);
    if (kind==='browser-menu') {
      const t=s.tabs.find(tab=>tab.id===source);
      return t ? menu(t.title,entry('activate','Switch to tab',t.id,'↵') + entry('close-tab','Close tab',t.id,'⌘W'),t.browser + ' · ' + t.url) : '';
    }
    if (kind==='window-menu' && w) return menu(w.title,
      entry('move-desk',`Move to ${otherDesk(s)} · Workspace ${w.workspace}`,w.id) +
      entry('mark-one',s.marked.includes(w.id) ? 'Remove from selection' : 'Add to selection',w.id,'⌘ click') +
      (w.workspace===s.workspace && groupIDs(s).length>1 ? entry('zoom',layout(s).zoom===w.group ? 'Restore split' : 'Zoom this group',w.group) : ''));
    if (kind==='workspace-menu') {
      const pins=s.pins[s.desk], index=pins.indexOf(source);
      return menu('Workspace ' + source,
        (here(s,source).length && workspaces.some(ws=>!here(s,ws).length) ? entry('move-layout','Move layout to…') : '') +
        entry('pin',index<0 ? 'Pin workspace' : 'Unpin workspace') +
        (index>0 ? entry('reorder-pin','Move pin earlier',-1) : '') +
        (index>=0 && index<pins.length-1 ? entry('reorder-pin','Move pin later',1) : '') +
        entry('go','Go to workspace',source) + entry('send','Send selection here',source,'⌥ click') +
        (here(s,source).length ? entry('balance','Balance sizes')+entry('flatten','Flatten tree') : ''));
    }
    if (kind==='tabs' && w) {
      const group = here(s).filter(t=>t.group===w.group);
      const groups=groupIDs(s);
      if (layout(s).zoom || w.full) return menu('Tabs',layout(s).zoom ? entry('zoom','Restore split',null,'Z') : entry('full','Leave fullscreen',null,'F'),'Leave zoom or fullscreen to edit this group.');
      return menu('Tabs',
        (group.length>1 ? entry('tab-toggle',w.tabs ? 'Restore split' : 'Show as tabs') : '') +
        (groups.indexOf(w.group)>0 ? entry('tab-move-left','Move group left') : '') +
        (groups.indexOf(w.group)<groups.length-1 ? entry('tab-move-right','Move group right') : '') +
        (w.tabs && group.length>1 ? entry('tab-pop-left','Pop out to left') + entry('tab-pop-right','Pop out to right') : '') +
        (group.length===1 && groups.length>1 ? entry('next-group','Select next group',null,'⌘ ]') : ''),
        group.length>1 ? `${group.length} windows share this group.` : 'Choose a group of two or more windows to show tabs.');
    }
    if (kind==='save') return dialog('Save scene',input('companion-save','Scene name','Sierra','maxlength="36"'),
      cancel+compButton('submit','Save scene',null,'afp-on'),'Save the workspace assignments on ' + s.desk + '.');
    if (kind==='restore') return menu('Restore scene',Object.keys(s.scenes[s.desk]).map(key=>entry('restore',key.slice(6),key.slice(6))).join(''));
    if (kind==='launch') return menu('Launch or raise',['browser','helium','code','notes','mail','music'].map(app=>
      compButton('launch',icon(app,27)+row(names[app],app==='music' ? 'P' : names[app][0]),app,'afp-menu-choice')).join(''));
    if (kind==='raw') return dialog('Run command',
      input('companion-raw','Airframe command','','maxlength="64"') +
      `<div class="afp-menu">${[...sampleCommands.keys()].map(cmd=>entry('raw',cmd,cmd)).join('')}</div>`,
      cancel+compButton('submit','Run',null,'afp-on'),'Type a sample command or choose one below.');
    const labels = {'move-layout':'Move layout from ' + source + ' to…',go:'Go to workspace',summon:'Summon to this monitor',send:'Send to workspace',follow:'Send and follow'};
    return menu(labels[kind] || 'Select workspace', workspaces.filter(ws=>kind!=='move-layout'||(ws!==source&&!here(s,ws).length)).map(ws=>
      entry(kind,`Workspace ${ws}  ·  ${monitor(s,ws)}`,ws,ws)).join(''),
      kind==='move-layout' ? 'Only empty destinations on ' + s.desk + ' are eligible.' : '');
  }

  function workspaceCard(s,ws) {
    const active = s.workspace === ws, items=here(s,ws).sort((a,b)=>a.group-b.group), l=layout(s,ws);
    const groups = groupIDs(s,ws), grouped=groups.length>1;
    const pin = s.pins[s.desk].indexOf(ws);
    const map = active && grouped ? `<div class="afp-groups">
      ${groups.map((group,i)=>{
        const members=items.filter(w=>w.group===group);
        const first=localRecent(s).find(w=>members.includes(w));
        const width = groups.length===2 ? 50 + (l.width || 0)*(i ? -1 : 1)/10 : 1;
        return compButton('zoom',icon(first.app,23) + `<b>${esc(first.display)}${members.length>1 ? ' ×'+members.length : ''}</b>` +
          (members.length>1 ? glyph('stack',18) : '') + (l.zoom===group ? ' ↗' : ''),group,
          'afp-group' + on(group===win(s)?.group),l.zoom===group ? 'Restore split' : 'Zoom group ' + (i+1),`style="flex:${width}"`);
      }).join('')}</div>
      <div class="afp-group-actions">${compButton('prev-group',row('‹ Previous','⌘['))}
        ${compButton('zoom',row(l.zoom ? 'Restore split' : 'Zoom group','Z'))}${compButton('next-group',row('Next ›','⌘]'))}</div>` : '';
    const tile = w => {
      const marked = s.marked.includes(w.id), parked=l.zoom && l.zoom!==w.group;
      const label = s.mode ? keycap(hint(s,w)) : '';
      const state = w.minimized ? 'Minimized' : w.float ? 'Floating' : w.native ? 'Native full' : w.full ? 'Fullscreen' : w.tabs ? 'Tab' : w.display;
      const title = `<span class="afp-tile-info">${icon(w.app,28,true)}<span class="afp-grow"><b>${esc(w.title)}</b><small>${esc(state)}</small></span>${label}${marked ? glyph('check') : ''}</span>`;
      return compButton('select',(active && s.preview && items.length<=4 ? thumbnail(w.app,w.title) : '') + title,
        w.id,'afp-tile' + (s.focus===w.id ? ' afp-focused' : '') + (marked ? ' afp-marked' : '') + (parked ? ' afp-parked' : ''),
        `${w.display} · ${w.title}${parked ? ' · Parked by zoom' : ''}`,`data-window="${w.id}" draggable="true"`);
    };
    return `<div class="afp-card ${active ? 'afp-current' : ''}" data-workspace="${ws}">
      <div class="afp-card-top">${compButton('go',`${keycap(ws)} ${glyph('display',19)} ${monitor(s,ws)}${pin===-1 ? '' : ' ' + glyph('pin',16) + (pin+1)}`,ws,'afp-card-title','Go to workspace ' + ws)}
        <span class="afp-grow"></span>${active ? `<span>${l.vertical ? 'Vertical' : 'Horizontal'} ${l.mode || 'tiles'}</span>` : ''}
        ${active && items.length ? compButton('tabs','Tabs  ⌄') : ''}${compButton('workspace-menu','•••',ws,'afp-more','Workspace ' + ws + ' actions')}</div>
      ${map}<div class="afp-tiles ${items.length>4 || !s.preview || !active ? 'afp-rows' : ''}">
        ${items.length ? items.map(tile).join('') : `<span class="afp-empty">No windows · Drop a window here</span>`}
      </div></div>`;
  }

  function commandPad(s) {
    return `<div class="afp-panel-column">
      <div class="afp-block afp-pad">
        <div class="afp-pad-label"><b>Direction</b><span>Arrows or H J K L</span></div>
        ${directions.map(([label,mod],i)=>`<div class="afp-pad-row">
          <span>${label}</span><b>${mod}</b>${['left','down','up','right'].map((dir,j)=>
            compButton('direction','←↓↑→'[j],i + ':' + dir,'',label + ' ' + dir)).join('')}</div>`).join('')}
      </div>
      <div class="afp-block afp-catalog">
        <div class="afp-segments">${categories.map(([label],i)=>compButton('category',label,i,on(s.category===i))).join('')}</div>
        <div class="afp-choices">${categories[s.category][1].map(([a,label,key])=>compButton(a,row(label,key))).join('')}</div>
      </div></div>`;
  }

  function companionResults(s) {
    const browser = s.view==='browser';
    const recent = s.view==='recent';
    const matches = matched(s);
    const head = browser ? 'Browser tabs' : recent ? 'Recent windows' : 'Find window';
    const card = (t,i) => {
      if (!browser) return compButton('activate',`${icon(t.app,38,true)} <b>${esc(t.title)}</b>
        <span class="afp-grow"></span><span>${esc(t.display)} · Workspace ${t.workspace}</span>`,t.id,'afp-result'+on(i===s.index));
      const host = t.url.split('/')[0];
      const picture = t.age ? thumbnail(t.app,t.title) : `<span class="afp-favicon"><b>${host[0].toUpperCase()}</b>${host}</span>`;
      return `<div data-browser-tab="${t.id}" class="afp-browser-tile ${i===s.index ? 'afp-focused' : ''}">
        ${compButton('activate',`<span class="afp-tab-picture">${picture}${t.active ? '<span>active</span>' : ''}</span><b>${esc(t.title)}</b>
          <span class="afp-site">${icon(t.app,18)} ${t.browser} <span>${host}</span><em>${t.age}</em></span>`,t.id,'afp-tab-card',t.browser+' · '+t.url)}
        ${compButton('close-tab','×',t.id,'afp-close-tab','Close ' + t.title)}</div>`;
    };
    return `<div class="afp-comp-head">
      <strong>${head}</strong>
      ${recent ? '<span class="afp-grow"></span>' : `<label class="afp-field">${glyph('find')}${input(browser ? 'companion-search' : 'companion-query',
        browser ? 'Search titles, URLs or browser names' : 'Search titles or apps',s.query,'maxlength="100"')}</label>`}
      <small>${matches.length} of ${browser ? s.tabs.length : deskItems(s).length}</small>
      ${browser ? compButton('refresh',glyph('refresh'),null,'','Refresh browser tabs') : ''}
      ${compButton('workspaces',glyph('desk')+' Workspaces')}</div>
      ${browser ? `<div class="afp-sources">${['All browsers','Ardia','Helium'].map(label=>
        compButton('filter',(label==='All browsers' ? glyph('browse') : icon(label==='Ardia' ? 'browser' : 'helium',22)) + label + ' ' + keycap(s.tabs.filter(t=>label==='All browsers'||t.browser===label).length),label,on(s.filter===label))).join('')}
        <span class="afp-grow"></span>${glyph('clock',19)} Recently used first</div>` : ''}
      <div class="afp-results ${browser ? 'afp-browsers' : ''}">${matches.length ? matches.map(card).join('') :
        `<div class="afp-empty">${browser ? 'No tabs match' : 'No windows match'} ${compButton('escape','Go back')}</div>`}</div>
      <div class="afp-comp-foot">${compButton('prev',keycap('←')+' Previous')}${compButton('next',keycap('→')+' Next')}
        ${compButton('activate',keycap('↵')+' Open') }${browser ? compButton('close-tab',keycap('⌘W')+' Close tab') : ''}
        <span class="afp-grow"></span>${compButton('escape',keycap('Esc')+' Back')}</div>`;
  }

  function companionView(s) {
    if (!s.open) return launcher(s,'Companion','⌥ ↵',compButton('browser',row('Browser tabs','⌥ ⇧ ↵')));
    if (s.view!=='workspaces') return `<section class="afp-comp afp-glass">${companionResults(s)}</section>${compDialog(s)}`;
    const w=win(s), zoom=layout(s).zoom;
    const heading = s.mode ? {mark:'Select windows',pull:'Pull window here',jump:'Jump to window'}[s.mode] : w?.display || 'Workspace ' + s.workspace;
    const sub = s.mode==='mark' ? 'Type labels, then press Return' : s.mode ? 'Click a window or type its label' : w?.title || 'No windows here';
    const others = orderedWS(s).filter(ws=>ws!==s.workspace && (here(s,ws).length || s.pins[s.desk].includes(ws)));
    const empty = workspaces.filter(ws=>ws!==s.workspace && !others.includes(ws));
    return `<section class="afp-comp afp-glass ${s.switching ? 'afp-switching' : ''}">
      <div class="afp-comp-head">${icon(w?.app || 'airframe',47)}<div class="afp-who"><strong>${esc(heading)}</strong><small>${esc(sub)}</small></div>
        <span class="afp-tag">Workspace ${s.workspace}</span>${zoom ? `<span class="afp-tag">Zoom · ${groupIDs(s).indexOf(zoom)+1} / ${groupIDs(s).length}</span>` : ''}
        <span class="afp-manager">${glyph('stack')} Airframe</span><span class="afp-grow"></span>
        ${compButton('find',glyph('find')+row('Find','/'))}${compButton('browser',glyph('browse')+row('Browser tabs','⇧B'))}
        ${compButton('escape','×',null,'afp-x','Close or go back')}</div>
      <div class="afp-desks">${glyph('desk')} Desks
        ${desks.map(d=>compButton('desk',(d===s.desk ? glyph('check',19) : '')+d,d,on(d===s.desk))).join('')}
        <span class="afp-grow"></span><span class="afp-preview-label">Previewing ${s.desk}…</span>
        ${compButton('desk',keycap('⌃[')+keycap('⌃]')+' Switch desk')}</div>
      <div class="afp-editor"><div class="afp-workspaces">
        ${workspaceCard(s,s.workspace)}<div class="afp-secondaries">${others.map(ws=>workspaceCard(s,ws)).join('')}</div>
        ${empty.length ? `<div class="afp-unused">${empty.map(ws=>compButton('workspace',keycap(ws)+' Empty workspace',ws,'','Go to workspace ' + ws,`data-workspace="${ws}"`)).join('')}</div>` : ''}
      </div>${commandPad(s)}</div>
      <div class="afp-comp-foot">
        ${s.marked.length ? compButton('send',row('Send '+s.marked.length+' selected','M'),null,'afp-on') : compButton('mark',keycap('⌘ click')+' Select')}
        ${compButton('send',keycap('⌥ click')+' Send')}<span>Drag to move</span>${compButton('window-menu',keycap('Right-click')+' More',s.focus,'','Window actions',w ? '' : 'disabled')}
        <span class="afp-grow"></span>${compButton('undo',keycap('U')+' Undo')}${compButton('escape',keycap('Esc')+' Back')}</div>
      ${s.pointer ? `<span class="afp-pointer afp-point-${s.pointer}">➤</span>` : ''}</section>${compDialog(s)}`;
  }

  // Agent Terminal -------------------------------------------------------------
  function shell(id,name='',status='',pin='',mode='shell') {
    return {id,name,status,pin,mode,pane:0,cleared:[false,false],
      session:'817a24bc-50b1-4daa-9500-' + String(id).padStart(12,'0')};
  }
  const matches = (s,t) => !t.pin || t.pin===s.desk || t.pin===context(s);
  const tabName = (s,t) => t.name || 'Shell ' + (s.shells.indexOf(t)+1);
  const activeTab = s => s.shells.find(t=>t.id===s.selected);
  const tabByID = (s,id) => s.shells.find(t=>t.id===Number(id));
  const signals = {'needs-input':['?','Needs input'],done:['✓','Done'],failed:['!','Failed']};
  function opening(s) {
    return s.shells.find(t=>t.id===s.remembered[context(s)] && matches(s,t)) ||
      s.shells.find(t=>t.pin===context(s)) || s.shells.find(t=>t.pin===s.desk) ||
      s.shells.find(t=>t.id===s.selected && !t.pin) || s.shells.find(t=>!t.pin);
  }
  function selectShell(s,t) {
    if (!t) return 'No matching tab in this context.';
    s.selected=t.id;
    if (matches(s,t)) s.remembered[context(s)]=t.id;
    s.open=true;
    return tabName(s,t) + ' · ' + (t.pin ? 'Pinned to ' + t.pin : 'Shared across desks') + '.';
  }
  function addShell(s) {
    if (s.shells.length>=9) return 'Nine tabs are already open. Close one before starting another.';
    const current=activeTab(s);
    const pin = current?.pin && matches(s,current) ? current.pin : s.shells.length && !opening(s) ? s.desk : '';
    const tab=shell(++s.counter,'','',pin);
    s.shells.push(tab);
    return selectShell(s,tab);
  }
  function terminalDeck(s,a,value) {
    if (!s.deck) {
      s.deck = {...init('deck'), rail:true, selection:s.focus};
      shareWindows(s,s.deck);
      s.deck.windowless=(s.windowless || ['music','photos']).filter(app=>!s.windows.some(w=>w.app===app));
    }
    const msg=act(s.deck,'deck-'+a,value);
    if (!s.deck.open) {
      shareWindows(s.deck,s);
      s.windowless=s.deck.windowless;
      s.deck=null;
      return msg + ' The selected shell stayed open.';
    }
    return msg;
  }
  function signalTab(s,tab,status) {
    tab.status=status==='clear' ? '' : status;
    tab.signal=status;
    tab.note='';
    return tabName(s,tab)+' · '+(signals[status]?.[1] || 'Status cleared')+(s.open ? '.' : '. The terminal stays hidden.');
  }

  // This is a fixed vocabulary for the lesson. Never evaluate, save or echo arbitrary input.
  function sampleCommand(s,tab,line) {
    const command=String(line || '').trim().replace(/\s+/g,' ');
    const reply=message=>{ tab.note=message; tab.signal=''; tab.cleared[0]=true; return message; };
    if (command==='herdr' || command==='h') return terminalAction(s,'herdr');
    if (command==='clear') return terminalAction(s,'clear-pane');
    if (command==='swift test') {
      tab.tests=true; tab.cleared[0]=false; tab.signal=''; tab.note='';
      return 'Sierra · 18 sample tests passed.';
    }
    const match=command.match(/^(?:airframe|\.\/dist\/airframe|"\$AIRFRAME_CLI"|\$AIRFRAME_CLI) agent-terminal(?: (.+))?$/);
    if (!match) return reply('Try swift test, herdr or airframe agent-terminal status needs-input.');
    const args=match[1] || '';
    const action=new Map([['','toggle'],['new-tab','new'],['next','next'],['prev','prev'],['next-waiting','waiting'],
      ['rename','rename'],['reload-config','reload']]).get(args);
    if (action) return terminalAction(s,action);
    if (/^[1-9]$/.test(args)) return terminalAction(s,'select',args);
    const status=args.match(/^status (needs-input|done|failed|clear)(?: --tab ([a-fA-F0-9-]+))?$/);
    if (!status) return reply('Use status needs-input, done, failed or clear. Add --tab and a number or session ID to choose a shell.');
    const ref=status[2];
    const target=!ref ? tab : /^[1-9]$/.test(ref) ? s.shells[Number(ref)-1] : s.shells.find(t=>t.session===ref.toLowerCase());
    if (!target) return reply('No running shell matches that tab number or session ID.');
    const message=signalTab(s,target,status[1]);
    return target===tab ? message : reply(message);
  }

  function terminalAction(s,a,value) {
    if (a.startsWith('via-')) return terminalDeck(s,a.slice(4),value);
    if (s.deck && a==='cancel') return terminalDeck(s,'cancel');
    s.deck=null;
    const modal=s.modal;
    const current=activeTab(s);
    const tab=tabByID(s,modal?.id) || current;
    const index=s.shells.indexOf(current);
    s.modal=null;
    s.zoomIn=false;
    if (a==='companion' || a==='browser') {
      if (!current) return 'Open a new shell first.';
      s.open=true;
      s.companion ||= {...init('companion'),open:false};
      shareWindows(s,s.companion);
      const target=a==='browser' ? 'companion-browser' : 'companion-open';
      return act(s.companion,target,'toggle');
    }
    if (s.companion?.open) s.companion.open=false;
    if (a==='toggle') {
      if (s.open) {
        s.open=false;
        return `${s.shells.length} shells still running. Reopen to restore scrollback.`;
      }
      s.zoomIn=true;
      return opening(s) ? selectShell(s,opening(s)) : addShell(s);
    }
    if (a==='desk' || a==='workspace') {
      if (a==='desk') s.desk=desks.includes(value) ? value : otherDesk(s);
      else s.workspace=s.workspace==='Z' ? '3' : 'Z';
      focus(s,here(s)[0]);
      return context(s) + (s.open ? ' · Kept the visible shell selected.' : ' · Reopen to follow pins and remembered tabs.');
    }
    if (a==='cancel') return modal ? 'Cancelled. Your shell is still running.' : 'No prompt open.';
    if (a==='new') return addShell(s);
    if (a==='waiting' || a==='next' || a==='prev') {
      const dir = a==='prev' ? -1 : 1;
      for (let n=1;n<=s.shells.length;n++) {
        const t=s.shells[wrap(index+n*dir,s.shells.length)];
        if (matches(s,t) && (a!=='waiting' || t.status==='needs-input')) return selectShell(s,t);
      }
      return a==='waiting' ? 'No agent is waiting on this desk and workspace.' : 'No tabs match this context.';
    }
    if (a==='select') {
      const pos = value ? Number(value)-1 : (index+1)%s.shells.length;
      return selectShell(s,s.shells[pos]);
    }
    if (a==='confirm') {
      if (modal?.kind!=='close' || !current) return 'Use End shell first to review which tab will close.';
      const name=tabName(s,current);
      s.shells.splice(index,1);
      const neighbors=[...s.shells.slice(index),...s.shells.slice(0,index).reverse()];
      for (const k of Object.keys(s.remembered)) if (s.remembered[k]===current.id) delete s.remembered[k];
      if (!neighbors.length) { s.open=false; s.selected=null; }
      else selectShell(s,neighbors.find(t=>matches(s,t)) || s.shells[0]);
      return `Ended ${name}. Its session ID has expired.`;
    }
    if (a==='reload') {
      s.reloads++;
      return `Requested a Ghostty config reload in ${s.shells.length} tabs. Shells keep running.`;
    }
    if (!tab) return 'Open a new shell first.';
    if (['needs-input','failed','done','clear'].includes(a)) return signalTab(s,tab,a);
    if (a==='run') return sampleCommand(s,tab,value);
    s.open=true;
    switch (a) {
      case 'deck':
        terminalDeck(s,value==='all' ? 'open-all' : 'open',value);
        return 'Choose a window under the terminal. The running shell stays selected.';
      case 'menu': {
        const target = s.shells[Number(value)-1] || current;
        s.modal={kind:'menu',id:target.id};
        return 'Choose how ' + tabName(s,target) + ' follows desks and workspaces.';
      }
      case 'rename': {
        if (value==null) {
          s.modal={kind:'rename',id:tab.id};
          return 'Type a tab name. Submit an empty name to restore the number.';
        }
        tab.name=String(value).trim().replace(/\s+/g,' ').slice(0,40);
        return 'Tab renamed to ' + tabName(s,tab) + '.';
      }
      case 'rename-at':
        s.modal={kind:'rename',id:(s.shells[Number(value)-1] || current).id};
        return 'Rename this tab.';
      case 'close':
        s.modal={kind:'close',id:current.id};
        return 'Return ends this shell. Escape keeps it running.';
      case 'pin-workspace':
      case 'pin-desk':
      case 'share': {
        const pin = a==='share' ? '' : a==='pin-desk' ? s.desk : context(s);
        tab.pin=pin;
        for (const [place,id] of Object.entries(s.remembered)) {
          const fits=pin && (place===pin || place.startsWith(pin + ' · '));
          if ((id===tab.id && pin && !fits) || (id!==tab.id && fits && (a==='pin-workspace' || !tabByID(s,id)?.pin))) delete s.remembered[place];
        }
        if (current===tab) s.remembered[context(s)]=tab.id;
        return tabName(s,tab) + (pin ? ' pinned to ' + pin + '.' : ' shared across desks.');
      }
      case 'session':
        s.modal={kind:'session',id:tab.id};
        return 'The session ID follows this shell even if its tab number changes.';
      case 'resize': {
        const [width,height] = value ? String(value).split('x').map(Number) : s.width===819 ? [1030,594] : [819,499];
        s.width = clamp(Math.round(width) || 819,690,1150);
        s.height = clamp(Math.round(height) || 499,414,602);
        return `${s.width} × ${s.height} pt · Centered and remembered for this display.`;
      }
      case 'frame': s.modal={kind:'frame'}; return 'Adjust the focus outline and shadow independently.';
      case 'frame-apply': {
        const [border,shadow] = String(value).split(',').map(Number);
        s.border=clamp(Math.round(border)||0,0,6); s.shadow=clamp(Math.round(shadow)||0,0,100);
        return `${s.border} pt outline · ${s.shadow}% shadow.`;
      }
      case 'herdr':
        tab.mode='herdr'; tab.pane=0; tab.cleared=[false,false]; tab.signal='';
        return 'Herdr is running. Select either pane, then press ⌘K to clear it.';
      case 'pane':
        tab.pane=Number(value)===1 ? 1 : 0;
        return (tab.pane ? 'Preview' : 'Checks') + ' pane focused.';
      case 'clear-pane':
        tab.cleared[tab.pane]=true; tab.signal=''; tab.note='';
        return tab.mode==='herdr' ? 'Cleared just the focused pane. The other pane and both shells are intact.' : 'Cleared the visible shell. Its process is still running.';
    }
  }

  const termButton = (a,text,...rest) => button('terminal-' + a,text,...rest);
  const signalIcon = t => t.status ? `<span class="afp-signal afp-${t.status}" title="${signals[t.status][1]}">${signals[t.status][0]}</span>` : '';
  function terminalDialog(s) {
    if (!s.modal || s.modal.kind==='close') return '';
    const {kind,id}=s.modal;
    const tab=tabByID(s,id) || activeTab(s), name=tabName(s,tab);
    const cancel=termButton('cancel','Cancel');
    if (kind==='menu') {
      const choice=(a,label,selected=false) => termButton(a,esc(label)+(selected ? glyph('check') : ''),null,'afp-menu-choice');
      return dialog(name,`<div class="afp-menu">
        ${choice('rename','Rename Tab…')}
        ${choice('pin-workspace','Pin to ' + context(s),tab.pin===context(s))}
        ${choice('pin-desk','Pin to ' + s.desk,tab.pin===s.desk)}
        ${choice('share','Share across desks',!tab.pin)}
        ${choice('session','Copy Session ID…')}
        ${tab.status ? choice('clear','Clear Status') : ''}
        ${tab.id===s.selected ? choice('close','Close Tab…') : ''}</div>`,cancel,tab.pin ? 'Pinned to ' + tab.pin : 'Shared across desks');
    }
    if (kind==='rename') return dialog('Rename Tab',input('terminal-rename','Shell ' + (s.shells.indexOf(tab)+1),tab.name,'maxlength="40"'),
      cancel+termButton('submit','Rename',null,'afp-on'),'Clear the field to restore the numbered label.');
    if (kind==='session') return dialog('Session ID',input('terminal-session-id','Session ID',tab.session,'readonly')+
      `<code class="afp-code">"$AIRFRAME_CLI" agent-terminal status done <wbr>--tab ${tab.session}</code>`,
      termButton('copy-id','Copy ID') + termButton('cancel','Done',null,'afp-on'),name + ' · This sample ID expires when the shell closes.');
    if (kind==='frame') {
      const range = (label,name,current,max,unit)=>`<label class="afp-range">${label}<input type="range" min="0" max="${max}" value="${current}" data-frame="${name}"><output>${current}${unit}</output></label>`;
      return dialog('Terminal frame',range('Outline','border',s.border,6,' pt') + range('Shadow','shadow',s.shadow,100,'%'),
        cancel+termButton('frame-apply','Defaults','4,45')+termButton('submit','Apply',null,'afp-on'),'Set either value to zero to switch it off.');
    }
    return '';
  }

  function terminalContent(s,t) {
    const prompt = `<span class="afp-prompt">~/sierra <i>❯</i></span> `;
    const cursor = `<span class="afp-cursor"></span>`;
    const signal = t.signal ? `<div class="afp-command">${prompt}"$AIRFRAME_CLI" agent-terminal status <b>${t.signal}</b></div>` : '';
    if (t.mode==='herdr') {
      const pane = (n,title,lines) => termButton('pane',`<span class="afp-pane-title">${n+1}  ${title}</span>${t.cleared[n] ?
        `<span>${prompt}${cursor}</span>` : lines.map(l=>`<span>${l}</span>`).join('')}`,n,'afp-pane'+on(n===t.pane));
      return `<div>${prompt}herdr</div>
        <div class="afp-herdr">
          ${pane(0,'Checks',['swift test','<b>✓  TrailCardTests</b>','<b>✓  ElevationTests</b>','<b>✓  RouteMapTests</b>','18 tests passed'])}
          ${pane(1,'Preview',['npm run dev','<b>Ready in 320 ms</b>','http://localhost:5173','<i>Watching 18 files</i>','<i>2 routes generated</i>'])}
        </div>${signal || `<div class="afp-terminal-hint">${termButton('clear-pane',keycap('⌘K')+' Clear focused pane')}<span>2 panes · Herdr</span></div>`}`;
    }
    const content = {
      1:`<div>${prompt}swift test</div><br><b>✓ TrailCardTests</b><br><b>✓ ElevationTests</b><br><b>✓ RouteMapTests</b><br><br>18 tests passed · 0 failures`,
      3:`<div>${prompt}swift build -c release</div><br>Building for production…<br><b>✓ Linked Sierra</b><br><br><i>Review the preview before publishing.</i>`,
      4:`<div>${prompt}npm run preview</div><br><span class="afp-error">Port 4173 is in use.</span><br>Try another port, or stop the other preview.`
    };
    const transcript = t.note ? esc(t.note) : t.cleared[0] ? '' : content[t.tests ? 1 : t.id] || '';
    return `<div class="afp-transcript">${transcript}</div>${signal}
      <label class="afp-command-line">${prompt}<input data-prompt aria-label="Simulated shell prompt" placeholder="Type help for sample commands" spellcheck="false" maxlength="160" autocomplete="off" autocorrect="off" autocapitalize="off"></label><div class="afp-terminal-hint">${termButton('herdr',glyph('shell')+' Run Herdr')}
        <span>${t.status ? signals[t.status][1] : 'Shell running'}</span></div>`;
  }

  function terminalView(s) {
    if (!s.open) return launcher(s,'Agent Terminal','⌥ `',termButton('desk','Switch desk') + termButton('workspace','Workspace ' + (s.workspace==='Z' ? '3' : 'Z')) +
      (s.waitingCount ? termButton('waiting',`<span class="afp-signal afp-needs-input">?</span> ${s.waitingCount} waiting`) : ''));
    const t=activeTab(s);
    const strip = s.modal?.kind==='close' ?
      `<b>End ${esc(tabName(s,t))}?</b>${termButton('cancel',row('Cancel','Esc'))}${termButton('confirm',row('End shell','↵'),null,'afp-danger')}` :
      s.shells.map((tab,i)=>{
        const selected = tab===t, name=tabName(s,tab);
        const info=[name,signals[tab.status]?.[1],tab.pin ? 'Pinned to ' + tab.pin : 'Shared across desks','⌘' + (i+1)].filter(Boolean).join(' · ');
        return `<div class="afp-shell-tab ${selected ? 'afp-chosen' : ''}" data-shell="${i+1}">
          ${termButton('select',signalIcon(tab) + (tab.pin ? glyph('pin',17) : tab.status ? '' : glyph('shell',17)) +
            `<span>${esc(name)}</span>`,i+1,'afp-shell-name',info,`aria-pressed="${selected}"`)}
          ${selected ? termButton('close','×',null,'afp-shell-x','Close tab') : ''}</div>`;
      }).join('') + termButton('new','+',null,'afp-tab-plus','New shell',s.shells.length===9 ? 'disabled' : '');
    const nested=s.deck ? `<div class="afp-combo">${deckView(s.deck).replaceAll('data-action="deck-','data-action="terminal-via-')}</div>` : '';
    return `<section class="afp-terminal-wrap afp-center ${s.zoomIn ? 'afp-zoom-in' : ''}" style="width:${s.width}px;height:${s.height}px;--afp-border:${s.border}px;--afp-shadow:${s.shadow/100}">
      <div class="afp-strip afp-glass ${s.shells.length>5 ? 'afp-compact-strip' : ''}">${strip}</div>
      <div class="afp-screen"><div class="afp-shell">${terminalContent(s,t)}</div>
        <div class="afp-terminal-foot">
          ${termButton('menu',(t.pin ? glyph('pin',18) : glyph('browse',18)) + esc(t.pin || 'Shared') + '  ⌄',null,'','Tab menu')}
          <span class="afp-grow"></span>${s.reloads ? `<span>Config ×${s.reloads}</span>` : ''}
          ${termButton('companion',glyph('stack',18)+'<span>Companion</span>',null,'afp-overlay-link','Open Companion · ⌥ ↵')}
          ${termButton('browser',glyph('browse',18)+'<span>Browser tabs</span>',null,'afp-overlay-link','Find browser tabs · ⌥ ⇧ ↵')}
          ${termButton('desk',glyph('desk',18) + esc(context(s)),null,'','Switch desks')}
          ${termButton('toggle',keycap('⌥ `')+' Hide')}
        </div>
        ${termButton('resize',glyph('resize',20),null,'afp-handle','Drag to resize or click for the alternate size','data-resize')}
      </div></section>${terminalDialog(s)}${nested}`;
  }

  // Keys are returned to the host so shortcuts, playback and on-screen controls share one dispatcher.
  function key(s,e) {
    if (e.target?.closest?.('input,textarea,select,[contenteditable="true"]')) return null;
    if (s.companion?.open) return key(s.companion,e);
    const k=e.code || e.key, cmd=e.metaKey, alt=e.altKey, ctrl=e.ctrlKey, shift=e.shiftKey;
    const out=(action,value)=>action ? [s.id+'-'+action,value] : null;
    const enter=['Enter','NumpadEnter'].includes(k);
    const number=/^(Digit|Numpad)[0-9]$/.test(k) ? k.slice(-1) : '';
    if (s.id==='terminal' && s.deck) {
      const match = key(s.deck,e);
      return match && out('via-'+match[0].slice(5),match[1]);
    }
    if (e.type==='keyup') {
      if (s.id!=='deck' || !s.open) return null;
      if (k==='Space' && s.peek) return out('release-space');
      if (s.held && (/^Alt/.test(k) || (s.trigger.includes('⌘') ? /^Meta/ : /^Control/).test(k))) return out('release');
      return null;
    }
    if (s.id==='deck') {
      if (alt && (ctrl || cmd) && /^(Meta|Alt|Control)/.test(k) && !s.held) return out(ctrl ? 'open-all' : 'open','held');
      if (!s.open || s.pending) return null;
      if (k==='Escape') return out('cancel');
      if (s.review) return null;
      if (enter) return out('activate');
      if (k==='Space') return !e.repeat && !s.peek ? out('peek') : null;
      if (k==='Tab') return out(shift ? 'prev' : 'next');
      if (number) return out([null,'workspace','desk','all'][number]);
      if (k==='ArrowDown' || k==='ArrowUp') return out('next',k.slice(5).toLowerCase());
      return out(({ArrowLeft:'prev',ArrowRight:'next',KeyA:'toggle'})[k]);
    }
    if (s.id==='terminal') {
      if (k==='Escape') return out('cancel');
      if (s.modal) return s.modal.kind==='close' && enter ? out('confirm') : null;
      if (alt && k==='Backquote') return out(shift ? 'waiting' : 'toggle');
      if (!s.open) return null;
      if (alt && enter) return out(shift ? 'browser' : 'companion');
      if (alt && ctrl && /^(Control|Alt)/.test(k)) return out('via-open-all','held');
      if (alt && cmd && /^(Meta|Alt)/.test(k)) return out('deck','held');
      if (ctrl && k==='Tab') return out(shift ? 'prev' : 'next');
      if (cmd && shift) return out(({BracketLeft:'prev',BracketRight:'next',KeyR:'rename'})[k]);
      if (cmd && number && number!=='0') return out('select',number);
      return cmd ? out(({KeyT:'new',KeyW:'close',KeyK:'clear-pane'})[k]) : null;
    }
    if (k==='Escape') return out('escape');
    if (s.switching) return null;
    if (alt && enter) return out(shift ? 'browser' : 'open','toggle');
    if (!s.open) return null;
    if (s.modal) {
      const name=number || (k.startsWith('Key') ? k.slice(3) : '');
      const kind=s.modal.kind;
      if (['send','follow','go','summon','move-layout'].includes(kind) && workspaces.includes(name)) return out(kind,name);
      if (kind==='browser-menu') return enter ? out('activate',s.modal.source) : cmd && k==='KeyW' ? out('close-tab',s.modal.source) : null;
      if (kind==='launch') {
        const app=({A:'browser',B:'browser',H:'helium',C:'code',M:'mail',N:'notes',P:'music'})[name];
        return app ? out('launch',app) : null;
      }
      return null;
    }
    if (cmd && k==='KeyR') return out('refresh');
    if (s.view!=='workspaces') {
      if (s.view==='browser' && cmd && k==='KeyW') return out('close-tab');
      if (enter) return out('activate');
      if (k==='Tab') return out(shift ? 'prev' : 'next');
      if (k.startsWith('Arrow')) return out(['ArrowLeft','ArrowUp'].includes(k) ? 'prev' : 'next',/Up|Down/.test(k) ? 'row' : '');
      return null;
    }
    if (s.mode) {
      if (enter) return out(s.mode);
      const w=deskItems(s).find(t=>'Key'+hint(s,t)===k);
      return w ? out('select',w.id) : null;
    }
    if (enter) return out('activate');
    if (k==='BracketLeft' || k==='BracketRight') {
      const prev=k==='BracketLeft';
      if (cmd) return out(prev ? 'prev-group' : 'next-group');
      if (ctrl) return out('desk');
      return shift ? out('follow',nextWS(s,prev)) : out('workspace',prev ? 'prev' : 'next');
    }
    const dir=({ArrowLeft:'left',ArrowDown:'down',ArrowUp:'up',ArrowRight:'right',KeyH:'left',KeyJ:'down',KeyK:'up',KeyL:'right'})[k];
    if (dir) {
      const kind=cmd ? (shift ? 5 : 4) : ctrl ? (alt ? 6 : 3) : alt ? 2 : shift ? 1 : 0;
      return out('direction',kind+':'+dir);
    }
    if (cmd || ctrl || alt) return null;
    if (number) return number==='0' ? out('balance') : out('rank',number);
    if (k==='KeyC') return out('pointer',shift ? 'monitor' : 'window');
    if (k==='Tab') return out('recent',shift ? 'prev' : 'next');
    if (k==='Equal' || k==='Minus') return out(k==='Equal' ? 'grow' : 'shrink',shift ? '200' : '50');
    if (k==='Comma' || k==='Period') return out('direction',(shift ? 2 : 1) + ':order-' + (k==='Comma' ? 'prev' : 'next'));
    if (k==='Backslash') return out('direction','5:right');
    if (shift) return out(({KeyB:'browser',KeyY:'save',KeyM:'follow',KeyX:'others',KeyF:'native',Semicolon:'raw'})[k]);
    return out(({KeyW:'go',KeyM:'send',KeyS:'summon',KeyB:'back',KeyD:'tidy',KeyT:'tiles',KeyA:'accordion',KeyO:'float',
      KeyR:'flatten',KeyG:'jump',KeyP:'pull',KeyV:'mark',KeyX:'close',KeyN:'minimize',KeyF:'full',KeyY:'restore',
      KeyZ:'zoom',KeyU:'undo',Backquote:'last-focus',Space:'launch',Slash:'find'})[k]);
  }

  function bind(container, dispatch, s) {
    if (s.companion?.open) s=s.companion;
    const root=container.querySelector('.afp-root.afp-'+s.id);
    if (!root) return;
    const fire=(a,v)=>dispatch(s.id+'-'+a,v);
    const stop=e=>{e.preventDefault(); e.stopPropagation();};
    const dialog = root.querySelector('[role="dialog"]');
    if (dialog) {
      for (const peer of dialog.parentNode.parentNode.children) {
        if (!peer.contains(dialog)) peer.inert=true;
      }
      dialog.tabIndex=-1;
      dialog.focus({preventScroll:true});
    }
    if (s.deck) root.querySelector('.afp-terminal-wrap').inert=true;
    const panel=root.querySelector('.afp-switching');
    if (panel) {
      panel.inert=true;
      setTimeout(()=>{if (panel.isConnected) { s.switching=false; panel.inert=false; panel.classList.remove('afp-switching'); }},410);
    }
    const display = root.closest('.af-display') || container;
    const prompt = root.querySelector('[data-prompt]');
    prompt?.addEventListener('keydown',e=>{
      if (e.isComposing) return;
      e.stopPropagation();
      if (e.key==='Escape') { e.preventDefault(); prompt.blur(); }
      else if (e.key==='Enter') {
        e.preventDefault();
        fire('run',prompt.value);
        if (!s.modal && !s.deck) display.querySelector('.afp-root [data-prompt]')?.focus({preventScroll:true});
      }
    });
    const field = s.modal?.kind==='browser-menu' ? null : root.querySelector('[data-input]');
    const submit = () => {
      if (field && !field.readOnly) dispatch(field.dataset.input,field.value);
      else if (s.modal?.kind==='frame') fire('frame-apply',[...root.querySelectorAll('[data-frame]')].map(e=>e.value).join(','));
    };
    if (field) {
      const search=field.dataset.input==='companion-search'||field.dataset.input==='companion-query';
      field.focus({preventScroll:true});
      if (search) {
        field.setSelectionRange(field.value.length,field.value.length);
        field.addEventListener('input',e=>{
          if (!e.isComposing) {
            const start=field.selectionStart, end=field.selectionEnd;
            submit();
            const updated=display.querySelector('.afp-root [data-input]');
            updated?.setSelectionRange(start,end);
          }
        });
      } else field.select();
      field.addEventListener('keydown',e=>{
        if (e.isComposing) return;
        e.stopPropagation();
        if (e.key==='Escape') { e.preventDefault(); fire(search ? 'escape' : 'cancel'); }
        else if (search && e.altKey && e.key==='Enter') {
          e.preventDefault(); fire(e.shiftKey ? 'browser' : 'open','toggle');
        } else if (e.key==='Enter') {
          e.preventDefault();
          if (search) fire('activate');
          else if (field.readOnly) fire('cancel');
          else submit();
        } else if (search && (e.key.startsWith('Arrow') || e.key==='Tab' || (e.metaKey && ['KeyR','KeyW'].includes(e.code)))) {
          const action=key(s,{code:e.code,shiftKey:e.shiftKey,metaKey:e.metaKey});
          if (action) { e.preventDefault(); dispatch(...action); }
        }
      });
    }
    for (const range of root.querySelectorAll('[data-frame]')) {
      range.addEventListener('input',()=>{
        const border=range.dataset.frame==='border';
        range.nextElementSibling.textContent=range.value+(border ? ' pt' : '%');
        root.querySelector('.afp-terminal-wrap').style.setProperty('--afp-'+range.dataset.frame,border ? range.value+'px' : Number(range.value)/100);
      });
      range.addEventListener('keydown',e=>{ if (e.key==='Escape') { stop(e); fire('cancel'); } });
    }
    root.addEventListener('click',e=>{
      const action=e.target.closest('[data-action]')?.dataset.action;
      if (action===s.id+'-submit') { stop(e); submit(); return; }
      if (action==='terminal-copy-id' && field?.readOnly) {
        stop(e);
        const copyButton=e.target.closest('button');
        field.focus({preventScroll:true});
        field.select();
        copyButton.textContent='Press ⌘C';
        if (e.isTrusted && navigator.clipboard?.writeText) {
          navigator.clipboard.writeText(field.value).then(()=>{ copyButton.textContent='Copied'; }).catch(()=>{});
        }
        return;
      }
      const tile=e.target.closest('[data-window]');
      const ws=e.target.closest('[data-workspace]');
      if (e.metaKey && tile) {stop(e); fire('mark-one',tile.dataset.window);}
      else if (e.altKey && ws) {stop(e); fire('send',ws.dataset.workspace);}
      else if (e.target.classList.contains('afp-shade')) {
        stop(e);
        if (s.id==='deck' || s.deck) fire((s.deck ? 'via-' : '')+'back');
        else fire(s.id==='companion' ? 'escape' : 'cancel');
      }
    },true);
    root.addEventListener('contextmenu',e=>{
      const tile=e.target.closest('[data-window]');
      const ws=e.target.closest('[data-workspace]');
      const tab=e.target.closest('[data-shell]');
      const browserTab=e.target.closest('[data-browser-tab]');
      if (!tile && !ws && !tab && !browserTab) return;
      stop(e);
      if (browserTab) fire('browser-menu',browserTab.dataset.browserTab);
      else if (tab) fire('menu',tab.dataset.shell);
      else if (tile) fire('window-menu',tile.dataset.window);
      else fire('workspace-menu',ws.dataset.workspace);
    });
    root.addEventListener('mousedown',e=>{
      const tab=e.target.closest('[data-shell]');
      if (tab && e.detail===2) { stop(e); fire('rename-at',tab.dataset.shell); }
    });

    if (s.id==='deck' || s.deck) {
      const deck=s.deck || s;
      const list=root.querySelector('.afp-list');
      if (deck.pending && list) {
        list.hidden=true;
        setTimeout(()=>{if (list.isConnected) { deck.pending=false; list.hidden=false; }},100);
      }
      const via=s.deck ? 'via-' : '';
      let timer, over;
      const clear=()=>{clearTimeout(timer); over=null;};
      root.addEventListener('pointermove',e=>{
        if (e.pointerType==='touch' || e.buttons || deck.review) return;
        const row=e.target.closest('[data-hover]');
        const id=row?.dataset.hover;
        if (over===id) return;
        clear();
        if (!id || (deck.hover && id===deck.selection)) return;
        over=id;
        // Navigation is immediate. Delay only the image, keeping the hit target in place.
        if (deck.selection!==id) {
          act(deck,'deck-highlight',id);
          const rows=[...root.querySelectorAll('[data-hover]')];
          for (const candidate of rows) {
            candidate.classList.toggle('afp-on',candidate===row);
            candidate.setAttribute('aria-pressed',String(candidate===row));
          }
          root.querySelector('.afp-counter').firstChild.textContent=String(rows.indexOf(row)+1)+' ';
        }
        if (!deck.access || deck.windowless.includes(id)) return;
        timer=setTimeout(()=>{if (root.isConnected && over===id) fire(via+'hover',id);},450);
      });
      root.addEventListener('pointerout',e=>{
        const item=e.target.closest('[data-hover]');
        if (!item || item.contains(e.relatedTarget)) return;
        clear();
        if (deck.hover && item.dataset.hover===deck.selection && root.isConnected) fire(via+'leave');
      });
      const peek=root.querySelector('[data-action$="-peek"]');
      peek?.addEventListener('pointerdown',()=>{
        let held=false;
        const delay=setTimeout(()=>{if (root.isConnected) { held=true; fire(via+'peek'); }},180);
        const release=()=>{
          clearTimeout(delay);
          document.removeEventListener('pointerup',release);
          document.removeEventListener('pointercancel',release);
          if (held && deck.peek) fire(via+'release-space');
        };
        document.addEventListener('pointerup',release);
        document.addEventListener('pointercancel',release);
      });
    }
    if (s.id==='companion') {
      let dragged;
      root.addEventListener('dragstart',e=>{
        dragged=e.target.closest('[data-window]')?.dataset.window;
        if (!dragged) return;
        e.dataTransfer.effectAllowed='move';
        e.dataTransfer.setData('text/plain',dragged);
      });
      root.addEventListener('dragover',e=>{
        const target=e.target.closest('[data-workspace]');
        if (!dragged || !target) return;
        e.preventDefault(); target.classList.add('afp-drop');
      });
      root.addEventListener('dragleave',e=>{
        const target=e.target.closest('[data-workspace]');
        if (target && !target.contains(e.relatedTarget)) target.classList.remove('afp-drop');
      });
      root.addEventListener('drop',e=>{
        const target=e.target.closest('[data-workspace]');
        if (!dragged || !target) return;
        stop(e); fire('drop',target.dataset.workspace+':'+dragged);
      });
      root.addEventListener('dragend',()=>{
        dragged=null;
        root.querySelectorAll('.afp-drop').forEach(el=>el.classList.remove('afp-drop'));
      });
    }
    const handle=root.querySelector('[data-resize]');
    handle?.addEventListener('pointerdown',e=>{
      const box=root.querySelector('.afp-terminal-wrap');
      const scale=box.getBoundingClientRect().width/s.width;
      const startX=e.clientX, startY=e.clientY;
      let size;
      handle.setPointerCapture(e.pointerId);
      handle.onpointermove=p=>{
        const dx=(p.clientX-startX)/scale, dy=(p.clientY-startY)/scale;
        if (!size && Math.abs(dx)+Math.abs(dy)<4) return;
        const w=clamp(Math.round(s.width+dx*2),690,1150), h=clamp(Math.round(s.height+dy*2),414,602);
        box.style.width=w+'px'; box.style.height=h+'px';
        size=w+'x'+h;
      };
      handle.onlostpointercapture=()=>{
        handle.onpointermove=null;
        if (size) fire('resize',size);
      };
    });
  }

  window.AirframePanels={chapters, init, act, render, bind, key, windowContent};
})();
