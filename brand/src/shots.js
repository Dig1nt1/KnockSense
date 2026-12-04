// Exports every slide of board/presentation.html as a PNG (run from brand/).
const { chromium } = require('playwright');
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 } });
  await page.goto('file://' + process.cwd() + '/board/presentation.html');
  await page.waitForTimeout(800);
  const slides = await page.locator('.slide').all();
  console.log('slides', slides.length);
  for (let i = 0; i < slides.length; i++) {
    await slides[i].screenshot({ path: `board/slide-${String(i + 1).padStart(2, '0')}.png` });
  }
  await browser.close();
})();
