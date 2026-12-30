// look.mjs: a person who can only look, for the pass on production after a release.
// Recipe and rules: references/07-after-a-release.md. The writes of the page are cut in the browser.
import { execFileSync } from "node:child_process";
import { open } from "./walk.mjs";

/** May this request leave? Reads, and the POST of the sign-in: `signInAt` holds exact paths, or whole addresses. */
export function mayLeave(method, url, origin, signInAt) {
  if (["GET", "HEAD", "OPTIONS"].includes(method)) return true;
  if (method !== "POST") return false;
  const u = new URL(url);
  return signInAt.some((a) => new URL(a, origin).href === u.origin + u.pathname);
}

/** The password, from the command that reads it (Keychain, 1Password). Never print what it returns. */
export function secret(command) {
  if (!Array.isArray(command)) throw new Error("the command of the password is a list: [program, argument, ...]");
  let out;
  try {
    out = execFileSync(command[0], command.slice(1), { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  } catch (e) {
    throw new Error(`the password could not be read: ${command[0]} ended with ${e.status ?? e.code}`);
  }
  out = out.replace(/\r?\n$/, "");
  if (!out) throw new Error(`the password is empty: ${command[0]}`);
  return out;
}

/**
 * A signed-in page that cannot write. `password`: the command for `secret`. `signIn(page, password)` fills the
 * real form and waits until it is in; afterwards the sign-in address is closed too. `page.cut` lists what was stopped.
 * What still gets out, and why the account itself must only read: references/07-after-a-release.md.
 */
export async function look(browser, { origin, signInAt, password, signIn, phone, context = {}, ...rest }) {
  const cut = [], word = secret(password);
  // As it is typed, in an address, in a form and in JSON. The longest first: one may hold another.
  const forms = [word, encodeURIComponent(word), new URLSearchParams({ p: word }).toString().slice(2), JSON.stringify(word).slice(1, -1)]
    .sort((a, b) => b.length - a.length);
  const clean = (text) => forms.reduce((t, f) => t.replaceAll(f, "(password)"), String(text));
  let signingIn = true;
  const guard = async (ctx) => {
    ctx.lookOnly = true;
    await ctx.route("**/*", (route) => {
      const r = route.request();
      if (mayLeave(r.method(), r.url(), origin, signingIn ? signInAt : [])) return route.continue();
      const u = new URL(r.url());
      cut.push(`${r.method()} ${u.origin === new URL(origin).origin ? "" : u.host}${u.pathname}`);
      return route.abort();
    });
    // Never connected to the server: the page waits, and nothing is sent.
    await ctx.routeWebSocket(/.*/, (ws) => { const u = new URL(ws.url()); cut.push(`SOCKET ${u.host}${u.pathname}`); });
    await ctx.addInitScript(insideThePage);
  };
  const enter = async (page) => {
    // A step that fails prints what it was typing.
    try { await signIn(page, word); } catch (e) { throw new Error(clean(e.message)); } finally { signingIn = false; }
  };
  const userAgent = `${(phone ? browser.phone : browser.desk).userAgent} smoke-look`;
  const page = await open(browser, { ...rest, origin, phone, guard, clean, signIn: enter, context: { userAgent, ...context, serviceWorkers: "block" } });
  page.cut = cut;
  return page;
}

/**
 * What a page sends while it is being left goes past the routes, and so does a shared worker. This runs before
 * the code of the page, so it hears first that the page is leaving, and from then on nothing is sent.
 */
function insideThePage() {
  let leaving = false;
  addEventListener("pagehide", () => { leaving = true; }, true);
  addEventListener("pageshow", () => { leaving = false; }, true);
  const send = window.fetch, sendOld = XMLHttpRequest.prototype.send;
  window.fetch = (what, options) => leaving ? new Promise(() => {})
    : send(what instanceof Request ? new Request(what, { keepalive: false }) : what, options && { ...options, keepalive: false });
  XMLHttpRequest.prototype.send = function (body) { if (!leaving) sendOld.call(this, body); };
  // A beacon becomes a plain request, so that the route cuts it and lists it.
  Navigator.prototype.sendBeacon = (url, body) => { window.fetch(url, { method: "POST", body }).catch(() => {}); return true; };
  delete window.fetchLater;
  delete window.SharedWorker;
}
