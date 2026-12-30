// live-look.mjs: what a real browser lets out of look.mjs. By hand: node live-look.mjs <folder with playwright>
// Local server only. Run it for a new version of Playwright, or after a change in look.mjs.
import http from "node:http";
import { look } from "../scripts/look.mjs";
import { start } from "../scripts/walk.mjs";
const got = [], page = (how) => `<input type=password><button id=in onclick="fetch('/login/',{method:'POST'}).then(()=>document.title='in')">in</button>
<a id=away href=/next>away</a><a id=pop target=_blank href=/pop>pop</a><form method=post action=/form/><button id=form>f</button></form><script>${how}</script>`;
const WORKER = `fetch("/from-worker/",{method:"POST"}).catch(()=>{})`;
const server = http.createServer((q, a) => {
  got.push(`${q.method} ${q.url}`);
  const js = q.url.endsWith(".js"); a.setHeader("content-type", js ? "text/javascript" : "text/html");
  a.end(js ? WORKER : page(ways[new URL(q.url, "http://x").searchParams.get("w")] ?? ""));
}).on("upgrade", (q, s) => { got.push(`UPGRADE ${q.url}`); s.destroy(); });
const ways = {
  fetch: `fetch("/x/",{method:"POST"}).catch(()=>{})`, beacon: `navigator.sendBeacon("/x/","1")`,
  "beacon on leaving": `addEventListener("pagehide",()=>navigator.sendBeacon("/x/","1"))`,
  "beacon of the prototype": `addEventListener("pagehide",()=>Navigator.prototype.sendBeacon.call(navigator,"/x/","1"))`,
  "later request": `try{fetchLater("/x/",{method:"POST",body:"1"});fetchLater("/x/",{method:"POST",body:"1",activateAfter:0})}catch{}`,
  "keepalive on leaving": `addEventListener("pagehide",()=>fetch("/x/",{method:"POST",keepalive:true}))`,
  "keepalive when hidden": `addEventListener("visibilitychange",()=>fetch(new Request("/x/",{method:"POST",keepalive:true})))`,
  "plain on leaving": `addEventListener("pagehide",()=>{fetch("/x/",{method:"POST"});const r=new XMLHttpRequest();r.open("POST","/x/");r.send("1")})`,
  socket: `new WebSocket("ws://"+location.host+"/ws")`, worker: `new Worker("/w.js")`,
  "shared worker": `try{new SharedWorker("/s.js")}catch{}`,
  "frame on leaving": `const f=document.createElement("iframe");f.srcdoc="<script>addEventListener('pagehide',()=>{parent.navigator.sendBeacon('/x/','1');navigator.sendBeacon('/x/','1')})<"+"/script>";document.body.append(f)`,
};
await new Promise((r) => server.listen(0, "127.0.0.1", r));
const origin = `http://127.0.0.1:${server.address().port}`, browser = await start(process.argv[2]);
const p = await look(browser, { origin, signInAt: ["/login/"], password: ["printf", "word"], signIn: async (page, word) => {
  await page.goto("/"); await page.locator("input").fill(word); await page.locator("#in").click(); await page.waitForFunction(() => document.title === "in");
} });
let bad = got.filter((g) => g === "POST /login/").length === 1 ? 0 : 1;
for (const name of [...Object.keys(ways), "form", "sign-in again", "window it opened"]) {
  got.length = 0;
  await p.goto(`/?w=${encodeURIComponent(name)}`); await p.waitForTimeout(250);
  if (name === "form") await p.locator("#form").click().catch(() => {});
  else if (name === "sign-in again") await p.locator("#in").click();
  else if (name === "window it opened") { const [w] = await Promise.all([p.waitForEvent("popup"), p.locator("#pop").click()]); await w.evaluate(() => navigator.sendBeacon("/x/", "1") && fetch("/x/", { method: "POST" }).catch(() => {})); await w.close(); }
  else await p.locator("#away").click();
  await p.waitForTimeout(400);
  const out = got.filter((g) => !g.startsWith("GET ")); if (out.length) bad++;
  console.log(out.length ? "OUT " : "ok  ", name, out.join(", "));
}
await p.goto("about:blank"); await browser.close(); server.close();
console.log(`live-look: ${bad} got out`);
process.exit(bad ? 1 : 0);
