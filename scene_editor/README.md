# scene_editor — data model, rules, flow engine, migration, view, tools, play side

The scene editor sets up ONE scene on top of a map. The map lies underneath as a fixed base; the scene adds its own
figures, assets, areas, note pins, start points and triggers and may change the map's items only as STATES. This folder
is module `scene_editor` (`I18n.MODULES`, German catalog `i18n_de.gd`; English source strings everywhere, run
`python3 tools/i18n_scan.py scene_editor`). The view and its tools (§7a–§7d) build on the pure pieces of §1–§6; Play runs
the same triggers (§9).

Reading order for a newcomer: §1 (where data lives) → §2 (what a scene may change) → §7a (the view and its save path)
→ the tool you work on (§7b–§7d) → §3/§4 (triggers) → §9 (play).

## 1. Where scene data lives

| What | Where | Notes |
|---|---|---|
| tokens (enemies, NPCs, party marker), scene objects / lights / sound sources, areas (regions), note pins | the scene overlay `<scene dir>/map_overlay.json`, `levels.<lid>.add.{tokens,objects,lights,sounds,regions,notes}` | the overlay format (MapOverlay, map/map_overlay.gd) is unchanged |
| states of map items (doors, lights, sound sources, regions revealed, roofs hidden, object switches) | the overlay's `levels.<lid>.change` — only the state fields | see SceneRules |
| darkness / time of day at the start | overlay `sections.<lid>.environment` | |
| fog settings / fog at the start | overlay `shared.fog`, `prep_fog[.<lid>].png` | |
| groups, start points, party order, triggers, combat music, music autostart, placed NPCs | `scene.json` (Model.scene) | new keys with defaults, so old scenes load unchanged (Model.fill) |
| encounter (enemy entries), scene playlist, ambience layers, handouts | `scene.json` (existing keys) | the scene page edits them too — see "Record keys" in §7a |

**The states-only rule in one sentence:** the overlay may hold the scene's OWN items (`add`), the STATE fields of map
items (`change`), the start environment and the fog — never a moved / reshaped / removed map item, never walls, terrain,
paths, roofs as geometry, never the grid. **Room areas are map content:** an area made by the room / building tools
(its `group` is shared with walls of the same level) belongs to the map; a scene only changes whether it is revealed at
the start (F1, §6). Only FREE areas are the scene's own.

### scene.json keys (core/models.gd `Model.scene`)
```
groups:          [Model.scene_group()]  {id, name, kind: enemies|npcs|other, visible, init_together, combat_on_appear, collapsed}
start_points:    [Model.start_point()]  {id, level ("" = first level), pos [x, y]}   order = ★ number
party_order:     [character id]          which player character stands on which star (the rest follow)
triggers:        [SceneFlow.new_trigger()]
combat_music:    ""                      library sound id; the music switches to it when combat starts
music_autostart: false                   start the playlist when the scene starts
weather:         {}                      weather at the start (WeatherStart.clean); {} = automatic
npc_ids:         []                      NPCs placed in this scene (written on save; WikiText.mentions)
```
`Model.encounter_entry` has `group_id`. Scene tokens may carry OPTIONAL keys (no defaults, so map files never change):
`group_id`, `npc_id`, `entry_id` (link to `scene.encounter`), `hp_roll`, `attitude` ("" = as in the wiki), `behavior`,
`player_name`, `unknown` ("?" token). Regions may carry an optional `color`.

## 2. The states-only rule — `SceneRules` (scene_rules.gd, pure, static)

```
STATE_FIELDS := {wall: [door_state], light: [enabled, anim_off], sound: [enabled], region: [revealed],
                 roof: [hidden], object: [switches]}
ADD_KINDS    := [tokens, objects, lights, sounds, regions, notes]
SECTIONS     := [environment]      SHARED := [fog]
```
- `filter_overlay(ov) -> {overlay, dropped: {change, remove, order, add, sections, shared, rasters, total}}` — drops field
  changes of map items outside their state fields (a `null` patch of a state field = "back to the map's value" stays),
  removals of map items, `order` hints, adds of other kinds, sections other than `environment`, shared other than
  `fog` and `rasters` (painted terrain / cave masks). `version`, `base_id`, `base_sig`, `prep_fog` and `setup_from` (the
  migration's marker, §6) stay. A NEW dictionary.
- `allowed(base, edited, opts) -> {doc, overlay, dropped}` — diff + filter + apply: what the scene shows after saving.
  The scene editor's write path uses it (P3) so the editor shows exactly what was saved.
- `is_clean(ov)`, `state_fields(kind)`, `is_state_field(kind, field)`, `can_add(key_or_kind)`,
  `can_edit(kind, origin, field)`, `can_move(kind, origin)`, `can_delete(kind, origin)` — `origin` is
  `MapOverlay.origin` / `EdScene.origin`: "scene" (the scene's own item), "map" / "changed" (an item of the map file).

Applied in: the scene editor's save path (P3), Play's "Keep in this scene" (`PlaySceneKeep`, see §5) and the migration.

## 3. The flow — `SceneFlow` (scene_flow.gd, pure, static)

A trigger is a "when → then" card:
```
{id, name, enabled, mode: auto|confirm|manual, once, when: [condition], then: [effect]}
conditions (alternatives — any one fires):
  {type: enter_area, area_id, who: pc|any}  {type: round, round}  {type: manual}  {type: combat_end}
  {type: combat_start}  {type: time, phase: dawn|day|dusk|night}  {type: scene_start}
effects (in order):
  {type: read_aloud, text}  {type: handout, handout_id}  {type: music, sound_id}
  {type: sound, sound_id (library) | map_sound_id (a sound source of the map)}  {type: light, light_id, on}
  {type: door, door_id, state: 0 closed|1 open|2 locked}
  {type: trap, save, dc, damage, damage_type, half, detect_skill, detect_dc}
  {type: group_appears, group_id}  {type: start_combat}  {type: reveal_area, area_id}  {type: gm_note, text}
  {type: weather, kind (WeatherKinds), way: now|slow|front, only_scene}   only_scene false = the campaign calendar changes too
```
Model: `new_trigger(name, when_type)` (enter_area → mode confirm, manual → manual, else auto; once = true),
`new_condition(type)`, `new_effect(type)` (trap: DEX DC 12, 2d6 bludgeoning, half, Perception DC 14),
`normalize(t)` / `normalize_all(list)` (fills keys of loaded triggers, drops junk), `find`, `areas_with_triggers`
(lightning badges), `triggers_of_area`, `remap_refs(list, {old: new})` (copies with new handout / group ids),
`drop_refs(list, key, {id: true})` (something was deleted: the conditions / effects pointing at it go, a trigger left
without conditions or without effects goes as a whole — used when an area or a group is removed), `is_dice`.

Words (English sources, German in `i18n_de.gd`): `describe_condition(c, names)`, `describe_when(t, names)` ("By hand or
round 3 reached" / „Von Hand oder Runde 3 erreicht“; a condition after "or" goes through `mid_sentence(text)`: English
lower-cases it, German only articles and „Von“ — „Kampfende oder eine Spielfigur betritt …“), `describe_effect(fx, names) -> {label, sub, icon, detect}` („Falle:
GES-Rettungswurf SG 12“ / „2W6 Wucht bei Misserfolg · halber Schaden bei Erfolg“ / „Entdecken: Weisheit (Wahrnehmung) SG
14“), `describe_then`, `describe_who`, `describe_event`, `mode_label`, `mode_help`, `save_label`, `skill_label`,
`damage_label`, `dice_label`, `door_state_label`, `phase_label`. `names_from(scene, doc)` collects
`{areas, groups, lights, doors, map_sounds, handouts, sounds}` (every level of the composed map; library sound names when
the Library is there). Label tables: `MODE_LABELS`, `MODE_HELP`, `WHEN_LABELS` (+ `QUICK_WHEN` = the "+ Trigger" chips),
`THEN_LABELS`, `WHEN_ICONS`, `THEN_ICONS`, `PHASE_*`, `SAVE_LABELS`, `DETECT_SKILLS`, `DAMAGE_LABELS`, `DOOR_STATES`.

`validate(t, names) -> [problem]` — translated sentences; a names group that is present is checked for ids that are
gone; `names = {}` checks only that something is chosen.

Areas: `areas_at(doc, level, pos)`, `areas_entered(doc, level, from, to)`, `polygon_of(region)`.

Matching: `matches(triggers, event, fired, never) -> [trigger]` (the spec's `match` — a GDScript keyword). Events:
```
{type: enter_area, area_id, token: {kind, name, …}}   who "pc" counts kind pc and the party marker
{type: round, round, from?}     with `from`: fires when the counter passes the round (jumps too); without: round == N
{type: combat_start} {type: combat_end} {type: time, phase} {type: scene_start}
{type: manual, trigger_id}      runs exactly that trigger, whatever its conditions and mode
```
A trigger never matches when it is disabled, in `never`, or `once` and already fired (`fired = {id: count}`).

## 4. Running triggers — `SceneFlowRunner` (scene_flow_runner.gd, RefCounted)

`SceneFlowRunner.new(host, scene.triggers, state.flow)`; `handle(event) -> [{trigger_id, status, effects?}]`
(status `ran` | `asked` | `pending` | `due`), `run_trigger(t, token, force) -> [{type, ok}]`,
`answer(trigger_id, "yes"|"later"|"never")`, `manual_triggers()` (triggers with a button), `export_state() -> {fired,
never}` (state.json `flow`), `load_state(d)`, `reset()`, `busy()` (effects running: a new event waits). Signals `trigger_ran(trigger, results)`,
`confirm_requested(trigger, token)`, `state_changed`.

Modes: **auto** runs at once; **confirm** calls the host's `flow_confirm(trigger, token, on_yes, on_later, on_never)` —
one open question per trigger; later = ask again at the next matching event; never = silenced for this scene;
**manual** — its other conditions only mark it `due` (host `flow_due(trigger, token)` highlights the button); the button
sends `{type: manual, trigger_id}`, which always runs at once. An event raised by an effect (start_combat → combat_start)
is queued and handled right after the current trigger's effects.

Host methods (duck-typed; a missing one = that effect is skipped, `ok: false`): `flow_read_aloud(text, trigger)`,
`flow_handout(id)`, `flow_music(id)`, `flow_sound(id)`, `flow_map_sound(id)` (optional, else `flow_sound`),
`flow_light(id, on)`, `flow_door(id, state)`, `flow_trap(fx, trigger, token)`, `flow_group_appears(group_id)`,
`flow_start_combat(trigger)`, `flow_reveal_area(id)`, `flow_gm_note(text)`, `flow_weather(kind, way, only_scene)`, `flow_confirm(…)`, `flow_due(…)`.
Play (P7) and the editor's dry run / test figure (P6) implement hosts.

## 5. Play's "Keep in this scene" (play/play_scene_keep.gd)

Keep writes the scene's START SETUP under the rule: placed pictures and tokens made from pictures become the scene's
own objects / tokens; D2 overrides and squad / attachment links are kept for the scene's OWN items only
(`split_runtime(rt, scene_item_ids(overlay))`). Overrides of map items, sub-layer switches, layer locks and the grid
switches stay play state (`summary().stays`, the question says so; "Reset scene" drops them). The written overlay goes
through `SceneRules.filter_overlay` — except an overlay from before the scene editor that the start migration has not
cleaned (never after the migration ran): Keep adds play changes, it does not throw old scene work away. A kept picture
never creates a sub-layer (`prepared(doc, rt, false)`).

## 6. Migration — `SceneMigration` (scene_migration.gd)

Run once per workspace at app start: `StartChecks.migrate_data()` (main.gd, right after WikiMigrate; again after a
workspace switch; not in headless runs) → `SceneMigration.run_once()` (setting `scene_migration_v1` = {workspace folder:
time}). Synchronous. The library index loads on a worker thread, so at that moment no map can be resolved yet:
`run_once()` then connects once to `Library.loaded` and runs when the index is there (scenes opened before that are
handled by the on-open path below). The workspace counts as done only when every overlay's map could be resolved
(`unresolved == 0`); an unreadable library collection makes the next start try again.

`run() -> {maps, scenes, overlays, start_points, skipped, unresolved, backup}`:
- (a) per map FILE with tokens / regions that ≥ 1 scene uses (`migrate_map(map_id, extra_scenes, bk)`): every scene
  using it — and every overlay a scene parked for it (`map_overlays/<map id>/`) — gets the COMPOSED tokens / regions of
  every level (its own moves, removals and additions respected) as `add.tokens` / `add.regions`, its `change` /
  `remove` / `order` of tokens and regions are cleared; a scene without start points gets ★1 at its party marker
  (`kind: marker`); then the map file loses its tokens / regions (ids preserved: state.json `map_token_ids` and token
  states stay valid) and the overlays' `base_sig` is updated. A scene folder holding another map's overlay is parked
  first (as the editor does). Map files no scene uses keep everything (the map editor shows a hint and offers "Create a
  scene from this map").
- (b) every overlay of every scene (also parked ones) through `SceneRules.filter_overlay`; an overlay left empty
  removes its file. Left as they are (`skipped`): an overlay whose map is no library map (deleted, or in an unreadable
  collection — those count as `unresolved`), and an overlay of a map NO scene uses now that still holds tokens / free
  areas (typically parked in `map_overlays/<map id>/`): its token / area changes and removals are needed when the scene
  goes back to that map — `migrate_map` composes with them then and filters the overlay at that moment.
- Marker `setup_from` (`SETUP_KEY`) = {map, tokens: [ids], regions: [ids]}: written into every overlay `migrate_map`
  fills, kept by `SceneRules.filter_overlay` and by the scene editor's save (`SeSceneState.current()`). A second pass over
  the same map (the map file restored from the backup, a run cut short between the overlay saves and the map file save)
  composes WITHOUT the marked base items, so a token / area the scene had removed does not come back.
- Backup first: `<ws>/backups/scene-editor-<YYYYMMDD-HHMM>/` mirrors the workspace paths of every map file, overlay
  and scene.json it changes (made lazily — no change, no folder). Raster PNGs of dropped `rasters` stay in the scene
  folder (unused).

`adopt_map_for_new_scene(scene) -> {tokens, regions, scenes, start_points, backup}` — a scene created from (or switched to)
a map file that still has tokens / areas: they become the start setup of that scene (the record may be unsaved; ★1 is
added to it) and of every other scene using the map. `map_has_setup(doc)` tells whether a map file still has tokens /
regions (the map editor's hint).

**Room areas are map content (package F1).** An area (region) whose non-empty `group` is shared with at least one wall of
the SAME level was made by the room / building tools (`EdRooms`): it belongs to the map like its walls, a scene changes
only its `revealed` state. `SceneRules.room_groups(level_data)`, `is_room_region(region, groups)`,
`free_regions(level_data)`, `scene_content(level_data) -> {tokens, regions}`, `scene_content_count(doc)` tell them apart.
`migrate_map` moves only tokens and FREE areas (a scene's `change` of a room area stays — SceneRules keeps its state),
`map_has_setup` and the map editor's hint (`EdScenes.leftovers`) count only those.

**On open / load (F1).** `SceneMigration.on_open(scene)` — called by `SceneEditorView.open_scene` and
`Play._load_scene` — runs `ensure_scene(scene)` when the scene's map FILE still holds scene content (cheap check
`scene_needs_migration`: one doc read): the per-map migration (backup first), an open map editor of that map saves
before and reloads after, a start point from a party marker lands in the given record, one toast. Headless runs skip it
unless `SceneMigration.on_open_headless = true` (like the start migration). Adventure packages (`PkgWorld`) carry a
scene's overlay (SceneRules-clean; tokens follow the imported encounter entries, monsters and NPCs), its groups, start
points, triggers (handout / encounter refs remapped), combat music, npc_ids, note pins (the pinned notes come along;
pins follow the imported notes) and the party order (P8: each id follows its imported character, ids of characters
this workspace has stay, unknown ids and duplicates are dropped — characters are not added to the package by
themselves); `PkgWorld.finish` migrates imported
maps that still hold scene content. `CampaignOps._clone_scene` gives groups, start points and triggers new ids and
remaps every reference (encounter `group_id`, `SceneFlow.remap_refs`, the copied overlays' token `entry_id` /
`group_id`). The map editor never makes tokens (`MapEditorView.allows_tokens()` is false there): token pictures become
pictures on the Characters layer, creatures are refused with a pointer to the scene editor.

## 7. "Appears in" for NPC pages

`WikiText.mentions(page)` lists a scene when its `npc_ids` holds the page's NPC; the entry has `placed: true` so the
page can offer a jump into the scene editor (`App.navigate("scene_editor", {scene_id})`).

## 7a. The view — `SceneEditorView` (scene_editor_view.gd, package P3)

`SceneEditorView extends MapEditorView`, view id `scene_editor` (hidden route in `Views.ROUTES`, `nav` = campaigns).
`App.navigate("scene_editor", {scene_id})` opens a scene; `{}` keeps the open one or shows the start screen (`SeStart`:
recent scenes of the active campaign). `App.navigate("map_editor", {scene_id})` is redirected here — the map editor edits
map files only (`MapEditorView.scene_shell()` is false there; the EdScene plumbing stays in the base class because this
view inherits it and SceneMapOps / Play / lib_align_update find editors as `MapEditorView`).

- Shell: top bar (back to the scene page, "Scene editor", campaign › session › scene, map chip + "Edit the map ↗",
  undo / redo, "Test run" = `test_run_button` (a toggle: package P6, §7d), "Start in play ▶"), flat EdRail
  (`SCENE_TOOLS` / `SCENE_GROUPS`, text footer "The map is fixed …"),
  quick bar (`scene_qb_*`), dockable properties (`SePanel`) and Assets, status bar (`StatusBar`: save state · hint from
  `tool.chip()`, its list also has `tool.hint()` · figures and areas · cell · zoom).
  More panels in the Layout menu, hidden at first: **Scene** (`SeScenePanel`: description = record key `description`, notes of
  the scene), **Handouts** (`SeHandoutsPanel`: the record's `handouts`; showing happens in Play), Wiki, Generators.
  The [editor workspace](../editor/README.md#editor-workspace) saves scene layouts separately from map layouts.
- Tools: `scene_editor/tools/tool_<id>.gd` (select, lineup, enemy, npc, start, asset, flow, area, states, fog, music,
  weather, note, testfig). `SeTool` (se_tool.gd) is their base: `panel_info()`, `panel_head()`, `chip()`, `panel_follows_doc()`,
  helpers `section / card / row / note / items_of / scene_items_of / show_item`. Select = the map editor's select tool +
  `SeProps` (props/: npc, enemy, pc, state card, scene asset, area, note pin, several).
- Rules on every edit path: map items are locked (`is_locked`), structural kinds are not pickable (`pickable_kinds`),
  `edit()` keeps only state fields of map items, `add_items()` only ADD_KINDS, `remove_items()` never map items,
  `edit_section()` only environment / fog, duplicate / reorder / lock / layer only the scene's own items, map items get
  only their state actions (`STATE_ACTIONS`). `set_item_state(kind, id, field, value)` / `reset_item_state(kind, id)`.
- Save path: `SeSceneState.current()` = the overlay of `doc_to_save()` (the document; during the test run its snapshot)
  → items with the id prefix `TRANSIENT_PREFIX` (test figure, test run figures) removed → `SceneRules.filter_overlay`
  (+ the migration's `setup_from` marker carried over). Autosave / ⌘S / hiding / quitting / freeing / workspace switch
  all write through it.
- Record keys (`RECORD_KEYS`: groups, start_points, party_order, triggers, combat_music, music_autostart, weather, npc_ids,
  encounter, playlist, ambience, handouts, room_light, description) are a working copy (`record()`, `record_value(k)`): change them only with
  `edit_record(action, fn, merge_key)` / `edit_record_quiet` / `set_record_value(...)` or, for a figure operation that
  also changes tokens, `record_after_step(action, v0, fn)` (joins the document step). They share the map edits'
  history; signal `record_changed`. A record undo step stores ONLY the keys it changed (before / after per key), so undo
  / redo never touch a key that another part of the app changed meanwhile. Other writers (the scene page's encounter /
  handouts tabs, Play's mixer for ambience …): `Campaigns.changed("scene", id)` → `_merge_external_record()` takes a new
  value for every key the editor has NOT changed since its last save; `_write_record()` merges once more before writing
  and then writes only the keys the editor changed ("editor wins" only for a key it changed itself). `npc_ids` is
  recomputed from the placed tokens on every save.
- Reopen: when the scene's map file changed since it was opened (map editor, "Edit the map ↗") or the scene got another
  map, `open()` opens it again — the undo history starts afresh (the base changed) and a toast says so.
- Panel width: `PANEL_W` (368) is the default; every panel must also lay out at `PANEL_MIN_W` (300 = the right panel of
  the smallest window, 1099 × 680). `rebuild_options()` runs `SeTool.fit_narrow(panel.body)` (long OptionButtons clip,
  switches and long buttons on a row of their own wrap); prefer label-above-control and one control per form row in new
  panels. The width tests (scene_figures J, scene_flow_ui H, scene_editor G, scene_testfig / scene_dryrun) check 300.
- Snapping: the quick bar's Snap; ⇧ while dragging (figures, start points, the test figure) and ⌥ while placing skip
  it for that gesture (⇧ + click while placing enemies means "all in a row").
- Entry points: scene page ("Set up scene" in the header and the Map tab), map editor ("Scenes with this map ▾", "+ New
  scene with this map", rail footer), Play's scene menu ("Edit scene": play runs on, `Play.set_tv_hold("scene_edit")`
  while the running scene is shown here), NPC wiki pages ("Mentioned in": film button on scenes that place the NPC).

## 7b. Figures — line-up, enemies, NPC, start points (package P4)

- `SceneFigures` (scene_figures.gd, pure static): token factories `enemy_token(ref, opts)`, `unknown_token(name, opts)`
  ("?" figure), `npc_token(npc, opts)`; names numbered on (`next_names`); where several stand: `FigureSpots` (map/); the encounter sync
  (`entry_for / ensure_entry / detach / fit_counts / placed_counts / not_placed`); groups (`group / add_group /
  appear_triggers`); the challenge (`challenge(entries, cid)` = EncounterMath.rate + bar fraction / tone / texts,
  `group_entries` counts NPCs in an enemy group by their stat block); people (`party(cid, order)`, `world_npcs(cid)`,
  `scene_place(scene)`, `order_npcs(npcs, place, text)`).
- `SeFigureOps` (se_figure_ops.gd, `ed.figures`): every figure operation is ONE undo step for tokens AND the scene
  record (`SceneEditorView.record_after_step(action, v0, fn)` merges the record change into the document step):
  `place_enemies / place_unknown / place_saved_group / place_entry / place_npc`, `set_group`, `set_type`, groups
  (add, rename, remove, visible at the start, flags), start points (add, move, reorder, remove), `move_party`.
- Encounter sync: placed enemies carry `entry_id`; one entry per (group, type); placing raises the count to the placed
  tokens; removing a figure (also ⌫ / cut) lowers it (an entry at 0 goes); moving a figure to another group or giving it
  another type relinks it; copies (⌘D / paste) are counted — a pasted figure whose entry is gone (cut + paste) or
  unknown (copied from another scene) gets this scene's (group, type) entry again in the same undo step, an unknown
  group becomes "no group" (shown at the start) (`SceneEditorView._relink_figures`); "Not placed yet" = count > placed
  tokens. An NPC stands at most once per scene (placing again moves it, copies are refused).
- Groups: "visible at the start", "Remove group" and moving figures work on the figures of EVERY level
  (`SeFigureOps._touch_all`: the shown level per item, other levels through one "levels" snapshot of the same step).
  Moving figures into a group takes over its visibility (visible group → shown, hidden group → hidden); choosing a
  group as the Enemies tool's target sets its "Hidden until a trigger" to the group's. Removing a group also removes the
  "Group … appears" effects (`SceneFlow.drop_refs`, same undo step).
- The Enemies tool's "n left" is derived from the document (figures placed since arming that still stand), so undo /
  redo keep it right. XP numbers use the language's thousands separator; counts say "1 figure" / "n figures"
  (`SceneFigures.figures_text`).
- Tools: `SeFigureTool` (se_figure_tool.gd: click / double click / drag figures, ghosts, rings) under Line-up, Enemies
  (tabs "Bestiary" = `EnemyFinder`, "Groups" = `EnemyGroups`, "In the scene"; below them, always in sight, `EnemyPickCard`: how
  many, group, hit points, hidden, "Place") and NPC; `SeEnemyPanel` is the bestiary as a wide panel of its own. A click on the map
  places all that are set, ⇧ click one. While figures are dragged, `SeMapDrop` shows them in their real size on their cells; Start points draws ★n via `SeFigureCanvas`
  (se_figure_canvas.gd: also the map drops of dmc_enemy / library creatures / dmc_npc / not placed figures).
  `SePanel.set_footer(c)`: the Enemies tool's "what a click places" box.
- Pictures (token art, package A3, `people/token_art.gd` `TokenArt`): every factory gives the figure its source's art
  (type / NPC / character: token picture, else a round crop of the portrait = `asset_id` + `art_crop`; an NPC without
  pictures takes its stat block type's art). The props' "Picture" row (virtual path `__art`, `SePropsBase.picture_rows`)
  sets a picture of the figure's own (`art_own: true`): "Set type", art changes of its source and re-resolving leave it
  alone; "Use the type's / NPC's / character's picture" clears it. Figures without `art_own` follow their source live
  (`TokenArt.hub().source_changed` → `SceneEditorView.refresh_token_art`, marks the scene dirty, no undo step, never
  during the test run) and when the scene is opened (in memory, saved with the next save). Play does the same for its
  running scene (`Play.refresh_token_art`, on load and live). No data loss: re-resolving replaces only an empty picture
  or the one TokenArt set (`art_src`); any other picture (an old hand-picked one, a remapped one) gets `art_own` and stays
  (`TokenArt.is_own_picture` / `claim_own`; "Set type" claims it first too).
- Conditions: while the scene editor (or the map editor) is shown with a scene, condition lookups use the world of the
  scene's campaign (`MapEditorView.conditions_world()` → `ConditionStore.set_active_world`), so world-only conditions
  and world overrides show on its figures; a map file of its own uses the global catalogue. Hiding / closing gives
  Play's world back.

## 7c. Flow & dressing — flow, areas, doors & lights, fog, music, assets, note pins (package P5)

- Flow (A, tools/tool_flow.gd): "Start of the scene" (line-up, changed states, revealed areas, mood), the triggers as
  cards (`SeFlowCard`, se_flow_card.gd: number + name, mode chip, "Only once", WHEN / THEN lines, "→ group appears" link
  into the line-up; the selected card opens its editor: name, conditions = alternatives with pickers, effects in order
  with pickers, mode, once, active, problems from `SceneFlow.validate`, test run (P6: `ed.test_trigger(id)`), duplicate,
  move, delete), "+ Trigger" quick chips (`SceneFlow.QUICK_WHEN`), the areas (with "Trigger n" / "+ Trigger", draw) and
  the mood (listen buttons). Every change is one undo step through `SeFlowEdit` (se_flow_edit.gd, `tool.ops`); text typed
  into the panel uses `SceneEditorView.edit_record_quiet` (one merged step, the field keeps its focus). Pickers: areas of
  the scene AND the map's rooms (every level), groups, lights, doors, the map's sound sources, the scene's handouts (+ a
  new text handout = a campaign note of type handout, `record.handouts` — `handouts` is a RECORD_KEY now), library sounds
  (music first). Map (`SeFlowCanvas`, se_flow_canvas.gd): lightning badges on areas that fire triggers, the selected
  trigger's areas highlighted, rings around the lights / doors / sound sources / group figures it switches; a click on a
  badge opens its trigger, a click into an area selects it, a double click into an area without triggers adds one, ⌫
  deletes the selected trigger, Esc clears.
- Area (R, tools/tool_area.gd, on the map editor's region tool): rectangle / polygon / circle / edit, colour of new areas
  (`region.color`), "give it a trigger?" after drawing, the selected area (name, colour, revealed at the start, its
  triggers, delete) and the list. The map's rooms only change "revealed" (never reshaped / renamed / deleted).
  "Revealed at the start" = the area's `revealed` start state AND the scene's start fog over it (the fog tool's
  `reveal_area`) — ONE undo step (the fog snapshot before joins the state step; redo stamps the area again). Deleting an
  area removes the trigger conditions / effects that point at it (`SceneFlow.drop_refs`, same undo step as the area).
- Doors & lights (T, tools/tool_states.gd): clicks toggle START states of MAP items only (door closed → open → locked,
  light / sound on ↔ off, object switches, roofs in the list), right click = their state menu; "Changed in this scene"
  with "Like in the map" (one / all = one step), every stateful map item with its state control, time of day at the start
  (presets, darkness, global light, "Like in the map" = `EdScene.restore_section("environment")`).
- Fog at the start (F, tools/tool_fog.gd, on the map editor's fog tool): brush / rectangle / polygon reveal or hide,
  every area of the level revealed at the start (state + fog), reveal / hide all (the areas' flags as ONE undo step),
  the scene's fog settings. Written as the scene's prep fog (`<scene dir>/prep_fog[.<level>].png`) by the save path.
- Music & sound (M, tools/tool_music.gd): scene music (`playlist`, `music_autostart`), ambience layers (`ambience`:
  on at the start, volume), combat music (`combat_music`), the scene's sound sources ("Place a sound source" → Assets)
  and the map's sound sources on / off at the start (map click or segmented control = their `enabled` state). All of it
  in scene.json; the map's own background sounds (`map_sounds`) stay in the map editor.
- Weather (W, tools/tool_weather.gd): `scene.weather` = {source: calendar|scene|off, kind, and what is fixed: power, wind, direction,
  hour, temperature, pack, wetness, cloud, and mists, closed (shut openings)}, {} = automatic. Mist and openings are marks on the
  map (drag / right click, click), shown with the calendar or an own kind; ids of openings as in Play (`WeatherMask.places`). Play reads it at the first start and after "Reset scene"; a scene that was
  played goes on as it was. The panel says what the start does (calendar, open sky of the party's level, zones of the map). It
  is not drawn in the editor. The panel does not follow the document, so a slider survives its own drag.
- Assets (O, tools/tool_asset.gd): the asset library (objects / composites, light presets,
  sounds; search), "Set a light" / "Set a sound source", the armed template (rotation / size / GM only, light or sound
  form), the scene's assets. Placed items are the scene's own (overlay `add.objects / lights / sounds`), fully editable
  with Select. Library items dropped on the map: `SceneEditorView.place_assets` (pictures → scene objects, the layer
  wheel's "Map" becomes Props, light presets / sounds → scene lights / sound sources, creatures → enemy figures).
  Select on a scene light / sound source without a trigger offers "+ Trigger in the flow" (a "By hand" trigger whose
  effect switches it, opened in the flow). A composite object's own lights / sounds are not changed per scene: the panel
  offers "Open in the asset editor ↗".
- Note pin (K, tools/tool_note.gd): the map editor's pin tool for the scene's pins + their list; the map's pins are shown
  read-only.

## 7d. Test figure & test run (package P6)

Nothing of either is ever saved, an undo step, selected or a dirty flag:
- **Test figure (X, tools/tool_testfig.gd)**: a transient pc token (`TRANSIENT_PREFIX`) put into the shown level with the
  view's own API (`view.add_token / move_token / remove_token`). Click = put it there, drag = move (live), arrows = one
  cell, ⌥ = no snapping. While the tool is active `SeFogGuard` (se_fog_guard.gd) switches the VIEW's fog to vision
  (`fog.apply_settings`, the document's fog settings stay) and remembers the explored fog per visited level; leaving
  (other tool, Esc, other scene, `load_doc`) removes the figure from every level, restores the explored fog and the fog
  settings, ends a player view the tool started and stops listening. Panel: vision range, darkvision, carried light
  (none / torch / lantern / candle / custom bright + dim), size, player view, listen here; "From its place": light level
  (`SeSight.light_at`: bright / dim / dark from the environment + the MapLight nodes that reach it past walls), figures
  in its sight (`view.vision.polygons_of`), sounds it hears (`MapSound.gain_for`, muffled through walls), areas it stands
  in; "Triggers here" (enter_area triggers of those areas) with "Try it" → `SceneEditorView.test_trigger(id, token)`
  (the run names its own copy of the figure, id `SeDryRun.FIG_PREFIX + "test"`).
  Pure helpers: `SeSight` (se_sight.gd).
- **Test run** (top bar "Test run", flow "Test in the test run", test figure "Try it"; tool `testrun` without rail row,
  tools/tool_testrun.gd; engine `SeDryRun` = `ed.dry_run`, se_dry_run.gd; canvas `SeRunOverlay`, se_run_overlay.gd):
  `start()` snapshots the document (deep copy) + the explored fog (SeFogGuard), puts the party (campaign characters in
  `party_order`, `Play.token_from_character`) on the start points of the shown level (+ the test figure where it stood;
  one figure in the middle when there are no stars), builds a `SceneFlowRunner` with itself as the host and fires
  `scene_start`. Events: figures dragged on the map (`MapView.token_moved` → `SceneFlow.areas_entered`), round − / +,
  combat starts / ends, time of day (the environment preset of the phase), manual buttons, "Now" (force). Effects are
  simulated on the editor's MapView (doors, lights, map sound sources, hidden group figures shown, areas revealed);
  read-aloud / handout / trap (+ damage roll) / GM note = cards on the canvas, music / sounds / weather = toasts, confirm = the
  play-like question bar. While it runs `SceneEditorView` refuses edits, record edits, undo / redo, selection and drops,
  every save writes the snapshot (`doc_to_save()`), a prep-fog write is skipped (marked unsaved again afterwards).
  `stop()` (Esc, any other tool, "End", hiding the view, another scene, `close_map`) puts the document back IN PLACE
  (`SeDryRun.restore_doc`: unchanged items keep their dictionaries, changed / added / removed ones are refreshed in the
  view), restores the explored fog of every visited level and the view's fog settings. Quitting (close request) and a
  workspace switch end the run first and save again, so start fog painted just before the run is written. PREDELETE
  only lets go of the runner (the snapshot stays for that last save).
- API: `SceneEditorView.is_test_running()`, `start_test_run() -> bool`, `stop_test_run()`, `toggle_test_run()`,
  `test_trigger(id, token := {}) -> bool`, `doc_to_save()`, const `SIM_TOOLS`; `SeDryRun`: `start()`, `stop()`,
  `restart()`, `set_round(n)`, `next_round()`, `set_combat(on)`, `set_phase(p)`, `run_manual(id)`, `force(id, token)`,
  `answer(id, choice)`, `trigger_state(t)`, `entries` (log), `figures`, static `restore_doc(ed, snap)`.

## 9. The play side (play/play_flow*.gd, package P7)

- `PlayFlow` (play/play_flow.gd, child "Flow" of the Play autoload, `Play.flow`): the runtime HOST of a
  `SceneFlowRunner` for the running scene. Triggers come from scene.json (re-read on `Campaigns.changed("scene", id)`, so
  edits in the scene editor reach a running scene). Events: committed token moves (`MapView.token_moved` →
  `SceneFlow.areas_entered` on the token's level; stairs too; the moves of one frame are joined, a pc wins), the
  initiative (round 0 → n = combat_start + round, n → m = round, n → 0 = combat_end), the campaign calendar's phase,
  `scene_start` (first start only), "Trigger now" buttons. Nothing fires while `Play._loading` or while the flow is
  suspended (`begin_load` … `end_load`; Reset scene suspends it first). Effects run on the live map (other levels: their
  data): read-aloud / GM note / trap = GM cards (read-aloud "Show on the TV", trap "Roll saving throws" / "Roll damage"),
  handout → `Play.show_handout`, music / sound → `Play.audio` / `Play.play_sound`, map sound source on, light / door /
  reveal area → `Play.run_item_action`, group appears = its figures shown (+ combat when the group says so), start combat
  → "Start a fight" with the new figures ticked (during a fight they join the initiative). "With confirmation" asks with a
  banner (Never in this scene / Later / Trigger); "By hand" triggers are marked "due" by their conditions.
  `music_autostart` plays the playlist at the first start; `combat_music` plays during a fight (the track before comes
  back). state.json `flow`: {fired, never, music_before?, combat_music?}, gone with "Reset scene".
- Weather effect → `Play.weather.change(kind, way, only_scene)`; on a scene without a map → the old screen effect.
- `PlayFlowStart` (play/play_flow_start.gd): first start only — the party on the start points (★ order = `party_order`,
  the rest next to the last star; no stars → the party marker), figures of hidden groups hidden, `hp_roll` figures roll
  their hit dice.
- `PlayFlowOverlay` (play/play_flow_overlay.gd): log pills, the newest cards and the open questions, bottom centre above
  the quick bar (GM window only). `PlayFlowSection` (play/play_flow_section.gd): "Triggers of this scene" under the
  initiative and in the Scene tab (rows with status, "Trigger now", "Allow again").
- Play's quick bar (play/play_view.gd): grid = the scene's grid switch (state.json, never the map document), snap =
  setting `play_qb_snap` (⇧ or ⌘ while dragging bypasses it), animations view-only, select / pan / fit (⇧1). "Edit
  scene" opens this editor while play runs on (TV hold "scene_edit"); "Keep in this scene" writes the start setup under
  the states-only rule (§5).

## 10. Tests
Run one per call with a fresh workspace: `DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd --
res://tests/<name>_test.gd`. `tests/scene_editor_test.gd` (shell, rules on the edit paths, record keys incl. per-key
undo, Select panels), `tests/scene_rules_test.gd`, `tests/scene_flow_test.gd`, `tests/scene_migration_test.gd` (pure /
workspace data, headless; H = P8 review: waiting for the library, skipped overlays, setup_from), `tests/scene_f1_test.gd` (room areas, on-open migration, no map tokens, packages, duplicate), `tests/scene_figures_test.gd` (package P4), `tests/scene_flow_ui_test.gd` (package P5), `tests/scene_testfig_test.gd` + `tests/scene_dryrun_test.gd` (package P6), `tests/play_flow_test.gd` (play side), `tests/scene_weather_test.gd` (weather: start, trigger, copies, packages; pictures and real mouse: `scene_weather_shot.gd`). Updated deliberately for the rule: `tests/scenecomp_test.gd` F, `tests/integrate_w12_test.gd` E / H.

## 11. Speed notes (performance package 5, December 2026)

* **`SeSceneState.current()`** is cheap now (8 ms instead of 55 ms on a 4000-object map) because `MapOverlay` asks
  Godot's `==` before it compares two items field by field (map/README, "`MapOverlay.native_first`"). It still looks at
  the whole document every time: nothing is tracked, so undo, redo and "like in the map" cannot get out of step. A list
  of changed ids kept beside the document was decided against for that reason.
* **Opening a scene reads the map file once.** `SceneEditorView.open_scene` keeps the document
  `SceneMigration.scene_needs_migration(sc, seen)` read and puts it into `EdScene.just_read`; `EdScene.prepare()` takes
  it instead of a second read and forgets it at once. Only for a clean map file and only within that one call.
* Tests: `tests/overlay_fast_test.gd`, `tests/scene_save_paths_test.gd` (the save path in both comparison ways, byte for
  byte: save in a gesture, quick saves, write error and retry, levels, reopening, live reload, quit),
  `tests/scene_handover_test.gd`.
