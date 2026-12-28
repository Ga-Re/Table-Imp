class_name WizardStep
extends RefCounted
## One step of an assistant (design 5.7). A step owns its values (set through WizardSteps.set_step_value), turns them into
## changes of the DRAFT document (apply), says what is still missing (validate) and builds its page (build).
##
## The assistant keeps the draft as a chain: the document before a step is the document after the previous applying
## step; a value change re-applies the chain from that step on (cached), so Back / Next never undo anything by hand.
## A refused change (rules helper on) is reported as a step error; the preview then continues with the unchecked change
## (CharBuild.apply_raw) so later pages still show something, but Next and Finish stay blocked.

## Step id (WizardSteps.set_step_value(id, …)).
var id := ""
## The assistant (a Node; set by WizardSteps.add_step).
var wiz: WizardSteps
## The values of this step ({key: value}).
var values: Dictionary = {}
## Errors of the last apply (translated texts).
var apply_errors: Array[String] = []


## Page title in the step list and above the page.
func title() -> String:
	return id


## Is the step shown for this draft (the document before it)?
func applies(_before: Dictionary) -> bool:
	return true


## Fills values that are still unset (presets: recommended scores, hit point mode …). Called when Next leads to the page.
func defaults(_before: Dictionary) -> void:
	pass


## Applies the values to a copy of the draft. -> {ok, doc, errors: Array[String]}
func apply(before: Dictionary) -> Dictionary:
	return {"ok": true, "doc": before, "errors": []}


## What is still missing on this page (translated texts; empty = Next is enabled). before/after = the draft around it.
func validate(_before: Dictionary, _after: Dictionary) -> Array[String]:
	return []


## Builds the page into box. before/after = the draft around this step.
func build(_box: VBoxContainer, _before: Dictionary, _after: Dictionary) -> void:
	pass


## Stores a value. -> true when the page must be rebuilt (false for typed text, which keeps its focus).
func set_value(key: String, v: Variant) -> bool:
	values[key] = v
	return true


func get_value(key: String, default: Variant = null) -> Variant:
	return values.get(key, default)


## Short helper texts for a CharBuild result: ok → nothing; refused → its error text.
static func errors_of(r: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if bool(r.get("ok", false)):
		return out
	var e := str(r.get("error", ""))
	if e.is_empty():
		for i: Variant in r.get("errors", []):
			if i is Dictionary and str((i as Dictionary).get("sev", "")) == "error":
				e = CharValidate.text(i)
				break
	out.append(e if not e.is_empty() else I18n.t("This is not allowed by the rules."))
	return out
