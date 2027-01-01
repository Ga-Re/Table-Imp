# compendium/ — rules compendium (autoload `Compendium`)

External, license-aware rules sources (Open5e, 5e-bits SRD, custom JSON) fetched by JSON manifests and
cached in the workspace (`compendium/`), plus compendium packages with ready-made entries (e.g. the German
SRD 5.2.1). No rules content ships with the app. Full file/format
description: header of `compendium/compendium.gd`. View: `compendium_view.gd` (view id `compendium`).

## Public API for other modules (stable; signatures will not change)

All methods are on the autoload `Compendium` and are cheap (in-memory index; `get_entry` reads one
cached bucket file of ≤ 200 entries, LRU of 24 buckets). Headless-safe.

### Query

```gdscript
## Index rows matching text (all words in the name – or the English name of a packaged entry –, case-insensitive; prefix hits first).
## types = [] → all. limit <= 0 → unlimited.
## opts: system, source, tags (Array, all must match), num_min / num_max (float: spell level, CR, rarity rank),
##       favorites (bool), sort ("name" | "num")
func search(text: String, types: Array = [], limit: int = 100, opts: Dictionary = {}) -> Array[Dictionary]
## Row (READ-ONLY): {id, source, system, srd: bool, type, name, name_en, summary, tags: Array, num, license}
##   name_en = the English name of a packaged entry (German package: "Fireball" for "Feuerball"), else the name
func count(types: Array = [], opts: Dictionary = {}) -> int
func type_counts(opts: Dictionary = {}) -> Dictionary                 # {type: n}
func tag_values(prefix: String, types: Array = [], opts: Dictionary = {}) -> PackedStringArray
func get_row(id: String) -> Dictionary                                  # {} if unknown
func get_entry(id: String, opts: Dictionary = {}) -> Dictionary         # full normalized entry (copy), {} if unknown
##   metric sources (manifest distance_unit "m"): texts in the campaign's unit (CompUnits.convert_entry);
##   packaged sources: entry.attr = {source, name, license, license_url, attribution, url}.
##   opts.cid = campaign for distance units ("" = current, CompUnits.NO_CAMPAIGN = feet); opts.raw = as cached
func uses_units(id: String) -> bool               # the shown text depends on the campaign's unit (metric source)
func is_srd_source(source_id: String) -> bool     # manifest "srd", else the shipped preset of the same id
func is_packaged(source_id: String) -> bool       # installed from a compendium package
func row_summary(row: Dictionary, cid: String = "") -> String   # a row's summary as shown (metric sources: campaign unit)
func attr_for(id: String) -> Dictionary           # entry.attr of a packaged entry, {} otherwise
func creature_attr(doc: Dictionary, item: Dictionary = {}) -> Dictionary   # attr of a library copy (compendium_id / item source)
func switched_off_by(id: String) -> Array         # sources a package switched off on install (remove_source switches them on)
func type_label(type: String, plural: bool = false) -> String           # translated
func system_label(system: String) -> String
func sources() -> Array[Dictionary]                                      # installed sources with status
func is_favorite(id: String) -> bool
signal changed                                                           # sources / cache changed → re-query
```

Monster search examples (for the Monster area / encounter generator):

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

`App.navigate("compendium", {entry_id})` opens an entry; `{type, query}` opens a filtered list. The Monster area is
the bestiary too (bestiary merge, December 2026): `App.navigate("compendium", {type = "monster", ref | item_id |
creature_id | entry_id | compendium_id | group_id | new_enemy | search})` selects an own enemy / a monster, filters to
an enemy group, makes a new own enemy or searches (the retired "enemies" view and the people view's Enemies tab
forward here through `Views.resolve`). The detail pane of a monster offers "Copy as own enemy" (or "Show own copy"),
groups, environments and "Add to scene …"; an own enemy's detail has its stat block editor and picture row.

Own enemies in the list (`comp_enemies.gd`, `CompEnemies`): pseudo rows with the id `"lib:<item id>"`, source
`Compendium.OWN`, merged into the monster rows in the Compendium's order (`merge()`, one walk); the Monster pill stays
even at count 0 so own enemies can be made without any source. `comp_enemy_ui.gd` (`CompEnemyUi`): enemy groups,
environment chips and chooser, an own enemy's stat block, "Add to scene …". While the stat block editor is open the
picture row saves the pictures; the editor's autosave keeps them (`_flush_form` takes the picture fields from disk).

### Monsters as a table or pictures

`CompMonsterViews` (comp_monster_views.gd) shows the rows of the Monster area as a table that sorts or as tiles with pictures (size by slider), drawn by `EnemyHits`; the
usual list stays the third view. The rows, the search and the filters are the list's own.

## Compendium packages (December 2026)

A package is a complete source with ready-made, normalized entries: `{format: 1, kind: "compendium_source",
manifest: {id, name, system, language, license, license_url, attribution, homepage, source_url, version,
distance_unit, srd, updated, description: {de, en}}, counts, entries: [normalized entries]}` (header of
`compendium.gd`). Installing writes the manifest (`type: "packaged"`, `package_version`, `provider` "official" |
"file") to `sources/<id>.json` and the cache (index, buckets, meta) from the entries – no sync, no normalizing,
no language rebuild; `sync()` / `renormalize()` refuse it, an update installs the package again (keeps the switch).

- **Official packages** in the app's repository: `official-packages/compendium-de-srd521-source.json`
  ("SRD 5.2.1 (Deutsch)", id `srd521-de`, `dnd5e-2024`, 1898 entries incl. 166 rules / glossary and 15 conditions;
  German texts by Bugbear Lamp, game values from the English SRD 5.2 of Open5e, CC BY 4.0) with its entry of type
  `compendium_source` in `official-packages/index.json` (title, id, lang, system, version, download, size, sha256,
  license, license_url, attribution, counts, descriptions {de, en}). Sources tab → "Add a source": a card per offer
  (Install / "Update to <version>" / Installed; offline: a message and "Try again"); the card of an installed
  official package offers the update too. Downloads go through `OfficialPacks.download` (sha256 checked).
- **Package files**: "Install from file …" (validated, an error says what is wrong; replacing an installed source
  of the same id asks first; a package never replaces a source that is not a package).

On the first install of an SRD package the enabled SRD sources of the same system in another language are switched
off (not deleted; result `switched_off`, the view tells how to switch them on again) – otherwise every entry
would appear twice.

**Distances**: a manifest with `"distance_unit": "m"` (the German package) has metres in its texts; `get_entry`
converts body, facts, traits / actions / effects, type line, languages, senses / speed texts, weapon properties to
the campaign's unit (`CompUnits`: 1.5 m = 5 ft, nearest 5 ft, `CampaignUnits.text(cid, cells, "<n> ft", "sheet")`;
"9 m", "neun Metern", "Reichweite 6/18", "das 1,5-Fache … in Metern"; kilometres stay). Anything that is stored
(library creatures, `EnemyDB.creature_doc`) is built with `cid = CompUnits.NO_CAMPAIGN` (plain feet). Texts from
`get_entry` are converted already – never run them through `CompUnits.convert_distances` again.

**Attribution** (CC BY) travels with a package's content: the offer card and the installed source card show the full
attribution (links clickable, text selectable); the detail pane has its own line for package + licence (never cut
off) with the attribution below it (full text in the tooltip); "Copy" (Markdown) ends with it; the link window /
wiki card (`AppLinks.resolve`) and Play's text stat block (`PlayPanel.stat_block_md`) append
`Render.attribution_md` / `attribution_bb` (from `entry.attr`); the stat block widgets (`StatBlockD` / `StatBlockG`)
show it in their footer; `to_creature` notes and `add_to_library` (item `source.attribution` / `license`) carry it;
the encounter generator's copied text ends with `Compendium.credits_for(ids)`; Settings → About lists one paragraph
per installed package (`Compendium.about_text()`, refreshed on `Compendium.changed`).

**Stat blocks** (monsters): `StatBlockD` (compendium/statblock_d.gd, layout D: header, four tiles, ability column,
details, sections with recharge chips, footer) in the compendium detail pane (`show_name: false`), for own enemies too
(`StatBlockD.from_creature(doc)`); `StatBlockG` (statblock_g.gd, narrow
card with roll buttons) in Play (`PlayPanel.show_creature` / `stat_card`: initiative "Stat block", token menu).
Both take `opts.linkify = TermLinker.linker({place, self_id, system})`; their `text_labels()` get hover cards
(`TermLinker.attach_all`). Other entry types: the detail text goes through `TermLinker.linkify_bbcode` (never the
entry itself); a click on a term opens its entry here.

```gdscript
func validate_package(data: Variant) -> String                      # "" or an English error (PACKAGE_ERRORS)
func install_package(path: String, origin: String = "file", data: Variant = null) -> Dictionary   # (await) {ok, id, name, error, replaced, switched_off}
func official_packages() -> Array[Dictionary]     # (await) index entries + {installed, update, own}; [] offline
func install_official_package(entry: Dictionary) -> Dictionary      # (await) download (sha256) + install_package
func mark_package_offer(o: Dictionary) -> void
func about_text() -> String                       # Settings → About paragraphs of the installed packages

class_name CompUnits                              # compendium/comp_units.gd
static func applies(source: Dictionary) -> bool  # manifest distance_unit is metres
static func current_campaign() -> String
static func convert_distances(text: String, cid: String = "") -> String     # "" = current campaign, NO_CAMPAIGN = feet
static func convert_entry(entry: Dictionary, cid: String = "") -> Dictionary
```

`OfficialPacks.fetch_override` (+ `reset()`) is the test seam for the index and the downloads
(`tests/comp_packaged_source_test.gd`).

## Licensing

Every entry carries `license`; `attributions()` lists the notices of the sources in use; OGL sources need
`acknowledge_license(id)` before sync. Keep the attribution with anything you export
(`add_to_library` does this through `item.source`).


## Pictures, conditions and own entries (assignments live here, not in the Library)

The Library holds picture files, sounds, assets and textures. Which entry shows which picture is an assignment and
belongs to the Compendium.

| File | What |
|---|---|
| `comp_art.gd` | `CompArt` (static): pictures of entries. Global `<workspace>/compendium/art.json`, per world `world.settings.comp_art`; records by entry id and by name key (`<type>|<english name>`); lookup world ids → world names → global ids → global names; monsters hold `portrait_asset` / `token_asset` / `token_crop` (the Monster area and placed tokens read them through `EnemyDB`), every other type `asset_id` |
| `comp_art_bar.gd` | `CompArtBar`: the pictures of an entry, left of it (narrow pane: above its text). A picture takes the shape of its file, round corners, no frame; click enlarges; change, remove, origin and "Reset to global" under the pointer; fields without a picture are "Add …" buttons (`add_row`); "only this entry / every entry of the name" |
| `comp_art_bulk.gd` | `CompArtBulk`: pictures from a folder matched by file name, with a check list; imports in the background with progress and Cancel (`run()`) |
| `comp_conditions.gd` | `CompConditions`: joins condition entries of the sources with the condition catalogue; pseudo rows `cond:<key>` for own conditions and rule conditions no source describes |
| `comp_own_editor.gd` | `CompOwnEditor`: the form of an own entry |

* **World switch** (toolbar, "Global / World: …"): the target of picture assignments and condition settings. A world
  overrides the global set; "Reset to global" drops its override. Lookups without a world argument use
  `Conditions.active_world` (Play and the editors set it).
* **Conditions**: the type "Conditions" lists the sources' entries, own conditions (marked "Own") and rule conditions
  without a source entry. Its Compendium picture sits in the picture row at the top like every entry's (kept in the
  condition catalogue, `Conditions.picture_of`). Below the rules text, "Effect on tokens" embeds the `ConditionsPanel`:
  the picture on the token in one place (over / aura below / symbol at the edge, size, opacity), who sees it and
  "counts as". "+ Own entry" there makes an own condition. The folder button matches conditions too and sets
  their Compendium picture.
* **Own entries** (`Compendium.own_save / own_delete / own_entry / is_own`, source id `Compendium.OWN`): stored in
  `<workspace>/compendium/own/entries.json`, types `Compendium.OWN_TYPES`, same `data` keys as the sources' entries, so
  search, quick filters, renderers, links and the character sheet treat them like any entry. The source filter "Own
  entries" lists them (and own conditions). Own enemies (library creatures) show in the Monster area as well (`CompEnemies`).
* **Where pictures show**: the entry and its list row, hover cards and info windows (`TermLinker.entry_picture`), the
  character sheet's equipment and spell rows (`SheetGearUI.entry_thumb`), and "Show on TV" on the entry while a scene
  runs (a handout; never by itself).
* **Assigning**: a click on a picture well (Library picker; `AnimThumb.well_button`, no separate choose button), a
  picture file dropped on the window (`handle_files_dropped`, for a condition its Compendium picture),
  the folder button in the toolbar (`CompArtBulk`), the filter "With picture / Without picture".
* **Packages**: area `comp_art` (`packages/pkg_comp_art.gd`); the import target (global or a world) is the one of
  the condition sets. An assignment by id whose entry the recipient lacks is stored for the name.
