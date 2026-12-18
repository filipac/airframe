(() => {
  'use strict';
  const $=selector=>document.querySelector(selector);
  const el=id=>document.getElementById(id);
  const {icon,esc,appIcon}=AirframeArt;
  const {init,act,names,groupOf,viewport,locked}=AirframeDemo;
  const {capture,geometry,paint,animate,rectStyle}=AirframeScreen;
  const chapters=TourChapters;
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const root=el('desktop');
  const sim=el('demo');
  const short={zoom:'Group Zoom',tiles:'Tiling',drag:'Drag & drop',tabs:'Tabs',scroll:'Scrolling',pin:'Pinning',spaces:'Desks',inspect:'Inspector',config:'Config',automation:'CLI & MCP'};
  const glyph=id=>id==='tiles'?'layout':id;
  const basics={
    zoom:['zoom','next-group','prev-group','center-focus','focus-down'],
    tiles:['focus-left','focus-right','focus-down','accordion','grow'],
    drag:['drop-between','drop-on','short-drag','drop-edge','cancel-drag'],
    tabs:['next-tab','move-group-left','move-group-right','pop-right','toggle-tabs'],
    scroll:['scroll-left','scroll-right','limit','cycle-width','center'],
    pin:['pin-left','pin-right','wheel-left','wheel-right','include-pin'],
    spaces:['switch-desk','workspace','follow','transfer','undo'],
    deck:['deck-desk','deck-all','deck-next','deck-peek','deck-activate'],
    companion:['companion-desk','companion-workspace','companion-zoom','companion-find','companion-browser'],
    terminal:['terminal-new','terminal-next','terminal-needs-input','terminal-waiting','terminal-toggle'],
    inspect:['debug','tree-focus','tree-split','tree-join','tree-tabs'],
    config:['reload','invalid','diff','rules','recover'],
    automation:['snapshot','observe','mcp','mcp-control','trial']
  };
  const hints={
    zoom:'Click any window to focus it, then try Zoom group.',
    tiles:'Focus a tile. Use the buttons to change its size or position.',
    drag:'Drag a tile into another one, or pull it to an edge.',
    tabs:'Click a tab to switch apps inside one tile.',
    scroll:'Use the bottom dots or the horizontal wheel over the desktop.',
    pin:'Pin the tabbed group, then scroll through the other columns.',
    spaces:'Click a window on either display to focus it.',
    deck:'Hover over a window to see a preview, or use 1, 2 and 3.',
    companion:'Click the workspace tiles or search for a window.',
    terminal:'The terminal and all shell commands are simulated.',
    inspect:'Drag a numbered tile in the map onto a window or a plus sign.',
    config:'Sample files only. Try saving an invalid value.',
    automation:'Sample output only. No commands run on your Mac.'
  };
  document.querySelectorAll('i[data-icon]').forEach(n=>{n.outerHTML=icon(n.dataset.icon,Number(n.dataset.size||20));});
  let chapter, state, timer, walkIndex, expanded=false, drag=null, blockClick=false, lastAction='',focusMode=false;
  const num=i=>String(i).padStart(2,'0');
  const tabIds=['zoom','tiles','drag','tabs','scroll','pin','spaces'];
  const action=id=>chapter.actions.find(a=>a.id===id);
  function keys(value){
    if(!value)return '';
    return `<span class="key-group">${value.split(/\s+/).map(key=>/^(?:or|then|→)$/.test(key)&&!value.includes('Hyper')&&!value.includes('wheel')?
      `<span>${esc(key)}</span>`:`<kbd class="${/^[⌥⇧⌘⌃↵⇥]$/.test(key)?'mod':key.length>2?'wide':''}">${esc(key)}</kbd>`).join('')}</span>`;
  }
  function populate(){
    const chosen=chapter.id;
    const visible=tabIds.includes(chosen)?tabIds:[...tabIds.slice(0,-1),chosen];
    el('topicTabs').innerHTML=visible.map(id=>`<button data-topic="${id}" aria-current="${id===chosen}">${icon(glyph(id),17)} ${short[id]||chapters.find(c=>c.id===id).title}</button>`).join('');
    const button=el('topicTabs').querySelector('[aria-current=true]');
    el('topicTabs').scrollLeft=button.offsetLeft-el('topicTabs').offsetLeft-(el('topicTabs').clientWidth-button.offsetWidth)/2;
    el('chooser').innerHTML=chapters.map((c,i)=>`<button data-topic="${c.id}" aria-current="${c===chapter}">${icon(glyph(c.id))}${esc(c.title)}<b>${num(i+1)}</b></button>`).join('');
    el('count').textContent=num(chapters.indexOf(chapter)+1)+' / '+chapters.length;
    el('chapterTitle').textContent=chapter.title;
    el('description').textContent=chapter.description;
    renderControls();
  }
  function renderControls(){
    const items=expanded?chapter.actions:basics[chapter.id].map(action).filter(Boolean);
    const gap=chapter.actions.length-items.length;
    $('.remote').classList.toggle('all-shown',expanded);
    el('actions').innerHTML=items.map(a=>{
      if(a.id==='limit')return `<div class="limit-options" role="group" aria-label="Maximum visible columns"><span>Up to</span>${[1,2,3,4,5].map(n=>`<button data-action="limit" data-value="${n}" aria-label="Up to ${n} columns">${n}</button>`).join('')}</div>`;
      return `<button type="button" class="command" data-action="${a.id}" title="${esc(a.help)}"><span>${esc(a.label)}</span>${keys(a.keys)||icon('next',16)}</button>`;
    }).join('');
    el('showActions').innerHTML=(expanded?'Show fewer controls':`All ${chapter.actions.length} controls`)+icon(expanded?'left':'right',15);
    el('showActions').hidden=!expanded&&!gap;
    el('showActions').setAttribute('aria-expanded',String(expanded));
    el('actions').scrollTop=0;
    syncControls();
  }
  function syncControls(){
    const renames={zoom:state.zoom?'Restore group':'Zoom group',
      'center-focus':state.center?'Restore layout':'Center one window',
      fullscreen:state.fullscreen?'Exit fullscreen':'Fullscreen',
      'toggle-tabs':groupOf(state)?.tabs?'Restore split':'Show as tabs',
      'pin-left':groupOf(state)?.pinned&&state.edge==='left'?'Release pin':'Pin left',
      'pin-right':groupOf(state)?.pinned&&state.edge==='right'?'Release pin':'Pin right',
      'loop':state.loop?'Stop at both ends':'Loop at both ends',
      'include-pin':state.include?'Skip pinned column':'Include pinned column',
      'mode':state.scrolling?'Use tiling':'Use scrolling',
      'debug':state.debug?'Hide debug':'Layout Debug',
      'terminal-toggle':state.panel?.open?'Hide terminal':'Show terminal',
      'deck-peek':state.panel?.peek?'Release preview':'Hold to peek'
    };
    for(const n of el('actions').querySelectorAll('[data-action]')){
      const id=n.dataset.action;
      if(id==='limit'){n.setAttribute('aria-pressed',String(Number(n.dataset.value)===state.limit));continue;}
      n.classList.toggle('selected',id===lastAction);
      if(renames[id])n.firstElementChild.textContent=renames[id];
    }
    el('playSteps').innerHTML=timer?'■ &nbsp; Stop example':icon('play',11)+' Play example';
    el('playSteps').setAttribute('aria-pressed',String(!!timer));
  }
  function feedback(msg){
    el('feedback').textContent=msg||hints[chapter.id];
  }
  function redraw(prev=null){
    paint(root,state);
    if(state.panel)AirframePanels.bind(root,dispatch,state.panel);
    if(!reduced.matches)animate(root,prev);
    syncControls();
  }
  function fit(){
    const w=sim.querySelector('.display-inner').getBoundingClientRect().width;
    root.style.transform='scale('+w/1280+')';
    $('.remote').style.setProperty('--height',sim.offsetHeight+'px');
  }
  function stopWalk(){
    if(timer){clearTimeout(timer);timer=null;syncControls();}
  }
  function choose(id,hash=true){
    stopWalk();cancelDrag();
    chapter=chapters.find(c=>c.id===id)||chapters[0];
    state=init(chapter.id);
    expanded=false;lastAction='';
    populate();redraw();feedback();fit();
    if(hash && location.hash!=='#demo-'+chapter.id)history.pushState(null,'','#demo-'+chapter.id);
  }
  function jump(id,where=false){
    el('topics').close();el('cinema').close();choose(id);
    if(where)el('playground').scrollIntoView({block:'start'});
  }
  function dispatch(id,value,walking=false){
    if(!walking) stopWalk();
    if(id==='deck-peek'&&state.panel?.peek&&!walking)id='deck-release-space';
    const inPanel=state.panel&&root.contains(document.activeElement);
    const old=capture(root);
    const oldRects=geometry(state).frames;
    const beforeFocus=state.focus;
    const info=act(state,id,value);
    lastAction=id;
    redraw(old);
    if(inPanel&&document.activeElement===document.body)sim.focus({preventScroll:true});
    if(['drop-between','drop-on','drop-edge','short-drag','reorder','cancel-drag'].includes(id)&&!reduced.matches){
      const after=geometry(state).frames;
      const to=after.find(f=>f.app===state.focus);
      const from=oldRects.find(f=>f.app===state.focus)||oldRects.find(f=>f.app===beforeFocus);
      if(from&&to){
        const tag=document.createElement('span');tag.className='sim-ghost';
        tag.innerHTML=icon('drag',22)+' '+(id==='cancel-drag'?'Cancel':id==='drop-on'?'Join group':id==='reorder'?'Swap tiles':'New column');
        root.appendChild(tag);
        const point=f=>'translate('+(f.x+f.w*.43)+'px,'+(f.y+f.h*.4)+'px)';
        tag.animate([{transform:point(from),opacity:0},{transform:point(from),opacity:1,offset:.12},
          {transform:point(to),opacity:1,offset:.7},{transform:point(to),opacity:0}],{duration:790,easing:'ease-in-out'}).onfinish=()=>tag.remove();
      }
    }
    feedback(info||action(id)?.help);
  }
  const autoplayValues={'terminal-rename':'Trails','companion-search':'Granite'};
  function step(){
    if(walkIndex>=chapter.walk.length){stopWalk();feedback('Example complete. Try another command or reset the desktop.');return;}
    const name=chapter.walk[walkIndex++];
    const label=action(name);
    dispatch(name,autoplayValues[name],true);
    if(label&&!el('actions').querySelector('[data-action="'+name+'"]')){
      expanded=true;renderControls();
    }
    const a=el('actions').querySelector('[data-action="'+name+'"]');
    if(a&&el('actions').scrollHeight>el('actions').clientHeight)el('actions').scrollTop=a.offsetTop-el('actions').offsetTop-20;
    if(label)feedback(walkIndex+' / '+chapter.walk.length+' · '+label.label+'  '+label.keys);
    timer=setTimeout(step,2200);syncControls();
  }
  el('playSteps').addEventListener('click',()=>{
    if(timer){stopWalk();feedback('Example paused. Continue with any control.');return;}
    choose(chapter.id);walkIndex=0;
    timer=setTimeout(step,450);syncControls();
  });
  el('showActions').onclick=()=>{stopWalk();expanded=!expanded;renderControls();};
  function expand(on){
    focusMode=on;
    // Keep keyboard navigation and assistive technology inside the expanded desktop.
    let inside=$('.desktop-column');
    while(inside&&inside!==document.body){
      for(const sibling of inside.parentElement.children){
        if(sibling!==inside)sibling.inert=on;
      }
      inside=inside.parentElement;
    }
    document.body.classList.toggle('expanded',on);
    el('expand').innerHTML=icon(on?'shrink':'expand',18);
    el('expand').setAttribute('aria-label',on?'Exit expanded view':'Expand desktop');
    el('expand').title=on?'Exit expanded view (Esc)':'Expand desktop';
    el('expand').setAttribute('aria-pressed',String(on));
    fit();
    (on?sim:el("expand")).focus({preventScroll:true});
  }
  el('expand').onclick=()=>expand(!focusMode);
  el('reset').onclick=()=>choose(chapter.id);
  el('previous').onclick=()=>choose(chapters[(chapters.indexOf(chapter)+chapters.length-1)%chapters.length].id);
  el('next').onclick=()=>choose(chapters[(chapters.indexOf(chapter)+1)%chapters.length].id);
  el('allTopics').onclick=()=>{stopWalk();el('topics').showModal();};
  el('credits').onclick=()=>el('sources').showModal();
  function menu(on){$('.site-nav nav').classList.toggle('open',on);el('menu').setAttribute('aria-expanded',String(on));el('menu').innerHTML=icon(on?'close':'menu');}
  el('menu').onclick=()=>menu(el('menu').getAttribute('aria-expanded')!=='true');
  document.addEventListener('click',e=>{
    if(!e.target.closest('#menu')&&$('.site-nav nav.open'))menu(false);
    const t=e.target.closest('[data-topic]');
    if(t){const restore=t.parentNode===el('topicTabs')&&e.detail===0;jump(t.dataset.topic);if(restore)el('topicTabs').querySelector('[aria-current=true]').focus({preventScroll:true});return;}
    const close=e.target.closest('.close');
    if(close)close.closest('dialog').close();
    if(e.target.matches('dialog')){const b=e.target.getBoundingClientRect();if(e.clientX<b.left||e.clientX>b.right||e.clientY<b.top||e.clientY>b.bottom)e.target.close();}
    const a=e.target.closest('[data-action]');
    if(a&&!e.defaultPrevented&&(!blockClick||!root.contains(a))){
      const fromKeys=e.detail===0&&root.contains(a);
      const {action:id,value}=a.dataset;
      dispatch(id,value);
      if(state.panel&&a.closest('.afp-root')&&document.activeElement===document.body)sim.focus({preventScroll:true});
      if(fromKeys&&!root.contains(document.activeElement)){
        const same=[...root.querySelectorAll('[data-action]')].find(k=>k.dataset.action===id&&k.dataset.value===value);
        (same||sim).focus({preventScroll:true});
      }
    }
  });
  new ResizeObserver(fit).observe(sim);
  window.addEventListener('resize',fit);
  // Only the simulated desktop receives combinations. OS-reserved shortcuts may never reach a browser.
  function shortcut(e){
    if(drag?.alt&&e.type==='keyup'&&!e.altKey){cancelDrag();feedback('Option released. Nothing moved.');return;}
    const tag=e.target.closest?.('input,textarea,select,dialog,[contenteditable=true]');
    const companionOpen=(state.panel?.id==='companion'||state.panel?.companion?.open)&&state.panel.open;
    if(focusMode&&e.type==='keydown'&&e.key==='Escape'&&!drag){
      const p=state.panel;
      if(p?.modal||p?.peek||p?.deck||p?.companion?.open||p?.open&&p.id==='companion'&&p.view!=='workspaces'){
        const close=AirframePanels.key(p,e);
        if(close){e.preventDefault();dispatch(...close);return;}
      }
      e.preventDefault();expand(false);return;
    }
    if(e.defaultPrevented||tag||$('dialog[open]'))return;
    if(e.type==='keydown'){
      if(e.key==='Escape'){
        if(drag){cancelDrag();feedback('Canceled.');return;}
        if(focusMode){expand(false);return;}
        if($('.site-nav nav.open')){menu(false);return;}
        if(timer){stopWalk();return;}
      }
      if(!focusMode&&e.key==='/'&&!e.metaKey&&!e.ctrlKey&&!e.altKey&&!(companionOpen&&sim.getBoundingClientRect().bottom>=100)){
        e.preventDefault();el('query').focus();el('query').select();return;
      }
    }
    const b=sim.getBoundingClientRect();
    if(b.bottom<100||b.top>innerHeight-100)return;
    const {altKey:alt,ctrlKey:ctrl,shiftKey:shift,metaKey:cmd,code:k}=e;
    if(state.panel){
      if((!e.target.closest('#playground')&&e.target!==document.body)||e.target.closest('button:not(.af-display *)')&&!alt&&!cmd&&['Space','Enter','Tab'].includes(k))return;
      if(k==='Tab'&&!ctrl&&!alt&&!e.target.closest('.afp-root')&&e.target!==sim)return;
      if(e.type==='keydown'&&state.id==='companion'&&state.panel.open&&state.panel.view!=='browser'&&!state.panel.modal&&k==='KeyI'&&!alt&&!ctrl&&!cmd&&!shift){
        e.preventDefault();choose('inspect');dispatch('debug');sim.focus({preventScroll:true});return;
      }
      const match=AirframePanels.key(state.panel,e);
      if(match){e.preventDefault();dispatch(...match);}
      return;
    }
    if(e.type!=='keydown')return;
    if(e.target.closest('[data-frame]')&&['Space','Enter'].includes(k)){e.preventDefault();e.target.closest('[data-frame]').click();return;}
    if(e.repeat&&!(alt&&/^Key[HJKL]$/.test(k)))return;
    const dir=({KeyH:'left',KeyJ:'down',KeyK:'up',KeyL:'right'})[k];
    const digit=/^(?:Digit|Numpad)[1-9]$/.test(k)?Number(k.slice(-1)):null;
    let id,value;
    if(chapter.id==='spaces'){
      if(digit&&(alt||ctrl&&shift)){id=ctrl?'follow':shift?'send':'workspace';value=digit;}
      if(alt&&k==='Tab')id='back';
      if(!alt&&!ctrl&&!shift&&!cmd&&k==='KeyU')id='undo';
      if(ctrl&&k.startsWith('Bracket'))id='switch-desk';
    }else if(chapter.id==='inspect'&&cmd&&!alt&&['Enter','NumpadEnter'].includes(k))id='tree-zoom';
    else if(chapter.id==='inspect'&&(cmd&&k==='KeyI'||state.map&&k==='Escape'))id='inspector';
    else if(chapter.id==='inspect'&&state.map&&cmd&&k.startsWith('Bracket'))id=k==='BracketLeft'?'prev-group':'next-group';
    else if(chapter.id==='inspect'&&!ctrl&&!cmd&&k==='KeyI')id='debug';
    else if(state.prefix){
      id=({KeyF:'float',KeyR:'flatten',Escape:'exit-service'})[k]||(dir&&alt&&shift?'join-'+dir:null);
    }else if(alt&&ctrl&&cmd&&shift){
      id=({ArrowLeft:'pin-left',ArrowRight:'pin-right',BracketLeft:'pop-left',BracketRight:'pop-right'})[k];
    }else if(alt&&!cmd&&!ctrl&&chapter.id!=='config'&&chapter.id!=='automation'){
      const column=state.scrolling||groupOf(state)?.tabs;
      if(dir)id=shift?((dir==='left'||dir==='right')&&column?'move-group-':'move-')+dir:
        state.scrolling?'scroll-'+dir:column&&(dir==='up'||dir==='down')?(dir==='up'?'prev-tab':'next-tab'):'focus-'+dir;
      else id=shift?({Backslash:'center-focus',KeyF:'fullscreen',Minus:'shrink',Equal:'grow',BracketLeft:'tab-left',BracketRight:'tab-right',Quote:'toggle-tabs',Comma:'cycle-width',Period:'center',Slash:'full',Semicolon:'service'})[k]:
        ({Backslash:'zoom',Slash:'split',Comma:'accordion',BracketLeft:'prev-group',BracketRight:'next-group'})[k];
    }
    if(id){e.preventDefault();dispatch(id,value);}
  }
  document.addEventListener('keydown',shortcut);
  document.addEventListener('keyup',shortcut);
  let wheelAt=0,wheelSum=0;
  sim.addEventListener('wheel',e=>{
    const helper=e.target.closest('.sim-strip');
    if(!state.scrolling||state.panel||state.id==='spaces'||!helper&&!e.altKey||e.ctrlKey||e.metaKey||e.shiftKey)return;
    if(Math.abs(e.deltaY)>Math.abs(e.deltaX)||!e.deltaX)return;
    e.preventDefault();
    wheelSum+=e.deltaX*(e.deltaMode===0?1:24);
    if(Math.abs(wheelSum)<12||performance.now()-wheelAt<190)return;
    dispatch((helper?'indicator':'wheel')+'-'+(wheelSum<0?'left':'right'));
    wheelAt=performance.now();wheelSum=0;
  },{passive:false});

  function point(e){
    const b=root.getBoundingClientRect();
    return {x:(e.clientX-b.left)*1280/b.width,y:(e.clientY-b.top)*800/b.height};
  }
  function markDrag(){
    root.querySelectorAll('.sim-drop,.sim-ghost').forEach(n=>n.remove());
    root.querySelectorAll('.sim-grid .over,.sim-strip .over').forEach(n=>n.classList.remove('over'));
  }
  function cancelDrag(){
    if(!drag)return;
    const d=drag;drag=null;markDrag();
    if(root.hasPointerCapture?.(d.pid))root.releasePointerCapture(d.pid);
  }
  root.addEventListener('pointerdown',e=>{
    if(e.button!==0||!e.isPrimary||state.panel||['config','automation','spaces'].includes(state.id))return;
    if(e.target.closest('.sim-map')&&!e.target.closest('[data-leaf]'))return;
    const target=e.target.closest('[data-leaf],[data-frame],[data-mark],[data-resize-column],[data-tab]');
    if(!target||target.classList.contains('sim-peek'))return;
    if(e.pointerType==='touch'&&!e.target.closest('[data-leaf],[data-mark],[data-resize-column]')&&state.id!=='drag')return;
    const type='leaf' in target.dataset?'leaf':'mark' in target.dataset?'mark':'resizeColumn' in target.dataset?'size':'tile';
    const app=target.dataset.leaf||target.dataset.frame||target.dataset.tab;
    if(locked(state)||groupOf(state,app)?.pinned&&type!=='mark')return;
    stopWalk();
    drag={pid:e.pointerId,start:point(e),type,app,target,source:geometry(state),alt:e.altKey};
    blockClick=false;
  });
  function dropAt(p,e,d){
    const {type,app,start,source}=d;
    const over=document.elementFromPoint(e.clientX,e.clientY);
    const dx=p.x-start.x;
    if(type==='mark'){
      const to=over?.closest('[data-mark]');
      if(to){to.classList.add('over');return ['reorder-column',{from:+d.target.dataset.mark,to:+to.dataset.mark}];}
      return;
    }
    if(type==='leaf'){
      const to=over?.closest('[data-leaf],[data-slot]');
      if(!to)return;
      to.classList.add('over');
      if(to.hasAttribute('data-slot'))return ['drop',{app,slot:+to.dataset.slot}];
      const b=to.getBoundingClientRect();
      return ['drop',{app,to:to.dataset.leaf,at:e.clientY>b.top+b.height/2,kind:'reorder'}];
    }
    if(p.x<0||p.x>1280||p.y<32||p.y>800)return;
    const box=(b,text)=>{
      const node=document.createElement('div');node.className='sim-drop';node.style.cssText=rectStyle(b);
      node.innerHTML='<span>'+esc(text)+'</span>';root.appendChild(node);
    };
    if(type==='size'){
      const f=source.frames.find(f=>f.active);
      const w=AirframeDemo.clamp(f.w+dx*Number(d.target.dataset.resizeColumn),241.6,1248);
      const x=Number(d.target.dataset.resizeColumn)===1?Math.min(f.x,1264-w):Math.max(16,f.x+f.w-w);
      box({...f,x,w},Math.round(w)+' pt');
      return ['scroll-resize',(w+10)/1258];
    }
    const home=groupOf(state,app);
    if(!home||home.pinned||state.float?.app===app)return;
    const gs=source.groups.filter(g=>!g.peek&&!g.pin);
    const near=gs.find(g=>p.x>=g.x-6&&p.x<=g.x+g.w+6);
    const split=slot=>{
      const at=source.groups.find(g=>g.index===slot)?.x || 1264;
      const w=Math.min(290,1248/(gs.length+1));
      box({x:AirframeDemo.clamp(at-w/2,16,1264-w),y:46,w,h:source.bounds.h},'New column');
      return ['drop',{app,slot}];
    };
    const origin=source.frames.find(f=>f.app===app);
    if(!d.alt && !e.altKey && origin && start.y<=origin.y+45 && d.target.dataset.frame){
      const f=source.frames.find(f=>f.app!==app&&!f.peek&&p.x>=f.x&&p.x<=f.x+f.w&&p.y>=f.y&&p.y<f.y+f.h);
      if(!f)return;
      box(f,'Swap tiles');
      return ['drop',{app,to:f.app,kind:'swap'}];
    }
    if(d.alt&&!e.altKey)return;
    if(p.x<41)return split(0);
    if(p.x>1239)return split(state.columns.length);
    if(!near)return;
    if(p.x<near.x+24)return split(near.index);
    if(p.x>near.x+near.w-24)return split(near.index+1);
    if(near.c===home){
      if(home.apps.length>1&&Math.abs(dx)>=Math.min(96,near.w/4))return split(near.index+(dx>0?1:0));
      return;
    }
    const f=source.frames.find(f=>f.index===near.index&&p.y>=f.y&&p.y<f.y+f.h)||source.frames.find(f=>f.index===near.index);
    if(!f)return;
    const at=p.y>f.y+f.h/2,tabs=near.c.tabs||near.c.remember;
    box(tabs?near:{x:f.x,y:f.y+(at?f.h*.5:0),w:f.w,h:f.h*.5},tabs?'Join tabs':at?'Join below':'Join above');
    return ['drop',{app,to:f.app,at}];
  }
  root.addEventListener('pointermove',e=>{
    const d=drag;if(!d||e.pointerId!==d.pid)return;
    const p=point(e);
    if(!d.active&&Math.hypot(p.x-d.start.x,p.y-d.start.y)<7)return;
    if(!d.active){
      d.active=true;
      root.setPointerCapture(d.pid);
    }
    e.preventDefault();markDrag();d.drop=dropAt(p,e,d);
    if(d.type!=='size'){
      const ghost=document.createElement('div');ghost.className='sim-ghost';
      ghost.style.transform='translate('+Math.min(1105,p.x+11)+'px,'+Math.min(742,p.y+9)+'px)';
      ghost.innerHTML=d.app?appIcon(d.app,23)+' '+names[d.app]:'Move column';
      root.appendChild(ghost);
    }
  });
  root.addEventListener('pointerup',e=>{
    if(!drag||drag.pid!==e.pointerId)return;
    const prev=drag;
    if(prev.active){markDrag();prev.drop=dropAt(point(e),e,prev);}
    cancelDrag();
    if(!prev.active)return;
    blockClick=true;setTimeout(()=>{blockClick=false;},0);
    if(prev.drop)dispatch(...prev.drop);
    else feedback('Drop canceled. Nothing moved.');
  });
  root.addEventListener('pointercancel',cancelDrag);
  window.addEventListener('blur',cancelDrag);
  // Search matches both Mac glyphs and their plain-English names.
  const refs=AirframeReference;
  const sectionName=id=>chapters.find(c=>c.id===id)?.title||'';
  el('section').insertAdjacentHTML('beforeend',chapters.map(c=>`<option value="${c.id}">${esc(c.title)}</option>`).join(''));
  el('via').insertAdjacentHTML('beforeend',[...new Set(refs.map(f=>f.via))].map(n=>`<option>${esc(n)}</option>`).join(''));
  const searchText=v=>v.toLowerCase().replace(/\b(?:num ?pad|numeric keypad|keypad)(?=\b|[1-3])/g,'keypad ').replace(/⌥|\balt\b/g,' option ').replace(/⇧/g,' shift ').replace(/⌘|\bcmd\b/g,' command ').replace(/⌃|\bctrl\b/g,' control ').replace(/↵|\benter\b/g,' return ').replace(/⇥/g,' tab ').replace(/\bbackslash\b/g,' \\ ').replace(/\bbacktick\b/g,' '+String.fromCharCode(96)+' ').replace(/[+]/g,' ').replace(/\s+/g,' ').trim();
  const keyText=value=>searchText(value.toLowerCase().replace(/\b(?:alt|opt|cmd|ctrl|shift|hyper|command|option|control)-/g,n=>n.slice(0,-1)+' ')).replace(/\bopt\b/g,'option').replace(/\bsemicolon\b/g,';')
    .replace(/\bhyper\b/g,'control option command shift').replace(/−|\b(minus|hyphen)\b/g,'-')
    .replace(/\b(left|right) bracket\b/g,(_,side)=>side==='left'?'[':']')
    .replace(/\bapostrophe\b/g,"'").replace(/\bcomma\b/g,',').replace(/\bperiod\b/g,'.')
    .replace(/\bequals?\b/g,'=').replace(/\bslash\b/g,'/').replace(/\bescape\b/g,'esc')
    .replace(/\bleft(?: arrow)?\b/g,'←').replace(/\bright(?: arrow)?\b/g,'→')
    .replace(/\bdown(?: arrow)?\b/g,'↓').replace(/\bup(?: arrow)?\b/g,'↑')
    .replace(/([←↓↑→])/g,' $1 ').trim().split(/\s+/);
  const modifiers=['command','option','control','shift'];
  const keysFor=refs.map(a=>a.keys.split(/ or | then /).map(keyText));
  // Match a chord as a set, so 'cmd shift 3' also finds a numbered range.
  function chord(q){
    const parts=keyText(q);
    if(!parts.some(p=>modifiers.includes(p))||!parts.every(p=>modifiers.includes(p)||p.length===1||['return','tab','esc','space','wheel','drag','click'].includes(p)))return null;
    return index=>keysFor[index].some(k=>{
      if(modifiers.some(m=>parts.includes(m)!==k.includes(m)))return false;
      return parts.every(p=>k.includes(p)||/^[1-9]$/.test(p)&&k.includes('1–9'));
    });
  }
  const lookup=refs.map(a=>searchText([sectionName(a.section),a.keys,a.title,a.detail,a.via].join(' ')));
  let page=0, matches=[];
  const pageSize=9;
  function showPage(reset=false){
    if(reset)page=0;
    const q=searchText(el('query').value).split(' ').filter(Boolean);
    const section=el('section').value, via=el('via').value;
    const matchesKeys=chord(el('query').value);
    matches=refs.map((f,i)=>i).filter(i=>(!section||refs[i].section===section)&&(!via||refs[i].via===via)&&
      (matchesKeys?matchesKeys(i):q.every(t=>lookup[i].includes(t))));
    const from=page*pageSize,count=matches.length;
    el('total').textContent=count?`${from+1}–${Math.min(from+pageSize,count)} of ${count} ${count===1?'entry':'entries'}`:'No matching entries';
    el('results').innerHTML=matches.slice(from,from+pageSize).map(i=>{
      const {title,section,keys:k,via,detail,action}=refs[i];
      return `<article class="entry"><button class="entry-head" type="button" aria-expanded="false" aria-controls="entry-${i}">
       <span class="entry-topic">${icon(glyph(section),17)}${esc(sectionName(section))}</span><strong>${esc(title)}</strong>
       ${keys(k)||`<span class="entry-via">${esc(via)}</span>`}${icon('down',17)}</button>
       <div class="entry-detail" id="entry-${i}" hidden><p><strong>${esc(via)} · </strong>${esc(detail)}</p>
         <button data-ref="${i}">${action?'Try in the demo':'Explore '+esc(sectionName(section))} ${icon('next',16)}</button></div></article>`;
    }).join('')||'<p class="no-results">No matches. Try “pin”, “Option” or “workspace”.</p>';
    el('pageBack').disabled=page===0;el('pageNext').disabled=from+pageSize>=count;
    el('pages').textContent=count?`${page+1} / ${Math.ceil(count/pageSize)}`:'';
  }
  el('results').onclick=e=>{
    const head=e.target.closest('.entry-head');
    if(head){
      const target=el(head.getAttribute('aria-controls'));target.hidden=!target.hidden;
      head.setAttribute('aria-expanded',String(!target.hidden));
    }
    const tryIt=e.target.closest('[data-ref]');
    if(tryIt){
      const item=refs[+tryIt.dataset.ref];
      jump(item.section,true);
      sim.focus({preventScroll:true});
      if(item.action){
        const id=item.action;
        if(!basics[item.section].includes(id)){expanded=true;renderControls();}
        prepareAction(item);
        dispatch(id,autoplayValues[id]);
        const button=el('actions').querySelector('[data-action="'+id+'"]');
        if(button)el('actions').scrollTop=button.offsetTop-el('actions').offsetTop-8;
      }
    }
  };
  // A reference link should demonstrate the requested transition, even for toggles.
  function prepareAction({section,action:id,title}){
    const doIt=(code,value)=>act(state,code,value);
    if(section==='zoom'&&['focus-up','focus-down','fullscreen','next-group','prev-group'].includes(id))doIt('zoom');
    if(['prev-tab','focus-up','move-up'].includes(id))doIt('focus-down');
    if(section==='zoom'&&id==='focus-up')doIt('center-focus');
    if(['focus-right','move-right','join-right','tab-right','move-group-right'].includes(id)&&!state.scrolling){
      if(id==='move-group-right')doIt('move-group-left');
      else doIt('focus-left');
    }
    if(id==='join-up'||id==='join-down'){
      doIt('flatten');
      state.axis='y';
    }
    if(section==='tiles'&&/^(join-|exit-service|float|flatten)/.test(id))doIt('service');
    if(['tab-back','tab-fresh'].includes(id))doIt('pop-right');
    if(section==='scroll'){
      if(id==='mode'&&title==='Scroll one workspace')doIt('mode');
      if(['toggle-tabs','balance','next-tab','prev-tab','pop-left','pop-right','scroll-up','scroll-down'].includes(id))doIt('stack');
      if(['scroll-down','next-tab'].includes(id))doIt('scroll-up');
      if(id==='scroll-left')doIt('scroll-right');
      if(id==='auto-width'||id==='preview')doIt('scroll-resize');
      if(id==='center-policy'){doIt('scroll-right');doIt('scroll-resize',.65);}
      if(id==='center'||id==='center-once')doIt('scroll-right');
      if(id==='fixed'){doIt('limit',3);for(let n=0;n<3;n++)doIt('less');}
    }
    if(section==='pin'&&id!=='pin-left'&&id!=='pin-right'){
      if(id==='toggle-tabs')doIt('toggle-tabs');
      doIt('pin-left');
      if(id==='scroll-left')doIt('include-pin');
      if(id==='wheel-left'||id==='full')doIt('scroll-right');
      if(id==='wheel-left')doIt('scroll-right');
    }
    if(id==='undo')doIt('transfer');
    if(id==='space-swipe')doIt('link-space');
    if(id==='back')doIt('workspace',2);
    if(id==='inspector')doIt('inspector');
    if(id==='deck-open'||id==='deck-open-all')doIt('deck-cancel');
    if(id==='deck-workspace')doIt('deck-desk');
    if(id==='deck-badges')doIt('deck-badges');
    if(id==='deck-confirm')doIt('deck-review');
    if(id==='deck-release-space')doIt('deck-peek');
    if(id==='deck-release'||id==='deck-activate')doIt('deck-next');
    if(id==='terminal-confirm'||id==='terminal-cancel')doIt('terminal-close');
    if(id==='terminal-clear-pane')doIt('terminal-herdr');
    if(id==='terminal-waiting'||id==='terminal-clear')doIt('terminal-needs-input');
    if(['terminal-next','terminal-prev','terminal-select'].includes(id))doIt('terminal-new');
    if(id==='terminal-toggle')doIt('terminal-toggle');
    if(id==='companion-open')doIt('companion-escape');
    if(id==='companion-restore')doIt('companion-save','Sierra');
    if(id==='companion-undo'||id==='companion-restore')doIt('companion-send','3');
    if(/^companion-(search|filter|close-tab|refresh|activate|next|prev)$/.test(id)||title==='Back out of browser search')doIt('companion-browser');
    if(id==='diff')doIt('open-config');
    paint(root,state);
  }
  ['section','via','query'].forEach(id=>el(id).addEventListener('input',()=>showPage(true)));
  el('clear').onclick=()=>{el('section').value=el('via').value=el('query').value='';showPage(true);};
  function turnPage(amount){
    page+=amount;showPage();$('.finder').scrollIntoView({block:'start'});
  }
  el('pageBack').onclick=()=>turnPage(-1);el('pageNext').onclick=()=>turnPage(1);
  document.querySelectorAll('[data-copy]').forEach(button=>button.onclick=async()=>{
    const fallback=()=>{const sel=getSelection(),range=document.createRange();range.selectNodeContents(button.previousElementSibling);sel.removeAllRanges();sel.addRange(range);};
    try{await navigator.clipboard.writeText(button.dataset.copy);button.innerHTML=icon('check',18);setTimeout(()=>{button.innerHTML=icon('copy',18);},1600);}
    catch{fallback();}
  });
  // Embed the cue sheets in classic scripts. Opening index.html from Finder needs no server.
  const film=el('film');
  const media={
    short:{data:AirframeHighlights,src:'tour/highlights.mp4',label:'Overview'},
    full:{data:AirframeFilm,src:'tour/airframe.mp4',label:'Full tour'}
  };
  const timecode=seconds=>Math.floor(seconds/60)+':'+num(Math.floor(seconds%60));
  let edition='',current=-1,times=[],track=null,cc=false;
  const movies=[...document.querySelectorAll('[data-movie]')];
  for(const button of movies){
    const movie=media[button.dataset.movie];
    button.innerHTML=movie.label+' <span>'+timecode(Math.round(movie.data.duration))+'</span>';
  }
  function selectedTrack(){
    // The local cue sheet includes the current line even when CC is enabled
    // mid-sentence. Some MP4 decoders only deliver in-band cues from then on.
    return track||[...film.textTracks].find(t=>['captions','subtitles'].includes(t.kind));
  }
  function showCaptions(show){
    cc=show;
    const target=selectedTrack();
    for(const t of film.textTracks){
      if(t.kind==='captions'||t.kind==='subtitles')t.mode=t===target&&show?'showing':'hidden';
    }
    el('cc').hidden=!target;
    el('cc').setAttribute('aria-pressed',String(cc));
    el('cc').title=cc?'Hide captions':'Show captions';
  }
  function updateTrack(data){
    if(window.VTTCue&&data.cues?.length){
      if(!track)track=film.addTextTrack('captions','English','en');
      track.mode='hidden';
      for(const cue of Array.from(track.cues||[]))track.removeCue(cue);
      for(const cue of data.cues)track.addCue(new VTTCue(cue.start,cue.end,cue.text));
    }
    showCaptions(cc);
  }
  function highlightTime(){
    const next=Math.max(0,times.findLastIndex(c=>c.start<=film.currentTime+.035));
    if(current===next)return;
    current=next;
    const nav=el('filmChapters');
    for(const [i,n] of [...nav.children].entries())n.setAttribute('aria-current',String(i===current));
    const a=nav.children[current];
    if(a){
      const offset=a.getBoundingClientRect().left-nav.getBoundingClientRect().left;
      if(offset<4||offset+a.offsetWidth>nav.clientWidth-4)nav.scrollLeft+=offset-18;
    }
  }
  function playMovie(kind,id){
    stopWalk();
    const movie=media[kind];
    const dialog=el('cinema');
    if(!dialog.open)dialog.showModal();
    if(edition!==kind){
      film.pause();
      edition=kind;
      film.src=movie.src;
      times=movie.data.chapters;
      el('saveFilm').href=movie.src;
      for(const btn of movies)btn.setAttribute('aria-pressed',String(kind===btn.dataset.movie));
      el('filmChapters').innerHTML=times.map((c,i)=>`<button data-seek="${i}"><b>${timecode(c.start)}</b>${esc(c.title)}</button>`).join('');
      updateTrack(movie.data);
      el('filmError').hidden=true;
    }
    if(id)film.currentTime=times.find(c=>c.id===id)?.start||0;
    current=-1;
    highlightTime();
    film.play().catch(()=>{ /* The player also has native controls for browsers that restrict autoplay. */ });
  }
  film.addEventListener('loadedmetadata',highlightTime);
  // WebKit can reset the script track when the MP4 subtitle stream arrives
  // after metadata. Apply the viewer's choice once the new source has a frame.
  film.addEventListener('loadeddata',()=>showCaptions(cc));
  film.addEventListener('error',()=>{el('filmError').hidden=false;});
  film.addEventListener('timeupdate',highlightTime);
  film.textTracks.addEventListener('change',()=>{
    if(film.readyState<film.HAVE_CURRENT_DATA)return;
    cc=Array.from(film.textTracks).some(t=>['captions','subtitles'].includes(t.kind)&&t.mode==='showing');
    el('cc').setAttribute('aria-pressed',String(cc));
  });
  el('cc').onclick=()=>showCaptions(!cc);
  el('cinema').addEventListener('close',()=>film.pause());
  el('filmChapters').onclick=e=>{
    const btn=e.target.closest('[data-seek]');
    if(btn)playMovie(edition,times[+btn.dataset.seek].id);
  };
  for(const btn of movies)btn.onclick=()=>playMovie(btn.dataset.movie,'open');
  el('watch').onclick=()=>playMovie(edition||'short');
  el('watchChapter').onclick=()=>playMovie('full',chapter.id);
  el('filmTry').onclick=()=>{
    const active=times[current]?.id;
    jump(['open','end'].includes(active)?'zoom':active,true);
    sim.focus({preventScroll:true});
  };
  const fromHash=()=>location.hash.replace('#demo-','');
  window.addEventListener('hashchange',()=>{if(location.hash.startsWith('#demo-'))jump(fromHash(),true);});
  choose(fromHash(),false);showPage(true);
  if(location.hash.startsWith('#demo-'))el('playground').scrollIntoView({behavior:'instant'});
})();
