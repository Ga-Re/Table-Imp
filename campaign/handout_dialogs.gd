class_name HandoutDialogs
extends RefCounted
## Dialogs of a scene's handouts, shared by the scene page and the scene editor: the text of a text handout and the
## preview of what the players get to see.


## `save` (Callable(note)) writes the note; without it Notes.save_note.
static func edit_text(owner: Node, h: Dictionary, save := Callable()) -> void:
	var note := Notes.get_note(str(h.get("note_id", "")))
	if note.is_empty():
		App.toast(I18n.t("The note for this handout could not be found."), "error")
		return
	var ed := MarkdownEditor.new()
	ed.text = str(note.get("body", ""))
	ed.custom_minimum_size = UI.sv(760, 440)
	ed.text_changed.connect(func(t: String) -> void:
		note["body"] = t
		if save.is_valid():
			save.call(note)
		else:
			Notes.save_note(note))
	var content := UI.vbox([UI.muted(I18n.t("This text is shown to the players as a handout. It is stored as a note of the campaign and is synced along."), true), ed], 8)
	var title := str(h.get("title", ""))
	var dlg := UI.dialog(owner, I18n.tf("Text handout: %s", [title if not title.is_empty() else str(note.get("title", ""))]), content, Callable(), I18n.t("Done##button"), 800, 540)
	dlg.confirmed.connect(ed.flush)
	dlg.canceled.connect(ed.flush)
	dlg.close_requested.connect(ed.flush)
	ed.focus_editor.call_deferred()


static func preview(owner: Node, h: Dictionary) -> void:
	var title := I18n.t("Preview: %s") % h.get("title", I18n.t("Handout"))
	if not str(h.get("note_id", "")).is_empty():
		var note := Notes.get_note(str(h["note_id"]))
		if note.is_empty():
			App.toast(I18n.t("The note for this handout could not be found."), "error")
			return
		var rt := RichTextLabel.new()
		rt.bbcode_enabled = true
		rt.text = TermLinker.markdown_bb(str(note.get("body", "")), {"place": "notes"})
		rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		AppLinks.wire(rt, owner)
		rt.custom_minimum_size = UI.sv(600, 420)
		rt.size_flags_vertical = Control.SIZE_EXPAND_FILL
		UI.dialog(owner, title, UI.panel(rt, "Inset"), Callable(), I18n.t("Close"), 640, 480)
		return
	var asset := str(h.get("asset_id", ""))
	if asset.is_empty():
		App.toast(I18n.t("This handout has no content yet."), "warning")
		return
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = UI.sv(720, 480)
	rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var status := UI.muted(I18n.t("Loading …"))
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UI.dialog(owner, title, UI.vbox([rect, status], 6), Callable(), I18n.t("Close"), 760, 540)
	# weak references: the dialog may be closed (freed) before the picture arrives
	var rect_ref: WeakRef = weakref(rect)
	var status_ref: WeakRef = weakref(status)
	var on_loaded := func(tex: Variant) -> void:
		var target := rect_ref.get_ref() as TextureRect
		var status_label := status_ref.get_ref() as Label
		if target == null or status_label == null:
			return
		if tex is Texture2D:
			target.texture = tex
			# the viewer gets a reduced picture: its real size is in the library
			var meta: Dictionary = Library.get_item(asset).get("meta", {})
			var px := Vector2i(Store.i(meta.get("w", 0)), Store.i(meta.get("h", 0)))
			if px.x <= 0 or px.y <= 0:
				px = Vector2i((tex as Texture2D).get_size())
			status_label.text = "%d × %d px" % [px.x, px.y]
		else:
			status_label.text = I18n.t("The image could not be loaded from the library.")
	Library.request_texture(asset, on_loaded, 2048)
