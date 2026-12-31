# remote/ — tablet remote (F4) + player phones (F7)

A small web app served from inside Table Imp over the local network. **Off by default**; switched on in
Play → TV tab → "REMOTE & PLAYER DEVICES" (setting `remote_enabled`, also starts it with the app).

| File | What |
|---|---|
| `remote.gd` | Autoload `Remote`: lifecycle, settings, LAN address, links, routes (HTTP + WebSocket handler), debounced state pushes |
| `remote_server.gd` | `RemoteServer`: TCPServer + HTTP/1.1 + WebSocket on one port, non-blocking IO. Accepting runs on a dedicated **accept thread** (remotegap; the only code touching the TCPServer, peers handed over through a mutex queue; polls ≈ every 46 µs while hot — 30 s after a start and while the QR dialog is open; remotegap-fix: an accepted connection no longer re-arms it — else ≈ 1.5 ms); connections serviced by a Timer that runs only while connections exist (every 50 ms, every tick for 3 s after traffic); all limits; a full server evicts the longest-idle keep-alive page connection |
| `remote_http.gd` | `RemoteHttp`: strict incremental request parser, response builder (Server: `Http.USER_AGENT`) |
| `remote_ws.gd` | `RemoteWs`: RFC 6455 handshake + frame codec |
| `remote_auth.gd` | `RemoteAuth`: 128-bit pairing tokens (GM / party / per character) in the keychain store (`SyncSecrets`, target `remote`) |
| `remote_api.gd` | `RemoteApi`: GM / player snapshots + commands (role separation lives here) |
| `remote_atlas.gd` | `RemoteAtlas`: world maps the GM released for the phones (`/api/media/atlas/<map>`, `/api/media/atlas_pic/<asset>`); the veil is drawn into the picture, unknown places are never sent. Independent of the TV |
| `remote_media.gd` | `RemoteMedia`: portraits / handout images (worker thread, WebP), map preview (one-shot SubViewport, layer 1), fog mask (PNG) |
| `remote_qr.gd` | `RemoteQr`: QR encoder (byte mode, EC level M, versions 1–10) → Image / ImageTexture |
| `remote_panel.gd`, `remote_qr_view.gd` | GM UI: section in the TV tab, QR code dialog |
| `remote_strings.gd` | `RemoteStrings`: texts of the web app (translated per app language) + Lucide icons |
| `web/` | `index.html`, `app.js`, `app.css`, `icon.svg` — no external resources, no build step. Served as ONE document: `Remote.page()` inlines CSS, JS and the icon (CSP allows exactly that script / style by sha256) |

Light or dark is chosen on each device (button in the head of the page; `dmc_mode` in localStorage, at first as the device is
set); the app's own design has no say in it. Colours are variables of `app.css`, `:root[data-mode="light"]` replaces them.

Links: `http://<LAN IPv4>:<port>/#k=<token>` (token in the fragment, never sent in a request line; the page moves it
to localStorage). remotegap-fix: the page never sends the code — it asks for a `challenge` and answers with
`proof` = hex HMAC-SHA-256(code, "dmc-remote-auth:" + nonce) (own SHA-256 in app.js: `crypto.subtle` exists only in
secure contexts); `Authorization: Bearer` / a plain `token` still work for older pages and tools. Roles: `gm` (full control),
`party` (picks a character of the running campaign), `player` (one character).

**A page load opens at most two connections** (remotegap): `GET /` (the bundled page, HTTP keep-alive) and the WebSocket,
which carries everything else. (Chromium browsers may add one speculative socket that never sends a request.)
WebSocket `/ws`: `{"type":"challenge"}` → `{"type":"challenge","nonce"}`; `{"type":"auth","proof"|"token","character"}` → `hello` (role, character_id, lang, strings, icons, party) +
`state`; `{"type":"cmd","id","cmd","args"}` → `ack`; `{"type":"pick","character"}` (party);
`{"type":"media","id","path":"/api/media/<kind>/<id>"}` → ONE binary message `[u32 id][u8 mime length][mime][bytes]` or
`{"type":"media","id","ok":false,"status"}` (same role rules as HTTP; ≤ 6 worked on per socket, up to 64 more WAIT in a per-socket queue — remotegap-fix — only a
socket flooding past that gets status 429; the page retries a 429 and never caches a refused answer). Pushes: `state`,
`strings` (with the texts, after a language switch), `revoked`.
HTTP for older pages / tools: `/app.js` `/app.css` `/icon.svg`, `/api/ping`, `/api/boot`, `/api/media/portrait/<id>`,
`/api/media/handout`, `/api/media/note_img/<n>` (integrate, wave 9: picture n of the note-text handout on the TV —
`RemoteApi.handout_view` replaces each resolvable picture of the note with a `{{dmc-img:n}}` line and sets `images`; only
pictures of the handout currently shown are served, decoded + WebP on a worker), `/api/media/map` (GM), `/api/media/fog` (GM).
**.local name**: a LAN start looks up this computer's mDNS name first (macOS `scutil --get LocalHostName`, Linux /
Windows `hostname`, worker thread) and listens when it is known or after 1.5 s (`Remote.is_starting()`; the TV tab says
"Starting …"), so the first request through `<name>.local` passes the Host check.

GM commands: `init.next|prev|end|hp|cond`, `fog.circle|region|all|reset|enabled`, `tv.pan|zoom|mode|blackout|freeze|initiative`,
`audio.bus|layer|map_sound|pad|music_next|music_pause|stop_all`, `scene.switch`, `level.show`, `handout.show|clear`,
`dice.roll`, `log.add`. Player commands: `roll` (public → TV + session log only if allowed; private rolls stay on
the phone), `hp`, `temp_hp` {value} and `death_save` {op: roll|success|fail|reset} (remotegap-fix; only with setting
`remote_allow_hp`, only the device's own character). Death saves follow SRD 5.2 (CC-BY-4.0), stored on the sheet as
`death_saves: {success, fail}` (cleared as soon as the character has HP again); damage at 0 HP = one failure; the roll
is a GM-visible d20 in the dice history. The GM map state carries the party's live vision (`map.vision_on`, `map.vision`
= polygons in map px, ≤ 3000 points) so the tablet preview shows unexplored / explored / visible now like the TV.

Security: binds the LAN interface only (no 0.0.0.0), Host header must name this server — `<address>:<port>`, or this
Mac's own `<LocalHostName>.local:<port>` — for HTTP requests AND WebSocket upgrades (DNS rebinding), WebSocket Origin
must be same-origin, CSP built from the server's own address (never from Host), head bytes printable ASCII + HTAB with
CR/LF only as CRLF, per-connection rate limit (25/s, burst 60; EVERY WebSocket frame costs a token, + 1 per 4 KB),
per-poll read budgets (HTTP 76 KB, paired WebSocket 16 KB, 64 frames), a WebSocket without a code may send at most
8 frames / 4 KB (else closed 1008 — remotegap-fix: NOT counted as a failed pairing, so one misbehaving device cannot
lock its own address out), WebSocket upgrades per address are a token bucket (4 / s, burst 12 → 429, never a block),
48 connections / 12 per address, 12 WRONG codes per minute block the address for 2 minutes, bounded sizes and timeouts
everywhere. Plain HTTP (no TLS — browsers trust no certificate for a home-network address); the TV tab says so.
Role scope: the party = active characters of the RUNNING campaign (nothing runs → nobody); handout / turn order /
scene title reach phones only while the player display is open (or the GM switched on **"Phones also without the
player display"**, setting `remote_phones_without_tv`, default off), not blacked out and not covered by the Ready / calibration screen (remotegap-fix; `RemoteApi.tv_shows_content()`),
and only for characters of the running campaign. A handout the GM gave to ONE player (dropped on the character or its menu)
goes to that phone only, also without the player display, until it is taken back or the app closes. Death saves are written
in one place for phone, sheet and fight (`RemoteApi.death_save`, `set_death_saves`). During a GM level peek the phones follow the TV's level (the party's;
playgap) — nothing of the peek level reaches them; the GM tablet marks the TV's level (`levels[].tv`, `map.tv_level`). The QR dialog lists one
campaign's character codes (running campaign, else a campaign picker).

Tests: `tests/remote_test.gd`, `tests/remote_fix_test.gd` (floods, party scope, bursts, TV gate, Host / CR-LF),
`tests/remotegap_test.gd` (bundle + CSP hashes, WebSocket boot / media, 20-phone burst via `tests/remotegap_burst.py`
— 20 page loads inside 40 ms, plus a counter-check that a 250 ms accept poll loses phones (remoteburst),
real-browser page load in headless Edge, phones without the TV, TV level, .local before listening, exhaustion labels);
`tests/remotegap_fix_test.gd` (Ready / calibration cover, temp HP, death saves, live vision, pre-auth policy, HMAC proof
cross-checked with python + the page's JS under node, media queue, hot polling); visual drivers `tests/remotegap_fix_shot.gd`,
`tests/remotegap_shot.gd` (web pages through `tests/remotegap_cdp_shot.py`, real time over DevTools);
visual drivers `tests/remote_shot.gd`, `tests/remote_fix_shot.gd`; live instance for curl `tests/remote_live_driver.gd`;
independent QR decode `tests/remote_qr_decode.swift` (macOS CoreImage); repeated bursts with accept-thread statistics
`tests/remoteburst_test.gd` (`DMC_RB_RUNS`, `DMC_RB_MODE=hot|cold|legacy|idle`, `DMC_RB_SPREAD` ms, `DMC_RB_HOT_US`).

Burst limit (remoteburst): Godot's `TCPServer` listens with a fixed backlog of 8 (≈ 8–12 waiting connections on
macOS; no API to raise it). The accept thread drains it every ≈ 46 µs while hot, but the OS sometimes does not run the
thread for a few ms (≈ every 2 s on an idle Mac, far more often under CPU load; `RemoteServer.max_pause_us` /
`pauses_over_1ms`). More than ≈ 8–12 connections inside such a pause are reset by the kernel — a synthetic 0-ms
burst of 20 loopback phones can hit that; phones of a real table cannot (people scan codes seconds apart, reconnects
are jittered over ≈ 0.8 s, a reset WebSocket reconnects by itself). The server's own limits are not involved.

### Isometric maps (wave 11, KEY iso)

The GM map snapshot (`RemoteApi._gm_map`) carries `iso` (bool). The phone's fog-circle preview draws an ellipse on iso
maps (r · √½ wide, half as high — the floor circle `Play.reveal_cells` reveals). The map picture itself (grid included)
comes from the TV render as before.
