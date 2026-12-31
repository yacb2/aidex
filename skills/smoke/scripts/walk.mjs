// walk.mjs: helpers for the walks of /aidex:smoke, on the Playwright that the project already has.
// Import it by absolute path from a script in the project's _tmp/. Recipes: references/03-bad-conditions.md.
import { createRequire } from "node:module";
import path from "node:path";

const READS = ["GET", "HEAD", "OPTIONS"];

/** Headless browser. `dir`: the folder whose node_modules holds @playwright/test or playwright. */
export async function start(dir, options = {}) {
  const require = createRequire(path.resolve(dir, "package.json"));
  let lib;
  try { lib = require("@playwright/test"); } catch { lib = require("playwright"); }
  const browser = await lib.chromium.launch(options);
  browser.phone = lib.devices["Pixel 7"];
  browser.desk = lib.devices["Desktop Chrome"];
  return browser;
}

/** A person: own context, signed in by `signIn(page)`, recording from the first moment. `guard(ctx)` and `clean(text)` are for look.mjs. */
export async function open(browser, { origin, signIn, phone = false, dark = false, notice = "[data-sonner-toast],[role=status],[role=alert]", context = {}, guard, clean = (text) => text }) {
  const size = phone ? { ...browser.phone, viewport: { width: 390, height: 844 } } : { viewport: { width: 1440, height: 900 } };
  const ctx = await browser.newContext({ baseURL: origin, colorScheme: dark ? "dark" : "light", ...size, ...context });
  if (guard) await guard(ctx);
  const page = await ctx.newPage();
  page.seen = []; page.writes = []; page.errs = [];
  await page.exposeFunction("__smokeSeen", (t) => { page.seen.push(clean(t)); });
  // Notices go before anybody reads them: keep each text once per element.
  await page.addInitScript((sel) => {
    const done = new WeakMap();
    setInterval(() => document.querySelectorAll(sel).forEach((e) => {
      const t = e.innerText?.replace(/\s+/g, " ").trim();
      if (t && done.get(e) !== t) { done.set(e, t); window.__smokeSeen(t); }
    }), 100);
  }, notice);
  page.on("console", (m) => { if (m.type() === "error") page.errs.push("console " + clean(m.text()).slice(0, 300)); });
  page.on("pageerror", (e) => page.errs.push("pageerror " + clean(String(e)).slice(0, 300)));
  page.on("response", (r) => { if (r.status() >= 400) page.errs.push(`${r.status()} ${r.request().method()} ${new URL(r.url()).pathname}`); });
  page.on("request", (r) => { if (!READS.includes(r.method())) page.writes.push(guard ? { method: r.method(), path: new URL(r.url()).pathname } : written(r)); });
  if (signIn) await signIn(page);
  return page;
}

function written(request) {
  let body;
  try { body = request.postDataJSON(); } catch { body = "(form or file)"; }
  return { method: request.method(), path: new URL(request.url()).pathname, body };
}

/** Go to an address and wait for what the person waits for: `ready` is a locator of that thing. */
export async function go(page, url, ready, timeout = 20000) {
  await page.goto(url, { waitUntil: "domcontentloaded" });
  await ready.waitFor({ timeout });
}

/** Press and wait for the write it causes: { status, body }. Fails when nothing is sent. */
export async function save(page, button, urlPart, timeout = 20000) {
  const answer = page.waitForResponse((r) => !READS.includes(r.request().method()) && r.url().includes(urlPart), { timeout });
  answer.catch(() => {}); // a click that fails is the error to report, not this wait
  await button.click();
  const r = await answer;
  return { status: r.status(), body: await r.json().catch(() => null) };
}

/** Evidence of a save, for the table: each typed field beside what was read of it; `walk-table.py check` compares them. */
export const pairs = (typed, read) => Object.keys(typed)
  .map((k) => `${k.replace(/[[\]\s]+|=>|->|→/g, " ").trim()} [${cell(typed[k])}] => [${read[k] === undefined ? "(not read)" : cell(read[k])}]`).join("; ");
// One line, no brackets, and two values that differ never look the same. For text, numbers and JSON, not for a Set or a Map.
const cell = (v) => {
  const plain = JSON.parse(JSON.stringify(v ?? "", (_, x) => (x && typeof x === "object" && !Array.isArray(x)
    ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, x[k]])) : x)));
  const text = JSON.stringify(plain);
  return (typeof plain === "string" ? text.slice(1, -1) : text).replaceAll("[", "\\u005b").replaceAll("]", "\\u005d");
};

/**
 * n clicks as fast as a hand gives them, 60 ms apart. With no time between them, or with `e.click()` in a loop, a button
 * that its framework disables at the first click still gets the rest, which no finger can do.
 */
export const clicks = (page, button, n = 3) => button.click({ clickCount: n, delay: 60 });

/** The server receives the first write to `glob` and the screen never hears back. Later ones go through. */
export async function loseAnswer(page, glob) {
  localOnly(page);
  let lost = false;
  await page.route(glob, async (route) => {
    if (lost || READS.includes(route.request().method())) return route.fallback();
    lost = true;
    await route.fetch();
    await route.abort("connectionreset");
  });
}

/** Every answer of `glob` comes `ms` late. */
export const slow = (page, glob, ms) =>
  page.route(glob, async (route) => { await new Promise((z) => setTimeout(z, ms)); await route.fallback(); });

/** Every request to `glob` gets a server error. */
export const failWith = (page, glob, status = 500) =>
  page.route(glob, (route) => route.fulfill({ status, contentType: "application/json", body: "{}" }));

/** The same request n times at once with this person's session, past the screen: [{ status, body }]. */
export async function atOnce(page, n, { method = "POST", url, data, headers = {} }) {
  localOnly(page);
  return Promise.all(Array.from({ length: n }, async () => {
    const r = await page.context().request.fetch(url, { method, data, headers });
    return { status: r.status(), body: await r.json().catch(() => null) };
  }));
}

/** These two send past the routes of the browser, so a page of look.mjs refuses them. */
function localOnly(page) {
  if (page.context().lookOnly) throw new Error("this page can only look: nothing is sent past the browser");
}

/** Open a record, press save untouched, return what would be written. Nothing reaches the server. */
export async function untouched(page, url, ready, button, wait = 10000) {
  const caught = [];
  const stop = (route) => {
    if (READS.includes(route.request().method())) return route.fallback();
    caught.push(written(route.request()));
    return route.abort();
  };
  await page.route("**/*", stop);
  try {
    await go(page, url, ready);
    await button.click();
    for (let t = 0; t < wait && !caught.length; t += 100) await page.waitForTimeout(100);
  } finally {
    await page.unroute("**/*", stop);
  }
  return caught;
}

/** What sticks out of the side of the screen, except inside something that scrolls sideways. */
export const offSide = (page) => page.evaluate(() => {
  const wide = innerWidth, out = [];
  const scrolls = (e) => {
    for (let p = e.parentElement; p && p !== document.documentElement; p = p.parentElement)
      if (/auto|scroll/.test(getComputedStyle(p).overflowX) && p.scrollWidth > p.clientWidth + 1) return true;
    return false;
  };
  for (const e of document.querySelectorAll("button,a,input,textarea,select,h1,h2,h3,h4,p,label,td,th,span,[role=combobox]")) {
    const r = e.getBoundingClientRect();
    if (!r.width || !r.height || e.closest("[aria-hidden=true],.sr-only")) continue;
    if ((r.right <= wide + 2 && r.left >= -2) || scrolls(e)) continue;
    const name = (e.innerText || e.getAttribute("aria-label") || e.id || "").trim().slice(0, 40);
    out.push(`${e.tagName} "${name}" ${Math.round(r.left)}..${Math.round(r.right)}`);
  }
  return { page: document.documentElement.scrollWidth - wide, out: [...new Set(out)] };
});
