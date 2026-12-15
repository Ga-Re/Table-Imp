class_name RemoteAuth
extends RefCounted
## Pairing tokens of the LAN remote (128-bit random, URL-safe base64). Kept with the other secrets in the
## keychain store (SyncSecrets, target "remote", key "tokens"; isolated runs use the app settings backend):
##   gm     – the GM remote (full control). Shown only as QR code / link in the GM UI, revocable.
##   party  – party link: the device picks one of the party's characters.
##   chars  – {character id: token}: a link bound to one character.
## Tokens never appear in logs; compare() is constant-time.
## remotegap-fix: the web app proves it knows a token without sending it (resolve_proof: HMAC-SHA-256 over a fresh
## random challenge of the server) — the plain HTTP connection in the home network never carries a code.

const SECRET_TARGET := "remote"
const SECRET_KEY := "tokens"

var gm := ""
var party := ""
var chars: Dictionary = {}
var _loaded := false
## Tests: keep tokens in memory only (no keychain / settings writes).
var volatile := false


static func new_token() -> String:
	var c := Crypto.new()
	var raw := c.generate_random_bytes(16)
	return Marshalls.raw_to_base64(raw).replace("+", "-").replace("/", "_").trim_suffix("=").trim_suffix("=")


static func compare(a: String, b: String) -> bool:
	var x := a.to_utf8_buffer()
	var y := b.to_utf8_buffer()
	var diff := x.size() ^ y.size()
	for i in maxi(x.size(), y.size()):
		var p := x[i] if i < x.size() else 0
		var q := y[i] if i < y.size() else 0
		diff |= p ^ q
	return diff == 0 and not a.is_empty()


func load_tokens() -> void:
	if _loaded:
		return
	_loaded = true
	if not volatile:
		var raw := SyncSecrets.fetch(SECRET_TARGET, SECRET_KEY)
		var d: Variant = JSON.parse_string(raw) if not raw.is_empty() else null
		if d is Dictionary:
			gm = str(d.get("gm", ""))
			party = str(d.get("party", ""))
			var c: Variant = d.get("chars", {})
			if c is Dictionary:
				for k in c:
					chars[str(k)] = str(c[k])
	var changed := false
	if gm.length() < 16:
		gm = new_token()
		changed = true
	if party.length() < 16:
		party = new_token()
		changed = true
	if changed:
		save()


func save() -> void:
	if volatile:
		return
	SyncSecrets.put(SECRET_TARGET, SECRET_KEY, JSON.stringify({"gm": gm, "party": party, "chars": chars}))


## Token of a character link (created on first use).
func character_token(character_id: String) -> String:
	load_tokens()
	if character_id.is_empty():
		return ""
	if not chars.has(character_id):
		chars[character_id] = new_token()
		save()
	return str(chars[character_id])


## New GM token: every paired GM remote loses access.
func revoke_gm() -> void:
	load_tokens()
	gm = new_token()
	save()


## New party + character tokens: every player device loses access.
func revoke_players() -> void:
	load_tokens()
	party = new_token()
	chars.clear()
	save()


## {role: "gm" | "party" | "player" | "", character_id}
func resolve(token: String) -> Dictionary:
	load_tokens()
	if token.length() < 16 or token.length() > 64:
		return {"role": "", "character_id": ""}
	var out := {"role": "", "character_id": ""}
	# check every token (no early exit: timing does not reveal which role matched)
	if compare(token, gm):
		out["role"] = "gm"
	if compare(token, party):
		out["role"] = "party"
	for cid in chars:
		if compare(token, str(chars[cid])):
			out["role"] = "player"
			out["character_id"] = str(cid)
	return out


const PROOF_PREFIX := "dmc-remote-auth:"


## Lower-case hex HMAC-SHA-256(token, PROOF_PREFIX + nonce) — what the web app sends as "proof".
static func proof_for(token: String, nonce: String) -> String:
	if token.is_empty() or nonce.is_empty():
		return ""
	var c := Crypto.new()
	return c.hmac_digest(HashingContext.HASH_SHA256, token.to_utf8_buffer(), (PROOF_PREFIX + nonce).to_utf8_buffer()).hex_encode()


## resolve() for a challenge answer: the token whose proof matches (every token is checked, constant-time compares).
func resolve_proof(nonce: String, proof: String) -> Dictionary:
	load_tokens()
	var out := {"role": "", "character_id": ""}
	var p := proof.to_lower()
	if nonce.length() < 16 or p.length() != 64:
		return out
	if compare(p, proof_for(gm, nonce)):
		out["role"] = "gm"
	if compare(p, proof_for(party, nonce)):
		out["role"] = "party"
	for cid in chars:
		if compare(p, proof_for(str(chars[cid]), nonce)):
			out["role"] = "player"
			out["character_id"] = str(cid)
	return out
