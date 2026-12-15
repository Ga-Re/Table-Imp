class_name SyncDiff3
extends RefCounted
## Line-based three-way merge (diff3) and two-way line diff used by the notes sync.
##
##   var m := SyncDiff3.merge(base, mine, theirs)   # {clean: bool, text: String, conflicts: int}
##   var d := SyncDiff3.changed_lines(a, b)         # {a: PackedByteArray, b: PackedByteArray} 1 = changed line

## Above this many DP cells the middle part is treated as "everything changed" (keeps the UI responsive).
const MAX_CELLS := 6_000_000


static func split_lines(text: String) -> PackedStringArray:
	return text.replace("\r\n", "\n").replace("\r", "\n").split("\n")


## Longest-common-subsequence matching. Returns for every line of `a` the matched index in `b` or -1.
static func lcs_match(a: PackedStringArray, b: PackedStringArray) -> PackedInt32Array:
	var n := a.size()
	var m := b.size()
	var out := PackedInt32Array()
	out.resize(n)
	out.fill(-1)
	var pre := 0
	while pre < n and pre < m and a[pre] == b[pre]:
		out[pre] = pre
		pre += 1
	var suf := 0
	while suf < n - pre and suf < m - pre and a[n - 1 - suf] == b[m - 1 - suf]:
		out[n - 1 - suf] = m - 1 - suf
		suf += 1
	var an := n - pre - suf
	var bm := m - pre - suf
	if an <= 0 or bm <= 0 or an * bm > MAX_CELLS:
		return out
	# intern lines so the inner loop compares ints
	var ids := {}
	var ai := PackedInt32Array()
	ai.resize(an)
	var bi := PackedInt32Array()
	bi.resize(bm)
	for i in an:
		var s := a[pre + i]
		if not ids.has(s):
			ids[s] = ids.size()
		ai[i] = ids[s]
	for j in bm:
		var s2 := b[pre + j]
		if not ids.has(s2):
			ids[s2] = ids.size()
		bi[j] = ids[s2]
	var w := bm + 1
	var t := PackedInt32Array()
	t.resize((an + 1) * w)
	for i in range(an - 1, -1, -1):
		var row := i * w
		var below := row + w
		var av := ai[i]
		for j in range(bm - 1, -1, -1):
			if av == bi[j]:
				t[row + j] = t[below + j + 1] + 1
			else:
				var x := t[below + j]
				var y := t[row + j + 1]
				t[row + j] = x if x >= y else y
	var i2 := 0
	var j2 := 0
	while i2 < an and j2 < bm:
		if ai[i2] == bi[j2]:
			out[pre + i2] = pre + j2
			i2 += 1
			j2 += 1
		elif t[(i2 + 1) * w + j2] >= t[i2 * w + j2 + 1]:
			i2 += 1
		else:
			j2 += 1
	return out


## Three-way merge. `clean` is false when both sides changed the same region differently; `text` then
## contains "mine" for the conflicting regions (callers must not write it anywhere when not clean).
static func merge(base: String, mine: String, theirs: String) -> Dictionary:
	var r := merge_arrays(split_lines(base), split_lines(mine), split_lines(theirs))
	return {"clean": r["clean"], "text": "\n".join(r["out"]), "conflicts": r["conflicts"]}


## Three-way merge on WORDS (runs of non-space characters, runs of spaces and every line break are separate
## tokens): two changes in the same line merge as long as they do not touch the same or neighbouring words.
## Used by the sync only where the remote change is known to be a pure re-rendering (see SyncEngine).
static func merge_words(base: String, mine: String, theirs: String) -> Dictionary:
	var r := merge_arrays(words(base), words(mine), words(theirs))
	return {"clean": r["clean"], "text": "".join(r["out"]), "conflicts": r["conflicts"]}


## Word tokens of `text` (joined again with "".join they give the text back, line breaks normalised to "\n").
static func words(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var re := RegEx.create_from_string("\n|[^\\S\n]+|[^\\s]+")
	for m in re.search_all(text.replace("\r\n", "\n").replace("\r", "\n")):
		out.append(m.get_string())
	return out


## Three-way merge of token arrays -> {clean, out: PackedStringArray, conflicts}.
static func merge_arrays(o: PackedStringArray, a: PackedStringArray, b: PackedStringArray) -> Dictionary:
	var ma := lcs_match(o, a)
	var mb := lcs_match(o, b)
	var out := PackedStringArray()
	var conflicts := 0
	var io := 0
	var ia := 0
	var ib := 0
	while true:
		var run := 0
		while io + run < o.size() and ma[io + run] == ia + run and mb[io + run] == ib + run:
			run += 1
		if run > 0:
			for k in run:
				out.append(o[io + k])
			io += run
			ia += run
			ib += run
			continue
		# unstable chunk: up to the next base line that is matched on both sides
		var next_o := -1
		for k in range(io, o.size()):
			if ma[k] >= ia and mb[k] >= ib:
				next_o = k
				break
		var ea := a.size()
		var eb := b.size()
		var eo := o.size()
		if next_o >= 0:
			eo = next_o
			ea = ma[next_o]
			eb = mb[next_o]
		if eo == io and ea == ia and eb == ib:
			break
		var co := o.slice(io, eo)
		var ca := a.slice(ia, ea)
		var cb := b.slice(ib, eb)
		if ca == co:
			out.append_array(cb)
		elif cb == co or ca == cb:
			out.append_array(ca)
		else:
			conflicts += 1
			out.append_array(ca)
		io = eo
		ia = ea
		ib = eb
		if next_o < 0:
			break
	return {"clean": conflicts == 0, "out": out, "conflicts": conflicts}


## Per-line change flags for a side-by-side view.
static func changed_lines(a_text: String, b_text: String) -> Dictionary:
	var a := split_lines(a_text)
	var b := split_lines(b_text)
	var m := lcs_match(a, b)
	var fa := PackedByteArray()
	fa.resize(a.size())
	var fb := PackedByteArray()
	fb.resize(b.size())
	fb.fill(1)
	for i in a.size():
		if m[i] < 0:
			fa[i] = 1
		else:
			fb[m[i]] = 0
	return {"a": fa, "b": fb}
