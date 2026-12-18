#!/usr/bin/env node
// Print a phone-sized, searchable companion to the film. The same stills are a no-JS fallback.
'use strict';
const fs=require('node:fs');
const {join,resolve}=require('node:path');
const {pathToFileURL}=require('node:url');
const {chromium}=require('playwright');
const site=join(__dirname,'../../docs'), base=join(site,'tour');
const work=resolve(process.argv.slice(2).find(a=>!a.startsWith('--'))||join(__dirname,'../../.build/tour-play'));
const folder=join(work,'guide');
const hints={
  'reorder':'Title bar','inspector':'Airframe menu','tree-split':'Drop on +','include-pin':'Companion',
  'open-config':'Menu','diff':'Menu','reload':'Save file','login':'Config','pause':'Menu',
  'doctor':'doctor','snapshot':'snapshot','observe':'subscribe','mcp':'MCP menu','mcp-control':'--allow-control'
};
const labels={undo:'Undo in Companion', 'companion-find':'Find a window', 'deck-peek':'Hold to peek'};
const focus=[
  ['zoom','zoom focus-down', 'Zoom the windows you use together. Center one of them for a closer look, then return to the same split.',
    'zoom next-group prev-group center-focus fullscreen'],
  ['tiles','accordion', 'Hold Option to focus a neighbor. Add Shift to move the window. Tiles share a split and accordions tuck siblings behind the front window.',
    'focus-left focus-down focus-up focus-right accordion'],
  ['drag','', 'Hold Option and drag inside a tile. Drop on a neighbor to join, or aim between groups for a new column. Release the mouse first.',
    'drop-on drop-between short-drag drop-edge cancel-drag'],
  ['tabs','next-tab', 'Use tabs in tiled or scrolling workspaces. Move the group together or pop one window out. Join a new window to the remaining tile to restore tabs.',
    'toggle-tabs next-tab move-group-left move-group-right pop-right'],
  ['scroll','scroll-right center', 'Choose Scrolling for one desk and workspace in Companion. A maximum of three columns still gives two windows half the display each.',
    'scroll-left scroll-right cycle-width center full'],
  ['pin','pin-left wheel-right wheel-right','Keep a reference in view while the other columns move. Companion can skip the pin during navigation and stop the wheel at either end.',
    'pin-left pin-right wheel-left wheel-right include-pin'],
  ['spaces','display-mode', 'Each desk has its own workspaces. Send one window with the keys below. In Companion, transfer a layout to an empty workspace or press U to undo.',
    'workspace send follow back undo'],
  ['deck','deck-all deck-next deck-hover', 'Hold the shortcut to open the deck on the display under the pointer. Select a card, then release a modifier to switch. Escape cancels.',
    'deck-open deck-open-all deck-desk deck-all deck-peek'],
  ['companion','companion-browser companion-search=Granite','Move and mark windows, recall scenes or search browser tabs by title and URL. Shortcuts below the first two apply inside Companion.',
    'companion-open companion-browser companion-find companion-save companion-restore'],
  ['terminal','terminal-herdr', 'Install Ghostty to keep shells above the tiles. Hide the panel and your tasks keep running. Command K needs the Herdr pane binding.',
    'terminal-toggle terminal-new terminal-rename terminal-waiting terminal-clear-pane'],
  ['inspect','debug', 'Click to focus a window. Drag a tile onto another or a plus sign to change the split. Layout Debug outlines containers and their windows.',
    'inspector debug tree-tabs tree-zoom tree-split'],
  ['config','diff', 'Compare your active JSON5 profile with the shipped defaults in VS Code. Saving reloads it. If validation fails, the last good settings stay active.',
    'open-config reload diff pause login'],
  ['automation','mcp-control','Use the CLI to inspect and manage a workspace. The local MCP server starts read-only. Control and access to window titles are separate choices.',
    'doctor snapshot observe mcp mcp-control']
];
const repository='https://github.com/filipac/airframe';
async function create(){
  fs.mkdirSync(folder,{recursive:true});
  const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||undefined,headless:true});
  try{
    const p=await browser.newPage({viewport:{width:1280,height:800}});
    await p.goto(pathToFileURL(join(__dirname,'studio.html')).href);
    await p.addScriptTag({path:join(base,'film-data.js')});
    await p.evaluate(async()=>{
      document.body.innerHTML='<div id="still" class="af-display"></div>';
      await document.fonts.ready;
    });
    const pages=[];
    for(const [id,steps,description,ids] of focus){
      const topic=await p.evaluate(async({id,steps,ids})=>{
        const state=AirframeDemo.init(id);
        const topic=TourChapters.find(c=>c.id===id);
        steps.split(' ').filter(Boolean).forEach(cmd=>{
          const [k,v]=cmd.split('=');AirframeDemo.act(state,k,v);
        });
        const el=document.getElementById('still');
        AirframeScreen.paint(el,state);
        if(id==='drag'){
          const preview=document.createElement('span');
          preview.className='sim-drop';
          preview.style.cssText='left:505px;top:45px;width:263px;height:740px';
          preview.innerHTML='<span>New column</span>';el.appendChild(preview);
        }
        await Promise.all([...document.images].map(img=>img.decode()));
        const actions=ids.split(' ').map(key=>topic.actions.find(a=>a.id===key));
        const seconds=AirframeFilm.chapters.find(c=>c.id===id).start;
        return {id,title:topic.title,actions,time:Math.floor(seconds/60)+':'+String(Math.floor(seconds%60)).padStart(2,'0')};
      },{id,steps,ids});
      const bytes=await p.screenshot({type:'jpeg',quality:92,clip:{x:0,y:0,width:1280,height:800}});
      fs.writeFileSync(join(folder,id+'.jpg'),bytes);
      topic.actions=topic.actions.map(a=>({...a,label:labels[a.id]||a.label,hint:hints[a.id]}));
      pages.push({...topic,description});
    }
    fs.writeFileSync(join(folder,'topics.json'),JSON.stringify(pages,null,2));
    if(process.argv.includes('--stills-only')) return;
    await p.addStyleTag({path:join(__dirname,'guide.css')});
    await p.evaluate(async({pages,repository})=>{
      const {esc,icon,asset}=AirframeArt;
      const index=i=>String(i+1).padStart(2,'0');
      const brand=`<a class="brand" href="${repository}"><img width="39" height="39" src="${asset('airframe.png')}">Airframe</a>`;
      const title=text=>{let words=text.split(' ');let end=words.pop();return esc(words.join(' '))+' <em>'+esc(end)+'</em>';};
      const listed=pages.map((c,i)=>`<a class="item" href="#${c.id}"><small>${index(i)}</small> ${esc(c.title)} <time>${c.time}</time> ${icon('right',16)}</a>`).join('');
      const home=`<section class="page cover" id="contents">
        <header>${brand}<span>0.2.3 &nbsp; / &nbsp; Build 24</span></header>
        <h1>The pocket <em>guide.</em></h1>
        <p>Tap a topic or jump to its time in the full film. These shortcuts use the bundled Mac profile.</p>
        <nav>${listed}<a class="item" href="#legend"><small>+</small> Key guide &amp; setup ${icon('right',16)}</a></nav>
        <footer><span>Airframe for macOS</span><a href="${repository}">View on GitHub ${icon('external',15)}</a></footer>
      </section>`;
      const foot=(label)=>`<footer><span>${label}</span><a href="#contents">Contents ${icon('list',16)}</a></footer>`;
      const row=a=>`<div class="item"><span>${esc(a.label)}</span><b>${a.keys?a.keys.split(' ').map(k=>/^(then|→)$/.test(k)&&!a.keys.includes('Hyper')&&!a.keys.includes('wheel')?esc(k):'<kbd>'+esc(k)+'</kbd>').join(''):'<small>'+esc(a.hint||'Menu')+'</small>'}</b></div>`;
      const body=pages.map((c,i)=>`<section class="page" id="${c.id}">
        <header>${brand}<span>${index(i)} &nbsp; / &nbsp; 13</span></header>
        <h1>${title(c.title)}</h1>
        <img class="screen" alt="Simulated desktop for ${esc(c.title)}" src="${c.image}">
        <p>${esc(c.description)}</p>
        <div class="commands">${c.actions.map(row).join('')}</div>
        ${foot('Full tour &nbsp; · &nbsp; '+c.time)}
      </section>`).join('');
      const keys=[['Option','⌥'],['Shift','⇧'],['Command','⌘'],['Control','⌃'],['Hyper','⌃ ⌥ ⌘ ⇧'],['Return','↵'],['Tab','⇥']];
      const end=`<section class="page" id="legend">
        <header>${brand}<span>Quick start</span></header>
        <h1>Read the <em>keys.</em></h1>
        <div class="commands">${keys.map(([label,keys])=>row({label,keys})).join('')}</div>
        <h2>Try it on your Mac</h2>
        <p>Get the source from GitHub and follow the build instructions. Quit AeroSpace before starting the trial. Allow Accessibility when prompted.</p>
        <a class="cta" href="${repository}#run-the-trial">View the setup guide ${icon('external',17)}</a>
        <p class="fine">The film and playground use sample windows. The trial manages real ones. macOS 14+ is required for Airframe, and macOS 15+ for MCP.</p>
        ${foot('github.com/filipac/airframe')}
      </section>`;
      document.title='Airframe · The pocket guide';
      document.body.innerHTML=home+body+end;
      await Promise.all([...document.images].map(img=>img.decode()));
      await document.fonts.ready;
      for(const el of document.querySelectorAll('.page h1')){
        let size=Number.parseFloat(getComputedStyle(el).fontSize);
        while(el.scrollWidth>el.clientWidth&&size>28)el.style.fontSize=--size+'px';
      }
      for(const el of document.querySelectorAll('.commands .item')){
        if(el.scrollWidth>el.clientWidth||el.firstElementChild.offsetHeight>31)el.style.fontSize='15px';
      }
      const overflow=Array.from(document.querySelectorAll('.page,.item,.page h1')).filter(el=>el.scrollWidth>el.clientWidth+1||el.scrollHeight>el.clientHeight+1);
      if(overflow.length)throw Error('Overflow in '+overflow.map(el=>[el.id||el.textContent.slice(0,40),el.scrollWidth-el.clientWidth,el.scrollHeight-el.clientHeight]));
    },{pages:pages.map(c=>({...c,image:'data:image/jpeg;base64,'+fs.readFileSync(join(folder,c.id+'.jpg')).toString('base64')})),repository});
    const pdf=join(base,'pocket-guide.pdf');
    await p.pdf({path:pdf,preferCSSPageSize:true,printBackground:true,tagged:true,outline:true});
    console.log(pdf,fs.statSync(pdf).size);
  }finally{await browser.close();}
}
create().catch(err=>{console.error(err);process.exitCode=1;});
