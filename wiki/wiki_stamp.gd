class_name WikiStamp
extends RefCounted
## "Has anything changed since this was built?" for what the wiki shows (entry, start page, gallery, cards in Play).
## of() names the state of all data an entry can show; the same stamp = building it again would give the same.
## It counts too much rather than too little: every change of notes, worlds, campaigns, sessions, characters, NPCs, maps,
## the library, the Compendium, the session log or a setting is a new stamp. Changes made outside the app count once
## they are noticed (Notes.get_note, Wiki.get_world, wiki.json of the campaigns named).

## Settings that only remember where the GM was: they show nothing.
const PLACES := ["wiki_view", "last_view", "last_app_view", "sidebar_collapsed", "current_world", "current_campaigns", "window"]

static var _count := -1                  # changes seen since the first stamp


## The state now. cids: campaigns whose knowledge is shown.
static func of(wid: String, cids: Array = []) -> Array:
	_listen()
	Wiki.get_world(wid)
	var out: Array = [App.workspace, wid, I18n.language, UI.scale, Store.today(), Wiki.revision(), Wiki.world_revision(), Notes.revision, _count]
	for cid: Variant in cids:
		if not str(cid).is_empty():
			out.append(cid)
			out.append(Wiki.known_stamp(str(cid)))
	return out


## Something changed that no signal tells.
static func touch(_a: Variant = null, _b: Variant = null) -> void:
	_count += 1


static func _setting(key: String) -> void:
	if not PLACES.has(key):
		_count += 1


static func _listen() -> void:
	if _count >= 0:
		return
	_count = 0
	App.setting_changed.connect(_setting)
	var log := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("SessionLog")
	var all: Array = [App.workspace_changed, App.language_changed, Notes.changed, Notes.folders_changed, Wiki.bus().changed, Campaigns.changed,
		NpcStore.bus().changed, Atlas.bus().changed, Atlas.bus().replaced, Library.changed, Library.item_changed, Library.loaded,
		Compendium.changed, CompArt.hub().changed, TokenArt.hub().source_changed, ConditionStore.changed]
	if log != null:
		all.append_array([Signal(log, "log_changed"), Signal(log, "live_changed")])
	for s: Signal in all:
		s.connect(touch)
