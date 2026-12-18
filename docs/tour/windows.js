/* Fictional project data, hand-drawn icons and local photographs only. */
(() => {
  'use strict';
  const {asset,icon:ic,appIcon:logo,esc}=AirframeArt;
  const {names}=AirframeDemo;
  const titles={browser:'Granite Lake loop',helium:'Route planner',code:'TrailCard.swift',notes:'Field guide',calendar:'June',mail:'Trail reports',
    terminal:'Sierra tests',design:'Sierra · Components',music:'On the trail',chat:'Release review',photos:'Photos',files:'Downloads'};
  const lights='<i class="sim-dots"><b></b><b></b><b></b></i>';
  const bar=(content,cls='')=>`<div class="sim-bar ${cls}">${lights}${content}</div>`;
  const pic=(name,alt='')=>`<img draggable="false" alt="${alt}" src="${asset(name+'.jpg')}">`;
  const trail=`<svg viewBox="0 0 324 100" preserveAspectRatio="none" style="width:100%;height:100%">
    <path d="M0 94 13 83 21 86 31 65 34 66 44 43 48 45 64 16 70 30 78 28 90 55 95 43 98 50 113 31 119 35 128 19 135 22 143 7 162 56 169 53 179 41 185 44 193 30 201 36 208 32 220 50 228 47 240 64 248 45 255 37 264 50 274 42 288 74 297 64 313 88 324 92V100H0Z" fill="#dcf2e9"/>
    <path d="M0 94 13 83 21 86 31 65 34 66 44 43 48 45 64 16 70 30 78 28 90 55 95 43 98 50 113 31 119 35 128 19 135 22 143 7 162 56 169 53 179 41 185 44 193 30 201 36 208 32 220 50 228 47 240 64 248 45 255 37 264 50 274 42 288 74 297 64 313 88 324 92" fill="none" stroke="#279b78" vector-effect="non-scaling-stroke" stroke-linejoin="round" stroke-width="2.4"/></svg>`;
  function browser(){
    return bar(`<div class="sim-pair">${ic('left',16)}${ic('right',16)}</div><div class="sim-url">${ic('lock',13)} sierra.guide</div>${ic('share',18)}${ic('plus',18)}`)+
      `<div class="sim-journal">
        <div class="sim-brand"><b>${ic('peaks',32)}Sierra</b><span>Trails</span><span>Field notes</span>${ic('search',21)}</div>
        <div class="sim-land">${pic('granite')}<div><small>TRAIL GUIDE&nbsp; / &nbsp;06</small><strong>Granite Lake</strong><span>${ic('location',18)} North Ridge · Alpine loop</span></div></div>
        <div class="sim-stats"><div><small>Distance</small>8.4 km</div><div><small>Elevation</small>420 m</div><div><small>Time</small>3h 25m</div></div>
        <div class="sim-graph"><b>Elevation profile</b><div>${trail}</div><span>0 km <i>4.2 km</i> 8.4 km</span></div>
      </div>`;
  }
  function helium(){
    return browser().replace('sierra.guide','maps.sierra.guide').replace('Granite Lake','Route planner')
      .replace('TRAIL GUIDE','PLANNING').replace(asset('granite.jpg'),asset('boats.jpg'));
  }
  function notes(){
    return bar(`${ic('companion',19)}<span></span><i>Aa</i>${ic('share',18)}${ic('edit',19)}`)+
      `<div class="sim-writing">
        <small>June 17 at 9:41 AM</small><h2>Field guide</h2>
        <p>Granite Lake · Weekend hike</p>
        ${['Map the lakeside loop','Check the weather','Pack the camera','Publish trail notes'].map((a,i)=>`<div class="sim-task ${i<2?'checked':''}"><span>${i<2?ic('check',15):''}</span>${a}</div>`).join('')}
        <div class="sim-contact">${pic('boats')}${pic('river')}</div>
        <h3>The quiet route</h3>
        <p>Take the east path at first light. Follow the shoreline past the boat house and meet at the overlook.</p>
      </div>`;
  }
  const lines=[
    '<b>import</b> <em>SwiftUI</em>','',
    '<b>struct</b> <em>TrailCard</em>: <em>View</em> {',
    '  <b>let</b> trail: <em>Trail</em>', '',
    '  <b>var</b> body: <b>some</b> <em>View</em> {',
    '    <span>VStack</span>(alignment: .leading) {',
    '      <span>Image</span>(trail.photo)',
    '        .<span>resizable</span>()','        .<span>scaledToFit</span>()',
    '      <span>Text</span>(trail.name)','        .<span>font</span>(.title)',
    '      <span>Label</span>(trail.distance,','            systemImage: <u>"map"</u>)',
    '    }','    .<span>padding</span>()','  }','}','',
    '<i>// Preview the next route</i>',
    '<b>#Preview</b> {','  <em>TrailCard</em>(trail: .graniteLake)','}'
  ];
  function editor(){
    return bar(`<span>${ic('code',18)} TrailCard.swift</span>${ic('layout',17)}`)+
      `<div class="sim-source"><aside>${['companion','search','code','play','layout','config'].map(n=>ic(n,21)).join('')}</aside>
         <div>${lines.map((l,i)=>`<div><small>${i+1}</small>${l}</div>`).join('')}</div>
      </div><div class="sim-status">⑂ &nbsp;main <span></span>Ln 6, Col 3 &nbsp; &nbsp; Swift &nbsp; ${ic('bell',13)}</div>`;
  }
  function mail(){
    const items=[['Fran Taylor','New trail reports','Updated the weekend routes.'],['Alex Chen','Revised map ready','Here’s the new elevation chart.'],['Sofia Rosa','Next field trip','Could we meet earlier this time?'],['Sierra','Your weekly digest','The five trails readers saved.'],['Emmy Levy','Photos from the lake','The prints came out beautifully.'],['Sam Hart','Guidebook draft','Found a spot for the new entry.']];
    return bar(`<span>Inbox</span>${ic('search',18)}${ic('edit',18)}`)+`<div class="sim-inbox"><h2>Trail reports</h2>${items.map(([a,b,c],i)=>`<div><i style="background:hsl(${190+i*37} 42% 51%)">${a[0]}${a.split(' ')[1]?.[0]||''}</i><div><b>${a}</b><strong>${b}</strong><span>${c}</span></div><small>${i+1}h</small></div>`).join('')}</div>`;
  }
  function calendar(){
    return bar(`<span>Calendar</span>${ic('plus',20)}`)+`<div class="sim-schedule"><h2>June <span>2026</span></h2><div class="sim-days">${[...'MTWTFSS',...Array.from({length:30},(_,i)=>i+1)].map((t,i)=>`<div class="${i===23?'today':i<7?'dayname':''}">${t}</div>`).join('')}</div>
      <h3>Wednesday, June 17</h3>${['Design review','Granite Lake planning','Photo selection','Team check-in'].map((t,i)=>`<p style="--h:${170+i*56}">${t}<small>${9+i*2}:00 – ${10+i*2}:00</small></p>`).join('')}</div>`;
  }
  function design(){
    return bar(`<span>Sierra &nbsp; / &nbsp; Components</span>${ic('layout',18)}`)+
      `<div class="sim-design-board"><small>01 &nbsp; / &nbsp; Trail card</small><div>${pic('boats')}<h3>Granite Lake</h3><span>8.4 km &nbsp; · &nbsp; Moderate</span><b>View route &nbsp; →</b></div><small>02 &nbsp; / &nbsp; Palette</small><p>${['#003a36','#0a997d','#add9c3','#fdecbb','#ee865c'].map(c=>`<i style="background:${c}"></i>`).join('')}</p></div>`;
  }
  function chat(){
    return bar(`<span>Release review</span>${ic('plus',17)}`)+`<div class="sim-chat"><small>Today, 9:34 AM</small><p>Is the trail page ready?</p><p>Just updating the map.</p>${pic('river')}<p>New route photos are in too.</p><p>Looks great. Let’s ship it!</p></div>`;
  }
  function files(){
    return bar(`<span>Field photos</span>${ic('search',17)}`)+`<div class="sim-gallery">${['boats','river','camp','granite','valley','mist'].map((a,i)=>`<div>${pic(a)}Sierra_0${i+1}.jpg</div>`).join('')}</div>`;
  }
  function music(){
    return bar(`<span>Now playing</span>${ic('dots',16)}`)+`<div class="sim-album">${pic('night')}<h2>On the trail</h2><p>The Sierra Sessions</p><hr>${ic('left',24)} &nbsp; ${ic('play',30)} &nbsp; ${ic('right',24)}</div>`;
  }
  function terminal(){
    return bar('<span>Sierra tests &nbsp; — &nbsp; zsh</span>')+`<div class="sim-shell"><strong>~/sierra</strong> <b>main</b><br>❯ swift test<br><br>Building for debugging…<br>Build complete! (0.84s)<br><br><span>✓ TrailCardTests</span><br><span>✓ ElevationTests</span><br><span>✓ RouteMapTests</span><br><br>18 tests passed<br><br>❯ <em></em></div>`;
  }
  const renderers={browser,helium,notes,code:editor,calendar,mail,terminal,chat,music,files,photos:files,design};
  const cache={};
  function render(app){return (cache[app]??=(renderers[app]||browser)());}
  window.AirframeWindows={render,bar,titles,names,lights};
})();
