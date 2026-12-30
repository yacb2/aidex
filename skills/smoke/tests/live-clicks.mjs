// live-clicks.mjs: three quick clicks are those of a mouse. By hand: node live-clicks.mjs <folder with playwright>
import { start, clicks } from "../scripts/walk.mjs";

const browser = await start(process.argv[2]);
const p = await browser.newPage();
// Guarded: disabled right after its click event ends, as React does. Bare: nothing stops the second click.
await p.setContent(`<button id="guarded">a</button><button id="bare">b</button><script>
  sent = { guarded: 0, bare: 0 };
  guarded.onclick = () => { sent.guarded++; queueMicrotask(() => { guarded.disabled = true; }); };
  bare.onclick = () => { sent.bare++; };
</script>`);
for (const id of ["guarded", "bare"]) await clicks(p, p.locator("#" + id));
const sent = await p.evaluate(() => sent);
const ok = sent.guarded === 1 && sent.bare === 3;
console.log(ok ? "ok" : "FAIL", "guarded wants 1, bare wants 3:", JSON.stringify(sent));
await browser.close();
process.exit(ok ? 0 : 1);
