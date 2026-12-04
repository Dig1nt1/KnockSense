// node render.js out.png width height file.svg   → transparent PNG of an SVG at an exact size
// node render.js --sheet out.png a.svg[:bg] b.svg[:bg] ...  → contact sheet
const fs = require('fs'); const { chromium } = require('playwright');
(async () => {
  const a = process.argv.slice(2); const b = await chromium.launch();
  if (a[0] === '--sheet') {
    const out = a[1]; const items = a.slice(2).map(s => { const [f, bg] = s.split(':'); return { f, bg: bg ? '#' + bg : '#fff' }; });
    const html = items.map(({ f, bg }) => `<div style="background:${bg};padding:28px;display:flex;align-items:center;justify-content:center;border-radius:12px"><img style="max-width:100%;max-height:200px" src="data:image/svg+xml;base64,${fs.readFileSync(f).toString('base64')}"></div>`).join('');
    const p = await b.newPage({ viewport: { width: 1400, height: 400 }, deviceScaleFactor: 1 });
    await p.setContent(`<body style="margin:0;padding:20px;background:#ddd;display:grid;grid-template-columns:repeat(3,1fr);gap:16px">${html}</body>`);
    await p.waitForTimeout(300); await p.screenshot({ path: out, fullPage: true });
  } else {
    const [out, w, h, f] = a;
    const p = await b.newPage({ viewport: { width: +w, height: +h } });
    await p.setContent(`<html><body style="margin:0;background:transparent"><img style="display:block;width:${w}px;height:${h}px" src="data:image/svg+xml;base64,${fs.readFileSync(f).toString('base64')}"></body></html>`);
    await p.waitForTimeout(150); await p.screenshot({ path: out, omitBackground: true, clip: { x: 0, y: 0, width: +w, height: +h } });
  }
  await b.close();
})();
