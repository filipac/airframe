/* A sandbox for the tour. State is plain data so the website and film can replay the same steps. */
(() => {
  'use strict';
  const panes = new Set(['deck','companion','terminal']);
  const names = {browser:'Ardia',helium:'Helium',code:'Code',notes:'Notes',design:'Design',terminal:'Terminal',music:'Music',
    calendar:'Calendar',files:'Finder',mail:'Mail',chat:'Messages',photos:'Photos',airframe:'Airframe'};
  const clamp=(n,min,max)=>Math.min(max,Math.max(min,n));
  const cycle=(n,length)=>(n%length+length)%length;
  const col=(apps,tabs=false)=>({apps:[...apps],last:apps[0],tabs,weight:1,ratio:0.5,axis:'y',accordion:false,width:0});
  const groupOf=(s,app=s.focus)=>s.columns.find(c=>c.apps.includes(app));
  const all=s=>s.columns.flatMap(c=>c.apps);
  const pinned=s=>s.edge && s.columns.find(c=>c.pinned);
  const locked=s=>s.zoom||s.center||s.fullscreen;
  function select(s,app) {
    const group=groupOf(s,app);
    if (!group && s.float?.app!==app) return false;
    s.focus=app;
    if(group) group.last=app;
    if(group&&!group.pinned) s.lastMoving=app;
    s.centerOnce=false;
    return true;
  }
  function init(id) {
    const s={id,desk:'Home',workspace:'Z',columns:[col(['browser']),col(['notes','code'])],focus:'notes',
      scrolling:false,limit:2,first:0,ink:true,axis:'x',policy:'never',include:true,loop:true,fx:true,view:'',prefix:false};
    if(id==='zoom') s.columns[0].weight=1.15;
    if(id==='tabs') s.columns[1].tabs=true;
    if(id==='scroll'||id==='pin'){
      s.workspace='C';
      s.scrolling=true;
      s.columns=id==='pin'
        ?[col(['browser','notes'],true),col(['code']),col(['mail']),col(['calendar'])]
        :['browser','code','notes','mail','design'].map(a=>col([a]));
      s.focus='browser';
    }
    if(id==='inspect') {s.map=true;s.columns[0].weight=0.8;}
    if(panes.has(id)){
      s.panel=AirframePanels.init(id);
      syncPanel(s);
    }
    if(id==='spaces'){
      s.pages={
        Home:{1:[['browser'],['notes','code']],2:[['mail'],['calendar']],3:[['design'],['photos']]},
        Work:{1:[['code'],['chat']],2:[['calendar'],['mail']],3:[['terminal'],['browser','design']]}
      };
      s.slots={Home:[1,3],Work:[1,3]};s.previous={Home:[2,4],Work:[2,4]};
      s.monitor=0;s.modes={};s.active={};syncSpace(s);
    }
    if(id==='config'){s.view='diff';s.wrap=true;s.focus='code';}
    if(id==='automation'){s.view='doctor';s.focus='terminal';}
    select(s,s.focus);
    return s;
  }

  function syncPanel(s){
    const p=s.panel;
    s.desk=p.desk;s.workspace=p.workspace;
    s.zoom=!!p.zoom;
    s.axis=p.axis||'x';
    s.accordion=!!p.accordion;
    s.fullscreen=!!p.fullscreen;
    if(p.groups?.length) {
      s.columns=p.groups.map(g=>Object.assign(col(g.apps),g));
    } else if (p.apps?.length){
      s.columns=p.apps.length>2 ? [col([p.apps[0]]),col(p.apps.slice(1))] : p.apps.map(a=>col([a]));
    } else s.columns=[];
    s.focus=p.app||p.apps?.[0]||null;
    select(s,s.focus);
  }

  function syncSpace(s){
    const idx=s.slots[s.desk][s.monitor],page=s.pages[s.desk][idx]||[];
    s.workspace=String(idx);
    s.columns=page.map(g=>col(g));
    s.focus=s.active[s.desk+idx];
    if(!groupOf(s))s.focus=all(s)[0]||null;
    if(s.focus)select(s,s.focus);
    s.scrolling=!!s.modes[s.desk+s.monitor];
  }
  function spaceAction(s,id,value){
    const desk=s.desk,other=desk==='Home'?'Work':'Home',mon=s.monitor,slots=s.slots[desk],work=slots[mon],pages=s.pages[desk];
    const dest=Number(value) || (work===1?2:1);
    const visit=n=>{
      if(n===work)return;
      s.previous[desk][mon]=work;
      if(slots[1-mon]===n) s.monitor=1-mon;
      else slots[mon]=n;
    };
    const transfer=(d,n,follow=false)=>{
      const app=s.focus;
      if(!app)return 'This workspace has no window to send.';
      if(d===desk && work===n) return 'Choose another workspace first.';
      const target=s.pages[d][n]||[];
      if(target.some(group=>group.includes(app)))return 'This example already has a '+names[app]+' window there. Choose another tile.';
      pages[work]=pages[work].map(g=>g.filter(a=>a!==app)).filter(g=>g.length);
      s.pages[d][n]=target.concat([[app]]);
      s.active[d+n]=app;
      if(follow)visit(n);
      s.undo=null;
      return names[app]+' moved to '+d+' · '+n+'.';
    };
    let msg='';
    switch(id){
      case 'workspace':visit(dest);break;
      case 'back':visit(s.previous[desk][mon]);break;
      case 'send':msg=transfer(desk,dest);break;
      case 'follow':msg=transfer(desk,dest,true);break;
      case 'send-desk':msg=transfer(other,work);break;
      case 'switch-desk':s.desk=other;break;
      case 'visit-desk':s.desk=value;break;
      case 'space-swipe':if(!s.linked)return 'Link a native Space before swiping.';s.desk=other;break;
      case 'link-space':s.linked=true;return 'Home and Work follow their linked macOS Spaces.';
      case 'monitor':s.monitor=1-mon;break;
      case 'display-mode':s.modes[desk+mon]=!s.modes[desk+mon];break;
      case 'transfer':{
        if(!pages[work]?.length)return 'There are no windows to move here.';
        const n=[4,5,6,7,8,9,1,2,3].find(k=>!slots.includes(k)&&!pages[k]?.length);
        if(!n)return 'Choose a blank destination.';
        s.undo={desk,mon,work,n,prev:s.previous[desk][mon]};
        pages[n]=pages[work];pages[work]=[];
        s.active[desk+n]=s.focus;
        visit(n);msg='Moved every group from '+work+' to '+n+'.';break;
      }
      case 'undo':{
        const u=s.undo;
        if(!u||u.desk!==desk||pages[u.work]?.length)return 'Move a layout on this desk to enable Undo.';
        pages[u.work]=pages[u.n];pages[u.n]=[];s.monitor=u.mon;
        if(slots[1-u.mon]===u.work)slots[1-u.mon]=u.n;
        slots[u.mon]=u.work;s.previous[desk][u.mon]=u.prev;s.undo=null;msg='The original layout is back.';break;
      }
      case 'display-focus':{
        const [screen,i,j]=String(value).split('/').map(Number);
        s.monitor=screen;
        const page=slots[screen];
        if(pages[page]?.[i]?.[j])s.active[desk+page]=pages[page][i][j];
        break;
      }
      default:return '';
    }
    syncSpace(s);
    return msg||s.desk+' · Workspace '+s.workspace+' on '+(s.monitor?'the second display.':'the main display.');
  }

  function tidy(c){
    if (!c.apps.includes(c.last)) c.last=c.apps[0];
    if(c.apps.length===1){
      if(c.tabs)c.remember=true;
      c.tabs=false;c.accordion=false;
    }
  }
  // Transfer one leaf. A collapsed tab group remembers its presentation and last order.
  function relocate(s,app,group,index,kind='join'){
    const from=groupOf(s,app);
    if(!from||from.pinned||group?.pinned||locked(s))return 'Restore the layout and release the pin before moving a window.';
    if(from===group&&kind!=='reorder')return 'Drag to a divider to give this window its own column.';
    const was=from.apps.indexOf(app);
    if(group===from && from.apps.length===1)return 'Choose a group with more than one window.';
    if(from.tabs&&from.apps.length===2)from.oldOrder=[...from.apps];
    from.apps.splice(was,1);
    if(group!==from)tidy(from);
    if(!from.apps.length){
      const offset=s.columns.indexOf(from);
      s.columns.splice(offset,1);
      if(!group&&index>offset) index--;
    }
    if(!group){
      s.columns.splice(clamp(index,0,s.columns.length),0,col([app]));
      select(s,app);
      return names[app]+' now has its own column.';
    }
    if(kind==='stack'){group.tabs=false;group.remember=false;group.accordion=false;group.axis='y';}
    else if(kind==='tab'||group.remember)group.tabs=true;
    if(group===from&&index>was)index--;
    if(group!==from && group.remember && group.oldOrder?.includes(app))index=group.oldOrder.indexOf(app);
    group.apps.splice(clamp(index,0,group.apps.length),0,app);
    if(group.tabs)group.remember=false;
    select(s,app);
    return (group===from?'Reordered ':group.tabs?'Joined tabs with ':'Grouped ')+names[app]+'.';
  }
  function pop(s,side){
    const c=groupOf(s);
    if(!c||c.apps.length<2)return 'Select a tab or a window in a stack first.';
    if(c.pinned)return 'Release the pin before popping a tab out.';
    const i=s.columns.indexOf(c), anchor=c.apps.find(a=>a!==s.focus);
    const result=relocate(s,s.focus,null,i+(side==='right'?1:0));
    s.popped={app:s.focus,anchor};
    return result;
  }
  function adjacent(s,dir){
    const c=groupOf(s),i=s.columns.indexOf(c);
    return s.columns[i+dir];
  }
  function moveGroup(s,from,to){
    const c=s.columns[from],d=s.columns[to];
    if(!c||!d||c.pinned||d.pinned||locked(s))return 'Choose a movable column and a neighboring slot.';
    s.columns.splice(from,1);s.columns.splice(to,0,c);
    select(s,c.last);
    return 'Moved '+(c.apps.length>1?'the whole group':'the column')+' into position '+(to+1)+'.';
  }

  // Scroll through complete columns. Clipped neighbors are clickable previews only.
  function viewport(s){
    const space=1248, gap=10, pin=pinned(s), cols=s.columns.filter(c=>!c.pinned);
    const capacity=Math.max(1,s.limit-(pin?1:0)),parts=s.fixed?s.limit:Math.min(s.columns.length,s.limit);
    const span=f=>(space+gap)*f-gap;
    const pw=pin?span(pin.width||1/parts):0;
    const available=space-(pin?pw+gap:0);
    const start=16+(s.edge==='left'?pw+gap:0);
    const natural=(available+gap)/Math.max(1,s.fixed?capacity:Math.min(capacity,cols.length))-gap;
    const widths=cols.map(c=>c.full?available:Math.min(available,c.width?span(c.width):natural));
    let idx=cols.findIndex(c=>c.apps.includes(s.focus));
    if(idx<0)idx=Math.max(0,cols.findIndex(c=>c.apps.includes(s.lastMoving)));
    const projected=(i,x,width,clip=0,peek=false)=>({c:cols[i],i,x,width,clip,peek});
    const result=[];
    if(pin)result.push({c:pin,x:s.edge==='left'?16:1264-pw,width:pw,pin:true});
    const anchor=i=>widths[i]||0;
    const neighborhood=anchor(idx-1)+anchor(idx)+(idx>0?gap:0);
    const center=s.centerOnce||s.policy==='always'||(s.policy==='overflow'&&neighborhood>available+0.1);
    let first=idx,last=idx,x0=0,end=0;
    if(cols.length){
      if(center){
        x0=(available-anchor(idx))/2;
        end=x0+anchor(idx);
        while(first>0&&x0>=anchor(first-1)+gap-0.1&&last-first+1<capacity) x0-=anchor(--first)+gap;
        while(last+1<cols.length&&end+gap+anchor(last+1)<=available+0.1&&last-first+1<capacity) end+=gap+anchor(++last);
      }else{
        first=clamp(s.first,0,idx);
        let used=0;
        for(let i=first;i<=idx;i++)used+=anchor(i)+(i===first?0:gap);
        while(first<idx&&(used>available+0.1||idx-first>=capacity))used-=anchor(first++)+gap;
        end=used;
        while(last+1<cols.length&&last-first+1<capacity&&end+gap+anchor(last+1)<=available+0.1)end+=gap+anchor(++last);
        while(first>0&&last-first+1<capacity&&end+gap+anchor(first-1)<=available+0.1)end+=gap+anchor(--first);
        if(first>0&&last===cols.length-1&&end<available-0.1){x0=available-end;end=available;}
      }
      if(first>0&&x0>gap+3){
        const w=Math.min(x0-gap,anchor(first-1));
        result.push(projected(first-1,start+x0-gap-w,w,anchor(first-1)-w,true));
      }
      let x=start+x0;
      for(let i=first;i<=last;i++){
        result.push(projected(i,x,anchor(i)));x+=anchor(i)+gap;
      }
      if(last+1<cols.length&&available-end>gap+3){
        const w=Math.min(available-end-gap,anchor(last+1));
        result.push(projected(last+1,start+end+gap,w,0,true));
      }
    }
    return {result,first,last,idx,cols,widths,capacity,pin};
  }

  function horizontal(s,step,wheel=false,allGroups=false){
    const {cols,pin,idx,first,last}=viewport(s);
    const here=groupOf(s);
    const wrap=allGroups||(wheel&&s.loop);
    const include=pin&&(allGroups||s.include);
    const toward=pin&&((step>0)===(s.edge==='right'));
    let next;
    if(pin&&here===pin){
      if(!include)next=cols[idx];
      else if(!toward||wrap)next=step>0?cols[wrap?0:first]:cols[wrap?cols.length-1:last];
    }else{
      next=cols[idx+step];
      if(!next&&include&&(toward||wrap))next=pin;
      if(!next&&wrap)next=cols[cycle(idx+step,cols.length)];
    }
    if(!next||next===here)return 'Reached the '+(step>0?'right':'left')+' end.';
    select(s,next.last);
    return (next.pinned?'Pinned · ':'Focused ')+names[s.focus]+'.';
  }
  function neighbor(s,direction,move,join){
    const dx=direction==='left'?-1:direction==='right'?1:0;
    const dy=direction==='up'?-1:direction==='down'?1:0;
    const f=s.float;
    if(f&&s.focus===f.app){
      if(move){f.x=clamp(f.x+80*dx,4,1276-f.w);f.y=clamp(f.y+80*dy,36,796-f.h);return 'Moved the floating window by 80 points.';}
      select(s,s.columns[0]?.last);
      return 'Back in the tiled layout.';
    }
    const c=groupOf(s);
    if(!c)return 'Choose a window first.';
    const i=c.apps.indexOf(s.focus),inner=c.axis==='y'?dy:dx,outer=s.axis==='x'?dx:dy;
    if(inner&&c.apps[i+inner]&&!join){
      if(move){[c.apps[i],c.apps[i+inner]]=[c.apps[i+inner],c.apps[i]];return 'Moved within the split.';}
      select(s,c.apps[i+inner]);return 'Focused '+names[s.focus]+'.';
    }
    if(outer){
      if(!join&&!move)return horizontal(s,outer);
      const n=adjacent(s,outer);
      if(!n)return 'Reached the edge of this workspace.';
      if(join)return relocate(s,s.focus,n,outer<0?n.apps.length:0);
      if(s.scrolling||c.tabs||c.apps.length===1&&!n.remember&&n.apps.length===1){
        return moveGroup(s,s.columns.indexOf(c),s.columns.indexOf(n));
      }
      if(c.apps.length>1)return pop(s,outer>0?'right':'left');
      return relocate(s,s.focus,n,outer>0?0:n.apps.length);
    }
    if(join&&inner&&c.apps.length===1&&s.columns.length>1){
      const n=adjacent(s,1)||adjacent(s,-1);
      if(s.axis==='x'&&c.apps.length===1)return 'There is no window above or below this tile.';
      return relocate(s,s.focus,n,0);
    }
    if(inner&&c.tabs&&!move&&c.apps.length>1){
      select(s,c.apps[cycle(i+inner,c.apps.length)]);return 'Selected '+names[s.focus]+'.';
    }
    if(move&&inner&&c.apps.length>1)return pop(s,inner>0?'right':'left');
    return 'No neighbor in that direction.';
  }

  function swap(s,app,other){
    const from=groupOf(s,app),to=groupOf(s,other);
    if(!from||!to||from.pinned||to.pinned||locked(s))return 'Restore the layout and release the pin before swapping.';
    const i=from.apps.indexOf(app),j=to.apps.indexOf(other);
    from.apps[i]=other;to.apps[j]=app;
    if(from.last===app)from.last=other;
    select(s,app);
    return 'Swapped '+names[app]+' and '+names[other]+'.';
  }
  function fixtureDrop(s,id){
    const c=groupOf(s),multi=s.columns.find(g=>g.apps.length>1);
    if(id==='drop-on'||id==='tree-join'){
      const app=s.focus;
      const to=adjacent(s,-1)||adjacent(s,1);
      if(!to)return 'Give a window its own column before joining it.';
      return relocate(s,app,to,to.apps.length);
    }
    if(id==='reorder'){
      const to=adjacent(s,-1)||adjacent(s,1);
      if(!to)return 'Give a second window a column first.';
      return swap(s,s.focus,to.last);
    }
    if(id==='drop-edge')return relocate(s,s.focus,null,s.columns.indexOf(c)===s.columns.length-1?0:s.columns.length);
    const source=c?.apps.length>1?c:multi;
    if(!source)return 'Each window already has a column. Join two to try this again.';
    const i=s.columns.indexOf(source);
    const at=id==='short-drag'?(i===0?0:i+1):(i||1);
    return relocate(s,source.last,null,at);
  }
  function adjustSize(s,delta){
    const c=groupOf(s);
    if(s.float?.app===s.focus){s.float.w=clamp(s.float.w+delta,330,1270-s.float.x);return 'Floating width · '+s.float.w+' pt';}
    if(!c)return '';
    if(s.scrolling){
      const v=viewport(s);
      const before=v.result.find(r=>r.c===c)?.width || 620;
      c.full=false;c.width=clamp((before+delta+10)/1258,.20,c.pinned ? .66 : 1);
      return 'Width · '+Math.round(c.width*100)+'%';
    }
    if(c.apps.length===2&&!c.tabs){
      c.ratio=clamp(c.ratio+(c.apps[0]===s.focus?1:-1)*delta/726,.22,.78);
    }else if(s.columns.length>1){
      const total=s.columns.reduce((n,a)=>n+a.weight,0);
      const pct=clamp(c.weight/total+delta/(s.axis==='x'?1238:726),.18,.82);
      c.weight=pct*(total-c.weight)/(1-pct);
    }
    return (delta>0?'Grew ':'Shrank ')+names[s.focus]+' by 80 points.';
  }

  function act(s,id,value) {
    if(s.panel){
      if(id==='choose')id=s.id+'-focus-app';
      const result=AirframePanels.act(s.panel,id,value);
      syncPanel(s);
      return result;
    }
    if(s.id==='spaces')return spaceAction(s,id,value);
    if(id==='choose'){
      if(s.float && s.float.app!==value && locked(s)) return 'Restore your layout to switch windows.';
      select(s,value);
      if(s.scrolling)s.first=viewport(s).first;
      return 'Focused '+names[s.focus]+'.';
    }
    if(id==='tree-at')return relocate(s,s.focus,null,Number(value));
    if(id==='drop'){
      const {app,to,slot,at,kind}=value;
      if(kind==='swap')return swap(s,app,to);
      if(s.id==='inspect'&&s.map&&app===to)return 'Drop canceled.';
      const target=to?groupOf(s,to):null;
      return relocate(s,app,target,target?target.apps.indexOf(to)+(at?1:0):slot,kind);
    }
    const group=groupOf(s), index=s.columns.indexOf(group),pin=pinned(s);
    const feedback=switcher(s,id,value,group,index,pin);
    if(s.edge&&(s.columns.length<2||!pinned(s))){s.edge=null;if(pin)pin.pinned=false;}
    if(s.scrolling)s.first=viewport(s).first;
    return feedback;
  }
  function switcher(s,id,value,c,index,pin){
    if(s.id==='config'){
      switch(id){
        case 'open-config':s.view='open';break;
        case 'diff':s.view='diff';return s.invalid?'The right pane is a snapshot of the last accepted profile.':'Bundled defaults on the left. Active file on the right.';
        case 'reload':s.view='reload';s.wrap=!s.wrap;s.invalid=false;return s.wrap?'Saved. The Option wheel loops at the ends.':'Saved. The Option wheel stops at both ends.';
        case 'invalid':s.invalid=true;s.view='invalid';return 'Invalid boolean. Airframe kept the previous settings.';
        case 'effects':s.fx=!s.fx;s.view='effects';return 'Window Effects '+(s.fx?'on.':'off.');
        case 'login':s.login=!s.login;s.view='login';return s.login?'Enabled the installed app for sign-in.':'Launch at sign-in is off.';
        case 'pause':s.paused=!s.paused;s.view='pause';return s.paused?'Management paused. The windows remain available.':'Window management resumed.';
        case 'rules':s.view='rules';return 'Finder opens above the tiles.';
        case 'recover':s.view='recover';return 'Trial restored three surviving windows with their split.';
        default:return '';
      }
      return 'Editing the example JSON5 file.';
    }
    if(s.id==='automation'){
      s.view=id;
      return window.TourChapters.find(x=>x.id===s.id).actions.find(a=>a.id===id)?.help;
    }
    if(id==='service'){s.prefix=true;return 'Service mode · F, R, Esc or ⌥ ⇧ and a direction.';}
    if(id==='exit-service'){s.prefix=false;return 'Reloaded the profile. Back in main mode.';}
    if(s.prefix)s.prefix=false;
    const match=/^(focus|move|join)-(left|right|up|down)$/.exec(id);
    if(locked(s)&&/^(move-|join-|tab-|toggle-tabs|pop-|tree-(join|split|reorder|tabs)|flatten|float|accordion|split)/.test(id))return 'Restore the full layout first.';
    if(match)return neighbor(s,match[2],match[1]==='move',match[1]==='join');
    if(id==='float'){
      if(!s.float&&c?.pinned)return 'Release the pin before floating a window.';
      if(s.float){
        const {col:at,app}=s.float;
        s.columns.splice(Math.min(s.columns.length,at),0,col([app]));s.float=null;select(s,app);
        return 'Back in the tiled layout.';
      }
      if(all(s).length<2)return 'Leave one window tiled for this example.';
      s.float={col:index,app:s.focus,x:330,y:190,w:620,h:410};
      c.apps.splice(c.apps.indexOf(s.focus),1);tidy(c);if(!c.apps.length)s.columns.splice(index,1);
      return 'The floating window sits above the other tiles.';
    }
    if(id==='grow'||id==='shrink')return adjustSize(s,id==='grow'?80:-80);
    if(id==='fullscreen'){
      s.center=false;s.zoom=false;s.fullscreen=!s.fullscreen;
      return s.fullscreen?'Only '+names[s.focus]+' fills this workspace.':'Restored the original layout.';
    }
    if(!c&&s.float&&id!=='center-focus')return 'Tile the floating window or select a tile first.';
    switch(id){
      case 'zoom':case 'tree-zoom':
        if(s.columns.length<2&&!s.zoom)return 'Make a second group to use Group Zoom.';
        s.zoom=!s.zoom;s.center=false;s.fullscreen=false;
        return s.zoom?'Group '+(index+1)+' fills the display. Its split stays intact.':'The original split is back.';
      case 'center-focus':
        s.center=s.fullscreen||!s.center;s.fullscreen=false;
        return s.center?'Centered '+names[s.focus]+'. Other windows stay in the layout.':s.zoom?'Back to Group Zoom.':'Back to the split.';
      case 'next-group':case 'prev-group':return horizontal(s,id==='next-group'?1:-1,false,true);
      case 'accordion':case 'split':{
        const target=c.apps.length>1?c:s;
        const accordion=id==='accordion';
        if(!!target.accordion===accordion)target.axis=target.axis==='x'?'y':'x';
        target.accordion=accordion;c.tabs=false;
        return (target.axis==='x'?'Horizontal ':'Vertical ')+(accordion?'accordion':'tiles')+'.';
      }
      case 'flatten':
        s.columns=all(s).map(a=>col([a]));s.edge=null;s.accordion=false;
        return 'Removed nested groups from this workspace.';
      case 'drop-between':case 'drop-on':case 'short-drag':case 'drop-edge':case 'reorder':case 'tree-split':case 'tree-join':
        return fixtureDrop(s,id);
      case 'cancel-drag':case 'tree-cancel':return 'Canceled. All windows stayed in place.';
      case 'next-tab':return neighbor(s,'down');
      case 'prev-tab':return neighbor(s,'up');
      case 'tab-left':case 'tab-right':case 'stack':{
        const target=adjacent(s,id==='tab-left'?-1:1)||(id==='stack'?adjacent(s,-1):null);
        if(!target)return 'There is no neighboring column on this side.';
        const result=relocate(s,s.focus,target,target.apps.length,id==='stack'?'stack':'tab');
        if(id==='stack'&&target.apps.length===2&&!target.pinned)target.ratio=.61;
        return result;
      }
      case 'balance':
        if(c.apps.length===1||c.tabs)return 'Stack two windows in one column first.';
        c.ratio=.5;return 'Every window in this stack has the same height.';
      case 'toggle-tabs':case 'tree-tabs':{
        const target=(id==='tree-tabs'&&c.apps.length<2?s.columns.find(x=>x.apps.length>1):c)||c;
        if(target.apps.length<2)return 'Join another window before converting a split to tabs.';
        target.tabs=!target.tabs;target.remember=false;
        select(s,target.last);
        return target.tabs?'One tile now holds '+target.apps.length+' tabs.':'Restored the original split.';
      }
      case 'pop-left':case 'pop-right':return pop(s,id==='pop-left'?'left':'right');
      case 'tab-back':case 'tab-fresh':{
        if(!s.popped||!groupOf(s,s.popped.anchor)||!groupOf(s,s.popped.app)||groupOf(s,s.popped.anchor)===groupOf(s,s.popped.app)){
          const pair=s.columns.find(a=>a.tabs&&a.apps.length>1);
          if(!pair)return 'Pop out a tab first.';
          select(s,pair.last);pop(s,'right');
        }
        const target=groupOf(s,s.popped.anchor);
        let app=s.popped.app;
        if(id==='tab-fresh'){
          app=all(s).find(a=>a!==s.popped.app&&!target.apps.includes(a));
          if(!app){
            app=Object.keys(names).find(a=>!all(s).includes(a)&&a!=='airframe'&&a!==s.float?.app);
            if(!app)return 'Every sample app is already here.';
            s.columns.push(col([app]));
          }
        }
        relocate(s,app,target,target.apps.length);
        s.popped=null;
        return target.tabs?(id==='tab-fresh'?'The surviving tile remembers tabs even for a different app.':'Both tabs returned in their original order.'):'The window rejoined the stack.';
      }
      case 'move-group-left':case 'move-group-right':{
        const candidates=s.columns.filter(g=>!g.pinned);
        const dest=candidates[candidates.indexOf(c)+(id.endsWith('left')?-1:1)];
        return moveGroup(s,index,s.columns.indexOf(dest));
      }
      case 'mode':
        s.scrolling=!s.scrolling;s.first=0;
        if(!s.scrolling){s.edge=null;for(const col of s.columns)col.pinned=false;}
        return s.desk+' · '+s.workspace+' now uses '+(s.scrolling?'scrolling.':'tiling.');
      case 'inspector':s.map=!s.map;return s.map?'Click a window or drag it to a new slot.':'Closed the map.';
      case 'debug':s.debug=!s.debug;return s.debug?'Dashed outlines mark containers. Mint marks focus.':'Hid the tree and outlines.';
      case 'tree-focus':{
        const list=all(s);select(s,list[cycle(list.indexOf(s.focus)+1,list.length)]);
        return 'Selected '+names[s.focus]+' in the map.';
      }
      case 'tree-reorder':{
        const target=c.apps.length>1?c:s.columns.find(g=>g.apps.length>1);
        if(!target)return 'Group a pair of windows first.';
        target.apps.unshift(target.apps.pop());select(s,target.apps[0]);
        return 'Reordered the group in the map.';
      }
      case 'normalize':{
        s.debug=true;
        const multi=s.columns.find(g=>g.apps.length>1);
        if(multi){
          relocate(s,multi.last,null,s.columns.indexOf(multi)+1);
          return 'The one-child container collapsed. Its last window fills the tile.';
        }
        if(s.columns.length<2)return 'Select a second window.';
        fixtureDrop(s,'tree-join');return 'A vertical stack sits inside the horizontal split.';
      }
    }
    if(!s.scrolling)return 'Choose Scrolling for this workspace first.';
    const view=viewport(s);
    switch(id){
      case 'wheel-left':case 'wheel-right':case 'scroll-left':case 'scroll-right':case 'indicator-left':case 'indicator-right':{
        const wheel=id.startsWith('wheel-');
        const step=(id.endsWith('right')?1:-1)*(wheel&&s.invert?-1:1);
        if(id.startsWith('indicator-')){
          const next=view.cols[view.idx+step];if(!next)return 'End of the moving strip.';
          select(s,next.last);return 'Focused '+names[s.focus]+'.';
        }
        return horizontal(s,step,wheel);
      }
      case 'scroll-down':case 'scroll-up':return neighbor(s,id.slice(7));
      case 'limit':
        s.limit=clamp(Number(value)||s.limit%5+1,1,5);
        if(s.limit===1&&pin){s.edge=null;pin.pinned=false;}
        for(const g of s.columns){g.width=0;g.full=false;}
        s.first=0;
        return 'Up to '+s.limit+(s.limit===1?' column.':' columns. A stack counts once.');
      case 'cycle-width':{
        const sizes=[.25,1/3,.50,2/3,.75].filter(w=>!c.pinned||w<=.67);
        c.width=sizes[cycle(sizes.indexOf(c.width)+1,sizes.length)];
        c.full=false;return 'Column width · '+Math.round(c.width*100)+'%';
      }
      case 'center':
        s.centerOnce=false;
        s.policy=s.policy==='always'?'never':'always';
        return s.policy==='always'?'Focus stays in the middle.':'Automatic centering off.';
      case 'center-policy':
        s.policy=s.policy==='overflow'?'never':'overflow';s.centerOnce=false;
        return s.policy==='overflow'?'Center when the current column and its previous neighbor cannot fit.':'No automatic centering.';
      case 'center-once':s.centerOnce=true;return 'Centered until focus moves.';
      case 'full':
        if(c.pinned)return 'Release the pin before making it full width.';
        c.full=!c.full;
        return c.full?'This column now fills the available width.':'Restored the previous column width.';
      case 'scroll-resize':
        c.full=false;c.width=clamp(Number(value)||(c.width === .31 ? .43 : .31),.20,c.pinned ? .66 : 1);
        return 'Width · '+Math.round(c.width*100)+'%. Click a visible slice to focus it.';
      case 'auto-width':c.full=false;c.width=0;return 'This column follows the maximum count again.';
      case 'preview':{
        let peek=view.result.find(r=>r.peek);
        if(!peek){
          if(view.cols.length<=s.limit)return 'Add another column to see a preview.';
          s.centerOnce=true;peek=viewport(s).result.find(r=>r.peek);
        }
        if(!peek)return 'Make the focused column narrower to see a neighbor.';
        select(s,peek.c.last);return 'The preview is now a fully interactive window.';
      }
      case 'fixed':s.fixed=!s.fixed;return s.fixed?'Reserved widths even with fewer windows.':'Fewer windows share the available space.';
      case 'less':{
        const g=[...s.columns].reverse().find(g=>!g.pinned&&g!==c)||(c.pinned?null:c);
        if(!g||s.columns.length<=1)return 'One column remains.';
        s.columns.splice(s.columns.indexOf(g),1);
        if(!groupOf(s))select(s,s.columns[0].last);
        return s.columns.length+' columns open.';
      }
      case 'more':{
        const app=['browser','code','notes','mail','design','calendar','chat','terminal'].find(a=>!all(s).includes(a)&&s.float?.app!==a);
        if(!app)return 'Every sample app is already open.';
        s.columns.push(col([app]));select(s,app);
        return 'Opened '+names[app]+'.';
      }
      case 'reorder-column':{
        const from=value?.from??view.idx;
        const to=value?.to??(from+1<view.cols.length?from+1:0);
        return moveGroup(s,s.columns.indexOf(view.cols[from]),s.columns.indexOf(view.cols[to]));
      }
      case 'icons':s.icons=!s.icons;return s.icons?'App icons stay visible even when the strip fits.':'Dots appear when columns overflow.';
      case 'dim':s.dim=!s.dim;return s.dim?'Inactive windows dimmed by 22%.':'Inactive windows back at full brightness.';
      case 'border':s.border=!s.border;return s.border?'The focus outline stays on.':'Focus outline fades after a change.';
      case 'pin-left':case 'pin-right':{
        if(s.columns.length<2||s.limit<2)return 'Choose at least two columns before pinning.';
        const edge=id.slice(4);
        if(pin===c&&s.edge===edge){s.edge=null;c.pinned=false;return 'Pin released.';}
        if(pin)pin.pinned=false;
        s.edge=edge;c.pinned=true;c.full=false;c.width=Math.min(2/3,c.width);
        if(c.apps.includes(s.lastMoving))s.lastMoving=s.columns.find(g=>g!==c).last;
        return 'Pinned '+names[s.focus]+' on the '+edge+'.';
      }
      case 'unpin':if(pin)pin.pinned=false;s.edge=null;return 'All columns move together.';
      case 'include-pin':s.include=!s.include;return s.include?'⌥ H / L and the wheel include the pin.':'⌥ H / L and the wheel skip the pin.';
      case 'loop':s.loop=!s.loop;return s.loop?'The Option wheel wraps around.':'The Option wheel stops at either end.';
      case 'invert':s.invert=!s.invert;return s.invert?'Reversed the Option wheel.':'Wheel direction follows the system.';
      default:return '';
    }
  }

  window.AirframeDemo={names,init,act,groupOf,all,viewport,select,clamp,locked};
})();
