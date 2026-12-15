extends Node
var failures := 0
func t(d: RichDocument, s: String) -> void:
	for i in s.length():
		var ch := s[i]
		if ch == "\n":
			d.enter()
		else:
			d.insert_text(ch)
			d.autoformat(ch)
func show(label: String, d: RichDocument) -> void:
	var gaps := []
	for b in d.blocks:
		gaps.append(b.gap)
	print("RV %s gaps=%s md=%s" % [label, str(gaps), d.get_markdown().c_escape()])
func run() -> void:
	var d := RichDocument.new()
	d.set_markdown("")
	t(d, "a\nb\nc")
	show("empty-start", d)
	var d2 := RichDocument.new()
	d2.set_markdown("Hello")
	d2.set_caret(d2.doc_end(), false)
	t(d2, "\nb\n# T\nc\n- x\ny\n\nz")
	show("loaded-one-para", d2)
	var d3 := RichDocument.new()
	d3.set_markdown("Hello\n\nWorld\n")
	d3.set_caret(d3.doc_end(), false)
	t(d3, "\nb\nc")
	show("loaded-two-para", d3)
	var d4 := RichDocument.new()
	d4.set_markdown("Hello\n\nWorld\n")
	d4.set_caret(Vector2i(0, 5), false)
	t(d4, "\nmid")
	show("insert-mid", d4)
	# re-parse of single-newline text
	var d5 := RichDocument.new()
	d5.set_markdown("a\nb\nc")
	print("RV reparse 'a\\nb\\nc' blocks=", d5.blocks.size(), " text0=", d5.blocks[0].text.c_escape())
