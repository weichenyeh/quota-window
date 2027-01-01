// Draws docs/images/hero.*.png and prewarm.*.gif from pictures.html, with Google Chrome and ffmpeg.
// Run it through ./docs/screenshots.sh --hero, which first makes the panel from sample data.
const { chromium } = require(process.env.PLAYWRIGHT || 'playwright-core');
const { execFileSync } = require('child_process'), path = require('path'), fs = require('fs');
const [panel, clock, tmp] = process.argv.slice(2), out = path.join(__dirname, 'images');
const url = o => 'file://' + path.join(__dirname, 'pictures.html') + '?' + new URLSearchParams(o);
(async () => {
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    await Promise.all(['en', 'zh-TW'].map(async lang => {
      const still = await browser.newPage({ viewport: { width: 1280, height: 640 } });
      await still.goto(url({ v: 'hero', lang, clock, panel: 'file://' + panel }), { waitUntil: 'networkidle' });
      await still.screenshot({ path: path.join(out, `hero.${lang}.png`) });
      const page = await browser.newPage({ viewport: { width: 1280, height: 640 } }), dir = path.join(tmp, lang), frames = 54;
      fs.mkdirSync(dir, { recursive: true });
      await page.goto(url({ v: 'prewarm', lang, t: 10.5 }), { waitUntil: 'networkidle' });
      for (let i = 0; i <= frames; i++) {
        await page.evaluate(async t => { draw(t); await Promise.all([...document.images].map(i => i.decode().catch(() => {}))); }, 10.5 + 7.5 * i / frames);
        await page.screenshot({ path: path.join(dir, String(i).padStart(3, '0') + '.png') });
      }
      execFileSync('ffmpeg', ['-v', 'error', '-y', '-framerate', '14', '-i', path.join(dir, '%03d.png'), '-vf',
        'tpad=stop_mode=clone:stop_duration=3,scale=1000:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle',
        path.join(out, `prewarm.${lang}.gif`)]);
    }));
  } finally { await browser.close(); }
})().catch(e => { console.error(e.message); process.exit(1); });
