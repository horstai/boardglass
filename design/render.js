// node design/render.js: icon.svg into PNGs. Needs Playwright.
const { chromium } = require('playwright'), fs = require('fs'), path = require('path');
(async () => {
  const browser = await chromium.launch(), svg = fs.readFileSync(path.join(__dirname, 'icon.svg'), 'utf8');
  for (const size of [1024, 512, 256, 128, 64, 32, 16]) {
    const page = await browser.newPage({ viewport: { width: size, height: size } });
    await page.setContent(`<style>body{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
    await page.screenshot({ path: path.join(__dirname, `icon-${size}.png`), omitBackground: true });
  }
  await browser.close();
})();
