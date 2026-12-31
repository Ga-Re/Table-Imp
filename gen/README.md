# gen/ — random generators (F5)

Sidebar view `generators` ("Generators", icon `wand-sparkles`, i18n module `gen`). It offers quick NPCs, names, taverns,
rumours, plot hooks, treasure, shops and the GM's own **roll tables**. Each result has these actions:

- re-roll everything or one field (locked fields stay)
- copy as Markdown
- save as a note, or **Save as NPC** (a real NPC entity in people/, `NpcStore` — wave 8)
- add to the current scene (a note linked to the scene)

Navigation: `App.navigate("generators", {"tab": "npc" | "names" | "tavern" | "rumour" | "treasure" | "shop" | "tables" | "encounter"})`.

**Encounters tab** (enemiestab, wave 9; `GenEncounters`, `gen/gen_encounters.gd`): the random encounter generator
(`EncounterPanel`, SRD 5.2 budgets, party from the campaign, add to scene, Roll loot, Save as note into "Notes go to") and the
random encounter tables (`EncounterTablesPanel`) — both moved here from the retired Enemies view and built on first use.
`{"section": "encounter", campaign_id, scene_id, party_level, party_size, group_id}` | `{"section": "tables", table_id}`.
`{"tab": "tables"}` stays the GM's own roll tables; their encounter-table entries link "Edit in Encounters" →
`{"section": "tables", table_id}`. API: `open(args)`, `activate()`, `show_section("encounter"|"tables")`,
`current_section()`, `generator() -> EncounterPanel`, `tables() -> EncounterTablesPanel`, `var note_campaign: Callable`.

## Content and licences

- `assets/data/generators/*.json` holds the tables (exported through the `*.json` include filter). Text entries are `[English, German]`
  pairs. A result is written in the UI language that is active when it is generated; `GenEngine.translate(r)` makes the
  same result again in the current language (every field remembers its seed), so restored "Recent" results follow a
  language switch.
- Name syllables, NPC traits, taverns, rumours, hooks, gem and art lists and the treasure tables are **own content**.
  There are no copied name lists and no setting material.
- `srd_magic_items.json` (magic item names and rarities), the equipment prices in `shop.json` and the food and lodging
  prices in `tavern.json` come from **SRD 5.2.1** (CC-BY-4.0). Every result that uses them carries the attribution in
  `result.attribution`.
- The SRD 5.2.1 has **no** individual or hoard treasure tables. The tier tables are this app's own (redesigned in the wave-7
  fix: the first version's hoard coin dice and gem/art value steps matched a commercial rulebook). A hoard's coins are worth
  about one magic item of the tier's signature rarity by the SRD 5.2.1 Magic Item Rarities and Values table (~360 / 4,000 /
  23,600 / 186,000 GP), split into own dice; individual treasure is ~1/60 of that per creature; gem steps 15/40/120/400/
  1,200/4,000 GP and art steps 30/150/600/2,000/6,000 GP are own. See `treasure.json` `_about`.
- Magic items (`magic_source` option, one shared "Magic items" picker in the Treasure and Shop tabs): `"auto"` = enabled
  compendium sources of a 5e system (`GenEngine.MAGIC_SYSTEMS`: dnd5e-2024, dnd5e-2014, black-flag, a5e — never PF2E),
  `"srd"` = the bundled SRD 5.2.1 list, or one compendium source id the GM picks. An empty pool falls back to the bundled list.
  `result.attribution` names SRD 5.2.1 for prices/values and adds one line per compendium source whose items were used,
  from that source's own licence/attribution (`GenEngine.magic_attribution(rows)`).

## GenEngine (static, headless-safe, deterministic)

```gdscript
GenEngine.generate(kind, opts := {}, seed := -1, keep := {}) -> Dictionary
# kind: "npc" | "tavern" | "rumour" | "hook" | "treasure" | "shop" | "table"
GenEngine.reroll(result, field := "", seed := -1) -> Dictionary   # "" = every unlocked field; else field + its dependants
GenEngine.DEPS                                                    # {kind: {field: [dependent fields]}}
GenEngine.dependants(kind, key) / depends_on(kind, key) -> Array[String]
GenEngine.can_reroll(result, key) -> bool / reroll_blocker(result, key) -> String   # a locked dependant blocks
GenEngine.set_locked(result, key, on) -> Dictionary
GenEngine.get_field(result, key) -> Dictionary
GenEngine.field_text(result, key) -> String
GenEngine.to_markdown(result, with_title := true) -> String       # paragraphs + "- " lists, no hard breaks (Notion-safe)
GenEngine.note_type(result) -> String                              # npc | location | note
GenEngine.save_note(result, campaign_id, opts := {}) -> Dictionary # Notes note; opts: type, session, scene, folder, tags
GenEngine.add_to_scene(result, scene) -> Dictionary                # note linked to scene (session + scene ids)

GenEngine.npc(opts)        # species, gender "f"|"m", culture, occupation_tag
GenEngine.tavern(opts)     # tier squalid|poor|modest|comfortable|wealthy|aristocratic, culture
GenEngine.rumour(opts) / GenEngine.hook(opts)                      # hook: tier t1..t4 (reward), culture
GenEngine.treasure(opts)   # mode individual|hoard, tier t1..t4 or cr, count, magic_source auto|srd|<source id>
GenEngine.shop(opts)       # kind general|weapons|armor|alchemist|magic, settlement village|town|city, magic_source
GenEngine.names(count, {culture, gender, surname, seed}) -> PackedStringArray
GenEngine.place_name(seed := -1) / GenEngine.tavern_name(rng)
GenEngine.tier_for_cr(cr) -> "t1".."t4"
GenEngine.magic_items(rarity, categories := [], source := "auto") -> Array[Dictionary]
GenEngine.magic_value(item) -> int                                  # SRD 5.2.1 value (consumables halved)
GenEngine.compendium_has_magic_items() -> bool                      # "auto" draws from the compendium
GenEngine.magic_sources() -> Array[Dictionary]                      # [{id, name, system, license, count, auto}] (no PF2E; ONE compendium pass — callers cache it, the view per tab show / Compendium.changed)
GenEngine.magic_attribution(rows) -> String / srd_attribution(lang := "", what := "all")   # what: prices|values|all|coins
GenEngine.parse_dice(expr) / valid_dice / roll_dice(expr, rng) / dice_range(expr)   # "2d6+3", "3d6x10", "2W6", "d%"
#   wave 8: richer notation ("4d6kh3", "1d6!", "(2d6+3)*2", "8d6/2", "1d8+2d6", "4d6max5") is rolled by DiceEngine
#   (rng passed through); words / labels / adv / "vs DC" are NOT dice, so "[[2d6 goblins]]" stays a table name
GenEngine.translate(result) -> Dictionary          # same result in the current language (built-in kinds; table results unchanged)
GenEngine.can_translate(result) -> bool
GenEngine.relocalize(result) -> Dictionary         # German treasure/shop: re-apply GenItems names (after the GM edited names)
GenEngine.load_recent() -> {tab: [result]} / save_recent(history, max_per_tab := 15) / recent_path()   # gen/recent.json
GenEngine.treasure({groups: [{name, cr, count}] | EncounterGen groups | encounter entries, mode})      # "Roll loot"
GenEngine.price(cp) -> "2 gp 5 sp" (translated coins) / num(n) / cultures() / species_list() / tavern_tiers()
GenEngine.treasure_tiers() / shop_kinds() / settlements()
```

A result is a plain dictionary that can be saved as JSON:

```
{kind, seed, opts, lang, title, attribution, warning?, untranslated?,
 fields: [{key, label, text, items?, data?, locked, derived?, seed}]}      # field.seed: wave 8 (translate)
```

`label` is the English source string. Translate it with `I18n.t()` when you display it.

## GenNames

- `cultures()`, `full(culture, gender, rng, lang := "", surname := true)`, `given_name`, `family_name`, `place(rng)`
- `markov(samples, rng)`: order-2 letter model learned from the GM's example names (every word capitalised, `cap_words`)
- `acceptable(name)`: filters offensive words and triple letters

18 cultures: northern, highland, imperial, southern, eastern, desert, steppe, islands, far_east, riverlands, elvish,
dwarvish, halfling, gnomish, orcish, draconic, infernal, goliath, fey.

## GenTables — custom roll tables

The tables are stored in `<workspace>/gen/tables/<id>.json` as `{id, name, category, notes, rows: [{weight, text}], created, updated}`.

```gdscript
GenTables.list() / get_table(id) / find(name_or_id) / save(t) / create(name, rows) / delete(id) / duplicate_table(id)
GenTables.create_example()
GenTables.parse(text, hint := "") -> {ok, name, rows, warnings}   # hint = file extension ("csv" forces CSV)
#   YAML frontmatter skipped (title: names the table); a Markdown table (|---| row) is read alone, intro text ignored;
#   CSV only for .csv, a "weight,text"/"d8,…"/"roll,…" header or when EVERY line is "range,text" — plain lines with
#   commas stay rows; the first row is a header only if it is one; "# Title" names, "#1 suspect" is a row; generic
#   header words (text, result, entry, …) never name a table; "|" inside [[link|alias]] or as "\|" stays in the cell;
#   "1." "1:" "1)" "1 |" start a face, but "." ":" ")" directly followed by a digit do not: "5.000 GP", "12:30 …" and
#   "2.5 gp …" are plain row text
GenTables.parse_all(text, hint := "") -> Array[parse result]   # wave 8: one per Markdown table (heading above names it)
GenTables.import_file(path) -> {ok, table, tables, warnings, error}   # a Markdown file with N tables makes N tables
GenTables.to_text(t) / to_markdown(t)
GenTables.die_size(t) / ranges(t) / die_label(t) / row_for_face(t, face)
GenTables.roll(t, {seed, face, ctx}) -> {ok, face, die, row_index, raw, text, refs, truncated}
GenTables.new_context() -> Dictionary                 # custom AND encounter tables read once per roll + reference budget (MAX_REFS = 200)
GenTables.roll_result(t, {count, face}, seed) -> GenEngine result (kind "table")
GenTables.expand(text, rng, depth := 0, visiting := {}, refs := [], ctx := {})   # resolves references
GenTables.encounter_tables() / get_encounter_table(id) / roll_encounter_result(t)   # Enemies tables, read-only
```

References that can appear in row text, max. depth 6, cycles stop, at most 200 references per roll (then "…" and
`result.warning`; tables that all refer to each other stay fast):

- `[[2d6]]`: a dice roll
- `[[table:Name]]`: a roll on another roll table
- `[[gen:name]]`, `[[gen:name:<culture>]]`, `[[gen:npc]]`, `[[gen:tavern]]`, `[[gen:place]]`, `[[gen:rumour]]`,
  `[[gen:hook]]`, `[[gen:loot]]`, `[[gen:loot:t2]]`: built-in generators
- `[[encounter:Name]]`: a roll on an Enemies encounter table

Any other `[[…]]` stays as it is, for example an Obsidian note link.

## Controls for other modules

- `GenQuickPopup` (VBoxContainer) is a small panel for play.

  ```gdscript
  var q := GenQuickPopup.new(); q.setup({campaign_id, tier, culture, kind}); q.result_ready.connect(...)
  GenQuickPopup.open(owner, opts) -> AcceptDialog
  ```

  It has buttons for Name, NPC, Loot, Rumour and Tavern, a roll on one of the GM's tables, and re-roll, copy,
  note and scene actions.
  The table list is refilled on every `setup()` and whenever the popup becomes visible (the selection is kept by id),
  so tables created or deleted in Generators meanwhile show up; rolling a table that was deleted since shows a
  warning toast. Re-roll repeats the last action: a new name, a new roll of the selected table, or `GenEngine.reroll`.
  "Save as note" in the popup goes to `opts.campaign_id` (the caller's, e.g. Play's campaign), else
  `GenActions.default_campaign()`.
- `GenCard` (PanelContainer) displays a result: `show_result(r)`, signals `reroll_field(key)` and
  `lock_changed(key, on)`, `compact`. A field's re-roll button is disabled while a field that depends on it is locked
  (tooltip names it); `result.warning` (e.g. the reference budget) is shown under the title. Its head drags the whole
  result, a line only that line (`DragData.gen`): onto the map, a player, a text; `GenEngine.one_line(r)` is its text.
- `GenTablesPanel` (the Roll tables tab): `set_campaign(id)` / `campaign()` — the Generators view passes its
  "Notes go to" choice, so table results are saved where the other tabs save.
- `GenActions` provides `copy(r)`, `save_note(r, cid)`, `add_to_scene(owner, r)` (uses the scene running in Play,
  otherwise asks for one), `pick_scene(owner, cb)`, `default_campaign()` and `campaign_items()`.

## Wave 8 (gengap): German item names, NPC entity, Roll loot

- **German item names** — `GenItems` (static): `localize(name_en, lang := "")`, `german(name_en)` ("" = unknown),
  `has_german`, `bundled_german`, `known_names()`, `untranslated(rows)`, `overrides()` / `set_override(name_en, de)`
  (workspace `gen/item_names.json`), `reset()`. Sources in this order: the GM's own names, `srd_magic_items.json` `"de"`
  (this app's own German wording of every SRD 5.2.1 item — not a publisher's translation), `item_names_de.json` (other
  spellings used by compendium sources + variant words), patterns ("+1 Weapon", "Spell Scroll (3rd Level)",
  "<known> (<variant>)"). Gems, art objects, mundane goods and coins are bilingual data. A German result whose item has no
  German name anywhere keeps the English name and says so (`result.untranslated`, a warning line naming "German item
  names …"); the editor `GenItemNames.open(owner, on_close)` lists every name with its German name and filter "only
  without a German name". Saved notes / NPCs take the text of the result (German when generated or restored in German).
- **Save as NPC** — `GenActions.save_npc(result, campaign_id) -> Dictionary` creates an NPC through
  `NpcStore.create_from_result` (people/npc_store.gd; fields name, species, gender, age, occupation, appearance,
  personality, voice, quirk, motivation, secret; `source = {kind: "gen", seed, lang}`, tag `generated`).
- **Roll loot** — `GenLoot` (VBoxContainer): `setup(groups, {mode, campaign_id, scene_id})`, `roll()`, `result`,
  signal `result_changed`; `GenLoot.open(owner, groups, opts) -> AcceptDialog`. Individual treasure per creature at its
  own challenge tier, or one hoard at the tier of the strongest creature; re-roll / lock, copy, save as note, add to
  scene. Used by enemies/ (encounter generator footer and encounter-table roll, marked `# gengap (wave 8)`).
- **Hoards** never list the same magic item, gem or art object twice (when the list runs out, a repeat is counted as "… ×2").
- **Recent** results are kept in `<workspace>/gen/recent.json` (15 per tab); reopening the view shows the latest one
  instead of rolling a new one.

## Wave 8 (gengap-fix): review findings

- **Per-weapon / per-armour item names** (compendium SRD 5.2 on Open5e): `item_names_de.json` gains `bases` (German name
  + grammatical gender of every SRD weapon and armour, same wording as `shop.json`), `prefixes` (adjective / compound),
  `of_suffixes`, `creature_types`, `giant_variants`. Patterns: "Longsword (+1)" → "Langschwert, +1", "Defender (Glaive)",
  "Vicious Rapier" → "Grausames Rapier", "Vorpal Glaive" → "Vorpal-Glefe", "Flame Tongue Rapier" → "Flammenzunge
  (Rapier)", "Longsword of Wounding" → "Langschwert des Verwundens", "Ammunition of Dragon Slaying" → "Tödliche Munition
  (Drachen)", "Belt of Giant Strength (Fire)" → "… (Feuerriese)". All 760 names of that source have a German name
  (`tests/gengapfix_open5e_srd2024_magic_items.json`).
- `GenItems.srd_record(name_en) -> Dictionary` — the bundled SRD 5.2.1 record of the same item (other spelling) or of its
  base item, with `exact`; `GenEngine.is_consumable(name_en, category := "") -> bool` uses it (compendium consumables are
  valued at half the rarity value, Spell Scroll values by level).
- `GenEngine.item_key(row) -> String` (identity across spellings); hoards and shops top a small compendium pool up from
  the bundled list; a repeat that cannot be avoided is merged into one row "… ×N" (`row.qty`, value summed).
- `GenEngine.translate()` keeps proper names (`GenEngine.proper_names(result) -> Dictionary`: NPC / tavern name, hook
  place, owner / giver person names, tavern patrons).
- `GenEngine.add_to_scene(npc_result, scene)` creates an NPC entity (`NpcStore`) and its own scene note (linked,
  returned with `npc_id`); other kinds stay notes. `GenEngine.generated_tag()` = "generated" / "generiert".
- `GenTables.parse_all` skips tables inside fenced code (``` / ~~~).

## Loot tables (December 2026)

- **`LootTables`** (static, `gen/loot_tables.gd`): tables in `<workspace>/gen/loot/<id>.json` — `{id, name, notes, rows}`; a row is
  `{kind, chance 0–100, amount "2" | "0-2" | "1d4", …}` with kind coins | gem | art | equipment | consumable | magic | entry (a
  Compendium entry or wiki page) | wiki (random item page) | text | table. Every row is rolled on its own.
  `list / get_table / save / create / delete / duplicate_table / create_examples / default_rows`, `roll(table | rows, {seed, name,
  parts, magic_source})` → a `GenEngine` "treasure" result with the fields creatures?, coins, items, total (`GenEngine.treasure(opts)`
  hands opts with `rows` / `parts` over to `LootTables.treasure`, so re-roll, locks, translate, notes and the purse work as before).
  Item rows carry `href` (AppLinks) when they are an entry: `GenCard` shows them as links, `GenEngine.to_markdown` writes links.
- **Assignment** (`<workspace>/gen/loot_assign.json`): `set_monster_table(ref, id)`, `rules()` / `set_rules()` (creature type + CR range,
  first match wins), `table_for(who)` = token (`loot_table`, `LootTables.NONE` = nothing) → monster → rule → none. No table = no loot.
  `parts_for(whos)` groups defeated creatures for one roll.
- **UI**: `LootRowsEditor` (rows), `LootTablesPanel` (tab "loot": list, rows, test roll, monsters, rules dialog), `LootEntryPicker`,
  `LootMonsterPicker`; the Treasure tab's kind "Own composition" is a row list that can be saved as a table. The Compendium's monster
  page has a "Loot" button (`CompEnemyUi.loot_menu`), the scene editor's enemy a "Loot" fold, the scene page "Treasure of the scene".
- **Play**: `PlayLoot` (play/play_loot.gd) — "Loot" on a defeated token, "Loot the defeated" (group menu, Generators dock tab), "Scene
  treasure"; the window offers coins to the purse, items to a character, show on the TV, write to the session log. Nothing is automatic.
- **Wiki**: category "Items" with the templates item, weapon, armour, consumable, wondrous, valuable (`LootTables.ITEM_TEMPLATES`).
