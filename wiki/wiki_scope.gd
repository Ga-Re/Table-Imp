class_name WikiScope
extends RefCounted
## "Applies to" = where the file lies (plan docs/PLAN-wiki-merge.md §3.3): no field of its own.
##   notes/Worlds/<World>/…        → the world
##   campaigns/<cid>/notes/…       → that campaign (folder "Wiki/<Template folder>")
## Changing it moves the file (Notes.move_note_root): the id stays, so typed links keep working.

const CAMPAIGN_FOLDER := "Wiki"


## "world" or "campaign".
static func scope_of(n: Dictionary) -> String:
	return "campaign" if not str(n.get("campaign", "")).is_empty() else "world"


static func campaign_of(n: Dictionary) -> String:
	return str(n.get("campaign", ""))


## The folder name of a template (English, never translated; own templates: their label).
static func template_folder(wid: String, key: String) -> String:
	if WikiTplStd.FOLDERS.has(key) and not WikiTpl.is_own(wid, key):
		return str(WikiTplStd.FOLDERS[key])
	for k: Variant in Wiki.get_world(wid).get("kinds", []):      # an own kind of an old world (before the migration)
		if k is Dictionary and str((k as Dictionary).get("key", "")) == key:
			return Notes.clean_folder(str(k.get("folder", k.get("label", key))))
	var t := WikiTpl.get_tpl(wid, key)
	var label := str(t.get("label", key)).get_slice("##", 0).strip_edges()
	return Notes.clean_folder(label if not label.is_empty() else key)


## The folder (inside its notes root) a page of a template goes to for a scope.
static func folder_for(wid: String, key: String, scope: String) -> String:
	if scope == "campaign":
		return "%s/%s" % [CAMPAIGN_FOLDER, template_folder(wid, key)]
	var w := Wiki.get_world(wid)
	return "%s/%s" % [w.get("folder", ""), template_folder(wid, key)]


## The scope a new page of the template gets ("campaign" only when a campaign is given and the template says so).
static func default_scope(wid: String, key: String, cid: String) -> String:
	if cid.is_empty():
		return "world"
	return "campaign" if str(WikiTpl.get_tpl(wid, key).get("scope", "world")) == "campaign" else "world"


## Move a page to the world (cid "") or to a campaign of its world. The page keeps its folder of the wiki list
## (WikiFolders.rel_of: "Archive/Old" stays "Archive/Old", made in the other scope as needed). False when nothing could
## be moved.
static func move(page_id: String, cid: String) -> bool:
	var n := Notes.get_note(page_id)
	if n.is_empty() or not Wiki.is_page(n):
		return false
	var wid := Wiki.world_id_of(n)
	if not cid.is_empty():
		var w := Wiki.world_of(cid)
		if str(w.get("id", "")) != wid:
			return false
	if campaign_of(n) == cid:
		return true
	var key := Wiki.kind_of(n)
	var to := folder_for(wid, key, "world" if cid.is_empty() else "campaign")
	var rel := WikiFolders.rel_of(n)
	if not rel.is_empty() and WikiFolders.allowed(wid, WikiTpl.category_of(wid, key)):
		var kept := WikiFolders.ensure(wid, key, cid, rel)
		if not kept.is_empty():
			to = kept
	return Notes.move_note_root(page_id, cid, to)
