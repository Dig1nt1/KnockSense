const { chromium } = require('playwright');
(async () => {
  const b = await chromium.launch();
  const p = await b.newPage({ viewport: { width: 1280, height: 720 }, deviceScaleFactor: 1.5 });
  await p.goto('file://' + __dirname + '/video.html'); await p.evaluate(() => window.__ready);
  await p.evaluate(() => window.render(5.6));
  await p.screenshot({ path: 'poster.png' }); await b.close();
})();
