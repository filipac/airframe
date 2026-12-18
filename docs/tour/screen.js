/* Coordinates are in the demo's 1280 × 800 point display, never physical display coordinates. */
(() => {
  'use strict';
  const {asset,icon:ic,appIcon:logo,esc}=AirframeArt;
  const {render:appHTML,titles,lights}=AirframeWindows;
  const {names,groupOf,all,viewport,locked}=AirframeDemo;
  const appKeys=Object.keys(names);
  const number=app=>'W'+(appKeys.indexOf(app)+1);
  const r=(x,y,w,h)=>({x,y,w,h});
  const rectStyle=b=>`left:${b.x}px;top:${b.y}px;width:${b.w}px;height:${b.h}px`;
  const style=(b,z=0)=>`style="${rectStyle(b)};z-index:${z}"`;
  function parts(b,axis,weights,gap=10,accordion=-1){
    const len=axis==='x'?b.w:b.h;
    const total=weights.reduce((a,b)=>a+b,0);
    if(accordion>=0)gap=0;
    const strip=Math.min(36,len/weights.length*.66);
    let at=0;
    return weights.map((p,i)=>{
      const size=accordion>=0?(i===accordion?len-(weights.length-1)*strip:strip):p/total*(len-(weights.length-1)*gap);
      const slot=axis==='x'?r(b.x+at,b.y,size,b.h):r(b.x,b.y+at,b.w,size);
      at+=size+gap;
      return slot;
    });
  }
  function geometry(s){
    const frames=[],groups=[],tabs=[];
    const scroll=s.scrolling?viewport(s):null;
    const showIndicator=scroll&&scroll.cols.length>1&&(s.icons||scroll.cols.length>scroll.last-scroll.first+1);
    const bounds=r(16,46,1248,showIndicator?684:738);
    const focused=groupOf(s);
    function frame(app,b,extra={}){
      frames.push({app,...b,active:app===s.focus,...extra});
    }
    function group(c,b,options={}){
      const index=s.columns.indexOf(c);
      groups.push({c,index,...b,...options});
      if(options.peek){
        frame(c.last,b,{peek:true,offset:options.offset,span:options.span,active:false});
        return;
      }
      if(options.collapsed){frame(c.last,b,{folded:true});return;}
      if(c.tabs&&c.apps.length>1){
        tabs.push({...b,h:39,c,index});
        frame(c.last,r(b.x,b.y+43,b.w,b.h-43),{index});
      }else{
        const weights=c.apps.length===2?[c.ratio,1-c.ratio]:c.apps.map(()=>1);
        const slots=parts(b,c.axis,weights,10,c.accordion?c.apps.indexOf(c.last):-1);
        c.apps.forEach((app,i)=>frame(app,slots[i],{index,folded:c.accordion&&c.last!==app}));
      }
    }
    if(s.center||s.fullscreen){
      const box=s.fullscreen?bounds:r(78,83,1124,664);
      frame(s.focus,box);
    }else if(s.zoom&&focused){
      group(focused,bounds);
    }else if(scroll){
      for(const entry of scroll.result){
        group(entry.c,r(entry.x,bounds.y,entry.width,bounds.h),
          {pin:entry.pin,peek:entry.peek,offset:entry.clip,span:scroll.widths[entry.i]});
      }
    }else{
      const slots=parts(bounds,s.axis,s.columns.map(c=>c.weight),10,s.accordion?s.columns.indexOf(focused):-1);
      s.columns.forEach((c,i)=>group(c,slots[i],{collapsed:s.accordion&&focused!==c}));
    }
    if(s.float&&!locked(s))frame(s.float.app,s.float,{floating:true});
    return {frames,groups,tabs,scroll,showIndicator,bounds};
  }

  function menu(s){
    let app=names[s.focus]||'Finder';
    if(s.panel?.open&&s.id==='terminal')app='Ghostty';
    if(s.id==='config'&&['open','diff','invalid','reload'].includes(s.view))app='Code';
    if(s.id==='automation')app='Terminal';
    const wait=s.panel?.waitingCount;
    const indicator=s.paused?'Paused':s.prefix?'Service':s.desk+' · '+s.workspace+(s.scrolling?'  〉':'');
    return `<div class="sim-menu">
      <svg width="20" height="22" viewBox="0 0 24 26" fill="currentColor" aria-hidden="true"><path d="M13 6C12 3 15 0 18 0c0 3-2 6-5 6ZM12 8C7 5 3 7 2 12c-1 6 4 14 7 13 3-1 4-1 7 0 2 0 5-4 6-7-5-2-5-8-1-10-4-4-7-1-9 0Z"/></svg>
      <b>${esc(app)}</b><span>File</span><span>Edit</span><span>View</span><span>Window</span><span>Help</span><i></i>
      ${wait?`<b>ⓘ ${wait} waiting</b>`:''}<strong>${esc(indicator)}</strong>${ic('battery',24)}${ic('wifi',19)}${ic('search',17)}
      <span>Wed 17 Jun &nbsp;9:41</span></div>`;
  }
  function renderFrame(f,s){
    const cls=['sim-frame','sim-app-'+f.app,f.active?'sim-active':'sim-inactive',
      f.peek?'sim-peek':'',f.folded?'sim-fold':'',f.floating?'sim-floating':'',
      s.dim&&!f.active?'sim-dim':''].join(' ');
    const box=f.peek?`style="width:${f.span}px;margin-left:-${f.offset}px"`:'';
    const badge=f.peek?`<span class="sim-peek-label">${logo(f.app,27)} ${ic(f.offset?'left':'right',17)}</span>`:'';
    const content=f.folded?`<strong>${logo(f.app,20)} ${names[f.app]}</strong>`:`<div class="sim-inside" aria-hidden="true" ${box}>${s.panel && AirframePanels.windowContent?.(s.panel,f.app) || appHTML(f.app)}</div>`;
    const desc=(f.peek?'Show ':'Focus ')+names[f.app]+', '+(s.panel?.windows?.find(w=>w.app===f.app)?.title||titles[f.app]);
    return `<div class="${cls}" ${style(f,f.floating?8:f.active?3:2)}
      data-frame="${f.app}" data-motion="app-${f.app}" data-action="choose" data-value="${f.app}" role="button"
      aria-label="${desc}" aria-pressed="${f.active}" tabindex="0">${content}${badge}</div>`;
  }
  function tabBar({c,index,...box}){
    return `<div class="sim-tabs" ${style(box,4)} data-motion="bar-${index}" role="group" aria-label="Group tabs">
    ${c.apps.map(app=>`<button aria-pressed="${app===c.last}" data-tab="${app}" data-action="choose" data-value="${app}">${logo(app,21)}<span>${names[app]} · ${titles[app]}</span></button>`).join('')}</div>`;
  }
  function indicator(s,v){
    const chip=(dir,off)=>`<button data-action="indicator-${dir}" aria-label="Scroll ${dir}" ${off?'disabled':''}>${ic(dir,19)}</button>`;
    const dots=v.cols.map((c,i)=>`<button aria-label="Focus column ${i+1}, ${names[c.last]}" title="${names[c.last]} · Drag to reorder" class="${i>=v.first&&i<=v.last?'inside':''}" data-mark="${i}" data-action="choose" data-value="${c.last}" aria-pressed="${i===v.idx}">${s.icons?logo(c.last,22):'<i></i>'}</button>`).join('');
    return `<div class="sim-strip" role="group" aria-label="Scrolling indicator">${chip('left',v.idx===0)}<div>${dots}</div><b>${v.first+1}${v.last===v.first?'':'–'+(v.last+1)} / ${v.cols.length}</b>${chip('right',v.idx===v.cols.length-1)}</div>`;
  }
  function debug(s,g){
    const tree=s.columns.map((c,i)=>`<div class="tree-row">${c.apps.length>1?`<span>N${i+2} &nbsp; ${c.tabs?'Tabs':(c.axis==='y'?'Vertical':'Horizontal')}</span>`:''}
      ${c.apps.map(a=>`<b class="${a===s.focus?'on':''}" style="margin-left:${c.apps.length>1?17:0}px">${number(a)} &nbsp; ${names[a]} ${!g.frames.some(f=>f.app===a)?' · hidden':''}</b>`).join('')}</div>`).join('');
    const marks=g.groups.filter(x=>x.c.apps.length>1).map(x=>`<div class="sim-n" style="${rectStyle(r(x.x-5,x.y-5,x.w+10,x.h+10))}"><span>N${x.index+2}</span></div>`).join('')+
      g.frames.map(f=>`<div class="sim-w ${f.active?'on':''}" style="${rectStyle(f)}"><span>${number(f.app)} &nbsp; ${Math.round(f.w)} × ${Math.round(f.h)}</span></div>`).join('');
    return `<div class="sim-debug" aria-hidden="true">${marks}<div class="sim-tree">Layout Debug<small>N1 &nbsp; Horizontal</small>${tree}</div></div>`;
  }
  function inspect(s){
    const canEdit=!locked(s);
    const slot=i=>`<button class="sim-insert" data-action="tree-at" data-value="${i}" data-slot="${i}" aria-label="Place the focused window in slot ${i+1}" ${canEdit?'':'disabled'}>${ic('plus',17)}</button>`;
    const items=s.columns.map((c,i)=>slot(i)+`<div class="sim-branch" style="flex:${c.weight}">${c.apps.map(a=>`<button data-leaf="${a}" data-action="choose" data-value="${a}" aria-pressed="${a===s.focus}">
      <small>${number(a)}${c.tabs?' · Tab':''}</small>${logo(a,34)}<strong>${names[a]}</strong></button>`).join('')}</div>`).join('');
    return `<section class="sim-map" aria-label="Workspace Inspector" data-motion="inspector">
      <div class="sim-mapbar"><button data-action="inspector" aria-label="Close Inspector">${ic('close',18)}</button>Workspace Inspector<span>${s.desk} · ${s.workspace}</span></div>
      <div class="sim-grid">${items+slot(s.columns.length)}</div>
      <div class="sim-mapfoot"><button data-action="debug" aria-pressed="${!!s.debug}">${ic('inspect',18)} Layout Debug</button>
       <span>${canEdit?'Drag a window to another tile or a +':'Restore the group to edit'}</span>
       <button data-action="tree-zoom">${ic('zoom',17)} ${s.zoom?'Restore':'Zoom'}</button>
      </div>
    </section>`;
  }
  function monitors(s){
    const screens=s.slots[s.desk].map((n,display)=>{
      const page=s.pages[s.desk][n]||[];
      const active=display===s.monitor;
      const cols=page.map((g,i)=>`<div>${g.map((a,j)=>`<button data-action="display-focus" data-value="${display}/${i}/${j}" class="sim-app-${a}" aria-pressed="${active&&a===s.focus}"><div class="sim-inside">${appHTML(a)}</div><span>${logo(a,25)} ${names[a]}</span></button>`).join('')}</div>`).join('');
      return `<div class="sim-monitor ${active?'current':''}" data-motion="display-${display}">
         <div class="sim-mon-label"><span>${display?'Built-in':'Main display'}</span><b>${s.desk} · ${n}</b></div>
         <div class="sim-mon-screen"><div>${cols||'<span>Empty workspace</span>'}</div></div>
         <div class="sim-mon-base"></div><small>${s.modes[s.desk+display]?'Scrolling':'Tiling'} · ${page.flat().length} windows</small>
       </div>`;
    }).join('');
    return `<section class="sim-displays">
      <div class="sim-desks">${['Home','Work'].map(d=>`<button data-action="visit-desk" data-value="${d}" aria-pressed="${d===s.desk}">${d}</button>`).join('')}</div>
      <div class="sim-side">${screens}</div>
      <div class="sim-spaces">${Array.from({length:9},(_,i)=>`<button data-action="workspace" data-value="${i+1}" aria-pressed="${String(i+1)===s.workspace}" class="${s.pages[s.desk][i+1]?.length?'used':''}">${i+1}</button>`).join('')}</div>
      <small>${s.linked?'Linked to macOS Spaces':'Independent desks'} &nbsp; · &nbsp; ${s.monitor?'Built-in display':'Main display'} focused</small>
    </section>`;
  }

  function content(s,g=geometry(s)){
    if(s.id==='spaces')return menu(s)+monitors(s);
    const groupChips=g.groups.map(b=>b.pin?`<span class="sim-pin" style="left:${b.x+b.w-43}px;top:${b.y+b.h-44}px">${ic('pin',19)}</span>`:'').join('');
    const handles=s.scrolling&&!locked(s)?g.groups.filter(b=>!b.peek&&!b.pin&&b.c.last===s.focus).map(b=>{
      const reverse=b.x+b.w>=1263;
      return `<button type="button" aria-label="Drag to resize this column" class="sim-grip" data-resize-column="${reverse?'-1':'1'}" data-action="scroll-resize" style="left:${b.x+(reverse?0:b.w)-8}px;top:${b.y+b.h*.5-54}px"></button>`;
    }).join(''):'';
    const empty=s.columns.length?'':'<div class="sim-empty">Empty workspace</div>';
    const map=s.map?inspect(s):'';
    const panels=s.panel?`<div class="af-panels">${AirframePanels.render(s.panel)}</div>`:'';
    const tools=['config','automation'].includes(s.id)?`<div class="sim-tools">${AirframeTools.render(s)}</div>`:'';
    const echo=s.zoom||s.center?`<div class="sim-echo">${s.center?'Center Focus':s.columns.indexOf(groupOf(s))+1+' / '+s.columns.length+' · Group Zoom'}</div>`:'';
    return menu(s)+empty+g.frames.map(f=>renderFrame(f,s)).join('')+g.tabs.map(tabBar).join('')+
      (g.showIndicator&&!locked(s)?indicator(s,g.scroll):'')+groupChips+handles+echo+
      (s.debug?debug(s,g):'')+map+panels+tools;
  }
  function paint(root,s){
    root.className='af-display'+(s.center?' is-centered':'')+
      (!s.fx||s.paused?' no-effects':'')+(s.scrolling&&!s.border?' transient':'')+(s.map?' show-map':'')+
      (s.id==='drag'?' show-grab':'');
    root.dataset.chapter=s.id;
    root.innerHTML=content(s);
  }

  // Transition only the elements that actually moved. The film can pause and seek each animation.
  function capture(root){
    const scale=root.getBoundingClientRect().width/1280;
    const rects=new Map();
    if(scale>0)for(const el of root.querySelectorAll('[data-motion]')){
      const b=el.getBoundingClientRect();
      rects.set(el.dataset.motion,{left:b.left,top:b.top,w:b.width,h:b.height,scale});
    }
    return rects;
  }
  function animate(root,before,duration=380){
    if(!before||!duration||root.classList.contains('no-effects'))return;
    const options={duration,easing:'cubic-bezier(.2,.82,.22,1)'};
    for(const el of root.querySelectorAll('[data-motion]')){
      const old=before.get(el.dataset.motion);
      if(!old){el.animate([{opacity:0},{opacity:1}],options);continue;}
      const b=el.getBoundingClientRect();
      if(b.width<1||b.height<1)continue;
      const x=(old.left-b.left)/old.scale, y=(old.top-b.top)/old.scale;
      if(Math.abs(x)+Math.abs(y)+Math.abs(old.w-b.width)+Math.abs(old.h-b.height)<1)continue;
      const kx=old.w/b.width,ky=old.h/b.height;
      if(el.classList.contains('sim-frame') && !el.classList.contains('sim-fold') && Math.min(kx,ky)>.23){
        const w=el.offsetWidth,h=el.offsetHeight;
        el.animate([{transform:`translate(${x}px,${y}px)`,width:w*kx+'px',height:h*ky+'px'},
                    {transform:'translate(0,0)',width:w+'px',height:h+'px'}],options);
      }else if(!el.classList.contains('sim-map')){
        el.animate([{transform:`translate(${x}px,${y}px) scale(${kx},${ky})`},{transform:'none'}],options);
      }
    }
  }
  window.AirframeScreen={content,paint,capture,animate,geometry,rectStyle};
})();
