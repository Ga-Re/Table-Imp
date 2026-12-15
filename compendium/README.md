# compendium/ — rules compendium (autoload `Compendium`)

External, license-aware rules sources (Open5e, 5e-bits SRD, custom JSON) fetched by JSON manifests and
cached in the workspace (`compendium/`). No rules content ships with the app. Full file/format
description: header of `compendium/compendium.gd`. View: `compendium_view.gd` (view id `compendium`).

## Public API for other modules (stable; signatures will not change)

All methods are on the autoload `Compendium` and are cheap (in-memory index; `get_entry` reads one
cached bucket file of ≤ 200 entries, LRU of 24 buckets). Headless-safe.

### Query

```gdscript
## Index rows matching text (all words in the name, case-insensitive; prefix hits first).
## types = [] → all. limit <= 0 → unlimited.
## opts: system, source, tags (Array, all must match), num_min / num_max (float: spell level, CR, rarity rank),
##       favorites (bool), sort ("name" | "num")
func search(text: String, types: Array = [], limit: int = 100, opts: Dictionary = {}) -> Array[Dictionary]
## Row (READ-ONLY): {id, source, system, type, name, summary, tags: Array, num, license}
func count(types: Array = [], opts: Dictionary = {}) -> int
func type_counts(opts: Dictionary = {}) -> Dictionary                 # {type: n}
func tag_values(prefix: String, types: Array = [], opts: Dictionary = {}) -> PackedStringArray
func get_row(id: String) -> Dictionary                                  # {} if unknown
func get_entry(id: String) -> Dictionary                                # full normalized entry (copy), {} if unknown
func type_label(type: String, plural: bool = false) -> String           # translated
func system_label(system: String) -> String
func sources() -> Array[Dictionary]                                      # installed sources with status
func is_favorite(id: String) -> bool
signal changed                                                           # sources / cache changed → re-query
```

Monster search examples (for the Enemies area / encounter generator):

```gdscript
Compendium.search("", ["monster"], 0, {"num_min": 0.25, "num_max": 2.0, "sort": "num"})   # CR 1/4 … 2
Compendium.search("goblin", ["monster"])
Compendium.search("", ["monster"], 0, {"tags": ["type:undead", "size:medium"]})
```

Monster facets in `row.tags`: `type:<creature type>`, `size:<size>`, `cr:<cr>` ("1/4"); `row.num` = CR as
float. Monster `entry.data`: size, type, alignment, cr ("1/4"), cr_num, xp, pb, ac, ac_detail, hp, hit_dice,
speed{walk, fly, …}, abilities{str…cha}, saves{}, skills{}, senses{darkvision_ft, …, passive_perception},
languages, resistances, immunities, vulnerabilities, condition_immunities, init_bonus,
actions[{name, desc, kind: action|bonus|reaction|legendary}], traits[{name, desc}]. `entry.body_md` = Markdown.
Entry ids look like `"<source>:monster:<key>"` and are stable across syncs.

### Monsters → library / encounters (wave 5)

```gdscript
## Model.creature() document from a monster entry (feet → grid cells, token_size by size, compendium_id set).
func to_creature(entry: Dictionary) -> Dictionary

## Library creature item made from this entry earlier ("" if none). Matches item.meta.compendium_id,
## older items by compendium source + name.
func library_item_for(entry_id: String) -> String

## Put a monster into the library (kind "creature", tags "compendium", creature type, "cr-N",
## item.meta.compendium_id = entry_id, license/attribution in item.source). Reuses an existing item
## unless opts.duplicate. opts: {duplicate: bool = false, tags: Array, name: String}
## Returns the library item, {} if the entry is unknown / not a monster / the library is unavailable.
func add_to_library(entry_id: String, opts: Dictionary = {}) -> Dictionary

## Model.encounter_entry() for a monster (name, count, hp, ac, init_bonus, cr, compendium_id;
## creature_id when the monster is already in the library). {} if unknown.
func to_encounter_entry(entry_id: String, count: int = 1) -> Dictionary
```

Encounter-table references (`Model.encounter_table_row().enemies[].ref = "cmp:<entry id>"`) resolve with
`get_entry(id)` / `get_row(id)`; a row of a disabled source is still found by `get_row`.

### Navigation

`App.navigate("compendium", {entry_id})` opens an entry; `{type, query}` opens a filtered list.
The detail pane of a monster offers "Add to library as enemy" / "Open in library" and — when
`res://enemies/enemies_view.gd` exists — "Open in Enemies" (`App.navigate("enemies", {"entry_id": id})`).

## Licensing

Every entry carries `license`; `attributions()` lists the notices of the sources in use; OGL sources need
`acknowledge_license(id)` before sync. Keep the attribution with anything you export
(`add_to_library` does this through `item.source`).
