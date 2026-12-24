class_name PlayReloadBase
extends RefCounted
## Performance package 5: what the running scene's map looked like in the library when Play loaded it, so that a live
## reload can tell "something changed" from "the library only said so" (a tag, a rename, a save without a change).
##
## Play used to keep the document's JSON text for that (Play.map_signature): 26 ms for a very large map at every scene
## load and again at every check. For a map FILE this keeps a PRIVATE deep copy of the loaded document instead (6 to
## 7 ms) and compares with Godot's deep "==" (about 2 ms), plus the part of the signature that comes from files
## (Play.signature_files: painted masks, the scene's overlay).
##
## Why a private copy and not Play._lib_doc: other code reaches _lib_doc and fills missing defaults into it in place
## (MapLevels.data_of on an older level, from the map's menu). A base made late from that document saw a "change" that
## was never on disk and reloaded the running scene once for nothing. Nobody else holds this copy.
##
## "==" against the text: both are exact for values and types (1 and 1.0 differ in both). "==" does not mind the order
## of keys and takes -0.0 for 0.0; neither changes what a map shows. Both documents come from the same reading code, so
## a difference in types alone cannot happen, and if it did it would cost one needless reload, never a missed one.
## A picture or a video (wrapped on the fly, small) keeps the text of Play.map_signature, which leaves its name out.

var _doc: Dictionary = {}
var _files := ""
var _text := ""
var _as_doc := false


## The base for `doc` as loaded now. `doc` is copied, so the caller may go on changing it.
static func of(item_id: String, doc: Dictionary, overlay_dir: String = "") -> PlayReloadBase:
	var b := PlayReloadBase.new()
	if doc.is_empty():
		return b
	b._as_doc = str(Library.get_item(item_id).get("kind", "")) == "map"
	if b._as_doc:
		b._doc = doc.duplicate(true)
		b._files = Play.signature_files(item_id, overlay_dir)
	else:
		b._text = Play.map_signature(item_id, doc, overlay_dir)
	return b


## Nothing was loaded (no map, or it could not be read): every document counts as changed.
func is_empty() -> bool:
	return not _as_doc and _text.is_empty()


## `doc`, read now, is what was loaded: nothing to reload.
func same(item_id: String, doc: Dictionary, overlay_dir: String = "") -> bool:
	if is_empty():
		return false
	if _as_doc:
		return doc == _doc and Play.signature_files(item_id, overlay_dir) == _files
	return Play.map_signature(item_id, doc, overlay_dir) == _text
