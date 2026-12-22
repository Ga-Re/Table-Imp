extends Node
## Wave 8 foundation-fix, review round 2 (docs/reports/wave8-foundation-fix.md → "Round 2"):
##  G1  the theme's bold / italic fonts resolved to the Regular face (Helvetica Neue on macOS ignores the SystemFont
##      weight / italic request), so [b]/[i] in every RichTextLabel and the H1–H3 / Accent / Primary headers rendered
##      plain. AppTheme.build() now synthesises the missing styles (AppTheme.styled).
##  G3  tools/log_check.sh no longer blames the TLS/mbedtls path for runtime NUL warnings.
##  +   UI.header: a long subtitle no longer pushes the header actions out of the minimum window (DE map editor list:
##      1118 px header in ~980 px of content); it ellipsizes with the full text as tooltip.
##  G4  tools/export.sh runs Godot through tools/godot.sh (global lock) and confirms the result with build_check.
var failures := 0
const PROBE := "Hello World, bold text 0123"


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)


func run() -> void:
	await _theme_fonts()
	_styled_helper()
	_log_check_header()
	_export_script()
	await _header_gives_way()
	print("foundation_fix_r2_test: done, %d failure(s)" % failures)


func _width(f: Font) -> float:
	return f.get_string_size(PROBE, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x


func _weight(f: Font) -> int:
	var rids: Array = f.get_rids()
	return TextServerManager.get_primary_interface().font_get_weight(rids[0]) if not rids.is_empty() else 400


## Independent of AppTheme's own helpers: a font counts as bold if the resolved face is heavier than the regular
## one, or it is a synthetic embolden (which also widens the advance — checked separately).
func _really_bold(f: Font, regular: Font) -> bool:
	if f is FontVariation and (f as FontVariation).variation_embolden >= 0.3:
		return true
	return _weight(f) > _weight(regular) + 50


func _really_italic(f: Font) -> bool:
	if f is FontVariation and absf((f as FontVariation).variation_transform.y.x) >= 0.1:
		return true
	var rids: Array = f.get_rids()
	return not rids.is_empty() and (TextServerManager.get_primary_interface().font_get_style(rids[0]) & TextServer.FONT_ITALIC) != 0


func _theme_fonts() -> void:
	var t: Theme = AppTheme.build()
	var regular: Font = t.default_font
	_check(regular != null, "theme has a default font")
	var bold: Font = t.get_font("bold_font", "RichTextLabel")
	var italic: Font = t.get_font("italics_font", "RichTextLabel")
	var bold_italic: Font = t.get_font("bold_italics_font", "RichTextLabel")
	# the original gap: all three resolved to the same Regular 400 face with the same width as regular text
	_check(_really_bold(bold, regular), "RichTextLabel bold_font is really bold (was the Regular face)")
	_check(not _really_italic(bold), "bold_font is not slanted")
	_check(_really_italic(italic), "RichTextLabel italics_font is really italic (was the Regular face)")
	_check(not _really_bold(italic, regular), "italics_font is not emboldened")
	_check(_really_bold(bold_italic, regular) and _really_italic(bold_italic), "bold_italics_font is bold AND italic")
	_check(_width(bold) > _width(regular) + 0.5, "bold text is wider than regular (%.1f vs %.1f) — same width means the regular face" % [_width(bold), _width(regular)])
	# headers / accents / primary buttons / fold titles use the same bold face
	# a design may set its own heading face (H1, or H1-H3 with "small"); everything else uses the bold face
	var hf := AppDesign.heading_font(regular)
	var heads: Array = (["H1", "H2", "H3"] if bool(AppDesign.heading.get("small", false)) else ["H1"]) if hf != null else []
	for v: String in ["H1", "H2", "H3", "Accent"]:
		var want: Font = hf if heads.has(v) else bold
		_check(t.get_font("font", v) == want, "Label variation %s uses the theme's bold font (or the design's heading face)" % v)
		_check(_really_bold(t.get_font("font", v), regular), "%s renders bold" % v)
	for v: String in ["Muted", "Small"]:
		_check(t.get_font("font", v) == regular, "%s stays regular" % v)
	_check(t.get_font("font", "Primary") == bold, "Primary buttons use the bold font")
	if ClassDB.class_exists("FoldableContainer"):
		_check(t.get_font("font", "FoldableContainer") == bold, "fold titles use the bold font")
	_check(t.get_font("mono_font", "RichTextLabel") is SystemFont, "mono font untouched")

	# A RichTextLabel with nothing but the theme now shows [b] / [i] (play handouts, compendium, session log …),
	# and the editors' own synthesis (MarkdownEditor.ensure_styles) does not stack a second embolden on top.
	var host := Control.new()
	host.theme = t
	add_child(host)
	var plain := RichTextLabel.new()
	var styled := RichTextLabel.new()
	for r: RichTextLabel in [plain, styled]:
		r.bbcode_enabled = true
		r.text = "regular [b]bold[/b] [i]italic[/i]"
		host.add_child(r)
	await get_tree().process_frame
	_check(plain.get_theme_font("bold_font") == bold, "a bare RichTextLabel inherits the bold theme font")
	MarkdownEditor.ensure_styles(styled)
	for n: String in ["bold_font", "italics_font", "bold_italics_font"]:
		var a := _width(plain.get_theme_font(n))
		var b := _width(styled.get_theme_font(n))
		_check(absf(a - b) < 0.6, "%s: ensure_styles on top of the theme gives the same width (%.1f vs %.1f) — no double embolden" % [n, a, b])
	host.queue_free()


func _styled_helper() -> void:
	var regular := SystemFont.new()
	regular.font_names = PackedStringArray(["Helvetica Neue", "sans-serif"])
	# a face that resolves to the regular one gets synthesised
	var fake_bold := SystemFont.new()
	fake_bold.font_names = regular.font_names
	fake_bold.font_weight = 700
	var s := AppTheme.styled(regular, fake_bold, true, false)
	_check(AppTheme.is_bold(s, regular), "styled(bold) is bold")
	if _weight(fake_bold) <= _weight(regular) + 50:
		_check(s is FontVariation and (s as FontVariation).variation_embolden > 0.0 and (s as FontVariation).base_font == fake_bold,
			"a bold request that resolved to Regular is wrapped in an embolden variation")
	# nothing wanted -> unchanged
	_check(AppTheme.styled(regular, regular, false, false) == regular, "no style wanted -> the face itself")
	# a real bold face (if this system has one) is kept as is: no synthetic stroke on top of a real bold
	var arial_r := SystemFont.new()
	arial_r.font_names = PackedStringArray(["Arial"])
	var arial_b := SystemFont.new()
	arial_b.font_names = arial_r.font_names
	arial_b.font_weight = 700
	if _weight(arial_b) > _weight(arial_r) + 50:
		_check(AppTheme.styled(arial_r, arial_b, true, false) == arial_b, "a real bold face is used unchanged")
	else:
		print("foundation_fix_r2_test: NOTE no real bold system face found for Arial; real-face branch not exercised")
	var arial_i := SystemFont.new()
	arial_i.font_names = arial_r.font_names
	arial_i.font_italic = true
	if _really_italic(arial_i):
		_check(AppTheme.styled(arial_r, arial_i, false, true) == arial_i, "a real italic face is used unchanged")
	# is_* on synthetic variations
	var fv := FontVariation.new()
	fv.base_font = regular
	fv.variation_transform = Transform2D(Vector2(1, 0), Vector2(AppTheme.SLANT, 1), Vector2.ZERO)
	_check(AppTheme.is_italic(fv) and not AppTheme.is_bold(fv, regular), "slant variation: italic, not bold")
	_check(not AppTheme.is_italic(regular) and not AppTheme.is_bold(regular, regular), "regular face: neither")
	_check(not AppTheme.is_bold(null, regular) and not AppTheme.is_italic(null), "null fonts are safe")


func _log_check_header() -> void:
	var src := FileAccess.get_file_as_string("res://tools/log_check.sh")
	_check(src != "", "tools/log_check.sh readable")
	_check(not src.contains("that is engine-side"), "log_check.sh no longer calls the NUL warning engine-side")
	_check(not src.contains("mbedtls error path log"), "log_check.sh no longer blames the mbedtls error path")
	_check(src.contains("X509Certificate.save_to_string()") and src.contains("NOT an engine"),
		"log_check.sh names the real source (X509Certificate.save_to_string) and says it is not an engine limitation")


func _export_script() -> void:
	var src := FileAccess.get_file_as_string("res://tools/export.sh")
	_check(src != "", "tools/export.sh readable")
	var runs_wrapper := false
	var bare_godot := false
	for line: String in src.split("\n"):
		var code := line.strip_edges()
		if code.begins_with("#"):
			continue
		if code.contains("tools/godot.sh\" --export-release"):
			runs_wrapper = true
		if code.contains("--export-release") and not code.contains("tools/godot.sh"):
			bare_godot = true
	_check(runs_wrapper, "export.sh exports through tools/godot.sh (global lock)")
	_check(not bare_godot, "export.sh never starts Godot directly (that bypassed /tmp/dmc-godot.lock)")
	_check(src.contains("build_check.sh"), "export.sh confirms the result with tools/build_check.sh")
	var wrapper := FileAccess.get_file_as_string("res://tools/godot.sh")
	_check(wrapper.contains("${GODOT:-godot}"), "godot.sh honours GODOT=<binary> (export.sh used to)")
	_check(wrapper.contains("mkdir \"$LOCK\""), "godot.sh still takes the lock")


func _header_gives_way() -> void:
	var host := Control.new()
	host.theme = AppTheme.build()
	add_child(host)
	var long_sub := "Draw and light maps and prepare them for play — a deliberately long subtitle that is wider than the room"
	var btn := Button.new()
	btn.text = "Action"
	var h := UI.header("Title", [btn], long_sub)
	host.add_child(h)
	await get_tree().process_frame
	var titles := h.get_child(0) as Control
	var sub := titles.get_child(1) as Label if titles != null and titles.get_child_count() > 1 else null
	_check(sub != null and sub.text == long_sub, "header structure kept: get_child(0).get_child(1) is the subtitle label (library_view relies on it)")
	var f := sub.get_theme_font("font")
	var natural := f.get_string_size(long_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, sub.get_theme_font_size("font_size")).x
	var h1w := (titles.get_child(0) as Control).get_combined_minimum_size().x
	_check(titles.get_combined_minimum_size().x < natural - 1.0, "the subtitle no longer sets the header's minimum width (%.0f vs text %.0f)" % [titles.get_combined_minimum_size().x, natural])
	_check(titles.get_combined_minimum_size().x <= h1w + 1.0, "titles column is only as wide as the title")
	# squeeze: the actions stay inside, the subtitle is cut with a tooltip
	h.size = Vector2(h1w + btn.get_combined_minimum_size().x + UI.s(60), h.size.y)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(btn.global_position.x - h.global_position.x + btn.size.x <= h.size.x + 0.5, "the action button stays inside a narrow header")
	_check(sub.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS, "subtitle ellipsizes")
	sub.queue_redraw()
	await get_tree().process_frame
	UI._overrun_tooltip(sub)   # headless: draw may not run, call the same hook directly
	_check(sub.tooltip_text == long_sub, "cut subtitle shows its full text as tooltip")
	# wide: full subtitle, no tooltip; text changes later (library count) keep working
	h.size = Vector2(natural + h1w + btn.get_combined_minimum_size().x + UI.s(200), h.size.y)
	sub.text = "35 entries"
	await get_tree().process_frame
	await get_tree().process_frame
	UI._overrun_tooltip(sub)
	_check(sub.tooltip_text == "", "a subtitle that fits has no tooltip (got '%s')" % sub.tooltip_text)
	_check(btn.global_position.x - h.global_position.x + btn.size.x >= h.size.x - 1.0, "actions stay right-aligned")
	host.queue_free()
