const { chromium } = require('playwright');
const times = process.argv.slice(2).map(Number);
(async () => {
  const b = await chromium.launch();
  const p = await b.newPage({ viewport: { width: 1280, height: 720 }, deviceScaleFactor: 1 });
  const errs = []; p.on('pageerror', e => errs.push(e.message));
  await p.goto('file://' + __dirname + '/video.html');
  await p.evaluate(() => window.__ready);
  for (const t of times) {
    await p.evaluate(t => window.render(t), t);
    await p.screenshot({ path: `stills/t${t.toFixed(3)}.png` });
  }
  console.log('errors', errs);
  await b.close();
})();
