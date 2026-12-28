class_name WizardLevel
extends WizardSteps
## The level-up assistant (design 5.7): class (continue or multiclass, prerequisites shown) → hit points (average, roll in
## the dice tray or typed, "Maximum (house rule)" only with the campaign rule hp_max_level, Q3) → new features (texts,
## subclass at its level, the new choices) → ability score improvement or feat (ASI levels only; feats filtered by their
## prerequisites) → spells (new counts, slots before → after, the level-up replacement of Bard / Sorcerer / Warlock and
## 2014 known casters) → summary. Opened from the sheet toolbar "Stufenaufstieg" by path (design 7.0):
## WizardLevel.open(owner, session).
##
## The pages share one plan (StepLevel values); the class page applies it to a draft copy with CharBuild.add_level.
## Finish runs session.act("add_level", …) inside session.batch – ONE undo step. Cancel changes nothing.
## Without the character's rules package: the install offer only (SheetRulesOffer).

var session: SheetSession
## The character before the level (deep copy of session.doc at opening).
var base: Dictionary = {}
var _plan: Dictionary = {}


## Opens the assistant for the session's character over owner. -> the assistant
static func open(host: Node, p_session: SheetSession) -> WizardLevel:
	var w := make(p_session)
	w.popup(host)
	return w


## The assistant without a dialog (tests, embedding).
static func make(p_session: SheetSession) -> WizardLevel:
	var w := WizardLevel.new()
	w.session = p_session
	w.base = p_session.doc.duplicate(true) if p_session != null else {}
	w.house = p_session.house() if p_session != null else {"hp_max": false}
	w.setup()
	return w


func wizard_title() -> String:
	return I18n.t("Level up")


func _init_steps() -> void:
	if rules() == null:
		add_step(StepOffer.new())
		return
	for p: Array in [["class", "class"], ["hp", "hp"], ["features", "features"], ["asi", "asi"], ["spells", "spells"]]:
		var s := StepLevel.new(str(p[0]), str(p[1]), 0, "class")
		s.values = _plan
		add_step(s)
	add_step(StepSummary.new())


func base_doc() -> Dictionary:
	return base


func campaign() -> String:
	return session.campaign_id() if session != null else ""


func rules() -> RuleSet:
	return session.rs if session != null else null


## Every page edits the same plan, applied by the class page: a change re-applies from the start.
func set_step_value(step_id: String, key: String, value: Variant) -> bool:
	var i := index_of(step_id)
	if i < 0:
		return false
	var rebuild := steps[i].set_value(key, value)
	invalidate(0)
	if rebuild:
		refresh_ui()
	else:
		_refresh_state()
	return true


## The add_level arguments of the plan (house rules of the campaign included).
func level_args() -> Dictionary:
	var lead := step("class") as StepLevel
	return lead.args() if lead != null else {}


## After installing the rules package: the real pages.
func restart() -> void:
	if rules() == null:
		return
	steps.clear()
	invalidate(0)
	base = session.doc.duplicate(true)
	_init_steps()
	cur = _first_visible(0)
	refresh_ui()


func _finish(_draft: Dictionary) -> Dictionary:
	if session == null or session.is_closed():
		return {"ok": false, "error": I18n.t("The sheet is closed.")}
	if rules() == null:
		return {"ok": false, "error": I18n.t("Install the rules package first.")}
	var a := level_args()
	var r := session.batch(I18n.t("Level up"), func() -> Dictionary: return session.act("add_level", a))
	if not bool(r.get("ok", false)):
		return {"ok": false, "error": str(r.get("error", ""))}
	session.flush()
	return {"ok": true, "error": "", "id": session.id}
