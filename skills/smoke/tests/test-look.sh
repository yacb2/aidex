#!/usr/bin/env bash
# test-look.sh: what a look at production may send, and that the password is never told. A pretended browser:
# what only a real one decides (requests sent while a page is left) is in live-look.mjs, run by hand.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
command -v node >/dev/null || { echo "test-look: node is missing"; exit 1; }
node --input-type=module - "$HERE/../scripts" <<'PAGE_END_JS'
import { pathToFileURL } from "node:url";
const at = (f) => import(pathToFileURL(`${process.argv[2]}/${f}`).href);
const { mayLeave, secret, look } = await at("look.mjs");
const { atOnce, loseAnswer, open } = await at("walk.mjs");
let fails = 0;
const is = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) fails++; console.log(ok ? "ok  " : "FAIL", name, ok ? "" : `got ${JSON.stringify(got)}`); };
const O = "https://app.example.com", IN = ["/api/login/", "https://auth.example.com/token"];
const may = (m, u, a = IN) => mayLeave(m, u, O, a);
is("a read", may("GET", O + "/api/invoices/?page=2"), true);
is("a read of another host", may("GET", "https://cdn.example.net/a.js"), true);
is("the sign-in", may("POST", O + "/api/login/"), true);
is("the sign-in with a query", may("POST", O + "/api/login/?next=/"), true);
is("the sign-in of another host, whole address", may("POST", "https://auth.example.com/token"), true);
is("another write", may("POST", O + "/api/invoices/"), false);
is("a path that starts like the sign-in", may("POST", O + "/api/login/reset/"), false);
is("a path without its last slash", may("POST", O + "/api/login"), false);
is("the sign-in path on another host", may("POST", "https://evil.example.com/api/login/"), false);
is("the sign-in path on another port", may("POST", "https://app.example.com:8443/api/login/"), false);
is("the sign-in inside the query", may("POST", O + "/api/x/?u=/api/login/"), false);
for (const m of ["PUT", "PATCH", "DELETE", "post", "TRACE", ""]) is(`method "${m}" on the sign-in`, may(m, O + "/api/login/"), false);
is("nothing allowed", may("POST", O + "/api/login/", []), false);
is("a read written in lower case is not a read", may("get", O + "/"), false);

const says = (cmd) => { try { secret(cmd); return "no error"; } catch (e) { return e.message + (e.stderr ?? "") + JSON.stringify(e); } };
is("a secret loses only its last line end", secret(["printf", " a b \n"]), " a b ");
is("an empty secret is refused", /is empty: true/.test(says(["true"])), true);
is("a failed command does not tell its output", says(["sh", "-c", "echo hunter2; echo hunter2 >&2; exit 3"]), "the password could not be read: sh ended with 3{}");
is("a missing command is refused", /could not be read: no-such-command-here/.test(says(["no-such-command-here"])), true);
is("a command given as one text is refused", /is a list/.test(says("security find")), true);

// A pretended browser: it keeps the handlers, so that a request can be put through them.
function pretend() {
  const on = {}, ctx = {
    route: async (g, h) => { ctx.guard = h; }, routeWebSocket: async (g, h) => { ctx.socket = h; }, addInitScript: async (f) => { ctx.init = f; },
    newPage: async () => ({ exposeFunction: async (n, f) => { on.notice = f; }, addInitScript: async () => {}, on: (e, f) => { on[e] = f; }, context: () => ctx, route: async () => {}, setDefaultTimeout() {} }),
  };
  const send = async (method, url) => {
    let done; const request = () => ({ method: () => method, url: () => url, postDataJSON: () => ({ p: "hunter2" }) });
    on.request?.(request());
    await ctx.guard({ request, continue: async () => { done = "left"; }, abort: async () => { done = "cut"; } });
    return done;
  };
  return { ctx, on, send, browser: { phone: { userAgent: "Phone" }, desk: { userAgent: "Desk" }, newContext: async (o) => { ctx.options = o; return ctx; } } };
}
const base = { origin: O, signInAt: ["/api/login/"], password: ["printf", "hun\"ter 2"] };
const w = pretend(); let during, given;
const p = await look(w.browser, { ...base, guard: undefined, context: { serviceWorkers: "allow", locale: "es" }, signIn: async (page, word) => {
  given = word; during = await w.send("POST", O + "/api/login/");
  w.on.console({ type: () => "error", text: () => `bad ${word} and ${encodeURIComponent(word)}` }); w.on.notice(`no ${word}`);
  is("a request past the browser is refused during the sign-in too", await atOnce(page, 1, { url: "/" }).catch((e) => /can only look/.test(e.message)), true);
} });
is("the form gets the password", given, 'hun"ter 2');
is("the sign-in leaves during the sign-in", during, "left");
is("the sign-in address is closed afterwards", await w.send("POST", O + "/api/login/"), "cut");
is("a read leaves", await w.send("GET", O + "/api/x/"), "left");
is("a write is cut", await w.send("DELETE", O + "/api/x/1/"), "cut");
is("a write to another host is cut and named with it", (await w.send("POST", "https://errors.example.net/api/1/"), p.cut.at(-1)), "POST errors.example.net/api/1/");
w.ctx.socket({ url: () => "wss://app.example.com/ws?token=hunger" });
is("a socket is not connected and is listed", p.cut.at(-1), "SOCKET app.example.com/ws");
const told = (text) => { w.on.console({ type: () => "error", text: () => text }); return p.errs.at(-1); };
is("a late message, as typed", told('late hun"ter 2.'), "console late (password).");
is("in an address", told("late ?p=hun%22ter%202."), "console late ?p=(password).");
is("in a form", told("late p=hun%22ter+2."), "console late p=(password).");
is("in JSON", told('late {"p":"hun\\"ter 2"}'), 'console late {"p":"(password)"}');
is("cut at its edge", /hun/.test(told("x".repeat(294) + 'hun"ter 2')), false);
w.on.pageerror(new Error('bad hun"ter 2')); is("an error of the page", p.errs.at(-1), "pageerror Error: bad (password)");
is("what was cut", p.cut.slice(0, 2), ["POST /api/login/", "DELETE /api/x/1/"]);
is("a notice", p.seen, ["no (password)"]);
is("no list holds the password", /hun|ter 2/.test(JSON.stringify([p.errs, p.seen, p.writes, p.cut])), false);
is("service workers stay blocked, other options stay", [w.ctx.options.serviceWorkers, w.ctx.options.locale], ["block", "es"]);
is("its requests can be told apart", w.ctx.options.userAgent, "Desk smoke-look");
const only = (e) => /can only look/.test(e.message);
is("past the browser is refused", [await atOnce(p, 1, { url: "/" }).catch(only), await loseAnswer(p, "**").catch(only)], [true, true]);
is("and from a window it opened", await atOnce(await w.ctx.newPage(), 1, { url: "/" }).catch(only), true);
const f = pretend();
const text = await look(f.browser, { ...base, phone: true, signIn: async (page, word) => { throw new Error(`fill ${word} at ?p=${encodeURIComponent(word)}`); } }).catch((e) => e.message + e.stack + (e.cause ?? ""));
is("a sign-in that fails does not tell the password", [/hun/.test(text), text.includes("fill (password) at ?p=(password)")], [false, true]);
is("the phone keeps its name", f.ctx.options.userAgent, "Phone smoke-look");
const l = pretend(); const lp = await open(l.browser, { origin: O });
l.on.request({ method: () => "POST", url: () => O + "/api/x/", postDataJSON: () => ({ a: 1 }) });
is("a local walk still keeps what it sent", lp.writes, [{ method: "POST", path: "/api/x/", body: { a: 1 } }]);

// The part that runs inside the page.
let beacon = 0; const sent = [];
class Navigator { sendBeacon() { beacon++; } }
const heard = {}, old = [];
class XMLHttpRequest { send(b) { old.push(b); } }
Object.assign(globalThis, { window: globalThis, Navigator, XMLHttpRequest, addEventListener: (n, f) => { heard[n] = f; }, fetchLater: () => {}, SharedWorker: class {}, fetch: async (u, o) => sent.push(u instanceof Request ? { method: u.method, keepalive: u.keepalive } : o) });
Object.defineProperty(globalThis, "navigator", { value: new Navigator(), configurable: true });
w.ctx.init();
is("a beacon is a request that dies with its page", [navigator.sendBeacon("/x", "1"), beacon, sent.pop()], [true, 0, { method: "POST", body: "1", keepalive: false }]);
await fetch("/x", { method: "POST", keepalive: true });
is("so is any request", sent.pop(), { method: "POST", keepalive: false });
await fetch(new Request("https://a.example/x", { method: "POST", keepalive: true }));
is("also one made before", sent.pop(), { method: "POST", keepalive: false });
new XMLHttpRequest().send("a"); heard.pagehide();
new XMLHttpRequest().send("b"); fetch("/x", { method: "POST" }); navigator.sendBeacon("/x");
is("a page that is leaving sends nothing", [old, sent], [["a"], []]);
heard.pageshow(); await fetch("/x"); is("a page that comes back does", sent.length, 1);
is("no shared workers and no later requests", [typeof SharedWorker, typeof fetchLater], ["undefined", "undefined"]);
console.log(`test-look: ${fails} failed`);
process.exit(fails ? 1 : 0);
PAGE_END_JS
