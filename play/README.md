# play/ — live play + player display (TV table)

| File | What |
|---|---|
| `play.gd` | Autoload `Play`: live session state, persistent live `MapView`, per-scene `state.json` + `fog.png`, autosave, player window, TV view modes, handouts, pings, sound |
| `play_desk.gd` | Campaign/session selection, map shortcuts, open tabs, private preparation via the scene editor |
| `play_quick_map.gd` | Outdoor presets, biomes, dungeon plans and import into the workspace library |
| `play_presentation.gd` | Last approved player picture, public initiative and banner, retained across tabs and display restarts |
| `play_view.gd` | View `play`: GM control surface (top bar, map, keyboard); everything around the map is a movable panel (see "Movable panels") |
| `play_window.gd` | `PlayWindow`: native player window (rotation stage, freeze, blackout, "Bereit", banner, initiative strip, handouts, calibration screen) |
| `play_render_scale.gd` | `PlayRenderScale`: inner resolution of the players' map picture — choices, the panel's own pixels, sizes (see "Resolution of the players' map") |
| `play_motion_scale.gd` | `PlayMotionScale` (= `PlayWindow.moving`): "Coarser while moving" for the player display (see "Resolution of the players' map") |
| `play_tools.gd` | `PlayTools`: map tools (select/drag, door, fog brush/rect/polygon, room, ping, measure + templates, light, party marker, TV rectangle) |
| `play_walk.gd` | `PlayWalk` (= `tools.walk`): the walk tool — pick figures, click the ground, they walk there (see "Walk tool and passages") |
| `play_steps.gd` | `PlaySteps`: footsteps of walking figures by the ground under them (`GroundMap`); fed with `moved(id, from, to)` |
| `play_steps_menu.gd` | `PlayStepsMenu`: switch, volume and "what is under this figure" behind the footsteps button of the walk tool |
| `play_weather.gd` | `PlayWeather` (= `Play.weather`): map weather of the scene — source, values, masks, prints, saving, economy (see `weather/README.md`) |
| `play_passages.gd` | `PlayPassages` (= `tools.walk.passages`): stairs / portals as pills on the GM's map, in every tool |
| `play_initiative.gd` | `PlayInitiative`: tracker logic (order, turns, rounds, hp, conditions) — pure data, no UI |
| `play_calibration.gd` / `play_calibration_dialog.gd` | `PlayCalibration` math + display profiles (setting `play_displays`), dialog |
| `play_audio.gd` | `PlayAudio` (= `Play.audio`): the GM mixer — buses, music deck, ambience layers, soundboard; scene binding (`load_scene` / `unload_scene` / `export_state`) |
| `audio_buses.gd` | `AudioBuses`: buses created in code, Master <- Music, Ambience, Effects, Map (map/ plays emitters on "Map"), peak meters |
| `audio_music.gd`, `audio_layer.gd`, `audio_board.gd` | `AudioMusic` (playlist, crossfade, shuffle, repeat), `AudioLayer` (one ambience layer, fade, random interval), `AudioBoard` (pads: one-shots / loops) |
| `audio_pad.gd`, `audio_meter.gd`, `play_panel_sound.gd` | Sound tab UI: pads (drag & drop, keys 1–9), meters, mixer sections |
| `play_action_menu.gd` | `PlayActionMenu`: in-window action popover next to a clicked token / object / door / light / sound / note / map point (MapView.get_actions + HP ±, conditions, rotation, ping, TV view, initiative, remove) |
| `play_fog_legend.gd` | `PlayFogLegend`: "?" legend of the 3 fog states for the players |
| `play_fx.gd`, `play_ping.gd` | weather shader overlay (rain, snow, fog, embers, lightning), ping ring |
| `play_panel_initiative.gd` | `PlayInitiativePanel` = the tab "Kampf" (key `initiative`): who takes part (players' initiative in fields), order / all figures, target + number bar, ending with loot; see "Fight tab and turn strip" |
| `play_tool_strip.gd` | `PlayToolStrip`: the tools, slim at any edge |
| `play_tv_button.gd`, `play_tv_menu.gd` | `PlayTvButton`: the one button for the player display at the right of the scene tabs, `PlayTvMenu`: what it opens |
| `play_history.gd`, `play_history_names.gd`, `play_history_button.gd` | `PlayHistory` (= `Play.history`): undo / redo on the running map, names of the steps, arrow with list (see "Evening helpers") |
| `play_drop.gd`, `play_map_drop.gd`, `play_pins.gd` | `PlayDrop`: what dragged content does with a figure or a place; `PlayMapDrop`: the map as its target; `PlayPins`: sounds and markers put on the running map |
| `play_turn_follow.gd`, `play_death_row.gd`, `play_fight_record.gd`, `play_fight_report.gd` | the turn that begins (map follows, reminders), death saves, evaluation of a fight |
| `play_attendance.gd`, `play_break.gd`, `play_recent.gd` | "Who is here today?", break with a clock (`Play.recess`), figures used last |
| `play_turn_strip.gd` | `PlayTurnStrip`: over the map (top / bottom), as a bar or as a list at the side; round, current figure, who comes next, "Next" over the GM's map while a fight runs; foldable (`play_strip_small`) |
| `play_fight_attacks.gd`, `figure_face.gd` | `PlayFightAttacks`: attack / damage rolls of the current enemy from its stat block; `FigureFace`: round portrait or initials, HP bar |
| `play_panel*.gd` | dock tabs: Kampf, Szene, Handouts, Sound, Tokens (its rows show and change the map's selection), TV, Weather (`play_panel_weather.gd`) |

## Movable panels

`PlayView` hosts the `EdWorkspace` of the editors (`editor/README.md`, "Editor workspace"); `workspace()` returns it, settings
`play_dock_w*`. `PLANS` are the four arrangements, "1 · One side panel" is the first. Panels: the tabs of `TABS`, `tools`
(strip at any edge), `options` (fog and light: strip above / below the map or a panel), `turns` (home over the map: top,
bottom; strip or panel), `outline`, `dice`. The panel `display` of 30 December is part of the tab `tv` now (`merged`). The bar with fog and light is built from `FlowGroups`.

* The Layout menu has the switch "Another arrangement during a fight" (off at first): `set_busy()` follows the fight, what is
  chosen meanwhile is the arrangement for fights.
* **Status bar** (`PlayStatus`, `status()`; base class `StatusBar`, see docs/ARCHITECTURE.md): hint of the tool
  (`_update_hint`), warning about an estimated grid, round (off at first), selection with hit points, music, last roll,
  phones, length of the session, time of day, cell, zoom. Nothing of it floats over the map any more.
* **Dice**: `dock_dice()` (the pin of the dice window, or its head dragged to a side) shows the panel `dice`; `_sync_dice()`
  puts the body of the `DiceTray` into it while Play is to be seen and gives it back for every other view.
* A drawer that slides out over the map reports its rectangle (`covered`); the turn strip moves its "Next" out of the way.
* `_take_over_settings()` turns the settings of before (`play_dock_tab`, `play_dock_hidden`, `play_outliner_open`,
  `dice_tray_pinned`) into the first arrangement, once.

## Play overview and preparation

Opening Play from the sidebar shows the overview. The campaign and session come from the campaign view, with a running or planned session as fallback. Quick access lists scene maps in session order. The campaign scope puts the chosen session first. Open tabs are keyed by scene ID and last for the lifetime of the view. Closing one leaves its scene, map and saved state intact. The "+" behind the tabs opens a menu (`new_tab_items()`): every scene of the session, a map, a new battlemap or dungeon, the session tray.

A running scene ends with its tab, with its state saved and its sounds stopped, unless the players still see it: then it goes on until the player window closes or another picture replaces it (`_left`, `_end_left()`).

The plus menu adds maps to the selected session. The three free-play shortcuts use a separate campaign created on first use. A quick map is a regular library map with an imported background, transparent terrain base, brush slots and a small asset palette. The tree button in private preparation changes the template and biome of a single-scene map. The dungeon generator converts the plan to textured floors, blocking walls, regions and an optional initial fog mask. The source sheets are in `assets/play/`.

### Texture biomes and rock walls

In **Library → Terrain & textures → Biomes**, create a named palette with a base illustration and seven texture roles. The first two supply ground and roads in the artwork. All four outdoor slots become terrain brushes. Right-click a selection of library textures to add variants to a biome. The picker in either generator can show just that biome. Definitions live in the workspace at `library/biomes.json`. Maps retain their current materials when a biome changes or is removed. Reapply the library version from the tree button to update a quick map.

In the dungeon generator, **Rock walls** uses the current plan to create a solid editable cave layer. **Draw rock wall** switches the whole plan to this mode and fills a line of cells, preserving the entrance. Rooms and corridors dig through rock again. The preview and saved PNG share a seed. MapCave derives blocking walls from the mask. The wall style can be toggled without rerolling the rooms.

### Private presentation

Opening a private map uses the existing scene editor with the play tab strip. Picture and text scenes have a preview. **Present** starts the scene and waits until fog and vision settle; from then on the players see it live. An opaque player layer keeps the last picture while another scene is loaded or prepared, until that one is presented. With **Live** switched off (setting `present_live`) the players keep a copy of the player viewport in the same scene, too, and **Update display** replaces those pixels and the public HUD. Public dice, handouts, blackout and calibration retain their own controls. Map animations are still images while a picture is kept. Stopping play or changing workspace clears the presentation.

Local checks run with `tools/godot.sh -s res://tools/test.gd -- res://tests/play_desk_test.gd res://tests/biomes_test.gd`. The two-window driver `tests/play_desk_shot.gd` compares the displayed pixels before and after a private edit, an explicit update and a tab switch.

## Live state

Flow: `Play.start_scene(scene)` → loads `Library.load_doc(scene.map_id)` as a live copy (image / video
items are wrapped into a map on the fly; no map = "Theater of the Mind"), restores
`Campaigns.scene_dir(scene)/state.json` + `fog.png`, auto-places PC tokens on first start, marks scene
`active` / session `running`, navigates to `play`. Changes call `Play.mark_dirty()` /
`Play.mark_fog_dirty()` (debounced autosave); `stop()`, scene switches and app quit save immediately.
Steady changes postpone the autosave by 5 s at most; a failed write stays dirty and is tried again. `state.json.lastgood` is a
copy of the state (at the load, then every 20 s at most): an existing `state.json` that cannot be read is no first start — the
copy is used, or without one the scene starts fresh and the fog files are renamed to `….corrupt-<time>`, not deleted.

Opening a tab or starting a scene does not open the player window. **Present** opens it if needed. It never opens in headless mode
(`open_player_window()` / `open_player_preview(size)` return early under `App.is_headless()`).

First start: PCs are placed only around a party marker token (kind `marker`) — never next to the
first token / a GM note; without a marker the GM places them (`Play.place_party(pos)`, Tokens tab
"Party"). Runtime state of map items (doors, lights, composite switches, token rotation / hidden,
object visibility, regions) = `MapView.get_runtime_state()` in state.json "map" (+ `object_gm`,
`map_token_ids` for tokens added to the map later, `fog_size`). A scene whose map cannot be resolved
keeps its saved sections and loads the map as soon as the library has it. Trace images are hidden in
play (scene menu "Show trace images", setting `play_show_traces`).

Action menu: select tool click on a token / torch-like object (composite switches) / light / sound /
note without dragging = popover; right-click or long press = popover for everything incl. doors and
empty map points (region reveal / hide, ping, TV view, party marker, reveal, random encounter here).
Esc / click elsewhere closes; Tab / arrow keys move into it, Enter runs, Space stays "next turn".
Rotation: handle above the selected token (15° steps, Shift = free), Shift + mouse wheel / trackpad,
menu. Random encounter: Initiative "Random", Tokens "Random encounter", scene menu, map point menu →
`EncounterDialog` (enemies/) with the campaign's party → spawn bar (near the party / click on the
map; hidden + initiative by default) → `Play.spawn_encounter()`.

Keyboard (play view): Space next turn · B blackout · F freeze · arrows move the selected token / pictures exactly one
cell (hex grids: the neighbouring hex; wave 10) · H hide/show token · Esc cancel / deselect · Del remove token ·
V S D N R G A P Z M L K tools · Z pointer tool (`PlayPointer`, `Play.pointer_move(pos)` / `pointer_end()`: red dot with a 1.5 s trail on GM map + TV) · long press / ping tool: ping (wave 10, D11: ⌥click no longer pings) · double-click / ⌘click
select a LOCKED item and open its menu (wave 10, D10) · ⇧click adds a picture to the selection · ⌥drag duplicates a
picture / token (D11) · ⌘D duplicate · ⌘C / ⌘X / ⌘V copy, cut, paste at the pointer (⌘⇧V: a clipboard picture onto the
remembered layer).

**Wave 10 (linking):** `PlayItems.duplicate_entries(entries, offset = null)` (pictures + tokens; tokens start fresh and
carry `play_added`, so undo / redo handle them like scene-item tokens; PCs / party marker refused with a reason),
`duplicate_items(ids, offset)`, `copy_entries(entries)` / `cut_entries` / `paste_at(map_pos)` (MapClipboard, shared with
the editor), `set_inherit(kind, id, keys)` (D13), squads `make_squad / set_squad / dissolve_squad / rename_squad /
squad_entries / squad_followers / move_followers` (D14), `delete` takes "delete" children along (`Play.remove_token`
too), `after_token_drop` / `after_item_drop` = the shared drop rule `MapLinkDrop` (D15) — also for drops on the map,
`attach` refuses rings / depth with a toast, `load_state` cuts rings. `PlayItemTools`: ⌥drag (`press_item(…, duplicate)`),
squad members dragged along, `link_plan` feedback; `PlayTools`: ⌥drag on tokens, squad drags, feedback drawing,
`link_plan_text` (performance package 2: a token drag collects `MapLinkDrop.parents_for` once at its start, `_tok_among`,
so the feedback of every pointer step costs about 0.07 instead of 6.7 ms on the stress map; performance package 4:
`PlayItemTools` does the same for an object drag, `_among`, collected when the move begins and forgotten on release and
cancel — and the drops, which search the whole map on purpose, no longer look up the layer of every object, see
`MapLinkDrop.quick_skip`). Menus: constraints (`PlayOutlinerSource.constraint_entries`, popover chips `constraint_fold`), squads
(`squad_entries`, `select_squad`), `dup_token_entry`, Copy, map menu "Paste here". Play view: `paste_here(at, shift)`,
`paste_image(img, at, shift)`, `selection_entries()`.
linking-fix: squad moves (arrow keys, picture drags, token drags) and drags that end in ride / attach / detach are ONE
undo step for every member — `begin_batch(token_fields)`; a `checkpoint(token_fields)` inside a batch adds its token
fields to the batch's step; a batch that changed nothing keeps the redo stack (a plain token move is still not an undo
step). `after_token_drop` / `after_item_drop` return whether a link changed; refused auto-attaches toast why. ⌥drag of a
token = one step with its move, Esc removes the copy. Copies keep GM-only layers GM-only (`MapClipboard.mark_gm` /
`apply_gm`; `_clip_list`, `_clip_use`); `duplicate_entries` also takes map-file objects / images (scene pictures, one cell
further; map-item menu "Duplicate as a scene picture"); pasted pictures snap by their real size; clipboard pictures are
encoded on a worker.

**Wave 10 (interact):** `PlayItems.map_over` — map-file objects / map images changed FOR THIS SCENE (layer, lock,
visibility, replaced picture, aligned transform; state.json `items.map_over`, the old `object_gm` migrates in; the map
file is never written; live reload re-applies). `set_map_override(kind, id, changes)`, `reset_map_override`,
`map_to_layer`, `map_item`, `replace_asset(kind, id, asset_id, mode)` (D16, LibReplace), `set_poses`, `move_items`,
`set_token_pose`, `nudge(dir)`, `pick_locked`, `is_item_locked` — each one undo step. `PlayItemTools`: four corner handles +
rotate, multi-selection frame, flip past the centre (`pose_after_scale`), token corner handles (size).
`PlayTools.begin_align / end_align / select_locked`; play view `start_align(kind, id)` (`Play.start_align`,
`Play.align_starter`). The live GM view sets `MapView.dim_gm_layers`. (Wave 11 fitplay: the two-crossings "Align image"
gesture, `align_item`, the align bar and `align_changed` are replaced by "Align map …" — see "Wave 11 (KEY fitplay)".)

Tests: `tests/play_test.gd` (headless logic), `tests/play_wave5_test.gd` (review fixes, action menu,
rotation, encounters), `tests/play_w5_shot.gd` (visual driver, DMC_SHOT_SET max|min), `tests/play_shot.gd` + `tests/play_seed.gd` (visual driver),
`tests/audio_test.gd` (mixer logic), `tests/audio_shot.gd` (Sound tab driver).

## Wave 7: map sounds + TV scale chain (KEY mapprops)

* `AudioMapSound` (play/audio_map_sound.gd, extends AudioLayer): one `Model.map_sound_entry()` of the live map on the
  Map bus; `live = {volume?, muted?, on?}` is the GM's mixer state (persisted in state.json `audio.map_sounds`,
  keyed by entry id; the library map is never written from Play).
* `PlayAudio`: `map_sound_count()`, `map_sound(i)`, `map_sounds()`, `find_map_sound(entry_id)`,
  `set_map_sound_volume(i, v)`, `set_map_sound_muted(i, on)`, `set_map_sound_on(i, on)`, `export_map_sounds()`,
  `reload_map_sounds()`; signal `map_sounds_changed`. Loaded in `load_scene` (same sound on the next map keeps playing,
  the rest cross-fades with the entries' own fade times), unloaded on stop. Mixer: Sound tab → "Map" group →
  "MAP SOUNDS (BACKGROUND)" rows (on/off, mute, live volume).
* `PlayTvScale` (play/play_tv_scale.gd): `for_grid(grid_px, profile := {}, px_w := -1) -> {calibrated, cell_mm,
  target_mm, zoom, ppi, px_w, grid_px, fine}`, `for_map(doc, …)`, `describe(info)`, `details(info)`. In "Physical 1:1"
  the map's px per cell cancels out: one cell = calibrated `cell_mm` for every map / image map / video map.
* `Play.physical_px_width() -> float` (public). Image / video maps wrapped on the fly take their grid from
  `MapProps.item_ppc(item)` (meta.grid_px, else w / cols).

## Wave 7: levels (KEY levels, F3)

`PlayLevels` (play/play_levels.gd, static) + marked `# levels` edits in play.gd / play_view.gd. GM view and TV share
one world, so both show the same level. Option bar: level picker (● = party level) + "Follow party" (setting
`play_level_follow`, default on): a PC / marker token taking stairs (token menu "Go up / down to …", offered
automatically when a token is put down on stairs) takes the view with it if it is the selected token or the party
now stands mostly there; a manual switch to a level without the party is a peek (wave 7: the TV froze; since wave 8 the
TV keeps showing the party's level live — see "Wave 8" below). Level switch → `apply_tv()` (grid per level), `audio.reload_map_sounds()` (map sounds per level),
autosave. state.json `map` carries `level / levels / level_env`; fog files per level (`fog.png` = level "main",
`fog.<level id>.png`). First start shows the party marker's level; "Place party" / auto placement count PCs on
every level; tokens added to the library map later are merged into their own level.
API: `follow()`, `set_follow(on)`, `is_multi()`, `active()`, `party_level()`, `show(level_id, by_gm := true)`,
`show_start_level()`, `is_peeking()`, `build_bar() -> Control`, slots `on_level_changed`, `on_token_level_changed`.

## Wave 7: play integration (KEY playint) — dice, session log, generators, calendar

* **Dice (F1)**: `PlayWindow.dice` = `DiceTvOverlay` on the rotating stage (above map / handouts, below Ready / blackout);
  public rolls (`DiceHub.tv_requested`) appear on the TV, `PlayWindow.clear_dice()` on every scene load. Top bar dice button
  = `DiceTray.toggle()` (⌘⇧D). Initiative rolls go through `DiceEngine` (`PlayInitiative.roll_d20(bonus) -> {total, text,
  natural}`; combatants keep `init_roll` = the breakdown, shown as tooltip of the initiative number). Stat-block dialogs
  (`PlayPanel.show_stat_block`) carry `DiceText.linkify` links → `DiceTray.handle_meta`. Monsters (library creature or
  compendium entry) open as the narrow card `StatBlockG` (`PlayPanel.show_creature` / `stat_card`): roll buttons →
  `PlaySaves.handle_meta` (saves for targeted tokens, else the tray), term links with hover cards (place "play"),
  recharge states kept on the combatant (`recharge` {action: ready}) for the session.
* **Session log (F2)**: dock tab "log" = `SessionLogPanel` (follows the live session). `PlayJournal` (`Play.journal`,
  play/play_journal.gd) writes automatic entries: scene / map / level switches, doors (opened / closed / locked, secret
  doors), combat start / end, enemy defeated, character down, bloodied (GM only for enemies), token removed (GM only),
  random / scene encounters, handouts. Nothing is logged while Play restores a scene (`Play._loading`); combatants added
  already hurt are not news. Dice rolls and calendar time are logged by journal/ itself. A scene start of a running
  session logs it live; `Play.stop()` ("End scene") ends the run (next scene start = "Session resumed").
* **Generators (F5)**: dock tab "gen" = `PlayGenPanel` around `GenQuickPopup` (campaign of the running scene, tier from the
  party's average level: `PlayGenPanel.party_tier(cid)`).
* **Calendar (F6)**: top bar `CalendarWidget` (click = `open_calendar()` dialog with `CalendarPanel`, the game keeps
  running). `PlaySky` (`Play.sky`, play/play_sky.gd): a level follows the time of day when its environment has
  `daylight` (map editor flag or option bar toggle "Time of day") and the level is `outdoor`; the GM's own darkness /
  ambient are kept in `environment.base_darkness` / `base_ambient` (minimum darkness; saved in state.json
  `environment` and per level in `level_env`, so night values never ratchet). Darkness slider = minimum while following;
  a light preset switches the time of day off. Weather on the TV: `PlayWindow.weather` (`WeatherFx`) follows the campaign
  while the shown level follows the time of day and setting `play_weather_tv` (default on). Weather changes → session log
  "weather" + offer bar above the map with matching library sounds (`CampaignCalendar.suggest_ambience`); one click adds
  them as ambience layers marked `weather: true`; setting `play_auto_weather_sounds` (default off) does it automatically
  (outdoor levels / scenes without a map only) and fades out stale weather layers. Operated in the dock tab "Weather"; the TV tab only links to it.
* **Header**: two rows – scene tabs with the player display at the right, below them the scene, world map, weather, time,
  undo and the ⋮ menu. In a narrow window labels become symbols first, then the rarer ones move into ⋮.
* Tests: `tests/playint_test.gd`, visual driver `tests/playint_shot.gd`.

### playint-fix (review findings)

* **Peek**: while the GM looks at a level without the party (follow mode), the room keeps hearing the party level's map
  sounds (`PlayLevels.sounds_held()`); they follow the shown level again when the peek ends. A peek and the return from
  it are not logged; when the peek ends without a level switch ("Follow party" off) the level the players now see is.
* **GM-only log entries**: a random encounter placed hidden (`Play.spawn_encounter(…, hidden=true)` on a map,
  `PlayJournal.encounter(entries, rolled, hidden)`), and closing / locking a secret door.
* **Weather sounds follow the weather, not a scene**: `PlaySky.prepare_scene(sc)` (Play._load_scene, before the mixer
  binds) carries the weather layers that still fit into the next scene where the weather is heard (same mixer node, no
  restart), drops weather layers the GM removed in the scene before, and in automatic mode strips layers of an earlier
  weather before they start; after the bind, automatic mode completes the sounds, otherwise the offer bar appears (stale
  layers always, matching sounds where the weather is heard, nothing fitting plays and the GM did not dismiss this
  weather's offer). `PlayAudio.mark_scene_dirty()` saves the changed scene doc.
* **Stat blocks**: `PlayPanel.link_dice(bb, who)` links per action line with the action's name (an attack carries only its
  own damage; rolls read "Scimitar · attack").
* **Map weather** (`PlayWeather.covers()`) replaces `WeatherFx` and the rain / snow / mist / lightning of `PlayFx` in its scene. Scenes without a
  map keep the old effect, also for start weather and triggers; `fx` in state.json is restored for them.
* **TV weather** is hidden (no continuous redraw) under the blackout and the "Ready" screen, like under a freeze.
* **Top bar**: the TV mode picker never shrinks below 120 px (level 7 narrows only the scene picker); it moves into the ⋮
  menu at level 8. Tests: `tests/playint_fix_test.gd`.

## Wave 8: gaps closed (KEY playgap)

* **Live reload** (`Play.reload_map_live(force := false) -> bool`, signal `map_reloaded`, counter `live_reloads`): when the
  editor saves the running scene's map (`Library.item_changed`, debounced `RELOAD_DEBOUNCE` 0.6 s; `map_signature(id, doc)`
  = JSON + mtime/size of the painted terrain / cave PNGs of every level, so a brush stroke counts) Play re-applies the
  doc in place. Kept: token positions / HP / conditions / hidden / rotation, doors, lights, switches, regions, roofs, the
  explored fog of every level, the shown level, a GM peek, GM camera, TV view, initiative, mixer, LOS. Three-way merge
  `Play.merge_library_edits(state, old_lib, new_lib)` (static): what the GM changed in the EDITOR since the last load wins
  (token moved / renamed, door state / type, light / sound / region / roof switches, object switches, environment; tokens
  deleted in the editor go, tokens added appear). Never during a drag: `Play.interaction_busy` (the play view sets it to
  `PlayTools.is_busy()`), retried every 0.4 s. One more look 2 s later catches a terrain PNG written late by the editor's
  worker. Toast "Map updated" (one per burst, none in the first 4 s of a scene).
* **TV level during a GM peek** (`PlayTvLevel`, `Play.tv_level`, play/play_tv_level.gd): a second MapView renders the
  party's level for the player window only (its doc shares the live map's level data by reference, so HP / conditions /
  tokens arriving by the stairs / calendar light reach it); fog and vision exist per level, the explored fog is handed
  over with `MapView.level_fog_snapshot` / `set_level_fog` (marked `playgap` block in map/map_view.gd) and synced before
  every fog save. Only the two needed levels render; nothing extra exists without a peek. `PlayLevels.tv_level()`,
  `tv_view()`, `is_peeking()`, `before_reload()` / `after_reload()`, `sync_tv_fog()`; option bar chip "TV: <level>"
  (accent while it differs). The wave-7 freeze workaround is gone (`is_blind()` always false; the manual Freeze button
  stays a GM tool). Pings on the GM's level do not pan the TV during a peek.
* **Resolution of the players' map** (`PlayRenderScale`, performance package 1): the window and its stage (pause screen,
  initiative, handouts, dice, codes, calibration) always have every pixel of the display; only the map viewport may have
  fewer. `Play.tv_render_choice()` / `set_tv_render_choice(c)` (0 = automatic, 1, 0.75, 0.5; settings key
  `play_render_scale`, per display like the calibration), `tv_render_scale()` (the factor in use), `tv_render_size()`
  (the size at rest, `PlayWindow.rest_render_size()`: what the GM is told never names the coarse size of a movement).
  Automatic = the pixels the panel really has: macOS renders a window on a normal screen beside a Retina screen with
  twice the pixels per axis and scales it down again; the map is then rendered at the panel's size and enlarged pixel
  for pixel (same picture on the glass, a quarter of the work). `PlayWindow.set_display_scale(f, pixel_exact)` is the
  display's factor, `set_render_scale(f)` the weather economy's; the smaller one counts (`render_scale()`,
  `render_size()`), and `_fit_scale()` is the one place where picture size and camera zoom change together. Zoom, view
  rect, the TV frame on the GM map and the physical scale are logical and never see the factor. UI: display menu →
  Setup → Resolution, and the TV tab. Tests: `tests/play_render_scale_test.gd`; measurement on a real display:
  `tests/review_perf_tv_scale.gd` (see `docs/PLAN-performance.md`).
  * **Coarser while moving** (`PlayWindow.moving`, a `PlayMotionScale`; Settings → "Graphics & performance" → Player
    display, off at the start). A third factor in `_fit_scale()`: the display's own factor × `moving.factor()`, never
    below `PlayRenderScale.MIN`, and the weather economy still counts when it is lower. `share` (1 = off, 0.75, 0.5)
    is in force only while the players' camera moves: coarse with the second move in a row (one move alone is a
    jump), full again `HOLD_MS` (0.7 s) after the last one, so one phase of movement changes the render target once
    at its start and once after its end (`changes` counts them) and the picture at rest is always the full one. Never
    while the picture is frozen or behind blackout, pause or calibration screen; a coarse picture that was covered
    becomes the full one when the cover goes. The GM's own Freeze ends a coarse phase first (`moving.settle()`), so
    the picture the players look at during a freeze has all its pixels; only a tool's hold (`Play.set_tv_hold`,
    `set_frozen(true, true)`) keeps the picture exactly as it stands. The zoom step that belongs to a new resolution is not a move
    (`moving.quiet`). What the players see of the map and the physical scale never change. It runs no process and its
    timer runs only while the picture is coarse. Tests: `tests/gfx_effects_test.gd` (C).
  * **Rate of decoration** (`picture.ambient_ms`, set by `GfxSettings` from "Map animations" of the player display):
    29 ms (30 pictures a second) or 62 ms (15). `PlayWindow.own_pace(max_fps, ambient_ms)` says whether the app's own
    frames already come no faster than that. While a video plays on the map the usual pace is used whatever is set;
    weather tells every step itself and is not paced by this.
  * **Performance display** (`PlayWindow.set_meter(on)`, `meter`): a `PerfOverlay` layer below pause screen, codes,
    blackout and calibration. `_before_draw` counts the frames in which the window is drawn and, among them, those
    that render the map; a new text owes ONE picture of the window (`_meter_told`), and `_watch_stage` does not listen
    to the box, so it never makes the stage hot.
* **Cover** (`PlayWindow.is_covered()`, `layer_order()`, `blackout_layer()`, `player_viewport()`): blackout, Ready and
  calibration lie above every overlay (map + pings in the map world, PlayFx, calendar weather, banner / initiative strip,
  handouts, dice). While covered the dice overlay is blocked (`DiceTvOverlay.set_blocked`), PlayFx and the weather stop
  animating and the player viewport stops rendering.
* **Weather heard live** (`PlaySky`): connects `CampaignCalendar.bus().weather_changed / ambience_changed / phase_changed`
  itself (`CalendarPlayLink` steps aside), re-checks on level / TV-level / time-of-day changes (`recheck_heard()`,
  `heard_now()`); the indoor offer says "Stop weather sounds". Old light weather over the GM's map (scenes without
  map weather; setting `play_weather_gm`, off, no switch any more; `PlaySky.weather_on_gm()`, `PlayView.gm_weather`).
* **Session lifecycle**: `Play.stop()` / "End scene" = `SessionLog.pause("play")`; `Play.end_session(mark_completed := true)
  -> bool` and the play view's "End session …" (⋮ menu, dialog with "mark completed" + "open the summary") end it. HP
  thresholds are logged by journal/'s own watcher (`SessionLog.hp_event`); the wave-7 HP logging in PlayJournal is gone,
  a friendly NPC at 0 HP is not "defeated".
* **Saving throws for tokens** (`PlaySaves`, play/play_saves.gd): a save link in a Play stat block rolls at once for the
  tokens in the measuring template (else the selected token) with their real bonuses (`SaveTargets` / `SaveBonus`,
  `DiceTray.roll_saves`); the play view shows a card (d20 + bonus = total, pass / fail, damage incl. half on a success /
  Evasion) with "Apply damage" (once) and "Roll again". API: `target_tokens()`, `target_for_token(id, ab)`,
  `rollable(payload)`, `roll(payload, ids, mods, opts)`, `apply_damage(res, only := [])`, `handle_meta(meta) -> bool`,
  targets from `Play.save_target_source: Callable` (playgap-fix: a member of the autoload — the former static
  `PlaySaves.target_source` held a lambda that aborted the process at exit); signal `Play.saves_rolled(result)`.
* **Requests**: grid note "Grid: estimated – calibrate" / "check" / "unknown" for picture / video maps in the status bar
  (`Play.map_grid_status()`, click = explanation); exhaustion chips read "Exhaustion N" (`PlayPanel.condition_on`,
  `condition_label(cond, list)`, `toggle_condition_in`); `place_party` links a waiting initiative combatant to its new
  token; initiative crit words from `DiceEngine.crit_text`. Tests: `tests/playgap_test.gd`, pixel test
  `tests/playgap_tv_pixel_shot.gd`, visual driver `tests/playgap_shot.gd`.

### Wave 8 review fixes (KEY playgap-fix)

* **No Callable in a static var.** A lambda in `static var PlaySaves.target_source` aborted every process that had
  built the Play view at exit (libc++abi, rc 134 — also the real app on quit). The hooks live on the autoload now:
  `Play.save_target_source` / `Play.interaction_busy`, set by the play view to the bound methods
  `PlayTools.save_targets` / `PlayTools.is_busy` while it is in the tree and cleared when it leaves. Exit-code check:
  `tests/playgap_fix_exit.sh`.
* **Live reload, levels.** `Play.merge_library_edits(st, old_lib, new_lib, prefer_level := "")`: levels deleted in the
  editor lose their running state; when the shown level was deleted, the state of the party's / TV's level is promoted
  to the top level (before, the deleted level's tokens replaced the remaining level's ones). Token deletions and
  editor level moves are decided map-wide (a token that took the stairs in play and was deleted in the editor goes; a
  token the editor moved to another level follows unless play moved it already).
* **LOS** off/on patches and restores the walls of every level (backup per level) and refreshes the TV level's view.
* **Picture / video maps** have a stable wrapper (image id `picture-<item id>`) and are signed without their name:
  tags / rename / favourite reload nothing; a grid change reloads once.
* **Weather heard** is re-checked after every live reload (`PlaySky.recheck_heard`).
* **TV "Follow GM view" during a GM peek** holds what the players saw when the peek began (or when Follow was chosen
  during it) until the peek ends, also across a live reload: `Play.is_follow_held()`, `hold_follow_view()`,
  `release_follow_view()`; the "TV: <level>" chip tooltip says so.
* Tests: `tests/playgap_fix_test.gd`, `tests/playgap_fix_exit.sh` (+ `playgap_fix_exit_probe.gd`), pixel test
  `tests/playgap_fix_pixel_shot.gd`, visual driver `tests/playgap_fix_shot.gd`.

## Wave 9: layers in Play (KEY layersplay)

* **Scene items** (`PlayItems`, `Play.items`, play/play_items.gd): pictures / composites the GM places during play.
  `Model.map_object()` dicts + `frame` (map | prop | mount | character | attachment | note) + `level`; rendered through
  `MapView.set_runtime_items` (by reference), saved in state.json `"items"` `{version, list, frames_gm, frames_locked,
  layer_gm}` (states without it load unchanged), never in the map file; kept across `reload_map_live` (`after_reload`),
  per level, handed to the TV level view of a GM peek (`apply_to` for structural changes; an edit updates only the changed
  items there — layersplay-fix). Items on a level deleted in the map editor are dropped (toast) on the live reload, at
  scene load and on undo. Size per layer (`fit_scale`: map natural, prop ≤ 6
  cells, mount 1–3 else 2, character / note 1, attachment ≤ 1), grid snap. **An image dropped on Characters becomes a
  real token** (kind npc, `scene_item: true`); a character-layer scene item offers "Make a token" (`to_token`).
* **Scene-only switches**: fixed layer hidden from the players (`set_frame_players` → `MapView.set_frames_gm` on the GM
  view and the TV level view — layersplay-fix: band GM only, lights of objects / scene items on it off, tokens on it
  unseen by the players (carried light not rendered, not counted for vision), whatever is attached to something on it
  hidden from the players; a PC riding a horse on a hidden Mounts layer stays visible), fixed layer locked (`set_frame_locked`), map sub-layer hidden from the players
  (`set_layer_players`), item eye (`set_gm`), token eye = hidden, map object eye = `Play.set_object_hidden`.
* **Attach / mount** (MapAttach through `MapView.attach_item`): `attach(kind, id, parent_kind, parent_id, ride)`,
  `detach`; an attachment dropped on a token is attached; a token put down on a mount rides it, put down off its parent
  gets off (`after_token_drop` / `after_item_drop`); stairs carry attachments (map/); deleting a parent detaches.
* **Undo**: every scene-item edit is one step (`undo()` / `redo()`, ⌘Z / ⌘⇧Z; ⌘D duplicates, ⌫ deletes, arrows move,
  H hides).
* **Map interaction** (`PlayItemTools` inside PlayTools): click = select + action popover (`PlayActionMenu` kind
  `runtime`), drag = move (snapped, ⌘ free), round handle = rotate (15°, ⇧ free), square handle = resize (½ cell, ⇧
  free); nodes move visually, the document changes once on release.
* **Outliner pane** (`PlayOutlinerPanel` = drop layer picker + `PlayOutliner` + foldable library palette; a movable
  panel, strip button / key O; setting `play_drop_frame`): `PlayOutlinerSource` lists the fixed layers of the GM's level
  (scene items, tokens, the map's sub-layers + items read-only, notes, fog, rulers, pointers). In a narrow window
  the workspace folds the side that was used longer ago. Drops (wave 10): every library /
  Finder drop of pictures opens the layer wheel (`LayerWheel`, last layer preselected; ⇧ = no wheel, the pane's
  "⇧ drop onto" layer); an image on Characters asks "Token / Picture"; a folder or several Finder files open the import
  preview (`LibImportPanel`); double click in the palette places on the remembered layer.
* Pings live in `frame_node("pointer")`. Tests: `tests/layersplay_test.gd`, pixel `tests/layersplay_pixel_shot.gd`,
  shots `tests/layersplay_shot.gd`.


## Wave 10 (KEY assets)

* `PlayItems.place(asset_id, pos, frame := "", char_mode := "")` copies the asset's defaults (`LibDefaults.apply_to`:
  visible, locked — Map layer: locked —, rotation, label) and keeps a KNOWN size (file name, explicit size mode, declared
  grid) instead of the per-layer fit. `char_mode` "picture" keeps an image on Characters a picture (D1).
* Conversions (one undo step each): `to_token(id)` (any picture layer), `to_item(token_id, frame)` (scene-item tokens
  only: "To picture", "To layer Maps / Props / Notes"), `to_layer(entries, frame, char_mode)`; attachments move over.
* `set_label(id, text)` (canvas label, TV only while the item is visible), `set_gm_note(kind, id, text)` (GM only, never
  TV / phones), `toggle_flip(kind, id, vertical)`, `copies_of(asset_ids)`, `count_copies`, `apply_defaults(asset_ids,
  keys)` ("Edit defaults" → also update the copies in this scene; map-file objects are not touched).
* Menus: item / token menus + popovers gained "To token" / "To picture", "Label …", "GM note …", "Flip horizontally",
  "Edit defaults …" (`PlayOutlinerSource.asset_entries`, `edit_defaults`, `text_dialog`). The outliner tooltip shows the
  GM note. Token undo snapshots also cover `gm_note` / `flip_h` / `flip_v`.
* Play view: `ask_drop_layer(ids, map_pos, window_pos, shift) -> LayerWheel`, `drop_assets(ids, pos, frame, char_mode)`,
  `place_import_rows(result, rows, at, char_mode)`; imports are matched by `request_id` (assets-fix: one pending placement
  per request, `pending_imports()`; folders are walked on a worker, `LibDrop.collect_async`).
* assets-fix: `PlayItems.begin_batch()` / `end_batch(changed_any)` / `in_batch()` — several edits as ONE undo step
  (`place_many`, `place_import_rows`). `checkpoint(token_fields := {})`: a step may remember extra token fields of the
  tokens it touches (`TOKEN_DEFAULT_KEYS` hidden / locked / rotation / name — "Edit defaults → update the copies"); undo and
  redo remember the same fields. These fields are NOT in every snapshot (token menu hide / lock / rotate are no undo steps).

## Wave 11 (KEY fitlibrary / fitlibrary-fix): picture scenes and their picture's alignment

* `Play.picture_doc(item)` — the map doc a library picture / video item is wrapped into (any item dictionary).
* `Play.scene_doc_for(map_id, hold)` — what a SCENE shows: `map_doc_for`, but a picture scene HELD on an older alignment
  of its picture (`state.json "picture_hold"` = `LibAlignUpdate.hold_of(old item)`) is wrapped with the held metadata,
  so its explored fog, tokens and scene pictures stay on the same picture area. A missing key = follows the picture.
* `Play.picture_hold` — the running scene's hold (saved by `export_state`). Set by the library before it changes a
  record (`LibAlignUpdate.hold_scenes`), and by `reload_map_live` itself when the picture of the running picture scene
  would MOVE (any path that changed the record without holding first): the TV never shows the picture jump under the
  explored fog. The library's "Update" (M6) migrates the scene and drops the hold.

## Wave 11 (KEY fitplay): "Align map …" in Play, TV freeze, the scene's grid switches

User decisions M3, M5, M7, M8, M10, M12 (report: docs/reports/wave11-fitplay.md).

* **`PlayFit`** (play/play_fit.gd, `PlayTools.fit`): the 3-step tool (MapFitSession + MapFitHost: offset · size · refine,
  loupe, step bar, helper grid; "Two crossings" + free rotation in the SIZE step) on a map image (`"image"`, per-axis
  Refine), a map object (`"object"`) or a scene item (`"runtime"`) — the last two uniform only (Refine disabled with the
  reason; "save on the picture" only for library map pictures on the Maps layer — fitplay-fix). ONE entry "Align map …" (icon crosshair) everywhere: map item / scene item menus
  (popover + outliner, `PlayOutlinerSource.align_entry`), the MAP menu (right-click on the map: the map picture under the
  pointer — map image, map object or scene item on the Maps layer, locked included —, else the level background —
  `PlayFit.target_at`), the grid note's dialog (`explain_grid` → "Align map …" +
  "Open in the library"), the D10 path (⌘click / double-click on the locked background → its menu).
  * `begin(kind, id)` (refusals with the reason: layer / group / sub-layer / parent lock, other level, gridless map, the
    picture's own grid type ≠ the map grid — Play never changes the map grid; the M8 question when walls / tokens /
    regions of the shown level lie on the picture or fog was explored), `start(kind, id)`, `preflight`, `content_on`,
    `confirm_question()`, `cancel()`, `done()`, `step_back()`, `handle_key(e)`, `abort()`, `last_result`.
  * An OWN lock is lifted on the live copy for the session and restored (Done and Cancel); live preview on the live copy
    only; `PlayItems.fit_base` makes a save meanwhile write a scene item as it was.
  * Scope (M5): only THIS scene — `PlayItems.apply_fit(kind, id, pose, rec, opts)` = ONE undo step (`map_over` gains
    `ppc_y`, `grid_origin`; a value `null` removes a key for the scene; an asset-sized copy becomes own-sized). The map
    file is never written. Opt-in bar check "Also save on the picture" (default off): after the step `LibAlignUpdate.
    save_held` + the M6 question about the OTHER maps / scenes (this map / scene filtered out) — a library change without
    undo (the tooltip and the toast say so).
  * While it runs: `PlayTools.is_busy()` (a live reload waits; a forced reload, a scene or level switch cancels), keys go
    to the session first (play view `_input` → `_fit_key`: ⌘Z step back, ⇧⌘Z / ⌘Y ignored, Esc, Enter, arrows 1 px / ⇧ 10;
    every other map key off except B / F), PlayTools' clicks / menus / gizmos are off, the weather bar / save card fade.
* **TV freeze (M7)**: `Play.set_tv_hold(key, on)`, `is_tv_held(key := "")`, `is_tv_frozen()` — the window is frozen while
  the GM's own Freeze (`tv.freeze`, unchanged API `set_freeze`) OR a hold is on; the session holds `"fit"`, so the GM's
  state is exactly back afterwards (frozen with the GM's picture, or live). The whole window freezes, also while it shows
  the TV level view. A player display opened during a hold freezes after its first frame.
* **Grid switches (M10)**: `PlayItems.grid_over` {visible?, tv_visible?} (a MISSING key = the map's own value) —
  `grid_shown()`, `grid_on_tv()`, `set_grid_switches(changes)`, `toggle_grid()` (map menu "Show grid  ⇧G", key ⇧G),
  `toggle_grid_tv()` ("Grid on TV"; switching it on also shows the grid). Only the drawing (`MapView.set_grid_override`, also
  on the TV level view through `apply_to`); doc.grid, the map file, alignments and snapping never change. One undo step;
  state.json `items.grid_over`; snapshots / undo / redo, live reload, scene switch (cleared on unload).
* `Play.map_picture_changed` — an alignment / an image override / the grid switches changed: Remote bumps `map_rev`.
* **Review fixes (KEY fitplay-fix, docs/reports/wave11-fitplay-fix.md):**
  * a held picture scene (`Play.picture_hold`) is wrapped from its HELD item also in MapView's legacy grid-crossing
    step: `MapView.wrap_item` = `Play.shown_picture_item()` before every `set_map` (start, live reload, TV level view);
  * `PlayFit.target_at(map_pos) -> {kind, id}`: the map menu's "Align map …" works on the topmost MAP picture under the
    pointer — a map image, or a map object / scene item on the Maps layer, locked ones included — else the background;
  * a picture scene whose grid was hidden as estimated / unsure / unknown shows its grid after a scene alignment of its
    picture (same undo step, `PlayFit.grid_hidden_by_note`), and the grid note hides while the scene has an alignment
    override of the picture (`PlayFit.scene_aligned_picture`);
  * "Also save on the picture" is also offered for library map pictures PLACED on the Maps layer (scene items, map
    objects; `PlayFit.can_save_on_picture`): the uniform record goes onto the picture FIRST, the step is computed with the
    picture's new cells, a scene item keeps its look before the step (`PlayItems.rescale_quiet`, outside undo).

Tests: `tests/fitplay_test.gd` (A–O), TV pixel test `tests/fitplay_pixel_shot.gd`, screenshots `tests/fitplay_shot.gd`;
rewritten for the new flow: interact_test §7 / §9, interact_fix_test F1, integrate_w10_test D.

## Wave 11 (KEY iso): isometric maps in Play

On a map whose grid type is `"iso"` (2:1 diamonds, see map/README §45 for the metric):
* **Arrow keys** (D17) step one diamond: ← / → along the screen row (one diamond width), ↑ / ↓ to an edge neighbour in
  the row above / below, alternating so repeated presses run straight; squads and pictures alike (`MapGeo.step_cell`).
* **Token drops / drags** snap by size (`snap_center`: odd sizes in diamond centres, even sizes on vertices); while a
  token is dragged its N × N diamond footprint is outlined ABOVE the token (`PlayTools.footprint_preview()`, child node
  `_foot`, GM overlay only — pixel-tested never on the TV).
* **Measure**: the ruler counts diamond steps (5e); templates (circle, cone, cube) lie on the floor — a circle is a 2:1
  ellipse; their size label is the floor length ("Straight line" metric) because a screen-horizontal drag runs
  diagonally through the diamonds; save targets use floor distances.
* **Fog**: `Play.reveal_cells(pos, n)` — "Reveal here (3 cells)" and the phones' fog circle reveal a floor circle (an
  ellipse) on iso maps, a brush dab elsewhere (unchanged). iso-fix: the fog brush dabs a floor circle too (its pointer
  ring is the ellipse); vision, darkvision, lights and sounds are floor circles (map/README §45 "Radii are floor radii").
* **Several pictures + arrow keys** (iso-fix): one step for the whole selection (the lead's step), so a group keeps its
  formation on iso / hex rows. **Duplicates** (⌘D, menu) land on the next diamond to the right (one 5e cell; the screen
  offset (cell, cell) was three diamonds away). The **drag distance label** is drawn above the dragged token's art (by
  `_foot`, z 20; `PlayTools.drag_label_pos()`), on every grid type.
* **Placement** (random encounters, "near the party"): rings of diamonds around the anchor (`placement_positions`,
  `_encounter_spot` on the ground plane).
* **TV 1:1**: one cell = the diamond WIDTH (`PlayTvScale.for_map` → `iso`; the TV line of the map editor's Map settings (formerly the Map tab) says "1 cell (diamond
  width) = … mm"); the zoom chain is the same as for squares.

## Wave 12 (KEY multiselect, N8): several tokens and pictures at once

**Selection model** (`play/play.gd`, the selection part only):
* `Play.selected_tokens: PackedStringArray` = every selected token; `Play.selected_token` stays the PRIMARY one (the last
  clicked) for every single-token reader (token list, initiative, handles, ⇧+wheel, save targets). Signal
  `selection_set_changed` (the set changed) next to `selection_changed(token_id)` (the primary changed).
* The selection may MIX tokens and scene pictures (`Play.items.selected`): additive selections (⇧click, ⇧box,
  `PlayItems.select(ids, true)`) keep the other kind; a fresh picture selection (`select(ids)`) clears the tokens and
  `Play.set_selected(token)` clears the pictures (the old either/or rule, now only for fresh single selections).
* API: `set_selected(id)` (one token, "" = none), `select_tokens(ids, additive = false, primary = "")`,
  `toggle_token_selected(id) -> bool`, `is_token_selected(id)`, `set_selection(entries, additive = false)` (mixed
  `[{kind runtime | token, id}]`), `selection_entries() -> Array` (pictures first, then the primary token, then the
  others; only what exists on the shown level), `selection_size()`, `in_multi_selection(kind, id)`,
  `clear_selection()`, `prune_token_selection()` (level switch, undo, removed tokens).
* `PlayItems`: `group_movers(entries)` (unlocked members + their squads, no child of a moving parent),
  `selection_followers(lead_kind, lead)`, `set_entries_hidden(entries, hidden)`, `set_entries_locked(entries, on)`,
  `remove_entries(entries)` — each ONE undo step (multiselect-fix: removing only map-file tokens, which are not undoable,
  leaves no empty step and keeps redo); `deselect(ids)` (takes pictures out, the tokens stay); `last_copy_map` (original → copy of the last duplicate / paste);
  `_select_entries` selects every copy (tokens too); `nudge` on a mixed / multi-token selection moves every unlocked
  member + squads by the LEAD's step (hex / iso: the lead's neighbour) in one step, walls checked per token
  (`move_followers(…, blocked_msg)`).

**Input** (select tool, `PlayTools`):

| Input | Does |
|---|---|
| ⇧click on a token / picture | adds it to the selection or removes it — never a menu (fix: ⇧click on a picture opened its single menu) |
| ⇧click on a token standing in a doorway | selects the token (an EMPTY door keeps ⇧click = lock / unlock — also under a scene picture; multiselect-fix) |
| click on a member of a multi-selection | keeps the selection, opens the GROUP menu (also right-click / long press) |
| drag a member | moves the whole selection + squads: ONE undo step; walls checked per token (a blocked follower stays; a blocked lead refuses the drag as for squads) |
| ⌥drag a member | duplicates the whole selection (copies selected, one undo step; Esc removes the copies); ⌥drag on a player character refuses the whole drag with the reason and keeps the selection |
| drag on empty map space | box select (centre inside or enclosed); ⇧ adds, ⌘ includes locked items (D10; a ⌘press that selected a locked item turns into a box when dragged); hidden fixed layers never; Esc cancels |
| arrow keys | the whole selection one cell (square / hex / iso neighbour of the lead), one undo step |
| H / ⌫ / Esc | hide / show all (one step) · remove all after ONE confirmation · clear tokens and pictures at once |

**Drawing**: a dashed ring on every selected token, outlines on every selected picture; the rotate handle and the token
corner handles only when exactly ONE thing is selected; a picture-only selection keeps its wave-10 frame handles (D4), a
mixed selection gets rings only. The live box is drawn with a preview ring on everything it will select (GM overlay).

**Group menu** (`PlayActionMenu` kind `"multi"`, `open_item("multi", "", …)`): header "N selected" (+ "n tokens · n
pictures"), HP −5 / −1 / +1 / +5 on each token, conditions (a chip is on when every token has it; a click sets it on all,
or removes it from all), "Form a squad (N)" / "Join squad “X”" / "Leave squad …" with the REAL selection,
hide / show, lock / unlock, "Add to initiative (n)" (tokens already in it are skipped), "Center the TV on the
selection", "To layer …" (chips; tokens only: Characters / Mounts / Attachments), Duplicate ⌘D, Copy ⌘C, "Remove n …"
(one confirmation, `PlayActionMenu.confirm_remove`). multiselect-fix: "To layer" on a selection with tokens that cannot
become pictures (map-file / character tokens → Maps / Props / Notes) moves the rest in one step and keeps those tokens
selected and on their layer, with a toast saying why (`PlayActionMenu.group_to_layer(ents, frame) -> int`,
`PlayItems.layer_refuses(e, frame, char_mode)`, `PlayItems.can_become_picture(t)`). Map changes are one undo step each; HP and conditions go through the
initiative / character sheets like the single token's rows (not on the undo stack, as before).

**Outliner**: `PlayOutlinerSource.selected_keys()` lists every selected token and picture (map → outliner);
`select_items(entries, additive)` pushes the whole outliner multi-selection to the map (tokens AND pictures, outliner →
map); `select_squad(name)` selects EVERY member.

**CHANGED SHORTCUTS (wave 12, Play select tool)**

| Input | Before | Now |
|---|---|---|
| ⇧click on a token | selected only that token | adds / removes it (multi-selection), no menu |
| ⇧click on a token in a doorway | locked / unlocked the door | selects the token (an empty door still locks) |
| ⇧click on a picture | added it and opened its menu | adds / removes it, no menu; tokens stay selected (mixed) |
| click on a selected token / picture while several are selected | single selection + its menu | keeps the selection, group menu |
| left-drag on empty map space | nothing (D9: never pans) | box select (⇧ adds, ⌘ includes locked) |
| Esc | pictures first, then the token | clears everything at once |
| H / ⌫ / arrows / ⌘D / ⌘C / ⌘X / ⌥drag | the pictures OR the token | the whole mixed selection (⌫ asks once) |

Tests: `tests/playmulti_test.gd` (A–L, through the real input of a play view); screenshots `tests/playmulti_shot.gd`.

### Token art and conditions (token art packages)

* **Token pictures:** Play's tokens get their picture from their source through `TokenArt` (`people/README.md`):
  `token_from_character` and `spawn_entry` apply it, `_load_scene` re-resolves on load and `Play.refresh_token_art`
  follows live source changes (redraw + save). "Replace image" sets a picture of the token's own (`art_own`); its undo
  step also records `art_crop` / `art_own` / `art_src` (`PlayItems.TOKEN_ART_KEYS`; a key that was missing is erased again).
* **Conditions:** labels, menus and chips read the catalogue of the running campaign's world (`conditions/README.md`);
  chips show at most 24 characters (`Conditions.chip_text`, full name in the tooltip) with auto-translate off.
  `_sync_pc_combatants` copies a sheet's conditions AND its `hp` / `hp_temp` / `hp_max` into the combatant, so the
  initiative mirror never writes stale HP back. "Concentration" is the combatant's flag, never a list entry
  (`PlayInitiative.take_concentration`, also for older saved states); the sheet's list mirrors it and
  `Play._same_conditions` ignores its position.
* **TV level view:** `PlayTvLevel.start` copies the main view's animation switch; `PlayView.set_animations` forwards it
  while a level peek runs. Tests: `tests/play_review_c_test.gd`, `tests/conditions_test.gd`, `tests/token_art_test.gd`.

### Walk tool and passages (December 2026)

Key **S**. Click a figure = pick it (⇧ adds / removes), click the ground = the picked figures walk there at once, hovering shows
the way. Snapping as for a drag (⇧ / ⌘ = the very point). The select tool is unchanged.

* **Who sees it:** way, targets, length and marks are drawn on `MapView.tool_overlay` (LAYER_TOOL), the pills are a Control on the
  GM's MapView. Neither can reach the TV, its level view, the loupe or the phones; players see the figures walk, nothing else.
* **Ways** come from `MapRoute` (`map/map_route.gd`): around walls, closed doors and hostile figures, across allies, nobody ends on
  an occupied place. Formations `spread | keep | file | pairs` (setting `play_walk_formation`), speed 1–15 cells/s
  (`play_walk_speed`). The part beyond the slowest figure's walking speed is orange (sheet, creature or NPC stat block; not
  known or a map unit like miles = no mark). It is a mark only.
* **Walking:** the drawn figure moves every frame (`MapView.step_token`), its real place follows at most every `STEP_MS` (40 ms) with
  `move_token`: sight, light, sound, fog, triggers and autosave work as for any move. The walk of a single figure is no undo step, like a drag; for groups see "Squad pictures".
* **Stops:** `Play.flow.stop_point(id, from, to, step)` gives the first place inside an area whose enter trigger would react now
  (auto / confirm, not used up or silenced); the figure and its group stop there. Doors, walls or figures that change: a new way,
  or stop. Esc stops, a click sends them elsewhere. A drag, another move, removal, a level or scene change ends the walk where the
  figure is. `PlayTools.is_busy()` is true meanwhile (a live reload waits).
* **Passages:** a click on a pill walks there and asks once for the whole group (`asked` → `PlayActionMenu.open_ask`); if they stand
  there already, it changes the level at once. Passing over asks nothing. They land beside the passage on free places
  (`landing`), with one level-follow decision for all (`PlayLevels.move_group`). A pill moves aside while a figure is near it.
  `PlayTools` switches MapView's own stair badges (gizmo "stairs") off in Play; the map editor keeps them.
* The quick bar's "Animation" switch also stops the pills' pulse.
* **Hidden figures** (hidden themselves or on a layer the players do not see) never change the way, the end or the landing of
  figures the players see: a detour would give them away. The GM's preview marks and names them. Hidden figures avoid everybody.
* **In the dark:** for the party's figures the same goes for every enemy and neutral figure the players cannot see right now (dark,
  round a corner, in the fog, under a roof): `in_the_dark(t)`, which asks `MapView.token_seen_by_players` = what the TV shows. With
  the fog off only the hidden flag counts. In manual fog only revealed places are seen.
* **Comes into sight:** after every real step the walk looks whom the players see now (`_look_out`). An enemy who was in the dark
  until then stops the party's whole group (settling as at a trigger, never on him); the GM gets one message ("… comes into
  sight", as soon as the group stands) and a mark for `SPOT` seconds. Once per enemy and walk; whoever was seen at the start, is hidden, defeated, neutral or put
  into plain sight by the GM stops nobody. The next walk leads around him, also when the last half cell hid him again (`_met`).
  Near somebody in the dark a fast walk takes real steps of at most `PEER` cells, so nobody is jumped over.
* **Where they stop then** (`_fall_back`): the one nearest to him takes the nearest free place, nobody goes past him or past
  the others towards him; in a corridor the rest goes back the way it came (`MapRoute.retreat`). The last step of a walk counts
  too: at a passage the message then comes instead of the question (a click on the passage changes the level at once). On the
  other level nobody lands on an enemy, seen or not – only those hidden by the GM are ignored.
* **On the way** only figures whose way is no longer open (`MapRoute.check`) look for a new one, one per frame. An enemy that
  walks counts at the place he is heading for. Who drops out of a group leaves the others and their stair question alone.
* **Squad pictures** get their real place together with the leader's (`PlayItems.carry`). A walk of several figures or with
  pictures is one undo step taken at the start; a single figure's walk is none (as for a drag). Steps made meanwhile hold the
  walkers' places too (`PlayItems.on_the_way`).
* **Question:** it closes when one of its figures moves, and waits while the GM has another menu open. Esc in another tool ends
  that tool's unfinished shape first.
* **Footsteps** (`PlayWalk.steps` = `PlaySteps`): `begin()` at the start of a walk, `moved()` in `_move_all`, `rest()` when nobody walks
  any more. Off, volume and "also visible NPCs and enemies" are app settings, changed in the button at the end of the option bar
  (`PlayStepsMenu`) or in "Grounds & footsteps" (library/README) and heard at once. The menu says which ground the picked
  figure stands on and why nothing is heard (snow cover without snow sounds: the ground below is heard, `GroundMap.sounding`); where no ground is set, its main button leads to the picture under the figure (step 4 of
  "Prepare map") or to the map settings. A mount counts as a player character while it carries one. Drags and arrow keys make no steps.
* **Texts:** pills and the length keep off each other and the quick bar.

Tests: `tests/play_walk_test.gd` (real input events), `tests/play_walk_shot.gd` (`"s"`: gm pictures, tv pixel comparison, perf).

### When the player display is drawn (performance package 3, December 2026)

Two pictures, two gates of one class (`PlayPictureGate`, pure rules with their own counters; `PlayWindow._before_draw` asks
both for every frame the app draws):

* **The map picture** (`PlayWindow.picture`, the player viewport). Rendered only in frames in which it can have changed:
  * `CHANGE` — somebody called `PlayWindow.world_changed()`: the map's signals (`_watch`), Play's (`Play._wire_window`), the
    players' camera, the size, a click or a drag step on the live map (`MapView.map_input`), the shared draw layer (`Play._watch_shared`),
    `PlayWeather` for every weather step. Every frame for 500 ms and at least 4 frames. Among the map's signals:
    `token_look_changed` (only the look of a token changed: a character sheet edited on a phone, token art, the condition
    catalogue) and `players_light_changed`, which is brief (`PlayWindow.light_changed()`): a side effect of the GM's own
    camera that one picture shows in full. It does not make the picture hot; it comes with the next picture, 250 ms after
    the last one at the latest (a pan of the GM can tell it many times a second where the players see more shadow lights than
    `MapView.max_shadow_lights`; `MapView.players_shadows_first` ends that at the price of the GM's own shadows).
  * `MOTION` — something moves without telling: `Play.is_picture_moving()` (`PlayWindow.moves`; the Play view answers for its
    tools: an interaction runs **and** a mouse button is held, or a figure walks), a fog mask or a sight still being worked out, a
    video with more than 30 frames per second in the players' part. Every frame, and hot like a change when it ends (a cancelled
    drag snaps back without a signal). An interaction that only waits for the next click (an open fog polygon) is busy for the
    live reload (`Play.is_interaction_busy()`), but not motion.
  * `AMBIENT` — only decoration is animated **in front of a players' camera** (`MapView.players_animation()`): every 29 ms at most,
    the app's own rate for decoration. A torch only the GM sees does not count. While the app itself is held at that rate (nobody
    touches it, `Engine.max_fps` = `App.AMBIENT_FPS`), every frame it draws carries the picture.
  * `NET` — the safety net for what nobody told: 250 ms; 1000 ms while frames follow one another, nothing was told for 2 s and
    the Library loads nothing. When the app goes quiet the picture is made up after 250 ms (`_late`); a frame that comes after
    such a pause carries its picture itself (no second frame of the app is forced for it).
  * Frozen, or behind blackout, pause or calibration screen: never, whatever is told.
* **The window's own picture** (`PlayWindow.surface`: the stage with map picture, strips, screens, handouts). Drawn and sent to the
  display only when a layer of the stage redrew, moved, was shown or hidden (`_watch_stage` hears every node of the stage and what
  joins it), when the map picture was rendered, while a layer animates (it processes: `PlayFx`, `WeatherFx`, `DiceTvOverlay`) or a
  handout is up, and every 250 ms as its net. `PlayWindow.stage_rest = false` draws it with every frame again.

What only the GM does (a menu, the mouse, the GM's own camera with the display in "free", an animation in a panel, a flickering
light outside the players' part) leaves both at rest.

**New code:**
* Something the players see changes without one of the signals above → call `Play.window.world_changed()`.
* Something moves on the map over several frames without signals → make `Play.is_picture_moving()` true for that time (a
  new tool state without a held button: add it to `PlayView._picture_moves`).
* A token is redrawn without a move → `MapView.token_look_changed` (every path through `_refresh_token_node` tells it).
* A new layer on the stage that animates → let it `set_process(true)` while it does (and `false` after), or call
  `PlayWindow.stage_changed()`. Changes of `modulate`, rotation or a shader's own clock tell nobody.
* The players' camera moved → `Play.tv_view_changed` (the dashed frame, the tablets). `Play.tv_changed` is the display's **status**
  (mode, zoom by hand, rotation, covers, options, resolution) and no longer comes with every camera step in "follow":
  listeners that draw the players' rect connect both.
* Freezing copies the picture on the graphics card (`_freeze_copy`), nothing is read back. A thaw before the copy's frame
  takes the waiting callback away again (`_freeze_drop`), so freeze, thaw, freeze between two frames is safe.
  `set_frozen(on, as_it_stands)`: the GM's Freeze (`false`) shows a picture at rest. When the map picture was resized in
  the same turn (the end of "coarser while moving", another resolution chosen just before) it has no pixels yet
  (`_vp_is_blank`), and a copy made then was black for the whole freeze: the map renders one more picture, the one that
  frame would have shown anyway, and the copy is made from it (`_freeze_owe`). A tool's hold (`true`) never renders
  again: the tool changes the map in the same turn, and the players keep the picture of the last frame.

Tests: `tests/play_picture_test.gd` (the rules, every change with the net off, GM-only work, covers, the window, levels, video),
`tests/play_speed_test.gd`. Measuring: `tools/perf.sh res://tests/review_perf_tv_rest.gd 480 R_PARTS=counts R_AB=1` (also `gaps`,
`stage`, `freeze`, `edges` = a sparse GM-only redraw, an open fog polygon, decoration while the GM is idle, and `oracle` = no
resting picture is ever stale, compared with a forced fresh one).

### Scene load: one read of the map file, the base of a live reload without its JSON text (performance package 5, December 2026)

* **One read.** `SceneMigration.on_open(scene, seen)` reads the map file to see whether it still holds figures or areas.
  When it is clean, `seen` holds that document and `_load_scene` hands it to `_compose_running(map_id, raw)` →
  `scene_map_doc(..., raw)` → `SceneMapOps.compose(scene, id, raw)`, which read the same file a second time before
  (27 ms for a 1.8 MB map). It is handed on only inside that one call and only when no migration is due; nothing keeps
  it. A scene without an overlay takes the document as it is (no second read, no copy).
* **The base of a live reload.** A live reload first asks whether the library really changed (`Library.item_changed`
  also comes for a tag, a rename, a save without a change). Until this package Play kept the JSON text of the loaded
  document for that (`map_signature()`: 26 ms for the large map at every scene load and again at every check). For a
  map file it now keeps `_lib_base`, a `PlayReloadBase` (play/play_reload_base.gd): a **private deep copy** of the
  loaded document (6 to 7 ms at the load), compared with Godot's deep `==` (about 2 ms), plus `signature_files()`
  (stamps of the painted masks, the overlay's MD5). `==` is exact for values and types; unlike the text it does not
  mind the order of keys or `-0.0`. A picture or video keeps the text of `map_signature()`.
  **Do not make the base from `Play._lib_doc`.** `_lib_doc` is the base of the three-way merge and other code reaches
  it: `MapLevels.data_of()` fills missing defaults of a level into it in place (`PlaySceneKeep._find` from the map's
  menu, `PlayItems`). A first build of this package made the text late from `_lib_doc`; on a map file with older level
  data that reloaded the running scene once for nothing (a "Map updated" toast, a GM peek ended).
  `tests/scene_handover_test.gd` E holds that case.
* **Fog and sight before the picture.** `tests/scene_change_fog_shot.gd` (windowed, `tools/perf.sh`) reads the players'
  window back in every turn of the main loop during scene changes, Play starts and a live reload, on two scenes where
  the room to hide in the new scene is the room seen in the old one. No frame may show the new map there. It found no
  such frame before or after this package, so the display is not held during a change. Run it after any change to the
  load order, the fog mask or the sight.
* Measured on the stress scene (4000 objects, 1.8 MB map file). Before the package: a warm Play start 316 to 336 ms,
  a change to that scene 363 to 379 ms (the call; fog and sight are settled two frames later). As built (three runs):
  a warm start 273 to 293 ms, a change 296 to 327 ms. A live-reload check with nothing changed: 96 to 105 ms before,
  70 to 77 ms now; the first check after a scene start 88 to 117 ms (it is slower than the later ones in every build:
  the first heavy work after seconds of rest). What is left of a start is the build of the map view
  (`MapView.set_map`, 123 to 131 ms), the composition (42 ms), one read of the map file (27 ms), the base of the live
  reload (7 ms) and the first sight and lights (25 to 28 ms). Under 200 ms is not reached on this map; an ordinary
  scene (200 objects) changes in 101 to 128 ms.
* Driver: `tools/perf.sh res://tests/review_perf_save_load.gd 300 P5_PARTS=scene,reload` (cold start, warm starts,
  changes both ways, the parts one by one; `reload` = the first three live-reload checks after each of six starts).
  Tests: `tests/scene_handover_test.gd`.

## Fight tab and turn strip

* **Three states.** No fight: "Who takes part?" (rows of `CombatStart.candidates()`, difficulty, "Start a fight").
  Fight: "Order" or "All figures", the bar with target, number, damage / heal / condition below. Ending: loot, take
  defeated enemies off the map; the fight runs until "End the fight" is pressed there.
* `PlayView.open_combat_start(ids)` (key I, menu, triggers) brings the panel "Kampf" to the front (folded side: its drawer) and prepares it. Only a campaign
  without the combat module, which has no such tab, still gets the window `CombatStartDialog`.
* **Target** = the figure clicked last (row or map), also one outside the fight; at the start of a turn it is the
  current figure. Damage rolled with an attack button never goes to the attacker: first click on the target.
* **Conditions with a duration**: `cond_rounds` of a combatant (key -> rounds left, no key = no end), counted at the
  start of the figure's own turn and given back by "previous turn". At 0 the row says "ends"; the GM removes it.
* **Undo of hit points**: `PlayInitiative.hp_log` (newest first, 20 entries, this session only), `Play.undo_hp(i)`.
* **The strip** reports its height (`reserved()`, signal `placed`); the view moves what stands at the top of the map
  below it. The players' display does not use it.

## Evening helpers (31 December 2026)

* **Undo** (`PlayHistory`): watches `Play.mark_dirty()` instead of being told; SETTLE seconds after a change, never while a
  mouse button is held, the difference to the state before becomes one step with a name. Covers figures, fight, fog,
  doors, lights, areas, sounds and markers on the map, placed pictures, light. Not: sound, weather, calendar, player
  display, handouts, dice. ⌘Z / ⇧⌘Z, the arrow in the header lists the steps.
* **Dropping** (`PlayDrop`): figures from the compendium, NPCs, spells (template), sounds, handouts, wiki pages onto the map; conditions,
  items and loot onto a figure (map, "Tokens", fight). New figures are hidden: ⌥ = the players see them at once, ⇧ = one
  instead of all of an entry.
* **The next turn** (`PlayTurnFollow`): selects the figure, brings the map there when it is not in sight
  (`play_follow_turn`), says once what has to be thought of (`play_turn_notes`): a condition that ends, a death save.
* **Death saves** (`PlayDeathRow`) are the sheet's own numbers. A blow against a character at 0 counts as a failure.
* **Evaluation** (`PlayFightRecord` → `PlayFightReport`): damage counts for the figure whose turn it is; hidden figures stay
  hidden in what the players may read. Kept with the log entry "Combat ended".
* **Who is here today?** (`PlayAttendance`): once an evening, later in the ⋮ menu. Who is away has no figure, no turn, no share
  (`CampaignOps.present_of`).
* **Break** (`PlayBreak`): pause screen with the time left. Picture and sound: see "The pause screen". **Used last**: `PlayRecentFigures` in "Tokens", `LibRecentStrip`
  in every asset browser. ⇧⌘T opens the tab closed last.
* "?" opens the introduction (`intro/`); its last page lists all keys (this was `PlayShortcuts`).

## Enemies panel and dragging figures (31 December 2026)

* **`PlayEnemiesPanel`** (panel "Enemies"): `EnemyFinder`, the saved groups and `EnemyPickCard`, as in the scene editor. Dragging puts the figures
  where the pointer is, the button around the middle of the GM's view; hidden or not, into the running fight or only on the map. Figures get the
  hit points and armour class of their stat block.
* **`FigureGhosts`** (`Play` and scene editor): figures that are about to stand somewhere, in their real size on their cells, while something is
  dragged over the map.

## The pause screen (31 December 2026)

* **`PausePics`**: which pictures there are (picture style in use, area `breaks`, and the GM's own from the Library), which may come, clock (corner, strip,
  middle), movement, sound. Setting `play_pause`; a world can have its own choice (`world.settings.pause`). By default each pause takes one at random.
* **`PlayPause`** (child of `Play`) loads the next picture beforehand, plays its sound during a pause and turns the rest down; `PausePainter` draws it for the
  players' display and the preview; `PauseDialog` is the window to choose ("Break" in the display menu, Settings → Player display, world window).
* The sounds in `assets/sounds/breaks` are made by `tools/build_break_sounds.py`; any sound of the Library can take their place for a picture.
