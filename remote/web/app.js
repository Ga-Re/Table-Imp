// Table Imp remote — web app for the GM's tablet (role "gm") and player phones (roles "party" / "player").
// Served by the desktop app on the local network (remote/remote.gd). No external resources, no build step.
// Pairing: the QR code opens  http://<mac>:<port>/#k=<token>; the token moves to localStorage and the
// address bar loses it. Live updates: one WebSocket (/ws), state snapshots pushed by the app.
// remotegap (wave 8): the app serves this file inlined into index.html, and boot data, strings and images travel
// over the WebSocket — a page load opens at most two connections (page + WebSocket). Style attributes are set
// through CSSOM (el.style.cssText): the page's CSP allows no inline style attributes.
"use strict";

const S = {
  token: "", role: "", characterId: "", strings: {}, icons: {}, lang: "en",
  state: null, ws: null, wsOk: false, retry: 0, retryTimer: 0, seq: 0, pending: {},
  tab: "", open: {}, hpStep: 5, mapTool: "reveal", radius: 3, dice: { mode: "", hidden: true, pub: true, results: [] },
  logKind: "note", logGm: false, media: {}, lastHandoutRev: "", fatal: "", deferRender: false, offline: false,
  mediaSeq: 0, mediaWait: {},
};
const ICON = (document.querySelector('link[rel="icon"]') || {}).href || "";   // the inlined data: URI
const app = document.getElementById("app");

// ------------------------------------------------------------------ helpers
function t(key) { const v = S.strings[key]; return v === undefined || v === "" ? key.replace(/##.*$/, "") : v; }
function tf(key, ...args) { let s = t(key); for (const a of args) s = s.replace(/%[ds]/, String(a)); return s; }
function h(tag, attrs, ...kids) {
  const el = document.createElement(tag);
  if (attrs) for (const k in attrs) {
    const v = attrs[k];
    if (v === undefined || v === null || v === false) continue;
    if (k === "class") el.className = v;
    else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
    else if (k === "html") el.innerHTML = v;
    else if (k === "style") el.style.cssText = v;
    else el.setAttribute(k, v === true ? "" : v);
  }
  for (const c of kids.flat(4)) { if (c === null || c === undefined || c === false) continue; el.append(c instanceof Node ? c : document.createTextNode(String(c))); }
  return el;
}
function icon(name) { const span = document.createElement("span"); span.style.display = "inline-flex"; span.innerHTML = S.icons[name] || ""; return span; }
function btn(label, onclick, cls, ic) { return h("button", { class: "btn " + (cls || ""), onclick, type: "button" }, ic ? icon(ic) : null, label); }
function sw(on, onchange) {
  return h("label", { class: "switch" }, h("input", { type: "checkbox", checked: on, onchange: (e) => onchange(e.target.checked) }), h("span"));
}
// Light or dark: every device chooses for itself ("system" follows the phone); the design of the desktop app does not count.
const darkPhone = window.matchMedia("(prefers-color-scheme: dark)");
const MODE = { pick: "system", open: false };
try { MODE.pick = localStorage.getItem("dmc_mode") || "system"; } catch (e) { /* private window: not remembered */ }
function applyMode() {
  const m = MODE.pick === "light" || MODE.pick === "dark" ? MODE.pick : darkPhone.matches ? "dark" : "light";
  document.documentElement.dataset.mode = m;
  const bar = document.querySelector('meta[name="theme-color"]');
  if (bar) bar.content = m === "light" ? "#ffffff" : "#1a1c22";
}
applyMode();
darkPhone.addEventListener("change", () => { applyMode(); renderTop(); });
function chooseMode(m) {
  MODE.pick = m;
  try { localStorage.setItem("dmc_mode", m); } catch (e) { /* private window */ }
  applyMode();
  render();
}
function modeBar() {
  return h("div", { class: "modebar" }, h("span", null, t("Appearance##remote")),
    h("div", { class: "seg" }, [["light", "Light##mode"], ["dark", "Dark##mode"], ["system", "System##mode"]].map(([id, label]) =>
      h("button", { type: "button", class: MODE.pick === id ? "sel" : "", "aria-pressed": MODE.pick === id ? "true" : "false", onclick: () => chooseMode(id) }, t(label)))));
}
let toastTimer = 0;
function toast(text, err) {
  document.querySelectorAll(".toast").forEach((e) => e.remove());
  const el = h("div", { class: "toast" + (err ? " err" : "") }, text);
  document.body.append(el);
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.remove(), 2600);
}
function fold(open, content) { return h("div", { class: "fold" + (open ? " open" : "") }, h("div", null, content)); }
// Hit point bars glide: the page is built anew on every change, so a bar starts where the one before it stood; what was
// lost stays bright for a moment. Conditions that are new pop up (fresh).
const barSeen = {}; const condSeen = {};
const BAR_MS = 450;
function barNow(b) { const k = Math.min(1, (Date.now() - b.at) / BAR_MS); return b.from + (b.to - b.from) * (1 - Math.pow(1 - k, 3)); }
function hpBar(id, hp, max) {
  const p = pct(hp, max);
  let b = barSeen[id];
  if (!b) b = barSeen[id] = { from: p, to: p, at: 0 };
  else if (b.to !== p) b = barSeen[id] = { from: barNow(b), to: p, at: Date.now() };
  const start = barNow(b);
  const fill = h("i", { class: p <= 25 ? "low" : p <= 50 ? "mid" : "", style: "width:" + start + "%" });
  const lost = b.to < b.from && Date.now() - b.at < 900 ? h("s", { style: "width:" + b.from + "%" }) : null;
  if (start !== p || lost) requestAnimationFrame(() => requestAnimationFrame(() => { fill.style.width = p + "%"; if (lost) lost.style.width = p + "%"; }));
  return h("div", { class: "hpbar" }, lost, fill);
}
function fresh(id, keys) {
  const was = condSeen[id]; condSeen[id] = keys;
  return (k) => !!was && !was.includes(k);
}
function pct(a, b) { return b > 0 ? Math.max(0, Math.min(100, Math.round(a * 100 / b))) : 0; }
function mod(score) { const m = Math.floor((score - 10) / 2); return (m >= 0 ? "+" : "") + m; }

// ------------------------------------------------------------------ pairing proof (remotegap-fix)
// The pairing code never travels over the network: the app sends a fresh random challenge, the page answers with
// HMAC-SHA-256(code, "dmc-remote-auth:" + challenge). Someone who can read the home network's traffic therefore cannot
// learn a code (the GM code would give full control).
// SHA-256 + HMAC-SHA-256 (FIPS 180-4 / RFC 2104), small and dependency-free: crypto.subtle exists only in secure
// contexts (https / localhost) and the remote is served over plain http in the home network.
const SHA_K = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2]);
function sha256(bytes) {
  const n = bytes.length; const total = ((n + 9 + 63) >> 6) << 6;
  const m = new Uint8Array(total); m.set(bytes); m[n] = 0x80;
  const dv = new DataView(m.buffer); dv.setUint32(total - 4, n * 8); dv.setUint32(total - 8, Math.floor(n / 0x20000000));
  const H = new Uint32Array([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  const W = new Uint32Array(64);
  const rotr = (x, r) => (x >>> r) | (x << (32 - r));
  for (let o = 0; o < total; o += 64) {
    for (let i = 0; i < 16; i++) W[i] = dv.getUint32(o + i * 4);
    for (let i = 16; i < 64; i++) {
      const s0 = rotr(W[i - 15], 7) ^ rotr(W[i - 15], 18) ^ (W[i - 15] >>> 3);
      const s1 = rotr(W[i - 2], 17) ^ rotr(W[i - 2], 19) ^ (W[i - 2] >>> 10);
      W[i] = (W[i - 16] + s0 + W[i - 7] + s1) | 0;
    }
    let [a, b, c, d, e, f, g, hh] = H;
    for (let i = 0; i < 64; i++) {
      const t1 = (hh + (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) + ((e & f) ^ (~e & g)) + SHA_K[i] + W[i]) | 0;
      const t2 = ((rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) | 0;
      hh = g; g = f; f = e; e = (d + t1) | 0; d = c; c = b; b = a; a = (t1 + t2) | 0;
    }
    H[0] += a; H[1] += b; H[2] += c; H[3] += d; H[4] += e; H[5] += f; H[6] += g; H[7] += hh;
  }
  const out = new Uint8Array(32); const ov = new DataView(out.buffer);
  for (let i = 0; i < 8; i++) ov.setUint32(i * 4, H[i]);
  return out;
}
function hmacHex(keyText, msgText) {
  const enc = new TextEncoder(); let key = enc.encode(keyText);
  if (key.length > 64) key = sha256(key);
  const ip = new Uint8Array(64); const op = new Uint8Array(64);
  for (let i = 0; i < 64; i++) { const k = i < key.length ? key[i] : 0; ip[i] = k ^ 0x36; op[i] = k ^ 0x5c; }
  const msg = enc.encode(msgText); const inner = new Uint8Array(64 + msg.length); inner.set(ip); inner.set(msg, 64);
  const ih = sha256(inner); const outer = new Uint8Array(96); outer.set(op); outer.set(ih, 64);
  return Array.from(sha256(outer), (x) => x.toString(16).padStart(2, "0")).join("");
}

// ------------------------------------------------------------------ token + boot
function readToken() {
  const m = location.hash.match(/[#&]k=([A-Za-z0-9_-]{16,64})/);
  const tab = location.hash.match(/[#&]t=([a-z]{2,10})/);
  if (tab) S.tab = tab[1];
  if (m) {
    localStorage.setItem("dmc_token", m[1]);
    history.replaceState(null, "", location.pathname);
    return m[1];
  }
  return localStorage.getItem("dmc_token") || "";
}

function boot() {
  S.token = readToken();
  if (!S.token) { S.fatal = "nolink"; render(); return; }
  S.fatal = "";
  render();
  connect();
}

// "hello" carries what /api/boot used to deliver (role, strings, icons, language, party).
function applyHello(m) {
  S.role = m.role; S.strings = m.strings || S.strings; S.icons = m.icons || S.icons; S.lang = m.lang || S.lang;
  document.documentElement.lang = S.lang;
  if (m.role === "party") S.characterId = m.character_id || localStorage.getItem("dmc_char") || "";
  else S.characterId = m.character_id || "";
  S.tab = S.tab || (S.role === "gm" ? "init" : "char");
}

// ------------------------------------------------------------------ WebSocket
// No answer will come any more: everything that waits for one is told, so nothing stays on "Loading …".
function dropWaiting() {
  const media = S.mediaWait; const cmds = S.pending;
  S.mediaWait = {}; S.pending = {};
  for (const id in media) media[id](null);
  let lost = false;
  for (const id in cmds) { clearTimeout(cmds[id].timer); if (cmds[id].lost) cmds[id].lost(); else lost = true; }
  if (lost) toast(t("Not connected."), true);
}
function connect() {
  clearTimeout(S.retryTimer);
  dropWaiting();   // the old socket's onclose no longer counts once S.ws is another one
  if (S.ws) { try { S.ws.close(); } catch (e) { /* ignore */ } }
  const ws = new WebSocket((location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/ws");
  ws.binaryType = "arraybuffer";
  S.ws = ws;
  ws.onopen = () => { ws.send('{"type":"challenge"}'); };   // remotegap-fix: proof instead of the code itself
  ws.onmessage = (ev) => {
    if (ev.data instanceof ArrayBuffer) { onMedia(ev.data); return; }
    let m; try { m = JSON.parse(ev.data); } catch (e) { return; }
    onMessage(m);
  };
  ws.onclose = (ev) => {
    if (S.ws !== ws) return;
    S.wsOk = false;
    dropWaiting();
    if (ev.code === 4001 || ev.code === 4003) { localStorage.removeItem("dmc_token"); S.fatal = "invalid"; render(); return; }
    if (!S.everOk && !S.offline) { S.offline = true; render(); } else renderTop();
    S.retry = Math.min(S.retry + 1, 6);
    // jitter: after a restart of the app every device reconnects — spread them so they do not arrive at once
    const base = [500, 1000, 2000, 3000, 5000, 8000, 10000][S.retry];
    S.retryTimer = setTimeout(connect, Math.round(base * (0.6 + Math.random() * 0.8)));
  };
  ws.onerror = () => { /* onclose follows */ };
}
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible" && S.token && !S.fatal && (!S.ws || S.ws.readyState > 1)) { S.retry = 0; connect(); }
});
setInterval(() => { if (S.ws && S.ws.readyState === 1) S.ws.send('{"type":"ping"}'); }, 25000);

function onMessage(m) {
  switch (m.type) {
    case "challenge": {
      if (!S.ws || S.ws.readyState !== 1 || typeof m.nonce !== "string") break;
      const pickId = S.role === "party" || !S.role ? (localStorage.getItem("dmc_char") || "") : "";
      S.ws.send(JSON.stringify({ type: "auth", proof: hmacHex(S.token, "dmc-remote-auth:" + m.nonce), character: S.characterId || pickId }));
      break;
    }
    case "hello":
      applyHello(m);
      S.wsOk = true; S.everOk = true; S.retry = 0; S.offline = false; S.fatal = "";
      render();
      break;
    case "state": {
      const first = !S.state;
      S.state = m.state; S.wsOk = true;
      handoutNotice(first);
      render();
      break;
    }
    case "ack": {
      const p = S.pending[m.id]; delete S.pending[m.id];
      if (p) { clearTimeout(p.timer); p.cb(m); }
      else if (!m.ok) toast(t("That did not work.") + (m.error ? " (" + m.error + ")" : ""), true);
      break;
    }
    case "strings":
      if (m.strings) { S.strings = m.strings; S.lang = m.lang || S.lang; document.documentElement.lang = S.lang; render(); }
      break;
    case "media": { const cb = S.mediaWait[m.id]; delete S.mediaWait[m.id]; if (cb) cb(m.status === 429 ? 429 : ""); break; }
    case "revoked": localStorage.removeItem("dmc_token"); S.fatal = "invalid"; render(); break;
    case "auth_failed": localStorage.removeItem("dmc_token"); S.fatal = "invalid"; render(); break;
    case "error": if (m.error === "rate") toast(t("Slow down a little."), true); break;
  }
}

// cb(answer) runs once when the app answers. lost() is for content the page loads by itself: it runs instead of cb when no
// answer will come (not connected, connection dropped, no answer within 10 s, e.g. a command over the rate limit) and must
// not render – the next state message does. After the 10 s the page is drawn again here, so the content is asked for again.
function send(cmd, args, cb, lost) {
  if (!S.ws || S.ws.readyState !== 1) { if (lost) lost(); else toast(t("Not connected."), true); return; }
  const id = ++S.seq;
  if (cb) S.pending[id] = { cb, lost, timer: setTimeout(() => { delete S.pending[id]; if (lost) { lost(); render(); } }, 10000) };
  S.ws.send(JSON.stringify({ type: "cmd", id, cmd, args: args || {} }));
}

// ------------------------------------------------------------------ media (over the WebSocket → blob URLs)
// Request {type:"media", id, path}; answer = one binary message [u32 id][u8 mime length][mime][bytes] or
// {type:"media", id, ok:false}. Resolves a blob URL, "" (not available) or null (not connected / timed out).
// remotegap-fix: the app queues requests beyond 6 per socket; a 429 (only when a socket floods past that queue) is
// asked again after a short pause instead of being taken as "no image".
function wsMedia(path, tries) {
  tries = tries || 0;
  return new Promise((resolve) => {
    if (!S.ws || S.ws.readyState !== 1) { resolve(null); return; }
    const id = ++S.mediaSeq;
    const timer = setTimeout(() => { if (S.mediaWait[id]) { delete S.mediaWait[id]; resolve(null); } }, 30000);
    S.mediaWait[id] = (url) => {
      clearTimeout(timer);
      if (url === 429) {
        if (tries >= 5) { resolve(null); return; }
        setTimeout(() => wsMedia(path, tries + 1).then(resolve), 600 + tries * 400);
        return;
      }
      resolve(url);
    };
    S.ws.send(JSON.stringify({ type: "media", id, path }));
  });
}
function onMedia(buf) {
  if (buf.byteLength < 5) return;
  const dv = new DataView(buf);
  const id = dv.getUint32(0); const ml = dv.getUint8(4);
  const mime = new TextDecoder().decode(new Uint8Array(buf, 5, ml));
  const cb = S.mediaWait[id]; delete S.mediaWait[id];
  if (cb) cb(URL.createObjectURL(new Blob([new Uint8Array(buf, 5 + ml)], { type: mime })));
}
// remotegap-fix: only a real image is cached. A refused or failed answer ("" / null) is NOT remembered for the path,
// so the next render asks again (a handout request that crossed a blackout toggle, a busy moment) — at most every
// MEDIA_RETRY_MS per key, so a missing image does not cause a request per state push.
const MEDIA_RETRY_MS = 3000;
// Pictures stay until 120 are there; then the ones not used for a minute go, the longest unused first (S.media keeps
// the order: a picture that is used moves to the end).
const MEDIA_KEEP = 120, MEDIA_IDLE_MS = 60000;
function mediaUsed(key) {
  const m = S.media[key];
  delete S.media[key]; S.media[key] = m; m.used = Date.now();
}
function mediaTrim() {
  let over = Object.keys(S.media).length - MEDIA_KEEP;
  for (const key of Object.keys(S.media)) {
    const m = S.media[key];
    if (over <= 0 || Date.now() - (m.used || 0) < MEDIA_IDLE_MS) return;
    if (m.loading) continue;
    if (m.url) URL.revokeObjectURL(m.url);
    delete S.media[key]; over--;
  }
}
// An element rendered while its image is still loading shares the pending request (one request per key and path).
function media(key, path) {
  const cur = S.media[key];
  if (cur) mediaUsed(key);
  if (cur && cur.path === path && cur.url) return Promise.resolve(cur.url);
  if (cur && cur.loading === path && cur.wait) return cur.wait;
  if (cur && cur.failed === path && Date.now() - cur.failedAt < MEDIA_RETRY_MS) return Promise.resolve("");
  const wait = wsMedia(path).then((url) => {
    const now = S.media[key] || {};
    if (!url) {
      S.media[key] = { path: now.path || "", url: now.url || "", loading: "", failed: path, failedAt: Date.now() }; mediaUsed(key);
      return url;
    }
    if (now.url && now.url !== url) URL.revokeObjectURL(now.url);
    S.media[key] = { path, url, loading: "" };
    mediaUsed(key); mediaTrim();
    return url;
  });
  S.media[key] = { path: cur ? cur.path : "", url: cur ? cur.url : "", loading: path, wait };
  mediaUsed(key);
  return wait;
}
function mediaImg(key, path, el, asBg) {
  const cur = S.media[key];
  const apply = (url) => { if (!url) return; if (asBg) { el.style.backgroundImage = "url(" + url + ")"; el.textContent = ""; } else el.src = url; };
  if (cur && cur.path === path && cur.url) { mediaUsed(key); apply(cur.url); return; }
  media(key, path).then(apply);
}

// ------------------------------------------------------------------ render
function render() {
  const ae = document.activeElement;
  if (ae && app.contains(ae) && (ae.tagName === "TEXTAREA" || (ae.tagName === "INPUT" && ae.type !== "range" && ae.type !== "checkbox")) || S.dragging) {
    S.deferRender = true; return;
  }
  S.deferRender = false;
  if (S.fatal || (S.offline && !S.state)) { renderFatal(); return; }
  if (!S.state) { app.replaceChildren(h("div", { class: "splash" }, h("img", { src: ICON, width: 56, height: 56, alt: "" }), h("div", null, S.role ? t("Connecting …") : "Table Imp"))); return; }
  const scroll = document.querySelector(".main") ? document.querySelector(".main").scrollTop : 0;
  const tabs = S.role === "gm"
    ? [["init", "Initiative", "swords"], ["map", "Map", "map"], ["sound", "Sound", "music"], ["scene", "Scene", "film"], ["dice", "Dice", "dices"], ["log", "Log", "notebook-pen"]]
    : [["char", "Character", "user"], ["handout", "Handout", "scroll"], ["init", "Initiative", "swords"], ["dice", "Dice", "dices"]]
      .concat(S.state.atlas && S.state.atlas.maps.length ? [["atlas", "World map", "globe"]] : [])
      .concat(S.state.wiki && S.state.wiki.on ? [["wiki", "What we know", "book-open"]] : []);
  if (S.tab === "atlas" && !tabs.some((x) => x[0] === "atlas")) S.tab = "char";   // the GM took the map back
  if (S.tab === "wiki" && !tabs.some((x) => x[0] === "wiki")) S.tab = "char";     // "What we know" switched off
  const needPick = S.role === "party" && !(S.state.character && S.state.character.id);
  const main = h("main", { class: "main" }, h("div", { class: "page" }, needPick ? viewPick() : viewFor(S.tab)));
  const shell = h("div", { class: "shell" },
    topBar(),
    MODE.open ? modeBar() : null,
    needPick ? null : h("nav", { class: "tabs" }, tabs.map(([id, label, ic]) =>
      h("button", { class: S.tab === id ? "sel" : "", type: "button", onclick: () => { S.tab = id; render(); document.querySelector(".main").scrollTop = 0; } }, icon(ic), t(label)))),
    main);
  app.replaceChildren(shell);
  main.scrollTop = scroll;
}
document.addEventListener("focusout", () => setTimeout(() => { if (S.deferRender) render(); }, 50));
document.addEventListener("pointerup", () => { if (S.dragging) { S.dragging = false; if (S.deferRender) setTimeout(render, 30); } });

function topBar() {
  const st = S.state || {};
  let title = "Table Imp";
  let sub = "";
  if (S.role === "gm") { title = st.running && st.scene ? st.scene.title : t("No scene running"); sub = st.campaign || ""; }
  else { title = st.character && st.character.name ? st.character.name : "Table Imp"; sub = [st.title || st.campaign || "", st.date || ""].filter(Boolean).join(" · "); }
  const waiting = S.everOk ? t("Reconnecting …") : t("Connecting …");
  return h("header", { class: "top" },
    h("span", { class: "dot " + (S.wsOk ? "on" : "wait"), title: S.wsOk ? t("Connected") : waiting }),
    h("div", { class: "title" }, title, sub ? h("div", { class: "sub ell" }, sub) : null),
    S.wsOk ? null : h("span", { class: "small muted" }, waiting),
    h("button", { type: "button", class: "mode" + (MODE.open ? " sel" : ""), title: t("Appearance##remote"), "aria-label": t("Appearance##remote"), "aria-expanded": MODE.open ? "true" : "false",
      onclick: () => { MODE.open = !MODE.open; render(); } }, icon(document.documentElement.dataset.mode === "light" ? "sun" : "moon")));
}
function renderTop() { const top = document.querySelector(".top"); if (top) top.replaceWith(topBar()); }

function renderFatal() {
  const msg = {
    nolink: [t("Scan the QR code"), t("Open the remote by scanning the QR code in Table Imp (Play → TV → Remote & player devices).")],
    invalid: [t("This link is no longer valid"), t("Ask the GM for a new QR code.")],
    offline: [t("Table Imp is not reachable"), t("Is the remote switched on and is this device in the same Wi-Fi? Retrying …")],
  }[S.fatal || (S.offline ? "offline" : "")] || ["", ""];
  app.replaceChildren(h("div", { class: "splash" }, h("img", { src: ICON, width: 56, height: 56, alt: "" }),
    h("div", { class: "empty" }, h("b", null, msg[0]), msg[1])));
}

function viewFor(tab) {
  if (S.role === "gm") {
    switch (tab) {
      case "map": return gmMap();
      case "sound": return gmSound();
      case "scene": return gmScene();
      case "dice": return diceView(true);
      case "log": return gmLog();
      default: return gmInit();
    }
  }
  switch (tab) {
    case "handout": return playerHandout();
    case "init": return playerInit();
    case "dice": return diceView(false);
    case "atlas": return playerAtlas();
    case "wiki": return playerWiki();
    default: return playerChar();
  }
}

function notRunning() { return h("div", { class: "empty" }, h("b", null, t("No scene is running")), t("Start a scene in Table Imp – it appears here at once.")); }

// ================================================================== GM: initiative
function gmInit() {
  const st = S.state; const ini = st.initiative;
  const out = [];
  out.push(h("div", { class: "row wrap" },
    h("div", { class: "grow" }, h("b", null, ini.in_combat ? tf("Round %d", ini.round) : t("Combat not started"))),
    btn("", () => send("init.prev"), "icon", "skip-back"),
    btn(ini.in_combat ? t("Next turn") : t("Start combat"), () => send("init.next"), "primary", ini.in_combat ? "skip-forward" : "swords"),
    ini.in_combat ? btn(t("End##combat"), () => send("init.end"), "sm", "circle-stop") : null));
  out.push(h("div", { class: "row", style: "margin:12px 0" }, h("span", { class: "muted small" }, t("HP step")),
    h("div", { class: "seg" }, [1, 5, 10].map((n) => h("button", { type: "button", class: S.hpStep === n ? "sel" : "", onclick: () => { S.hpStep = n; render(); } }, String(n))))));
  if (!ini.combatants.length) {
    out.push(h("div", { class: "empty" }, h("b", null, t("The initiative list is empty")), t("Add the party or an encounter in Table Imp.")));
    return out;
  }
  for (const c of ini.combatants) {
    const open = !!S.open[c.id];
    const labels = c.cond_labels || c.conditions.map((k) => condLabel(k));
    const condText = labels.concat(c.concentration && !c.conditions.includes("Concentration") ? [condLabel("Concentration")] : []).join(", ");
    const foldEl = fold(open, h("div", { class: "chips condrow" }, st.conditions.map((cd) => {
      const on = c.cond_on ? c.cond_on.includes(cd.key) : (cd.key === "Concentration" ? c.concentration : c.conditions.includes(cd.key));
      return h("button", { type: "button", class: "chip" + (on ? " sel" : ""), onclick: () => send("init.cond", { id: c.id, cond: cd.key }) }, cd.label);
    })));
    out.push(h("div", { class: "card combatant" + (c.current ? " cur" : "") + (c.dead ? " dead" : "") },
      h("div", { class: "row" },
        h("div", { class: "init" }, String(Math.round(c.init))),
        h("div", { class: "grow" },
          h("div", { class: "row" }, h("span", { class: "name ell " + c.kind }, c.name), c.hidden ? h("span", { class: "badge warn" }, t("hidden##combatant")) : null),
          h("div", { class: "small muted ell" }, (c.ac ? t("AC") + " " + c.ac + " · " : "") + (c.hp_max ? c.hp + "/" + c.hp_max + (c.hp_temp ? " (+" + c.hp_temp + ")" : "") + " " + t("HP") : "") + (condText ? " · " + condText : ""))),
        btn("", () => send("init.hp", { id: c.id, delta: -S.hpStep }), "icon", "minus"),
        btn("", () => send("init.hp", { id: c.id, delta: S.hpStep }), "icon", "plus")),
      c.hp_max ? hpBar("i:" + c.id, c.hp, c.hp_max) : null,
      c.death && c.death.state ? h("div", { class: "row wrap small", style: "margin:2px 0 4px" }, h("span", { class: "muted" }, t("Death saves")),
        pips(c.death.success, "ok", true), pips(c.death.fail, "bad", true), deathBadge(c.death)) : null,
      h("button", { type: "button", class: "chip", style: "margin-top:4px", onclick: (e) => {
        S.open[c.id] = !S.open[c.id];
        foldEl.classList.toggle("open", S.open[c.id]);
        e.currentTarget.classList.toggle("sel", S.open[c.id]);
      } }, t("Conditions")),
      foldEl));
  }
  return out;
}
function condLabel(key) {
  const c = (S.state.conditions || []).find((x) => x.key === key);
  return c ? c.label : key;
}

// ================================================================== GM: map / fog / TV
const MAP = { img: null, imgRev: "", fog: null, fogRev: "", overlay: null, canvas: null, flash: null, lit: null, dark: false };
// remotegap-fix: the preview is rendered with the map's current light — a night map is nearly black. A dark preview is
// brightened for the GM (levels stretched, the TV is unchanged); the switch below the map shows it as on the TV.
let mapBright = localStorage.getItem("dmc_map_bright") !== "0";
function brighten(img) {
  const c = document.createElement("canvas"); c.width = img.width; c.height = img.height;
  const g = c.getContext("2d"); g.drawImage(img, 0, 0);
  const d = g.getImageData(0, 0, c.width, c.height); const p = d.data;
  const hist = new Uint32Array(256); let sum = 0; const n = p.length / 4;
  for (let i = 0; i < p.length; i += 4) { const l = (p[i] * 77 + p[i + 1] * 150 + p[i + 2] * 29) >> 8; hist[l]++; sum += l; }
  const mean = sum / Math.max(1, n);
  let acc = 0; let hi = 255; for (let v = 255; v >= 0; v--) { acc += hist[v]; if (acc > n * 0.01) { hi = v; break; } }
  const darkMap = S.state && S.state.map && S.state.map.darkness > 0.15;
  if (mean >= 70 || (!darkMap && mean >= 30)) return { canvas: null, dark: false };
  const gain = Math.min(8, 235 / Math.max(8, hi));
  const lut = new Uint8ClampedArray(256);
  for (let v = 0; v < 256; v++) lut[v] = Math.round(255 * Math.pow(Math.min(1, v * gain / 255), 0.8));
  for (let i = 0; i < p.length; i += 4) { p[i] = lut[p[i]]; p[i + 1] = lut[p[i + 1]]; p[i + 2] = lut[p[i + 2]]; }
  g.putImageData(d, 0, 0);
  return { canvas: c, dark: true };
}
function mapLegend(m) {
  const sw3 = (bg) => h("i", { style: "background:" + bg });
  return h("div", { class: "small muted" },
    h("div", { class: "legend" },
      m.fog ? h("span", null, sw3("#08090c"), t("unexplored##fog")) : null,
      m.fog && m.vision_on ? h("span", null, sw3("#4a4f5c"), t("explored##fog")) : null,
      m.fog && m.vision_on ? h("span", null, sw3("#e9d9a8"), t("the party sees it now")) : null,
      m.fog && !m.vision_on ? h("span", null, sw3("#d8d2c4"), t("revealed##fog")) : null,
      h("span", null, h("i", { style: "border:2px dashed var(--accent);background:none" }), t("TV view"))),
    MAP.dark ? h("label", { class: "row", style: "margin-top:8px" }, sw(mapBright, (on) => { mapBright = on; localStorage.setItem("dmc_map_bright", on ? "1" : "0"); drawMap(); render(); }),
      h("span", null, mapBright ? t("Brightened preview – the TV shows this map darker.") : t("Brighten the dark preview"))) : null);
}

function gmMap() {
  const st = S.state; const m = st.map;
  if (!st.running) return notRunning();
  const out = [];
  out.push(h("div", { class: "row wrap", style: "margin-bottom:10px" },
    h("label", { class: "row grow" }, sw(st.tv.blackout, (on) => send("tv.blackout", { on })), t("Blackout")),
    h("label", { class: "row grow" }, sw(st.tv.freeze, (on) => send("tv.freeze", { on })), t("Freeze")),
    h("label", { class: "row grow" }, sw(st.tv.initiative, (on) => send("tv.initiative", { on })), t("Initiative on the TV"))));
  if (st.tv.ready || st.tv.calib) out.push(h("div", { class: "small", style: "margin-bottom:10px;color:var(--warning)" },
    st.tv.ready ? t("The TV shows the Ready screen – the phones get no handouts and no turn order until you start.")
      : t("The TV shows the calibration screen – the phones get no handouts and no turn order meanwhile.")));
  else if (!st.tv.open) out.push(h("div", { class: "small muted", style: "margin-bottom:10px" }, t("The player display is closed."),
    st.tv.phones ? " " + t("The phones still get handouts and the turn order.") : ""));
  // remotegap-fix: with the player display closed there is no TV to talk about ("closed" above says it all)
  if (st.tv.open && m.has && m.tv_level && m.level && m.tv_level !== m.level) out.push(h("div", { class: "small", style: "margin-bottom:10px;color:var(--accent)" },
    tf("The TV shows “%s” (the party’s level) – this preview shows the level you are looking at.", m.tv_level_label || m.tv_level)));
  if (!m.has) { out.push(h("div", { class: "empty" }, h("b", null, t("This scene has no map")), t("Theater of the mind – sounds, initiative and handouts still work."))); return out; }
  out.push(h("div", { class: "row wrap", style: "margin-bottom:10px" },
    h("div", { class: "seg" }, [["reveal", "Reveal"], ["hide", "Hide##fog"], ["tv", "Move TV view"]].map(([k, l]) =>
      h("button", { type: "button", class: S.mapTool === k ? "sel" : "", onclick: () => { S.mapTool = k; render(); } }, t(l)))),
    S.mapTool !== "tv" ? h("div", { class: "row grow", style: "min-width:200px" }, h("span", { class: "small muted" }, tf("Radius %d cells", S.radius)),
      h("input", { type: "range", min: 1, max: 12, step: 1, value: S.radius, class: "grow", onpointerdown: () => { S.dragging = true; },
        oninput: (e) => { S.radius = +e.target.value; e.target.previousSibling.textContent = tf("Radius %d cells", S.radius); } })) : null));
  out.push(mapBox(m));
  out.push(mapLegend(m));
  out.push(h("div", { class: "row wrap", style: "margin-top:10px" },
    h("span", { class: "small muted" }, t("TV view")),
    btn("", () => send("tv.zoom", { factor: 1 / 1.25 }), "icon", "zoom-out"),
    btn("", () => send("tv.zoom", { factor: 1.25 }), "icon", "zoom-in"),
    h("select", { style: "width:auto;flex:1;min-width:160px", onchange: (e) => send("tv.mode", { mode: e.target.value }) },
      [["physical", "Physical 1:1 (locked)"], ["fit", "Fit map"], ["follow", "Follow GM view"], ["free", "Free##view"]].map(([k, l]) =>
        h("option", { value: k, selected: st.tv.mode === k }, t(l))))));
  out.push(h("div", { class: "h" }, t("Fog of war")));
  out.push(h("div", { class: "row wrap" },
    h("label", { class: "row", style: "flex:1 1 200px" }, sw(m.fog, (on) => send("fog.enabled", { on })), t("Fog of war on")),
    btn(t("Reveal everything"), () => { if (confirm(t("Reveal the whole map to the players?"))) send("fog.all"); }, "sm", "eye"),
    btn(t("Reset fog"), () => { if (confirm(t("Hide everything the players have explored on this map?"))) send("fog.reset"); }, "sm danger", "eye-off")));
  if (m.regions.length) {
    out.push(h("div", { class: "h" }, t("Areas")));
    out.push(h("div", { class: "card list" }, m.regions.map((r) => h("div", { class: "item" },
      h("div", { class: "grow ell" }, r.name || t("Area")),
      btn(r.revealed ? t("Hide##fog") : t("Reveal"), () => send("fog.region", { id: r.id, reveal: !r.revealed }), "sm" + (r.revealed ? "" : " on"), r.revealed ? "eye-off" : "eye")))));
  }
  return out;
}

function mapBox(m) {
  if (!MAP.canvas) {
    MAP.canvas = h("canvas", { width: 800, height: 500 });
    MAP.canvas.addEventListener("click", onMapTap);
  }
  const box = h("div", { class: "mapbox" }, MAP.canvas);
  const mapPath = "/api/media/map?r=" + m.map_rev;
  const fogPath = "/api/media/fog?r=" + m.fog_rev;
  if (MAP.imgRev !== mapPath) {
    MAP.imgRev = mapPath;
    media("map", mapPath).then((url) => {
      if (url === null) { if (MAP.imgRev === mapPath) MAP.imgRev = ""; return; }   // not connected: next render asks again
      if (!url) { MAP.img = null; if (MAP.imgRev === mapPath) MAP.imgRev = ""; drawMap(); return; }   // asked again later
      const img = new Image(); img.onload = () => { MAP.img = img; const b = brighten(img); const was = MAP.dark; MAP.lit = b.canvas; MAP.dark = b.dark; drawMap(); if (was !== MAP.dark) render(); }; img.src = url;
    });
  }
  if (MAP.fogRev !== fogPath) {
    MAP.fogRev = fogPath;
    media("fog", fogPath).then((url) => {
      if (url === null) { if (MAP.fogRev === fogPath) MAP.fogRev = ""; return; }
      if (!url) { MAP.overlay = null; if (MAP.fogRev === fogPath) MAP.fogRev = ""; drawMap(); return; }
      const img = new Image(); img.onload = () => { MAP.fogImg = img; MAP.overlay = fogOverlay(img, !!m.vision_on); MAP.overlayVision = !!m.vision_on; MAP.flash = null; drawMap(); }; img.src = url;
    });
  }
  drawMap();
  return box;
}

// Fog mask → overlay: R = explored through vision, G = revealed by the GM. remotegap-fix: with vision fog, explored
// areas are dimmed (not clear) — what the party sees right now is cut out of the overlay in drawMap (live polygons).
function fogOverlay(img, vision) {
  const c = document.createElement("canvas"); c.width = img.width; c.height = img.height;
  const g = c.getContext("2d"); g.drawImage(img, 0, 0);
  const d = g.getImageData(0, 0, c.width, c.height); const p = d.data;
  for (let i = 0; i < p.length; i += 4) {
    const r = p[i] / 255; const gr = p[i + 1] / 255;
    const a = vision ? 0.62 - (0.62 - 0.36) * r : 0.55 * (1 - r);
    p[i] = 8; p[i + 1] = 9; p[i + 2] = 12; p[i + 3] = Math.round(255 * a * (1 - gr));
  }
  g.putImageData(d, 0, 0);
  return c;
}

function drawMap() {
  const cv = MAP.canvas; if (!cv || !S.state || !S.state.map || !S.state.map.has) return;
  const m = S.state.map; const [rx, ry, rw, rh] = m.rect;
  const w = Math.min(1600, Math.max(320, Math.round((cv.clientWidth || 800) * (window.devicePixelRatio || 1))));
  const hgt = Math.max(1, Math.round(w * rh / Math.max(1, rw)));
  if (cv.width !== w || cv.height !== hgt) { cv.width = w; cv.height = hgt; }
  const g = cv.getContext("2d");
  const k = w / rw;
  g.fillStyle = "#101114"; g.fillRect(0, 0, w, hgt);
  if (MAP.img) g.drawImage(mapBright && MAP.lit ? MAP.lit : MAP.img, 0, 0, w, hgt);
  else { g.fillStyle = "#6b7282"; g.font = Math.round(w / 40) + "px sans-serif"; g.textAlign = "center"; g.fillText(t("No map preview (the map is still loading or cannot be drawn)."), w / 2, hgt / 2); }
  if (MAP.fogImg && MAP.overlayVision !== !!m.vision_on) { MAP.overlay = fogOverlay(MAP.fogImg, !!m.vision_on); MAP.overlayVision = !!m.vision_on; }
  if (MAP.overlay && m.fog && m.fog_size) {
    // remotegap-fix: what the party sees right now is clear (cut out of the fog) and outlined
    const vis = m.vision_on && m.vision && m.vision.length ? m.vision : null;
    const poly = (ctx) => { ctx.beginPath(); for (const f of vis) { ctx.moveTo((f[0] - rx) * k, (f[1] - ry) * k); for (let i = 2; i < f.length; i += 2) ctx.lineTo((f[i] - rx) * k, (f[i + 1] - ry) * k); ctx.closePath(); } };
    if (vis) {
      if (!MAP.tmp) MAP.tmp = document.createElement("canvas");
      const tc = MAP.tmp; if (tc.width !== w || tc.height !== hgt) { tc.width = w; tc.height = hgt; }
      const tg = tc.getContext("2d"); tg.globalCompositeOperation = "source-over"; tg.clearRect(0, 0, w, hgt);
      tg.drawImage(MAP.overlay, (0 - rx) * k, (0 - ry) * k, m.fog_size[0] * k, m.fog_size[1] * k);
      tg.globalCompositeOperation = "destination-out"; tg.fillStyle = "#000"; poly(tg); tg.fill("nonzero");
      tg.globalCompositeOperation = "source-over";
      g.drawImage(tc, 0, 0);
      poly(g); g.strokeStyle = "rgba(233,217,168,.85)"; g.lineWidth = Math.max(1.5, w / 500); g.stroke();
    } else g.drawImage(MAP.overlay, (0 - rx) * k, (0 - ry) * k, m.fog_size[0] * k, m.fog_size[1] * k);
  }
  if (MAP.flash) {
    g.beginPath();
    // wave 11 (iso): on an isometric map the circle lies on the floor = a 2:1 ellipse (r cells along the lattice)
    if (m.iso) g.ellipse((MAP.flash.x - rx) * k, (MAP.flash.y - ry) * k, MAP.flash.r * k * Math.SQRT1_2, MAP.flash.r * k * Math.SQRT1_2 * 0.5, 0, 0, Math.PI * 2);
    else g.arc((MAP.flash.x - rx) * k, (MAP.flash.y - ry) * k, MAP.flash.r * k, 0, Math.PI * 2);
    g.fillStyle = MAP.flash.reveal ? "rgba(224,168,74,.30)" : "rgba(0,0,0,.55)"; g.fill();
    g.strokeStyle = "#e0a84a"; g.lineWidth = Math.max(1, w / 400); g.stroke();
  }
  if (m.tv && (!m.tv_level || m.tv_level === m.level)) {
    const [tx, ty, tw, th] = m.tv;
    g.setLineDash([w / 80, w / 120]); g.lineWidth = Math.max(2, w / 300); g.strokeStyle = "#e0a84a";
    g.strokeRect((tx - rx) * k, (ty - ry) * k, tw * k, th * k); g.setLineDash([]);
  }
}
window.addEventListener("resize", () => drawMap());

function onMapTap(ev) {
  const m = S.state && S.state.map; if (!m || !m.has) return;
  const r = MAP.canvas.getBoundingClientRect();
  const fx = (ev.clientX - r.left) / r.width; const fy = (ev.clientY - r.top) / r.height;
  const x = m.rect[0] + fx * m.rect[2]; const y = m.rect[1] + fy * m.rect[3];
  if (S.mapTool === "tv") { send("tv.pan", { x, y }); return; }
  const reveal = S.mapTool === "reveal";
  MAP.flash = { x, y, r: S.radius * m.cell, reveal };
  drawMap();
  send("fog.circle", { x, y, r: S.radius, reveal });
}

// ================================================================== GM: sound
function gmSound() {
  const a = S.state.audio; const out = [];
  out.push(h("div", { class: "row wrap", style: "margin-bottom:6px" },
    h("div", { class: "grow" }, h("div", { class: "small muted" }, t("Music")), h("div", { class: "ell" }, a.music.name || t("No music playing"))),
    btn("", () => send("audio.music_pause", { on: a.music.playing }), "icon", a.music.playing ? "pause" : "play"),
    btn("", () => send("audio.music_next"), "icon", "skip-forward")));
  out.push(btn(t("Stop all sounds"), () => send("audio.stop_all"), "danger", "circle-stop"));
  out.push(h("div", { class: "h" }, t("Mixer")));
  out.push(h("div", { class: "card" }, a.buses.map((b) => h("div", { class: "mixrow" },
    h("span", { class: "ell" }, b.label),
    slider(b.volume, (v) => send("audio.bus", { bus: b.id, volume: v })),
    btn("", () => send("audio.bus", { bus: b.id, muted: !b.muted }), "icon" + (b.muted ? " on" : ""), b.muted ? "volume-x" : "volume-2")))));
  out.push(h("div", { class: "h" }, t("Ambience")));
  if (!a.layers.length) out.push(h("div", { class: "muted small" }, t("No ambience layers in this scene.")));
  else out.push(h("div", { class: "card" }, a.layers.map((l) => h("div", { class: "mixrow" },
    h("span", { class: "ell" }, l.name),
    slider(l.volume, (v) => send("audio.layer", { i: l.i, volume: v })),
    sw(l.on, (on) => send("audio.layer", { i: l.i, on }))))));
  if (a.map_sounds.length) {
    out.push(h("div", { class: "h" }, t("Map sounds")));
    out.push(h("div", { class: "card list" }, a.map_sounds.map((ms) => h("div", { class: "item" },
      h("div", { class: "grow ell" }, ms.name), sw(ms.on, (on) => send("audio.map_sound", { i: ms.i, on }))))));
  }
  out.push(h("div", { class: "h" }, t("Soundboard")));
  if (!a.pads.length) out.push(h("div", { class: "muted small" }, t("No soundboard pads yet. Add sounds to the soundboard in Table Imp.")));
  else out.push(h("div", { class: "pads" }, a.pads.map((p) => h("button", { type: "button", class: "pad" + (p.loop ? " loop" : ""), onclick: () => send("audio.pad", { id: p.id }) }, p.name))));
  return out;
}
function slider(value, onchange) {
  let timer = 0;
  return h("input", { type: "range", min: 0, max: 1, step: 0.01, value,
    onpointerdown: () => { S.dragging = true; },
    oninput: (e) => { const v = +e.target.value; clearTimeout(timer); timer = setTimeout(() => onchange(v), 60); },
    onchange: (e) => onchange(+e.target.value) });
}

// ================================================================== GM: scene / levels / handouts
function gmScene() {
  const st = S.state; if (!st.running) return notRunning();
  const out = [];
  out.push(h("div", { class: "h" }, t("Scenes of this session")));
  out.push(h("div", { class: "card list" }, st.scenes.map((sc) => h("div", { class: "item" },
    h("div", { class: "grow ell" }, sc.active ? h("b", null, sc.title) : sc.title),
    sc.active ? h("span", { class: "badge" }, t("running##scene")) : btn(t("Switch##scene"), () => { if (confirm(tf("Switch to “%s”?", sc.title))) send("scene.switch", { id: sc.id }); }, "sm", "film")))));
  if (st.levels.length) {
    out.push(h("div", { class: "h" }, t("Levels")));
    out.push(h("div", { class: "card list" }, st.levels.map((l) => h("div", { class: "item" },
      h("div", { class: "grow ell" }, l.active ? h("b", null, l.label) : l.label, l.party ? h("span", { class: "badge", style: "margin-left:6px" }, t("party##level")) : null,
        l.tv ? h("span", { class: "badge warn", style: "margin-left:6px" }, t("TV")) : null),
      l.active ? h("span", { class: "badge" }, t("shown")) : btn(t("Show"), () => send("level.show", { id: l.id }), "sm", "layers")))));
  }
  out.push(h("div", { class: "h" }, t("Handouts")));
  if (!st.handouts.length) out.push(h("div", { class: "muted small" }, t("This scene has no handouts.")));
  else out.push(h("div", { class: "card list" }, st.handouts.map((ho) => h("div", { class: "item" },
    h("div", { class: "grow ell" }, ho.title, ho.shown ? h("span", { class: "faint small" }, " · " + t("shown before")) : null),
    ho.current ? btn(t("Hide"), () => send("handout.clear"), "sm on", "eye-off") : btn(t("Show on the TV"), () => send("handout.show", { id: ho.id }), "sm", "cast")))));
  return out;
}

// ================================================================== dice (GM + players)
function diceView(gm) {
  const st = S.state; const out = [];
  const input = h("input", { type: "text", placeholder: "2d6+3", value: S.dice.formula || "", autocapitalize: "off", autocomplete: "off", spellcheck: "false",
    oninput: (e) => { S.dice.formula = e.target.value; }, onkeydown: (e) => { if (e.key === "Enter") { e.target.blur(); roll(gm); } } });
  out.push(h("div", { class: "row" }, h("div", { class: "grow" }, input), btn(t("Roll"), () => roll(gm), "primary", "dices")));
  out.push(h("div", { class: "dice-q", style: "margin:10px 0" }, ["d4", "d6", "d8", "d10", "d12", "d20", "d100"].map((d) =>
    btn(d, () => { S.dice.formula = "1" + d; roll(gm); }, "sm"))));
  out.push(h("div", { class: "row wrap" },
    h("div", { class: "seg" }, [["", "Normal"], ["adv", "Advantage"], ["dis", "Disadvantage"]].map(([k, l]) =>
      h("button", { type: "button", class: S.dice.mode === k ? "sel" : "", onclick: () => { S.dice.mode = k; render(); } }, t(l)))),
    gm ? h("label", { class: "row" }, sw(S.dice.hidden, (on) => { S.dice.hidden = on; }), t("Hidden roll"))
      : (st.allow && st.allow.dice && st.character && st.character.id ? h("label", { class: "row" }, sw(S.dice.pub, (on) => { S.dice.pub = on; }), t("Show on the TV")) : null)));
  out.push(h("div", { class: "h" }, t("Results")));
  if (!S.dice.results.length) out.push(h("div", { class: "muted small" }, t("No rolls yet.")));
  for (const r of S.dice.results) {
    out.push(h("div", { class: "card result" + (r.crit ? " crit" : r.fumble ? " fumble" : "") },
      h("div", { class: "tot" }, String(r.total)),
      h("div", { class: "grow" }, h("div", null, r.notation), h("div", { class: "small muted" }, r.text),
        h("div", { class: "small faint" }, r.visibility === "public" ? t("shown on the TV") : r.visibility === "gm" ? t("hidden##combatant") : t("only on this device")))));
  }
  return out;
}
function roll(gm) {
  const f = (S.dice.formula || "").trim();
  if (!f) { toast(t("Type a formula like 2d6+3."), true); return; }
  const args = gm ? { formula: f, mode: S.dice.mode, hidden: S.dice.hidden } : { formula: f, mode: S.dice.mode, public: S.dice.pub };
  send(gm ? "dice.roll" : "roll", args, (m) => {
    if (!m.ok) { toast(t("That is not a dice formula.") + (m.error ? " " + m.error : ""), true); return; }
    S.dice.results.unshift(m.roll); S.dice.results = S.dice.results.slice(0, 20); render();
  });
}

// ================================================================== GM: session log
function gmLog() {
  const lg = S.state.log; const out = [];
  if (!lg.available) return h("div", { class: "empty" }, h("b", null, t("No session")), t("The session log works while a scene of a session is running."));
  out.push(h("div", { class: "chips", style: "margin-bottom:8px" }, [["note", "Note"], ["decision", "Player decision"], ["npc", "NPC met"], ["loot", "Loot"], ["quest", "Quest"], ["rule", "Rule note"]].map(([k, l]) =>
    h("button", { type: "button", class: "chip" + (S.logKind === k ? " sel" : ""), onclick: () => { S.logKind = k; render(); } }, t(l)))));
  const ta = h("textarea", { placeholder: t("What happened?"), oninput: (e) => { S.logText = e.target.value; } }, S.logText || "");
  out.push(ta);
  out.push(h("div", { class: "row", style: "margin:8px 0 4px" },
    h("label", { class: "row grow" }, sw(S.logGm, (on) => { S.logGm = on; }), t("GM only")),
    btn(t("Add to the log"), () => {
      const text = (S.logText || "").trim(); if (!text) return;
      send("log.add", { text, kind: S.logKind, gm_only: S.logGm }, (m) => { if (m.ok) { S.logText = ""; ta.value = ""; toast(t("Added to the session log.")); } else toast(t("That did not work."), true); });
    }, "primary", "plus")));
  out.push(h("div", { class: "h" }, t("Latest entries")));
  if (!lg.recent.length) out.push(h("div", { class: "muted small" }, t("No entries yet.")));
  else out.push(h("div", { class: "card list" }, lg.recent.map((e) => h("div", { class: "item" },
    h("span", { class: "faint small", style: "min-width:42px" }, e.time), h("div", { class: "grow" }, e.text), e.gm_only ? h("span", { class: "badge warn" }, t("GM##badge")) : null))));
  return out;
}

// ================================================================== players
function viewPick() {
  const party = S.state.party || [];
  const out = [h("div", { class: "h" }, t("Who are you?"))];
  if (!S.state.running) { out.push(notRunning()); return out; }
  if (!party.length) { out.push(h("div", { class: "empty" }, h("b", null, t("No characters yet")), t("The GM has not added characters to this campaign."))); return out; }
  out.push(h("div", { class: "card list" }, party.map((c) => {
    const pic = h("div", { class: "portrait sm" }, (c.name || "?").slice(0, 1).toUpperCase());
    if (c.portrait) mediaImg("portrait:" + c.id, "/api/media/portrait/" + encodeURIComponent(c.id), pic, true);
    return h("div", { class: "item pick", onclick: () => pick(c.id) }, pic, h("div", { class: "grow" }, h("b", null, c.name), h("div", { class: "small muted" }, c.class)));
  })));
  return out;
}
function pick(id) {
  S.characterId = id;
  if (id) localStorage.setItem("dmc_char", id); else localStorage.removeItem("dmc_char");
  if (S.ws && S.ws.readyState === 1) S.ws.send(JSON.stringify({ type: "pick", character: id }));
  S.tab = "char";
}

function playerChar() {
  const c = S.state.character; const out = [];
  if (!c || !c.id) return h("div", { class: "empty" }, h("b", null, t("Character not found")), t("Ask the GM for a new link."));
  const pic = h("div", { class: "portrait" }, (c.name || "?").slice(0, 1).toUpperCase());
  if (c.portrait) mediaImg("portrait:" + c.id + c.rev, "/api/media/portrait/" + encodeURIComponent(c.id) + "?r=" + encodeURIComponent(c.rev), pic, true);
  out.push(h("div", { class: "card hero" }, pic, h("div", { class: "grow" },
    h("div", { style: "font-size:20px;font-weight:700" }, c.name),
    h("div", { class: "muted" }, c.line), c.player ? h("div", { class: "small faint" }, tf("Player: %s", c.player)) : null)));
  out.push(h("div", { class: "card" },
    h("div", { class: "row" }, h("div", { class: "grow" }, h("div", { class: "small muted" }, t("Hit points")),
      h("div", { class: "bighp" }, c.hp + " / " + c.hp_max, c.hp_temp ? h("span", { class: "muted", style: "font-size:16px" }, " +" + c.hp_temp) : null))),
    hpBar("c:" + c.id, c.hp, c.hp_max),
    S.state.allow.hp ? h("div", { class: "row wrap" }, [-5, -1, 1, 5].map((d) => btn((d > 0 ? "+" : "") + d, () => send("hp", { delta: d }, hpAck), "sm grow"))) : null,
    S.state.allow.hp ? tempHpRow(c) : null));
  if (c.death && c.death.state) out.push(deathCard(c.death, S.state.allow.hp));
  out.push(h("div", { class: "stats", style: "margin-bottom:12px" },
    stat(t("AC"), c.ac), stat(t("Speed"), c.speed_text || c.speed), stat(t("Initiative"), (c.init_bonus >= 0 ? "+" : "") + c.init_bonus),
    stat(t("Passive Perception"), c.passive_perception), c.spell_save_dc ? stat(t("Spell save DC"), c.spell_save_dc) : null));
  out.push(h("div", { class: "h" }, t("Abilities")));
  out.push(h("div", { class: "stats" }, [["str", "STR"], ["dex", "DEX"], ["con", "CON"], ["int", "INT"], ["wis", "WIS"], ["cha", "CHA"]].map(([k, l]) =>
    h("div", { class: "stat" }, h("span", null, t(l)), h("b", null, mod(c.abilities[k])), h("i", null, String(c.abilities[k]))))));
  out.push(h("div", { class: "h" }, t("Conditions")));
  const isNew = fresh("c:" + c.id, c.conditions.map((x) => x.label));
  out.push(c.conditions.length ? h("div", { class: "chips" }, c.conditions.map((x) => h("span", { class: "chip sel" + (isNew(x.label) ? " popin" : "") }, x.label))) : h("div", { class: "muted small" }, t("None")));
  out.push(playerSheet(c));
  if (S.role === "party") out.push(h("div", { style: "margin-top:18px" }, btn(t("Switch character"), () => { pick(""); render(); }, "sm", "users")));
  return out;
}

// ================================================================== character sheet (design 6.2)
// The state only carries the sheet's revision: the sheet itself (a template-neutral snapshot, sections by kind) is fetched
// with "sheet.get" whenever the revision, the tick permission, the HP or the language change. Pips tick the own sheet only
// while the GM allows it for the campaign (state.allow.sheet); otherwise they are read-only. Texts go in via textContent;
// Markdown through the escaping markdown() helper.
const SH = { key: "", loading: "", data: null, view: "compact", open: {} };
const SHEET_OPEN = ["vitals", "abilities", "attacks"];
function sheetKey(c) {
  const d = c.death || {};
  return [c.id, c.sheet_rev, S.state.allow && S.state.allow.sheet ? 1 : 0, c.hp, c.hp_max, c.hp_temp, d.state || "", d.success || 0, d.fail || 0, S.lang,
    c.sheet_view || ""].join(":");
}
function playerSheet(c) {
  const key = sheetKey(c);
  if (SH.key !== key && SH.loading !== key) {
    SH.loading = key;
    send("sheet.get", {}, (m) => {
      if (SH.loading === key) SH.loading = "";
      SH.key = key; SH.data = m.ok && m.sheet ? m.sheet : null; SH.view = m.view === "full" ? "full" : "compact";
      render();
    }, () => { if (SH.loading === key) SH.loading = ""; });
  }
  const box = h("div", { class: "sheet" }, h("div", { class: "h" }, t("Character sheet")));
  const sh = SH.data && SH.data.id === c.id ? SH.data : null;
  if (!sh) { box.append(h("div", { class: "muted small" }, SH.key === key ? t("The sheet is not available.") : t("Loading …"))); return box; }
  const can = !!(S.state.allow && S.state.allow.sheet && sh.can_tick);
  for (const sec of sh.sections || []) if (sec && sec.rows && sec.rows.length) box.append(sheetSection(sec, can));
  if (sh.attribution) box.append(h("div", { class: "small faint", style: "margin-top:6px" }, sh.attribution));
  return box;
}
function sheetIsOpen(key) { const v = SH.open[key]; return v === undefined ? SH.view === "full" || SHEET_OPEN.includes(key) : v; }
function sheetSection(sec, can) {
  const open = sheetIsOpen(sec.key);
  const head = h("button", { type: "button", class: "sheet-head", "aria-expanded": open ? "true" : "false", onclick: () => { SH.open[sec.key] = !open; render(); } },
    h("b", { class: "grow" }, sec.title || sec.key), sec.more ? h("span", { class: "badge" }, "+" + sec.more) : null, h("span", { class: "chev" + (open ? " open" : "") }, "›"));
  const fn = { grid: sheetGrid, list: sheetList, table: sheetTable, slots: sheetPips, counters: sheetPips, text: sheetText }[sec.kind] || sheetText;
  return h("div", { class: "card sheet-sec" }, head, open ? h("div", { class: "sheet-body" }, fn(sec, can)) : null);
}
// A roll row: the formula goes to the app, which checks it again (DiceEngine.parse) and rolls on the phone or on the TV.
function sheetRoll(formula, label) {
  send("roll", { formula, mode: S.dice.mode, public: S.dice.pub }, (m) => {
    if (!m.ok) { toast(t("That is not a dice formula.") + (m.error ? " " + m.error : ""), true); return; }
    S.dice.results.unshift(Object.assign({}, m.roll, { notation: (label ? label + " · " : "") + m.roll.notation })); S.dice.results = S.dice.results.slice(0, 20);
    toast((label ? label + ": " : "") + m.roll.total);
  });
}
function rollable(el, row, label) {
  if (!row.roll) return el;
  el.classList.add("tap");
  el.addEventListener("click", () => sheetRoll(row.roll, row.roll_label || label || row.label));
  return el;
}
function sheetTick(cmd, args) {
  send(cmd, args, (m) => {
    if (!m.ok) { toast(t("That did not work.") + (m.error ? " (" + m.error + ")" : ""), true); return; }
    if (m.roll) {
      S.dice.results.unshift(Object.assign({}, m.roll, { notation: (args.die || "") + " · " + m.roll.notation })); S.dice.results = S.dice.results.slice(0, 20);
      toast(tf("Hit die: rolled %d, healed %d HP", m.roll.total, m.healed || 0));
    }
  });
}
function sheetGrid(sec, can) {
  return h("div", { class: "stats sheet-grid" }, sec.rows.map((r) => {
    const el = h("div", { class: "stat" }, h("span", null, r.label), h("b", null, String(r.value === undefined ? "" : r.value), r.mark ? h("small", { class: "mark" }, " " + r.mark) : null),
      r.sub ? h("i", null, r.sub) : null);
    if (r.cmd && can) { el.classList.add("tap"); el.addEventListener("click", () => sheetTick(r.cmd, r.args || {})); return el; }
    return rollable(el, r);
  }));
}
function profDot(p) {
  if (p === undefined || p === null) return null;
  return h("span", { class: "prof" + (p >= 2 ? " exp" : p >= 1 ? " on" : p > 0 ? " half" : "") });
}
function sheetList(sec) {
  return h("div", { class: "list sheet-list" }, sec.rows.map((r) => rollable(h("div", { class: "item" }, profDot(r.prof),
    h("div", { class: "grow" }, h("div", null, r.label), r.sub ? h("div", { class: "small muted" }, r.sub) : null, r.md ? h("div", { class: "small faint md" }, markdown(r.md)) : null),
    r.value !== undefined && r.value !== "" ? h("b", null, String(r.value)) : null), r)));
}
function sheetTable(sec) {
  return h("div", { class: "list sheet-list" }, sec.rows.map((r) => {
    const c = r.cells || [];
    const name = c[0] || ""; const extra = c.slice(2).filter((x) => x);
    const right = h("div", { class: "row" },
      r.roll ? btn(c[1] || "", () => sheetRoll(r.roll, r.roll_label || name), "sm", "dices") : (c[1] ? h("b", null, c[1]) : null),
      r.roll2 ? btn(t("Damage"), () => sheetRoll(r.roll2, name + " · " + t("Damage")), "sm") : null);
    return h("div", { class: "item" }, h("div", { class: "grow" }, h("div", null, name),
      extra.length ? h("div", { class: "small muted" }, extra.join(" · ")) : null), right);
  }));
}
function sheetPips(sec, can) {
  const out = [];
  let ticks = false;
  let anyLive = false;
  for (const r of sec.rows) {
    const max = Math.max(0, Math.min(60, r.max | 0)); const used = Math.max(0, Math.min(max, r.used | 0));
    // a hit die heals: it also needs HP tracking on the phones (state.allow.hp), as the app checks
    const live = !!(can && r.cmd && (r.cmd !== "sheet.hit_die" || (S.state.allow && S.state.allow.hp)));
    if (live) anyLive = true;
    if (r.cmd || sec.kind === "slots") ticks = true;
    const pips = h("span", { class: "pips wrap" });
    for (let i = 0; i < max; i++) {
      const on = i < used;
      const pip = h("span", { class: "pip use" + (on ? " on" : "") + (live ? " tap" : "") });
      if (live) pip.addEventListener("click", () => {
        if (r.cmd === "sheet.hit_die") { if (!on) sheetTick(r.cmd, Object.assign({}, r.args)); return; }
        sheetTick(r.cmd, Object.assign({}, r.args, { delta: on ? -1 : 1 }));
      });
      pips.append(pip);
    }
    out.push(h("div", { class: "piprow" }, h("div", { class: "grow" }, h("div", null, r.label), r.sub ? h("div", { class: "small muted" }, r.sub) : null),
      h("span", { class: "small muted" }, (max - used) + "/" + max), pips));
  }
  if (ticks && !can) out.push(h("div", { class: "small faint", style: "margin-top:6px" }, t("The GM has not allowed ticking off on the phones.")));
  else if (anyLive) out.push(h("div", { class: "small faint", style: "margin-top:6px" }, t("Tap a free circle to use it, a filled one to get it back.")));
  return out;
}
function sheetText(sec) {
  return sec.rows.map((r) => h("div", { class: "sheet-text" }, r.label ? h("div", null, h("b", null, r.label), r.sub ? h("span", { class: "small muted" }, " · " + r.sub) : null) : null,
    r.md ? h("div", { class: "md small" }, markdown(r.md)) : null));
}
// remotegap-fix: temporary HP (they do not stack: the new value replaces the old one) and death saves at 0 HP
function hpAck(m) {
  if (!m.ok) { toast(t("That did not work.") + (m.error ? " (" + m.error + ")" : ""), true); return; }
  if (m.death && m.death.state) toast(t("Damage at 0 HP: one failed death save."));
}
function tempHpRow(c) {
  const input = h("input", { type: "number", class: "temp", min: 0, max: 999, inputmode: "numeric", value: String(c.hp_temp || 0), "aria-label": t("Temporary HP"),
    onkeydown: (e) => { if (e.key === "Enter") { e.target.blur(); setTemp(); } } });
  const setTemp = () => {
    const v = Math.max(0, Math.min(999, Math.round(+input.value || 0)));
    send("temp_hp", { value: v }, (m) => { if (!m.ok) toast(t("That did not work."), true); else toast(v ? tf("Temporary HP: %d", v) : t("Temporary HP removed.")); });
  };
  return h("div", { class: "row wrap", style: "margin-top:10px" },
    h("div", { class: "grow" }, h("div", { class: "small muted" }, t("Temporary HP")), h("div", { class: "small faint" }, t("They do not add up – the new value replaces the old one."))),
    input, btn(t("Set##temp"), setTemp, "sm"), c.hp_temp ? btn("", () => send("temp_hp", { value: 0 }), "sm icon", "x") : null);
}
function pips(n, cls, small) {
  return h("span", { class: "pips" + (small ? " sm" : "") }, [0, 1, 2].map((i) => h("span", { class: "pip " + cls + (i < n ? " on" : "") })));
}
function deathBadge(d) {
  return d.state === "stable" ? h("span", { class: "badge ok" }, t("Stable"))
    : d.state === "dead" ? h("span", { class: "badge bad" }, t("Dead##death")) : h("span", { class: "badge warn" }, t("Dying"));
}
function deathCard(d, can) {
  const act = (op) => send("death_save", { op }, (m) => {
    if (!m.ok) { toast(t("That did not work.") + (m.error ? " (" + m.error + ")" : ""), true); return; }
    if (m.roll) {
      S.dice.results.unshift(Object.assign({}, m.roll, { notation: t("Death save") + " · " + m.roll.notation })); S.dice.results = S.dice.results.slice(0, 20);
      toast(m.revived ? tf("Natural 20 – you are back with %d HP!", 1) : tf("Death save: %d", m.roll.total));
    }
  });
  return h("div", { class: "card death " + d.state },
    h("div", { class: "row", style: "margin-bottom:6px" }, h("b", { class: "grow" }, t("Death saves")), deathBadge(d)),
    h("div", { class: "dsrow" }, h("span", { class: "small muted" }, t("Successes")), pips(d.success, "ok")),
    h("div", { class: "dsrow" }, h("span", { class: "small muted" }, t("Failures")), pips(d.fail, "bad")),
    can && d.state === "dying" ? h("div", { class: "row wrap", style: "margin-top:10px" },
      btn(t("Roll death save"), () => act("roll"), "primary grow", "dices"),
      btn(t("Success"), () => act("success"), "sm"), btn(t("Failure"), () => act("fail"), "sm")) : null,
    can ? h("div", { class: "row", style: "margin-top:8px" }, h("span", { class: "grow" }), btn(t("Reset##death"), () => act("reset"), "sm", "rotate-ccw")) : null,
    h("div", { class: "small faint", style: "margin-top:8px" }, t("At 0 HP roll a d20 on each of your turns: 10 or more is a success, less a failure. A 1 counts as two failures, a 20 brings you back with 1 HP. Three successes: stable. Three failures: dead. Damage at 0 HP is one failure; any healing ends the saves.")),
    h("div", { class: "small faint" }, t("Rules: SRD 5.2 (CC BY 4.0)")));
}
function stat(label, v) { return h("div", { class: "stat" }, h("span", null, label), h("b", null, String(v))); }

function handoutNotice(first) {
  const ho = S.state && S.state.handout;
  const rev = ho && ho.rev ? ho.rev : "";
  if (S.role !== "gm" && rev && rev !== S.lastHandoutRev && !first) { S.tab = "handout"; toast(t("New handout")); }
  S.lastHandoutRev = rev;
}

function playerHandout() {
  const ho = S.state.handout;
  if (!ho || !ho.id && !ho.rev) return h("div", { class: "empty" }, h("b", null, t("No handout")), t("When the GM shows a handout on the TV, it appears here too."));
  const out = [h("div", { class: "h" }, ho.title || t("Handout"))];
  if (ho.kind === "image") {
    const img = h("img", { alt: ho.title || "" });
    mediaImg("handout", "/api/media/handout?r=" + ho.rev, img, false);
    out.push(h("div", { class: "handout" }, img));
  } else {
    const box = markdown(ho.text);
    // integrate (wave 9): pictures of a note handout ("{{dmc-img:N}}" lines) load like the image handout
    box.querySelectorAll("[data-img]").forEach((slot) => {
      const n = slot.getAttribute("data-img");
      const img = h("img", { alt: "" });
      mediaImg("note_img" + n, "/api/media/note_img/" + n + "?r=" + ho.rev, img, false);
      slot.appendChild(img);
    });
    out.push(h("div", { class: "card md" }, box));
  }
  return out;
}

// ================================================================== player: world map
// The picture has the veil drawn in (remote/remote_atlas.gd); places, party and trail are drawn here so that they keep
// their size while zooming. WM.box is one element that survives every render (position and zoom stay).
const WM = { id: localStorage.getItem("dmc_wm") || "", box: null, inner: null, img: null, svg: null, pins: null, plate: null, path: "", x: 0, y: 0, k: 1, fitted: true, ptr: new Map(), pinch: 0, data: null, names: 0, tap: null, card: null, info: null, qty: {} };
function playerAtlas() {
  const maps = S.state.atlas ? S.state.atlas.maps : [];
  if (!maps.length) return [];
  let m = maps.find((x) => x.id === WM.id) || maps.find((x) => x.party && x.party.x !== undefined) || maps[0];
  if (!WM.box) buildAtlas();
  if (!WM.data || WM.data.id !== m.id) { WM.start = true; WM.sel = null; WM.info = null; WM.path = ""; WM.img.removeAttribute("src"); }
  WM.data = m; WM.id = m.id;
  const path = "/api/media/atlas/" + m.id + "?r=" + m.rev;
  if (WM.path !== path) {
    WM.path = path; WM.box.classList.toggle("wait", !WM.img.getAttribute("src"));
    media("atlas_" + m.id, path).then((url) => {
      if (WM.path !== path) return;
      if (!url) { WM.path = ""; return; }                  // not ready: the next render asks again
      WM.img.src = url; WM.box.classList.remove("wait");
    });
  }
  fillAtlas();
  requestAnimationFrame(layoutAtlas);
  return [
    h("div", { class: "row wrap", style: "margin-bottom:8px" },
      maps.length > 1 ? h("select", { class: "grow wm-title", style: "width:auto;min-width:140px", onchange: (e) => { WM.id = e.target.value; localStorage.setItem("dmc_wm", WM.id); render(); } },
        maps.map((x) => h("option", { value: x.id, selected: x.id === m.id }, x.name))) : h("b", { class: "grow ell wm-title" }, m.name),
      btn("", () => zoomAtlas(1 / 1.5), "icon", "zoom-out"), btn("", () => zoomAtlas(1.5), "icon", "zoom-in"),
      btn(t("Whole map"), () => { WM.fitted = true; layoutAtlas(); }, "sm"),
      m.party && m.party.x !== undefined ? btn(t("Find the party"), () => toParty(), "sm", "users") : null,
      S.state.atlas.can_mark ? h("button", { class: "btn icon", type: "button", title: t("Add a marker"), "aria-label": t("Add a marker"), onclick: () => { WM.sel = { type: "place-mark" }; fillCard(); } }, icon("message-square")) : null,
      m.news && m.news.notices && m.news.notices.length ? btn(t("Notice board") + " (" + m.news.notices.length + ")", () => { WM.sel = { type: "board" }; fillCard(); }, "sm", "scroll") : null,
      m.news && m.news.state ? h("span", { class: "small wm-state" }, m.news.state) : null,
      m.up && m.up.id ? btn(tf("Up: %s", m.up.name), () => goMap(m.up.id), "sm", "chevron-left") : null),
    orderLines(), WM.box];
}
function buildAtlas() {
  WM.img = h("img", { alt: "", draggable: "false" });
  WM.svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  WM.svg.setAttribute("preserveAspectRatio", "none");
  WM.inner = h("div", { class: "wm-in" }, WM.img, WM.svg);
  WM.pins = h("div", { class: "wm-pins" });
  WM.plate = h("div", { class: "wm-plate" });
  WM.card = h("div", { class: "wm-card" });
  WM.box = h("div", { class: "wm" }, WM.inner, WM.pins, WM.plate, WM.card, h("div", { class: "wm-wait" }, t("The map is being drawn …")));
  const at = (e) => { const r = WM.box.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  WM.box.addEventListener("pointerdown", (e) => { if (WM.card.contains(e.target)) return; S.dragging = true; WM.tap = WM.ptr.size ? null : { id: e.pointerId, x: at(e)[0], y: at(e)[1] }; WM.ptr.set(e.pointerId, at(e)); try { WM.box.setPointerCapture(e.pointerId); } catch (x) { /* synthetic */ } });
  WM.box.addEventListener("pointermove", (e) => {
    if (!WM.ptr.has(e.pointerId)) return;
    const was = WM.ptr.get(e.pointerId); const now = at(e);
    if (WM.ptr.size === 1) { moveAtlas(now[0] - was[0], now[1] - was[1]); WM.ptr.set(e.pointerId, now); return; }
    const other = [...WM.ptr.entries()].find((x) => x[0] !== e.pointerId)[1];
    const d0 = Math.hypot(was[0] - other[0], was[1] - other[1]); const d1 = Math.hypot(now[0] - other[0], now[1] - other[1]);
    moveAtlas((now[0] - was[0]) / 2, (now[1] - was[1]) / 2);
    if (d0 > 8) zoomAtlas(d1 / d0, (now[0] + other[0]) / 2, (now[1] + other[1]) / 2);
    WM.ptr.set(e.pointerId, now);
  });
  const up = (e) => {
    const p = at(e); const t0 = WM.tap; WM.tap = null; WM.ptr.delete(e.pointerId);
    if (e.type === "pointerup" && t0 && t0.id === e.pointerId && Math.hypot(p[0] - t0.x, p[1] - t0.y) < 8) tapAtlas(p[0], p[1]);
  };
  WM.box.addEventListener("pointerup", up); WM.box.addEventListener("pointercancel", up);
  WM.box.addEventListener("dblclick", (e) => { if (WM.card.contains(e.target)) return; const p = at(e); zoomAtlas(2, p[0], p[1]); });
  WM.box.addEventListener("wheel", (e) => { if (WM.card.contains(e.target)) return; e.preventDefault(); const p = at(e); zoomAtlas(e.deltaY < 0 ? 1.15 : 1 / 1.15, p[0], p[1]); }, { passive: false });
}
function fillAtlas() {
  const m = WM.data; const H = 1000 / m.aspect;
  WM.svg.setAttribute("viewBox", "0 0 1000 " + H);
  const line = (tr, cls) => {
    const el = document.createElementNS("http://www.w3.org/2000/svg", "polyline");
    el.setAttribute("points", tr.points.map((p) => (p[0] * 1000).toFixed(1) + "," + (p[1] * H).toFixed(1)).join(" "));
    el.setAttribute("class", cls + (tr.old ? " old" : ""));
    return el;
  };
  WM.svg.replaceChildren(...m.trails.flatMap((tr) => [line(tr, "under"), line(tr, "over")]));
  const pin = (p, cls, inner, name) => {
    const dot = h("span", { class: "wm-dot " + cls }, inner);
    if (p.color) dot.style.background = p.color;
    if (p.pic) { dot.textContent = ""; mediaImg("atlas_pic_" + p.pic, "/api/media/atlas_pic/" + p.pic, dot, true); }
    const el = h("div", { class: "wm-pin" }, dot, name ? h("span", { class: "wm-name" }, name) : null);
    el.dataset.x = p.x; el.dataset.y = p.y; el.dataset.dx = cls === "party" && p.at_place ? "34" : "0"; el.dataset.rank = cls === "party" ? 0 : (p.rank || 0);
    return el;
  };
  const pins = m.places.map((p) => {
    if (p.rumour) return pin(p, "rumour", "?", "");
    const el = pin(p, "", icon(S.icons[p.icon] ? p.icon : "map-pin"), p.name); el.place = p;
    if (m.party && m.party.at_place && p.x === m.party.x && p.y === m.party.y) el.dataset.rank = 0;      // where the party stands
    if (p.opens || p.shop) el.append(h("span", { class: "wm-tag" }, icon(p.shop ? "coins" : "map")));
    return el;
  });
  for (const k of m.marks || []) { const el = pin(k, "mark", icon("message-square"), ""); el.mark = k; pins.push(el); }
  for (const g of m.groups || []) pins.push(pin(g, "party small", icon("user"), g.name));
  if (m.party && m.party.x !== undefined) pins.push(pin(m.party, "party", icon("users"), m.party.at_place ? "" : t("Party")));
  WM.pins.replaceChildren(...pins); WM.names = m.places.length;
  if (!inputFocus()) fillCard();
  WM.plate.textContent = m.label || ""; WM.plate.style.display = m.label ? "" : "none";
}
function inputFocus() { return WM.card.contains(document.activeElement) && document.activeElement.tagName === "INPUT"; }
function goMap(id) { WM.id = id; WM.sel = null; WM.info = null; localStorage.setItem("dmc_wm", id); render(); }
// A tap: a marker, a known place, a region with its own map – or the spot for a new marker.
function tapAtlas(px, py) {
  const w = fitAtlas() * WM.k; const x = (px - WM.x) / w; const y = (py - WM.y) * WM.data.aspect / w;
  if (WM.sel && WM.sel.type === "place-mark") {
    if (x >= 0 && x <= 1 && y >= 0 && y <= 1) { WM.sel = { type: "new-mark", x, y, map: WM.data.id }; fillCard(); const i = WM.card.querySelector("input"); if (i) i.focus(); }
    return;
  }
  let best = null; let d = 26;
  for (const el of WM.pins.children) {
    if (!el.place && !el.mark || el.classList.contains("gone")) continue;
    const dist = Math.hypot(WM.x + el.dataset.x * w + +el.dataset.dx - px, WM.y + el.dataset.y * w / WM.data.aspect - py);
    if (dist < d) { d = dist; best = el; }
  }
  WM.info = null;
  if (best && best.mark) WM.sel = { type: "mark", id: best.mark.id };
  else if (best) { WM.sel = { type: "place", id: best.place.id }; loadPlace(best.place.id); }
  else { const i = (WM.data.areas || []).findIndex((a) => inside(a.points, x, y)); WM.sel = i >= 0 ? { type: "area", i } : null; }
  fillCard();
}
function inside(pts, x, y) {
  let on = false;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    const a = pts[i]; const b = pts[j];
    if ((a[1] > y) !== (b[1] > y) && x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0]) on = !on;
  }
  return on;
}
function loadPlace(id) { send("atlas.place", { id }, (m) => { if (WM.sel && WM.sel.id === id && m.ok) { WM.info = m.place; fillCard(); } }); }
function orderLines() {
  const key = { wait: "Waiting for the GM: %s", yes: "Bought: %s", no: "Not sold: %s" };
  const words = { wait: tf("Waiting for the GM: %s", ""), yes: tf("Bought: %s", ""), no: tf("Not sold: %s", "") };
  const list = (S.state.atlas.orders || []);
  const now = list.map((o) => o.id + o.state).join();
  if (WM.orders !== now) { const first = WM.orders === undefined; WM.orders = now; if (!first && WM.sel && WM.sel.type === "place") setTimeout(() => loadPlace(WM.sel ? WM.sel.id : ""), 0); }
  return list.length ? h("div", { class: "wm-orders" }, list.map((o) => h("div", { class: "small " + o.state }, key[o.state] ? words[o.state] + (o.qty > 1 ? o.qty + " × " : "") + o.item + (o.text ? " – " + o.text : "") : ""))) : null;
}
function fillCard() {
  const s = WM.sel; const m = WM.data; const c = WM.card;
  const close = () => { WM.sel = null; WM.info = null; fillCard(); };
  const head = (title, sub) => h("div", { class: "row" }, h("div", { class: "grow" }, h("b", null, title), sub ? h("div", { class: "small muted" }, sub) : null), btn("", close, "icon sm", "x"));
  const maps = (opens) => opens && opens.length ? h("div", { class: "row wrap" }, opens.map((o) => btn(opens.length > 1 ? o.name : t("Open the map"), () => goMap(o.id), "sm primary", "map"))) : null;
  let kids = [];
  const keep = c.querySelector(".wm-goods") ? c.querySelector(".wm-goods").scrollTop : 0;
  if (s && s.type === "place-mark") kids = [head(t("Tap the spot on the map."))];
  else if (s && s.type === "new-mark") {
    const input = h("input", { type: "text", maxlength: 140, placeholder: t("Your note …") }); const mine = h("input", { type: "checkbox" });
    const save = () => { if (!input.value.trim()) return; send("atlas.mark", { map: s.map, x: s.x, y: s.y, text: input.value.trim(), private: mine.checked }, (r) => { if (!r.ok) toast(t("That did not work."), true); }); input.blur(); close(); };
    input.addEventListener("keydown", (e) => { if (e.key === "Enter") save(); });
    kids = [input, h("div", { class: "row" }, h("label", { class: "row grow small" }, mine, t("Only for me##marker")), btn(t("Cancel"), () => { input.blur(); close(); }, "sm"), btn(t("Save"), save, "sm primary"))];
  } else if (s && s.type === "mark") {
    const k = (m.marks || []).find((x) => x.id === s.id);
    if (k) kids = [head(k.text, tf("From %s", k.by)), k.mine ? btn(t("Remove"), () => { send("atlas.unmark", { id: k.id }); close(); }, "sm", "x") : null];
  } else if (s && s.type === "area") { const a = (m.areas || [])[s.i]; if (a) kids = [head(a.name), maps(a.opens)]; }
  else if (s && s.type === "board") {
    const list = (m.news && m.news.notices) || [];
    if (list.length) kids = [head(t("Notice board")), h("div", { class: "wm-goods" }, list.map((n) => h("div", { class: "wm-note" }, h("b", null, n.title), h("div", null, n.text), n.reward ? h("div", { class: "small muted" }, tf("Reward: %s", n.reward)) : null)))];
  }
  else if (s && s.type === "place") {
    const p = m.places.find((x) => x.id === s.id); const i = WM.info && WM.info.id === s.id ? WM.info : null;
    if (p) {
      kids = [head(i ? i.name : p.name, i ? [i.kind, i.hours].filter(Boolean).join(" · ") : ""), maps(p.opens)];
      if (i && i.page && S.state.wiki && S.state.wiki.on) kids.push(btn(t("More about it"), () => { S.tab = "wiki"; openWiki(i.page); }, "sm", "book-open"));
      if (i && p.shop) {
        if (i.purse) kids.push(h("div", { class: "small muted" }, tf("In your purse: %s", i.purse)));
        kids.push(i.goods.length ? h("div", { class: "wm-goods" }, i.goods.map((g) => h("div", { class: "row" }, h("span", { class: "grow" }, g.item, g.qty && g.qty !== "0" ? h("span", { class: "small muted" }, " × " + g.qty) : null), h("span", { class: "small" }, g.price),
          S.state.atlas.can_mark ? h("button", { class: "btn sm", type: "button", disabled: !g.buy, onclick: () => send("atlas.buy", { id: i.id, item: g.item, qty: 1 }, (r) => toast(r.ok ? t("The GM has been asked.") : t("That did not work."), !r.ok)) }, g.qty === "0" ? t("Sold out") : t("Buy")) : null)))
          : h("div", { class: "small muted" }, t("There is nothing for sale here right now.")));
      }
    }
  }
  c.replaceChildren(...kids.filter(Boolean)); c.style.display = kids.length ? "" : "none";
  const goods = c.querySelector(".wm-goods"); if (goods) goods.scrollTop = keep;
}
function fitAtlas() { const b = WM.box; return Math.min(b.clientWidth, b.clientHeight * WM.data.aspect); }   // width of the whole map
function layoutAtlas() {
  const b = WM.box; if (!b || !b.isConnected || !WM.data || !b.clientWidth) return;
  const fit = fitAtlas();
  if (WM.start) {                                  // first look: the map fills the box, the party in its middle
    WM.start = false; const p = WM.data.party && WM.data.party.x !== undefined ? WM.data.party : { x: 0.5, y: 0.5 };
    WM.k = Math.min(4, Math.max(b.clientWidth / fit, b.clientHeight / (fit / WM.data.aspect))); WM.fitted = WM.k <= 1.01;
    WM.x = b.clientWidth / 2 - p.x * fit * WM.k; WM.y = b.clientHeight / 2 - p.y * fit * WM.k / WM.data.aspect;
  }
  if (WM.fitted) { WM.k = 1; }
  const w = fit * WM.k; const hh = w / WM.data.aspect;
  if (WM.fitted) { WM.x = (b.clientWidth - w) / 2; WM.y = (b.clientHeight - hh) / 2; }
  WM.x = w <= b.clientWidth ? (b.clientWidth - w) / 2 : Math.min(0, Math.max(b.clientWidth - w, WM.x));
  WM.y = hh <= b.clientHeight ? (b.clientHeight - hh) / 2 : Math.min(0, Math.max(b.clientHeight - hh, WM.y));
  WM.inner.style.cssText = "width:" + w + "px;height:" + hh + "px;transform:translate(" + WM.x + "px," + WM.y + "px)";
  b.classList.toggle("far", WM.data.zoom === "all" && WM.names > 8 && WM.k < 1.6);
  thinAtlas(w, hh);
  for (const el of WM.pins.children) el.style.transform = "translate(" + (WM.x + el.dataset.x * w + +el.dataset.dx) + "px," + (WM.y + el.dataset.y * hh) + "px)";
}
// As on the big map (atlas/atlas_pins.gd): large places first, a small one without room is a dot or stays away until the map is zoomed in.
function thinAtlas(w, hh) {
  const key = [WM.data.id, Math.round(w), WM.pins.children.length].join();
  if (WM.thin === key && WM.thinData === WM.data) return;
  WM.thin = key; WM.thinData = WM.data;
  const zoom = WM.data.zoom || "all"; const boxes = []; const R = 15;
  const hits = (q) => boxes.some((o) => q[0] < o[2] && q[2] > o[0] && q[1] < o[3] && q[3] > o[1]);
  const list = [...WM.pins.children].sort((a, c) => a.dataset.rank - c.dataset.rank); const kept = [];
  for (const el of list) {
    const rank = +el.dataset.rank; const x = el.dataset.x * w + +el.dataset.dx; const y = el.dataset.y * hh; const g = R * (1 + [0, 0.15, 0.6, 1.3][rank]);
    const no = zoom !== "all" && rank > 0 && hits([x - g, y - g, x + g, y + g]);
    el.classList.toggle("dot", no && zoom === "dot"); el.classList.toggle("gone", no && zoom === "hide"); el.classList.remove("noname");
    if (!no) { boxes.push([x - R, y - R, x + R, y + R]); kept.push([el, x, y, rank]); }
  }
  if (zoom === "all") return;
  for (const [el, x, y, rank] of kept) {
    const n = el.querySelector(".wm-name"); if (!n) continue;
    const half = n.textContent.length * 3.4 + 4; const q = [x - half, y + R + 1, x + half, y + R + 17];
    if (rank > 0 && hits(q)) el.classList.add("noname"); else boxes.push(q);
  }
}
function moveAtlas(dx, dy) { WM.fitted = false; WM.x += dx; WM.y += dy; layoutAtlas(); }
function zoomAtlas(f, cx, cy) {
  const b = WM.box; if (cx === undefined) { cx = b.clientWidth / 2; cy = b.clientHeight / 2; }
  const k = Math.max(1, Math.min(10, WM.k * f)); const q = k / WM.k;
  WM.fitted = k <= 1; WM.x = cx - (cx - WM.x) * q; WM.y = cy - (cy - WM.y) * q; WM.k = k; layoutAtlas();
}
function toParty() {
  const b = WM.box; const p = WM.data.party; WM.fitted = false; WM.k = Math.max(WM.k, 3);
  const w = fitAtlas() * WM.k; WM.x = b.clientWidth / 2 - p.x * w; WM.y = b.clientHeight / 2 - p.y * w / WM.data.aspect; layoutAtlas();
}
window.addEventListener("resize", () => layoutAtlas());

function playerInit() {
  const ini = S.state.initiative;
  if (!ini.visible) return h("div", { class: "empty" }, h("b", null, t("No turn order shown")), t("The turn order appears here while the GM shows it on the TV."));
  const out = [h("div", { class: "h" }, ini.round ? tf("Round %d", ini.round) : t("Turn order"))];
  out.push(h("div", { class: "card list" }, ini.order.map((c) => h("div", { class: "item", style: c.current ? "background:var(--accent-dim)" : "" },
    h("div", { class: "grow" }, h("span", { class: c.kind + (c.dead ? " faint" : ""), style: c.dead ? "text-decoration:line-through" : "" }, c.name)),
    c.hp ? h("span", { class: "small muted" }, c.hp + " " + t("HP")) : null,
    c.current ? h("span", { class: "badge warn" }, t("now##turn")) : null))));
  return out;
}

// ================================================================== player: what we know (wiki stage 5)
// The list comes with the state (pages the group knows or heard of); a page is asked for with "wiki.page" and kept until
// its rev or state changes. Rumours show title and kind only. "New" = not opened since it was learned (localStorage).
const WK = { open: "", q: "", cache: {}, seen: (() => { try { return JSON.parse(localStorage.getItem("dmc_wiki_seen") || "{}"); } catch (e) { return {}; } })() };
function wikiIsNew(p) { return WK.seen[p.id] !== p.state; }
function openWiki(id) { WK.open = id; render(); const m = document.querySelector(".main"); if (m) m.scrollTop = 0; }
function playerWiki() {
  const wk = S.state.wiki || { pages: [], kinds: [] };
  const light = WK.open ? wk.pages.find((x) => x.id === WK.open) : null;
  if (WK.open && !light) WK.open = "";                     // no longer known
  return WK.open ? wikiPage(light) : wikiList(wk);
}
function wikiList(wk) {
  if (!wk.pages.length) return h("div", { class: "empty" }, h("b", null, t("Nothing known yet")), t("What your group learns in the game appears here."));
  const groups = wk.kinds.map((k) => {
    const rows = wk.pages.filter((p) => p.kind === k.key).map((p) =>
      h("button", { class: "item wiki-row", type: "button", "data-q": p.title.toLowerCase(), onclick: () => openWiki(p.id) },
        icon(k.icon), h("span", { class: "grow ell" + (p.state === "rumour" ? " muted" : "") }, p.title),
        p.state === "rumour" ? h("span", { class: "badge" }, t("Rumour")) : null,
        wikiIsNew(p) ? h("span", { class: "badge warn" }, t("New##wiki")) : null));
    return rows.length ? h("div", { class: "wiki-group" }, h("div", { class: "h" }, k.label), h("div", { class: "card list" }, rows)) : null;
  });
  const filter = (q) => {
    WK.q = q;
    document.querySelectorAll(".wiki-group").forEach((g) => {
      let any = false;
      g.querySelectorAll(".wiki-row").forEach((r) => { const on = !q || r.getAttribute("data-q").includes(q.toLowerCase()); r.style.display = on ? "" : "none"; any = any || on; });
      g.style.display = any ? "" : "none";
    });
  };
  const search = h("input", { type: "search", placeholder: t("Search …"), value: WK.q, oninput: (e) => filter(e.target.value) });
  if (WK.q) requestAnimationFrame(() => filter(WK.q));
  return [h("div", { class: "row", style: "margin-bottom:4px" }, icon("search"), search), groups];
}
function wikiPage(light) {
  const id = light.id;
  const back = h("div", { class: "row", style: "margin-bottom:8px" }, btn(t("Back"), () => { WK.open = ""; render(); }, "", "chevron-left"));
  const c = WK.cache[id];
  if (!c || c.state !== light.state || c.rev !== light.rev) {
    if (!WK.loading || WK.loading !== id) {
      WK.loading = id;
      send("wiki.page", { id }, (m) => { WK.loading = ""; WK.cache[id] = m.ok ? Object.assign(m.page, { state: light.state, rev: light.rev }) : { missing: true, state: light.state, rev: light.rev }; render(); },
        () => { if (WK.loading === id) WK.loading = ""; });
    }
    if (!c) return [back, h("div", { class: "empty" }, t("Loading …"))];
  }
  if (c.missing) return [back, h("div", { class: "empty" }, t("This page is not available."))];
  WK.seen[id] = light.state; localStorage.setItem("dmc_wiki_seen", JSON.stringify(WK.seen));
  const out = [back];
  const card = h("div", { class: "card md wiki-page" },
    h("div", { class: "row" }, icon(c.icon || "file-text"), h("div", { class: "grow" }, h("b", { class: "wiki-title" }, c.title), h("div", { class: "small muted" }, c.kind_label)),
      c.state === "rumour" ? h("span", { class: "badge" }, t("Rumour")) : null));
  out.push(card);
  if (c.state === "rumour") {
    card.appendChild(h("p", { class: "muted" }, t("You have only heard of it.")));
    if (c.rumour) card.appendChild(h("blockquote", { class: "rumour" }, "„" + c.rumour + "“"));
    return out;
  }
  if (c.pic) {
    const img = h("img", { alt: c.title });
    mediaImg("wikipic_" + id, "/api/media/wiki_pic/" + id + "?r=" + c.rev, img, false);
    card.appendChild(h("div", { class: "handout" }, img));
  }
  if (c.fields && c.fields.length) card.appendChild(h("div", { class: "wiki-fields" }, c.fields.map(([l, v]) => h("div", null, h("span", { class: "muted" }, l), h("b", null, v)))));
  if (c.text) {
    const box = markdown(c.text);
    box.querySelectorAll("[data-page]").forEach((a) => { a.onclick = () => openWiki(a.getAttribute("data-page")); });
    card.appendChild(box);
  }
  for (const g of c.links || []) {
    out.push(h("div", { class: "h" }, g.label), h("div", { class: "chips", style: "margin-bottom:10px" }, g.pages.map((x) => h("button", { class: "chip", type: "button", onclick: () => openWiki(x.id) }, x.title))));
  }
  return out;
}

// Minimal, escaping Markdown renderer for text handouts (headings, bold, italic, lists, paragraphs).
function markdown(src) {
  const box = h("div");
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  const inline = (s) => esc(s).replace(/⟦([A-Za-z0-9_-]{1,64})\|([^⟧]*)⟧/g, '<a class="wl" data-page="$1">$2</a>').replace(/\*\*(.+?)\*\*/g, "<b>$1</b>").replace(/(^|[^*])\*(?!\s)(.+?)\*/g, "$1<i>$2</i>").replace(/_(.+?)_/g, "<i>$1</i>");
  let html = ""; let list = false;
  for (const raw of String(src || "").replace(/\r/g, "").split("\n")) {
    const line = raw.trimEnd();
    const hm = line.match(/^(#{1,3})\s+(.*)$/);
    const li = line.match(/^\s*[-*]\s+(.*)$/);
    if (li) { if (!list) { html += "<ul>"; list = true; } html += "<li>" + inline(li[1]) + "</li>"; continue; }
    if (list) { html += "</ul>"; list = false; }
    const pic = line.trim().match(/^\{\{dmc-img:(\d+)\}\}$/);
    if (pic) { html += '<div class="handout" data-img="' + pic[1] + '"></div>'; continue; }
    if (hm) html += "<h" + (hm[1].length + 1) + ">" + inline(hm[2]) + "</h" + (hm[1].length + 1) + ">";
    else if (line.trim()) html += "<p>" + inline(line) + "</p>";
  }
  if (list) html += "</ul>";
  box.innerHTML = html;
  return box;
}

boot();
