# rules/ – the rules engine

Pure, typed GDScript for the character sheet's rules helper ("Regelhilfe"). Design: `design-v2.md` section 2 (engine),
3.2 (package format), 3.6 (package missing), 1.2–1.4 (sheet keys and overrides).

Nothing here references `sheets/`, `SheetFormula` or `RulesRefs`. Effects use value specs, never formulas. `Expression` and
`str_to_var` are never used. `RuleSets` is the only class that touches the workspace (`<workspace>/rules/`) or the
network (through `OfficialPacks`). Everything else takes its inputs as arguments.

| File | Class | Purpose |
|---|---|---|
| `rule_set.gd` | `RuleSet` | one loaded rules package: data + edition adapter; lookups (classes, spells, spell lists, swap modes, items, lists, names) |
| `rule_sets.gd` | `RuleSets` | registry + installer of `<workspace>/rules/<id>.json` (official packages, files, bundled rule sets); offers of the index; about text |
| `rules_schema.gd` | `RulesSchema` | format check of a package: format gate, limits, effect op whitelist, value-spec grammar, `when` gates, internal refs |
| `rules_adapter.gd`, `rules_2024.gd`, `rules_2014.gd` | `RulesAdapter`, `Rules2024`, `Rules2014` | edition differences that live in code (ability bonuses, prepared/known counts, HP per level, exhaustion, languages, hit dice on a long rest) |
| `rule_effects.gd` | `RuleEffects` | collects the active effects and choice points of a character; value specs; `when` gates; item activity |
| `char_calc.gd` | `CharCalc` | `derive(doc, rs, ctx)` → `Derived` (design 2.4); `rs == null` → free derive |
| `char_build.gd` | `CharBuild` | pure transforms `(doc, rs, args) → {ok, doc, changed, error, errors, result}`; strict with the helper on |
| `char_validate.gd` | `CharValidate` | issues (design 2.7), action checks, deviations, point buy / standard array, pickers |
| `multiclass.gd` | `Multiclass` | prerequisites, caster level, shared slot table, pact magic, multiclass proficiencies |
| `i18n_de.gd` | – | German for issue messages and installer errors (rules data names are package data, never translated here) |

## Notes for callers

- `RuleSets.refresh()` re-reads the folder and emits `RuleSets.bus().changed`. There is deliberately no `reload()`:
  `RuleSets.reload()` would call the native `Script.reload()` of the class, which resets every static (cache, bus and
  its connections).
- An installed file is the package data plus `"installed": {origin, at}`. Origins are `official`, `file` and
  `package:<pkg id>`. The ids `dnd5e-2024` / `dnd5e-2014` are refused for `package:*`.
- `CharCalc.derive` does not apply overrides. `SheetDoc.effective` does that (`derived.eff`). `CharCalc.rule_value` and
  `CharCalc.override_effective` are the shared helpers for override keys.
- `CharBuild.add_level` takes `house: {hp_max: bool}` (campaign house rule `hp_max_level`). `hp_how: "max"` without it is
  `hp_max_not_allowed`.
- `CharBuild.apply_starting_equipment` returns the gold (`gp`) and never touches a purse.
- `CharBuild.grant_swaps({event: "long_rest"})` is what a long rest calls. `add_level` grants `level_up_one` replacements
  itself.
- Accepted data shapes besides design 3.2 (used by the official 2024 package): class/background `weapon_items` and
  `tool_choice` `{id, n, from}`; choose entries with `list_from` / `spell_level` (Magic Initiate) and asi choices with
  `same: true` (+2 to one ability); `mc.gain.choose` entries without an `op`.
- Option lists (Eldritch Invocations, Metamagic, see `tools/rules/README.md`): `RuleEffects.collect` lists the chosen
  options (`options`, repeatable ones as numbered copies with their own nested choice ids, which must differ between the
  copies; `RuleEffects.carry_option_choices`, run by `CharBuild` for `set_choice` and `add_level`, moves them along when
  an earlier copy is replaced or removed); `CharCalc` narrows the `from`
  of a `choose kind:"feature"` point to the options `CharValidate.option_allowed` allows (prerequisites, not taken in
  another point) and lists the others in `blocked` with the reason; chosen values that break a prerequisite or repeat
  are `option_prereq` / `option_repeat` errors. `derived.options` carries each chosen option's name and note text;
  feature rows carry every choice point reached (`choices`). A note's `spell_mod` adds its damage to the spell rows; a
  spell with damage scale `beams` keeps the dice of one beam and carries the number of beams in `beams` (spell and attack
  rows), so the bonus counts for every beam.

## Tests

`tests/rules_calc_test.gd`, `rules_build_test.gd`, `rules_validate_test.gd`, `rules_multiclass_test.gd` use the
hand-made fixtures `tests/fixtures/sheets/rules_mini_2024.json` / `rules_mini_2014.json` (ids `mini-2024` / `mini-2014`).
`tests/rules_options_test.gd` covers the option lists (invocations, metamagic) on the official packages, the assistants
and the features widget. `tests/rule_sets_test.gd` needs a fresh scratch workspace:

    DMC_WORKSPACE=<fresh dir> tools/godot.sh -s res://tools/test.gd -- res://tests/rule_sets_test.gd
