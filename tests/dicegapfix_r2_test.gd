extends Node
## dicegap-fix round 2 (wave 8): regression tests for the re-review findings —
## R2-1 the session-log entry of a cs / cf crit range (or a non-d20 group) says "critical, natural 19" / "fumble,
##      natural 3" instead of "(natural 20)" / "(natural 1)" — also in German and in the players' export;
## R2-2 divisions of single exploding dice ("(1d6!>=3)/2", "(1d10!>=6)/3", "(1d20!>=13)/2") get an exact average in
##      < 20 ms (renewal recursion, no convolution for one die), a refused convolution costs nothing.

var failures := 0
var checks := 0


func ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func run() -> void:
	DiceTray.hub().clear()
	App.set_setting("dice_visibility", "gm")
	for i in 3:
		await get_tree().process_frame   # SessionLog connects to the dice hub deferred
	_log_words()
	_exploding_single_die()
	_exploding_refused_cheap()
	_exploding_multi()
	DiceTray.hub().clear()
	I18n.setup("en")
	print("dicegapfix_r2_test: %d checks, %d failure(s)" % [checks, failures])

# ================================================================ R2-1 session-log words

## First seed whose crit candidate die shows `face` (crit_raw), or whose first die shows it when crit_raw is unset.
func _seed_for(f: String, face: int, first_die := false) -> int:
	for s in 6000:
		var r := DiceEngine.roll(f, {"seed": s})
		if first_die:
			if int((r["terms"][0]["dice"] as Array)[0]["raw"]) == face:
				return s
		elif int(r.get("crit_raw", -1)) == face:
			return s
	return -1


func _entry(cid: String, sid: String, roll_id: String) -> Dictionary:
	for e: Dictionary in SessionLog.entries(cid, sid):
		if str((e["refs"] as Dictionary).get("roll", "")) == roll_id:
			return e
	return {}


func _roll_logged(fx: Dictionary, f: String, face: int, vis: String = "public", first_die := false) -> Dictionary:
	var s := _seed_for(f, face, first_die)
	ok(s >= 0, "%s: seed for face %d found" % [f, face])
	var r := DiceTray.roll(f, {"seed": s, "open": false, "visibility": vis})
	return _entry(fx["cid"], fx["sid"], str(r.get("id", "")))


func _log_words() -> void:
	var c := Campaigns.create_campaign("Dicegap R2")
	var sess := Campaigns.create_session(str(c["id"]), "Dicegap R2 S1")
	sess["status"] = "running"
	Campaigns.save_session(sess)
	var fx := {"cid": str(c["id"]), "sid": str(sess["id"])}
	ok(SessionLog.start(fx["cid"], fx["sid"]) and SessionLog.is_live(), "session log live")
	# 19 in a cs>=19 range
	var e19 := _roll_logged(fx, "1d20cs>=19+5", 19)
	var t19 := str(e19.get("text", ""))
	ok(t19.contains("(" + I18n.t("critical, natural %d##dicelog") % 19 + ")") and not t19.contains("natural 20"),
		"cs>=19 rolled 19 → log '%s'" % t19)
	ok(t19.begins_with("1d20cs>=19") and t19.contains("= 24"), "rest of the line unchanged: %s" % t19)
	# a real 20 keeps journal's "(natural 20)"
	var e20 := _roll_logged(fx, "1d20cs>=19+5", 20)
	ok(str(e20.get("text", "")).ends_with("(" + I18n.t("natural 20##log") + ")"), "real 20 → %s" % e20.get("text", ""))
	# cf<=3 rolled 3 / rolled 1
	var e3 := _roll_logged(fx, "1d20cf<=3+5", 3)
	ok(str(e3.get("text", "")).ends_with("(" + I18n.t("fumble, natural %d##dicelog") % 3 + ")"), "cf<=3 rolled 3 → %s" % e3.get("text", ""))
	var e1 := _roll_logged(fx, "1d20cf<=3+5", 1)
	ok(str(e1.get("text", "")).ends_with("(" + I18n.t("natural 1##log") + ")"), "cf<=3 rolled 1 → %s" % e1.get("text", ""))
	# a d12 with cs>=11: 11 is a crit "natural 11", a 1 is no fumble (no cf written)
	var e11 := _roll_logged(fx, "1d12cs>=11", 11)
	ok(str(e11.get("text", "")) == "1d12cs>=11 = 11 (" + I18n.t("critical, natural %d##dicelog") % 11 + ")", "d12 cs>=11 rolled 11 → %s" % e11.get("text", ""))
	var e12_1 := _roll_logged(fx, "1d12cs>=11", 1, "public", true)
	ok(str(e12_1.get("text", "")) == "1d12cs>=11 = 1", "d12 rolled 1 → no fumble note: %s" % e12_1.get("text", ""))
	# advantage: the crit word stays the last note
	var eadv := _roll_logged(fx, "1d20cs>=19 adv", 19)
	ok(str(eadv.get("text", "")).ends_with("(" + I18n.t("with advantage##log") + ", " + I18n.t("critical, natural %d##dicelog") % 19 + ")"),
		"adv + crit 19 → %s" % eadv.get("text", ""))
	# GM-only roll: reworded too, stays GM only
	var egm := _roll_logged(fx, "1d20cs>=18", 18, "gm")
	ok(bool(egm.get("gm_only", false)) and str(egm.get("text", "")).contains(I18n.t("critical, natural %d##dicelog") % 18), "GM roll → %s" % egm.get("text", ""))
	# players' export carries the right words for public rolls, never the GM roll
	var md := SessionLog.export_markdown(fx["cid"], fx["sid"], false)
	ok(md.contains(I18n.t("critical, natural %d##dicelog") % 19) and md.contains(I18n.t("fumble, natural %d##dicelog") % 3)
		and not md.contains(I18n.t("critical, natural %d##dicelog") % 18), "player export words")
	ok(not md.contains("1d20cs>=19 + 5 = 24 (natural 20)"), "no '(natural 20)' for the 19 in the export")
	# German
	I18n.setup("de")
	var ede := _roll_logged(fx, "1d20cs>=19+5", 19)
	var tde := str(ede.get("text", ""))
	ok(tde.contains("(kritisch, natürliche 19)") and not tde.contains("natürliche 20"), "DE: %s" % tde)   # i18n-ok
	var ede3 := _roll_logged(fx, "1d20cf<=3+5", 3)
	ok(str(ede3.get("text", "")).contains("(Patzer, natürliche 3)"), "DE fumble: %s" % ede3.get("text", ""))   # i18n-ok
	I18n.setup("en")
	# no double rewording / already right (e.g. once journal/ words the line with crit_text itself)
	var r19 := DiceEngine.roll("1d20cs>=19+5", {"seed": _seed_for("1d20cs>=19+5", 19)})
	r19["id"] = str(e19.get("refs", {}).get("roll", ""))
	ok(not DiceHub.get_hub()._reword_log_crit(r19), "an entry with the right words is left alone")
	ok(str(_entry(fx["cid"], fx["sid"], r19["id"]).get("text", "")) == t19, "text unchanged")
	# one entry per roll (update, never a second entry)
	var n_dice := 0
	for e: Dictionary in SessionLog.entries(fx["cid"], fx["sid"]):
		if str(e["kind"]) == "dice":
			n_dice += 1
	ok(n_dice == 10, "each of the 10 rolls logged once (%d)" % n_dice)
	# not live: rolls do nothing to the log and do not fail
	SessionLog.stop()
	ok(not SessionLog.is_live(), "stopped")
	var s2 := _seed_for("1d20cs>=19+5", 19)
	var r_off := DiceTray.roll("1d20cs>=19+5", {"seed": s2, "open": false, "visibility": "public"})
	ok(bool(r_off["ok"]) and not DiceHub.get_hub()._reword_log_crit(r_off), "no live session → no-op")

# ================================================================ R2-2 exploding divisions

## Independent exact E[floor(V / k)] (+ add) of one exploding die: chain enumeration explosion by explosion (the
## distribution of the running sum after i explosions), until the remaining mass is < 1e-15.
func _chain_avg(sides: int, thr: int, k: int) -> float:
	var cur := {0: 1.0}
	var e := 0.0
	var mass := 1.0
	while mass > 1e-15:
		var nxt := {}
		mass = 0.0
		for s: int in cur:
			var p: float = cur[s]
			for f in range(1, sides + 1):
				var pf := p / sides
				if f >= thr:
					nxt[s + f] = float(nxt.get(s + f, 0.0)) + pf
					mass += pf
				else:
					e += pf * floori(float(s + f) / k)
		cur = nxt
	return e


func _mean_se(f: String, n: int, seed: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var sum := 0.0
	var sq := 0.0
	for i in n:
		var v := float(DiceEngine.roll(f, {"rng": rng})["total"])
		sum += v
		sq += v * v
	var mean := sum / n
	var var_s := maxf(0.0, sq / n - mean * mean)
	return [mean, sqrt(var_s / n)]


func _exploding_single_die() -> void:
	for spec: Array in [["(1d6!>=3)/2", 6, 3, 2], ["(1d10!>=6)/3", 10, 6, 3], ["(1d20!>=13)/2", 20, 13, 2]]:
		var f := str(spec[0])
		var t0 := Time.get_ticks_usec()
		var st := DiceEngine.stats(f)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		ok(st["ok"] and bool(st["avg_known"]), "%s: average known (hint '%s')" % [f, DiceTray.stats_text(st)])
		ok(ms < 20.0, "%s: stats() in %.1f ms (< 20)" % [f, ms])
		print("  %s: %.2f ms, average %.6f (%s)" % [f, ms, float(st.get("avg", 0.0)), DiceTray.stats_text(st)])
		ok(not DiceTray.stats_text(st).contains(I18n.t("average not computed (too many combinations)")), "%s: no 'not computed'" % f)
		var exact := _chain_avg(int(spec[1]), int(spec[2]), int(spec[3]))
		ok(absf(float(st["avg"]) - exact) < 1e-9, "%s: %.10f equals independent enumeration %.10f" % [f, float(st["avg"]), exact])
		var mse := _mean_se(f, 40000, 7)
		ok(absf(float(mse[0]) - float(st["avg"])) < 3.0 * float(mse[1]) + 1e-9,
			"%s: seeded mean %.4f within 3 SE (%.4f) of %.4f" % [f, mse[0], mse[1], float(st["avg"])])
	# keystroke simulation of the tray hint: every prefix < 20 ms
	var full := "(1d20!>=13)/2+(1d6!>=3)/2+(1d10!>=6)/3"
	var worst := 0.0
	for i in range(1, full.length() + 1):
		var t1 := Time.get_ticks_usec()
		DiceEngine.stats(full.substr(0, i))
		worst = maxf(worst, (Time.get_ticks_usec() - t1) / 1000.0)
	print("  worst keystroke of %s: %.2f ms" % [full, worst])
	ok(worst < 20.0, "worst keystroke of '%s': %.1f ms (< 20)" % [full, worst])
	var stf := DiceEngine.stats(full)
	ok(bool(stf["avg_known"]) and absf(float(stf["avg"]) - (_chain_avg(20, 13, 2) + _chain_avg(6, 3, 2) + _chain_avg(10, 6, 3))) < 1e-9,
		"sum of the three: exact %.6f" % float(stf.get("avg", 0.0)))


func _exploding_refused_cheap() -> void:
	# can never fit: refused from the closed form, before any table is built
	for f: String in ["(1000d20!>=13)/2", "(30d20!>=2)/2", "(200d6!)/7", "(4d20!>=3)/2", "(1d100!>=2)/2"]:   # (4d20!>=3): the table would use up the budget the "/" needs
		var t0 := Time.get_ticks_usec()
		var st := DiceEngine.stats(f)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		ok(st["ok"] and not bool(st["avg_known"]), "%s: honest 'not computed'" % f)
		ok(ms < 5.0, "%s: refused in %.2f ms (< 5)" % [f, ms])
		print("  %s: refused in %.2f ms" % [f, ms])
	# direct: the closed-form need is an upper bound of the table, the table is a distribution
	for spec: Array in [["1d6!>=3", 1], ["2d20!>=13", 2], ["5d6!", 5]]:
		var t := DiceEngine.parse(str(spec[0]))["terms"][0] as Dictionary
		var need := DiceEngine._chain_sum_need(t, int(spec[1]))
		var cd := DiceEngine._chain_sum_dist(t, int(spec[1]), {"left": DiceEngine.STATS_BUDGET})
		var pp: PackedFloat64Array = cd.get("p", PackedFloat64Array())
		ok(not need.is_empty() and not cd.is_empty() and pp.size() <= int(need[0]), "%s: table %d ≤ need %s" % [spec[0], pp.size(), need])
		var tot := 0.0
		for p: float in pp:
			tot += p
		ok(absf(tot - 1.0) < 1e-12, "%s: table sums to 1 (%.15f)" % [spec[0], tot])
	ok(DiceEngine._chain_sum_need(DiceEngine.parse("1000d20!>=13")["terms"][0], 1000).is_empty()
		or float(DiceEngine._chain_sum_need(DiceEngine.parse("1000d20!>=13")["terms"][0], 1000)[1]) > DiceEngine.STATS_BUDGET, "1000 dice: over the budget from the closed form")


## Independent value distribution of one exploding die (explosion by explosion, Dictionary), as value → p.
func _chain_dist(sides: int, thr: int) -> Dictionary:
	var cur := {0: 1.0}
	var out := {}
	var mass := 1.0
	while mass > 1e-15:
		var nxt := {}
		mass = 0.0
		for s: int in cur:
			var p: float = cur[s]
			for f in range(1, sides + 1):
				var pf := p / sides
				if f >= thr:
					nxt[s + f] = float(nxt.get(s + f, 0.0)) + pf
					mass += pf
				else:
					out[s + f] = float(out.get(s + f, 0.0)) + pf
		cur = nxt
	return out


func _sum_floor_avg(sides: int, thr: int, n: int, k: int) -> float:
	var one := _chain_dist(sides, thr)
	var acc := {0: 1.0}
	for i in n:
		var nx := {}
		for a: int in acc:
			for b: int in one:
				nx[a + b] = float(nx.get(a + b, 0.0)) + float(acc[a]) * float(one[b])
		acc = nx
	var e := 0.0
	for v: int in acc:
		e += float(acc[v]) * floori(float(v) / k)
	return e


func _exploding_multi() -> void:
	# several dice: the same renewal recursion with n stops — exact against an independent enumeration + convolution
	for spec: Array in [["(2d20!>=13)/2", 20, 13, 2, 2], ["(2d6!>=3)/2", 6, 3, 2, 2], ["(3d10!)/2", 10, 10, 2, 3]]:
		var f0 := str(spec[0])
		var t0 := Time.get_ticks_usec()
		var st0 := DiceEngine.stats(f0)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		print("  %s: %.2f ms, average %.6f" % [f0, ms, float(st0.get("avg", 0.0))])
		ok(bool(st0.get("avg_known", false)) and ms < 20.0, "%s: average known in %.1f ms (< 20)" % [f0, ms])
		var ex := _sum_floor_avg(int(spec[1]), int(spec[2]), int(spec[4]), int(spec[3]))
		ok(absf(float(st0.get("avg", 0.0)) - ex) < 1e-9, "%s: %.10f equals independent %.10f" % [f0, float(st0.get("avg", 0.0)), ex])
	# reroll / min clamps and "!!" use the same chain table; "!!" keep/drop averages too — seeded means
	for f: String in ["100/(2d6!)", "(3d6!)/2", "(2d10!>=9)/3", "(1d6!r1)/2", "(1d6!!)/2", "(1d6!min3)/2", "4d6!!kh3", "(2d4!!)/(1d6!)", "(5d6!)/2", "(2d20!>=13)/2"]:
		var st := DiceEngine.stats(f)
		ok(st["ok"] and bool(st["avg_known"]), "%s: average known" % f)
		if not bool(st.get("avg_known", false)):
			continue
		var mse := _mean_se(f, 40000, 11)
		ok(absf(float(mse[0]) - float(st["avg"])) < 3.5 * float(mse[1]) + 1e-9,
			"%s: seeded mean %.4f within 3.5 SE (%.4f) of %.4f" % [f, mse[0], mse[1], float(st["avg"])])
	# Fudge dice never explode (parse refuses), so the chain table only ever sees faces ≥ 1
	ok(not bool(DiceEngine.parse("1dF!")["ok"]), "1dF! is refused by parse")
