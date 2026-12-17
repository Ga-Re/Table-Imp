# compendium/ — rules compendium (autoload `Compendium`)

External, license-aware rules sources (Open5e, 5e-bits SRD, custom JSON) fetched by JSON manifests and
cached in the workspace (`compendium/`). No rules content ships with the app. Full file/format
description: header of `compendium/compendium.gd`. View: `compendium_view.gd` (view id `compendium`).

## Public API for other modules (stable; signatures will not change)

All methods are on the autoload `Compendium` and are cheap (in-memory index; `get_entry` reads one
cached bucket file of ≤ 200 entries, LRU of 24 buckets). Headless-safe.

### Query

```gdscript
## Index rows matching text (all words in the name – translated OR source name –, case-insensitive; prefix hits first).
## types = [] → all. limit <= 0 → unlimited.
## opts: system, source, tags (Array, all must match), num_min / num_max (float: spell level, CR, rarity rank),
##       favorites (bool), sort ("name" | "num")
func search(text: String, types: Array = [], limit: int = 100, opts: Dictionary = {}) -> Array[Dictionary]
## Row (READ-ONLY): {id, source, system, srd: bool, type, name, name_en, translated: bool, summary, tags: Array, num, license}
##   name = translated name when a translation pack applies (sorting follows it), name_en = the source's name
func count(types: Array = [], opts: Dictionary = {}) -> int
func type_counts(opts: Dictionary = {}) -> Dictionary                 # {type: n}
func tag_values(prefix: String, types: Array = [], opts: Dictionary = {}) -> PackedStringArray
func get_row(id: String) -> Dictionary                                  # {} if unknown
func get_entry(id: String, opts: Dictionary = {}) -> Dictionary         # full normalized entry (copy), {} if unknown
##   translated when a pack applies (see "Translations"); opts.original = true → the source entry,
##   opts.cid = campaign for distance units ("" = current, CompTranslations.NO_CAMPAIGN = feet)
func is_translated(id: String) -> bool
func translation_stamp(id: String) -> String       # "<pack id>@<updated>" of the applying translation, "" if none
func is_srd_source(source_id: String) -> bool     # manifest "srd", else the shipped preset of the same id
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

## Translations (December 2026)

A translation LAYER over the English entries (`compendium_translations.gd`, static class `CompTranslations`):
a pack supplies German name, type line, facts, text and – for monsters – traits / actions one by one; all
numbers and values stay from the English source. Distances in metres are shown in the campaign's unit
(1.5 m = 5 ft, `CampaignUnits.text`). No pack ships inside the app; packs are stored in
`<workspace>/compendium/translations/<pack id>.json`. Two ways in:

- **Official packs** in the app's repository: `official-packages/compendium-de-srd521.json` ("Deutsch – SRD 5.2.1",
  `dnd5e-2024`, srd_only, CC BY 4.0: SRD 5.2.1 by Wizards of the Coast LLC, German version Bugbear Lamp) with its
  entry of type `compendium_translation` in `official-packages/index.json` (title, id, lang, systems, version,
  download, size, sha256, license, license_url, attribution, counts, descriptions {de, en}). Sources tab → Translations → "More translations …"
  (`comp_tr_dialog.gd`) lists them: Install / "Update to <version>" / Installed; the card of an installed official
  pack offers the update too. Downloads go through `OfficialPacks.download` (sha256 checked).
- **Own pack files** ("Choose file …"): validated, an error says what is wrong. Ids are stored in lower case; an own
  file is never an official pack (a claimed provider "official" becomes "file"), and an offer whose id an own pack
  uses asks before it replaces it.

Pack format: header of `compendium_translations.gd`. Packs with `srd_only` (the official one) apply only to SRD
sources (`is_srd_source`: manifest key `"srd": true`, or the shipped preset of the same id – the SRD 5.1 / 5.2
presets have it, Tome of Beasts and Level Up do not); own files apply to every source of their systems unless they
say `"srd_only": true`. Anything that is stored (library creatures, `EnemyDB.creature_doc`) is built with
`cid = NO_CAMPAIGN` (plain feet); only what is shown uses the current campaign's unit.
Global switch: App setting `compendium_translations` (Settings → Content), default on.

**Attribution** (the packs' licences ask for it) travels with translated text: the offer card and the installed pack
card show the full attribution (links clickable, text selectable), the detail pane has its own line for pack + licence
(never cut off) with the attribution below it (full text in the tooltip), "Copy" (Markdown) ends with it, the link
window / wiki card (`AppLinks.resolve`), Play's stat block (`PlayPanel.stat_block_md`) and the bestiary append
`Render.attribution_md` / `attribution_bb`, `to_creature` notes and `add_to_library` (item `source.attribution` /
`license`) carry it, and Settings → About lists one paragraph per installed pack (`CompTranslations.about_text()`,
refreshed on `Compendium.changed`). A pack only counts as having a source when that source is enabled
(`has_source_for`); a switched-off one is offered to be switched on (`disabled_source_for`).

```gdscript
func translations() -> Array[Dictionary]          # pack headers (+ version, provider "official" | "file") + {has_source}
func translation_unmatched(pack_id: String) -> Array                     # [{type, en, name}] without an English entry
func official_translations() -> Array[Dictionary] # (await) index entries + {installed: version | "", update: bool, own: bool}; [] offline
func install_official_translation(entry: Dictionary) -> Dictionary       # (await) {ok, id, error, replaced}
func import_translation(path: String, origin: String = "file") -> Dictionary  # {ok, id, error, replaced}
func remove_translation(pack_id: String) -> String                       # "" or translated error
func set_translation_enabled(pack_id: String, on: bool) -> String
func refresh_translations() -> void                                      # re-apply packs to the index, emits changed
func preset_for_system(system: String) -> String  # shipped SRD preset for a pack's system ("" none)
```

`OfficialPacks.fetch_override` (+ `reset()`) is the test seam for the index and the downloads.

## Licensing

Every entry carries `license`; `attributions()` lists the notices of the sources in use; OGL sources need
`acknowledge_license(id)` before sync. Keep the attribution with anything you export
(`add_to_library` does this through `item.source`).
