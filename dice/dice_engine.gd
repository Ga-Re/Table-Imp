class_name DiceEngine
extends RefCounted
## Dice notation parser + evaluator. Pure static, headless-safe, seedable (opts.seed / opts.rng).
##
## Notation (case-insensitive; "W" works like "d" for German notation, "−" like "-"):
##   NdM  d20  4d6  d%  (= d100)  dF (Fudge: −1/0/+1)  constants  + / − between terms
##   keep / drop:  4d6kh3  2d20kl1  4d6k3 (= kh3)  4d6dl1  4d6d1 (= dl1)  5d6dh2
##   exploding:    3d6!  (re-roll and add on the maximum)  1d6!>=5  1d10!>8
##   compounding:  3d6!!  1d10!!>8  (the explosions are added into ONE die: "6+6+2" = one 14)
##   rerolls:      2d6r1 (re-roll ones, repeatedly)  2d6ro1 (once)  1d20r<3
##   min / max:    4d6min2  2d8max6  (each die is raised / capped)
##   crit ranges:  1d20cs>=19 / 1d20cs19 (= cs>=19) / cs>18 / cs=19 · 1d20cf<=2 / cf2 (= cf<=2) — per dice group, or
##                 standing alone ("d20+7 cs>=19") for the d20; they set result.crit / fumble (and so crit damage)
##   arithmetic:   * / × ÷ with the usual precedence and parentheses: "(2d6+3)*2", "8d6/2", "2*(1d4+1)+3".
##                 Division rounds DOWN after every division step (5e: "round down"), e.g. 7/2 = 3, −7/2 = −4.
##   advantage:    "d20 adv", "1d20+5 dis", "adv" (alone = 1d20) — also "advantage", "Vorteil", "Nachteil"
##   target:       "1d20+4 vs 15" / "dc 15" → result.success (one target per formula)
##   labels:       "2d6+3 slashing" (trailing text), "Scimitar: 1d6+2", per term: "1d8[piercing]+2d6[fire]",
##                 per group: "(1d8+3)[fire]*2"
##   limits:       MAX_LEN characters, MAX_TERMS terms, MAX_DEPTH nested parentheses, MAX_DICE dice, results bounded by
##                 MAX_RESULT (no int64 overflow), a divisor that can be 0 is rejected — every limit is a readable error.
##
## roll() result (Dictionary):
##   ok, error (translated, "" when ok), formula (input), notation (canonical), label, mode ("" | "adv" | "dis"),
##   crit / fumble (a single kept d20 showed 20 / 1), total (int), target (-1 = none), success (bool),
##   critical_damage (bool: dice were doubled), terms: [{kind "dice"|"num", sign ±1, count, sides (0 = Fudge),
##   notation, label, subtotal, dice: [{value, kept, exploded, rerolled, raw, crit?, fumble?, chain? (compounded
##   faces)}]}], breakdown (text), crit_raw (face of the crit/fumble candidate die, -1 = none), crit_sides (sides
##   of that die's group). Words for crits / fumbles: crit_text(result) ("Natural 20!" only for a 20 on a d20).
##   Formulas with * or / (non-linear) also carry expr (the expression tree: {t "leaf", i} | {t "neg", a} |
##   {t "paren", a, label} | {t "op", op "+"|"-"|"*"|"/", a, b}); their terms all have sign 1 and the total is the
##   tree's value. Formulas with only + and − keep the flat signed term list (no expr), exactly as before.

const MAX_LEN := 2000             # characters of one formula
const MAX_TERMS := 200            # numbers + dice groups of one formula
const MAX_DEPTH := 16             # nested parentheses
const MAX_RESULT := 1.0e15        # largest possible |value| of any part (keeps totals far from int64 overflow)
const MAX_PMF := 20000            # support size of an exact distribution (averages of divisions)
const MAX_DICE := 1000
const MAX_SIDES := 100000
const MAX_EXTRA := 10000          # extra dice (explosions + rerolls) per ROLL, all groups together → result.capped
const MAX_CONST := 1000000        # largest constant / DC / min / max value (keeps totals far from int64 overflow)
const BREAKDOWN_DICE := 40        # dice values listed per group in the breakdown text (rest: "… N more")
const STATS_BUDGET := 300000      # work units for the exact average of keep/drop groups (else: no average)
const STATS_DEADLINE_USEC := 40000   # wall-clock cap of one stats() call's exact work (else: "average not computed")
const ADV_WORDS := ["advantage", "adv", "vorteil"]
const DIS_WORDS := ["disadvantage", "dis", "nachteil"]

const TOO_BIG := 10000000000     # stands for any literal with more than 9 digits

static var _rng: RandomNumberGenerator


static func _default_rng() -> RandomNumberGenerator:
	if _rng == null:
		_rng = RandomNumberGenerator.new()
		_rng.randomize()
	return _rng


static func _rng_for(opts: Dictionary) -> RandomNumberGenerator:
	if opts.get("rng") is RandomNumberGenerator:
		return opts["rng"]
	if opts.has("seed"):
		var r := RandomNumberGenerator.new()
		r.seed = int(opts["seed"])
		return r
	return _default_rng()

# ================================================================ parse

## Parse a formula. → {ok, error, terms, label, mode, target, notation, expr (only for formulas with * or /)}
## Each dice term: {kind "dice", sign, count, sides (0 = Fudge), keep ("" | "kh" | "kl" | "dh" | "dl"), keep_n,
## explode (compare dict or {}), compound (bool, "!!"), reroll (compare dict or {}), reroll_once, min, max (0 = none),
## crit_cmp / fumble_cmp (compare dicts, only when cs / cf was given), label}.
static func parse(formula: String) -> Dictionary:
	var out := {"ok": false, "error": "", "terms": [], "label": "", "mode": "", "target": -1, "notation": ""}
	var src := _normalize(formula)
	if src.strip_edges().is_empty():
		out["error"] = I18n.t("Enter a dice formula, e.g. 2d6+3.")
		return out
	if src.length() > MAX_LEN:
		out["error"] = I18n.t("The formula is too long (at most %d characters).") % MAX_LEN
		return out
	# ---- words that can stand anywhere: adv/dis, vs/dc N
	var mode_rx := RegEx.create_from_string("(?i)(?<![a-z])(advantage|disadvantage|vorteil|nachteil|adv|dis)(?![a-z])")
	for m in mode_rx.search_all(src):
		var w := m.get_string(1).to_lower()
		var mode := "adv" if w in ADV_WORDS else "dis"
		if not str(out["mode"]).is_empty() and out["mode"] != mode:
			out["error"] = I18n.t("Advantage and disadvantage cancel each other out; use only one.")
			return out
		out["mode"] = mode
	src = mode_rx.sub(src, " ", true)
	var vs_rx := RegEx.create_from_string("(?i)(?<![a-z])(vs\\.?|dc|sg)\\s*(\\d+)")
	var vms := vs_rx.search_all(src)
	if vms.size() > 1:
		out["error"] = I18n.t("Only one target (vs / DC) per formula.")
		return out
	var vm: RegExMatch = vms[0] if not vms.is_empty() else null
	if vm != null:
		var tv := _read_int(vm.get_string(2).to_lower(), 0)
		if int(tv[0]) > MAX_CONST:
			out["error"] = I18n.t("Numbers larger than %d are not supported.") % MAX_CONST
			return out
		out["target"] = int(tv[0])
		src = src.substr(0, vm.get_start()) + " " + src.substr(vm.get_end())
	# ---- crit ranges standing alone ("d20+7 cs>=19", "cf<=2"): they belong to the d20 of the formula
	var loose := {}
	var cr_rx := RegEx.create_from_string("(?i)(?:^|(?<=[\\s,]))(cs|cf)\\s*(>=|<=|>|<|=)?\\s*(\\d+)(?!\\d)")
	for m in cr_rx.search_all(src):
		var key := m.get_string(1).to_lower()
		if loose.has(key):
			out["error"] = I18n.t("Only one %s rule per dice group.") % key
			return out
		var cv := _read_int(m.get_string(3), 0)
		if int(cv[0]) > MAX_CONST:
			out["error"] = I18n.t("Numbers larger than %d are not supported.") % MAX_CONST
			return out
		var op := m.get_string(2)
		loose[key] = {"op": op if not op.is_empty() else (">=" if key == "cs" else "<="), "v": int(cv[0])}
	src = cr_rx.sub(src, " ", true)
	src = src.strip_edges()
	# ---- leading "Label: formula"
	var colon := src.find(":")
	if colon > 0 and not str(src.substr(0, colon)).strip_edges().is_empty():
		var head := src.substr(0, colon).strip_edges()
		if RegEx.create_from_string("^[^0-9\\[\\]()+\\-*/×÷]+$").search(head) != null and not _is_dice_word(head):
			out["label"] = head
			src = src.substr(colon + 1).strip_edges()
	# ---- outer parentheses (also "((1d8 + 3))")
	while src.begins_with("(") and _matching_paren(src, 0) == src.length() - 1:
		src = src.substr(1, src.length() - 2).strip_edges()
	var st := {"src": src, "low": src.to_lower(), "i": 0, "n": src.length(), "terms": [], "depth": 0, "error": "",
		"nonlinear": false, "grouped": false}
	var node: Variant = null
	_skip(st)
	if int(st["i"]) < int(st["n"]):
		var i0 := int(st["i"])
		var lw: String = st["low"]
		if _is_letter(lw[i0]) and not str(out["mode"]).is_empty() and _parse_term(src, lw, i0).is_empty():
			out["label"] = src.substr(i0).strip_edges()    # "adv Stealth" → the label of an implied d20
		else:
			node = _p_expr(st)
			if not str(st["error"]).is_empty():
				out["error"] = st["error"]
				return out
			_skip(st)
			var i := int(st["i"])
			if i < int(st["n"]):
				var c := lw[i]
				if c == ")":
					out["error"] = I18n.t("Unexpected “)” at position %d.") % (i + 1)
					return out
				var spaced := i > 0 and (lw[i - 1] == " " or lw[i - 1] == "\t")
				if not ((_is_letter(c) and spaced) or c == ":" or c == "," or c == "#"):
					out["error"] = I18n.t("Expected an operator (+ − * /) before “%s” (position %d).") % [src[i], i + 1]
					return out
				var tail := src.substr(i).strip_edges().trim_prefix(":").trim_prefix(",").strip_edges()
				# "2d6,1d4" / "1,5d6" (German decimal comma) / "2d6 fire, 1d4 cold": dice after a comma are
				# never a label (they would silently not be rolled)
				var rest_src := src.substr(i)
				var comma := rest_src.find(",")
				while comma >= 0:
					var after := rest_src.substr(comma + 1).strip_edges()
					if _starts_with_dice(after):
						out["error"] = I18n.t("“%s” after the comma is a dice formula: join dice groups with + (no decimal numbers).") % after
						return out
					comma = rest_src.find(",", comma + 1)
				out["label"] = tail if str(out["label"]).is_empty() else "%s · %s" % [out["label"], tail]
	var terms: Array = st["terms"]
	if terms.is_empty() and str(out["mode"]).is_empty():
		out["error"] = I18n.t("No dice found. Try 1d20, 2d6+3 or d%.")
		return out
	# + and − only (also with parentheses): the flat signed term list of earlier versions; * or / keep the tree
	if node != null and not bool(st["nonlinear"]) and not bool(st["grouped"]):
		_flatten(node, 1, terms)
		node = null
	# ---- advantage / disadvantage on the first d20 (implied 1d20 only when there are no dice at all:
	#      "+3 adv" = 2d20kh1+3, but "2d6+3 adv" is an error — never merge an invented d20 into damage)
	if not str(out["mode"]).is_empty():
		var d20 := _first_d20(terms)
		var has_dice := false
		for t: Dictionary in terms:
			has_dice = has_dice or t["kind"] == "dice"
		if d20 < 0 and has_dice:
			out["error"] = I18n.t("Advantage and disadvantage need a d20 roll (e.g. “d20+5 adv”); this formula has no d20.")
			return out
		if d20 < 0:
			var implied := _dice_term(1, 20)
			if node == null:
				terms.push_front(implied)
				d20 = 0
			else:
				terms.append(implied)
				d20 = terms.size() - 1
				node = {"t": "op", "op": "+", "a": {"t": "leaf", "i": d20}, "b": node}
		var t: Dictionary = terms[d20]
		if int(t["count"]) != 1 or not str(t["keep"]).is_empty():
			out["error"] = I18n.t("Advantage and disadvantage need a single d20 (e.g. “d20+5 adv”).")
			return out
		t["count"] = 2
		t["keep"] = "kh" if out["mode"] == "adv" else "kl"
		t["keep_n"] = 1
	# ---- loose crit ranges → the first d20
	if not loose.is_empty():
		var d20 := _first_d20(terms)
		if d20 < 0:
			out["error"] = I18n.t("A crit range (cs / cf) on its own needs a d20 in the formula; for other dice write it right after the dice group, e.g. 1d12cs>=11.")
			return out
		var t: Dictionary = terms[d20]
		for key: String in loose:
			var field := "crit_cmp" if key == "cs" else "fumble_cmp"
			if t.has(field):
				out["error"] = I18n.t("Only one %s rule per dice group.") % key
				return out
			t[field] = loose[key]
		var ce := _check_crit(t)
		if not ce.is_empty():
			out["error"] = ce
			return out
	var dice_total := 0
	for t: Dictionary in terms:
		if t["kind"] == "dice":
			dice_total += int(t["count"])
	if dice_total > MAX_DICE:
		out["error"] = I18n.t("Too many dice (at most %d).") % MAX_DICE
		return out
	if node != null:
		if _bound(node, terms) > MAX_RESULT:
			out["error"] = I18n.t("This formula can produce numbers that are too large.")
			return out
		var dz := _zero_divisor(node, terms)
		if not dz.is_empty():
			out["error"] = I18n.t("Division by zero is possible: “%s” can be 0.") % dz
			return out
		out["expr"] = node
		out["terms"] = terms
		out["notation"] = expr_text(node, terms, false)
	else:
		out["terms"] = terms
		out["notation"] = notation_of(terms)
	out["ok"] = true
	return out


static func _first_d20(terms: Array) -> int:
	for k in terms.size():
		if terms[k]["kind"] == "dice" and int(terms[k]["sides"]) == 20:
			return k
	return -1

# ---------------------------------------------------------------- expression parser (recursive descent)

static func _skip(st: Dictionary) -> void:
	var low: String = st["low"]
	var i := int(st["i"])
	while i < int(st["n"]) and (low[i] == " " or low[i] == "\t"):
		i += 1
	st["i"] = i


static func _peek(st: Dictionary) -> String:
	_skip(st)
	var i := int(st["i"])
	return (st["low"] as String)[i] if i < int(st["n"]) else ""


## expr := product (("+" | "−") product)*
static func _p_expr(st: Dictionary) -> Variant:
	var left: Variant = _p_mul(st)
	while str(st["error"]).is_empty():
		var c := _peek(st)
		if c != "+" and c != "-":
			break
		st["i"] = int(st["i"]) + 1
		var right: Variant = _p_mul(st)
		if not str(st["error"]).is_empty():
			return null
		left = {"t": "op", "op": c, "a": left, "b": right}
	return left


## product := unary (("*" | "×" | "/" | "÷") unary)*
static func _p_mul(st: Dictionary) -> Variant:
	var left: Variant = _p_unary(st)
	while str(st["error"]).is_empty():
		var c := _peek(st)
		if not (c in ["*", "/", "×", "÷"]):
			break
		st["i"] = int(st["i"]) + 1
		st["nonlinear"] = true
		var right: Variant = _p_unary(st)
		if not str(st["error"]).is_empty():
			return null
		left = {"t": "op", "op": "*" if c == "*" or c == "×" else "/", "a": left, "b": right}
	return left


## unary := ("+" | "−")* primary
static func _p_unary(st: Dictionary) -> Variant:
	var neg := false
	while true:
		var c := _peek(st)
		if c != "+" and c != "-":
			break
		if c == "-":
			neg = not neg
		st["i"] = int(st["i"]) + 1
	var p: Variant = _p_primary(st)
	if p == null:
		return null
	return {"t": "neg", "a": p} if neg else p


## primary := "(" expr ")" ["[label]"] | number | dice group
static func _p_primary(st: Dictionary) -> Variant:
	_skip(st)
	var src: String = st["src"]
	var low: String = st["low"]
	var i := int(st["i"])
	var n := int(st["n"])
	var terms: Array = st["terms"]
	if i >= n:
		var prev := src.strip_edges(false, true)
		if prev.ends_with("("):
			st["error"] = I18n.t("Missing “)”.")
		elif terms.is_empty():
			st["error"] = I18n.t("No dice found. Try 1d20, 2d6+3 or d%.")
		else:
			st["error"] = I18n.t("The formula ends with an operator.")
		return null
	var c := low[i]
	if c == "(":
		st["depth"] = int(st["depth"]) + 1
		if int(st["depth"]) > MAX_DEPTH:
			st["error"] = I18n.t("Parentheses are nested too deeply (at most %d levels).") % MAX_DEPTH
			return null
		st["i"] = i + 1
		if _peek(st) == ")":
			st["error"] = I18n.t("Empty parentheses at position %d.") % (i + 1)
			return null
		var inner: Variant = _p_expr(st)
		if not str(st["error"]).is_empty():
			return null
		var j := int(st["i"])
		if _peek(st) != ")":
			j = int(st["i"])
			if j >= n:
				st["error"] = I18n.t("Missing “)”.")
			else:
				st["error"] = I18n.t("Expected an operator (+ − * /) before “%s” (position %d).") % [src[j], j + 1]
			return null
		st["i"] = int(st["i"]) + 1
		st["depth"] = int(st["depth"]) - 1
		var node := {"t": "paren", "a": inner, "label": ""}
		var lab := _read_label(src, int(st["i"]))
		if lab.size() == 2:
			node["label"] = lab[0]
			st["i"] = int(lab[1])
			st["grouped"] = true
		return node
	if c == ")":
		st["error"] = I18n.t("Unexpected “)” at position %d.") % (i + 1)
		return null
	var t := _parse_term(src, low, i)
	if t.has("error"):
		st["error"] = t["error"]
		return null
	if t.is_empty():
		st["error"] = I18n.t("Unexpected “%s” at position %d.") % [src[i], i + 1]
		return null
	st["i"] = int(t["end"])
	t.erase("end")
	t["sign"] = 1
	terms.append(t)
	if terms.size() > MAX_TERMS:
		st["error"] = I18n.t("Too many terms (at most %d).") % MAX_TERMS
		return null
	return {"t": "leaf", "i": terms.size() - 1}


## + / − only: give every leaf its sign (the old flat term list).
static func _flatten(node: Dictionary, sign: int, terms: Array) -> void:
	match str(node["t"]):
		"leaf":
			terms[int(node["i"])]["sign"] = sign
		"neg":
			_flatten(node["a"], -sign, terms)
		"paren":
			_flatten(node["a"], sign, terms)
		"op":
			_flatten(node["a"], sign, terms)
			_flatten(node["b"], sign if str(node["op"]) == "+" else -sign, terms)


## Largest |value| any part of the tree can reach (floats: no overflow while checking).
static func _bound(node: Dictionary, terms: Array) -> float:
	match str(node["t"]):
		"leaf":
			var t: Dictionary = terms[int(node["i"])]
			if t["kind"] == "num":
				return absf(float(t["value"]))
			var face := float(maxi(maxi(int(t["sides"]), int(t["min"])), 1))
			var cnt := float(t["count"]) * 2.0
			if not (t["explode"] as Dictionary).is_empty():
				cnt += MAX_EXTRA
			return cnt * face
		"neg", "paren":
			return _bound(node["a"], terms)
		"op":
			var a := _bound(node["a"], terms)
			var b := _bound(node["b"], terms)
			match str(node["op"]):
				"*": return a * b
				"/": return a
			return a + b
	return 0.0


## Notation of the first divisor whose range contains 0 ("" = none).
static func _zero_divisor(node: Dictionary, terms: Array) -> String:
	match str(node["t"]):
		"neg", "paren":
			return _zero_divisor(node["a"], terms)
		"op":
			var z := _zero_divisor(node["a"], terms)
			if z.is_empty():
				z = _zero_divisor(node["b"], terms)
			if z.is_empty() and str(node["op"]) == "/":
				var r := _tree_stats(node["b"], terms, {"left": 0})
				var lo_ok := int(r["min"]) > 0 and not bool(r["open_min"])
				var hi_ok := int(r["max"]) < 0 and not bool(r["open_max"])
				if not lo_ok and not hi_ok:
					z = expr_text(node["b"], terms, false)
			return z
	return ""


## Text of an expression tree: notation (re-parseable, "*" "/") or breakdown (dice values, "×" "÷").
static func expr_text(node: Dictionary, terms: Array, with_dice: bool) -> String:
	match str(node["t"]):
		"leaf":
			var t: Dictionary = terms[int(node["i"])]
			if with_dice:
				return _term_part(t)
			var part := term_notation(t)
			if not str(t.get("label", "")).is_empty():
				part += "[%s]" % t["label"]
			return part
		"neg":
			return ("−" if with_dice else "-") + expr_text(node["a"], terms, with_dice)
		"paren":
			var s := "(" + expr_text(node["a"], terms, with_dice) + ")"
			if not str(node.get("label", "")).is_empty():
				s += ("[%s]" if not with_dice else " %s") % node["label"]
			return s
		"op":
			var op := str(node["op"])
			var sym := op
			if with_dice:
				sym = {"+": "+", "-": "−", "*": "×", "/": "÷"}[op]
			return "%s %s %s" % [expr_text(node["a"], terms, with_dice), sym, expr_text(node["b"], terms, with_dice)]
	return ""


## Value of an expression tree from the rolled subtotals. Division rounds down (floor) at every step.
static func _eval(node: Dictionary, terms: Array, err: Dictionary) -> int:
	match str(node["t"]):
		"leaf":
			return int(terms[int(node["i"])]["subtotal"])
		"neg":
			return -_eval(node["a"], terms, err)
		"paren":
			return _eval(node["a"], terms, err)
		"op":
			var a := _eval(node["a"], terms, err)
			var b := _eval(node["b"], terms, err)
			match str(node["op"]):
				"+": return a + b
				"-": return a - b
				"*": return a * b
				"/":
					if b == 0:
						err["error"] = I18n.t("Division by zero.")
						return 0
					return floor_div(a, b)
	return 0


## a / b rounded down (towards −∞), as 5e rounds every division.
static func floor_div(a: int, b: int) -> int:
	var q := a / b
	if a % b != 0 and ((a < 0) != (b < 0)):
		q -= 1
	return q


static func _normalize(s: String) -> String:
	for ch in ["−", "–", "—", "‒"]:
		s = s.replace(ch, "-")
	return s.replace("＋", "+").replace(" ", " ")


## "d20" / "w6" / "d%" written without a count would look like a word.
static func _is_dice_word(s: String) -> bool:
	return RegEx.create_from_string("(?i)^[dw](\\d+|%|f)").search(s) != null


static func _matching_paren(s: String, open_at: int) -> int:
	var depth := 0
	for k in range(open_at, s.length()):
		if s[k] == "(":
			depth += 1
		elif s[k] == ")":
			depth -= 1
			if depth == 0:
				return k
	return -1


## True if s begins with a dice group (optionally signed): "1d4", "5d6 fire", "-d8", "W6".
static func _starts_with_dice(s: String) -> bool:
	var t := s.strip_edges().trim_prefix("+").trim_prefix("-").strip_edges()
	if t.is_empty():
		return false
	var term := _parse_term(t, t.to_lower(), 0)
	return not term.is_empty() and (term.has("error") or str(term.get("kind", "")) == "dice")


static func _is_letter(c: String) -> bool:
	return not c.is_empty() and ((c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or c.unicode_at(0) > 127)


static func _is_digit(c: String) -> bool:
	return c.length() == 1 and c >= "0" and c <= "9"


static func _read_int(low: String, i: int) -> Array:
	var j := i
	while j < low.length() and _is_digit(low[j]):
		j += 1
	if j == i:
		return [-1, i]
	var digits := low.substr(i, j - i).lstrip("0")
	if digits.length() > 9:
		return [TOO_BIG, j]      # never int() a huge literal (int64 overflow); every limit check rejects it
	return [int(digits) if not digits.is_empty() else 0, j]


static func _dice_term(count: int, sides: int) -> Dictionary:
	return {"kind": "dice", "sign": 1, "count": count, "sides": sides, "keep": "", "keep_n": 1,
		"explode": {}, "compound": false, "reroll": {}, "reroll_once": false, "min": 0, "max": 0, "label": ""}


## One term at i. {} = no term starts here; {"error": …} on a malformed term; else term + "end".
static func _parse_term(src: String, low: String, i: int) -> Dictionary:
	var n := low.length()
	var count := -1
	var r := _read_int(low, i)
	if int(r[0]) >= 0:
		count = int(r[0])
		i = int(r[1])
	var is_dice := i < n and (low[i] == "d" or low[i] == "w") and i + 1 < n and (_is_digit(low[i + 1]) or low[i + 1] == "%" or low[i + 1] == "f")
	if not is_dice:
		if count < 0:
			return {}
		if i < n and (low[i] == "d" or low[i] == "w") and (i + 1 >= n or not _is_letter(low[i + 1])):
			return {"error": I18n.t("A die needs a number of sides, e.g. d6.")}   # i18n-ok
		if count > MAX_CONST:
			return {"error": I18n.t("Numbers larger than %d are not supported.") % MAX_CONST}
		if low.substr(i, 2) in ["cs", "cf"]:
			return {"error": I18n.t("A crit range belongs to the dice: write 1d20cs>=19+7 or 1d20+7 cs>=19.")}
		var num := {"kind": "num", "sign": 1, "value": count, "label": "", "end": i}
		var lab := _read_label(src, i)
		if lab.size() == 2:
			num["label"] = lab[0]
			num["end"] = lab[1]
		return num
	if count == 0:
		return {"error": I18n.t("Roll at least one die.")}   # i18n-ok
	if count < 0:
		count = 1
	i += 1
	var sides := 0
	if low[i] == "%":
		sides = 100
		i += 1
	elif low[i] == "f":
		sides = 0
		i += 1
	else:
		r = _read_int(low, i)
		sides = int(r[0])
		i = int(r[1])
		if sides < 1:
			return {"error": I18n.t("A die needs at least one side.")}   # i18n-ok
		if sides > MAX_SIDES:
			return {"error": I18n.t("Dice with more than %d sides are not supported.") % MAX_SIDES}
	if count > MAX_DICE:
		return {"error": I18n.t("Too many dice (at most %d).") % MAX_DICE}
	var t := _dice_term(count, sides)
	# ---- modifiers
	while i < n:
		var rest := low.substr(i, 3)
		if rest.begins_with("kh") or rest.begins_with("kl") or rest.begins_with("dh") or rest.begins_with("dl") \
				or (low[i] == "k" and i + 1 < n and _is_digit(low[i + 1])) or (low[i] == "d" and i + 1 < n and _is_digit(low[i + 1])):
			if not str(t["keep"]).is_empty():
				return {"error": I18n.t("Only one keep/drop rule per dice group.")}
			var mode := low.substr(i, 2)
			if not (mode in ["kh", "kl", "dh", "dl"]):
				mode = "kh" if low[i] == "k" else "dl"
				i += 1
			else:
				i += 2
			r = _read_int(low, i)
			var kn := 1 if int(r[0]) < 0 else int(r[0])
			i = int(r[1])
			if kn > count or (mode.begins_with("k") and kn < 1):
				return {"error": I18n.t("Cannot keep or drop %d of %d dice.") % [kn, count]}
			t["keep"] = mode
			t["keep_n"] = kn
		elif low[i] == "!":
			if not (t["explode"] as Dictionary).is_empty():
				return {"error": I18n.t("Only one explode rule per dice group.")}
			if sides <= 1:
				return {"error": I18n.t("This die cannot explode.")}   # i18n-ok
			i += 1
			if i < n and low[i] == "!":     # "!!" compounding: the explosions add up into one die
				t["compound"] = true
				i += 1
			var cmp := _read_compare(low, i, {"op": "=", "v": sides})
			i = int(cmp["end"])
			cmp.erase("end")
			if _always(cmp, 1, sides):
				return {"error": I18n.t("Exploding on every result would never end.")}
			t["explode"] = cmp
		elif rest.begins_with("cs") or rest.begins_with("cf"):
			var key := rest.substr(0, 2)
			var field := "crit_cmp" if key == "cs" else "fumble_cmp"
			if t.has(field):
				return {"error": I18n.t("Only one %s rule per dice group.") % key}
			i += 2
			# a bare number means a range: cs19 = cs>=19, cf2 = cf<=2 (cs=19 stays exactly 19)
			var bare := i < n and not (low[i] in ["=", "<", ">"])
			var cmp := _read_compare(low, i, {})
			i = int(cmp["end"])
			cmp.erase("end")
			if not cmp.has("op"):
				return {"error": I18n.t("%s needs a number, e.g. cs>=19 or cf<=2.") % key}
			if int(cmp["v"]) > MAX_CONST:
				return {"error": I18n.t("Numbers larger than %d are not supported.") % MAX_CONST}
			if bare:
				cmp["op"] = ">=" if key == "cs" else "<="
			t[field] = cmp
		elif low[i] == "r" and not rest.begins_with("re"):
			i += 1
			var once := false
			if i < n and low[i] == "o":
				once = true
				i += 1
			var cmp := _read_compare(low, i, {})
			i = int(cmp["end"])
			cmp.erase("end")
			if not cmp.has("op"):
				return {"error": I18n.t("Reroll needs a value, e.g. r1 or r<3.")}
			if not (t["reroll"] as Dictionary).is_empty():
				return {"error": I18n.t("Only one reroll rule per dice group.")}
			if _always(cmp, (-1 if sides == 0 else 1), (1 if sides == 0 else sides)):
				return {"error": I18n.t("Rerolling every result would never end.")}
			t["reroll"] = cmp
			t["reroll_once"] = once
		elif rest == "min" or rest == "max":
			i += 3
			r = _read_int(low, i)
			if int(r[0]) < 0:
				return {"error": I18n.t("%s needs a number, e.g. min2.") % rest}
			if int(r[0]) > MAX_CONST:
				return {"error": I18n.t("Numbers larger than %d are not supported.") % MAX_CONST}
			if t.has("_" + rest):
				return {"error": I18n.t("Only one %s rule per dice group.") % rest}
			t["_" + rest] = true
			i = int(r[1])
			t[rest] = int(r[0])
		elif low[i] == "[":
			var lab := _read_label(src, i)
			if lab.size() != 2:
				return {"error": I18n.t("Missing “]”.")}
			t["label"] = lab[0]
			i = int(lab[1])
		else:
			break
	t.erase("_min")
	t.erase("_max")
	# explode + reroll: rerolled faces never stay, so if every face that CAN stay explodes, it never ends
	# ("1d6r<6!", "1d2!r1", "1d6!>=2r1"). A reroll-once rule can leave any face, which "!" already checked.
	if not (t["explode"] as Dictionary).is_empty() and not (t["reroll"] as Dictionary).is_empty() and not bool(t["reroll_once"]):
		var f_lo := -1 if sides == 0 else 1
		var f_hi := 1 if sides == 0 else sides
		var rr := _cmp_range(t["reroll"], f_lo, f_hi)
		var ex := _cmp_range(t["explode"], f_lo, f_hi)
		var stay: Array = [[f_lo, f_hi]] if rr[0] > rr[1] else [[f_lo, rr[0] - 1], [rr[1] + 1, f_hi]]
		var endless := true
		for piece: Array in stay:
			if int(piece[0]) <= int(piece[1]) and (int(piece[0]) < ex[0] or int(piece[1]) > ex[1]):
				endless = false
		if endless:
			return {"error": I18n.t("Exploding on every result would never end.")}
	var ce := _check_crit(t)
	if not ce.is_empty():
		return {"error": ce}
	t["end"] = i
	return t


## Faces of a die: [lowest, highest] (Fudge: −1..1).
static func _faces(t: Dictionary) -> Array:
	var sides := int(t["sides"])
	return [-1, 1] if sides == 0 else [1, sides]


## Error text when a group's crit / fumble range cannot be rolled or overlaps the other one ("" = fine).
## Defaults: a d20 crits on 20 and fumbles on 1; other dice only have the ranges written for them.
static func _check_crit(t: Dictionary) -> String:
	if not t.has("crit_cmp") and not t.has("fumble_cmp"):
		return ""
	var f: Array = _faces(t)
	var die := "d%s" % ("F" if int(t["sides"]) == 0 else str(int(t["sides"])))
	# defaults (only a d20 has them): crit = 20, fumble = 1; other dice: no range unless written
	var d20 := int(t["sides"]) == 20
	var cs: Array = _cmp_range(t["crit_cmp"], f[0], f[1]) if t.has("crit_cmp") else ([20, 20] if d20 else [1, 0])
	var cf: Array = _cmp_range(t["fumble_cmp"], f[0], f[1]) if t.has("fumble_cmp") else ([1, 1] if d20 else [1, 0])
	if t.has("crit_cmp") and int(cs[0]) > int(cs[1]):
		return I18n.t("The crit range “%s” can never be rolled on a %s.") % [_crit_text("cs", t["crit_cmp"]), die]
	if t.has("fumble_cmp") and int(cf[0]) > int(cf[1]):
		return I18n.t("The fumble range “%s” can never be rolled on a %s.") % [_crit_text("cf", t["fumble_cmp"]), die]
	if int(cs[0]) <= int(cs[1]) and int(cf[0]) <= int(cf[1]) and int(cs[0]) <= int(cf[1]) and int(cf[0]) <= int(cs[1]):
		return I18n.t("The crit and fumble ranges overlap on a %s.") % die
	return ""


## "cs>=19" / "cs=19" / "cf<=2" (the operator is always written: a bare number means a range).
static func _crit_text(key: String, cmp: Dictionary) -> String:
	return "%s%s%d" % [key, str(cmp["op"]), int(cmp["v"])]


## A face is a crit: inside the group's cs range, or (d20 without cs) the 20. Other dice crit only with an
## explicit cs (wave 8 dicegap-fix: "1d12cf<=2" no longer counts a 12 as a crit).
static func is_crit_face(t: Dictionary, raw: int) -> bool:
	if t.has("crit_cmp"):
		return _match(t["crit_cmp"], raw)
	return int(t.get("sides", 0)) == 20 and raw == 20


## A face is a fumble: inside the group's cf range, or (d20 without cf) the 1. Other dice fumble only with an
## explicit cf ("1d12cs>=11" rolled 1 is no fumble).
static func is_fumble_face(t: Dictionary, raw: int) -> bool:
	if t.has("fumble_cmp"):
		return _match(t["fumble_cmp"], raw)
	return int(t.get("sides", 0)) == 20 and raw == 1


## Words for a crit / fumble result, worded from the face that caused it (dicegap-fix): "Natural 20!" only for a 20 on
## a d20, a cs range says "Critical (natural 19)!", a cf range "Fumble (natural 3)"; attacks "Critical hit!" /
## "Critical hit (natural 19)!". "" when the result is neither. log = true: lower-case note for the session log
## ("natural 20", "critical, natural 19", "fumble, natural 3").
static func crit_text(result: Dictionary, log: bool = false) -> String:
	var crit := bool(result.get("crit", false))
	var fumble := bool(result.get("fumble", false))
	if not crit and not fumble:
		return ""
	var raw := int(result.get("crit_raw", -1))
	var sides := int(result.get("crit_sides", 20 if raw >= 0 else 0))
	var attack := str(result.get("kind", "")) == "attack"
	if crit:
		var natural := raw < 0 or (sides == 20 and raw == 20)
		if log:
			return I18n.t("natural 20##dicelog") if natural else I18n.t("critical, natural %d##dicelog") % raw
		if attack:
			return I18n.t("Critical hit!") if natural else I18n.t("Critical hit (natural %d)!") % raw
		return I18n.t("Natural 20!") if natural else I18n.t("Critical (natural %d)!") % raw
	var one := raw < 0 or (sides == 20 and raw == 1)
	if log:
		return I18n.t("natural 1##dicelog") if one else I18n.t("fumble, natural %d##dicelog") % raw
	return I18n.t("Natural 1") if one else I18n.t("Fumble (natural %d)") % raw


## "[text]" at i → [text, end] (else []).
static func _read_label(src: String, i: int) -> Array:
	if i >= src.length() or src[i] != "[":
		return []
	var close := src.find("]", i)
	if close < 0:
		return []
	return [src.substr(i + 1, close - i - 1).strip_edges(), close + 1]


static func _read_compare(low: String, i: int, dflt: Dictionary) -> Dictionary:
	var op := ""
	for o in [">=", "<=", ">", "<", "="]:
		if low.substr(i, o.length()) == o:
			op = o
			i += o.length()
			break
	var r := _read_int(low, i)
	if int(r[0]) < 0:
		var d := dflt.duplicate()
		d["end"] = i if op.is_empty() else i - op.length()
		return d
	return {"op": "=" if op.is_empty() else op, "v": int(r[0]), "end": int(r[1])}


static func _match(cmp: Dictionary, v: int) -> bool:
	if not cmp.has("op"):
		return false
	var x := int(cmp["v"])
	match str(cmp["op"]):
		">=": return v >= x
		"<=": return v <= x
		">": return v > x
		"<": return v < x
	return v == x


## Faces of lo..hi that match a compare rule as one interval [a, b] (a > b = none). Every rule is an interval.
static func _cmp_range(cmp: Dictionary, lo: int, hi: int) -> Array:
	if not cmp.has("op"):
		return [hi + 1, hi]
	var x := int(cmp["v"])
	var a := lo
	var b := hi
	match str(cmp["op"]):
		">=": a = x
		">": a = x + 1
		"<=": b = x
		"<": b = x - 1
		_:
			a = x
			b = x
	return [maxi(a, lo), mini(b, hi)]


## True if every face lo..hi matches (analytic: no loop over 100 000 faces on every keystroke).
static func _always(cmp: Dictionary, lo: int, hi: int) -> bool:
	if not cmp.has("op"):
		return false
	var x := int(cmp["v"])
	match str(cmp["op"]):
		">=": return x <= lo
		"<=": return x >= hi
		">": return x < lo
		"<": return x > hi
	return lo == hi and lo == x

# ================================================================ notation

static func _cmp_text(cmp: Dictionary, dflt_v: int) -> String:
	if not cmp.has("op"):
		return ""
	if cmp["op"] == "=" and int(cmp["v"]) == dflt_v:
		return ""
	return ("" if cmp["op"] == "=" else str(cmp["op"])) + str(int(cmp["v"]))


static func term_notation(t: Dictionary) -> String:
	if t["kind"] == "num":
		return str(int(t["value"]))
	if bool(t.get("crit_twice", false)):
		# critical keep/drop group: the group was rolled twice ("2×4d6kh3"), count holds both rolls
		var once := t.duplicate()
		once["count"] = int(t["count"]) / 2
		once.erase("crit_twice")
		return "2×" + term_notation(once)
	var sides := int(t["sides"])
	var s := "%dd%s" % [int(t["count"]), "F" if sides == 0 else str(sides)]
	if not str(t["keep"]).is_empty():
		s += "%s%d" % [t["keep"], int(t["keep_n"])]
	if not (t["explode"] as Dictionary).is_empty():
		s += ("!!" if bool(t.get("compound", false)) else "!") + _cmp_text(t["explode"], sides)
	if not (t["reroll"] as Dictionary).is_empty():
		s += ("ro" if t["reroll_once"] else "r") + _cmp_text(t["reroll"], -999)
	if int(t["min"]) > 0:
		s += "min%d" % int(t["min"])
	if int(t["max"]) > 0:
		s += "max%d" % int(t["max"])
	if t.has("crit_cmp"):
		s += _crit_text("cs", t["crit_cmp"])
	if t.has("fumble_cmp"):
		s += _crit_text("cf", t["fumble_cmp"])
	return s


static func notation_of(terms: Array) -> String:
	var s := ""
	for k in terms.size():
		var t: Dictionary = terms[k]
		var part := term_notation(t)
		if not str(t.get("label", "")).is_empty():
			part += "[%s]" % t["label"]
		if k == 0:
			s = ("-" if int(t["sign"]) < 0 else "") + part
		else:
			s += (" - " if int(t["sign"]) < 0 else " + ") + part
	return s

# ================================================================ roll

## Roll a formula. opts: seed (int) | rng (RandomNumberGenerator), crit (bool: double the dice of every
## dice group, SRD critical-hit damage), mode ("adv" | "dis": applied like the words), label (overrides),
## target (int, like "vs N"). Never fails loudly: check result.ok / result.error.
## faces: dice thrown outside instead of rng (DiceThrow): {"base": {sides: [face, …]}, "extra": {…}}. When faces are missing the
## result is not ok and has need: [{sides, kind "base" | "extra"}]; throw them, append them to the queues and roll again.
static func roll(formula: String, opts: Dictionary = {}) -> Dictionary:
	var f := formula
	var mode := str(opts.get("mode", ""))
	if mode == "adv" or mode == "dis":
		f += " " + mode
	var p := parse(f)
	if p["ok"] and opts.has("target") and int(opts["target"]) >= 0:
		p["target"] = int(opts["target"])
	var res := roll_parsed(p, opts)
	res["formula"] = formula.strip_edges()
	return res


static func roll_parsed(p: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var res := {"ok": false, "error": str(p.get("error", "")), "formula": "", "notation": "", "label": str(p.get("label", "")),
		"mode": str(p.get("mode", "")), "crit": false, "fumble": false, "total": 0, "target": int(p.get("target", -1)),
		"success": false, "critical_damage": false, "terms": [], "breakdown": ""}
	if not str(opts.get("label", "")).is_empty():
		res["label"] = str(opts["label"])
	if not bool(p.get("ok", false)):
		return res
	var rng := _rng_for(opts)
	if opts.has("faces"):
		opts = opts.duplicate()
		opts["faces"] = (opts["faces"] as Dictionary).duplicate(true)     # used up while rolling
	var crit_dmg := bool(opts.get("crit", false))
	var terms: Array = (p["terms"] as Array).duplicate(true)
	var total := 0
	var cand: Array = []                        # kept dice that can crit / fumble (d20 groups, groups with cs / cf)
	var cand_sides: Array = []                  # sides of each candidate's group (crit_text: "Natural 20" only on a d20)
	var st := {"extra": 0, "capped": false}     # extra dice of the whole roll (MAX_EXTRA)
	if opts.has("faces"):
		st.merge({"faces": opts["faces"], "need": [], "taken": {}, "seen": []})
	for t: Dictionary in terms:
		if t["kind"] == "num":
			t["subtotal"] = int(t["value"])
			t["notation"] = term_notation(t)
			total += int(t["sign"]) * int(t["value"])
			continue
		var dice: Array = []
		if crit_dmg and not str(t["keep"]).is_empty():
			# SRD: roll the damage dice twice. A keep/drop group is rolled twice as a whole
			# (4d6kh3 → two separate 4d6kh3), never as one bigger group (8d6kh3 would keep too few).
			var a := _roll_dice(t, rng, st)
			_apply_keep(t, a)
			var b := _roll_dice(t, rng, st)
			_apply_keep(t, b)
			dice = a + b
			t["count"] = int(t["count"]) * 2
			t["crit_twice"] = true
		else:
			if crit_dmg:
				t["count"] = int(t["count"]) * 2
			dice = _roll_dice(t, rng, st)
			_apply_keep(t, dice)
		t["notation"] = term_notation(t)
		var sub := 0
		var crit_group := int(t["sides"]) == 20 or t.has("crit_cmp") or t.has("fumble_cmp")
		for d: Dictionary in dice:
			if d["kept"]:
				sub += int(d["value"])
				if crit_group:
					d["crit"] = is_crit_face(t, int(d["raw"]))
					d["fumble"] = is_fumble_face(t, int(d["raw"]))
					cand.append(d)
					cand_sides.append(int(t["sides"]))
		t["dice"] = dice
		t["subtotal"] = sub
		total += int(t["sign"]) * sub
	if st.has("faces") and not (st["need"] as Array).is_empty():
		res["need"] = st["need"]
		return res
	res["terms"] = terms
	res["critical_damage"] = crit_dmg
	res["capped"] = bool(st["capped"])
	res["crit_raw"] = -1
	if p.has("expr"):
		var err := {}
		res["expr"] = p["expr"]
		total = _eval(p["expr"], terms, err)
		res["notation"] = expr_text(p["expr"], terms, false)
		if err.has("error"):
			res["error"] = err["error"]
			res["terms"] = []
			return res
	else:
		res["notation"] = notation_of(terms)
	res["total"] = total
	# crit / fumble: exactly one kept die that can crit (one d20, or the kept die of an advantage roll)
	if cand.size() == 1:
		res["crit"] = bool(cand[0]["crit"])
		res["fumble"] = bool(cand[0]["fumble"])
		res["crit_raw"] = int(cand[0]["raw"])
		res["crit_sides"] = int(cand_sides[0])
	if int(res["target"]) >= 0:
		res["success"] = total >= int(res["target"])
	res["ok"] = true
	res["breakdown"] = breakdown(res)
	return res


## Dice thrown outside (opts.faces, see roll()): a missing face is noted in st.need and NO_FACE stops this die; the formula is
## evaluated again after the next throw. Base dice and extra dice (rerolls, explosions) are separate queues, so that the first
## throw of a formula is complete.
const NO_FACE := -999


static func _one(sides: int, rng: RandomNumberGenerator, st: Dictionary = {}, kind: String = "base") -> int:
	if st.has("faces"):
		var q: Array = ((st["faces"] as Dictionary).get(kind, {}) as Dictionary).get(sides, [])
		if q.is_empty():
			(st["need"] as Array).append({"sides": sides, "kind": kind})
			return NO_FACE
		var key := "%s:%d" % [kind, sides]
		var n := int((st["taken"] as Dictionary).get(key, 0))
		st["taken"][key] = n + 1
		(st["seen"] as Array).append([key, n])
		return int(q.pop_front())
	return rng.randi_range(-1, 1) if sides == 0 else rng.randi_range(1, sides)


## Rolls one dice group. st = {extra, capped}: explosions + rerolls of the whole roll share MAX_EXTRA;
## when it is reached no further die explodes / is rerolled and st.capped is set (shown to the user).
static func _roll_dice(t: Dictionary, rng: RandomNumberGenerator, st: Dictionary) -> Array:
	var sides := int(t["sides"])
	var mn := int(t["min"])
	var mx := int(t["max"])
	var compound := bool(t.get("compound", false))
	var out: Array = []
	var queue := int(t["count"])
	var base_left := queue
	while queue > 0:
		queue -= 1
		var raw := _face_after_rerolls(t, sides, rng, st, out, "base" if base_left > 0 else "extra")
		base_left -= 1
		if raw == NO_FACE:
			continue
		var v := _clampv(raw, mn, mx)
		# "exploded" marks a die whose result added another die
		var boom := _match(t["explode"], raw)
		if boom and int(st["extra"]) >= MAX_EXTRA:
			boom = false
			st["capped"] = true
		if compound:
			# "!!": every explosion is added into this one die (same rolls as "!", one value)
			var chain: Array = [raw]
			var go := boom
			while go:
				st["extra"] = int(st["extra"]) + 1
				var nxt := _face_after_rerolls(t, sides, rng, st, out, "extra")
				if nxt == NO_FACE:
					break
				chain.append(nxt)
				v += _clampv(nxt, mn, mx)
				go = _match(t["explode"], nxt)
				if go and int(st["extra"]) >= MAX_EXTRA:
					go = false
					st["capped"] = true
			out.append({"value": v, "raw": raw, "kept": true, "exploded": chain.size() > 1, "rerolled": false, "chain": chain})
			_note_faces(out, st)
			continue
		out.append({"value": v, "raw": raw, "kept": true, "exploded": boom, "rerolled": false})
		_note_faces(out, st)
		if boom:
			st["extra"] = int(st["extra"]) + 1
			queue += 1
	return out


## One face after the group's reroll rule; rerolled faces are appended to out (faded, not kept).
static func _face_after_rerolls(t: Dictionary, sides: int, rng: RandomNumberGenerator, st: Dictionary, out: Array, kind: String = "base") -> int:
	var v := _one(sides, rng, st, kind)
	while v != NO_FACE and _match(t["reroll"], v):
		if int(st["extra"]) >= MAX_EXTRA:
			st["capped"] = true
			break
		out.append({"value": v, "raw": v, "kept": false, "exploded": false, "rerolled": true})
		_note_faces(out, st)
		v = _one(sides, rng, st, "extra")
		st["extra"] = int(st["extra"]) + 1
		if t["reroll_once"]:
			break
	return v


## Dice thrown outside: which faces made this die ([[queue, place], …]), so that the thrown die can be marked.
static func _note_faces(out: Array, st: Dictionary) -> void:
	if st.has("faces"):
		out[-1]["faces"] = st["seen"]
		st["seen"] = []


static func _apply_keep(t: Dictionary, dice: Array) -> void:
	var mode := str(t["keep"])
	if mode.is_empty():
		return
	var live: Array = []
	for k in dice.size():
		if not dice[k]["rerolled"]:
			live.append(k)
	# stable sort by value (ties: earlier die first)
	live.sort_custom(func(a: int, b: int) -> bool:
		var va := int(dice[a]["value"])
		var vb := int(dice[b]["value"])
		return va < vb if va != vb else a < b)
	var n := mini(int(t["keep_n"]), live.size())
	var chosen: Array = []
	match mode:
		"kh": chosen = live.slice(live.size() - n)
		"kl": chosen = live.slice(0, n)
		"dh": chosen = live.slice(0, live.size() - n)
		"dl": chosen = live.slice(n)
	for k in live:
		dice[k]["kept"] = chosen.has(k)

# ================================================================ text

## "2d20kh1 (17, (4)) + 5 = 22" — dropped / rerolled dice in parentheses, explosions marked "!".
static func breakdown(res: Dictionary) -> String:
	if not bool(res.get("ok", false)):
		return str(res.get("error", ""))
	var s := ""
	if res.get("expr") is Dictionary:
		s = expr_text(res["expr"], res["terms"], true)
	else:
		var first := true
		for t: Dictionary in res["terms"]:
			var part := _term_part(t)
			if first:
				s = ("−" if int(t["sign"]) < 0 else "") + part
			else:
				s += (" − " if int(t["sign"]) < 0 else " + ") + part
			first = false
	s += " = %d" % int(res["total"])
	if int(res.get("target", -1)) >= 0:
		s += " " + (I18n.t("(DC %d: success)") if res["success"] else I18n.t("(DC %d: failure)")) % int(res["target"])
	if bool(res.get("capped", false)):
		s += " " + I18n.t("(limit of %d extra dice reached: no further explosions or rerolls)") % MAX_EXTRA
	return s


## One rolled term without its sign: "2d6 [3, 4] fire", "4d6kh3 [6, 5, 4, (1)]", "3d6!! [14!!, 2, 5]".
static func _term_part(t: Dictionary) -> String:
	var part := ""
	if t["kind"] == "num":
		part = str(int(t["value"]))
	else:
		var vals := PackedStringArray()
		var all: Array = t.get("dice", [])
		for d: Dictionary in all.slice(0, BREAKDOWN_DICE):
			var v := _face(int(d["value"]), int(t["sides"]))
			if d["exploded"]:
				v += "!!" if d.has("chain") else "!"
			vals.append(v if d["kept"] else "(%s)" % v)
		if all.size() > BREAKDOWN_DICE:
			vals.append(I18n.t("… %d more") % (all.size() - BREAKDOWN_DICE))
		part = "%s [%s]" % [t.get("notation", term_notation(t)), ", ".join(vals)]
	if not str(t.get("label", "")).is_empty():
		part += " " + str(t["label"])
	return part


static func _face(v: int, sides: int) -> String:
	if sides == 0:
		return "+" if v > 0 else ("−" if v < 0 else "0")
	return str(v)


## Error message of a formula ("" = valid).
static func validate(formula: String) -> String:
	var p := parse(formula)
	return "" if p["ok"] else str(p["error"])


## Exact range and average of a formula: {ok, min, max, avg (float), avg_known (bool), open_min, open_max}.
## Rerolls, min/max, keep/drop (incl. advantage), explosions (also together with keep/drop: "4d6!kh3",
## "3d6!!kh2"), compounding and * / are taken into account exactly. Exploding groups have no upper limit
## (open_max; open_min when subtracted). avg_known is false only when the exact average would cost more than
## STATS_BUDGET (≈ 20 ms; e.g. "1000d100000kh500", a division of exploding dice) — the range is always exact.
static func stats(formula: String) -> Dictionary:
	var p := parse(formula)
	var out := {"ok": false, "min": 0, "max": 0, "avg": 0.0, "avg_known": false, "open_min": false, "open_max": false}
	if not p["ok"]:
		return out
	if p.get("expr") is Dictionary:
		# * and /: interval arithmetic for the range; the average of a product is the product of the averages
		# (every dice group appears once → independent), a division needs both exact distributions
		var r := _tree_stats(p["expr"], p["terms"], {"left": STATS_BUDGET, "until": Time.get_ticks_usec() + STATS_DEADLINE_USEC})
		out["ok"] = true
		out["min"] = int(r["min"])
		out["max"] = int(r["max"])
		out["open_min"] = bool(r["open_min"])
		out["open_max"] = bool(r["open_max"])
		out["avg_known"] = r["avg"] != null
		out["avg"] = float(r["avg"]) if r["avg"] != null else 0.0
		return out
	var lo := 0
	var hi := 0
	var avg := 0.0
	var known := true
	var budget := {"left": STATS_BUDGET, "until": Time.get_ticks_usec() + STATS_DEADLINE_USEC}   # one budget for the whole formula
	for t: Dictionary in p["terms"]:
		var sg := int(t["sign"])
		if t["kind"] == "num":
			lo += sg * int(t["value"])
			hi += sg * int(t["value"])
			avg += sg * float(t["value"])
			continue
		var g := _group_stats(t, budget)
		if sg > 0:
			lo += int(g["min"])
			hi += int(g["max"])
			out["open_max"] = bool(out["open_max"]) or bool(g["open"])
		else:
			lo -= int(g["max"])
			hi -= int(g["min"])
			out["open_min"] = bool(out["open_min"]) or bool(g["open"])
		if g["avg"] == null:
			known = false
		else:
			avg += sg * float(g["avg"])
	out["ok"] = true
	out["min"] = lo
	out["max"] = hi
	out["avg"] = avg if known else 0.0
	out["avg_known"] = known
	return out


## Value distribution of ONE die of a group after rerolls and min/max: {lo, p: PackedFloat64Array (lo..hi),
## q (probability that the die explodes), e (mean value)}.
static func face_dist(t: Dictionary) -> Dictionary:
	var rf := _raw_faces(t)
	var f_lo := int(rf["lo"])
	var f_hi := int(rf["hi"])
	var raw: PackedFloat64Array = rf["p"]
	var q := 0.0
	var ex: Dictionary = t["explode"]
	if ex.has("op"):
		for v in range(f_lo, f_hi + 1):
			if _match(ex, v):
				q += raw[v - f_lo]
	# min / max clamp the value (explosions use the raw face); clamping is monotone → range [c(f_lo), c(f_hi)]
	var mn := int(t["min"])
	var mx := int(t["max"])
	var c_lo := _clampv(f_lo, mn, mx)
	var c_hi := _clampv(f_hi, mn, mx)
	var acc := PackedFloat64Array()
	acc.resize(c_hi - c_lo + 1)
	if mn <= 0 and mx <= 0:
		acc = raw
	else:
		for v in range(f_lo, f_hi + 1):
			var w := _clampv(v, mn, mx)
			acc[w - c_lo] += raw[v - f_lo]
	# trim faces that cannot occur (e.g. the ones of 2d6r1)
	var a := 0
	var b := acc.size() - 1
	while a < b and acc[a] <= 0.0:
		a += 1
	while b > a and acc[b] <= 0.0:
		b -= 1
	var pd := acc.slice(a, b + 1)
	var e := 0.0
	for k in pd.size():
		e += (c_lo + a + k) * pd[k]
	return {"lo": c_lo + a, "p": pd, "q": q, "e": e}


## Raw face probabilities of one die after its reroll rule: {lo, hi, p: PackedFloat64Array (lo..hi)}.
static func _raw_faces(t: Dictionary) -> Dictionary:
	var f: Array = _faces(t)
	var f_lo := int(f[0])
	var f_hi := int(f[1])
	var m := f_hi - f_lo + 1
	var rr: Dictionary = t["reroll"]
	var n_match := 0
	if rr.has("op"):
		var r := _cmp_range(rr, f_lo, f_hi)
		n_match = maxi(0, int(r[1]) - int(r[0]) + 1)
	var raw := PackedFloat64Array()
	raw.resize(m)
	for v in range(f_lo, f_hi + 1):
		var hit := _match(rr, v)
		var pr := 0.0
		if n_match == 0:
			pr = 1.0 / m
		elif bool(t["reroll_once"]):
			pr = (0.0 if hit else 1.0 / m) + (float(n_match) / m) / m
		else:
			pr = 0.0 if hit else 1.0 / (m - n_match)
		raw[v - f_lo] = pr
	return {"lo": f_lo, "hi": f_hi, "p": raw}


static func _clampv(v: int, mn: int, mx: int) -> int:
	var w := v
	if mn > 0:
		w = maxi(w, mn)
	if mx > 0:
		w = mini(w, mx)
	return w


## Closed form of face_dist without the per-face table (O(1), any number of sides): {lo, hi, e, q}.
## The raw faces after a reroll rule are at most three intervals of equal probability; min/max clamp
## monotonically, so the reachable range is the clamped first / last face that can stay.
static func face_summary(t: Dictionary) -> Dictionary:
	var sides := int(t["sides"])
	var f_lo := -1 if sides == 0 else 1
	var f_hi := 1 if sides == 0 else sides
	var m := f_hi - f_lo + 1
	var rr := _cmp_range(t["reroll"], f_lo, f_hi)
	var nm := maxi(0, int(rr[1]) - int(rr[0]) + 1)
	var pieces: Array = []          # [a, b, probability of each face]
	if nm == 0:
		pieces.append([f_lo, f_hi, 1.0 / m])
	else:
		var p_in := 0.0
		var p_out := 1.0 / (m - nm)
		if bool(t["reroll_once"]):
			p_in = (float(nm) / m) / m
			p_out = 1.0 / m + p_in
		pieces.append([f_lo, int(rr[0]) - 1, p_out])
		pieces.append([int(rr[0]), int(rr[1]), p_in])
		pieces.append([int(rr[1]) + 1, f_hi, p_out])
	var mn := int(t["min"])
	var mx := int(t["max"])
	var ex := _cmp_range(t["explode"], f_lo, f_hi)
	var e := 0.0
	var q := 0.0
	var first := f_hi + 1
	var last := f_lo - 1
	for pc: Array in pieces:
		var a := int(pc[0])
		var b := int(pc[1])
		var pr := float(pc[2])
		if a > b or pr <= 0.0:
			continue
		first = mini(first, a)
		last = maxi(last, b)
		e += pr * _sum_clamped(a, b, mn, mx)
		q += pr * maxi(0, mini(b, int(ex[1])) - maxi(a, int(ex[0])) + 1)
	return {"lo": _clampv(first, mn, mx), "hi": _clampv(last, mn, mx), "e": e, "q": q}


## Σ clamp(v) for v = a..b (min / max as in _clampv), closed form.
static func _sum_clamped(a: int, b: int, mn: int, mx: int) -> float:
	if a > b:
		return 0.0
	if mn > 0 and mx > 0 and mn > mx:
		return float(b - a + 1) * mx
	var lo_v := mn if mn > 0 else a
	var hi_v := mx if mx > 0 else b
	var s := 0.0
	var below := mini(b, lo_v - 1)
	if below >= a:
		s += float(below - a + 1) * lo_v
	var above := maxi(a, hi_v + 1)
	if above <= b:
		s += float(b - above + 1) * hi_v
	var ma := maxi(a, lo_v)
	var mb := mini(b, hi_v)
	if ma <= mb:
		s += (float(ma) + float(mb)) * float(mb - ma + 1) / 2.0
	return s


## {min, max, avg (float or null = unknown), open} of one dice term (sign ignored). Plain groups use the
## closed form (O(1)); keep/drop groups need the per-face table and spend from budget.left (shared by the
## whole formula) — when it is used up the average is left out instead of freezing the hint.
static func _group_stats(t: Dictionary, budget: Dictionary = {}) -> Dictionary:
	var fs := face_summary(t)
	var lo := int(fs["lo"])
	var hi := int(fs["hi"])
	var n := int(t["count"])
	var q := float(fs["q"])
	var exploding := q > 0.0
	var mode := str(t["keep"])
	var k := n
	match mode:
		"kh", "kl": k = int(t["keep_n"])
		"dh", "dl": k = n - int(t["keep_n"])
	if not exploding:
		var out := {"min": k * lo, "max": k * hi, "avg": null, "open": false}
		if mode.is_empty() or k == n:
			out["avg"] = n * float(fs["e"])
		elif k <= 0:
			out["avg"] = 0.0
		else:
			# spend BEFORE building the per-face table (O(sides)): a used-up budget costs nothing
			var work := (3 if int(t["sides"]) == 0 else int(t["sides"])) + (hi - lo) * maxi(1, mini(k if mode in ["kh", "dl"] else n - k, n + 1))
			if _spend(budget, work):
				var fd := face_dist(t)
				out["avg"] = _iid_keep_avg(n, mode, k, int(fd["lo"]), fd["p"])
		return out
	# ---- exploding. A chain of rolls ends on a face that does not explode → the lowest value a die can end on.
	var m_ne := _min_end_value(t)
	var wald := n * float(fs["e"]) / (1.0 - q)    # Wald: rolls per die = 1/(1−q), each with the same distribution
	if mode.is_empty() or k == n:
		return {"min": n * m_ne, "max": n * hi, "avg": wald, "open": true}
	if k <= 0:
		return {"min": 0, "max": 0, "avg": 0.0, "open": false}
	if bool(t.get("compound", false)):
		# "!!": n independent dice, each one whole chain (no upper limit)
		var cp := _compound_dist(t, budget)
		var avg: Variant = null
		if not cp.is_empty():
			var work := (int(cp["p"].size())) * maxi(1, mini(k if mode in ["kh", "dl"] else n - k, n + 1))
			if _spend(budget, work):
				avg = _iid_keep_avg(n, mode, k, int(cp["lo"]), cp["p"])
		return {"min": k * m_ne, "max": k * hi, "avg": avg, "open": true}
	# "!": every explosion is one more die in the pool (each ≤ hi), keep/drop then picks from the whole pool
	var kn := int(t["keep_n"])
	var avg2: Variant = _explode_keep_avg(t, budget)
	match mode:
		"kh":
			return {"min": kn * m_ne, "max": kn * hi, "avg": avg2, "open": false}
		"kl":
			return {"min": kn * lo, "max": kn * hi, "avg": avg2, "open": false}
		"dh":
			return {"min": (n - kn) * lo, "max": (n - kn) * hi, "avg": avg2, "open": true}
	return {"min": (n - kn) * m_ne, "max": (n - kn) * hi, "avg": avg2, "open": true}    # dl


## Take `work` units from the shared budget (false = used up: the caller leaves the average out).
static func _spend(budget: Dictionary, work: float) -> bool:
	var left := float(budget.get("left", STATS_BUDGET))
	if work > left:
		budget["left"] = 0
		return false
	# wall-clock safety net (dicegap-fix): the work units estimate operations, but dictionary-heavy paths cost more
	# per unit; past the deadline every further exact average is given up ("average not computed")
	if budget.has("until") and Time.get_ticks_usec() > int(budget["until"]):
		budget["left"] = 0
		return false
	budget["left"] = left - work
	return true


## E[sum of the kept dice] of n independent dice with the value table pd (lo..): top / bottom k.
## E[top k] = k·lo + Σ_{v>lo} E[min(k, N_v)];  E[bottom k] = k·lo + Σ_{v>lo} E[max(0, N_v − (n−k))],
## N_v ~ Binomial(n, G_v), G_v = P(value ≥ v). k = number of KEPT dice.
static func _iid_keep_avg(n: int, mode: String, k: int, lo: int, pd: PackedFloat64Array) -> float:
	var hi := lo + pd.size() - 1
	var top := mode == "kh" or mode == "dl"
	var lf := PackedFloat64Array()
	lf.resize(n + 1)
	lf[0] = 0.0
	for j in range(1, n + 1):
		lf[j] = lf[j - 1] + log(float(j))
	var sum := float(k * lo)
	var g := 1.0
	for v in range(lo + 1, hi + 1):
		g -= pd[v - 1 - lo]
		g = clampf(g, 0.0, 1.0)
		if top:
			sum += k - _low_tail(n, g, k, lf)
		else:
			var m := n - k
			sum += n * g - m + _low_tail(n, g, m, lf)
	return sum


## Lowest value a die of an exploding group can END on (its last roll does not explode).
static func _min_end_value(t: Dictionary) -> int:
	var f: Array = _faces(t)
	var f_lo := int(f[0])
	var f_hi := int(f[1])
	var pieces: Array = [[f_lo, f_hi]]
	if not (t["reroll"] as Dictionary).is_empty() and not bool(t["reroll_once"]):
		var rr := _cmp_range(t["reroll"], f_lo, f_hi)
		if rr[0] <= rr[1]:
			pieces = [[f_lo, rr[0] - 1], [rr[1] + 1, f_hi]]
	var ex := _cmp_range(t["explode"], f_lo, f_hi)
	var best := f_hi + 1
	for pc: Array in pieces:
		var a := int(pc[0])
		var b := int(pc[1])
		if a > b:
			continue
		var cand: int = a if (a < int(ex[0]) or a > int(ex[1])) else int(ex[1]) + 1
		if cand <= b:
			best = mini(best, cand)
	if best > f_hi:
		best = f_lo
	return _clampv(best, int(t["min"]), int(t["max"]))


## Exact average of an exploding ("!") keep/drop group. The pool grows with every explosion, so the number
## of pool dice with a value ≥ v (or < v) is a sum of n independent chains: chain PGF
## G(z) = (d + b·z) / (1 − c − a·z)  (a / c: exploding faces counted / not counted, b / d: final faces counted /
## not counted). E[top m] = m·lo + Σ_v E[min(m, N_v)], E[bottom m] = m·hi − Σ_v E[min(m, L_v)];
## drop rules = Wald total − the dropped part. null when it would exceed the budget.
static func _explode_keep_avg(t: Dictionary, budget: Dictionary) -> Variant:
	var mode := str(t["keep"])
	var n := int(t["count"])
	var m := int(t["keep_n"])
	# the work below is at least faces² — check before the O(faces) table is built
	var nf := 3.0 if int(t["sides"]) == 0 else float(t["sides"])
	if nf * nf > float(budget.get("left", STATS_BUDGET)):
		budget["left"] = 0
		return null
	var rf := _raw_faces(t)
	var f_lo := int(rf["lo"])
	var pr: PackedFloat64Array = rf["p"]
	var faces := pr.size()
	var mn := int(t["min"])
	var mx := int(t["max"])
	var vals := PackedInt32Array()
	vals.resize(faces)
	var exf: Array[bool] = []
	exf.resize(faces)
	var q := 0.0
	var e := 0.0
	var lo := 1 << 40
	var hi := -(1 << 40)
	for k in faces:
		vals[k] = _clampv(f_lo + k, mn, mx)
		exf[k] = _match(t["explode"], f_lo + k)
		if pr[k] <= 0.0:
			continue
		if exf[k]:
			q += pr[k]
		e += pr[k] * vals[k]
		lo = mini(lo, vals[k])
		hi = maxi(hi, vals[k])
	if q >= 1.0:
		return null
	var wald := n * e / (1.0 - q)
	if m <= 0:
		return wald
	var steps := 1
	while (1 << steps) <= n:
		steps += 1
	if not _spend(budget, faces + float(hi - lo) * (faces + 2.0 * m * m * steps)):
		return null
	var top := mode == "kh" or mode == "dh"
	var s := 0.0
	for v in range(lo + 1, hi + 1):
		var a := 0.0
		var b := 0.0
		for k in faces:
			if pr[k] <= 0.0:
				continue
			if (vals[k] >= v) == top:
				if exf[k]:
					a += pr[k]
				else:
					b += pr[k]
		var c := q - a
		var d := 1.0 - q - b
		var r := 1.0 - c
		var g := PackedFloat64Array()
		g.resize(m)
		var ratio := a / r
		for j in m:
			var cj := pow(ratio, j) / r
			var cjm := (pow(ratio, j - 1) / r) if j >= 1 else 0.0
			g[j] = d * cj + b * cjm
		var pn := _series_pow(g, n, m)
		var acc := 0.0
		for j in m:
			acc += (m - j) * pn[j]
		s += m - acc
	match mode:
		"kh": return m * lo + s
		"kl": return m * hi - s
		"dl": return wald - (m * hi - s)
	return wald - (m * lo + s)    # dh


## g(z)^n truncated after z^(m−1) (power series, square-and-multiply).
static func _series_pow(g: PackedFloat64Array, n: int, m: int) -> PackedFloat64Array:
	var res := PackedFloat64Array()
	res.resize(m)
	res.fill(0.0)
	res[0] = 1.0
	var base := g.duplicate()
	var e := n
	while e > 0:
		if e & 1:
			res = _series_mul(res, base, m)
		e >>= 1
		if e > 0:
			base = _series_mul(base, base, m)
	return res


static func _series_mul(a: PackedFloat64Array, b: PackedFloat64Array, m: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(m)
	out.fill(0.0)
	for i in m:
		if a[i] == 0.0:
			continue
		for j in m - i:
			out[i + j] += a[i] * b[j]
	return out


## Number K of explosions that n exploding dice together exceed with probability < 1e-13. The explosions of n dice are
## X ~ NegBinomial(n, 1 − q) (rolls go on until the n-th face that does not explode). −1 when the value table
## hi · (n + K) would be longer than MAX_PMF · 5.
static func _explosion_cap(n: int, q: float, hi: int) -> int:
	if n <= 0 or q <= 0.0 or q >= 1.0:
		return -1
	var k_max := MAX_PMF * 5 / maxi(1, hi) - n
	if k_max < 0:
		return -1
	var p := pow(1.0 - q, n)
	if p <= 0.0:
		return -1
	var cum := p
	var x := 0
	while 1.0 - cum >= 1e-13:
		p *= q * float(x + n) / float(x + 1)
		x += 1
		cum += p
		if x > k_max:
			return -1
	return x


## [table length, work units] of _chain_sum_dist(t, n) from the O(1) closed form (no per-face table), [] when it
## cannot be built (nothing / everything explodes, or longer than MAX_PMF · 5). dicegap-fix round 2: callers refuse a
## too-big case BEFORE anything is built (a refused case costs nothing).
static func _chain_sum_need(t: Dictionary, n: int) -> Array:
	var fs := face_summary(t)
	var q := float(fs["q"])
	var hi := maxi(1, int(fs["hi"]))
	if q <= 0.0 or q >= 1.0 or int(fs["lo"]) < 1 or hi * n > MAX_PMF * 5:
		return []
	var k := _explosion_cap(n, q, hi)
	if k < 0:
		return []
	var length := hi * (n + k) + 1
	var sides := maxi(1, int(t["sides"]))
	# one inner step of the recursion is a packed-array multiply-add (~25 ns measured: "(2d100!)/3" = 2 · 1001 · 100
	# steps in 5 ms) — half a work unit (STATS_BUDGET ≈ 20 ms); the wall-clock deadline backs it up on slower machines
	return [length, 0.5 * n * length * mini(sides, hi) + sides]


## Would `work` units still fit into the budget (and its deadline)? Spends nothing.
static func _can_spend(budget: Dictionary, work: float) -> bool:
	if work > float(budget.get("left", STATS_BUDGET)):
		return false
	return not (budget.has("until") and Time.get_ticks_usec() > int(budget["until"]))


## Value table of ONE compounding ("!!") die: {lo, p: PackedFloat64Array} — the chain sum, exact up to a
## dropped tail with probability < 1e-13. {} when it would exceed the budget.
static func _compound_dist(t: Dictionary, budget: Dictionary) -> Dictionary:
	return _chain_sum_dist(t, 1, budget)


## Exact dense distribution {lo, p} of the SUM of n exploding dice ("!" and "!!" have the same per-die value), exact up
## to a dropped tail < 1e-13 (more than _explosion_cap explosions). dicegap-fix round 2: renewal recursion over the
## running value — f_0 = δ_0, f_j(v) = Σ_s p_s · f_{j−1}(v − w_s) + Σ_e p_e · f_j(v − w_e) (s = faces that stop the
## chain, e = faces that explode, w = clamped value ≥ 1) — in O(n · length · distinct values). The old per-die chain
## loop plus n-fold convolution cost 18–28 ms for ONE "1d6!>=3" / "1d20!>=13" and refused "2d20!>=13" (O(length²));
## now < 1 ms / ~3 ms. parse() lets only NdM dice explode (faces and min / max clamps ≥ 1); anything else → {}.
static func _chain_sum_dist(t: Dictionary, n: int, budget: Dictionary) -> Dictionary:
	if n <= 0:
		return {"lo": 0, "p": PackedFloat64Array([1.0])}
	var need := _chain_sum_need(t, n)
	# leave room for at least one use of the table (the "/" or "*" above it costs ≥ its length): a table that could
	# only be built and then thrown away is refused up front
	if need.is_empty() or not _can_spend(budget, float(need[1]) + int(need[0])) or not _spend(budget, float(need[1])):
		return {}
	var length := int(need[0])
	var rf := _raw_faces(t)
	var f_lo := int(rf["lo"])
	var pr: PackedFloat64Array = rf["p"]
	var mn := int(t["min"])
	var mx := int(t["max"])
	var s_w := PackedInt32Array()
	var s_p := PackedFloat64Array()
	var e_w := PackedInt32Array()
	var e_p := PackedFloat64Array()
	for k in pr.size():
		if pr[k] <= 0.0:
			continue
		var w := _clampv(f_lo + k, mn, mx)
		if w < 1:
			return {}
		if _match(t["explode"], f_lo + k):
			var at := e_w.find(w)
			if at < 0:
				e_w.append(w)
				e_p.append(pr[k])
			else:
				e_p[at] += pr[k]
		else:
			var at2 := s_w.find(w)
			if at2 < 0:
				s_w.append(w)
				s_p.append(pr[k])
			else:
				s_p[at2] += pr[k]
	if s_w.is_empty() or e_w.is_empty():
		return {}
	var n_s := s_w.size()
	var n_e := e_w.size()
	var prev := PackedFloat64Array()
	prev.resize(length)
	prev.fill(0.0)
	prev[0] = 1.0
	var w_min := s_w[0]
	for a in n_s:
		w_min = mini(w_min, s_w[a])
	for j in n:
		var cur := PackedFloat64Array()
		cur.resize(length)
		cur.fill(0.0)
		for v in range((j + 1) * w_min, length):   # j + 1 stops are worth at least (j + 1) · w_min
			var acc := 0.0
			for a in n_s:
				var src := v - s_w[a]
				if src >= 0:
					acc += s_p[a] * prev[src]
			for b in n_e:
				var src2 := v - e_w[b]
				if src2 >= 0:
					acc += e_p[b] * cur[src2]
			cur[v] = acc
		prev = cur
	return _trim_pmf(0, prev)

# ---------------------------------------------------------------- statistics of * and / formulas

## {min, max, avg (float | null), open_min, open_max[, pmf]} of an expression tree (leaves have sign 1).
## need_pmf: also return the exact distribution `pmf` (dense: {lo: int, p: PackedFloat64Array (lo..lo+size−1)},
## {} = unknown / too big). Every node is visited ONCE per stats() call and builds its pmf from its children's
## (dicegap-fix: the old per-level _pmf() rebuilt the whole left subtree with Dictionary convolutions at every "/" of a
## chain — O(n²), ~140 ms for "1d2/1d2/…"; dense packed arrays are also ~5× cheaper per step than Dictionary entries).
static func _tree_stats(node: Dictionary, terms: Array, budget: Dictionary, need_pmf: bool = false) -> Dictionary:
	match str(node["t"]):
		"leaf":
			var t: Dictionary = terms[int(node["i"])]
			if t["kind"] == "num":
				var v := int(t["value"])
				return {"min": v, "max": v, "avg": float(v), "open_min": false, "open_max": false,
					"pmf": {"lo": v, "p": PackedFloat64Array([1.0])}}
			var g := _group_stats(t, budget)
			var lr := {"min": int(g["min"]), "max": int(g["max"]), "avg": g["avg"], "open_min": false, "open_max": bool(g["open"])}
			if need_pmf:
				lr["pmf"] = _group_pmf(t, budget)
			return lr
		"neg":
			var r := _tree_stats(node["a"], terms, budget, need_pmf)
			var nr := {"min": -int(r["max"]), "max": -int(r["min"]), "avg": (-float(r["avg"])) if r["avg"] != null else null,
				"open_min": r["open_max"], "open_max": r["open_min"]}
			if need_pmf:
				nr["pmf"] = _neg_pmf(r.get("pmf", {}))
			return nr
		"paren":
			return _tree_stats(node["a"], terms, budget, need_pmf)
	var op := str(node["op"])
	var kids_pmf := need_pmf or op == "/"
	var a := _tree_stats(node["a"], terms, budget, kids_pmf)
	var b := _tree_stats(node["b"], terms, budget, kids_pmf)
	var out := _op_stats(op, a, b)
	if need_pmf:
		var pm := _combine_pmf(op, a.get("pmf", {}), b.get("pmf", {}), budget)
		out["pmf"] = pm
		if op == "/" and not pm.is_empty():
			out["avg"] = _pmf_mean(pm)          # E[floor(a / b)] straight from the distribution
	if op == "/" and out["avg"] == null:
		out["avg"] = _div_mean(a.get("pmf", {}), b.get("pmf", {}), budget)
	return out


## Range + average of a op b from the children's stats (the average of "/" is filled in by _tree_stats).
static func _op_stats(op: String, a: Dictionary, b: Dictionary) -> Dictionary:
	var both := a["avg"] != null and b["avg"] != null
	match op:
		"+":
			return {"min": int(a["min"]) + int(b["min"]), "max": int(a["max"]) + int(b["max"]),
				"avg": (float(a["avg"]) + float(b["avg"])) if both else null,
				"open_min": bool(a["open_min"]) or bool(b["open_min"]), "open_max": bool(a["open_max"]) or bool(b["open_max"])}
		"-":
			return {"min": int(a["min"]) - int(b["max"]), "max": int(a["max"]) - int(b["min"]),
				"avg": (float(a["avg"]) - float(b["avg"])) if both else null,
				"open_min": bool(a["open_min"]) or bool(b["open_max"]), "open_max": bool(a["open_max"]) or bool(b["open_min"])}
		"*":
			var c := [int(a["min"]) * int(b["min"]), int(a["min"]) * int(b["max"]), int(a["max"]) * int(b["min"]), int(a["max"]) * int(b["max"])]
			var a_pos := int(a["max"]) > 0 or bool(a["open_max"])
			var a_neg := int(a["min"]) < 0 or bool(a["open_min"])
			var b_pos := int(b["max"]) > 0 or bool(b["open_max"])
			var b_neg := int(b["min"]) < 0 or bool(b["open_min"])
			return {"min": c.min(), "max": c.max(), "avg": (float(a["avg"]) * float(b["avg"])) if both else null,
				"open_max": (bool(a["open_max"]) and b_pos) or (bool(b["open_max"]) and a_pos) or (bool(a["open_min"]) and b_neg) or (bool(b["open_min"]) and a_neg),
				"open_min": (bool(a["open_max"]) and b_neg) or (bool(b["open_max"]) and a_neg) or (bool(a["open_min"]) and b_pos) or (bool(b["open_min"]) and a_pos)}
	# "/" (rounded down). The divisor never contains 0 (rejected by parse); floor(x / y) is monotone in x and in
	# y on a range of one sign, so the extremes are at the corners — plus, for an unbounded divisor, the limit:
	#   y → +∞: floor(x / y) → 0 for x ≥ 0, → −1 for x < 0;   y → −∞: → −1 for x > 0, → 0 for x ≤ 0
	# (dicegap-fix: only the limits the dividend's sign really reaches; "-10/(1d6!)" is −10…−1, never 0).
	if int(b["min"]) <= 0 and int(b["max"]) >= 0:
		return {"min": 0, "max": 0, "avg": null, "open_min": true, "open_max": true}
	var xs := [int(a["min"]), int(a["max"])]
	var ys := [int(b["min"]), int(b["max"])]
	var vals: Array = []
	for x: int in xs:
		for y: int in ys:
			vals.append(floor_div(x, y))
	var has_pos := int(a["max"]) > 0 or bool(a["open_max"])
	var has_nonneg := int(a["max"]) >= 0 or bool(a["open_max"])
	var has_neg := int(a["min"]) < 0 or bool(a["open_min"])
	var has_nonpos := int(a["min"]) <= 0 or bool(a["open_min"])
	if bool(b["open_max"]):            # positive divisor without an upper limit
		if has_nonneg:
			vals.append(0)
		if has_neg:
			vals.append(-1)
	if bool(b["open_min"]):            # negative divisor without a lower limit
		if has_pos:
			vals.append(-1)
		if has_nonpos:
			vals.append(0)
	var pos := int(b["min"]) > 0
	return {"min": vals.min(), "max": vals.max(), "avg": null,
		"open_max": (bool(a["open_max"]) and pos) or (bool(a["open_min"]) and not pos),
		"open_min": (bool(a["open_min"]) and pos) or (bool(a["open_max"]) and not pos)}


## Σ v·p of a dense distribution.
static func _pmf_mean(pm: Dictionary) -> float:
	var p: PackedFloat64Array = pm["p"]
	var lo := int(pm["lo"])
	var s := 0.0
	for i in p.size():
		s += (lo + i) * p[i]
	return s


## E[floor(x / y)] of two independent dense distributions (null when unknown or over budget).
static func _div_mean(pa_d: Dictionary, pb_d: Dictionary, budget: Dictionary) -> Variant:
	if pa_d.is_empty() or pb_d.is_empty():
		return null
	var pa: PackedFloat64Array = pa_d["p"]
	var pb: PackedFloat64Array = pb_d["p"]
	if not _spend(budget, float(pa.size()) * pb.size()):
		return null
	var la := int(pa_d["lo"])
	var lb := int(pb_d["lo"])
	var avg := 0.0
	for j in pb.size():
		var py := pb[j]
		var y := lb + j
		if py == 0.0:
			continue
		if y == 0:
			return null
		var part := 0.0
		for i in pa.size():
			var px := pa[i]
			if px == 0.0:
				continue
			var x := la + i
			var q := x / y
			if x % y != 0 and ((x < 0) != (y < 0)):
				q -= 1
			part += px * q
		avg += py * part
	return avg


static func _neg_pmf(pm: Dictionary) -> Dictionary:
	if pm.is_empty():
		return {}
	var p: PackedFloat64Array = (pm["p"] as PackedFloat64Array).duplicate()
	p.reverse()
	return {"lo": -(int(pm["lo"]) + p.size() - 1), "p": p}


## Dense distribution of a op b ({} when one is unknown, the value range exceeds MAX_PMF, or over budget).
static func _combine_pmf(op: String, a_d: Dictionary, b_d: Dictionary, budget: Dictionary) -> Dictionary:
	if a_d.is_empty() or b_d.is_empty():
		return {}
	if op == "-":
		return _combine_pmf("+", a_d, _neg_pmf(b_d), budget)
	var pa: PackedFloat64Array = a_d["p"]
	var pb: PackedFloat64Array = b_d["p"]
	var la := int(a_d["lo"])
	var lb := int(b_d["lo"])
	var na := pa.size()
	var nb := pb.size()
	if not _spend(budget, float(na) * nb):
		return {}
	var ha := la + na - 1
	var hb := lb + nb - 1
	var lo := 0
	var hi := 0
	match op:
		"+":
			lo = la + lb
			hi = ha + hb
		"*":
			var c := [la * lb, la * hb, ha * lb, ha * hb]
			lo = c.min()
			hi = c.max()
		"/":
			if lb <= 0 and hb >= 0:
				return {}          # parse() rejects such divisors; never divide by a range containing 0
			# one-signed divisor: floor(x / y) is monotone in x and y → the corners bound it
			var c := [floor_div(la, lb), floor_div(la, hb), floor_div(ha, lb), floor_div(ha, hb)]
			lo = c.min()
			hi = c.max()
	if hi - lo + 1 > MAX_PMF:
		return {}
	var out := PackedFloat64Array()
	out.resize(hi - lo + 1)
	out.fill(0.0)
	for i in na:
		var px := pa[i]
		if px == 0.0:
			continue
		var x := la + i
		for j in nb:
			var py := pb[j]
			if py == 0.0:
				continue
			var y := lb + j
			var v := 0
			match op:
				"+": v = x + y
				"*": v = x * y
				_:
					if y == 0:
						return {}
					v = x / y
					if x % y != 0 and ((x < 0) != (y < 0)):
						v -= 1
			out[v - lo] += px * py
	return _trim_pmf(lo, out)


## Drop zero ends of a dense distribution ({} when nothing is left).
static func _trim_pmf(lo: int, p: PackedFloat64Array) -> Dictionary:
	var a := 0
	var b := p.size() - 1
	while a <= b and p[a] <= 0.0:
		a += 1
	while b >= a and p[b] <= 0.0:
		b -= 1
	if a > b:
		return {}
	return {"lo": lo + a, "p": p.slice(a, b + 1)}


## Exact dense distribution of a sub-expression, {} when unknown (exploding keep / drop groups) or too big.
static func _pmf(node: Dictionary, terms: Array, budget: Dictionary) -> Dictionary:
	return _tree_stats(node, terms, budget, true).get("pmf", {})


## Exact dense distribution {lo, p} of one dice group (sum of its kept dice). Exploding groups without keep / drop
## (dicegap-fix): _chain_sum_dist — "!" and "!!" have the same per-die value — exact up to a dropped tail < 1e-13;
## with keep / drop → {} (their average is exact elsewhere).
static func _group_pmf(t: Dictionary, budget: Dictionary) -> Dictionary:
	if not (t["explode"] as Dictionary).is_empty():
		if not str(t["keep"]).is_empty():
			return {}
		return _chain_sum_dist(t, int(t["count"]), budget)
	var fr: Array = _faces(t)
	if int(fr[1]) - int(fr[0]) + 1 > MAX_PMF or not _spend(budget, float(int(fr[1]) - int(fr[0]) + 1)):
		return {}          # the per-face table alone would be too big / too slow
	var fd := face_dist(t)
	var lo := int(fd["lo"])
	var pd: PackedFloat64Array = fd["p"]
	var s_n := pd.size()
	var n := int(t["count"])
	var mode := str(t["keep"])
	var k := n
	match mode:
		"kh", "kl": k = int(t["keep_n"])
		"dh", "dl": k = n - int(t["keep_n"])
	if k <= 0:
		return {"lo": 0, "p": PackedFloat64Array([1.0])}
	if mode.is_empty() or k == n:
		# n-fold convolution
		if not _spend(budget, float(n) * n * s_n * s_n) or n * (s_n - 1) + 1 > MAX_PMF:
			return {}
		var dist := PackedFloat64Array([1.0])
		for _i in n:
			var nd := PackedFloat64Array()
			nd.resize(dist.size() + s_n - 1)
			nd.fill(0.0)
			for a in dist.size():
				if dist[a] == 0.0:
					continue
				for b in s_n:
					nd[a + b] += dist[a] * pd[b]
			dist = nd
		return _trim_pmf(n * lo, dist)
	# keep / drop: go through the values from the kept end; state (dice placed, kept sum)
	if not _spend(budget, float(s_n) * (n + 1) * (n + 1) * (k * s_n + 1)):
		return {}
	var top := mode == "kh" or mode == "dl"
	var states: Array = []
	for _j in n + 1:
		states.append({})
	states[0][0] = 1.0
	var rem := 1.0
	for step in s_n:
		var idx := (s_n - 1 - step) if top else step
		var v := lo + idx
		var p := pd[idx]
		var pp := clampf(p / rem, 0.0, 1.0) if rem > 1e-300 else 1.0
		if step == s_n - 1:
			pp = 1.0
		rem -= p
		var nxt: Array = []
		for _j in n + 1:
			nxt.append({})
		for j in n + 1:
			var row: Dictionary = states[j]
			if row.is_empty():
				continue
			var left_n := n - j
			for sum: int in row:
				var base := float(row[sum])
				for c in left_n + 1:
					var w := _binom(left_n, c) * pow(pp, c) * pow(1.0 - pp, left_n - c)
					if w <= 0.0:
						continue
					var add := mini(j + c, k) - mini(j, k)
					var key := sum + add * v
					var dst: Dictionary = nxt[j + c]
					dst[key] = float(dst.get(key, 0.0)) + base * w
		states = nxt
	return _dense_of(states[n])


## {value: probability} → dense {lo, p} ({} when empty or wider than MAX_PMF).
static func _dense_of(d: Dictionary) -> Dictionary:
	if d.is_empty():
		return {}
	var lo: int = d.keys().min()
	var hi: int = d.keys().max()
	if hi - lo + 1 > MAX_PMF:
		return {}
	var p := PackedFloat64Array()
	p.resize(hi - lo + 1)
	p.fill(0.0)
	for v: int in d:
		p[v - lo] += float(d[v])
	return _trim_pmf(lo, p)


static func _binom(n: int, c: int) -> float:
	var r := 1.0
	for i in c:
		r = r * (n - i) / (i + 1)
	return r


## Σ_{j<m} (m − j)·P(N = j) for N ~ Binomial(n, g) (log-space, no underflow for n = 1000).
static func _low_tail(n: int, g: float, m: int, lf: PackedFloat64Array) -> float:
	if m <= 0:
		return 0.0
	if g <= 0.0:
		return float(m)          # N = 0 always
	if g >= 1.0:
		return 0.0 if m <= n else float(m - n)
	var lg := log(g)
	var l1 := log(1.0 - g)
	var s := 0.0
	for j in range(0, mini(m, n + 1)):
		var lp := lf[n] - lf[j] - lf[n - j] + j * lg + (n - j) * l1
		s += (m - j) * exp(lp)
	return s


## Sides of the first dice group (20 for "1d20+5"), 0 if none / Fudge.
static func main_die(res: Dictionary) -> int:
	for t: Dictionary in res.get("terms", []):
		if t["kind"] == "dice":
			return int(t["sides"])
	return 0

# ================================================================ saving throws (wave 8)

## Half of a damage total, rounded down (5e: "half as much damage", every division rounds down).
static func half_damage(total: int) -> int:
	return floor_div(maxi(0, total), 2)


## Damage a saver takes: all on a failure; on a success half (rounded down) if the effect allows it, else 0.
static func save_damage(total: int, success: bool, half_on_success: bool) -> int:
	if not success:
		return maxi(0, total)
	return half_damage(total) if half_on_success else 0


## Roll one saving throw per target against a DC (pure: nothing is recorded; seedable).
## targets: [{name, bonus, id?, mode? ("adv" | "dis"), auto_fail? (bool, e.g. Paralyzed vs a Dex save), evasion? (bool:
## SRD 5.2 Evasion — a Dex save with half damage: none on a success, half on a failure)}].
## opts: seed | rng, mode (default for every target), damage (int: the effect's damage total, rolled ONCE for all
## targets), half (bool: half damage on a success — only for effects that say so).
## → per target {id, name, bonus, mode, roll (the kept d20), total, success, auto_fail, damage (−1 = no damage),
##   result (the DiceEngine result of "1d20+bonus vs DC")}. A natural 20 or 1 has no special effect on a save.
static func roll_saves(dc: int, ability: String, targets: Array, opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rng := _rng_for(opts)
	for tg_v: Variant in targets:
		if not (tg_v is Dictionary):
			continue
		var tg: Dictionary = tg_v
		var bonus := clampi(int(tg.get("bonus", 0)), -MAX_CONST, MAX_CONST)
		# the target's own sources (a condition such as Restrained → dis, a feature such as Danger Sense → adv, the
		# click) and the roll's mode combine; any advantage + any disadvantage cancel out
		var mode := save_mode(tg, str(opts.get("mode", "")))
		var f := ("1d20%+d" % bonus) if bonus != 0 else "1d20"
		var r := roll(f, {"rng": rng, "mode": mode, "target": maxi(0, dc)})
		var auto_fail := bool(tg.get("auto_fail", false))
		var success := bool(r.get("success", false)) and not auto_fail
		var e := {"id": str(tg.get("id", "")), "name": str(tg.get("name", "")), "bonus": bonus, "mode": mode,
			"ability": ability, "dc": dc, "roll": _kept_d20(r), "total": int(r.get("total", 0)), "success": success,
			"auto_fail": auto_fail, "damage": -1, "result": r}
		if opts.has("damage") and int(opts["damage"]) >= 0:
			var half := bool(opts.get("half", false))
			if half and bool(tg.get("evasion", false)) and ability_is_dex(ability):
				# SRD 5.2 Evasion (Monk / Rogue 7): none on a success, half on a failure
				e["damage"] = 0 if success else half_damage(int(opts["damage"]))
				e["evasion"] = true
			else:
				e["damage"] = save_damage(int(opts["damage"]), success, half)
		out.append(e)
	return out


## Mode of one saving throw from every source of the target (mode, cond_mode, feature_mode, click_mode) and the
## group's mode: "adv" / "dis" when only one kind is present, "" when none or both (SRD 5.2: they cancel out).
static func save_mode(target: Dictionary, group_mode: String = "") -> String:
	var adv := false
	var dis := false
	for v: Variant in [target.get("mode", ""), target.get("cond_mode", ""), target.get("feature_mode", ""),
			target.get("click_mode", ""), group_mode]:
		adv = adv or str(v) == "adv"
		dis = dis or str(v) == "dis"
	return "adv" if adv and not dis else ("dis" if dis and not adv else "")


static func ability_is_dex(ability: String) -> bool:
	return ability.strip_edges().to_lower() in ["dex", "dexterity", "ges", "geschicklichkeit"]   # i18n-ok


static func _kept_d20(r: Dictionary) -> int:
	for t: Dictionary in r.get("terms", []):
		if t["kind"] == "dice" and int(t["sides"]) == 20:
			for d: Dictionary in t.get("dice", []):
				if bool(d["kept"]):
					return int(d["raw"])
	return 0
