# dice/ — dice engine, dice tray, stat-block rolls, TV dice overlay

i18n module `dice`. No view id: the tray is a global overlay hosted by `app/main.gd` (`OVERLAYS`), toggled with
**⌘⇧D** (Ctrl+Shift+D). ⌘D was not used because the map editor, asset editor, campaign tree and marketplace
already bind it. The tray catches ⌘⇧D in `_input` (before GUI dispatch and every view's `_unhandled_key_input`,
echoes included), so editors whose ⌘D handler ignores Shift never duplicate on it.

## Files

| File | Class | What |
|---|---|---|
| `dice_engine.gd` | `DiceEngine` | parser + evaluator, static, headless, seedable |
| `dice_hub.gd` | `DiceHub` | process-wide history + signals (`rolled`, `tv_requested`, `history_changed`) |
| `dice_text.gd` | `DiceText` | finds rolls in stat-block text, BBCode links (`dice:` metas) |
| `dice_tray.gd` | `DiceTray` | the drawer UI + static roll API |
| `dice_tv_overlay.gd` | `DiceTvOverlay` | player-display overlay (2D dice animation + result card) |
| `save_bonus.gd` | `SaveBonus` | saving-throw bonus of an enemy / compendium monster / character (wave 8) |
| `save_targets.gd` | `SaveTargets` | who can save: party of a campaign, Play combatants, manual (wave 8) |
| `save_picker.gd` | `SavePicker` | target picker inside the tray for save links (wave 8) |

## Notation (DiceEngine)

`NdM`, `d20`, `d%`, `dF`, constants, `+`/`−` between any number of terms, German `W` (`2W6`), unicode minus.
Keep/drop `kh kl k dh dl d` (`4d6kh3`, `4d6d1`), exploding `!` (`3d6!`, `1d6!>=5`), rerolls `r`/`ro` with compare
(`2d6r1`, `1d20ro<3`), `min`/`max` per die (`4d6min2`), advantage words anywhere (`d20+5 adv`, `dis`, `advantage`,
`Vorteil`, `Nachteil`; alone or with constants only = 1d20; a formula with other dice but no d20 → error, never
an invented d20 merged into damage), target `vs 15` / `dc 15` / `SG 15`, labels (`2d6+3 slashing`,
`Longsword: 1d8+3`, `1d8[piercing]+2d6[poison]`, group label `(1d8+3)[fire]*2`). Errors are translated, readable messages.
**Wave 8 (dicegap):** compounding `!!` (`3d6!!`, `1d10!!>8`: the explosions add up into ONE die, chain in `dice[].chain`);
crit / fumble ranges per group `1d20cs>=19`, `cs19` (= `cs>=19`), `cs>18`, `cs=19`, `cf<=2`, `cf2`, or standing alone for
the d20 (`d20+7 cs>=19`) — they set `crit`/`fumble` (so crit damage doubling) and the green/red chips; arithmetic
`*` `/` `×` `÷` with precedence and nested parentheses (`(2d6+3)*2`, `8d6/2`, `2*(1d4+1)+3`): **every division
rounds down** (5e), `−7/2 = −4`. A crit range glued to a number (`1d20+7cs>=19`) is an error naming both correct
spellings. Limits (all readable errors): `MAX_LEN` 2000 characters, `MAX_TERMS` 200 terms, `MAX_DEPTH` 16 nested
parentheses, `MAX_RESULT` 1e15 (no int64 overflow, checked on the tree before rolling), a divisor whose range contains 0
is refused before rolling ("Division by zero is possible: “1d4-1” can be 0.").
Limits: ≤ 1000 dice, ≤ 100 000 sides, constants / DC / min / max ≤ 1 000 000 (no int64 overflow), ≤ 10 000 extra dice
(explosions + rerolls) per ROLL → `result.capped` + a note in the breakdown. Breakdown lists ≤ 40 dice per group.
Errors instead of silent guesses: a second keep/drop, explode, reroll (`r`/`ro`), `min` or `max` rule in one group; a second
target (`1d20 vs 15 dc 12`); dice after a comma (`2d6,1d4`, German decimal comma `1,5d6`, `2d6 fire, 1d4 cold`) — a comma
label must not be a dice formula; explode rules that never end, also together with a reroll rule (`1d6r<6!`, `1d2!r1`:
every face that can stay would explode).

```gdscript
DiceEngine.parse(formula: String) -> Dictionary          # {ok, error, terms, label, mode, target, notation}
DiceEngine.roll(formula: String, opts := {}) -> Dictionary
#   opts: seed:int | rng:RandomNumberGenerator, crit:bool (SRD crit damage: dice rolled twice — plain groups
#         double their count (1d8 → 2d8), keep/drop groups are rolled twice as a whole ("2×4d6kh3")),
#         mode:"adv"|"dis", label:String, target:int
DiceEngine.roll_parsed(parsed: Dictionary, opts := {}) -> Dictionary
DiceEngine.validate(formula) -> String                   # "" = valid, else the message
DiceEngine.stats(formula) -> {ok, min, max, avg, avg_known, open_min, open_max}
#   exact: rerolls, min/max, keep/drop (incl. adv/dis), explosions (Wald: E/(1−q), open_max). Plain groups use a
#   closed form (O(1) for any number of sides); keep/drop groups spend from ONE budget per formula (STATS_BUDGET,
#   ≈ 20 ms worst case). avg_known false when that budget is used up or the average is undefined (explode + keep/drop).
DiceEngine.face_summary(term) -> {lo, hi, e, q}               # closed form of one die after rerolls/min/max
DiceEngine.face_dist(term) -> {lo, p: PackedFloat64Array, q, e}   # per-face table (O(sides), keep/drop only)
DiceEngine.breakdown(result) -> String                   # "2d20kh1 [17, (4)] + 5 = 22"
DiceEngine.main_die(result) -> int
DiceEngine.floor_div(a, b) -> int                        # 5e division (rounds toward −∞)
DiceEngine.expr_text(node, terms, with_dice) -> String   # text of a * / expression tree
DiceEngine.is_crit_face(term, raw) / is_fumble_face(term, raw) -> bool   # d20: 20 / 1 by default; other dice only cs / cf
DiceEngine.crit_text(result, log := false) -> String   # dicegap-fix: "Natural 20!" only for a 20 on a d20; cs / cf ranges
#   say "Critical (natural 19)!" / "Fumble (natural 3)", attacks "Critical hit (natural 19)!"; log = lower-case note
#   for the session log ("natural 20", "critical, natural 19", "fumble, natural 3"); "" when neither
DiceEngine.save_mode(target, group_mode := "") -> String   # any adv + any dis cancel (mode, cond_mode, feature_mode, click_mode)
# saving throws (wave 8, pure, seedable, records nothing)
DiceEngine.roll_saves(dc: int, ability: String, targets: Array, opts := {}) -> Array[Dictionary]
#   targets [{name, bonus, id?, mode? "adv"|"dis", auto_fail?, evasion?, cond_mode?, feature_mode?, click_mode?}];
#   opts {seed|rng, mode, damage: int total, half: bool}. evasion + half on a Dex save: 0 on a success, half on a failure
#   → per target {id, name, bonus, mode, ability, dc, roll (kept d20), total, success, auto_fail, damage (−1 none), result}
#   target mode + roll mode combine (adv + dis cancel). A natural 20 / 1 has no effect on a save.
DiceEngine.half_damage(total) -> int                     # floor(total / 2), never negative
DiceEngine.save_damage(total, success, half_on_success) -> int   # full on failure; half or 0 on success
```
stats() is exact for `*` / `/` too (interval arithmetic for the range — with an unbounded divisor only the limits the
dividend's sign reaches, `-10/(1d6!)` is −10…−1; a division's average from exact dense distributions built bottom-up
ONCE per call — a 200-term `1d2/1d2/…` chain takes ~6 ms; exploding groups without keep/drop have a chain-sum table
(`_chain_sum_dist`: renewal recursion over n stopping faces, no convolution — `(1d20!>=13)/2` 0.6 ms, `(2d20!>=13)/2`
1.2 ms; a table that cannot fit the budget is refused from the closed form before anything is built), so `100/(2d6!)`,
`(1d20!>=13)/2` and `(12d20!>=13)/2` have an exact average too; a wall-clock cap STATS_DEADLINE_USEC (40 ms) backs up the work budget), for `!!` (chain distribution) and for explode + keep/drop (`4d6!kh3`, chain
generating functions) — the wave-7 "no average" gap is closed. Plain groups stay O(1); keep/drop groups spend the
budget BEFORE building their per-face table.
Result: `{ok, error, formula (as typed, never crit-doubled), notation, label, mode, crit, fumble, total, target (-1 none), success,
critical_damage, capped, terms: [{kind "dice"|"num", sign, count, sides (0 = Fudge), notation, label, subtotal,
dice: [{value, raw, kept, exploded, rerolled, crit?, fumble?}]}], breakdown, crit_raw, crit_sides}`. `crit`/`fumble`: the one
kept crit candidate (a d20, or a group with cs / cf) is in its crit / fumble range; word it with `crit_text(result)`.

## Tray / hub (other modules)

```gdscript
DiceTray.roll(formula, opts := {}) -> Dictionary      # roll + record + TV if public + slide the tray in
#   opts: DiceEngine opts + visibility "gm"|"public" (default: tray setting "dice_visibility"),
#         kind, who, damage: Array[String], open: bool (default true),
#         versus: int (a DC shown as "vs DC N" without success/failure → result.versus; used by save links)
DiceTray.roll_payload(payload: Dictionary, mods := {}) -> Dictionary   # mods {adv, dis, crit, visibility, seed, open}
DiceTray.roll_damage(attack_result, formula, mods := {}) -> Dictionary # crit dice doubled if the attack crit
DiceTray.handle_meta(meta) -> bool       # RichTextLabel.meta_clicked: true if it was a dice link (rolled)
DiceTray.make_clickable(control, payload, tooltip := "")   # any Control becomes a roll button
DiceTray.show_on_tv(result)              # reveal a (GM-only) roll on the player display (toast if none is open)
DiceTray.reroll(result) -> Dictionary    # "Roll again": same formula + crit + mode + DC + label + damage + visibility
DiceTray.stats_text(DiceEngine.stats(f)) -> String   # "Range 5–15 · average 10" (translated)
DiceTray.is_shortcut(e: InputEventKey) -> bool
# saving throws (wave 8)
DiceTray.roll_saves(dc: int, ability: String, targets: Array, opts := {}) -> Dictionary
#   opts {label (effect), who (forcing creature), damage: formula String (rolled ONCE) | int total, half: bool,
#   mode, visibility "gm"|"public", seed|rng, open, payload}. Records the damage roll + one "save" result per target
#   (same `group`; hidden targets always GM only) → {ok, error, group, damage, damage_total, saves: [...]}.
#   Session log: one line per saver, e.g. "Aria: Dexterity save · DC 15: success, 17 damage 1d20+7 = 19".
#   Public groups appear as ONE card on the player display (hidden targets left out).
DiceTray.ask_save(payload, mods := {}) -> bool    # opens the picker in the tray (false: no tray → caller rolls raw)
DiceTray.save_label(ability, dc, success, damage := -1, auto_fail := false, reason := "") -> String
DiceTray.instance().picker() -> SavePicker / hide_picker() / is_picker_open()
DiceTray.toggle() / DiceTray.instance().open_tray(focus) / close_tray() / is_open()
DiceTray.hub() -> DiceHub                # == DiceHub.get_hub()

DiceHub signals: rolled(result), tv_requested(result), history_changed()
DiceHub.history: Array[Dictionary]  (newest last, max 100), record(res), show_on_tv(res), tv_connected(), find(id), clear()
DiceHub.tv_visible() -> bool        # a listening overlay that is NOT covered (blackout / Ready / calibration / blind peek)
DiceHub.group_members(group) -> Array[Dictionary]   # the results of one roll_saves call
#   shown_on_tv is only set when a display listens (tv_connected), so a public roll made while the TV was closed
#   can still be revealed later.
```
Recorded results additionally carry `id, time (unix), visibility, kind ("roll"|"attack"|"damage"|"save"|"check"|
"init"|"recharge"), who, damage, payload, shown_on_tv` and, for save links, `versus` (the DC; `target` stays −1).

**Session log (journal/):** `DiceHub.get_hub().rolled.connect(func(r): …)` — every roll, GM-only ones included
(`r.visibility == "gm"`); use `r.label`, `r.who`, `r.total`, `r.breakdown`, `r.crit`.
Crit words: use `DiceEngine.crit_text(r, true)` ("critical, natural 19" for a cs range). Until journal/'s
`dice_text` does, `DiceHub.record` rewords the crit / fumble note of the entry SessionLog just logged for the roll
(through `SessionLog.update_entry`; a no-op when the words are already right).

### As a panel
The tray is a drawer over the view (⌘⇧D). A view can take its body as a panel – only Play does:
`tray.dockable(wish, drag)` shows the pin and lets the window be dragged by its head, `tray.dock_into(slot, reveal, undock)`
puts the body into `slot` (null: back into the drawer, closed); `is_docked()`, `is_open()` (docked: the panel is to be seen).

## Stat-block rolls (DiceText)

```gdscript
DiceText.linkify(bb: String, action := "", who := "") -> String   # wraps rollable spans in [url=dice:…]
DiceText.link_bonuses(fact_line, "save"|"check", who := "") -> String  # "Dex +4, Wis +2" → check links
DiceText.link_cell(cell_bb, payload) -> String       # a stat-block table cell becomes one link
DiceText.find_rolls(plain_text, action := "", who := "") -> Array[Dictionary]   # [{start, end, payload}]
DiceText.payload(meta) -> Dictionary / meta_for(payload) -> String / describe(payload) -> String
```
Recognised: `+5 to hit` (also `–1 to hit`, `+ 4`), `Attack Roll: +4`, `7 (1d8 + 3) piercing`, `13 (2d8 + 1d6 + 2) fire`,
bare `2d8 + 4`, `DC 13 … Dexterity` (nearest ability; also abbreviations `Dex save`, `Con.`, `GES-Rettungswurf`),
`spell save DC 14` (no ability guessed — the GM picks it), **check DCs** `DC 12 Wisdom (Perception) check`,
`Weisheitsprobe … SG 12`, `escape DC 13` → payload `k "check"` with `dc` (rolled "vs DC 12" without a verdict, never as a
save), `Recharge 5–6`, German `Angriffswurf: +4`, `Treffer: 5 (1W6 + 2) Hiebschaden`, `SG 13`, `Aufladung 5–6`.
Free text of other publishers may word things differently still; such values stay plain text and can be typed into the
tray (⌘⇧D) — every formula a link produces can be typed there too. Not linked: rules terms like SRD 5.2 "D20 Test(s)" / "d20 roll", German "W20-Probe" (a capital
`D` without a count is never a roll), a DC that is not a fixed number ("DC 5 plus the damage taken").
Payload `{k, b, f, t, dc, ab, min, l, w, d}`. An attack's `d` holds only its HIT damage: collecting stops at the next
attack and at the first save part (`DC`/`SG`, "saving throw", "Rettungswurf", "Failure:", "Fehlschlag:"), so damage on a
failed save ("… DC 11 Constitution saving throw, taking 10 (3d6) poison damage …") is never offered as (crit-doubled)
hit damage; it stays its own damage link.

**Save links (wave 8): real saving throws.** Clicking a save link (`DiceTray.handle_meta`) opens the **target picker**
in the tray: the party of a campaign (Play's running campaign, else the last choice, else the most recently changed
campaign with characters; retired / dead characters left out), the current combatants of a running Play scene (party
members in combat are listed there once, with their live conditions; hidden combatants are marked and stay GM only),
and manual targets (name + bonus). Each row shows the computed bonus (`SaveBonus`, tooltip explains it) in an editable
field; changing the ability recomputes rows the GM did not edit. The link's damage (`d`) and "half on a success" (`h`)
are prefilled. ⇧ / ⌥ on the click = advantage / disadvantage for everybody (a target's own disadvantage cancels
advantage). Conditions (SRD 5.2): Paralyzed / Petrified / Stunned / Unconscious fail Str & Dex saves automatically,
Restrained gives disadvantage on Dex saves, Exhaustion −2 per level ("Exhaustion 3"; a bare "Exhaustion" = level 1,
said in the row). SRD 5.2 features of a character's own saves (dicegap-fix): Monk 14 Disciplined Survivor (all saves
proficient), Rogue 15 Slippery Mind (+ Wis, Cha), Paladin 6 Aura of Protection (+ Cha mod, min +1; inactive while
Incapacitated), Barbarian 2 Danger Sense (advantage on Dex saves), Monk / Rogue 7 Evasion (Dex save for half damage:
none on a success, half on a failure), Gnome Gnomish Cunning (advantage on Int / Wis / Cha saves); multiclass
features by the level in that class ("Fighter 3 / Paladin 6"). Not modelled: the aura for allies within 10 ft
(position), reroll features (Indomitable), feats and items — the bonus field stays editable and the tooltip says so. "Only a d20" keeps the old raw roll ("vs DC 13", no verdict) — also the
fallback when there is no tray (headless). Save payloads carry `d` (damage formulas after the DC, up to the next DC or
attack) and `h` (half on a success: "half as much", "Success: Half damage", "halb so viel …").
A grapple's "escape DC 13" / "Entkommen SG 13" no longer cuts an attack's later hit damage.

```gdscript
SaveBonus.for_entity(data: Dictionary, ability: String) -> int
SaveBonus.detail(data, ability, conditions := []) -> {bonus, mod, pb, proficient, source "listed"|"proficient"|"ability"|"unknown",
#   ability, features (English names), aura (included in bonus), mode ("" | "adv"), evasion}
SaveBonus.class_levels(character) -> {fighter: 3, paladin: 6}     # single class without a number: the character level
SaveBonus.feature_text(feature) -> String                          # translated one-line explanation
SaveBonus.listed_saves(saves_text_or_dict) -> {dex: 4, …}       # "Dex +4, Wis +2", German "Ges +4", {dex: 4}
SaveBonus.proficient_saves(character) -> Array[String]            # save_proficiencies list > SRD class table > compendium class
SaveBonus.proficiency_bonus(data) -> int                          # pb field, level (characters), CR (creatures)
SaveBonus.condition_effect(conditions, ability) -> {auto_fail, mode, reason, penalty, exhaustion, exhaustion_assumed}
SaveBonus.listed_saves("STÄ +5, GES +2") -> {str: 5, dex: 2}       # upper-case German umlaut abbreviations too
SaveBonus.ability_key(word) -> String / explain(detail) -> String / class_key(class_name) -> String
SaveTargets.party(campaign_id, ability) / combatants(ability) -> Array[Dictionary]
SaveTargets.for_character(ch, ability, conditions := null) / for_combatant(c, ability) / manual(name, bonus, n)
#   target also carries cond_mode, feature_mode, evasion, features, penalty, exhaustion, exhaustion_assumed
SaveTargets.combine_modes(a, b) -> String
SaveTargets.entity_of_combatant(c) -> Dictionary   # character / library creature / compendium monster data
SaveTargets.campaigns() / default_campaign() / has_combatants()
```

Click modifiers: **⇧ advantage, ⌥ disadvantage, ⌘/Ctrl critical damage**. An attack's history entry offers
"Damage" (→ "Critical damage" after a natural 20, dice doubled) and one button per extra damage formula.

Used in: `enemies/enemy_render.gd` (custom stat blocks: actions, traits, initiative tile, ability tiles, saves,
skills; `rich_label()` handles the clicks), `compendium/compendium_render.gd` (monster stat blocks, same set),
`compendium/compendium_view.gd` (meta handler + clickable head tiles). All edits are marked `# dice (wave 7)`.

## Player display (DiceTvOverlay)

**Hosting:** `PlayWindow` hosts its own overlay (`PlayWindow.dice`, a stage layer BELOW Ready / blackout /
calibration). `DiceTvOverlay.host_in(win)` returns `win.dice` when present (wave 8), else an existing overlay, else adds
one to the stage. **Covered stage (wave 8):** `is_covered()` is true while Play shows the blackout, the Ready screen, the
calibration screen or a blind level peek (read from the public `Play.tv` / `is_calibration_screen()` /
`PlayLevels.is_blind()`, only when the overlay sits inside `Play.window`) or while the host called `set_blocked(true)`.
A covered overlay does not animate (no continuous redraw behind an opaque layer), clears a running roll when Play
emits `tv_changed`, and `DiceHub.tv_visible()` is false, so the roll is not marked shown and the tray says why
("The player display is covered …"); "Show on the player display" can reveal it later.

```gdscript
DiceTvOverlay.host_in(win: Window) -> DiceTvOverlay
var dice_fx := DiceTvOverlay.new()   # mouse IGNORE; connects itself to DiceHub.tv_requested in _ready
stage_layer_add(dice_fx)             # host sizes it (e.g. PlayWindow._layer → full stage, rotates with it)
dice_fx.show_result(result) / clear() / is_showing()
dice_fx.set_blocked(on: bool) / blocked / is_covered() -> bool        # wave 8
# save groups (kind "saves", from DiceTray.roll_saves): one d20 per target, name + total + drawn ✓/✗ underneath
```
~0.9 s tumble (dice shapes by type, flickering faces, staggered landing) → result card held 4.5 s → 0.45 s fade.
`App.set_continuous` only during the tumble and the fade. Sizes relative to 1080p. GM-only rolls never reach it.

## Thrown dice (DiceThrow, DiceStage)
With an extension in the dock "dice.source" (see `extensions/`), rolls whose caller can wait are really thrown:
```gdscript
DiceTray.roll("2d20kh1+5", {"live": true, "then": func(res): …})   # {ok, pending: true}; without an extension the result at once
```
The engine takes the numbers from outside (`opts.faces`) and says what is missing (`need`), so explosions and rerolls are thrown,
too. `result.thrown` = true; `app_dice` = dice that found no rest and were rolled by the app. Rolled at once as before: save groups,
initiative, death saves, hit dice, phones, a seed / rng, d3, dF, more than 15 dice. Marks per die: `DiceThrow.marks_of`.
`DiceStage` shows the picture over the free map area (`map_area`, set by Play) or in the tray; the player display shows the same
picture for public rolls only.
