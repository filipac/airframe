/* A seekable recording of the same model the reader can operate on the website. */
(() => {
  'use strict';
  const $=id=>document.getElementById(id);
  const {esc,icon,appIcon}=AirframeArt;
  const {act,init,names}=AirframeDemo;
  const {geometry,paint,capture,animate,rectStyle}=AirframeScreen;
  const root=$('desktop');
  const pad=i=>String(i).padStart(2,'0');
  const unit=x=>Math.min(1,Math.max(0,x));
  const ease=x=>1-Math.pow(1-unit(x),3);
  const smooth=x=>unit(x)*unit(x)*(3-2*unit(x));
  const fade=(el,v,dy=0)=>{
    el.style.opacity=unit(v);
    el.style.transform='translateY('+dy+'px)';
  };
  const assets=async()=>{
    await Promise.all([...document.images].filter(el=>!el.complete).map(el=>el.decode().catch(()=>null)));
    await document.fonts.ready;
  };
  let movie, take, stageKey, animations=[], path;
  const isCover=shot=>['open','end'].includes(shot.chapter);
  async function load(data){
    movie=data;
    let state, previous;
    for(const shot of data.shots){
      if(isCover(shot))continue;
      if(shot.chapter!==previous||shot.options.reset)state=init(shot.chapter);
      previous=shot.chapter;
      const apply=a=>act(state,a.id,a.value??undefined);
      for(const setup of shot.before)apply(setup);
      shot.states=[structuredClone(state)];
      for(const cmd of shot.actions){
        cmd.result=apply(cmd);
        if(!cmd.result)throw new Error('No action result in '+shot.chapter+' / '+shot.label+' / '+cmd.id);
        shot.states.push(structuredClone(state));
      }
    }
    const panels=['code','notes','browser'];
    document.querySelectorAll('.device').forEach((el,i)=>{
      const name=panels[i];
      el.innerHTML=`<div class="af-display"><div class="sim-frame sim-app-${name}"><div class="sim-inside">${AirframeWindows.render(name)}</div></div></div>`;
    });
    const files=['granite.jpg','dusk.svg','boats.jpg','camp.jpg','valley.jpg','night.jpg','mist.jpg','river.jpg'];
    await Promise.all(files.map(name=>{
      const img=new Image();
      img.src=AirframeArt.asset(name);
      return img.decode();
    }));
    await Promise.all(['585 70px "Instrument Sans"','italic 400 80px "Instrument Serif"'].map(f=>document.fonts.load(f)));
    return data.shots.length;
  }
  function keyboard(keys){
    const row=$('keys');
    if(!keys){row.innerHTML='';return;}
    row.innerHTML=keys.trim().split(/\s+(then|or)\s+/).map(group=>{
      if(group==='then'||group==='or')return '<span>'+group+'</span>';
      const list=group.split(/\s+/);
      return `<div class="chord">${list.map(k=>`<kbd class="${k.length>1?'word':''}">${esc(k)}</kbd>`).join('')}</div>`;
    }).join('');
    row.className=row.querySelectorAll('kbd').length>5?'compact':'';
    if(row.scrollWidth>row.clientWidth||row.offsetHeight>90)row.className='compact';
  }
  function press(shot,current){
    const groups=[...$('keys').querySelectorAll('.chord')];
    for(const key of $('keys').querySelectorAll('kbd'))key.classList.remove('pressed');
    if(current<0||!groups.length)return;
    const cmd=shot.actions[current];
    const series=TourChapters.find(c=>c.id===shot.chapter);
    const binding=series.actions.find(a=>a.id===cmd.id);
    // Highlight the exact keys even if a legend shows several alternatives.
    let key=shot.options.press?.[current]??binding?.keys;
    if(!key)return;
    const at=cmd.id==='companion-workspace'&&groups.length===2?']':key;
    const tokens=at.trim().split(/\s+/);
    const matches=groups.map(group=>[...group.children].filter(k=>tokens.includes(k.textContent)||
      k.textContent==='1–9'&&/^[1-9]$/.test(tokens.at(-1))||/^[1-9]$/.test(k.textContent)&&tokens.includes('1–9')));
    let best=matches.sort((a,b)=>b.length-a.length)[0];
    if(best.length!==tokens.length&&tokens.length>1)return;
    for(const k of best)k.classList.add('pressed');
  }
  function heading(shot){
    const {index,chapter,chapterTitle,label,options,actions}=shot;
    const series=TourChapters.find(c=>c.id===chapter);
    const action=series.actions.find(a=>a.id===actions[0]?.id);
    $('chapterNum').textContent=pad(index)+' / '+pad(movie.chapters.length-2);
    $('chapterTitle').textContent=chapterTitle;
    $('section').style.fontSize=chapterTitle.length>=18?'24px':'26px';
    const words=label.split(' ');
    const last=words.pop();
    $('label').innerHTML=esc(words.join(' '))+' <em>'+esc(last)+'</em>';
    const keys=options.keys??action?.keys;
    keyboard(keys);
    const hint=options.note||(!keys&&action?.help?.length<97?action.help:'');
    $('note').textContent=hint;
    const heading=$('label');
    let fs=73;
    do{
      heading.style.fontSize=fs+'px';
      fs--;
    }while(fs>42&&(heading.scrollWidth>heading.clientWidth||heading.offsetHeight>fs*3.47||$('copy').offsetHeight>511));
    $('meter').innerHTML=movie.chapters.slice(1,-1).map((_,i)=>`<i class="${i+1===index?'here':i+1<index?'done':''}"></i>`).join('');
  }
  function cover(shot,f){
    const out=shot.chapter==='end',t=f/movie.fps;
    const exit=smooth((f-shot.frames+11)/11);
    for(const [i,el] of [...document.querySelectorAll('.device')].entries()){
      const amount=ease((t-.05-i*.13)/.8);
      const x=(1-amount)*(175+22*i);
      const angle=([8,2,-5][i])+(1-amount)*6;
      el.style.opacity=amount;
      el.style.transform='translate('+x+'px,'+((1-amount)*115)+'px) rotate('+angle+'deg)';
    }
    $('headline').innerHTML=out?'Try the<em>playground.</em>':'Every window<em>in its place.</em>';
    $('tagline').innerHTML=out?icon('github',36)+' github.com/filipac/airframe':esc(shot.options.note||'A guided tour for macOS');
    for(const [i,el] of [...$('slateLabel').children].entries()){
      const p=ease((t-.08-i*.2)/.67);
      fade(el,p,(1-p)*40);
    }
    fade($('slate'),1-exit*(out?1:.85),-exit*11);
  }
  // Coordinates use the demo's 1280 × 800 logical desktop, independent of output size.
  const box=el=>{
    if(!el)return null;
    const r=el.getBoundingClientRect(),b=root.getBoundingClientRect(),k=1280/b.width;
    return {x:(r.x-b.x)*k,y:(r.y-b.y)*k,w:r.width*k,h:r.height*k};
  };
  const center=b=>[b.x+b.w/2,b.y+b.h/2];
  function gesture(shot){
    const kind=shot.options.drag, o=shot.options, item=shot.actions.at(-1);
    if(!item||!kind&&!o.point)return null;
    const before=shot.states.at(-2),after=shot.states.at(-1);
    paint(root,before);
    const target=sel=>box(root.querySelector(sel));
    const lookup=state=>geometry(state).frames.find(r=>r.app===state.focus);
    const a=lookup(before),b=lookup(after);
    const pointer={at:item.frame,kind,app:before.focus};
    if(o.point){
      const region=target(o.point);
      if(!region)throw new Error('Missing target '+o.point+' for '+shot.label);
      const to=center(region);
      return {...pointer,to,from:[to[0]-170,to[1]+106]};
    }
    let from=center(a),to=center(b),highlight=b,name='New column';
    switch(kind){
      case 'short':
        to=[from[0]+122,from[1]-16];break;
      case 'join':{
        const beside=geometry(before).frames.find(r=>r.app!==a.app&&Math.abs(r.x+r.w+10-a.x)<3);
        if(beside){
          to=[beside.x+beside.w/2,beside.y+beside.h*.78];
          highlight={x:beside.x,y:beside.y+beside.h/2,w:beside.w,h:beside.h/2};
        }
        name='Join below';break;
      }
      case 'divider':to=[a.x-5,315];break;
      case 'edge':to=[1261,290];break;
      case 'cancel':name='Drop canceled';to=[from[0]-202,from[1]+110];highlight=null;break;
      case 'swap':
        name='Swap tiles';from=[from[0],a.y+21];break;
      case 'resize':{
        const grip=target('.sim-grip');
        from=center(grip);to=[from[0]+a.w-b.w,from[1]];
        name=Math.round(b.w)+' pt';break;
      }
      case 'mark':{
        const marks=root.querySelectorAll('[data-mark]');
        from=center(box(marks[0]));to=center(box(marks[1]));
        name='Move column';highlight=null;break;
      }
      case 'map-split':case 'map-join':{
        const fromTile=target('[data-leaf="'+before.focus+'"]');
        const destination=AirframeDemo.groupOf(after);
        const other=destination.apps.find(app=>app!==after.focus);
        const end=kind==='map-split'?target('[data-slot="'+after.columns.indexOf(destination)+'"]'):target('[data-leaf="'+other+'"]');
        from=center(fromTile);to=center(end);highlight=null;
        name=kind==='map-split'?'New column':'Join group';break;
      }
    }
    return {...pointer,from,to,highlight,name};
  }
  function cursor(frame){
    const el=$('pointer');
    if(!path){el.style.display='none';return;}
    const {at,from,to,kind,name,highlight,app}=path;
    const t=(frame-at)/movie.fps;
    const visible=t>=-1.42 && t<.69;
    el.style.display=visible?'block':'none';
    let hint=$('ghost'),tip=$('drop');
    if(!visible){hint?.remove();tip?.remove();return;}
    const amount=smooth((t+1.23)/1.1),down=kind&&t>=-1.22&&t<0;
    const x=from[0]+amount*(to[0]-from[0]);
    const y=from[1]+amount*(to[1]-from[1])-Math.sin(amount*Math.PI)*28;
    el.style.transform='translate('+x*1.0375+'px,'+y*1.0375+'px)';
    el.style.opacity=Math.min(smooth((t+1.42)*5),smooth((.68-t)*4));
    el.lastElementChild.style.transform='scale('+(down||Math.abs(t)<.08?.88:1)+')';
    const ringTime=down?t+1.22:t;
    $('pulse').style.opacity=ringTime>=0?1-unit(ringTime/.46):0;
    $('pulse').style.transform='scale('+(.28+1.36*ease(ringTime/.5))+')';
    if(down){
      if(!hint){
        hint=document.createElement('span');hint.id='ghost';hint.className='sim-ghost';
        hint.innerHTML=appIcon(app,22)+' '+(highlight?names[app]:esc(name));
        root.appendChild(hint);
      }
      hint.style.transform='translate('+Math.min(1270-hint.offsetWidth,x+20)+'px,'+Math.min(744,y+10)+'px)';
      if(highlight){
        if(!tip){
          tip=document.createElement('div');tip.id='drop';tip.className='sim-drop';
          tip.style.cssText=rectStyle(highlight);
          tip.innerHTML='<span>'+esc(name)+'</span>';
          root.appendChild(tip);
        }
        tip.style.opacity=smooth((amount-.43)*3.2);
      }
    }else{hint?.remove();tip?.remove();}
  }
  async function begin(n){
    if(n===take)return;
    const shot=movie.shots[n];
    take=n;stageKey=-1;animations=[];path=null;
    $('canvas').className=isCover(shot)?(shot.chapter==='end'?'cover outro':'cover'):'';
    if(!isCover(shot)){
      $('stage').style.transform='none';
      heading(shot);
      path=gesture(shot);
      paint(root,shot.states[0]);
    }
    await assets();
  }
  async function draw(n,frame){
    await begin(n);
    const shot=movie.shots[n],fps=movie.fps;
    if(isCover(shot)){cover(shot,frame);return;}
    const actions=shot.actions;
    const active=actions.filter(a=>a.frame<=frame).length;
    const time=frame/fps;
    const first=!shot.ordinal,enter=ease(time/(first?.75:.34));
    if(active!==stageKey){
      stageKey=active;
      animations=[];
      if(active){
        paint(root,shot.states[active-1]);
        const before=capture(root);
        paint(root,shot.states[active]);
        animate(root,before,540);
        // Keep window text sharp while bringing an overlay forward.
        const action=actions[active-1].id;
        if(/^(deck-(open|open-all|review|peek)|companion-(open|browser|commands)|terminal-(toggle|companion|browser|deck|menu|close))$/.test(action)){
          const layer=root.querySelector('.afp-combo')||root.querySelector('.afp-root');
          if(layer)layer.animate([{opacity:.06,scale:'.96'},{opacity:1,scale:'1'}],{duration:285,easing:'ease-out'});
        }
        animations=root.getAnimations({subtree:true});
        for(const a of animations)a.pause();
      }else paint(root,shot.states[0]);
      await assets();
    }
    if(active){
      const ms=(frame-actions[active-1].frame)*1000/fps;
      for(const animation of animations)animation.currentTime=Math.max(0,ms);
    }
    $('stage').style.transform=first?'translateX('+((1-enter)*55)+'px)':'none';
    $('stage').style.opacity=first?.14+.86*enter:1;
    fade($('section'),first?enter:1,first?(1-enter)*16:0);
    fade($('copy'),enter,(1-enter)*17);
    const current=actions.findIndex(a=>frame>=a.frame-3&&frame<a.frame+10);
    press(shot,current);
    cursor(frame);
  }
  // The frames between these intervals are identical. Encode those as timed holds.
  function frames(index){
    const shot=movie.shots[index],fps=movie.fps;
    const set=new Set([0,shot.frames-1]);
    const add=(start,end)=>{
      for(let f=Math.max(0,start);f<Math.min(shot.frames,end+1);f++)set.add(f);
    };
    add(0,isCover(shot)?fps*1.3:shot.ordinal===0?fps*.8:fps*.38);
    if(isCover(shot))add(shot.frames-11,shot.frames);
    for(const action of shot.actions)add(action.frame-3,action.frame+Math.ceil(.58*fps));
    if(shot.options.drag||shot.options.point){
      const at=shot.actions.at(-1).frame;
      add(at-Math.ceil(1.43*fps),at+Math.ceil(.7*fps));
    }
    return [...set].sort((a,b)=>a-b);
  }
  async function inspect(index){
    const shot=movie.shots[index];
    await draw(index,shot.frames-14);
    if(isCover(shot))return [];
    const problems=[];
    for(const key of ['label','section','keys','note']){
      const el=$(key);
      if(el.scrollWidth>el.clientWidth+1)problems.push(key+' overflow');
    }
    if($('copy').getBoundingClientRect().bottom>=915)problems.push('stack too tall');
    if(root.textContent.includes('undefined'))problems.push('missing data');
    return problems.map(p=>shot.label+' → '+p);
  }
  window.Studio={load,draw,frames,inspect};
})();
