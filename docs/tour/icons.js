/* Shared, self-contained illustrations for the simulated desktop and the film. */
(() => {
  'use strict';
  const base = document.currentScript.src.replace(/icons\.js.*$/, '');
  // The portable guide embeds its illustrations so it can also run from a single file.
  const bundle = document.getElementById('tour-assets');
  const inline = bundle ? JSON.parse(bundle.textContent) : {};
  const images = new Map();
  function asset(name) {
    if (!inline[name]) return base + 'assets/' + name;
    if (!images.has(name)) {
      const [type, data] = inline[name];
      const bytes = Uint8Array.from(atob(data), c => c.charCodeAt(0));
      images.set(name, URL.createObjectURL(new Blob([bytes], {type})));
    }
    return images.get(name);
  }
  const shapes = {
    play:'<path fill="currentColor" stroke="none" d="M5 4Q5 1 8 3L21 11Q23 12 21 13L8 21Q5 23 5 20Z"/>',
    github:'<path fill="currentColor" stroke="none" d="M12 .8a11.5 11.5 0 0 0-3.63 22.4c.58.1.79-.25.79-.55v-2.14c-3.2.7-3.87-1.36-3.87-1.36-.53-1.33-1.28-1.69-1.28-1.69-1.05-.72.08-.71.08-.71 1.16.08 1.77 1.19 1.77 1.19 1.03 1.77 2.71 1.26 3.37.96.1-.75.4-1.26.73-1.55-2.55-.29-5.24-1.28-5.24-5.69 0-1.26.45-2.29 1.18-3.1-.12-.29-.51-1.46.11-3.05 0 0 .97-.31 3.16 1.18a10.94 10.94 0 0 1 5.76 0c2.2-1.49 3.16-1.18 3.16-1.18.63 1.59.24 2.76.12 3.05.74.81 1.18 1.84 1.18 3.1 0 4.42-2.69 5.39-5.25 5.68.41.36.78 1.06.78 2.14v3.17c0 .3.21.66.8.55A11.5 11.5 0 0 0 12 .8Z"/>',
    external:'<path d="M5 19 19 5M6 5h13v13"/>', left:'<path d="m14 5-7 7 7 7"/>', right:'<path d="m9 5 7 7-7 7"/>', down:'<path d="m5 9 7 7 7-7"/>',
    back:'<path d="M20 12H4m7-7-7 7 7 7"/>', next:'<path d="M4 12h16m-7-7 7 7-7 7"/>',
    reset:'<path d="M3 4v6h6M3 10a9 9 0 1 1 2 8"/>', expand:'<path d="M4 9V4h5m6 0h5v5M4 15v5h5m6 0h5v-5"/>', shrink:'<path d="M4 9h5V4m6 0v5h5M4 15h5v5m6 0v-5h5"/>',
    search:'<circle cx="10.5" cy="10.5" r="7"/><path d="m16 16 5 5"/>', close:'<path d="m6 6 12 12M18 6 6 18"/>', menu:'<path d="M3 7h18M3 17h18"/>',
    layout:'<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M13 4v16m0-8h8"/>',
    zoom:'<rect x="3" y="3" width="18" height="18" rx="3"/><path d="M15 3v18M6 12h6m-2-2 2 2-2 2"/>',
    drag:'<path d="m4 3 6 17 2.9-7.1L20 10Z"/><path d="m13 13 7 7"/>',
    tabs:'<rect x="2" y="5" width="20" height="15" rx="2"/><path d="M2 10h20M12 5v5"/>',
    scroll:'<rect x="7" y="4" width="10" height="16" rx="2"/><path d="M3 5v14M21 5v14"/>',
    pin:'<path d="m8 3 8 0-1 7 4 4v1H5v-1l4-4ZM12 15v7"/>',
    spaces:'<rect x="2" y="4" width="15" height="12" rx="2"/><path d="M22 8v9a3 3 0 0 1-3 3H7"/>',
    deck:'<path d="m2 8 10-5 10 5-10 5zM2 12l10 5 10-5M2 16l10 5 10-5"/>',
    companion:'<rect x="2" y="4" width="20" height="16" rx="3"/><path d="M8 4v16m4-11h6m-6 4h3"/>',
    terminal:'<rect x="2" y="4" width="20" height="16" rx="3"/><path d="m6 9 3 3-3 3m6 0h5"/>',
    inspect:'<rect x="8" y="3" width="8" height="6" rx="1"/><rect x="2" y="15" width="7" height="6" rx="1"/><rect x="15" y="15" width="7" height="6" rx="1"/><path d="M12 9v3m-7 3v-3h14v3"/>',
    config:'<path d="M3 6h4m4 0h10M3 12h10m4 0h4M3 18h4m4 0h10"/><circle cx="9" cy="6" r="2"/><circle cx="15" cy="12" r="2"/><circle cx="9" cy="18" r="2"/>',
    automation:'<path d="m7 6-5 6 5 6m10-12 5 6-5 6M14 4l-4 16"/>',
    keys:'<rect x="1.5" y="5" width="21" height="14" rx="2"/><path stroke-dasharray=".1 3.5" d="M5 9h15M5 12h15"/><path d="M8 15h8"/>',
    list:'<path d="M4 6h.1M4 12h.1M4 18h.1M9 6h11M9 12h11M9 18h11"/>',
    check:'<path d="m4 12 5 5L20 6"/>',copy:'<rect x="8" y="8" width="13" height="13" rx="2"/><path d="M16 5V3H4Q3 3 3 4v12h2"/>',
    plus:'<path d="M12 5v14M5 12h14"/>',dots:'<path stroke-width="3.1" d="M4 12h.01M12 12h.01M20 12h.01"/>', eye:'<path d="M2 12Q12 -3 22 12Q12 27 2 12Z"/><circle cx="12" cy="12" r="3"/>',
    share:'<path d="M7 10H4v11h16V10h-3M12 15V2m-5 5 5-5 5 5"/>',
    wifi:'<path d="M2 8q10-8 20 0M5 12q7-6 14 0m-11 4q4-4 8 0m-4 3h.1" stroke-width="2.6"/>',
    battery:'<rect x="1" y="7" width="19" height="10" rx="2"/><path d="M23 11v2"/><rect fill="currentColor" stroke="none" x="3" y="9" width="14" height="6" rx=".8"/>',
    clock:'<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    peaks:'<path d="m2 19 9-15 5 9 2-4 5 10ZM8 10l3 2 3-2"/>', location:'<path d="M4 10a8 8 0 0 1 16 0q0 5-8 12-8-7-8-12"/><circle cx="12" cy="10" r="2.7"/>',
    flag:'<path d="M5 21V4q4-3 8 0t7 0v10q-3 3-7 0t-8 0"/>', mountain:'<path d="M3 18 10 6l4 7 3-4 5 9Z"/>',
    bulb:'<path d="M9 17c0-4-4-4-4-8a7 7 0 1 1 14 0c0 4-4 4-4 8ZM10 21h4"/>',
    bold:'<path d="M6 4h8a4 4 0 0 1 0 8H6Zm0 8h9a4 4 0 0 1 0 8H6Z"/>',
    edit:'<path d="m4 16 12-12 4 4-12 12-5 1Z"/>', trash:'<path d="M3 6h18M9 3h6m3 3-1 15H7L6 6"/>',
    bell:'<path d="M4 17h16q-2-2-2-8A6 6 0 0 0 6 9q0 6-2 8M10 21h4"/>',
    lock:'<rect x="5" y="10" width="14" height="11" rx="3"/><path d="M8 10V7a4 4 0 0 1 8 0v3"/>',
    arrowdown:'<path d="M12 3v18m-6-6 6 6 6-6"/>',
    code:'<path d="m9 6-6 6 6 6m6-12 6 6-6 6"/>',
    bookmark:'<path d="M6 21V4a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v17l-6-4Z"/>',
    download:'<path d="M12 2v13m-5-5 5 5 5-5M4 16v5h16v-5"/>'
  };
  function icon(id, size=20) {
    return '<svg class="af-symbol" aria-hidden="true" focusable="false" width="'+size+'" height="'+size+'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round">'+(shapes[id] || shapes.layout)+'</svg>';
  }
  const glyphs={
    helium:['#7bc9ff,#175ef0','<circle cx="16" cy="16" r="11" fill="none" stroke="white" stroke-width="1.8"/><path d="M12 9v14M20 9v14M12 16h8" stroke="white" stroke-width="2.6"/>'],
    browser:['#43dbe5,#0564ec','<circle cx="16" cy="16" r="13" fill="#100381" fill-opacity=".09" stroke="white" stroke-width="1.7"/><path d="m13 13 13-7-7 13-13 7Z" fill="#fff"/><path d="m13 13 13-7-7 13Z" fill="#ff4959"/>'],
    notes:['#ffcf49,#ffac0c','<path fill="#fff" d="M0 10h32v22H0Z"/><path d="M0 16h32M0 22h32M0 28h32" stroke="#dededc"/>'],
    code:['#564eae,#20144a','<path fill="#80d7ff" d="m5 10 3-2 16 11V6l4 3v15l-5 2L5 12Z"/><path fill="#39a4fd" d="M5 20 23 6v7L8 24l-3-2Z"/><path fill="#8fbbff" d="m23 6 5 3v14l-5 3Z"/>'],
    chat:['#7aeb7e,#0ab742','<ellipse cx="16" cy="15" rx="12" ry="10" fill="#fff"/><path fill="#fff" d="m9 21-2 6 9-4Z"/>'],
    terminal:['#444557,#0b0b13','<path d="m7 10 6 6-6 6m9 0h8" stroke="white" stroke-width="2.8" fill="none" stroke-linecap="round"/>'],
    mail:['#49cdff,#0576f6','<rect x="4" y="8" width="24" height="17" rx="2" fill="white"/><path d="m4 9 12 9L28 9" stroke="#2f99fc" stroke-width="1.4" fill="none"/>'],
    calendar:['#fff,#fff','<rect width="32" height="9.5" fill="#fc534a"/><text x="16" y="26" text-anchor="middle" fill="#191922" font-family="Helvetica,Arial" font-size="18">17</text>'],
    files:['#5cceff,#0076fe','<path fill="#fff" d="M17 0h15v32H16l2-12h-5Z"/><path fill="none" stroke="#152661" stroke-width="1.6" d="M8 8v5M24 8v5M6 21q10 8 20 0"/>'],
    music:['#ff677f,#ed113b','<path d="M13 21V9l11-2v12M13 12l11-2" stroke="white" stroke-width="2.4" fill="none"/><g fill="white"><ellipse cx="10" cy="22" rx="4" ry="3"/><ellipse cx="21" cy="20" rx="4" ry="3"/></g>'],
    design:['#302f35,#151317','<path d="M16 4H12a4 4 0 1 0 0 8h4" fill="#ff5825"/><path d="M16 4h4a4 4 0 1 1 0 8h-4" fill="#ff9589"/><path d="M16 12h-4a4 4 0 1 0 0 8h4" fill="#af68ff"/><circle cx="20" cy="16" r="4" fill="#37caff"/><path d="M16 20h-4a4 4 0 1 0 4 4" fill="#1cd099"/>'],
    photos:['#ffffff,#eeeeef',Array.from({length:8},(_,i)=>'<ellipse cx="16" cy="9.5" rx="4" ry="7" fill="hsl('+i*45+' 90% 55%)" fill-opacity=".78" transform="rotate('+45*i+' 16 16)"/>').join('')]
  };
  function appIcon(app,size=28) {
    if (app==='airframe') return '<img alt="" class="af-app" src="'+asset('airframe.png')+'" width="'+size+'" height="'+size+'">';
    const [colors,art]=glyphs[app]||glyphs.browser;
    return '<svg class="af-app" aria-hidden="true" focusable="false" width="'+size+'" height="'+size+'" style="border-radius:24%;background:linear-gradient('+colors+')" viewBox="0 0 32 32">'+art+'</svg>';
  }
  function esc(value){return String(value??'').replace(/[<>"'&]/g, c=>({'<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;','&':'&amp;'}[c]));}
  window.appIcon=appIcon;
  window.AirframeArt={icon,asset,appIcon,esc};
})();
