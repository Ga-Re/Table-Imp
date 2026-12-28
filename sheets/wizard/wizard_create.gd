class_name WizardCreate
extends WizardSteps
## The creation assistant (design 5.7): rules & sheet → class → background / species (2014: race first) → ability scores
## → class options → languages → levels 2..N (start level above 1) → spells → equipment → details → summary.
## Opened from the people view ("New character ▾ → With the assistant") and the player panel's quick create, by path
## (design 7.0): WizardCreate.open(owner, {campaign_id, player_id, on_done: Callable(character_id)}).
##
## Nothing is saved before Finish. Finish projects the flat values, sets hit points to the maximum, saves the character,
## adds it to the campaign (membership + player) – the starting gold went into its purse of that campaign – and calls
## opts.on_done(id) (the caller opens the sheet).

## Highest start level (one level pass page per level 2..LEVELS).
const LEVELS := 20

var opts: Dictionary = {}
var char_id := ""
var campaign_id := ""
var _rs_id := ""
var _rs: RuleSet


## Opens the assistant over owner. -> the assistant (its dialog is shown)
static func open(host: Node, p_opts: Dictionary = {}) -> WizardCreate:
	var w := make(p_opts)
	w.popup(host)
	return w


## The assistant without a dialog (tests, embedding).
static func make(p_opts: Dictionary = {}) -> WizardCreate:
	var w := WizardCreate.new()
	w.opts = p_opts
	w.char_id = Store.new_id()
	w.campaign_id = str(p_opts.get("campaign_id", ""))
	if not campaign_id_valid(w.campaign_id):
		w.campaign_id = ""
	w.house = {"hp_max": CampaignRules.hp_max_level(w.campaign_id)} if not w.campaign_id.is_empty() else {"hp_max": false}
	w.setup()
	return w


func campaign() -> String:
	return campaign_id


static func campaign_id_valid(cid: String) -> bool:
	return not cid.is_empty() and not Campaigns.get_campaign(cid).is_empty()


func wizard_title() -> String:
	return I18n.t("New character")


func _init_steps() -> void:
	add_step(StepRules.new())
	add_step(StepClass.new())
	add_step(StepBackground.new())
	add_step(StepSpecies.new())
	add_step(StepAbilities.new())
	add_step(StepChoices.new("options", I18n.t("Class options"), func(cp: Dictionary) -> bool: return str(cp.get("kind", "")) != "language",
		I18n.t("Skills, expertise, fighting style, weapon mastery and other choices of your class.")))
	add_step(StepChoices.new("languages", I18n.t("Languages"), func(cp: Dictionary) -> bool: return str(cp.get("kind", "")) == "language"))
	for n in range(2, LEVELS + 1):
		add_step(StepLevel.new("level:%d" % n, "all", n))
	add_step(StepSpells.new())
	add_step(StepEquipment.new())
	add_step(StepDetails.new())
	add_step(StepSummary.new())
	_order()


func base_doc() -> Dictionary:
	return {"id": char_id}


## Rules of the draft (null for free creation or while the package is missing).
func rules() -> RuleSet:
	var sr := step("rules") as StepRules
	if sr == null or sr.is_free():
		return null
	var rid := sr.rules_id()
	if rid != _rs_id or (_rs == null and RuleSets.is_installed(rid)):
		_rs_id = rid
		_rs = RuleSets.get_set(rid)
	return _rs


## Start level (1..20).
func start_level() -> int:
	var sr := step("rules") as StepRules
	return sr.start_level() if sr != null else 1


## Rules for a new character: the campaign's system, else the setting (sheet_default_rules).
func default_rules() -> String:
	if not campaign_id.is_empty():
		var r := RuleSets.for_system(str(Campaigns.get_campaign(campaign_id).get("system", "")))
		if not r.is_empty():
			return r
	return str(App.get_setting(RuleSets.DEFAULT_SETTING, "dnd5e-2024"))


## Rules ids offered in step 1: the official ones and every installed rules package.
func rules_choices() -> Array[String]:
	var out: Array[String] = []
	for r: String in RuleSets.OFFICIAL:
		out.append(r)
	for row: Dictionary in RuleSets.list():
		if not str(row["id"]) in out:
			out.append(str(row["id"]))
	return out


## Re-orders background / species for the edition (2014: race before background) after a rules change.
func set_step_value(step_id: String, key: String, value: Variant) -> bool:
	var ok := super.set_step_value(step_id, key, value)
	if step_id == "rules" and key in ["rules", "free"]:
		_order()
	return ok


func _order() -> void:
	var rs := rules()
	var bi := index_of("background")
	var si := index_of("species")
	var want_species_first := rs != null and rs.edition == "2014"
	if (si < bi) != want_species_first:
		var b := steps[bi]
		steps[bi] = steps[si]
		steps[si] = b
		invalidate(mini(bi, si))
		refresh_ui()


func _finish(d: Dictionary) -> Dictionary:
	var rs := rules()
	var derived := CharCalc.derive(d, rs, {"house": house, "names": name_of})
	SheetProject.write(d, derived)
	if Store.i(d.get("hp_max"), 0) > 0:
		d["hp"] = Store.i(d["hp_max"])
	var sh: Dictionary = d["sheet"]
	if rs != null:
		sh["rules_version"] = rs.version
	var t := SheetTemplates.get_template(str(sh.get("template", "")))
	if t != null:
		sh["template_version"] = t.version
	var pid := str(opts.get("player_id", ""))
	if not pid.is_empty() and not Campaigns.get_player(pid).is_empty():
		d["player_id"] = pid
	Campaigns.save_character(d)
	if not campaign_id.is_empty():
		var c: Dictionary = Campaigns.get_campaign(campaign_id)
		if PeopleUtil.set_membership(c, str(d["id"]), true):
			Campaigns.save_campaign(c)
	var cb: Variant = opts.get("on_done")
	if cb is Callable and (cb as Callable).is_valid():
		(cb as Callable).call(str(d["id"]))
	return {"ok": true, "error": "", "id": str(d["id"])}
