// A shorter cut for viewers who want a quick introduction before exploring the full guide.
'use strict';
module.exports=[
  ['open','Airframe',[
    ['', 'Every window in its place.', 'Meet Airframe, a window manager for the Mac.', {note:'A quick tour for macOS'}]
  ]],
  ['zoom','Group Zoom',[
    ['zoom','Make room for both', 'Zoom your notes and code together, right where they are.',{note:'Keep your split intact.'}]
  ]],
  ['tiles','Tiling',[
    ['focus-down grow','Resize a split','Move focus, then give your editor more room.',{keys:'⌥ J  then  ⌥ ⇧ ='}]
  ]],
  ['drag','Option drag',[
    ['short-drag','Pull out a column','Hold Option and drag to make a new column.',{drag:'short'}]
  ]],
  ['tabs','Window tabs',[
    ['toggle-tabs next-tab','Combine apps','Share a tile and switch apps with tabs.',{before:'toggle-tabs',keys:"⌥ ⇧ '  then  ⌥ J"}]
  ]],
  ['scroll','Scrolling',[
    ['center scroll-right','Scroll the strip','Center each column as you move through a scrolling workspace.',{before:'scroll-right',keys:'⌥ ⇧ .  then  ⌥ L'}]
  ]],
  ['pin','Pinned columns',[
    ['pin-left wheel-right','Keep a reference','Pin the guide while the other windows scroll past.',{keys:'Hyper ←  then  ⌥ wheel →'}]
  ]],
  ['spaces','Desks & displays',[
    ['switch-desk','Change desks','Give Home and Work independent layouts across displays.',{note:'Switch desks from Companion.'}]
  ]],
  ['deck','Window Deck',[
    ['deck-open-all deck-peek','Take a peek','Preview a window on any desk before switching.',{before:'deck-cancel',keys:'⌃ ⌥  then  Space'}]
  ]],
  ['companion','Companion',[
    ['companion-browser companion-search=Granite','Find a page','Search your browser tabs by title or address.',{keys:'⌥ ⇧ ↵'}]
  ]],
  ['terminal','Agent Terminal',[
    ['terminal-toggle terminal-new','Keep a shell handy','Pop open a terminal without moving a single tile.',{before:'terminal-toggle',keys:'⌥ `  then  ⌘ T'}]
  ]],
  ['inspect','Workspace Inspector',[
    ['debug tree-split','Edit the map','See the layout tree and rearrange it directly.',{note:'Drag a tile onto a plus sign.',drag:'map-split'}]
  ]],
  ['config','Configuration',[
    ['diff','Make it yours','Compare your own shortcuts with the defaults.',{before:'open-config',note:'Airframe → Compare with Default Config'}]
  ]],
  ['automation','CLI & MCP',[
    ['snapshot mcp','Automate a task','Explore the command line or connect a read-only assistant.',{note:'Local tools with optional controls.'}]
  ]],
  ['end','Try the playground',[
    ['', 'Your turn.', 'Try it all in the Airframe playground.',{note:'github.com/filipac/airframe'}]
  ]]
];
