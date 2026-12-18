/* Illustrative, deterministic app windows. All controls dispatch through the tour.
   These views never touch the user's clipboard, config files, shell or manager. */
(() => {
  'use strict';
  const {icon:ic,appIcon:logo,esc}=window.AirframeArt;
  const btn=(action,label,cls='',pressed)=>
    `<button type="button" class="aft-button ${cls}" data-action="${action}"${pressed===undefined?'':` aria-pressed="${pressed}"`}>${label}</button>`;
  const pane=(cls,title,body)=>
    `<div class="aft-window ${esc(cls)}"><div class="aft-title">${AirframeWindows.lights}${title}</div>${body}</div>`;
  const row=(id,label,keys='',check,active=false)=>
    btn(id,`<i>${check?ic('check',22):''}</i>${label}<span>${keys}</span>`,'aft-row'+(active?' aft-active':''),check);
  const check=(bad=false)=>`<span class="aft-check${bad?' aft-warn':''}">${bad?'!':ic('check',28)}</span>`;
  const whiteSpace=(gap=20)=>`<div style="height:${gap}px"></div>`;
  const bar=(label,actions='')=>`<div class="aft-footer"><span>${label}</span>${actions}</div>`;
  const prompt=(command='')=>`<div class="aft-command"><b>❯</b> ${command?esc(command):'<i class="aft-cursor"></i>'}</div>`;
  const dot='<i class="aft-dot"></i>';

  // The faux editor displays focused excerpts with their original line numbers.
  function syntax(text){
    const tokens=String(text).split(/(\/\/.*|'[^']*'|"[^"]*"|\b[\w-]+\b(?=:)|\b(?:true|false|\d+)\b)/g);
    return tokens.map((token,i)=>{
      if(!(i%2))return esc(token);
      const cls=token.startsWith('//')?'comment':tokens[i+1]?.startsWith(':')?'key':
        /^['"]/.test(token)?'string':'value';
      return `<span class="aft-${cls}">${esc(token)}</span>`;
    }).join('');
  }
  const lines=rows=>`<div class="aft-source">${rows.map(([num,text,cls=''])=>
    `<div class="aft-line ${cls?'aft-'+cls:''}"><i>${num}</i><b>${cls==='plus'?'+':cls==='minus'?'−':cls==='error'?'!':''}</b><span>${syntax(text)}</span></div>`
  ).join('')}</div>`;
  const filename=(name,readOnly=false)=>`<div class="aft-filename"><b>{ }</b>${name}
    ${readOnly?`<span>${ic('lock',17)} Read-only</span>`:''}</div>`;
  function profile(s,defaults=false,compare=false){
    const change=condition=>condition&&compare?(defaults?'minus':'plus'):'';
    const invalid=s.invalid&&!compare;
    const value=invalid?"'yes'":defaults||s.wrap;
    return [
      [14,"'config-version': 2,"],
      [15,`'start-at-login': ${!!s.login&&!defaults},`,change(s.login)],
      [16,`'startup-workspace': '${defaults?'1':'Z'}',`,change(true)],
      [19,"'auto-reload-config': true,"],
      [20,"'show-reload-hud': true,"],
      ['···',''],
      [111,'desks: {'],
      [112,`  enabled: ${!defaults},`,change(true)],
      [113,"  names: ['Home', 'Work'],"],
      [115,"  'follow-native-spaces': true,"],
      [119,"  'option-scroll': true,"],
      [120,"  'invert-option-scroll': false,"],
      [121,`  'wrap-option-scroll': ${value},`,compare?change(!s.wrap):invalid?'error':'edit'],
      [124,"  'focus-pinned': true,"]
    ];
  }
  function comparison(s){
    const column=defaults=>`<div>${filename(defaults?'Airframe Defaults.json5':s.invalid?'Last Loaded.json5':'airframe.json5',defaults||s.invalid)}
      ${lines(profile(s,defaults,true))}</div>`;
    const count=2+Number(!s.wrap)+Number(!!s.login);
    return pane('aft-diff',logo('code',27)+' Compare with Default Config',
      `<div class="aft-columns">${column(true)}${column(false)}</div>`+
      bar(`${ic('layout',20)} ${count} changes${s.invalid?' · Last valid settings':' · JSON5'}`,
        s.invalid?btn('open-config','Open invalid file','aft-primary'):
        btn('open-config','Open file')+btn('invalid','Try invalid value')+btn('reload','Save a change','aft-primary')));
  }
  function configMenu(s){
    return `<div class="aft-menu aft-config-menu">
      <div class="aft-heading">${logo('airframe',34)} Airframe<span>${s.paused?'Paused':'Running'}</span></div>
      ${row('pause',s.paused?'Resume Airframe':'Pause Airframe','⌘E',undefined,s.view==='pause')}
      ${row('effects','Window Effects','',s.fx,s.view==='effects')}
      <hr>
      ${row('open-config','Open Airframe Config…','⌘,',undefined,s.view==='open')}
      ${row('diff','Compare with Default Config…')}
      ${s.paused?'':row('reload','Reload Configuration','⌘R')}
    </div>`;
  }
  function editor(s){
    const open=s.view==='open';
    const hint=s.invalid?'Expected true or false':s.wrap?'Option-scroll wraps':'Option-scroll stops at the ends';
    const actions=btn('diff','Compare')+(s.invalid?'':btn('invalid','Try invalid value'))+
      btn('reload',`Save ${!s.wrap}`,'aft-primary');
    const hud=open?'':`<div class="aft-hud">${check(s.invalid)}<div><b>${s.invalid?'Couldn’t reload config':'Config reloaded'}</b>
      <span>${s.invalid?'desks.wrap-option-scroll · Kept your previous settings':'Scrolling preferences updated'}</span></div></div>`;
    return pane(open?'aft-open':'aft-editor',logo('code',26)+' airframe.json5',
      lines(profile(s).slice(3))+bar((s.invalid?'<b>!</b>':ic('check',21))+' '+hint,actions))+
      (open?configMenu(s):hud);
  }
  function rules(){
    return pane('aft-rule',logo('code',26)+' airframe.json5',
      lines([[235,"'on-window-detected': ["],[236,'  {'],[237,'    if: {'],
        [238,"      'app-id': 'com.apple.finder',"],[239,'    },'],[240,"    run: 'layout floating',",'edit'],
        [241,'  },'],[242,'],']])+bar(logo('files',29)+' Finder opens as a floating window',btn('diff','Compare'))) +
      `<div class="aft-finder"><div class="sim-inside">${AirframeWindows.render('files')}</div></div>`;
  }
  function login(s){
    const active=!!s.login;
    return pane('aft-login',logo('code',26)+' airframe.json5',
      lines([[14,"'config-version': 2,"],[15,`'start-at-login': ${active},`,'edit'],[16,"'startup-workspace': 'Z',"]])+
      `<div class="aft-console">${prompt('/Applications/Airframe.app/Contents/MacOS/AirframeApp --login-item status')}${whiteSpace()}
        Airframe login item · <strong>${active?'enabled':'not registered'}</strong> · /Applications/Airframe.app</div>`+
      bar(logo('airframe',30)+' Installed, signed copy',btn('login',active?'Turn off at sign-in':'Launch at sign-in','aft-primary')));
  }
  function recovery(){
    return pane('aft-recover',logo('terminal',26)+' Trial restart — zsh',
      `<div class="aft-console">${prompt('./scripts/try.sh')}
        <div>Saved 3 windows across 1 desk(s) at …/restore.json</div>
        <strong>Verified 3/3 saved window assignments on the active desk.</strong></div>`+
      bar(['browser','notes','code'].map(a=>logo(a,30)).join('')+' Home · Z',btn('diff','Back to config')));
  }
  function config(s){
    switch(s.view){
      case 'open':case 'invalid':case 'reload':return editor(s);
      case 'login':return login(s);
      case 'recover':return recovery();
      case 'rules':return rules();
      case 'pause':case 'effects':return configMenu(s);
      default:return comparison(s);
    }
  }

  // Terminal transcripts are fixed examples. jq selects the printed fields.
  const sessions=[
    ['doctor','Doctor'],['snapshot','Snapshot'],['observe','Events'],
    ['cli','Group Zoom'],['mcp','MCP'],['hook','Agent hook'],['trial','Trial']
  ];
  const sessionTabs=view=>`<div class="aft-session-tabs">${sessions.map(([id,label])=>
    btn(id,label,view===id?'aft-selected':'',view===id)).join('')}</div>`;
  const output=rows=>`<div class="aft-output">${rows.map(str=>`<div>${syntax(str)}</div>`).join('')}</div>`;
  const pipe=(cmd,filter)=>prompt(cmd+' |')+`<div class="aft-filter">    ${esc(filter)}</div>`;
  function miniMap(zoom){
    const tile=(id,name,n)=>`<div class="aft-tile aft-${id}">${logo(id,34)}<span>${name} · W${n}</span></div>`;
    return `<div class="aft-map">
      <div class="aft-map-title">${ic('spaces',23)} Home · Z <span>${zoom?'Group Zoom':'2 groups'}</span></div>
      <div class="aft-tiles${zoom?' aft-zoom':''}">
        ${zoom?'':tile('browser','Ardia',1)}${tile('notes','Notes',2)}${tile('code','Code',3)}
      </div>
    </div>`;
  }
  function shell(s){
    let contents,subtitle,action;
    switch(s.view){
      case 'snapshot':
        contents=pipe('airframe snapshot --json',`jq '{revision, desk: .desks.active, focusedWindow,`)+
          `<div class="aft-filter">        groups: [.workspaces[] | select(.focused).groups[].windows]}'</div>`+
          output(['{','  "revision": 42,','  "desk": "Home",','  "focusedWindow": 2,','  "groups": [','    [1],','    [2, 3]','  ]','}'])+miniMap(false);
        subtitle='One display · 3 windows';
        action=btn('observe','Follow changes','aft-primary');break;
      case 'observe':
        contents=pipe('airframe subscribe state-changed',`jq --unbuffered -c '{revision, windowId}'`)+
          whiteSpace(15)+output([3,1,2,3,2].map((id,i)=>`{"revision":${43+i},"windowId":${id}}`))+
          '<i class="aft-cursor"></i>'+miniMap(false);
        subtitle='Following state changes · W2 focused';
        action=btn('cli','Zoom this group','aft-primary');break;
      case 'cli':
        contents=prompt('airframe group-zoom on')+whiteSpace()+
          pipe('airframe snapshot --json',`jq '.workspaces[] | select(.focused) | {name, zoomed}'`)+
          output(['{','  "name": "Z",','  "zoomed": true','}'])+whiteSpace()+prompt()+miniMap(true);
        subtitle='Group Zoom · Notes and Code';
        action=btn('mcp','Explore MCP','aft-primary');break;
      case 'hook':
        contents=`<div class="aft-agent"><span class="aft-question">?</span> Sierra tests <span>Needs input</span></div>
          <div class="aft-comment"># In an Agent Terminal shell</div>${prompt('"$AIRFRAME_CLI" agent-terminal status needs-input')}
          ${whiteSpace()}${prompt()}
          <div class="aft-agent-status">${logo('airframe',47)}<div><b>Next Waiting Agent (1)</b><span>Return to the shell that needs a reply.</span></div>
          <kbd>⌥</kbd><kbd>⇧</kbd><kbd>&#96;</kbd></div>`;
        subtitle='Status sent · 1 waiting agent';
        action=btn('trial','Check trial build','aft-primary');break;
      case 'trial':
        contents=prompt('./scripts/try.sh --check')+
          `<div>Current trial (no staged update) · Airframe 0.2.3 · build 24</div>
          <strong>Trial build and config passed. No activation requested.</strong>
          ${whiteSpace(34)}${prompt('./scripts/try.sh')}
          <div>Saved visible window frames at …/before.json</div>
          <div>Saved 3 windows across 1 desk(s) at …/restore.json</div>
          <div>Waiting for Airframe to restore parked windows and quit…</div>
          <strong>Verified 3/3 saved window assignments on the active desk.</strong>
          ${whiteSpace(24)}${prompt()}`;
        subtitle='Layout restored · Home · Z';
        action=btn('snapshot','Inspect desktop','aft-primary');break;
      default:
        contents=pipe('./dist/airframe doctor --json',`jq '{version, startupWorkspace, autoReload, effects, errors, warnings}'`)+
          output(['{','  "version": 2,','  "startupWorkspace": "Z",','  "autoReload": true,','  "effects": {',
            '    "durationMS": 180, "enabled": true, "motion": "spring"','  },','  "errors": [],','  "warnings": []','}']);
        subtitle='Offline check · No errors or warnings';
        action=btn('snapshot','Inspect desktop','aft-primary');
    }
    const label=s.view==='hook'?'Sierra tests — zsh':'airframe — zsh';
    return pane('aft-terminal aft-'+s.view,logo('terminal',26)+label,sessionTabs(s.view)+
      `<div class="aft-console">${contents}</div>`+bar(dot+subtitle,action));
  }
  function mcp(control){
    const menu=`<div class="aft-menu aft-mcp-menu">
      <div class="aft-heading">${logo('airframe',32)} MCP</div>
      <div class="aft-subheading">Local stdio · Window titles hidden</div><hr>
      ${row('mcp','Copy Read-Only JSON','',undefined,!control)}
      ${row('mcp-control','Copy JSON with Window Control','',undefined,control)}
    </div>`;
    const source=lines([[1,'{'],[2,'  "mcpServers": {'],[3,'    "airframe": {'],
      [4,`      "args": ${control?'["--allow-control"]':'[]'},`,control?'plus':'edit'],
      [5,'      "command":'],[6,'        "/Applications/Airframe.app/Contents/MacOS/airframe-mcp"'],
      [7,'    }'],[8,'  }'],[9,'}']]);
    const tools=control?['airframe_desktop','airframe_focus_window','airframe_set_group_zoom']:['airframe_status','airframe_desktop'];
    const examples=`<div class="aft-tools"><div>${dot} ${control?'17 tools · Read the latest state before each change':'2 tools · Read-only access'}</div>
      <div>${tools.map(name=>`<code>${name}</code>`).join('')}</div></div>`;
    return pane('aft-mcp',logo('code',26)+' MCP client settings',
      source+examples+bar(ic('lock',20)+' Window titles hidden',btn('doctor','Terminal')+
      btn(control?'mcp':'mcp-control',control?'Switch to read-only':'Allow window control','aft-primary')))+menu;
  }
  function render(s){
    if(s.id!=='config'&&s.id!=='automation')return '';
    const overlay=s.id==='config'?config(s):
      ['mcp','mcp-control'].includes(s.view)?mcp(s.view==='mcp-control'):shell(s);
    const clear=['effects','pause','rules','recover','open'].includes(s.view);
    return `<div class="aft-stage${clear?'':' aft-shade'}">${overlay}</div>`;
  }
  window.AirframeTools={render};
})();
