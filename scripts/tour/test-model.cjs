#!/usr/bin/env node
// node scripts/tour/test-model.cjs [seed]
// node scripts/tour/test-model.cjs --replay scroll '["pin-left",["limit",3],"scroll-right"]'
// No DOM, network, browser or running window manager required.
'use strict';
const assert = require('node:assert/strict');
global.window = global;
global.document = { currentScript: { src: 'file:///tour/icons.js' }, getElementById: () => null };
for (const name of ['icons', 'panels', 'tools', 'chapters', 'reference', 'model', 'windows', 'screen']) {
  require('../../docs/tour/' + name + '.js');
}
const {init, act, all, groupOf, locked} = AirframeDemo;
const {geometry, content, capture, animate} = AirframeScreen;
const chapters = TourChapters;
const sorted = items => [...items].sort();
const unique = (items, label) => assert.equal(new Set(items).size, items.length, 'Duplicate ' + label);
const members = s => s.columns.map(c => c.apps);
const inventory = s => {
  if (s.pages) return Object.values(s.pages).flatMap(desk => Object.values(desk).flat(2));
  if (s.panel) return s.panel.windows.map(w => w.id);
  return s.float ? [...all(s), s.float.app] : all(s);
};

function check(s) {
  const g = geometry(s);
  const visible = g.frames.map(f => f.app);
  unique(visible, 'visible frame');
  for (const {x,y,w,h} of [...g.frames, ...g.groups, ...g.tabs]) {
    assert.ok([x,y,w,h].every(Number.isFinite) && w > 0 && h > 0, 'Invalid rectangle');
    assert.ok(x >= 0 && y >= 0 && x+w <= 1280.01 && y+h <= 800.01, 'Rectangle outside display');
  }
  for (const c of s.columns) {
    assert.ok(c.apps.length && c.apps.includes(c.last), 'Missing active group member');
    assert.ok(!c.tabs || c.apps.length > 1, 'Single window left as a tab group');
  }
  const apps = all(s).concat(s.float ? [s.float.app] : []);
  unique(apps, 'window in workspace');
  for (const f of g.frames) {
    assert.ok(apps.includes(f.app), 'Frame without a window');
    assert.ok(!f.active || !(f.peek || f.folded), 'Active frame is clipped or folded');
  }
  // The automation chapter presents a terminal overlay above the sample tiled desktop.
  if (s.id !== 'automation') {
    assert.deepEqual(g.frames.filter(f => f.active).map(f => f.app), apps.length ? [s.focus] : [],
      'Focus must have exactly one visible frame');
    if (apps.length && s.focus !== s.float?.app) assert.equal(groupOf(s)?.last, s.focus, 'Stale group selection');
  }
  for (const box of g.groups) {
    assert.equal(s.columns[box.index], box.c, 'Detached group');
    const c = box.c;
    const expected = box.peek || box.collapsed || c.tabs ? [c.last] : c.apps;
    assert.deepEqual(visible.filter(app => c.apps.includes(app)), expected, 'Group visibility');
  }
  for (const [i,a] of g.groups.entries()) {
    for (const b of g.groups.slice(i+1)) {
      assert.ok(a.x+a.w <= b.x+0.01 || b.x+b.w <= a.x+0.01 || a.y+a.h <= b.y+0.01 || b.y+b.h <= a.y+0.01,
        'Visible groups overlap');
    }
  }
  if (!s.scrolling && !locked(s)) assert.equal(g.groups.length, s.columns.length, 'Missing tiled group');
  const pins = s.columns.filter(c => c.pinned);
  assert.equal(pins.length, s.edge ? 1 : 0, 'Inconsistent pin state');
  if (g.scroll && !locked(s)) {
    const {cols, first, last, idx} = g.scroll;
    if (cols.length) assert.ok(0 <= first && first <= idx && idx <= last && last < cols.length, 'Scroll focus outside viewport');
    const whole = g.groups.filter(b => !b.peek);
    assert.ok(whole.length <= s.limit, 'Too many columns in viewport');
    assert.deepEqual(whole.filter(b => !b.pin).map(b => b.c), cols.slice(first, last+1), 'Wrong visible columns');
    if (pins.length) {
      const box = whole.find(b => b.pin);
      assert.equal(box?.c, pins[0], 'Pin left viewport');
      assert.equal(s.edge === 'left' ? box.x : box.x+box.w, s.edge === 'left' ? 16 : 1264, 'Pin drifted');
    }
    for (const b of g.groups.filter(b => b.peek)) {
      assert.ok(b.offset >= 0 && b.w + b.offset <= b.span + 0.01, 'Invalid preview crop');
    }
  }
  if (s.pages) {
    unique(s.slots[s.desk], 'workspace on displays');
    assert.deepEqual(members(s), s.pages[s.desk][s.workspace] || [], 'Display out of sync');
  }
  if (s.panel) {
    unique(inventory(s), 'panel window ID');
    const p = s.panel;
    if (p.shells) {
      unique(p.shells.map(t => t.id), 'terminal session');
      assert.ok(p.shells.length <= 9 && (!p.shells.length || p.shells.some(t => t.id === p.selected)), 'Invalid terminal selection');
    }
  }
  const html = content(s, g);
  const invalid = html.search(/\b(?:NaN|Infinity|undefined)\b/);
  if (!html.length || invalid >= 0) {
    assert.fail('Invalid screen markup in ' + s.id + ': ' + html.slice(Math.max(0,invalid-40),invalid+55));
  }
  unique([...html.matchAll(/data-motion="([^"]+)"/g)].map(m => m[1]), 'motion key');
  return g;
}

function step(s, item) {
  const [id, value] = Array.isArray(item) ? item : [item];
  const before = inventory(s);
  act(s, id, value);
  const after = inventory(s);
  // A fresh tab may open a sample app. Deck can reopen a reviewed, windowless app.
  if (['more','tab-fresh','deck-reopen','deck-release','deck-activate'].includes(id)) {
    assert.ok(before.every(app => after.includes(app)) && after.length <= before.length+1, 'Unexpected window replacement');
  } else if (id === 'less') {
    assert.ok(after.every(app => before.includes(app)) && after.length > 0, 'Invalid column removal');
  } else {
    assert.deepEqual(sorted(after), sorted(before), 'Window inventory changed');
  }
  return check(s);
}

function run(id, actions) {
  const s = init(id);
  check(s);
  for (const a of actions) step(s, a);
  return s;
}

function examples() {
  const tiles = run('tiles',['focus-down','focus-left','focus-right']);
  assert.equal(tiles.focus,'code','Reenter the group at its previous selection');
  step(tiles,'service');
  step(tiles,'float');
  const left = tiles.float.x;
  step(tiles,'move-right');
  assert.equal(tiles.float.x,left+80);
  step(tiles,'service');
  step(tiles,'float');
  assert.ok(!tiles.float && groupOf(tiles).apps.includes('code'));

  const z = init('zoom');
  step(z,'grow');
  const original = geometry(z).frames.map(({x,y,w,h}) => [x,y,w,h]);
  step(z,'zoom');
  assert.deepEqual(geometry(z).frames.map(f => f.app), ['notes','code']);
  step(z,'focus-down');
  assert.deepEqual(step(z,'center-focus').frames.map(f => f.app), ['code']);
  step(z,'center-focus');
  step(z,'next-group');
  assert.equal(z.focus,'browser');
  step(z,'prev-group');
  assert.equal(z.focus,'code');
  assert.deepEqual(step(z,'zoom').frames.map(({x,y,w,h}) => [x,y,w,h]), original, 'Zoom changed original splits');

  const tabs = run('tabs',['next-tab','move-group-left','pop-right','tab-back','mode']);
  assert.equal(tabs.focus, 'code');
  assert.deepEqual(members(tabs), [['notes','code'],['browser']]);
  assert.ok(groupOf(tabs).tabs && tabs.scrolling);
  run('tabs',[['choose','browser'],'tab-right','tab-fresh',['choose','browser'],'tab-left','tab-fresh']);

  const drag = run('drag',[['drop',{app:'notes',slot:1}]]);
  assert.deepEqual(members(drag), [['browser'],['notes'],['code']]);
  step(drag,['drop',{app:'code',to:'notes',at:false}]);
  assert.deepEqual(members(drag), [['browser'],['code','notes']]);
  const before = JSON.stringify(drag.columns);
  step(drag,'cancel-drag');
  assert.equal(JSON.stringify(drag.columns), before);
  const map = run('inspect',[['drop',{app:'notes',to:'code',at:true,kind:'reorder'}]]);
  assert.deepEqual(members(map), [['browser'],['code','notes']]);

  const scroll = run('scroll',[['limit',3],'scroll-right','scroll-right','scroll-right']);
  assert.equal(scroll.focus,'mail');
  const widths = geometry(scroll).groups.map(b => b.w);
  step(scroll,'full');
  assert.equal(geometry(scroll).groups.find(b => !b.peek).w,1248);
  assert.deepEqual(step(scroll,'full').groups.map(b => b.w), widths);
  const preview = run('scroll',[['scroll-resize',0.31]]);
  const next = geometry(preview).frames.find(f => f.peek).app;
  step(preview,'preview');
  assert.equal(preview.focus,next);
  const pin = run('pin',['pin-left','scroll-down','wheel-right']);
  assert.equal(pin.focus,'code');
  step(pin,'wheel-left');
  assert.equal(pin.focus,'notes');
  step(pin,'include-pin');
  step(pin,'wheel-right');
  step(pin,'wheel-left');
  assert.equal(pin.focus,'calendar');
  run('scroll',['pin-left','scroll-right','less','less','less','less']);
  run('scroll',['pin-left','service','flatten']);
  run('scroll',['pin-left','service','float']);
  run('scroll',['service','float',['choose','code'],'more']);
  run('spaces',['monitor','send-desk','switch-desk']);
  const both = run('companion',['companion-move-desk','companion-desk',['companion-follow','3']]);
  assert.ok(all(both).includes('browser') && all(both).includes('helium'));
  assert.equal(run('deck',['deck-next','deck-peek','deck-release']).focus,'browser');
  assert.equal(run('deck',['deck-next','deck-release']).focus,'code');
  const desks = run('spaces',['transfer','undo']);
  assert.deepEqual(desks.pages.Home[1], init('spaces').pages.Home[1]);
}

// Project actual model frames onto a half-scale display. Inspect animation keyframes without a DOM.
function transitions() {
  const s = init('zoom');
  const calls = [];
  const root = {
    classList: { contains: () => false },
    getBoundingClientRect: () => ({width:640}),
    querySelectorAll: () => geometry(s).frames.map(f => ({
      dataset: {motion:'app-'+f.app}, classList: {contains:name => name === 'sim-frame'},
      offsetWidth:f.w, offsetHeight:f.h,
      getBoundingClientRect: () => ({left:f.x/2,top:f.y/2,width:f.w/2,height:f.h/2}),
      animate: (frames, options) => calls.push({frames,options}),
    })),
  };
  const old = capture(root);
  animate(root,old);
  step(s,'zoom');
  animate(root,old,0);
  assert.equal(calls.length,0,'Unnecessary motion');
  animate(root,old,250);
  assert.equal(calls.length,2,'Zoom should animate both members');
  for (const {frames,options} of calls) {
    assert.equal(options.duration,250);
    assert.ok(!/NaN|Infinity/.test(JSON.stringify(frames)));
    assert.equal(parseFloat(frames.at(-1).width),1248);
    assert.ok(Math.abs(parseFloat(frames[0].width) - old.get('app-notes').w*2) < 0.01);
  }
}

function randomAction(chapter, s, pick) {
  const choices = chapter.actions.map(a => a.id);
  const g = geometry(s);
  if (s.pages) {
    s.slots[s.desk].forEach((n,display) => s.pages[s.desk][n]?.forEach((group,i) =>
      group.forEach((_,j) => choices.push(['display-focus',[display,i,j].join('/')]))));
  } else if (!s.panel && !['config','automation'].includes(s.id)) {
    const apps = g.frames.filter(f => !f.peek && !f.floating).map(f => f.app);
    for (const app of apps) choices.push(['choose',app]);
    if (apps.length && !locked(s)) {
      const app = pick(apps), to = pick(apps);
      choices.push(['drop',{app, slot:pick(s.columns.map((_,i) => i).concat(s.columns.length))}]);
      if (app !== to) choices.push(['drop',{app,to,at:pick([true,false]),kind:s.map?'reorder':'join'}]);
    }
  }
  const id = pick(choices);
  if (id === 'limit') return [id,pick([1,2,3,4,5])];
  if (id === 'scroll-resize') return [id,pick([0.18,0.31,0.5,0.75,1])];
  if (['send','follow','workspace'].includes(id)) return [id,pick([1,2,3,4,9])];
  if (['companion-send','companion-follow'].includes(id)) return [id,pick(['Z','3','C'])];
  return id;
}

// Reduce the recorded concrete actions, preserving the original failure instead of the PRNG position.
function minimize(id, actions, error) {
  const signature = e => e.name + ':' + e.message.split('\n')[0];
  for (let size = Math.floor(actions.length/2); size; size = Math.floor(size/2)) {
    for (let i = 0; i+size <= actions.length;) {
      const trial = [...actions.slice(0,i), ...actions.slice(i+size)];
      try { run(id,trial); }
      catch (e) {
        if (signature(e) === signature(error)) {
          actions = trial;
          i = 0;
          continue;
        }
      }
      i++;
    }
  }
  return actions;
}

function fuzz(seed) {
  let count = 0;
  for (const chapter of chapters) {
    let state = seed >>> 0;
    const pick = list => {
      state = (Math.imul(state,1664525) + 1013904223) >>> 0;
      return list[Math.floor(state / 4294967296 * list.length)];
    };
    const s = init(chapter.id), actions = [];
    for (let i=0; i<80; i++) {
      const action = randomAction(chapter,s,pick);
      actions.push(action);
      try { step(s,action); count++; }
      catch (error) {
        const trace = minimize(chapter.id,actions,error);
        console.error('Seed',seed,'step',i+1,error.message.split('\n')[0]);
        console.error("node scripts/tour/test-model.cjs --replay",chapter.id,"'"+JSON.stringify(trace)+"'");
        process.exitCode = 1;
        break;
      }
    }
  }
  return count;
}

const [arg, chapter, list] = process.argv.slice(2);
if (arg === '--replay') {
  assert.ok(chapters.some(c => c.id === chapter), 'Unknown chapter');
  run(chapter,JSON.parse(list));
  console.log('Replay passed:',chapter);
} else {
  unique(chapters.map(c => c.id), 'chapter');
  for (const c of chapters) {
    const ids = c.actions.map(a => a.id);
    unique(ids, 'action in ' + c.id);
    assert.ok(c.walk.length && c.walk.every(id => ids.includes(id)), 'Invalid walk in ' + c.id);
    run(c.id,c.walk);
    for (const id of ids) run(c.id,[id]);
  }
  const seeds = arg ? [Number(arg)] : [7,42,1280,20261218];
  assert.ok(seeds.every(Number.isSafeInteger), 'Supply an integer seed');
  const steps = seeds.reduce((n,seed) => n + fuzz(seed),0);
  examples();
  transitions();
  if (!process.exitCode) console.log(chapters.length,'walkthroughs,',chapters.flatMap(c => c.actions).length,
    'actions, focused examples, transitions and',steps,'seeded steps passed.');
}
