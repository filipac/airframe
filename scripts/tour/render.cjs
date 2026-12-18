#!/usr/bin/env node
// Render one lossless browser frame per visual change, preserving quiet reading time in FFmpeg.
'use strict';
const fs = require('node:fs');
const {join,resolve}=require('node:path');
const crypto=require('node:crypto');
const {pathToFileURL}=require('node:url');
const {once}=require('node:events');
const {spawn,execFileSync}=require('node:child_process');
const {parseArgs}=require('node:util');
const {chromium}=require('playwright');

const {values}=parseArgs({options:{
  out:{type:'string',default:join(__dirname,'../../.build/tour-play/full')},
  workers:{type:'string',default:'3'}, crf:{type:'string',default:'19'},
  width:{type:'string',default:'1920'}, preset:{type:'string',default:'medium'},
  only:{type:'string'}, force:{type:'boolean'}, preflight:{type:'boolean'}
}});
const out=resolve(values.out), clips=join(out,'clips'), docs=join(__dirname,'../../docs/tour');
const timeline=JSON.parse(fs.readFileSync(join(out,'timeline.json'),'utf8'));
const {fps,shots}=timeline;
const workers=Number(values.workers), width=Number(values.width);
if(!Number.isSafeInteger(workers)||workers<1||workers>12||!Number.isSafeInteger(width)||width%32)throw Error('Use 1–12 workers and a width divisible by 32.');
const number=i=>String(i).padStart(3,'0');
const selected=values.only?.split(',').map(Number)??shots.map((_,i)=>i);
if(!selected.every(i=>shots[i]))throw Error('Unknown shot index.');
fs.mkdirSync(clips,{recursive:true});
const sourceHash=crypto.createHash('sha256');
for(const file of ['studio.js','studio.html','studio.css','render.cjs'])sourceHash.update(fs.readFileSync(join(__dirname,file)));
for(const name of ['icons','panels','tools','chapters','model','windows','screen']){
  for(const ext of ['css','js']){
    const file=join(docs,name+'.'+ext);
    if(fs.existsSync(file))sourceHash.update(fs.readFileSync(file));
  }
}
for(const name of fs.readdirSync(join(docs,'assets')).sort()){
  if(name!=='poster.jpg'&&!name.endsWith('.txt'))sourceHash.update(fs.readFileSync(join(docs,'assets',name)));
}
const fingerprint=sourceHash.digest('hex');
const cacheKey=i=>crypto.createHash('sha256').update(JSON.stringify([
  fingerprint,fps,width,values.crf,values.preset,timeline.chapters.length,
  shots.slice(0,i+1).filter(s=>s.chapter===shots[i].chapter)
])).digest('hex');
const clip=i=>join(clips,number(i)+'.mp4');
const cached=i=>fs.existsSync(clip(i))&&fs.existsSync(clip(i)+'.sha256')&&fs.readFileSync(clip(i)+'.sha256','utf8')===cacheKey(i);

function frameFilter(frames){
  let pts='N';
  for(let i=1;i<frames.length;i++){
    const gap=frames[i]-frames[i-1]-1;
    if(gap>0)pts+='+'+gap+'*gte(N\\,'+i+')';
  }
  return 'settb=1/'+fps+',setpts='+pts+',fps='+fps+':start_time=0:round=near,tpad=stop=2:stop_mode=clone,'+
    'scale='+width+':-2:flags=lanczos:out_color_matrix=bt709:out_range=tv,format=yuv420p';
}
function encoder(frames,shot,dest){
  const child=spawn('ffmpeg',['-hide_banner','-loglevel','error','-y','-threads','2','-f','image2pipe',
    '-framerate',String(fps),'-c:v','png','-i','pipe:0','-an','-filter_threads','2','-vf',frameFilter(frames),
    '-frames:v',String(shot.frames),'-c:v','libx264','-preset',values.preset,'-crf',values.crf,
    '-profile:v','high','-g',String(fps*10),'-pix_fmt','yuv420p','-colorspace','bt709','-color_primaries','bt709',
    '-color_trc','bt709','-threads','3','-movflags','+faststart',dest],{stdio:['pipe','ignore','inherit']});
  return child;
}
function validate(path,count){
  const data=JSON.parse(execFileSync('ffprobe',['-v','error','-select_streams','v:0','-show_entries',
    'stream=nb_frames,avg_frame_rate,width,height','-of','json',path],{encoding:'utf8'})).streams[0];
  if(+data.nb_frames!==count||data.width!==width||data.height!==width*9/16||data.avg_frame_rate!==fps+'/1'){
    throw Error(path+' expected '+count+' frames, got '+JSON.stringify(data));
  }
}
async function renderShot(page,cdp,i){
  const shot=shots[i],t0=Date.now();
  const frames=await page.evaluate(i=>Studio.frames(i),i);
  const dest=clip(i),tmp=join(clips,number(i)+'-partial.mp4');
  const enc=encoder(frames,shot,tmp);
  const ended=once(enc,'close');
  let error;
  enc.stdin.on('error',e=>{error=e;});
  try{
    for(const f of frames){
      await page.evaluate(([i,f])=>Studio.draw(i,f),[i,f]);
      const {data}=await cdp.send('Page.captureScreenshot',{format:'png',optimizeForSpeed:true,fromSurface:true});
      if(error)throw error;
      if(!enc.stdin.write(Buffer.from(data,'base64')))await once(enc.stdin,'drain');
    }
    enc.stdin.end();
    if((await ended)[0]!==0)throw error??Error('Encoder failed on '+shot.label);
    validate(tmp,shot.frames);
    fs.renameSync(tmp,dest);
    fs.writeFileSync(dest+'.sha256',cacheKey(i));
    const elapsed=((Date.now()-t0)/1000).toFixed(1),kb=Math.round(fs.statSync(dest).size/1000);
    console.log(number(i),elapsed+'s',frames.length+'/'+shot.frames,'frames',kb+' kB',shot.label);
  }finally{if(enc.exitCode===null)enc.kill();}
}
async function main(){
  const time=Date.now();
  const browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH||undefined});
  let failed=false;
  try{
    const queue=selected.filter(i=>values.force||values.preflight||!cached(i));
    const worker=async()=>{
      const page=await browser.newPage({viewport:{width:1920,height:1080},deviceScaleFactor:1});
      const cdp=await page.context().newCDPSession(page);
      const issues=[];
      page.on('pageerror',e=>issues.push(e.message));
      page.on('requestfailed',r=>issues.push(r.url()+' '+r.failure()?.errorText));
      await page.goto(pathToFileURL(join(__dirname,'studio.html')).href);
      await page.evaluate(data=>Studio.load(data),timeline);
      while(queue.length&&!failed){
        const i=queue.shift();
        try{
          if(values.preflight)issues.push(...await page.evaluate(i=>Studio.inspect(i),i));
          else await renderShot(page,cdp,i);
          if(issues.length)throw Error(issues.join('\n'));
        }catch(e){failed=true;throw Error('Shot '+i+' ('+shots[i].label+'): '+e.stack);}
      }
      await page.close();
    };
    const results=await Promise.allSettled(Array.from({length:Math.min(queue.length,workers)},worker));
    const problems=results.filter(p=>p.status==='rejected');
    if(problems.length)throw problems[0].reason;
    const complete=shots.every((_,i)=>cached(i));
    if(complete&&!values.preflight){
      const files=shots.map((_,i)=>"file 'clips/"+number(i)+".mp4'\n"+'duration '+(shots[i].frames/fps).toFixed(9));
      fs.writeFileSync(join(out,'clips.txt'),files.join('\n')+'\n');
    }
    const size=selected.reduce((sum,i)=>sum+(fs.existsSync(clip(i))?fs.statSync(clip(i)).size:0),0);
    console.log(selected.length+' shots · '+((Date.now()-time)/1000).toFixed(1)+'s · '+(size/1e6).toFixed(2)+' MB');
  }finally{await browser.close();}
}
main().catch(e=>{console.error(e);process.exitCode=1;});
