#!/usr/bin/env node
// Build one offline playground, with the films and PDF as siblings for native players.
// Run guide.cjs first to create the illustrated fallback for viewers that block JavaScript.
'use strict';
const fs = require('node:fs');
const {join, resolve, extname} = require('node:path');
const src = join(__dirname, '../../docs/tour');
const work = resolve(process.argv[2] || join(__dirname, '../../.build/tour-play'));
const portable = join(work, 'portable');
const read = file => fs.readFileSync(join(src, file), 'utf8');
const b64 = file => fs.readFileSync(file).toString('base64');
const types = {'.png':'image/png', '.jpg':'image/jpeg', '.svg':'image/svg+xml', '.woff2':'font/woff2'};
const mime = name => types[extname(name)];
const data = name => `data:${mime(name)};base64,${b64(join(src, 'assets', name))}`;
const esc = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const files = {
  'highlights.mp4':'01 - Airframe Overview.mp4',
  'airframe.mp4':'02 - Airframe Full Tour.mp4',
  'pocket-guide.pdf':'03 - Airframe Pocket Guide.pdf'
};
const name = '04 - Airframe Playground.html';

function gallery() {
  const guide = join(work, 'guide');
  const pages = JSON.parse(fs.readFileSync(join(guide, 'topics.json'), 'utf8'));
  return pages.map(p => {
    const commands = p.actions.map(a => `<dt>${esc(a.label)}</dt><dd>${esc(a.keys || a.hint || '')}</dd>`);
    return `<article><h2>${esc(p.title)} <small> · ${p.time}</small></h2>
      <img alt="${esc(p.title)} in Airframe" src="data:image/jpeg;base64,${b64(join(guide,p.id+'.jpg'))}">
      <p>${esc(p.description)}</p><dl>${commands.join('')}</dl></article>`;
  }).join('\n');
}

function pack() {
  const embedded = {};
  for (const n of fs.readdirSync(join(src, 'assets'))) {
    if (/\.(png|jpg)$/.test(n) && n !== 'poster.jpg') embedded[n] = [mime(n), b64(join(src, 'assets', n))];
  }
  let html = read('../index.html')
    .replace(/<img class="static-poster".*?>/, gallery)
    .replace(/<meta property="og:image".*?>\n/, '')
    .replace(/<link rel="stylesheet" href="tour\/([^"]+)">/g, (_, file) =>
      '<style>' + read(file).replace(/url\(assets\/([^)]+)\)/g, (_, key) => 'url('+data(key)+')') + '</style>')
    .replace(/tour\/assets\/([A-Za-z0-9.-]+)/g, (_, key) => data(key))
    .replace(/<script src="tour\/([^"]+)"><\/script>/g, (_, file) =>
      '<script>\n' + read(file).replace(/<\/script/gi,'<\\/script') + '\n</script>')
    .replace('</head>', () => `<script type="application/json" id="tour-assets">${JSON.stringify(embedded)}</script></head>`);
  // Markdown and font license text remain accessible without a network connection.
  for (const file of ['transcript.md', 'CREDITS.md']) {
    let text = read(file);
    if (file === 'CREDITS.md') {
      text += '\n' + ['sans', 'serif'].map(f => read('assets/instrument-'+f+'-OFL.txt')).join('\n');
    }
    const key = file.split('.')[0];
    html = html.replace('href="tour/'+file+'"','data-text="'+key+'" href="#'+key+'"')
      .replace('</body>', () => `<script>
        document.querySelector('[data-text="${key}"]').href = URL.createObjectURL(
          new Blob([${JSON.stringify(text).replace(/</g,'\\u003c')}],{type:'text/plain;charset=utf-8'}));
      </script></body>`);
  }
  fs.mkdirSync(portable, {recursive:true});
  for (const [file, dest] of Object.entries(files)) {
    html = html.replaceAll('tour/'+file, encodeURIComponent(dest));
    fs.copyFileSync(join(src,file),join(portable,dest),fs.constants.COPYFILE_FICLONE);
  }
  if (/["']tour\/[^"']+\.(css|js|mp4|md|pdf|png|jpg)["']/.test(html)) throw Error('A link was not bundled');
  fs.writeFileSync(join(portable,name),html);
  console.log(join(portable,name), Buffer.byteLength(html));
}
pack();
