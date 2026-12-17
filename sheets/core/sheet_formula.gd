class_name SheetFormula
extends RefCounted
## Safe expressions of sheet templates (calc, stat values, show_if, roll templates). A hand-written recursive-descent
## parser in the style of DiceEngine. It never uses Expression, str_to_var, call, get, Object or ClassDB: a formula can only
## read the numbers the resolver hands out.
##
## Grammar:
##   expr    := or_e
##   or_e    := and_e ("or" and_e)*
##   and_e   := not_e ("and" not_e)*
##   not_e   := "not" not_e | cmp
##   cmp     := sum (("==" | "!=" | "<" | "<=" | ">" | ">=") sum)?
##   sum     := term (("+" | "-") term)*
##   term    := unary (("*" | "/" | "%") unary)*        "/" = floor division (5e rounds down), "%" = floor modulo
##   unary   := "-" unary | primary
##   primary := NUMBER | REF | FUNC "(" [expr ("," expr)*] ")" | "(" expr ")" | "true" | "false"
##   NUMBER  := [0-9]+ ("." [0-9]+)?
##   REF     := "@" IDENT ("." SEG)*                    IDENT := [a-z][a-z0-9_]{0,39}; SEG := [a-z0-9_]{1,40}. No "-": slugs
##                                                      appear with "_" (@skill.sleight_of_hand, @res.second_wind), so
##                                                      "@mod.str-1" is the modifier minus one.
##   FUNC    := min | max | floor | ceil | round | clamp | abs | if | mod | sum | count
##
## Values are float or bool (a bool used as a number is 1/0). if(c, a, b) is lazy. mod(score) = floor((score - 10) / 2).
## @items.weight and @spells.prepared are the only list refs (Arrays of numbers) and may only stand directly inside sum()
## or count(). Refs are written without "@" in `refs` and in resolver calls ("mod.str").
##
## Template formulas are evaluated only AFTER the derive, over Derived + doc (the resolver of SheetSession / SheetService);
## they never feed back into the rules (rule effects use value specs, not formulas).
##
## AST nodes (Arrays): ["num", float] ["bool", bool] ["ref", "mod.str"] ["neg", a] ["not", a] ["and", a, b] ["or", a, b]
## ["cmp", op, a, b] ["bin", op, a, b] ["call", name, [args]].

const MAX_LEN := 256
const MAX_DEPTH := 16
const MAX_NODES := 128
const MAX_ARGS := 8
const MAX_RESULT := 1.0e6
const MAX_REFS := 32                 # ref occurrences per formula
const CACHE_SIZE := 256

const ABILITIES := ["str", "dex", "con", "int", "wis", "cha"]
const SPEED_MODES := ["walk", "climb", "swim", "fly", "burrow"]
const COINS := ["cp", "sp", "ep", "gp", "pp"]
## Refs without a second part.
const PLAIN := ["level", "pb", "xp", "helper", "ac", "init", "speed", "hp", "caster_level", "exhaustion", "inspiration"]
## Refs that stand for a list of numbers (only inside sum() / count()).
const LIST_REFS := ["items.weight", "spells.prepared"]
## name -> [min args, max args]
const FUNCS := {
	"min": [1, MAX_ARGS], "max": [1, MAX_ARGS], "floor": [1, 1], "ceil": [1, 1], "round": [1, 1], "clamp": [3, 3],
	"abs": [1, 1], "if": [3, 3], "mod": [1, 1], "sum": [1, MAX_ARGS], "count": [1, MAX_ARGS],
}
const CMP_OPS := ["==", "!=", "<", "<=", ">", ">="]

static var _ident_re: RegEx
static var _seg_re: RegEx
static var _cache: Dictionary = {}          # source -> compile result (shared, read-only)
static var _cache_order: Array[String] = []  # least recently used first

# ================================================================ public API

## Compile a formula. -> {ok, ast: Array, refs: PackedStringArray (without "@", unique, in order), error: String (English)}
static func compile(src: String) -> Dictionary:
	var out := {"ok": false, "ast": [], "refs": PackedStringArray(), "error": ""}
	if src.length() > MAX_LEN:
		out["error"] = "The formula is too long (at most %d characters)." % MAX_LEN
		return out
	if src.strip_edges().is_empty():
		out["error"] = "The formula is empty."
		return out
	var lex := _lex(src)
	if not str(lex["error"]).is_empty():
		out["error"] = lex["error"]
		return out
	var st := {"toks": lex["toks"], "i": 0, "nodes": 0, "depth": 0, "refs": PackedStringArray(), "error": ""}
	var ast: Variant = _p_or(st)
	if str(st["error"]).is_empty() and _tok(st)[0] != "end":
		st["error"] = "Unexpected “%s”." % str(_tok(st)[1])
	if str(st["error"]).is_empty():
		var lerr := _check_lists(ast, false)
		if not lerr.is_empty():
			st["error"] = lerr
	if not str(st["error"]).is_empty():
		out["error"] = st["error"]
		return out
	out["ok"] = true
	out["ast"] = ast
	out["refs"] = st["refs"]
	return out


## compile() through the LRU cache of CACHE_SIZE sources. The result is shared: never change it.
static func compile_cached(src: String) -> Dictionary:
	if _cache.has(src):
		_cache_order.erase(src)
		_cache_order.append(src)
		return _cache[src]
	var c := compile(src)
	_cache[src] = c
	_cache_order.append(src)
	while _cache_order.size() > CACHE_SIZE:
		_cache.erase(_cache_order.pop_front())
	return c


## Evaluate a compiled AST. resolve(ref: String) -> float | int | bool | Array (list refs) | null (unknown -> error).
## -> {ok, value: float | bool, error}
static func eval_ast(ast: Array, resolve: Callable) -> Dictionary:
	var st := {"error": "", "resolve": resolve}
	var v: Variant = _eval(ast, st)
	if not str(st["error"]).is_empty():
		return {"ok": false, "value": null, "error": st["error"]}
	if v is Array:
		return {"ok": false, "value": null, "error": "A list can only be used inside sum() or count()."}
	if not (v is bool):
		v = float(v)
		if not _in_range(v):
			return {"ok": false, "value": null, "error": "The result is out of range (at most %d)." % int(MAX_RESULT)}
	return {"ok": true, "value": v, "error": ""}


## compile_cached + eval_ast. -> {ok, value, error}
static func evaluate(src: String, resolve: Callable) -> Dictionary:
	var c := compile_cached(src)
	if not bool(c["ok"]):
		return {"ok": false, "value": null, "error": c["error"]}
	return eval_ast(c["ast"], resolve)


## A value as a number (bool -> 1/0, anything else -> 0).
static func num(v: Variant) -> float:
	if v is bool:
		return 1.0 if v else 0.0
	if v is float or v is int:
		return float(v)
	return 0.0


## Truthiness of a value (numbers: != 0).
static func truthy(v: Variant) -> bool:
	if v is bool:
		return v
	return num(v) != 0.0


## Topological order of template calc keys ({key: formula}); a calc refers to another one with @calc.<key>.
## -> {ok, order: Array[String], cycle: Array[String] (keys of one cycle, empty when ok), error}
## Unknown @calc keys and formulas that do not compile are reported in error (ok false) but do not stop the ordering.
static func order(calc: Dictionary) -> Dictionary:
	var deps := {}
	var errs := PackedStringArray()
	var keys: Array[String] = []
	for k: Variant in calc:
		keys.append(str(k))
	keys.sort()
	for k in keys:
		var d: Array[String] = []
		var c := compile_cached(str(calc[k]))
		if not bool(c["ok"]):
			errs.append("%s: %s" % [k, c["error"]])
		else:
			for r: String in c["refs"]:
				if r.begins_with("calc."):
					var dep := r.substr(5)
					if not calc.has(dep):
						errs.append("%s: “@calc.%s” does not exist." % [k, dep])
					elif not d.has(dep):
						d.append(dep)
		deps[k] = d
	var out: Array[String] = []
	var state := {}      # key -> 1 visiting, 2 done
	var cycle: Array[String] = []
	for k in keys:
		if cycle.is_empty():
			_visit(k, deps, state, out, [], cycle)
	if not cycle.is_empty():
		return {"ok": false, "order": out, "cycle": cycle, "error": "Calculations refer to each other in a circle: %s." % " → ".join(PackedStringArray(cycle))}
	return {"ok": errs.is_empty(), "order": out, "cycle": [], "error": "; ".join(errs)}


## Fill a dice template: every {formula} is replaced by its value ("1d20+{@skill.athletics}" -> "1d20+6"), "+-" is folded
## to "-" and "--" to "+". The result must be a valid DiceEngine formula. -> {ok, formula, error}
static func dice_text(template: String, resolve: Callable) -> Dictionary:
	var parts := split_dice(template)
	if not bool(parts["ok"]):
		return {"ok": false, "formula": "", "error": parts["error"]}
	var out := ""
	for p: Variant in parts["parts"]:
		if p is String:
			out += p
			continue
		var r := evaluate(str((p as Array)[0]), resolve)
		if not bool(r["ok"]):
			return {"ok": false, "formula": "", "error": r["error"]}
		out += str(int(floor(num(r["value"]))))
	out = fold_signs(out)
	var parsed := DiceEngine.parse(out)
	if not bool(parsed["ok"]):
		return {"ok": false, "formula": out, "error": str(parsed["error"])}
	return {"ok": true, "formula": out, "error": ""}


## A dice template cut into text parts (String) and formulas ([source]). -> {ok, parts: Array, exprs: Array[String], error}
static func split_dice(template: String) -> Dictionary:
	var res := {"ok": false, "parts": [], "exprs": [], "error": ""}
	if template.length() > MAX_LEN:
		res["error"] = "The dice text is too long (at most %d characters)." % MAX_LEN
		return res
	var parts: Array = []
	var exprs: Array[String] = []
	var i := 0
	var text := ""
	while i < template.length():
		var c := template[i]
		if c == "}":
			res["error"] = "Unmatched “}”."
			return res
		if c == "{":
			var j := template.find("}", i + 1)
			var nested := template.find("{", i + 1)
			if j < 0 or (nested >= 0 and nested < j):
				res["error"] = "Unmatched “{”."
				return res
			if not text.is_empty():
				parts.append(text)
				text = ""
			var e := template.substr(i + 1, j - i - 1)
			parts.append([e])
			exprs.append(e)
			i = j + 1
			continue
		text += c
		i += 1
	if not text.is_empty():
		parts.append(text)
	res["ok"] = true
	res["parts"] = parts
	res["exprs"] = exprs
	return res


## "+-" -> "-", "-+" -> "-", "--" -> "+", "++" -> "+" (spaces between the signs are dropped).
static func fold_signs(s: String) -> String:
	var rx := RegEx.create_from_string("([+\\-])\\s*([+\\-])")
	var prev := ""
	while prev != s:
		prev = s
		var m := rx.search(s)
		if m == null:
			break
		var a := m.get_string(1)
		var b := m.get_string(2)
		s = s.substr(0, m.get_start()) + ("+" if a == b else "-") + s.substr(m.get_end())
	return s


## Whitelist check of a ref (with or without "@"): known namespace and shape. List refs pass too (see is_list_ref).
static func namespace_ok(ref: String) -> bool:
	var r := ref.trim_prefix("@")
	var p := r.split(".")
	if p.is_empty() or not _is_ident(p[0]):
		return false
	for i in range(1, p.size()):
		if not _is_seg(p[i]):
			return false
	var head := p[0]
	match p.size():
		1:
			return PLAIN.has(head)
		2:
			var a := p[1]
			match head:
				"ability", "mod", "save", "check":
					return ABILITIES.has(a)
				"skill", "passive", "class", "custom", "calc":
					return _is_ident(a)
				"speed":
					return SPEED_MODES.has(a)
				"hp":
					return a == "max" or a == "temp"
				"spell":
					return a in ["any", "dc", "attack"]
				"coins":
					return COINS.has(a)
				"items":
					return a == "weight"
				"spells":
					return a == "prepared"
			return false
		3:
			match head:
				"class_col":
					return _is_ident(p[1]) and _is_seg(p[2])
				"slots":
					return p[1].is_valid_int() and int(p[1]) >= 1 and int(p[1]) <= 9 and str(int(p[1])) == p[1] and p[2] in ["max", "used"]
				"res":
					return _is_ident(p[1]) and p[2] in ["max", "used"]
			return false
	return false


static func is_list_ref(ref: String) -> bool:
	return LIST_REFS.has(ref.trim_prefix("@"))

# ================================================================ lexer

static func _is_ident(s: String) -> bool:
	if _ident_re == null:
		_ident_re = RegEx.create_from_string("^[a-z][a-z0-9_]{0,39}$")
	return _ident_re.search(s) != null


static func _is_seg(s: String) -> bool:
	if _seg_re == null:
		_seg_re = RegEx.create_from_string("^[a-z0-9_]{1,40}$")
	return _seg_re.search(s) != null


static func _is_digit(c: String) -> bool:
	return c >= "0" and c <= "9"


static func _is_lower(c: String) -> bool:
	return c >= "a" and c <= "z"


static func _is_word(c: String) -> bool:
	return _is_lower(c) or _is_digit(c) or c == "_"


## -> {toks: [[kind, value, pos]], error}; kinds: num, ref, id, op, end
static func _lex(src: String) -> Dictionary:
	var toks: Array = []
	var i := 0
	var n := src.length()
	while i < n:
		var c := src[i]
		if c == " " or c == "\t":
			i += 1
			continue
		if _is_digit(c):
			var j := i
			while j < n and _is_digit(src[j]):
				j += 1
			if j < n and src[j] == ".":
				if j + 1 >= n or not _is_digit(src[j + 1]):
					return {"toks": [], "error": "Invalid number at position %d." % (i + 1)}
				j += 1
				while j < n and _is_digit(src[j]):
					j += 1
			if j < n and (_is_word(src[j]) or src[j] == "@"):
				return {"toks": [], "error": "Invalid number at position %d." % (i + 1)}
			var v := src.substr(i, j - i).to_float()
			if v > MAX_RESULT:
				return {"toks": [], "error": "Numbers larger than %d are not supported." % int(MAX_RESULT)}
			toks.append(["num", v, i])
			i = j
			continue
		if c == "@":
			var j := i + 1
			var segs := PackedStringArray()
			while true:
				var k := j
				while k < n and _is_word(src[k]):
					k += 1
				var seg := src.substr(j, k - j)
				if segs.is_empty() and not _is_ident(seg):
					return {"toks": [], "error": "Invalid reference at position %d." % (i + 1)}
				if not segs.is_empty() and not _is_seg(seg):
					return {"toks": [], "error": "Invalid reference at position %d." % (i + 1)}
				segs.append(seg)
				j = k
				if j < n and src[j] == ".":
					j += 1
					continue
				break
			if j < n and (src[j] == "@" or (src[j] >= "A" and src[j] <= "Z")):
				return {"toks": [], "error": "Invalid reference at position %d." % (i + 1)}
			toks.append(["ref", ".".join(segs), i])
			i = j
			continue
		if _is_lower(c):
			var j := i
			while j < n and _is_word(src[j]):
				j += 1
			var w := src.substr(i, j - i)
			if not (w in ["and", "or", "not", "true", "false"]) and not FUNCS.has(w):
				return {"toks": [], "error": "Unknown name “%s”." % w}
			toks.append(["id", w, i])
			i = j
			continue
		var two := src.substr(i, 2)
		if two in ["==", "!=", "<=", ">="]:
			toks.append(["op", two, i])
			i += 2
			continue
		if c in ["+", "-", "*", "/", "%", "<", ">", "(", ")", ","]:
			toks.append(["op", c, i])
			i += 1
			continue
		return {"toks": [], "error": "Unexpected character “%s” at position %d." % [c if c.unicode_at(0) >= 32 else "?", i + 1]}
	toks.append(["end", "", n])
	return {"toks": toks, "error": ""}

# ================================================================ parser

static func _tok(st: Dictionary) -> Array:
	return (st["toks"] as Array)[int(st["i"])]


static func _is_op(st: Dictionary, op: String) -> bool:
	var t := _tok(st)
	return (t[0] == "op" or t[0] == "id") and str(t[1]) == op


static func _node(st: Dictionary, n: Array) -> Variant:
	st["nodes"] = int(st["nodes"]) + 1
	if int(st["nodes"]) > MAX_NODES and str(st["error"]).is_empty():
		st["error"] = "The formula is too complex (at most %d parts)." % MAX_NODES
		return null
	return n


static func _enter(st: Dictionary) -> bool:
	st["depth"] = int(st["depth"]) + 1
	if int(st["depth"]) > MAX_DEPTH:
		if str(st["error"]).is_empty():
			st["error"] = "The formula is nested too deeply (at most %d levels)." % MAX_DEPTH
		return false
	return true


static func _leave(st: Dictionary) -> void:
	st["depth"] = int(st["depth"]) - 1


static func _failed(st: Dictionary) -> bool:
	return not str(st["error"]).is_empty()


static func _p_or(st: Dictionary) -> Variant:
	var left: Variant = _p_and(st)
	while not _failed(st) and _is_op(st, "or"):
		st["i"] = int(st["i"]) + 1
		var right: Variant = _p_and(st)
		if _failed(st):
			return null
		left = _node(st, ["or", left, right])
	return left


static func _p_and(st: Dictionary) -> Variant:
	var left: Variant = _p_not(st)
	while not _failed(st) and _is_op(st, "and"):
		st["i"] = int(st["i"]) + 1
		var right: Variant = _p_not(st)
		if _failed(st):
			return null
		left = _node(st, ["and", left, right])
	return left


static func _p_not(st: Dictionary) -> Variant:
	if _is_op(st, "not"):
		st["i"] = int(st["i"]) + 1
		if not _enter(st):
			return null
		var a: Variant = _p_not(st)
		_leave(st)
		if _failed(st):
			return null
		return _node(st, ["not", a])
	return _p_cmp(st)


static func _p_cmp(st: Dictionary) -> Variant:
	var left: Variant = _p_sum(st)
	if _failed(st):
		return null
	var t := _tok(st)
	if t[0] == "op" and CMP_OPS.has(str(t[1])):
		st["i"] = int(st["i"]) + 1
		var right: Variant = _p_sum(st)
		if _failed(st):
			return null
		var t2 := _tok(st)
		if t2[0] == "op" and CMP_OPS.has(str(t2[1])):
			st["error"] = "Comparisons cannot be chained; use “and”."
			return null
		return _node(st, ["cmp", str(t[1]), left, right])
	return left


static func _p_sum(st: Dictionary) -> Variant:
	var left: Variant = _p_term(st)
	while not _failed(st) and (_is_op(st, "+") or _is_op(st, "-")):
		var op := str(_tok(st)[1])
		st["i"] = int(st["i"]) + 1
		var right: Variant = _p_term(st)
		if _failed(st):
			return null
		left = _node(st, ["bin", op, left, right])
	return left


static func _p_term(st: Dictionary) -> Variant:
	var left: Variant = _p_unary(st)
	while not _failed(st) and (_is_op(st, "*") or _is_op(st, "/") or _is_op(st, "%")):
		var op := str(_tok(st)[1])
		st["i"] = int(st["i"]) + 1
		var right: Variant = _p_unary(st)
		if _failed(st):
			return null
		left = _node(st, ["bin", op, left, right])
	return left


static func _p_unary(st: Dictionary) -> Variant:
	if _is_op(st, "-"):
		st["i"] = int(st["i"]) + 1
		if not _enter(st):
			return null
		var a: Variant = _p_unary(st)
		_leave(st)
		if _failed(st):
			return null
		return _node(st, ["neg", a])
	return _p_primary(st)


static func _p_primary(st: Dictionary) -> Variant:
	var t := _tok(st)
	var kind := str(t[0])
	var v: Variant = t[1]
	match kind:
		"num":
			st["i"] = int(st["i"]) + 1
			return _node(st, ["num", float(v)])
		"ref":
			st["i"] = int(st["i"]) + 1
			var r := str(v)
			if not namespace_ok(r):
				st["error"] = "Unknown reference “@%s”." % r
				return null
			st["ref_count"] = int(st.get("ref_count", 0)) + 1
			if int(st["ref_count"]) > MAX_REFS:
				st["error"] = "Too many references (at most %d)." % MAX_REFS
				return null
			var refs: PackedStringArray = st["refs"]
			if not refs.has(r):
				refs.append(r)
				st["refs"] = refs
			return _node(st, ["ref", r])
		"id":
			var w := str(v)
			if w == "true" or w == "false":
				st["i"] = int(st["i"]) + 1
				return _node(st, ["bool", w == "true"])
			if FUNCS.has(w):
				return _p_call(st, w)
			st["error"] = "Unexpected “%s”." % w
			return null
		"op":
			if str(v) == "(":
				st["i"] = int(st["i"]) + 1
				if not _enter(st):
					return null
				var e: Variant = _p_or(st)
				_leave(st)
				if _failed(st):
					return null
				if not _is_op(st, ")"):
					st["error"] = "Missing “)”."
					return null
				st["i"] = int(st["i"]) + 1
				return e
			st["error"] = "Unexpected “%s”." % str(v)
			return null
	st["error"] = "The formula ends too early."
	return null


static func _p_call(st: Dictionary, name: String) -> Variant:
	st["i"] = int(st["i"]) + 1
	if not _is_op(st, "("):
		st["error"] = "“%s” needs “(”." % name
		return null
	st["i"] = int(st["i"]) + 1
	if not _enter(st):
		return null
	var args: Array = []
	if not _is_op(st, ")"):
		while true:
			var a: Variant = _p_or(st)
			if _failed(st):
				_leave(st)
				return null
			args.append(a)
			if args.size() > MAX_ARGS:
				st["error"] = "Too many arguments (at most %d)." % MAX_ARGS
				_leave(st)
				return null
			if _is_op(st, ","):
				st["i"] = int(st["i"]) + 1
				continue
			break
	_leave(st)
	if not _is_op(st, ")"):
		st["error"] = "Missing “)”."
		return null
	st["i"] = int(st["i"]) + 1
	var ar: Array = FUNCS[name]
	if args.size() < int(ar[0]) or args.size() > int(ar[1]):
		st["error"] = "%s() takes %s." % [name, ("%d argument(s)" % int(ar[0])) if ar[0] == ar[1] else ("%d to %d arguments" % [int(ar[0]), int(ar[1])])]
		return null
	return _node(st, ["call", name, args])


## List refs may only stand directly inside sum() / count(). -> "" or an error
static func _check_lists(n: Variant, allowed: bool) -> String:
	if not (n is Array):
		return ""
	var a: Array = n
	match str(a[0]):
		"ref":
			if is_list_ref(str(a[1])) and not allowed:
				return "“@%s” is a list: use it inside sum() or count()." % str(a[1])
			return ""
		"num", "bool":
			return ""
		"call":
			var lists_ok := str(a[1]) == "sum" or str(a[1]) == "count"
			for x: Variant in a[2]:
				var e := _check_lists(x, lists_ok)
				if not e.is_empty():
					return e
			return ""
	for k in range(1, a.size()):
		if a[k] is Array:
			var e := _check_lists(a[k], false)
			if not e.is_empty():
				return e
	return ""

# ================================================================ evaluation

static func _in_range(v: float) -> bool:
	return not is_nan(v) and not is_inf(v) and absf(v) <= MAX_RESULT


static func _fail(st: Dictionary, msg: String) -> Variant:
	if str(st["error"]).is_empty():
		st["error"] = msg
	return null


static func _numv(st: Dictionary, v: Variant) -> float:
	var f := num(v)
	if not _in_range(f):
		_fail(st, "The result is out of range (at most %d)." % int(MAX_RESULT))
	return f


static func _eval(n: Variant, st: Dictionary) -> Variant:
	if not str(st["error"]).is_empty():
		return null
	if not (n is Array) or (n as Array).is_empty():
		return _fail(st, "Invalid formula.")
	var a: Array = n
	match str(a[0]):
		"num":
			return float(a[1])
		"bool":
			return bool(a[1])
		"ref":
			return _resolve(st, str(a[1]))
		"neg":
			var v: Variant = _eval(a[1], st)
			if _failed(st):
				return null
			return -_numv(st, v)
		"not":
			var v: Variant = _eval(a[1], st)
			if _failed(st):
				return null
			return not truthy(v)
		"and":
			var l: Variant = _eval(a[1], st)
			if _failed(st):
				return null
			if not truthy(l):
				return false
			var r: Variant = _eval(a[2], st)
			if _failed(st):
				return null
			return truthy(r)
		"or":
			var l: Variant = _eval(a[1], st)
			if _failed(st):
				return null
			if truthy(l):
				return true
			var r: Variant = _eval(a[2], st)
			if _failed(st):
				return null
			return truthy(r)
		"cmp":
			var l := _numv(st, _eval(a[2], st))
			var r := _numv(st, _eval(a[3], st))
			if _failed(st):
				return null
			match str(a[1]):
				"==":
					return is_equal_approx(l, r)
				"!=":
					return not is_equal_approx(l, r)
				"<":
					return l < r
				"<=":
					return l <= r
				">":
					return l > r
				">=":
					return l >= r
			return _fail(st, "Invalid formula.")
		"bin":
			var l := _numv(st, _eval(a[2], st))
			var r := _numv(st, _eval(a[3], st))
			if _failed(st):
				return null
			var res := 0.0
			match str(a[1]):
				"+":
					res = l + r
				"-":
					res = l - r
				"*":
					res = l * r
				"/":
					if r == 0.0:
						return _fail(st, "Division by zero.")
					res = floor(l / r)
				"%":
					if r == 0.0:
						return _fail(st, "Division by zero.")
					res = l - r * floor(l / r)
			return _numv(st, res)
		"call":
			return _call(st, str(a[1]), a[2])
	return _fail(st, "Invalid formula.")


static func _resolve(st: Dictionary, ref: String) -> Variant:
	var cb: Callable = st["resolve"]
	if not cb.is_valid():
		return _fail(st, "No value for “@%s”." % ref)
	var v: Variant = cb.call(ref)
	if v == null:
		return _fail(st, "No value for “@%s”." % ref)
	if is_list_ref(ref):
		if v is Array:
			return v
		if v is float or v is int or v is bool:
			return [v]
		return _fail(st, "No value for “@%s”." % ref)
	if v is bool:
		return v
	if v is float or v is int:
		return _numv(st, v)
	return _fail(st, "No value for “@%s”." % ref)


static func _call(st: Dictionary, name: String, args: Array) -> Variant:
	if name == "if":
		var c: Variant = _eval(args[0], st)
		if _failed(st):
			return null
		return _eval(args[1] if truthy(c) else args[2], st)
	var vals: Array = []
	for x: Variant in args:
		var v: Variant = _eval(x, st)
		if _failed(st):
			return null
		vals.append(v)
	match name:
		"sum", "count":
			var total := 0.0
			for v: Variant in vals:
				if v is Array:
					for e: Variant in v:
						total += (1.0 if truthy(e) else 0.0) if name == "count" else _numv(st, e)
				else:
					total += (1.0 if truthy(v) else 0.0) if name == "count" else _numv(st, v)
			return _numv(st, total)
		"min", "max":
			var best := _numv(st, vals[0])
			for k in range(1, vals.size()):
				var f := _numv(st, vals[k])
				best = minf(best, f) if name == "min" else maxf(best, f)
			return best
		"floor":
			return floor(_numv(st, vals[0]))
		"ceil":
			return ceil(_numv(st, vals[0]))
		"round":
			return round(_numv(st, vals[0]))
		"abs":
			return absf(_numv(st, vals[0]))
		"clamp":
			var lo := _numv(st, vals[1])
			var hi := _numv(st, vals[2])
			return clampf(_numv(st, vals[0]), minf(lo, hi), maxf(lo, hi))
		"mod":
			return floor((_numv(st, vals[0]) - 10.0) / 2.0)
	return _fail(st, "Unknown function “%s”." % name)

# ================================================================ calc ordering helper

static func _visit(k: String, deps: Dictionary, state: Dictionary, out: Array[String], path: Array, cycle: Array[String]) -> void:
	if int(state.get(k, 0)) == 2 or not cycle.is_empty():
		return
	if int(state.get(k, 0)) == 1:
		var at := path.find(k)
		for x in range(at, path.size()):
			cycle.append(str(path[x]))
		cycle.append(k)
		return
	state[k] = 1
	path.append(k)
	for d: String in deps.get(k, []):
		_visit(d, deps, state, out, path, cycle)
		if not cycle.is_empty():
			return
	path.pop_back()
	state[k] = 2
	out.append(k)
