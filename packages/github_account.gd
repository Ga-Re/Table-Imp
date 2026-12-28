class_name GitHubAccount
extends RefCounted
## The GitHub connection of the app (Settings → Developer): one personal access token, kept in the keychain (SyncSecrets),
## used to publish packages into the user's own public repositories. Both kinds of token work:
##   classic       "ghp_…"         scope public_repo (a prefilled link opens GitHub's form)
##   fine-grained  "github_pat_…"  "Contents: Read and write" (+ "Administration: Read and write" to make a repository
##                                 or set its topic) on the chosen repositories or on all of them
## The token itself is never in the settings or the workspace; the settings keep the account name only.

const API := "https://api.github.com"
const API_VERSION := "2022-11-28"
const SECRET_ID := "github-account"
const SETTING_LOGIN := "github_login"
const SETTING_KIND := "github_token_kind"
const CLASSIC_URL := "https://github.com/settings/tokens/new?scopes=public_repo&description=Table%20Imp"
const FINE_URL := "https://github.com/settings/personal-access-tokens/new?name=Table%20Imp&description=Publish%20Table%20Imp%20packages&contents=write&administration=write"


static func kind_of(token: String) -> String:
	var t := token.strip_edges()
	if t.begins_with("github_pat_"):
		return "fine"
	if t.begins_with("ghp_"):
		return "classic"
	return ""


static func connected() -> bool:
	return not login().is_empty() and not token().is_empty()


static func login() -> String:
	return str(App.get_setting(SETTING_LOGIN, ""))


static func kind() -> String:
	return str(App.get_setting(SETTING_KIND, ""))


static func token() -> String:
	return SyncSecrets.fetch(SECRET_ID, "token")


static func headers(tok: String = "") -> Array:
	var t := tok if not tok.is_empty() else token()
	return ["Authorization: Bearer " + t.strip_edges(), "Accept: application/vnd.github+json", "X-GitHub-Api-Version: " + API_VERSION]


## Check a token and keep it (await). -> {ok, login, kind, error (English)}
static func connect_token(tok: String) -> Dictionary:
	var t := tok.strip_edges()
	var k := kind_of(t)
	if k.is_empty():
		return {"ok": false, "login": "", "kind": "", "error": "This is not a GitHub token. It starts with “ghp_” or “github_pat_”."}
	var res: Dictionary = await SyncHttp.fetch_raw(API + "/user", HTTPClient.METHOD_GET, headers(t), PackedByteArray(), 30.0)
	if int(res["code"]) == 401:
		return {"ok": false, "login": "", "kind": k, "error": "GitHub refused the token (expired or wrong)."}
	if not bool(res["ok"]):
		return {"ok": false, "login": "", "kind": k, "error": "GitHub could not be reached. Check the internet connection."}
	var me: Variant = SyncHttp.json(res)
	var name := str((me as Dictionary).get("login", "")) if me is Dictionary else ""
	if name.is_empty():
		return {"ok": false, "login": "", "kind": k, "error": "GitHub could not be reached. Check the internet connection."}
	if k == "classic":
		var scopes := str((res["headers"] as Dictionary).get("x-oauth-scopes", "")).replace(" ", "").split(",", false)
		if not ("public_repo" in scopes or "repo" in scopes):
			return {"ok": false, "login": name, "kind": k, "error": "The token lacks the right “public_repo”. Make a new one with the link above."}
	SyncSecrets.put(SECRET_ID, "token", t)
	App.set_setting(SETTING_LOGIN, name)
	App.set_setting(SETTING_KIND, k)
	return {"ok": true, "login": name, "kind": k, "error": ""}


static func disconnect_account() -> void:
	SyncSecrets.remove(SECRET_ID, "token")
	App.set_setting(SETTING_LOGIN, "")
	App.set_setting(SETTING_KIND, "")


## One API call with the account (await). body: Dictionary/Array (JSON) or PackedByteArray (raw, content_type).
## -> {ok, code, data, headers, error (English)}
static func call_api(method: int, url: String, body: Variant = null, content_type: String = "application/json") -> Dictionary:
	var full := url if url.begins_with("https://") else API + url
	var h := headers()
	var bytes := PackedByteArray()
	if body is PackedByteArray:
		bytes = body
		h.append("Content-Type: " + content_type)
	elif body != null:
		bytes = JSON.stringify(body).to_utf8_buffer()
		h.append("Content-Type: application/json")
	var res: Dictionary = await SyncHttp.fetch_raw(full, method, h, bytes, 300.0)
	var data: Variant = SyncHttp.json(res)
	return {"ok": bool(res["ok"]), "code": int(res["code"]), "data": data, "headers": res["headers"],
		"error": "" if bool(res["ok"]) else error_text(int(res["code"]), data)}


## English message of a failed call (translated where shown).
static func error_text(code: int, data: Variant) -> String:
	var msg := str((data as Dictionary).get("message", "")).to_lower() if data is Dictionary else ""
	match code:
		0:
			return "GitHub could not be reached. Check the internet connection."
		401:
			return "GitHub refused the token (expired or wrong)."
		403:
			if msg.contains("rate limit"):
				return "GitHub allows no more requests right now. Please try again in an hour."
			return "The token may not do this here. A fine-grained token needs “Contents” and “Administration: Read and write” on this repository."
		404:
			return "Not found – or the token has no access to this repository."
	if code >= 500:
		return "GitHub has a problem right now. Please try again later."
	return I18n.t("GitHub refused it: %s") % (str((data as Dictionary).get("message", "")) if data is Dictionary else "HTTP %d" % code)


## The user's own public repositories, newest first (await). -> ["owner/name", …]
static func repositories() -> Array:
	var r: Dictionary = await call_api(HTTPClient.METHOD_GET, "/user/repos?visibility=public&affiliation=owner&sort=pushed&per_page=100")
	var out: Array = []
	if bool(r["ok"]) and r["data"] is Array:
		for x: Variant in r["data"]:
			if x is Dictionary and not bool((x as Dictionary).get("private", false)):
				out.append(str(x.get("full_name", "")))
	return out
