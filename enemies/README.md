# enemies/ — bestiary, random encounters, encounter tables

i18n module `enemies`. There is **no view of its own** any more: since the bestiary merge (December 2026) the
bestiary is the **Monster area of the Compendium** (`compendium/compendium_view.gd` with `compendium/comp_enemies.gd`
and `comp_enemy_ui.gd`: own enemies listed with the compendium monsters, environments, enemy groups, "Add to scene …",
the stat block editor), the random encounter generator and the encounter tables are the **"Encounters" tab of
Generators** (`gen/gen_encounters.gd`). This folder keeps the data and the embeddable controls:
**custom enemies** (library items of kind `creature`, `Model.creature()` documents) and **compendium
monsters** (`Compendium.search("", ["monster"])`), plus the random encounter generator (SRD 5.2 rules)
and user-maintained random encounter tables.

## Navigation

| call | opens |
|---|---|
| `App.navigate("compendium", {type = "monster"})` | Compendium → Monsters (own enemies among them; "+ Own entry" makes one) |
| `App.navigate("compendium", {type = "monster", item_id \| creature_id})` | the own enemy (library creature) selected |
| `App.navigate("compendium", {type = "monster", entry_id \| compendium_id})` | the compendium monster selected |
| `App.navigate("compendium", {type = "monster", ref})` | a `"lib:…"` / `"cmp:…"` ref selected |
| `App.navigate("compendium", {type = "monster", group_id})` | Monsters filtered to an enemy group |
| `App.navigate("compendium", {type = "monster", new_enemy = true})` | a new own enemy, its stat block editor open |
| `App.navigate("compendium", {type = "monster", search})` | Monsters with a search |
| `App.navigate("generators", {section = "encounter", campaign_id, scene_id, party_level, party_size, group_id})` | Generators → Encounters → Random encounter |
| `App.navigate("generators", {section = "tables", table_id})` | Generators → Encounters → Encounter tables |

**Compatibility:** the retired ids `"enemies"` and `"people"` (with `{tab = "enemies", …}` or an enemy id) still work:
`Views.resolve()` forwards them before a view is made — `{generator}` → generators/encounter, `{tables}` /
`{table_id}` → generators/tables, everything else (`item_id`, `entry_id`, `ref`, `creature_id`, `compendium_id`,
`group_id`, `new_enemy`, `search`) → compendium `{type = "monster", …}`. A saved `last_view` of `"enemies"` opens the
compendium. `BestiaryPanel` and `enemies/enemies_route.gd` are deleted. New code should use the targets above.

## Enemy references

Every enemy is addressed by a **ref** string: `"lib:<library item id>"` (custom) or
`"cmp:<compendium entry id>"` (compendium). `EnemyDB.ref_src(ref)` → `"mine" | "compendium"`,
`EnemyDB.ref_id(ref)` → id.

## Workspace files

```
<workspace>/enemies/overlay.json        token / portrait / token_crop / environments of compendium monsters (the compendium cache is read-only)
<workspace>/enemies/groups.json         enemy groups ("themes" for the generator): {version, groups: [{id, name, refs}]}
<workspace>/enemies/tables/<id>.json    random encounter tables (Model.encounter_table())
```
Custom enemies live in the library (`Library.create_item("creature", …)`), so they sync/export like every
other library item.

## Public API

### EncounterDialog (modal generator for other modules)

```gdscript
EncounterDialog.open(owner: Node, opts: Dictionary, on_done: Callable) -> AcceptDialog
# opts: campaign_id, scene_id, party_level, party_size  (all optional)
# on_done(entries: Array[Dictionary]) — Model.encounter_entry() dicts, ready for scene["encounter"].append_array()
EncounterDialog.open(self, {"campaign_id": cid, "scene_id": sid}, func(entries: Array[Dictionary]) -> void:
    scene["encounter"].append_array(entries)
    Campaigns.save_scene(scene))
```
The party comes from the campaign's active characters (levels), otherwise from party_level × party_size
(editable in the dialog). An encounter is generated immediately; OK = "Add to encounter" (disabled while
empty). Clicking an enemy name closes the dialog and opens it in the bestiary.

### EncounterGen (static, headless-safe, deterministic for a seed + candidate pool)

SRD 5.2 "Gameplay Toolbox → Combat Encounters": XP budget per character by level and difficulty
(Low / Moderate / High), summed over the party; creatures cost their CR's XP; max. ~2 creatures per
character; few different stat blocks.

```gdscript
const BUDGET                       # [level-1] -> [low, moderate, high]  (SRD 5.2 table)
const DIFFICULTIES := ["low", "moderate", "high"]
static func party(opts) -> Array                       # levels from opts.levels or party_level × party_size
static func budgets(levels: Array) -> Dictionary       # {low, moderate, high}
static func budget(levels: Array, difficulty: String) -> int
static func rate(xp: int, levels: Array) -> String     # "low" | "moderate" | "high" | "over" | "" (none)
static func difficulty_label(key) -> String            # translated
static func rating_color(key) -> Color
static func candidates(opts) -> Array[Dictionary]      # filtered EnemyDB records, sorted by ref
static func generate(opts) -> Dictionary
static func reroll_one(result, index: int, opts) -> Dictionary
static func reroll_unlocked(result, opts) -> Dictionary
static func recompute(result) -> Dictionary            # after manual count edits / removals
static func to_entries(result_or_groups) -> Array[Dictionary]   # Model.encounter_entry() dicts
static func as_text(result) -> String
static func total_xp(groups) -> int / total_count(groups) -> int
# dice
static func parse_dice(expr) -> {ok, n, sides, mod}    # "1d4+1", "2W6-1", "d8", "3"
static func valid_dice(expr) -> bool / roll(expr, rng) -> int / dice_range(expr) -> Vector2i / average(expr) -> int
# tables
static func table_die(table) -> int                    # sum of row weights (d20 for 20)
static func table_ranges(table) -> Array[Vector2i] / row_for_face(table, face) -> int / range_text(v) -> String
static func roll_table(table, opts := {}) -> Dictionary
#   opts: seed, face (force), levels (for the rating)
#   -> {ok, roll, die, row_index, row, kind ("enemies"|"text"|"nothing"), text,
#       groups: [{ref, name, qty, count, cr, xp, src, type, locked, missing}], xp, rating}
```
`generate(opts)` keys: `levels` | `party_level` + `party_size`, `difficulty` (default "moderate"),
`seed` (int; default random), `max_creatures` (default 2 per character), `max_kinds` (stat blocks,
default 3), `same_type` (bool), `locked` (groups to keep), `pool` (records to use instead of all) and the
filter keys `source` ("all"|"mine"|"compendium"), `envs`, `types`, `sizes`, `cr_min`, `cr_max` (floats),
`group_id` (theme = enemy group), `exclude` (refs). CR 0 creatures are only used when `cr_min <= 0`
(SRD: use sparingly).

Result: `{groups: [{ref, name, cr, xp (one creature), count, locked, src, type}], xp, count, budget,
budgets, difficulty, rating, levels, seed, pool (candidate count), warnings: [English strings — translate
with I18n.t at display]}`.

### EnemyDB (static data layer)

```gdscript
static func records() -> Array[Dictionary]            # all enemies (library creatures + compendium monsters)
static func record(ref) -> Dictionary                 # {ref, src, id, name, cr, cr_num, xp, type, type_text, size, envs,
                                                       #  token_asset, portrait_asset, token_crop, source_name, summary, hp, ac}
static func filter(recs, f: Dictionary) -> Array[Dictionary]   # text, source, cr_min, cr_max, types, sizes, envs, group_id, refs, exclude, xp_min, xp_max
static func sort(recs: Array[Dictionary], by := "name")        # name | cr | cr_desc | type | source
static func creature_doc(ref) -> Dictionary            # Model.creature() of any enemy (compendium converted, overlay applied)
static func encounter_entry(ref, count := 1, fallback_name := "") -> Dictionary   # Model.encounter_entry() with hp/ac/cr/init
static func drag_data(rec) -> Dictionary               # {type: "dmc_enemy", ref, src, id, name, cr, creature_id, compendium_id}
static func create_custom(name := "") -> Dictionary    # new library creature item
static func duplicate_custom(ref) -> Dictionary        # copy (compendium monster or custom) into an editable custom enemy
static func save_custom(item_id, doc) / delete_custom(item_id)
static func set_field(ref, key, value)                 # "token_asset" | "portrait_asset" | "token_crop" | "environments" (custom: doc,
                                                       #  compendium: overlay); placed tokens follow (TokenArt.notify("enemy", ref))
static func overlay(entry_id) / set_overlay(entry_id, data)
static func groups() / get_group(id) / create_group(name) / rename_group(id, name) / delete_group(id)
static func set_in_group(group_id, ref, on: bool) / groups_of(ref) -> PackedStringArray / forget(ref)
static func normalize_cr(v) -> String / cr_value(cr) -> float / cr_xp(cr) -> int
static func env_label(key) / type_label(key) / size_label(size) / size_key(text) / type_key(text)
const ENVIRONMENTS, TYPES, SIZES, SIZE_CELLS, CR_STEPS, CR_XP
static func reset_cache()
```

**Drag & drop:** rows of the bestiary list are draggable; drop targets accept
`data is Dictionary and data.get("type") == "dmc_enemy"` and call
`EnemyDB.encounter_entry(data.ref, 1)` (scene encounter) or `EnemyDB.creature_doc(data.ref)` (map token:
`token_size`; its picture comes from `TokenArt.of_ref(ref)`: the token picture, else a round crop of the portrait
(`token_crop` {x, y, zoom}, "Artwork → Crop token from portrait …")).

### EncounterTables (storage)

```gdscript
static func tables_dir() -> String
static func list() -> Array[Dictionary]                # sorted by region, name
static func get_table(id) -> Dictionary
static func save(table) / delete(id)                   # delete moves the file to the trash
static func create(name, region := "") -> Dictionary
static func duplicate_table(id) -> Dictionary
static func create_example(pool := []) -> Dictionary   # "Forest by night" d20 example
```
Table rows (`Model.encounter_table_row()`): `{id, kind: "enemies"|"text"|"nothing", weight (faces),
text (Markdown), enemies: [{ref, name, qty: "1d4+1"}]}`.

### Embeddable controls

* The bestiary's list and detail live in the Compendium (`CompendiumView`): `open(args)` (the navigation args above),
  `new_enemy() -> Dictionary`, `show_group(group_id)`, `shown_ids()`, `selected_id()`, `add_to_scene(ref)`,
  `delete_enemy(ref, ask)`, `editing_ref()`, `flush()`; data helpers in `CompEnemies` / `CompEnemyUi` (see
  compendium/README.md).
* **`EnemyFinder`** (`enemy_finder.gd`): the search through all enemy types – own ones and the Compendium's – with filters, used last and
  three views (list, table that sorts, tiles whose size a slider sets). One control for the scene editor, Play, "Set type …", stat blocks of
  NPCs and loot tables: `EnemyFinder.new().setup(opts)`, `EnemyFinder.choose_dialog(owner, title, on_ref, opts)`. View, size, order and filters are remembered
  per place. `EnemyHits` draws the hits, `EnemyFilters` the filters, `EnemyLook` the large picture with the stat block.
* **`EnemyArt`** says what a type looks like: its token or portrait, the entry's picture, the picture style's one for its kind of creature
  (area `tokens`), the built-in symbol of the kind (lists only, never the map), else letters in the colour of the kind (`EnemyArt.COLORS`).
* **`EnemyPick`** (`enemy_pick.gd`): what is about to be placed – one type or a mixed group, how many, hit points, group, hidden – and `EnemyPickCard`, the
  card that shows and changes it. `EnemyGroups` lists the saved groups.
* `EncounterPanel` (HBoxContainer): `setup(opts)`, `generate()`, `entries() -> Array[Dictionary]`,
  `show_groups(groups)`, `party_levels()`, `campaign_id()`, `set_group(id)`, `save_note(campaign) -> Dictionary` (wave 9),
  `var result`, `var show_scene_actions`, `var note_campaign: Callable` (shows "Save as note"),
  signals `result_changed`, `enemy_activated(ref)`; static `pick_scene(owner, pre, cb)` (campaign → session
  → scene chooser).
* `EncounterTablesPanel` (HBoxContainer): tables editor + roller; signal `open_in_generator(groups)`.
* `EnemyForm`: stat block form; `load_doc(doc)`, `get_doc()`, signal `changed_doc`.
* `EnemyRender`: `bbcode(doc)` stat block BBCode, `kind_line(doc)`, `rich_label()`.

## Model additions (core/models.gd, additive)

`Model.creature()` gained `portrait_asset`, `environments` (ENVIRONMENTS keys), `legendary_intro`.
New factories `Model.encounter_table(name)` and `Model.encounter_table_row(kind)`.
