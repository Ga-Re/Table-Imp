extends RichTextLabel
## Script that AppLinks.wire() gives a RichTextLabel: the card of the link under the pointer as its tooltip
## (compendium links: the hover card of TermHover instead).

var _meta := ""


func _ready() -> void:
	meta_hover_started.connect(func(m: Variant) -> void:
		_meta = str(m)
		# compendium links show the hover card of TermLinker (TermHover) instead of a tooltip
		tooltip_text = _meta if AppLinks.is_link(_meta) and not TermLinker.is_term_meta(_meta) else "")
	meta_hover_ended.connect(func(_m: Variant) -> void:
		_meta = ""
		tooltip_text = "")


func _make_custom_tooltip(_for_text: String) -> Object:
	return AppLinks.card(_meta) if not _meta.is_empty() else null
