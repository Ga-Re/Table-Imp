# Kampf beginnen – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One window "Kampf beginnen" in Play gathers the party (initiative typed by the GM, empty = rolled) and the enemies the party sees (or the selection), rolls for them and starts round 1.

**Architecture:** A pure logic class `CombatStart` (play/combat_start.gd) builds the candidate rows from Play's state and applies the chosen rows to `Play.initiative`. A thin UI class `CombatStartDialog` (play/combat_start_dialog.gd) shows those rows and calls `CombatStart.begin`. Entry points: the initiative tab's primary button, its empty state, and the key I in PlayView.

**Tech Stack:** Godot 4.7.2, GDScript; tests via `tools/godot.sh -s res://tools/test.gd -- res://tests/<name>_test.gd` (extends Node, `var failures`, `func run()`, "TEST FAIL: …").

**Spec:** docs/superpowers/specs/2026-12-16-kampf-beginnen-design.md

## Global Constraints

- All UI texts in English source with German translations in play/i18n_de.gd; `python3 tools/i18n_scan.py play` → 0 missing; rebuild the language package with tools/build_languages.gd (official-packages index checksums stay valid).
- Tests use an isolated workspace (tools/godot.sh); never the real workspace or settings.
- No app build, no full suite (user rule); each test file runs separately.
- No references to other apps in code, comments, tests or docs.
- Enemy = token kind "monster" or disposition "hostile"; never kind "pc" or "marker".
- Seen = token not hidden (`data.hidden`) and its MapToken `player_visible` (MapView.is_position_visible_to_players covers vision fog, manual fog and no fog).
- Existing setting `play_group_init` (same enemies share one roll) applies.
- The window fits 1100 × 680 in every built-in design (AppLooks.BUILTIN).

## Review Focus

1. A PC field with text that is not a number ("12a", "x") – the window must not start and must not roll over the typed text; it marks the field (anti-goal: a typed value is overwritten). → Task 2 test `invalid_field_blocks`.
2. Decimal comma "12,5" and negative "-1" are valid initiative values. → Task 2 test `typed_values_exact`.
3. A selection that contains PCs, objects or friendly NPCs: the party list stays the campaign's characters; only enemies and NPCs of the selection go to the enemy list, PCs of the selection are not doubled. → Task 1 test `selection_rules`.
4. A token already linked to a combatant (added through its context menu before) appears once, checked, with its value; starting does not add it twice. → Task 1 test `existing_combatants`, Task 2 test `no_duplicates`.
5. A scene without campaign characters, or a scene without a map: the window still opens and starts with what there is. → Task 1 test `no_map_and_no_party`.

---

### Task 1: Candidates – who is offered

**Files:**
- Create: `play/combat_start.gd`
- Test: `tests/combat_start_test.gd`

**Interfaces:**
- Produces:
  - `class_name CombatStart extends RefCounted`
  - `static func is_enemy(t: Dictionary) -> bool`
  - `static func creature_bonus(src: Dictionary) -> int` – `src` is a token, combatant or encounter entry: its `init_bonus` if set (entry/combatant), else the creature doc (`Library.load_doc(creature_id)`, or `EnemyDB.creature_doc("cmp:" + compendium_id)`) – `init_bonus`, else floor((dex − 10) / 2) from `abilities.dex`, else 0.
  - `static func candidates() -> Dictionary` → `{"party": Array[Dictionary], "enemies": Array[Dictionary], "more": Array[Dictionary]}`; each row:
    `{"type": "pc"|"token"|"entry"|"combatant", "name": String, "bonus": int, "checked": bool, "value": String, "character_id": String, "token_id": String, "combatant_id": String, "hidden": bool, "entry": Dictionary}`
    - party: every active character of the scene's campaign (status "active"), checked; `value` = its existing combatant's init as text if one exists and was rolled/entered, else "".
    - enemies (checked): selection given (`Play.selected_tokens` non-empty) → the selected tokens on the shown level that are enemies or kind "npc"; else enemies on the shown level that are seen. Plus non-PC combatants already in the list (type "combatant", alive) not covered by a token row.
    - more (unchecked): the rest of the shown level's enemies and npc tokens (hidden or not seen, or – with a selection – not selected), not already in `enemies`.
    - no map: enemies = the scene's encounter entries (type "entry", checked, name + count as "Goblin ×3" via `entry`), more = [].
    - dead combatants are never offered.

- [ ] **Step 1: Write the failing tests** in `tests/combat_start_test.gd`, with a scene fixture (campaign with characters Ada (init_bonus 2) and Bo, a map with vision fog, walls splitting two rooms, tokens: PC Ada's token, "Goblin A" hostile in the party's room, "Goblin B" hostile behind a wall, "Ogre" kind monster `hidden: true` in the party's room, "Merchant" npc neutral in the room, a creature doc with `abilities.dex = 14`):
  - `seen_rules`: enemies names == ["Goblin A"]; more contains "Goblin B", "Ogre", "Merchant"; party names == ["Ada", "Bo"], all checked.
  - `selection_rules`: select Ada's token + Goblin B + Merchant → enemies == ["Goblin B", "Merchant"], party unchanged (2 rows, no extra PC row).
  - `bonus_rules`: `creature_bonus` of a token with that creature → 2; with `init_bonus` 5 on an entry → 5; plain token → 0.
  - `existing_combatants`: Goblin A added through `PlayTools.token_to_initiative`, a manual combatant "Ghost", a dead combatant "Rat" → enemies has one "Goblin A" row (checked), a "Ghost" row; no "Rat".
  - `no_map_and_no_party`: a scene without map with an encounter entry {name "Wolf", count 2} and a campaign without characters → party == [], enemies == one entry row for Wolf.

- [ ] **Step 2: Run and see it fail** – `tools/godot.sh -s res://tools/test.gd -- res://tests/combat_start_test.gd` → SCRIPT ERROR / failures because `CombatStart` does not exist.

- [ ] **Step 3: Implement `CombatStart.is_enemy`, `creature_bonus`, `candidates`** (run `tools/check.sh "" all` first for the class cache).

- [ ] **Step 4: Run the test** → `TEST DONE: ok`, no SCRIPT ERROR.

### Task 2: Begin – apply the rows and start round 1

**Files:**
- Modify: `play/combat_start.gd`, `play/play_tools.gd` (`token_to_initiative` uses `CombatStart.creature_bonus` and `Play.initiative.roll_d20`)
- Test: `tests/combat_start_test.gd`

**Interfaces:**
- Consumes: Task 1 rows.
- Produces:
  - `static func parse_init(text: String) -> Variant` – "" → null (roll); "12", "-1", "12,5", "12.5" → float; anything else → `false` (invalid).
  - `static func invalid_rows(rows: Dictionary) -> Array[int]` – indices into `rows.party` of checked rows whose value is invalid.
  - `static func begin(rows: Dictionary) -> bool` – false (and nothing changed) if `invalid_rows` is not empty; else:
    1. remove every combatant that is dead or whose row is unchecked or that has no row;
    2. party rows checked: `add_character` (existing kept) and `set_init(value)` for a typed value, else roll d20 + bonus; link the token with that `character_id` on any level (MapLevels.all_tokens);
    3. token rows checked and not yet in the list: combatant like `token_to_initiative` with `creature_bonus`; with `play_group_init` tokens with the same `creature_id`/`compendium_id` (non-empty) share one roll; `hidden` = token hidden;
    4. entry rows: `Play.spawn_entry(entry, false, true)`;
    5. `Play.initiative.start()`; return true.

- [ ] **Step 1: Write the failing tests** (seed `Play.initiative.rng.seed = 7` where rolls are compared):
  - `typed_values_exact`: Ada "17", Bo "12,5" → combatants Ada init 17.0, Bo 12.5; round_no == 1; order sorted (first = highest).
  - `empty_is_rolled`: Bo "" → Bo `rolled` true and init in [1 + bonus, 20 + bonus].
  - `invalid_field_blocks`: Ada "12a" → `begin` returns false, `invalid_rows` == [0], initiative unchanged (same size, round 0).
  - `enemy_bonus`: Goblin A with the dex-14 creature → its init_roll text contains "+2".
  - `group_roll`: setting `play_group_init` true, two tokens of the same creature → equal init; false → rolled separately (`init_roll` present on both).
  - `unchecked_and_dead_removed`: "Ghost" unchecked and a dead "Rat" → neither in the list after begin.
  - `no_duplicates`: Goblin A already linked → after begin exactly one combatant with its token_id.
  - `hidden_ambush`: "Ogre" from `more` checked → combatant `hidden` true.
  - `context_menu_bonus`: `PlayTools.token_to_initiative(goblin_a)` → `init_roll` contains "+2".

- [ ] **Step 2: Run and see it fail** (missing `begin` / `parse_init`).

- [ ] **Step 3: Implement** `parse_init`, `invalid_rows`, `begin`; change `token_to_initiative`.

- [ ] **Step 4: Run** `combat_start_test` → ok; also `play_test`, `play_wave5_test`, `playint_test` each separately → ok.

### Task 3: Window and entry points

**Files:**
- Create: `play/combat_start_dialog.gd`
- Modify: `play/play_panel_initiative.gd`, `play/play_view.gd`, `play/play_shortcuts.gd`, `play/i18n_de.gd`, `core/i18n_keys.json` + `official-packages/language-de.timp` + `official-packages/index.json` (via tools/build_languages.gd)
- Test: `tests/combat_start_dialog_test.gd`

**Interfaces:**
- Consumes: `CombatStart.candidates()`, `CombatStart.begin(rows)`, `CombatStart.invalid_rows(rows)`.
- Produces:
  - `class_name CombatStartDialog extends RefCounted`; `static func open(owner: Node, on_started: Callable = Callable()) -> ConfirmationDialog` – title "Start a fight" (de "Kampf beginnen"), OK text "Fight!" (de "Los"), sections "Party" with a hint "Initiative (empty = the app rolls)", "Enemies" (with a selection: "Selected"), a fold button "More on the map (%d)" closed by default; one CheckBox per row, a LineEdit (width for 3 digits, placeholder "–") per party row; Tab moves through the party fields; Enter in a field confirms (`register_text_enter`); on confirm with invalid fields the dialog stays open, those fields get the theme's error colour and the first gets focus; on success calls `on_started`.
  - `PlayView.open_combat_start() -> void` – no-op unless `Play.is_running()` and not `Play.initiative.in_combat()`; on start selects the dock tab "initiative".
  - Initiative panel: primary button text "Start a fight" (icon "swords") when not in combat, opening `play_view().open_combat_start()`; enabled whenever a scene runs; "Next turn" unchanged in combat. Empty state gets the same button.
  - Key I (no modifiers) in PlayView → `open_combat_start()`; PlayShortcuts.GENERAL gains `["I", "Start a fight"]`.

- [ ] **Step 1: Write the failing tests** (PlayView hosted under a Control with `theme = AppTheme.build()`, scene fixture as in Task 1):
  - `opens_from_button_and_key`: pressing the panel's primary button and an InputEventKey I each opens one ConfirmationDialog titled "Start a fight"; during combat I opens none.
  - `keyboard_flow`: focus starts in Ada's field; type "15", Tab → Bo's field; "9"; Enter → combat round 1, Ada 15, Bo 9, dock tab "initiative".
  - `cancel_changes_nothing`: open, type, Cancel → `Play.initiative.to_dict()` unchanged.
  - `more_folded`: the "More on the map" section is hidden until its fold button is pressed; its boxes are unchecked.
  - `invalid_stays_open`: "x" + Enter → dialog still visible, round 0.
  - `fits_every_design`: for each AppLooks.BUILTIN design, at window 1100 × 680 with 3 party rows and 8 enemies, the dialog's size ≤ 1100 × 680 and its OK button is inside the visible rect (content scrolls).
  - `german_texts`: with `I18n.setup("de")` the title is "Kampf beginnen" and OK "Los".

- [ ] **Step 2: Run and see it fail** (no `CombatStartDialog`).

- [ ] **Step 3: Implement** the dialog, the panel button, the key, the shortcut row, the German texts; run `tools/check.sh "" all`, `python3 tools/i18n_scan.py play` (0 missing), then the language build.

- [ ] **Step 4: Run** `combat_start_dialog_test`, `combat_start_test`, `play_hints_test`, `dock_test`, `p2_minors_test`, `contrast_designs_test` each separately → ok.

### Task 4: Final checks

- [ ] `tools/check.sh "" all` → CHECK OK, SMOKE DONE.
- [ ] `python3 tools/i18n_scan.py play` → 0 missing; official-packages checksums match (build_languages output).
- [ ] Composed preview of the window (German, standard design and one dark design) via a shot driver in scratchpad – no desktop screenshot.
- [ ] Ledger line; then the whole-branch review of this plan's changes (fresh reviewer), fixes RED→GREEN; report to the user; then commit + merge to main as the user asked (ask before pushing).
