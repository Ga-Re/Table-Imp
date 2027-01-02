extends Node
## Autoload `NotesSync`: two-way Markdown notes sync with external apps and services, so the notes can be
## edited on the go: a synced folder (Obsidian, iCloud Drive, Dropbox, Google Drive, OneDrive, Syncthing …),
## a WebDAV server (Nextcloud …), a GitHub repository, Notion or Joplin.
##
## Targets are persisted in <workspace>/notes/sync_targets.json:
##   {id, provider: "folder"|"webdav"|"github"|"notion"|"joplin", name, enabled, campaign, tag, config: {…},
##    last_sync: ISO string, last_result: {ok, summary, errors: Array, guard: bool}}
## Secrets (config.token of Notion / Joplin / GitHub, the WebDAV password) are NOT written to that file: they live in the macOS
## keychain or the app settings of this computer (see sync/sync_secrets.gd), keyed by target id.
## Old files with plain tokens are migrated on load. In memory, `config` holds the token as before.
##   campaign : "" = all notes, otherwise only notes of that campaign are newly sent to the target
##   tag      : "" or a tag; only notes carrying it are newly sent (one-way targets)
## Per-target state lives in <workspace>/cache/sync/<target id>/ (see sync/sync_engine.gd).
##
## A sync run handles the targets one after another: blocking providers (folder, WebDAV) run on
## a worker thread, HTTP providers as coroutines. Afterwards Notes.rescan() is called.
##
## RETIRED providers (wave 7): "apple" (Apple Notes) is no longer offered. Existing targets are kept but disabled
## and shown with an explanation (one-time toast); they never sync again and can only be removed.
##
## INBOX: notes that arrive through a sync into the inbox (type "inbox", e.g. files dropped into an "Inbox"
## folder of a target on the go) are remembered as NEW until opened or assigned
## (<workspace>/cache/sync/inbox_new.json); their number is shown as a badge on the Notes sidebar entry.

signal sync_started
## result: {ok, pushed, pulled, merged, conflicts, deleted, adopted, renamed, errors: Array,
##          warnings: Array, guard: bool, targets: {target_id: result}}
signal sync_finished(result: Dictionary)
## Target list or a target's status changed.
signal targets_changed
## The set of unresolved conflicts changed.
signal conflicts_changed
## The set of new (unseen) inbox notes changed.
signal inbox_changed

## `title` and `text` are English source strings: translate them where they are shown
## (provider_title() / provider_text()).
const PROVIDERS: Array[Dictionary] = [
	{"id": "obsidian", "title": "Obsidian", "icon": "book-open", "limited": false,
		"text": "An Obsidian vault, set up for you: wiki pages look like in Table Imp (info box, GM box, stat blocks), templates for new pages, NPCs you can change and copy on the go. Full two-way sync."},
	{"id": "folder", "title": "Cloud folder / Obsidian", "icon": "folder", "limited": false,
		"text": "A folder of Markdown files that your cloud syncs to your phone: iCloud Drive, an Obsidian vault, Dropbox, Google Drive, OneDrive, Syncthing. Detected automatically. Recommended – full two-way sync."},
	{"id": "webdav", "title": "WebDAV (Nextcloud …)", "icon": "globe", "limited": false,
		"text": "A folder on a WebDAV server: Nextcloud, ownCloud, Synology, Koofr, mailbox.org. No desktop client needed; edit on the go with the Nextcloud app, Nextcloud Notes or any WebDAV Markdown editor."},
	{"id": "github", "title": "GitHub repository", "icon": "code", "limited": false,
		"text": "A folder in a private GitHub repository. Every change is a commit (full history). Edit on the go in the browser (github.dev), Working Copy or GitJournal."},
	{"id": "notion", "title": "Notion", "icon": "database", "limited": false,
		"text": "A Notion database through the official API. Two-way; Notion reformats some Markdown."},
	{"id": "joplin", "title": "Joplin", "icon": "notebook-pen", "limited": false,
		"text": "A Joplin notebook through the local Web Clipper service. Joplin has to be running on this computer."},
	{"id": "legendkeeper", "title": "LegendKeeper", "icon": "map", "limited": false,
		"text": "A LegendKeeper project through its official API (needs a paid plan). Two-way: notes become pages, wiki fields become page fields, GM boxes become secrets, world maps become maps with pins."},
]
## Providers that are no longer offered. Their targets stay visible (disabled) so the user can remove them.
const RETIRED := {
	"apple": {"title": "Apple Notes", "icon": "file-text",
		"text": "Apple Notes is no longer offered as a sync target: Apple has no interface for it, the transfer was lossy and changes did not come back reliably. This target is switched off; your notes are unchanged on both sides. For editing on the go, use an iCloud Drive or Obsidian folder instead."},
}
## How note folders (Notes.list_folders) are mapped per provider — English source, shown translated
## in the target editor (see folder_info()).
const FOLDER_INFO := {
	"obsidian": "Note folders are mirrored as sub-folders in both directions, like a cloud folder. The folder “_Table_Imp” in the notes folder holds the templates and the pictures of the info boxes; it is not synced as notes.",
	"folder": "Note folders are mirrored as sub-folders in both directions: a note you move into a folder here moves in the target and vice versa, new folders (also empty ones) appear on both sides. They sit below the fixed layout folders (Notes, NPCs, Sessions …).",
	"webdav": "Same layout as a cloud folder: note folders become sub-folders on the server in both directions, also empty ones. Deleted notes are moved into the hidden “.trash” folder on the server.",
	"github": "Same layout as a cloud folder: note folders become sub-folders in the repository in both directions. Git cannot store empty folders, so an empty folder is kept with an empty “.gitkeep” file. Deleted notes stay in the commit history.",
	"notion": "Note folders: a Notion database is flat, so the folder path is kept in a text property named “Folder” (added automatically if possible). Changing it in Notion moves the note here. Empty folders are not transferred.",
	"joplin": "Note folders become nested sub-notebooks of the notebook, in both directions. Folders with the same name from different campaigns share one sub-notebook; empty folders are not transferred.",
	"legendkeeper": "Folders become pages with sub-pages, in both directions (same layout as a cloud folder: Notes, NPCs, Sessions …). A page with sub-pages and text of its own is a note and a folder at the same time. Further tabs of a page appear as sections at the end of the note.",
}
const SETTING_ON_START := "notes_sync_on_start"
const SETTING_ON_FOCUS := "notes_sync_on_focus"
const AUTO_MIN_INTERVAL := 120          # seconds between automatic runs
const LOG_MAX := 400

var _targets: Array[Dictionary] = []
var _syncing := false
var _engine: SyncEngine = null           # of the running target
var _left := false                       # the workspace changed during the running sync: it stops
var _last_auto := 0
var _log: PackedStringArray = PackedStringArray()
var _conflicts: Array[Dictionary] = []
var _remote_files: Dictionary = {}       # note_id -> absolute path inside a folder target
var _resolve_pending: Dictionary = {}    # target ids waiting for a follow-up sync
var _resolve_timer: Timer
var _last_auto_error := ""
var _secrets_loaded: Dictionary = {}     # target id -> true once config secrets were fetched
var _secret_cache: Dictionary = {}       # "<target id>:<key>" -> value known to be stored
var _inbox_new: Dictionary = {}          # note id -> {target, title, at}: inbox notes received, not yet seen


func _ready() -> void:
	_resolve_timer = Timer.new()
	_resolve_timer.one_shot = true
	_resolve_timer.wait_time = 0.8
	_resolve_timer.timeout.connect(_sync_resolved)
	add_child(_resolve_timer)
	App.workspace_leaving.connect(_on_workspace_leaving)
	App.workspace_changed.connect(_reload)
	Notes.changed.connect(_on_note_changed)
	_reload()
	if not App.is_headless():
		get_window().focus_entered.connect(_on_window_focus)
		if bool(App.get_setting(SETTING_ON_START, false)):
			get_tree().create_timer(2.5).timeout.connect(_auto_sync)

# ================================================================ targets

## Configured sync targets (copies): [{id, provider, name, enabled, last_sync, last_result, campaign, tag, config}]
func targets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for t in _targets:
		_ensure_secrets(t)
		out.append(t.duplicate(true))
	return out


func get_target(id: String) -> Dictionary:
	for t in _targets:
		if t["id"] == id:
			_ensure_secrets(t)
			return t.duplicate(true)
	return {}


static func provider_info(provider_id: String) -> Dictionary:
	for p in PROVIDERS:
		if p["id"] == provider_id:
			return p
	if RETIRED.has(provider_id):
		var r: Dictionary = (RETIRED[provider_id] as Dictionary).duplicate()
		r["id"] = provider_id
		r["retired"] = true
		r["limited"] = false
		return r
	return {}


## True for providers that are no longer offered (their targets cannot sync any more).
## The picture of a provider: its line icon in `color`, or its own logo (Obsidian). dim: shown switched off.
static func provider_icon(provider_id: String, size: float, color: Color, dim: bool = false) -> TextureRect:
	if provider_id == "obsidian":
		return ObsidianLogo.rect(size, dim)
	return UI.icon_rect(str(provider_info(provider_id).get("icon", "cloud")), size, color)


static func is_retired(provider_id: String) -> bool:
	return RETIRED.has(provider_id)


## Translated display name of a provider (falls back to the id).
static func provider_title(provider_id: String) -> String:
	var p := provider_info(provider_id)
	return I18n.t(str(p["title"])) if p.has("title") else provider_id


## Translated one-paragraph description of a provider.
static func provider_text(provider_id: String) -> String:
	var p := provider_info(provider_id)
	return I18n.t(str(p["text"])) if p.has("text") else ""


## Translated explanation of how note folders are mapped for a provider ("" if unknown).
static func folder_info(provider_id: String) -> String:
	return I18n.t(str(FOLDER_INFO[provider_id])) if FOLDER_INFO.has(provider_id) else ""


## Create a target. opts: {enabled = true, campaign = "", tag = ""}
func add_target(provider_id: String, target_name: String, config: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var t := {
		"id": Store.new_id(), "provider": provider_id, "name": target_name.strip_edges(),
		"enabled": bool(opts.get("enabled", true)), "campaign": str(opts.get("campaign", "")), "tag": str(opts.get("tag", "")),
		"config": config.duplicate(true), "last_sync": "", "last_result": {},
	}
	if provider_id == "webdav":
		clean_webdav_config(t["config"], true)
	if str(t["name"]).is_empty():
		t["name"] = provider_title(provider_id)
	_secrets_loaded[t["id"]] = true
	_targets.append(t)
	_save_targets()
	targets_changed.emit()
	return t.duplicate(true)


## Store changes of an existing target (matched by id).
func save_target(target: Dictionary) -> void:
	for i in _targets.size():
		if _targets[i]["id"] == target.get("id", ""):
			_ensure_secrets(_targets[i])
			var fresh := _normalize(target.duplicate(true))
			if str(fresh["provider"]) == "webdav":
				clean_webdav_config(fresh["config"], true)
			for key in SyncSecrets.KEYS:              # a caller that left a secret out keeps the stored one
				if not (fresh["config"] as Dictionary).has(key) and (_targets[i]["config"] as Dictionary).has(key):
					fresh["config"][key] = _targets[i]["config"][key]
			_targets[i] = fresh
			_secrets_loaded[fresh["id"]] = true
			_save_targets()
			_refresh_caches()
			targets_changed.emit()
			conflicts_changed.emit()
			return


func set_enabled(target_id: String, on: bool) -> void:
	for t in _targets:
		if on and t["id"] == target_id and is_retired(str(t["provider"])):
			App.toast(I18n.t(str(RETIRED[t["provider"]]["text"])), "warning")
			return
		if t["id"] == target_id and bool(t["enabled"]) != on:
			t["enabled"] = on
			_save_targets()
			_refresh_caches()
			targets_changed.emit()


## Remove a target and its local sync state. Files/notes on the remote side are left untouched.
func remove_target(target_id: String) -> void:
	for i in _targets.size():
		if _targets[i]["id"] == target_id:
			_forget_secrets(_targets[i])
			_targets.remove_at(i)
			Store.remove_recursive(state_dir(target_id))
			_save_targets()
			_refresh_caches()
			targets_changed.emit()
			conflicts_changed.emit()
			return


func state_dir(target_id: String) -> String:
	return App.cache_dir("sync").path_join(target_id)


## Provider instance for a target dict (or {provider, config}). null for unknown providers.
func make_provider(target: Dictionary) -> SyncProvider:
	var cfg: Dictionary = target.get("config", {})
	var live := _live(str(target.get("id", "")))
	if not live.is_empty():
		_ensure_secrets(live)
		for key in SyncSecrets.KEYS:                  # copies made before the secrets were loaded
			if str(cfg.get(key, "")).is_empty() and not str(live["config"].get(key, "")).is_empty():
				cfg = cfg.duplicate()
				cfg[key] = live["config"][key]
	match str(target.get("provider", "")):
		"folder":
			return FolderProvider.new(cfg)
		"obsidian":
			return ObsidianProvider.new(cfg)
		"webdav":
			return WebDavProvider.new(cfg)
		"github":
			return GitHubProvider.new(cfg)
		"notion":
			return NotionProvider.new(cfg)
		"joplin":
			return JoplinProvider.new(cfg)
		"legendkeeper":
			return LegendKeeperProvider.new(cfg)
	return null


## Connection test for the target editor. Awaitable. -> {ok, error, info}
func test_config(provider_id: String, config: Dictionary) -> Dictionary:
	var provider := make_provider({"provider": provider_id, "config": config})
	if provider == null:
		return {"ok": false, "error": tr("Unknown provider."), "info": ""}
	var res: Variant
	if provider.capabilities().get("threaded", false):
		res = await _in_thread(func() -> Variant: return provider.call("check"))
	else:
		res = await provider.check()
	if res is Dictionary:
		return res
	return {"ok": false, "error": tr("The connection test could not be completed."), "info": ""}

# ================================================================ sync

func is_syncing() -> bool:
	return _syncing


## For everything that changes the workspace folder: true (with a message) while a sync runs, then do not change it.
func blocks_workspace_change() -> bool:
	if _syncing:
		App.toast(tr("A sync is running. Change the workspace when it has finished."), "warning")
	return _syncing


## The workspace changes anyway: the running sync finishes its current note, saves its state (in the old workspace) and ends.
func _on_workspace_leaving() -> void:
	if not _syncing:
		return
	_left = true
	if _engine != null:
		_engine.cancelled = true


func _stopping() -> bool:
	return _left or Store.quitting()


## Run all enabled targets (or one, even if disabled). Non-blocking; emits sync_finished.
func sync_now(target_id: String = "") -> void:
	_start(target_id, false, false)


## Like sync_now for one target, but skips the mass-delete guard (after the user confirmed).
func sync_forced(target_id: String) -> void:
	_start(target_id, true, false)


func enabled_count() -> int:
	var n := 0
	for t in _targets:
		if t["enabled"] and not is_retired(str(t["provider"])):
			n += 1
	return n


func _start(target_id: String, force: bool, auto: bool) -> void:
	if Store.quitting():
		return
	if _syncing:
		if not auto:
			App.toast(tr("A sync is already running."))
		return
	var list: Array[Dictionary] = []
	for t in _targets:
		if is_retired(str(t["provider"])):
			if t["id"] == target_id and not auto:
				App.toast(I18n.t(str(RETIRED[t["provider"]]["text"])), "warning")
			continue
		if (target_id.is_empty() and t["enabled"]) or t["id"] == target_id:
			list.append(t)
	_last_auto = int(Time.get_unix_time_from_system())
	if list.is_empty():
		if not auto:
			App.toast(tr("No sync target is active yet. Set one up under Notes → Sync targets."), "warning")
			sync_started.emit()
			var empty := SyncEngine.new_result()
			empty["targets"] = {}
			sync_finished.emit(empty)
		return
	_syncing = true
	_left = false
	sync_started.emit()          # views flush pending edits synchronously here
	_run(list, force, auto)


func _run(list: Array[Dictionary], force: bool, auto: bool) -> void:
	var total := SyncEngine.new_result()
	total["targets"] = {}
	if not Notes.unreadable_files().is_empty():
		Notes.rescan()                               # perhaps they can be read by now
	var layout_data := layout_snapshot()
	for t in list:
		var res := await _run_target(t, force, layout_data)
		if _stopping():
			_end_stopped(total)
			return
		total["targets"][t["id"]] = res
		for k in ["pushed", "pulled", "merged", "conflicts", "deleted", "adopted", "renamed", "moved", "img_sent", "img_received"]:
			total[k] = int(total[k]) + int(res.get(k, 0))
		(total["img_problems"] as Array).append_array(res.get("img_problems", []))
		for e in res.get("errors", []):
			total["errors"].append("%s: %s" % [t["name"], e])
		for w in res.get("warnings", []):
			total["warnings"].append("%s: %s" % [t["name"], w])
		if res.get("guard", false):
			total["guard"] = true
		for nn in res.get("new_notes", []):
			if nn is Dictionary and str(nn.get("type", "")) == "inbox":
				_inbox_new[str(nn["id"])] = {"target": str(t["name"]), "title": str(nn.get("title", "")), "at": Store.now_iso()}
		if WikiMerge.merged() and not bool(t.get("wiki_merge_seen", false)) and not bool(res.get("guard", false)):
			# the first run after the wiki merge sends every page once more (new fields, typed links as [[links]])
			t["wiki_merge_seen"] = true
			(res["notices"] as Array).append(tr("First sync after the wiki merge: every entry was sent once more – with its template and fields, links as [[Title]]. That is expected; afterwards only changes travel."))
		t["last_sync"] = Store.now_iso()
		t["last_result"] = {"ok": bool(res.get("ok", false)), "summary": summarize(res), "errors": (res.get("errors", []) as Array).duplicate(),
			"warnings": (res.get("warnings", []) as Array).size(), "guard": bool(res.get("guard", false)),
			"notices": (res.get("notices", []) as Array).duplicate(),
			"img_sent": int(res.get("img_sent", 0)), "img_received": int(res.get("img_received", 0)),
			"img_problems": (res.get("img_problems", []) as Array).duplicate(true)}
		_append_log(t, res)
	total["ok"] = (total["errors"] as Array).is_empty()
	_save_targets()
	_syncing = false
	Notes.rescan()
	if WikiMerge.merged() and int(total["pulled"]) > 0:
		WikiMigrate.upgrade_all_pages()          # a text population edited in a target becomes the number again
	_refresh_caches()
	_save_inbox()
	targets_changed.emit()
	conflicts_changed.emit()
	sync_finished.emit(total)
	_announce(total, auto)


## The run was cut short. Everything after the notes belongs to the workspace it was started in, so none of it is done.
func _end_stopped(total: Dictionary) -> void:
	_syncing = false
	if Store.quitting():
		return
	total["ok"] = false
	total["errors"].append(tr("The sync was stopped because the workspace was changed."))
	App.toast(str(total["errors"][-1]), "warning")
	sync_finished.emit(total)


func _run_target(t: Dictionary, force: bool, layout_data: Dictionary) -> Dictionary:
	var provider := make_provider(t)
	if provider == null:
		var bad := SyncEngine.new_result()
		bad["ok"] = false
		bad["errors"].append(tr("Unknown provider “%s”.") % t.get("provider", ""))
		return bad
	var engine := SyncEngine.new()
	engine.provider = provider
	engine.layout = SyncLayout.new(layout_data)
	engine.workspace = App.workspace
	engine.state_dir = state_dir(str(t["id"]))
	engine.force = force
	engine.default_campaign = str(t.get("campaign", ""))
	engine.folder_scopes = _folder_scopes(t, layout_data)
	engine.locals = _scoped_locals(t)
	engine.locals_incomplete = _unlisted_notes(engine.locals, _read_state(str(t["id"])))
	engine.wiki_links = SyncEngine.wiki_links_snapshot()      # wiki merge: typed links ↔ [[links]] in the target
	var obsidian := provider as ObsidianProvider
	var snippet := Callable()
	if obsidian != null:
		# the vault follows the app (templates, look), and every page gets what it shows there (thread-safe snapshot)
		var moved := ObsidianVault.migrate(t.get("config", {}))
		if not moved.is_empty():
			t["config"] = moved
		obsidian.pages = ObsidianPages.snapshot(engine.locals.keys(), bool((t.get("config", {}) as Dictionary).get("npc", true)))
		snippet = ObsidianVault.refresh(t.get("config", {}), ObsidianVault.worlds_for(str(t.get("campaign", ""))), obsidian.pages)
		obsidian.decor_state_path = state_dir(str(t["id"])).path_join("obsidian.json")
	var res: Variant
	_engine = engine
	if provider.capabilities().get("threaded", false):
		res = await _in_thread(func() -> Variant:
			var done: Variant = engine.call("run")
			if snippet.is_valid() and not engine.cancelled:
				snippet.call()                       # after the notes: they do not wait for the pictures
			return done)
	else:
		res = await engine.run()
	_engine = null
	if _stopping():
		return res if res is Dictionary else SyncEngine.new_result()
	if res is Dictionary and provider is LegendKeeperProvider and bool((t.get("config", {}) as Dictionary).get("maps", true)) \
			and not bool(res.get("guard", false)) and (provider as LegendKeeperProvider).listed():
		# second step: the world maps with their places as pins (needs the pages the notes step just made)
		var lm := LkMaps.new()
		lm.provider = provider
		lm.state_dir = state_dir(str(t["id"]))
		lm.res = res
		lm.stopping = _stopping
		await lm.run(LkMaps.worlds_for(t))
	if res is Dictionary and obsidian != null and not bool(res.get("guard", false)) and not _stopping():
		await _obsidian_after(t, obsidian, res)
	if _stopping():
		return res if res is Dictionary else SyncEngine.new_result()
	if res is Dictionary and not bool(res.get("guard", false)):
		# wiki merge: what came in joins the wiki; copies of people pages get their own NPC / sheet (all targets)
		var new_ids: Array = []
		for nn: Variant in res.get("new_notes", []):
			if nn is Dictionary:
				new_ids.append(str(nn["id"]))
		if not new_ids.is_empty() and WikiMerge.merged():
			Notes.rescan()
			var made := WikiMerge.after_sync(new_ids)
			if made > 0:
				res["log"].append(tr("+ %d entries got their own NPC or character sheet") % made)
	if res is Dictionary:
		return res
	var broken := SyncEngine.new_result()
	broken["ok"] = false
	broken["errors"].append(tr("The sync was interrupted unexpectedly."))
	return broken


## Obsidian target, after the notes: the pages get their info boxes and stat blocks; what was changed there on an
## NPC (portrait, stat block, actions) is applied, and NPC pages made or copied there get their NPC.
func _obsidian_after(t: Dictionary, provider: ObsidianProvider, res: Dictionary) -> void:
	var tid := str(t["id"])
	var state := _read_state(tid)
	await _in_thread(func() -> Variant:
		provider.refresh(state)
		return true)
	if _stopping():
		return
	var new_ids: Array = []
	for nn: Variant in res.get("new_notes", []):
		if nn is Dictionary:
			new_ids.append(str(nn["id"]))
	if provider.incoming.is_empty() and new_ids.is_empty():
		return
	Notes.rescan()
	var ap := ObsidianPages.apply(provider.incoming, provider.fresh, new_ids, t.get("config", {}))
	for p: String in ap["problems"]:
		res["warnings"].append(p)
		res["log"].append("! " + p)
	if int(ap["created"]) > 0:
		res["log"].append((tr("+ %d NPC made from a page in Obsidian") if int(ap["created"]) == 1 else tr("+ %d NPCs made from pages in Obsidian")) % int(ap["created"]))
	if int(ap["changed"]) > 0:
		res["log"].append((tr("↓ %d NPC changed in Obsidian") if int(ap["changed"]) == 1 else tr("↓ %d NPCs changed in Obsidian")) % int(ap["changed"]))
	if int(ap["created"]) + int(ap["changed"]) == 0:
		return
	# show the result at once (the new NPC's stat block, the monster's proper name)
	var ids: Array = _scoped_locals(t).keys()
	for id: String in new_ids:
		if not ids.has(id):
			ids.append(id)
	provider.pages = ObsidianPages.snapshot(ids, bool((t.get("config", {}) as Dictionary).get("npc", true)))
	provider.incoming = {}
	await _in_thread(func() -> Variant:
		provider.refresh(state)
		return true)


## Notes roots whose empty folders a target mirrors: its campaign (or everything); none for
## tag-scoped targets, which only ever send selected notes.
func _folder_scopes(t: Dictionary, layout_data: Dictionary) -> Array:
	if not str(t.get("tag", "")).strip_edges().is_empty():
		return []
	var campaign := str(t.get("campaign", ""))
	if not campaign.is_empty():
		return [campaign]
	var out: Array = [""]
	out.append_array(layout_data.keys())
	return out


## Run a blocking callable on the worker pool without blocking the UI (it must not use nodes: they may be gone on quit).
func _in_thread(fn: Callable) -> Variant:
	return await Store.run_async(fn, "notes sync")


## Snapshot of Campaigns for SyncLayout (thread-safe plain data).
func layout_snapshot() -> Dictionary:
	var data := {}
	for c in Campaigns.list_campaigns():
		var sessions := {}
		for s in Campaigns.list_sessions(c["id"]):
			var scenes := {}
			for sc in Campaigns.list_scenes(c["id"], s["id"]):
				scenes[sc["id"]] = {"order": Store.i(sc.get("order", 0)), "title": str(sc.get("title", ""))}
			sessions[s["id"]] = {"number": Store.i(s.get("number", 0)), "title": str(s.get("title", "")), "scenes": scenes}
		data[c["id"]] = {"name": str(c.get("name", "")), "sessions": sessions}
	return data


## Notes that belong to a target: everything in its scope plus everything already synced with it
## (so narrowing the scope never deletes notes on the remote side).
func _scoped_locals(t: Dictionary) -> Dictionary:
	var tracked: Dictionary = _read_state(str(t["id"]))
	var campaign := str(t.get("campaign", ""))
	var tag := str(t.get("tag", "")).strip_edges().to_lower()
	# a campaign target also carries the wiki of the campaign's world (its pages are general notes of no campaign)
	var world := str(Campaigns.get_campaign(campaign).get("world_id", "")) if not campaign.is_empty() else ""
	var out := {}
	for e in Notes.list_notes():
		var inside := campaign.is_empty() or str(e["campaign"]) == campaign \
			or (not world.is_empty() and str(e["campaign"]).is_empty() and Wiki.world_id_of(e) == world)
		if inside and not tag.is_empty():
			inside = false
			for tg in e.get("tags", []):
				if str(tg).to_lower() == tag:
					inside = true
					break
		if inside or tracked.has(e["id"]):
			out[e["id"]] = {"id": e["id"], "path": e["path"], "title": e["title"], "type": e["type"],
				"campaign": e["campaign"], "session": e["session"], "scene": e["scene"], "folder": str(e.get("folder", ""))}
	return out


## True when note files exist of which it is unknown which notes they are: unreadable and not in the index, or empty and not
## seen with text since the app started. An empty file whose name tells the note (<slug>-<id6>.md, or the title) joins
## `locals`, so the engine reports it. tracked: the notes of the sync state.
func _unlisted_notes(locals: Dictionary, tracked: Dictionary) -> bool:
	var missing := tracked.keys().filter(func(id: String) -> bool: return not locals.has(id))
	if missing.is_empty():
		return false
	var known := {}
	var unclear := false
	for e in Notes.list_notes("*"):
		known[str(e["path"])] = true
		if not e.has("blank") or tracked.has(e["id"]):
			continue
		var base := str(e["path"]).get_file().get_basename()
		var ids := missing.filter(func(id: String) -> bool: return base.ends_with("-" + id.right(6)) or base == str((tracked[id] as Dictionary).get("title", "")))
		if ids.size() != 1:
			unclear = true
			continue
		locals.erase(e["id"])
		locals[ids[0]] = {"id": ids[0], "path": e["path"], "title": e["title"], "type": e["type"],
			"campaign": e["campaign"], "session": e["session"], "scene": e["scene"], "folder": str(e.get("folder", ""))}
	for p in Notes.unreadable_files():
		if not known.has(p):
			unclear = true
	return unclear


## "2 sent, 1 received" … or "Everything up to date".
static func summarize(res: Dictionary) -> String:
	if not res.get("ok", true) and (res.get("errors", []) as Array).size() > 0 and int(res.get("pushed", 0)) + int(res.get("pulled", 0)) + int(res.get("deleted", 0)) + int(res.get("conflicts", 0)) == 0:
		return str(res["errors"][0])
	var parts := PackedStringArray()
	for def: Array in [["pushed", "%d sent"], ["pulled", "%d received"], ["merged", "%d merged"], ["deleted", "%d deleted"], ["renamed", "%d renamed"]]:
		if int(res.get(def[0], 0)) > 0:
			parts.append(I18n.t(str(def[1])) % int(res[def[0]]))
	if int(res.get("moved", 0)) > 0:
		parts.append(I18n.t("%d moved") % int(res["moved"]))
	# pictures (syncimg)
	var isent := int(res.get("img_sent", 0))
	if isent > 0:
		parts.append((I18n.t("%d picture sent") if isent == 1 else I18n.t("%d pictures sent")) % isent)
	var irecv := int(res.get("img_received", 0))
	if irecv > 0:
		parts.append((I18n.t("%d picture received") if irecv == 1 else I18n.t("%d pictures received")) % irecv)
	var iprob := (res.get("img_problems", []) as Array).size()
	if iprob > 0:
		parts.append((I18n.t("%d picture not synced") if iprob == 1 else I18n.t("%d pictures not synced")) % iprob)
	var c := int(res.get("conflicts", 0))
	if c > 0:
		parts.append((I18n.t("%d conflict") if c == 1 else I18n.t("%d conflicts")) % c)
	var e := (res.get("errors", []) as Array).size()
	if e > 0:
		parts.append((I18n.t("%d error") if e == 1 else I18n.t("%d errors")) % e)
	return ", ".join(parts) if not parts.is_empty() else I18n.t("Everything up to date")


func _announce(total: Dictionary, auto: bool) -> void:
	var errors: Array = total["errors"]
	if not errors.is_empty():
		# automatic runs do not repeat the same error over and over (e.g. while offline)
		if not auto or str(errors[0]) != _last_auto_error:
			App.toast(tr("Sync: %s") % errors[0], "error")
		_last_auto_error = str(errors[0])
		return
	_last_auto_error = ""
	if int(total["conflicts"]) > 0:
		App.toast(tr("Synced – %s. Open Notes → Sync targets to resolve conflicts.") % summarize(total), "warning")
	elif not auto or int(total["pushed"]) + int(total["pulled"]) + int(total["deleted"]) > 0:
		App.toast(tr("Notes synced: %s") % summarize(total), "success")

# ================================================================ auto sync

func _on_window_focus() -> void:
	if bool(App.get_setting(SETTING_ON_FOCUS, false)):
		_auto_sync()


func _auto_sync() -> void:
	if _syncing or enabled_count() == 0:
		return
	if int(Time.get_unix_time_from_system()) - _last_auto < AUTO_MIN_INTERVAL:
		return
	_start("", false, true)

# ================================================================ conflicts

## Unresolved conflicts: [{target_id, target_name, note_id, title, detected}]
func conflicts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in _conflicts:
		out.append(c.duplicate())
	return out


func has_conflict(note_id: String) -> bool:
	for c in _conflicts:
		if c["note_id"] == note_id:
			return true
	return false


## Both versions of a conflict in the target's remote form. -> {mine, theirs} ({} if gone)
func conflict_texts(target_id: String, note_id: String) -> Dictionary:
	var t := get_target(target_id)
	var theirs_path := state_dir(target_id).path_join("conflicts").path_join(note_id + ".md")
	if t.is_empty() or not FileAccess.file_exists(theirs_path) or not Notes.has_note(note_id):
		return {}
	var provider := make_provider(t)
	var frontmatter: bool = provider != null and provider.capabilities().get("frontmatter", false)
	var entry: Dictionary = Notes.get_note(note_id)
	var file := Store.read_text_checked(str(entry.get("path", "")))
	if not file["ok"]:
		return {}
	var mine := SyncEngine.remote_form(str(file["text"]), frontmatter, str(entry.get("title", "")))
	# syncimg: pictures in the target's form, so only real differences show (known pictures, no transfer)
	if SyncAttach.supports(provider) and SyncAttach.has_pictures(mine):
		var lay := SyncLayout.new(layout_snapshot())
		var att := SyncAttach.new(provider, App.workspace, state_dir(target_id), lay)
		var caps: Dictionary = provider.capabilities()
		var canon := lay.canonical_path(entry, caps.get("folders", false), caps.get("note_folders", false))
		mine = str(att.to_remote(mine, str(entry.get("path", "")), canon.get_base_dir(), note_id)["text"])
	return {"mine": mine, "theirs": SyncEngine.norm(Store.read_text(theirs_path))}


## choice: "mine" (my version wins) | "theirs" (the other version wins) | "both" (the other version
## is kept as a separate note, mine wins in the target). Applied by an automatic follow-up sync.
func resolve_conflict(target_id: String, note_id: String, choice: String) -> bool:
	if _syncing:
		await sync_finished
	var t := get_target(target_id)
	var data := SyncEngine.read_state(state_dir(target_id))
	if t.is_empty() or not (data["notes"].get(note_id) is Dictionary):
		return false
	var st: Dictionary = data["notes"][note_id]
	if choice == "both":
		var texts := conflict_texts(target_id, note_id)
		var local: Dictionary = Notes.get_note(note_id)
		if texts.is_empty() or local.is_empty():
			return false
		var provider := make_provider(t)
		var body := ""
		if provider != null and provider.capabilities().get("frontmatter", false):
			body = str(Notes.parse(str(texts["theirs"]))["body"])
		else:
			body = str(SyncProvider.split_title(str(texts["theirs"]))["body"])
		var copy: Dictionary = Notes.create_note(str(local["campaign"]), tr("%s (conflict %s)") % [local["title"], Store.today()], {
			"type": local["type"], "session": local["session"], "scene": local["scene"], "tags": (local["tags"] as Array).duplicate(),
			"player_visible": local["player_visible"], "body": body})
		# syncimg: the other version's pictures as local links (pictures the target already delivered)
		if SyncAttach.supports(provider) and SyncAttach.has_pictures(body) and not copy.is_empty():
			var att := SyncAttach.new(provider, App.workspace, state_dir(target_id), SyncLayout.new(layout_snapshot()))
			var fixed := att.to_local_known(body, str(copy.get("path", "")), str(st.get("remote_path", "")))
			if fixed != body:
				var full: Dictionary = Notes.get_note(str(copy.get("id", "")))
				if not full.is_empty():
					full["body"] = fixed
					Notes.save_note(full)
		choice = "mine"
	if choice != "mine" and choice != "theirs":
		return false
	st["resolve"] = choice
	SyncEngine.write_state(state_dir(target_id), data)
	_refresh_caches()
	conflicts_changed.emit()
	_resolve_pending[target_id] = true
	_resolve_timer.start()
	return true


func _sync_resolved() -> void:
	if _syncing:
		_resolve_timer.start()
		return
	var ids := _resolve_pending.keys()
	_resolve_pending.clear()
	if ids.size() == 1:
		_start(str(ids[0]), false, true)
	elif ids.size() > 1:
		_start("", false, true)

# ================================================================ helpers for views

## Absolute path of the note's file inside an enabled folder target ("" if it is not synced to one).
func remote_file_path(note_id: String) -> String:
	return str(_remote_files.get(note_id, ""))


func has_folder_target() -> bool:
	for t in _targets:
		if (t["provider"] == "folder" or t["provider"] == "obsidian") and t["enabled"]:
			return true
	return false


## obsidian://open?path=<percent-encoded absolute path>
static func obsidian_uri(abs_path: String) -> String:
	return "obsidian://open?path=" + abs_path.uri_encode()


## True if `abs_path` lies inside an Obsidian vault (a parent folder contains ".obsidian").
static func in_obsidian_vault(abs_path: String) -> bool:
	var d := abs_path.get_base_dir() if not DirAccess.dir_exists_absolute(abs_path) else abs_path
	for n in 24:
		if d.is_empty() or d == "/":
			return false
		if DirAccess.dir_exists_absolute(d.path_join(".obsidian")):
			return true
		d = d.get_base_dir()
	return false


## Existing well-known synced folders on this Mac: [{label, path, kind, root, hint (English source)}]
## `path` is the suggested notes folder (a "Table Imp" subfolder; created on first sync). See CloudFolders.
static func suggested_folders() -> Array[Dictionary]:
	return CloudFolders.detect()


## One-way export: writes "<title>.md" files ("# Title" + body, no frontmatter) into `dir` (readable by any Markdown
## app) plus attachments/ with the pictures the notes show (syncimg: delegates to NotesOps.export_markdown, the export
## of the notes view). Returns the number of note files written.
func export_markdown(note_ids: Array, dir: String) -> int:
	return int(NotesOps.export_markdown(note_ids, dir).get("notes", 0))


## Newest entries last.
func log_lines() -> PackedStringArray:
	return _log


func clear_log() -> void:
	_log = PackedStringArray()
	Store.write_text(_log_path(), "")
	targets_changed.emit()

# ================================================================ persistence

func _targets_path() -> String:
	return App.ws("notes", "sync_targets.json")


func _log_path() -> String:
	return App.cache_dir("sync").path_join("sync.log")


func _reload() -> void:
	_targets.clear()
	_secrets_loaded.clear()
	_secret_cache.clear()
	var migrated := false
	var data: Variant = Store.read_json(_targets_path(), {})
	if data is Dictionary and data.get("targets") is Array:
		for t in data["targets"]:
			if t is Dictionary and not str(t.get("id", "")).is_empty():
				var target := _normalize(t)
				if str(target["provider"]) == "webdav" and clean_webdav_config(target["config"], false):
					migrated = true                         # an address with "user:password@" is stored without it
				if _has_plain_secret(target):
					migrated = true
					_secrets_loaded[target["id"]] = true   # values are in memory; _save_targets moves them
				_targets.append(target)
	var retired := _retire_targets()
	if migrated or retired > 0:
		_save_targets()
	if retired > 0 and not App.is_headless():
		_announce_retired.call_deferred(retired)
	_load_inbox()
	_log = PackedStringArray()
	var text := Store.read_text(_log_path())
	if not text.is_empty():
		_log = text.strip_edges().split("\n")
	_refresh_caches()
	targets_changed.emit()
	conflicts_changed.emit()


## Removes "user:password@" from a WebDAV address (it would end up in sync_targets.json in plain text; the client
## never used it). The user name moves into an empty `user` field; with take_password the password moves into an
## empty `token` (-> keychain). Returns true when the config changed.
static func clean_webdav_config(cfg: Dictionary, take_password: bool) -> bool:
	var sp := WebDavClient.split_userinfo(str(cfg.get("url", "")))
	if str(sp["url"]) == str(cfg.get("url", "")).strip_edges():
		return false
	cfg["url"] = sp["url"]
	if str(cfg.get("user", "")).strip_edges().is_empty() and not str(sp["user"]).is_empty():
		cfg["user"] = sp["user"]
	if take_password and str(cfg.get("token", "")).is_empty() and not str(sp["password"]).is_empty():
		cfg["token"] = sp["password"]
	return true


func _normalize(t: Dictionary) -> Dictionary:
	for def: Array in [["provider", "folder"], ["name", ""], ["enabled", true], ["campaign", ""], ["tag", ""], ["last_sync", ""]]:
		if not t.has(def[0]):
			t[def[0]] = def[1]
	if not (t.get("config") is Dictionary):
		t["config"] = {}
	if not (t.get("last_result") is Dictionary):
		t["last_result"] = {}
	return t


## Writes the targets WITHOUT secrets; changed secrets go to SyncSecrets (keychain / app settings).
func _save_targets() -> void:
	var out: Array = []
	for t in _targets:
		var copy: Dictionary = t.duplicate(true)
		var cfg: Dictionary = copy["config"]
		var id := str(t["id"])
		if _secrets_loaded.has(id) and SyncSecrets.uses_secrets(str(t["provider"])):
			for key in SyncSecrets.KEYS:
				var value := str(cfg.get(key, "")).strip_edges()
				var acc := "%s:%s" % [id, key]
				if value != str(_secret_cache.get(acc, "")):
					SyncSecrets.put(id, key, value)
					_secret_cache[acc] = value
		for key in SyncSecrets.KEYS:
			cfg.erase(key)
		out.append(copy)
	Store.write_json(_targets_path(), {"version": 2, "targets": out})


static func _has_plain_secret(t: Dictionary) -> bool:
	for key in SyncSecrets.KEYS:
		if not str((t["config"] as Dictionary).get(key, "")).strip_edges().is_empty():
			return true
	return false


## Fill the secret config values of a live target from SyncSecrets (once per target and load).
func _ensure_secrets(t: Dictionary) -> void:
	var id := str(t.get("id", ""))
	if id.is_empty() or _secrets_loaded.has(id):
		return
	_secrets_loaded[id] = true
	if not SyncSecrets.uses_secrets(str(t.get("provider", ""))):
		return
	for key in SyncSecrets.KEYS:
		var value := SyncSecrets.fetch(id, key)
		_secret_cache["%s:%s" % [id, key]] = value
		if not value.is_empty():
			t["config"][key] = value


func _forget_secrets(t: Dictionary) -> void:
	var id := str(t["id"])
	for key in SyncSecrets.KEYS:
		if SyncSecrets.uses_secrets(str(t["provider"])):
			SyncSecrets.remove(id, key)
		_secret_cache.erase("%s:%s" % [id, key])
	_secrets_loaded.erase(id)


## The live target entry with that id ({} if none).
func _live(id: String) -> Dictionary:
	if not id.is_empty():
		for t in _targets:
			if t["id"] == id:
				return t
	return {}


## note_id -> state entry of a target ({} when never synced).
func _read_state(target_id: String) -> Dictionary:
	return SyncEngine.read_state(state_dir(target_id))["notes"]


func _refresh_caches() -> void:
	_conflicts.clear()
	_remote_files.clear()
	for t in _targets:
		var notes := _read_state(str(t["id"]))
		var root := ""
		if (t["provider"] == "folder" or t["provider"] == "obsidian") and t["enabled"]:
			root = FolderProvider.new(t["config"]).root
		for id in notes:
			var st: Variant = notes[id]
			if not (st is Dictionary):
				continue
			if st.has("conflict") and not st.has("resolve"):
				var info: Dictionary = st["conflict"] if st["conflict"] is Dictionary else {}
				_conflicts.append({"target_id": t["id"], "target_name": t["name"], "note_id": id,
					"title": str(st.get("title", info.get("title", ""))), "detected": str(info.get("detected", ""))})
			if not root.is_empty() and not _remote_files.has(id) and not str(st.get("remote_path", "")).is_empty():
				_remote_files[id] = root.path_join(str(st["remote_path"]))


func _append_log(t: Dictionary, res: Dictionary) -> void:
	var stamp := Time.get_datetime_string_from_system(false, true).substr(0, 16)
	_log.append("[%s] %s — %s" % [stamp, t["name"], summarize(res)])
	for line in res.get("log", []):
		_log.append("    " + str(line))
	for w in res.get("warnings", []):
		_log.append("    " + tr("Notice: %s") % str(w))
	for e in res.get("errors", []):
		if not (res.get("log", []) as Array).has(e) and not (res.get("log", []) as Array).has("! " + str(e)):
			_log.append("    " + tr("Error: %s") % str(e))
	if _log.size() > LOG_MAX:
		_log = _log.slice(_log.size() - LOG_MAX)
	Store.write_text(_log_path(), "\n".join(_log) + "\n")


# ================================================================ retired providers (Apple Notes)

## Switch off targets of retired providers (once; marked with `retired_notice`). Returns how many were new.
func _retire_targets() -> int:
	var n := 0
	for t in _targets:
		if is_retired(str(t["provider"])) and not bool(t.get("retired_notice", false)):
			t["enabled"] = false
			t["retired_notice"] = true
			n += 1
	return n


func _announce_retired(count: int) -> void:
	App.toast(tr("Apple Notes is no longer offered as a sync target – %d target was switched off. Your notes are unchanged; see Notes → Sync.") % count if count == 1
		else tr("Apple Notes is no longer offered as a sync target – %d targets were switched off. Your notes are unchanged; see Notes → Sync.") % count, "warning")

# ================================================================ inbox (new notes from on the go)

## Ids of inbox notes that arrived through a sync and were not opened or assigned yet (newest last).
func inbox_new() -> PackedStringArray:
	var out := PackedStringArray()
	for id in _inbox_new:
		out.append(str(id))
	return out


func inbox_new_count() -> int:
	return _inbox_new.size()


func is_inbox_new(note_id: String) -> bool:
	return _inbox_new.has(note_id)


## The user saw the note (opened it) – it no longer counts as new.
func mark_inbox_seen(note_id: String) -> void:
	if _inbox_new.erase(note_id):
		_save_inbox()


func mark_all_inbox_seen() -> void:
	if not _inbox_new.is_empty():
		_inbox_new.clear()
		_save_inbox()


func _on_note_changed(note_id: String) -> void:
	if note_id.is_empty():
		var before := _inbox_new.size()             # rescan: notes may have been removed on disk
		_prune_inbox(true)
		if _inbox_new.size() != before:
			_update_badge()
			inbox_changed.emit()
		return
	if not _inbox_new.has(note_id):
		return
	var n: Dictionary = Notes.get_note(note_id)
	if n.is_empty() or str(n.get("type", "")) != "inbox":
		_inbox_new.erase(note_id)                 # deleted or assigned: no longer new in the inbox
		_save_inbox()


func _inbox_path() -> String:
	return App.cache_dir("sync").path_join("inbox_new.json")


func _load_inbox() -> void:
	_inbox_new = {}
	var d: Variant = Store.read_json(_inbox_path(), {})
	if d is Dictionary and (d as Dictionary).get("notes") is Dictionary:
		_inbox_new = d["notes"]
	_prune_inbox(false)
	_update_badge()


## Drop entries whose note is gone or no longer in the inbox.
func _prune_inbox(save: bool = true) -> void:
	var changed := false
	for id: String in _inbox_new.keys():
		var n: Dictionary = Notes.get_note(id)
		if n.is_empty() or str(n.get("type", "")) != "inbox":
			_inbox_new.erase(id)
			changed = true
	if changed and save:
		Store.write_json(_inbox_path(), {"version": 1, "notes": _inbox_new})


func _save_inbox() -> void:
	_prune_inbox(false)
	Store.write_json(_inbox_path(), {"version": 1, "notes": _inbox_new})
	_update_badge()
	inbox_changed.emit()


## Count badge on the Wiki sidebar entry (inbox notes; app/main.gd set_nav_badge; absent on the welcome screen).
func _update_badge(retries: int = 3) -> void:
	if not is_inside_tree():
		return
	var shell := _shell()
	if shell == null:
		if retries > 0:                           # the main scene is not there yet during startup
			_update_badge.call_deferred(retries - 1)
		return
	var n := _inbox_new.size()
	shell.call("set_nav_badge", "wiki", str(n) if n > 0 else "")


## The application shell (the node offering set_nav_badge): the current scene, or a child of the root.
func _shell() -> Node:
	var tree := get_tree()
	if tree.current_scene != null and tree.current_scene.has_method("set_nav_badge"):
		return tree.current_scene
	for c in tree.root.get_children():
		if c.has_method("set_nav_badge"):
			return c
	return null
