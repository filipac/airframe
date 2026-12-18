#!/usr/bin/env node
// Exercise the real controls and both movies, with network requests blocked.
'use strict';
const fs = require('node:fs');
const {join,basename} = require('node:path');
const {fileURLToPath,pathToFileURL} = require('node:url');
const assert = require('node:assert/strict');
const playwright = require('playwright');

const packed = process.argv.includes('--portable');
const engine = process.argv.includes('--webkit') ? 'webkit' : 'chromium';
const entry = join(__dirname, '../..', packed ?
  '.build/tour-play/portable/04 - Airframe Playground.html' : 'docs/index.html');
const url = pathToFileURL(entry).href;
const errors = [];

async function visit(browser,width,height,js=true,hash='') {
  const page = await browser.newPage({
    viewport:{width,height}, reducedMotion:'reduce', hasTouch:width<900,
    isMobile:width<900, javaScriptEnabled:js, offline:true
  });
  page.setDefaultTimeout(9000);
  page.on('pageerror',err=>errors.push(err.stack||err.message));
  page.on('console',msg=>{ if(msg.type()==='error')errors.push(msg.text().slice(0,200)); });
  await page.route(/^https?:/,route=>{
    errors.push('External request '+route.request().url());
    return route.abort();
  });
  await page.goto(url+hash);
  await page.evaluate(()=>document.fonts.ready);
  return page;
}

async function testControls(p) {
  const result = await p.evaluate(()=>{
    const $ = sel=>document.querySelector(sel);
    const click = sel=>{
      const button=$(sel);
      if(!button||button.disabled)throw Error('Missing or disabled '+sel);
      button.click();
    };
    const activate = id=>{
      click('#allTopics');
      click('#chooser [data-topic="'+id+'"]');
      if(!$('#showActions').hidden)click('#showActions');
    };
    const press = action=>{
      click('#actions [data-action="'+action+'"]');
      const feedback=$('#feedback').textContent;
      if(!feedback||/undefined|NaN|\[object Object\]/.test($('#desktop').innerHTML+feedback))
        throw Error('Invalid result for '+action);
    };
    let actions=0,steps=0;
    for(const c of TourChapters){
      for(const a of c.actions){activate(c.id);press(a.id);actions++;}
      activate(c.id);
      for(const id of c.walk){press(id);steps++;}
    }
    const seen=new Set();
    let demos=0;
    do{
      for(const row of document.querySelectorAll('#results .entry')){
        row.querySelector('.entry-head').click();
        const link=row.querySelector('[data-ref]');
        const i=+link.dataset.ref;
        if(seen.has(i))throw Error('Repeated entry '+i);
        seen.add(i);
        const item=AirframeReference[i];
        link.click();
        if($('#topicTabs [aria-current=true]').dataset.topic!==item.section)
          throw Error('Wrong topic for '+item.title);
        if(item.action){
          demos++;
          const selected=$('#actions .selected')?.dataset.action;
          const limit=item.action==='limit'&&$('#actions [data-action="limit"][aria-pressed=true]');
          if(!limit&&selected!==item.action)throw Error('Wrong command for '+item.title+' ('+selected+')');
        }
      }
      if($('#pageNext').disabled)break;
      click('#pageNext');
    }while(seen.size<=AirframeReference.length);
    return {topics:TourChapters.length,actions,steps,demos,entries:seen.size,expected:AirframeReference.length};
  });
  assert.equal(result.entries,result.expected);
  assert.equal(result.topics,13);
  assert.ok(result.demos>200);
  console.log('Controls and links',result);
  for(const q of ['option shift h','⌥ ⇧ H','Herdr','loop','--allow-control',
    'opt h','alt-shift-h','option+shift+semicolon','numpad 1','numpad2','numeric keypad 3']){
    await p.locator('#query').fill(q);
    assert.ok(await p.locator('#results .entry').count(),q);
  }
  await p.locator('#query').fill('this definitely will not match a command');
  assert.equal(await p.locator('#results .entry').count(),0);
  await p.locator('#clear').click();
  assert.ok(await p.locator('#results .entry').count()>1);
}

async function testFilm(p) {
  const waitForVideo = async time=>{
    await p.waitForFunction(t=>{
      const f=document.querySelector('#film');
      return f.error||(!f.seeking&&f.readyState>=2&&Math.abs(f.currentTime-t)<2);
    },time);
    const state=await p.evaluate(()=>{
      const f=document.querySelector('#film');
      f.pause();
      return {time:f.currentTime,width:f.videoWidth,error:f.error?.message,duration:f.duration,
        src:f.currentSrc,save:document.querySelector('#saveFilm').href};
    });
    assert.ok(!state.error,state.error);
    assert.equal(state.width,1920);
    assert.equal(state.src,state.save);
    assert.ok(fs.existsSync(fileURLToPath(state.src)));
    return state;
  };
  // Cold start at a nonzero offset, then switch editions without losing captions.
  const editions=await p.evaluate(()=>[AirframeFilm,AirframeHighlights]);
  const start=editions[0].chapters.find(c=>c.id==='terminal').start;
  await p.locator('#watchChapter').click();
  await waitForVideo(start);
  await p.locator('#cc').click();
  for(const [kind,movie] of [['short',editions[1]],['full',editions[0]]]){
    await p.locator('[data-movie="'+kind+'"]').click();
    const meta=await waitForVideo(0);
    assert.ok(Math.abs(meta.duration-movie.duration)<.1);
    assert.equal(await p.locator('#filmChapters button').count(),movie.chapters.length);
    assert.equal(await p.locator('#cc').getAttribute('aria-pressed'),'true');
    const firstCue=await p.evaluate(()=>[...document.querySelector('#film').textTracks]
      .filter(t=>t.mode==='showing'&&['captions','subtitles'].includes(t.kind)).map(t=>t.label));
    assert.equal(firstCue.length,1);
    const cue=movie.cues[0];
    await p.locator('#film').evaluate((f,time)=>{f.currentTime=time;},(cue.start+cue.end)/2);
    await waitForVideo((cue.start+cue.end)/2);
    await p.waitForFunction(text=>[...document.querySelector('#film').textTracks]
      .some(t=>t.mode==='showing'&&t.activeCues?.[0]?.text===text),cue.text);
    for(const [i,chapter] of movie.chapters.entries()){
      await p.locator('[data-seek="'+i+'"]').click();
      await waitForVideo(chapter.start);
      assert.equal(await p.locator('#filmChapters [aria-current=true]').getAttribute('data-seek'),String(i));
    }
    console.log(basename(fileURLToPath(meta.src)), movie.chapters.length, 'seeks with captions');
  }
  await p.locator('[data-seek="4"]').click();
  await waitForVideo(editions[0].chapters[4].start);
  await p.locator('#filmTry').click();
  assert.equal(await p.locator('#cinema').isVisible(),false);
  assert.equal(await p.locator('#topicTabs [aria-current=true]').getAttribute('data-topic'),editions[0].chapters[4].id);
}

async function layout(browser) {
  for(const [w,h] of [[320,640],[390,844],[844,390],[768,1024],[1024,768],[1440,900]]){
    const p=await visit(browser,w,h);
    for(const button of ['#allTopics','#chooser [data-topic="scroll"]','#showActions','#actions [data-value="3"]']){
      if(w<900)await p.locator(button).tap();
      else await p.locator(button).click();
    }
    assert.equal(await p.locator('#actions [data-action="limit"][aria-pressed=true]').getAttribute('data-value'),'3');
    assert.ok(await p.evaluate(()=>document.body.scrollWidth<=innerWidth+1),'Page overflow at '+w);
    const missing=await p.evaluate(async()=>{
      await Promise.all([...document.images].map(img=>img.decode()));
      return [...document.links].filter(a=>a.protocol==='file:'&&a.pathname!==location.pathname).map(a=>a.href);
    });
    for(const link of missing)assert.ok(fs.existsSync(fileURLToPath(link)),link);
    await p.close();
  }
  const staticPage=await visit(browser,390,844,false);
  assert.equal(await staticPage.locator('.static-tour').isVisible(),true);
  if(packed)assert.equal(await staticPage.locator('.static-tour article').count(),13);
  assert.ok(await staticPage.evaluate(()=>[...document.querySelectorAll('.static-tour img')].every(i=>i.naturalWidth>0)));
  await staticPage.close();
  console.log('Six layouts, touch, shortcuts, assets and the static guide passed.');
}

(async()=>{
  const browser=await playwright[engine].launch({headless:true,
    executablePath:engine==='chromium'?process.env.CHROME_PATH||undefined:undefined});
  try {
    console.log(engine, entry);
    const main=await visit(browser,1440,900);
    await testControls(main);
    await main.close();
    const video=await visit(browser,390,844,true,'#demo-terminal');
    await testFilm(video);
    await video.close();
    await layout(browser);
    assert.deepEqual(errors,[]);
  } finally {
    await browser.close();
  }
})().catch(err=>{console.error(err,errors.slice(0,5));process.exitCode=1;});
