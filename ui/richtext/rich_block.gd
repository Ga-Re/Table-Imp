class_name RichBlock
extends RefCounted
## One block of a RichDocument. Blocks are treated as IMMUTABLE once they are part of a document:
## every edit creates a modified copy (see `dup()` and the `with_*` helpers) and swaps it in through
## RichDocument.replace(). That makes undo a list of block references and lets the editor cache the
## shaped text per block instance (`lay`).

enum { P, H, LI, QUOTE, CODE, HR, IMAGE, RAW, TABLE }

## TABLE (wave 12): `text` = every cell's text, row-major, joined by CELL_SEP; `cols` columns, `aligns` per column
## (RichTable.NONE / LEFT / CENTER / RIGHT). Row 0 is the header. A cell's text may hold "\n" (= `<br>`). Every
## offset 0..length() belongs to exactly one cell: cell k spans [start_k, end_k], the separator lies between end_k
## and start_k+1 = end_k + 1, so the caret model Vector2i(block, offset) works unchanged.
const CELL_SEP := "\u001f"

## List kinds (`list`).
enum { BULLET, NUMBER, TASK }

## Inline style bits (`st`, one int per character).
const BOLD := 1
const ITALIC := 2
const STRIKE := 4
const CODE_SPAN := 8
## Verbatim Markdown that is not interpreted (inline HTML, inline images, autolinks).
const RAW_SPAN := 16
## Formatting that only exists as inline HTML (<u>, <mark>, <sup>, <sub>): rendered, written back as tags.
const UNDERLINE := 32
const MARK := 64
const SUP := 128
const SUB := 256
const HTML_MASK := UNDERLINE | MARK | SUP | SUB
const STYLE_MASK := BOLD | ITALIC | STRIKE | CODE_SPAN

var type: int = P
## Heading level 1..6 or list depth 0..n.
var level: int = 0
var list: int = BULLET
var checked := false
## Number of an ordered list item as written in the source (display numbers are computed).
var num: int = 1
## Bullet character ("-", "*", "+") or ordered delimiter ("." or ")").
var mark := "-"
## Visible text. May contain "\n" (soft line breaks, code lines, quote lines).
var text := ""
## Style bits per character.
var st := PackedInt32Array()
## Link id per character (index into RichDocument.links, 0 = no link).
var lk := PackedInt32Array()
## CODE: info string (language). IMAGE: path / URL.
var info := ""
## IMAGE: alt text (caption, without the Obsidian size suffix).
var alt := ""
## IMAGE: display size from Obsidian's pipe syntax (`![Caption|300](…)`, `![[file.png|300x200]]`), 0 = natural.
var width: int = 0
var height: int = 0
## IMAGE: Markdown link title (`![a](b "title")`).
var title := ""
## TABLE: number of columns and the alignment of every column (RichTable.NONE / LEFT / CENTER / RIGHT).
var cols: int = 0
var aligns := PackedInt32Array()
## Original Markdown of the block (P/H/QUOTE/CODE/HR/IMAGE: the full lines; LI: the content after
## the marker). Used verbatim by the serializer while the block is unedited.
var src := ""
var has_src := false
## Blank lines before the block in the source (-1 = decide when serializing).
var gap: int = -1
## Editor-owned layout cache (RichEditor). Never copied.
var lay: RefCounted = null
## TABLE: cached start offset of every cell (computed on demand; blocks are immutable). Never copied.
var _starts := PackedInt32Array()
var _starts_ok := false


static func make(p_type: int, p_text: String = "", p_level: int = 0) -> RichBlock:
	var b := RichBlock.new()
	b.type = p_type
	b.level = p_level
	b.text = p_text
	b.st.resize(p_text.length())
	b.lk.resize(p_text.length())
	return b


## Text block with inline arrays (taken as they are).
static func make_inline(p_type: int, p_text: String, p_st: PackedInt32Array, p_lk: PackedInt32Array) -> RichBlock:
	var b := RichBlock.new()
	b.type = p_type
	b.text = p_text
	b.st = p_st
	b.lk = p_lk
	return b


## Copy for editing: same content, no source text, no layout cache.
func dup() -> RichBlock:
	var b := RichBlock.new()
	b.type = type
	b.level = level
	b.list = list
	b.checked = checked
	b.num = num
	b.mark = mark
	b.text = text
	b.st = st.duplicate()
	b.lk = lk.duplicate()
	b.info = info
	b.alt = alt
	b.width = width
	b.height = height
	b.title = title
	b.cols = cols
	b.aligns = aligns.duplicate()
	b.gap = gap
	return b


func length() -> int:
	return text.length()


## Blocks whose text carries inline formatting.
func is_inline() -> bool:
	return type == P or type == H or type == LI or type == QUOTE or type == TABLE


## Blocks without editable text (caret sits "on" the block at offset 0).
func is_void() -> bool:
	return type == HR or type == IMAGE


## Blocks edited as verbatim multi-line text.
func is_verbatim() -> bool:
	return type == CODE or type == RAW


func style_at(i: int) -> int:
	return st[i] if i >= 0 and i < st.size() else 0


func link_at(i: int) -> int:
	return lk[i] if i >= 0 and i < lk.size() else 0


## Copy with `s` inserted at `at` (style bits / link id for the new characters).
func with_insert(at: int, s: String, style: int = 0, link: int = 0) -> RichBlock:
	var b := dup()
	at = clampi(at, 0, text.length())
	var n := s.length()
	b.text = text.substr(0, at) + s + text.substr(at)
	var ins_st := PackedInt32Array()
	ins_st.resize(n)
	var ins_lk := PackedInt32Array()
	ins_lk.resize(n)
	if not is_inline():
		style = 0
		link = 0
	if style != 0:
		ins_st.fill(style)
	if link != 0:
		ins_lk.fill(link)
	b.st = st.slice(0, at) + ins_st + st.slice(at)
	b.lk = lk.slice(0, at) + ins_lk + lk.slice(at)
	return b


## Copy without the characters [from, to).
func with_remove(from: int, to: int) -> RichBlock:
	var b := dup()
	from = clampi(from, 0, text.length())
	to = clampi(to, from, text.length())
	b.text = text.substr(0, from) + text.substr(to)
	b.st = st.slice(0, from) + st.slice(to)
	b.lk = lk.slice(0, from) + lk.slice(to)
	return b


## Copy holding only the characters [from, to).
func part(from: int, to: int) -> RichBlock:
	var b := dup()
	from = clampi(from, 0, text.length())
	to = clampi(to, from, text.length())
	b.text = text.substr(from, to - from)
	b.st = st.slice(from, to)
	b.lk = lk.slice(from, to)
	return b


## Copy with the text of `other` appended (keeps this block's type; inline styles survive only
## when both blocks carry inline formatting).
func with_append(other: RichBlock) -> RichBlock:
	var b := dup()
	b.text = text + other.text
	if is_inline() and other.is_inline():
		b.st = st + other.st
		b.lk = lk + other.lk
	else:
		var z := PackedInt32Array()
		z.resize(other.text.length())
		b.st = (st if is_inline() else _zeros(text.length())) + z
		b.lk = (lk if is_inline() else _zeros(text.length())) + z
	return b


## Copy converted to another block type (inline styles are dropped for verbatim types).
func with_type(p_type: int, p_level: int = 0, p_list: int = BULLET) -> RichBlock:
	var b := dup()
	b.type = p_type
	b.level = p_level
	b.list = p_list
	if p_type == LI:
		b.mark = "." if p_list == NUMBER else "-"
	if p_type != LI or p_list != TASK:
		b.checked = false
	if not b.is_inline():
		b.st = _zeros(text.length())
		b.lk = _zeros(text.length())
	return b


## Same structure and content (ignores source text, gaps and layout).
func same_as(o: RichBlock) -> bool:
	if o == null or type != o.type or text != o.text:
		return false
	match type:
		H:
			if level != o.level:
				return false
		LI:
			if level != o.level or list != o.list or (list == TASK and checked != o.checked):
				return false
		CODE:
			if info != o.info:
				return false
		IMAGE:
			if info != o.info or alt != o.alt or width != o.width or height != o.height or title != o.title or mark != o.mark:
				return false
	if is_inline():
		return st == o.st and lk.size() == o.lk.size()
	return true


# ---------------------------------------------------------------- TABLE helpers

## Start offset of every cell (TABLE).
func cell_starts() -> PackedInt32Array:
	if not _starts_ok:
		_starts = PackedInt32Array([0])
		var at := text.find(CELL_SEP)
		while at >= 0:
			_starts.append(at + 1)
			at = text.find(CELL_SEP, at + 1)
		_starts_ok = true
	return _starts


func cell_count() -> int:
	return cell_starts().size()


func row_count() -> int:
	return int(ceil(float(cell_count()) / float(maxi(cols, 1))))


## [start, end] offsets of cell k (end = before its separator).
func cell_range(k: int) -> Vector2i:
	var s := cell_starts()
	k = clampi(k, 0, s.size() - 1)
	var e := s[k + 1] - 1 if k + 1 < s.size() else text.length()
	return Vector2i(s[k], e)


## Index of the cell holding offset `off`.
func cell_at(off: int) -> int:
	var s := cell_starts()
	var lo := 0
	var hi := s.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) >> 1
		if s[mid] <= off:
			lo = mid
		else:
			hi = mid - 1
	return lo


static func _zeros(n: int) -> PackedInt32Array:
	var z := PackedInt32Array()
	z.resize(n)
	return z
