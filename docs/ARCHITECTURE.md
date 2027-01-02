# Table Imp — Architecture & module contract

Desktop tool for Dungeon Masters running **in-person** games (TV table). Godot **4.8**, GDScript only,
For macOS and Windows; everything that differs is in `core/platform.gd` (see "Systems"). UI source language: **English**, German is a translation (see §6e i18n). Code, comments, identifiers: English.

Read this file fully before writing code. The foundation (everything listed under "Foundation") is
finished and tested; build on it, do not re-invent it.

## 1. Layout & ownership

```
project.godot            autoloads + settings            (foundation — do not edit; ask in your report)
core/                    Store, Model, App, Http, Campaigns, Notes, Frontmatter   (foundation)
ui/                      UI kit, AppTheme, Markdown, MarkdownEditor, icons          (foundation)
app/                     main shell, view registry, dashboard, settings             (foundation)
tools/                   check.sh, godot.sh, check.gd, smoke.gd, test.gd, shot.gd   (foundation)
docs/research/*.md       verified research reports (features, formats, APIs) — READ the ones for your module
library/                 Library autoload, library view, AssetPicker, importers (zip, dungeondraft_pack, uvtt)
video/                   VideoTools (ffmpeg conversion) + VideoPlayback (texture player) for animated maps
map/                     map engine: MapView, walls/vision/fog/lights/sounds/tokens, composite runtime, UVTT io
editor/                  map editor view (tools, inspector, undo)
asset_editor/            composite asset editor view
campaign/                campaign → session → scene management view
people/                  NPC store + form, character sheet host, player form + PlayerWindow (the people view is gone: wiki merge)
notes/  sync/            NotesOps / NoteImages helpers (the notes view is gone: notes are wiki entries) + NotesSync autoload and providers
market/                  marketplace view, source adapters, Downloads autoload
compendium/              Compendium autoload, source manifests/presets, compendium view
play/                    Play autoload, play (GM control) view, player display window
enemies/                 enemy data (EnemyDB), enemy form, random encounter generator (Generators → Encounters); the bestiary is the compendium's Monster area
dice/  journal/  gen/    dice roller · session log (SessionLog autoload) · random generators view (wave 7)
weather/                 map weather: core, mask, layer, sounds; `Play.weather` decides, a scene starts with `scene.weather` (see weather/README)
calendar/  remote/       campaign calendar + weather · tablet remote / player phones (Remote autoload) (wave 7)
intro/                   introduction to every view ("?"): pages, moving pictures, "Show me" – see intro/README
gfx/                     `GfxSettings`: the values of Settings → Graphics & performance, profiles, applying (see §6q, gfx/README)
rules/                   rules engine of the character sheet (RuleSet, RuleSets, CharCalc, CharBuild, …) – see §6o
sheets/                  character sheets: templates, doc model, migration, session, views, widgets, assistants – see §6o
tests/                   test scripts (one sub-file per module: tests/<module>_*.gd)
```

**Each module agent writes only inside its own folder(s) + `tests/`.** Never edit foundation files or
other modules. If you need a foundation change, work around it and say so in your final report.

## 2. Foundation API (read the source — it is short and documented)

| File | What |
|---|---|
| `core/store.gd` `Store` | JSON/text atomic IO, dirs, `new_id()`, `slugify`, `trash`, converters `v2/arr/points/color/color_str/i/f` |
| – reading | `Store.read_text_checked(path)` → `{ok, text, error}`: never write a file back when `ok` is false. `Store.read_failed(path)` after `read_json` = the file exists but is empty, damaged or unreadable |
| – writing | `write_json` / `write_text` / `write_bytes` / `write_guarded` → bool. With `retry` (default on for JSON and text) a failed write of a workspace file is kept, shown as one notice and tried again; pass `false` where the caller reports the failure or takes it back. `forget_pending` / `move_pending` before a direct delete / after a direct rename |
| – tasks | `Store.spawn(job)`, `await Store.run_async(job)`: joined on quit; last argument `high_priority` only for short work somebody waits for. Long jobs check `Store.quitting()` between files. `MapTasks` (map/) only for map work: the editor joins it when it saves. PNG masks and fog: `MapTasks.save_png` / `write_png` (atomic, newest wins) |
| `core/app_assets.gd` `AppAssets` | the standard files in `assets/` (textures, icons, sounds, designs, app icon, data; guide: `assets/README.md`): `at`, `files`, `find`, `image`, `audio`, `text`, `data`; missing or broken = empty value + one warning. Never write `res://assets/…` reads by hand; tests use `use_root(dir)`. Pictures and SVG ship as they are (`tools/keep_assets.sh`, runs before every import / export) |
| `core/safe_zip.gd` `SafeZip` | every ZIP the app writes: checked, then renamed over the target; always call `finish()` |
| `core/models.gd` `Model` | **Schema source of truth**: factories for every document (campaign, session, scene, handout, encounter_entry, player, character, library_item, map, grid, map_image, map_object, wall, light, sound, token, region, drawing, map_note, composite, component, creature), constants (wall presets, sense levels, door states), `Model.fill()` |
| `core/app.gd` `App` (autoload) | `workspace`, `App.ws(...)`, `cache_dir()`, `get_setting/set_setting`, `navigate(view, args)`, `toast(text, kind)`, `set_continuous(key, on, ambient)`, `keep_smooth(seconds)` (§4b), `is_headless()` |
| `core/http.gd` `Http` (autoload) | `await Http.fetch(url, opts)`, `Http.json(res)`, `Http.text(res)`, `await Http.get_json(url)` — polite per-host delay. `picture: true` = the pictures' own, faster queue per host (`picture_wait_ms(url)`); `max_bytes` breaks a larger answer off |
| `core/campaigns.gd` `Campaigns` (autoload) | CRUD + cache for campaigns / sessions / scenes / players / characters, `changed(kind, id)` |
| `core/notes.gd` `Notes` (autoload) | Markdown notes with frontmatter (`dmc_id`…), `list_notes`, `get_note`, `create_note`, `save_note`, `delete_note`, `parse`, `compose`, `rescan`. `save_note` → bool; `get_note` → {} for an unreadable file; `blank` = true on a note whose file is empty now (take nothing over from it); `unreadable_files()`. `revision` grows with every change of the index (for caches). `list_notes()` gives shared entries: read only |
| `ui/ui.gd` `UI` | factories: labels, buttons, inputs, layout, `header`, `empty_state`, `form_row`, dialogs (`confirm`, `prompt`, `dialog`, `alert`, `pick_file`, `context_menu`), `icon(name)`; wave 8: `option_set_items(o, items, selected)` (refill an OptionButton in place), `cmd_pressed(e)`, `is_cmd_key(e, key, shift, alt)`, `is_duplicate_key(e)`, `reveal(path)` (show in Finder; not `OS.shell_show_in_file_manager`) — every Cmd shortcut tests EXACT modifiers (⌘D ≠ ⌘⇧D) |
| `ui/theme.gd` `AppTheme` | colors (`AppTheme.ACCENT`, `SURFACE2`, …), `AppTheme.sb()` styleboxes, type variations; real bold/italic theme fonts (`AppTheme.styled/is_bold/is_italic`, wave 8) |
| `ui/markdown.gd` `Markdown` | `Markdown.to_bbcode(md)`, `Markdown.summary(md)` |
| `ui/markdown_editor.gd` `MarkdownEditor` | reusable editor + preview control |
| `app/views.gd` `Views` | view registry + navigation args per view |

Module autoloads registered in `project.godot` (stubs exist — **keep their public API**, replace bodies):
`Library` (library/library.gd), `Compendium` (compendium/compendium.gd), `Downloads` (market/downloads.gd),
`NotesSync` (sync/notes_sync.gd), `Play` (play/play.gd). Also `AssetPicker.pick()` (library/asset_picker.gd).
You may ADD public methods/signals; never remove or change existing signatures.

## 3. Data model rules

* All user data = plain files in the workspace (`App.workspace`): JSON documents, Markdown notes, binaries.
  Workspace layout: `campaigns/`, `people/`, `library/`, `notes/`, `compendium/`, `market/`, `cache/`.
* Documents are Dictionaries from `Model.*` factories. After loading, `Model.fill(doc, Model.x())`.
  **JSON numbers are floats** → `int(...)` / `Store.i()` where ints are needed. Vectors are `[x, y]` arrays
  (`Store.v2`, `Store.arr`), colors `"#rrggbb"` strings (`Store.color`, `Store.color_str`).
* Units: map positions = px in map space; distances/radii (light, sound, vision, token size) = **grid cells**;
  composite component positions = cells relative to asset origin; image art is authored at
  `Model.ASSET_PPC` (256) px per cell unless `item.meta.ppc` says otherwise.
* Never block the main thread with heavy work: decode images / scan folders / parse big files on
  `WorkerThreadPool`, hand results back with `call_deferred`. Never do network IO synchronously.

## 4. UI rules

* Views are built **in code** (`extends Control`, build in `_ready()`), no `.tscn` per view. A view may
  implement `open(args: Dictionary)` and `handle_files_dropped(files) -> bool`.
* Use the `UI` kit + theme variations everywhere so the app looks uniform. Standard page:
  `UI.margin(UI.vbox([UI.header("Titel", [actions…]), content]), 20)`; master/detail with `UI.hsplit`.
* **HiDPI:** there is no viewport stretching. Every hard-coded pixel size must go through `UI.s(px)` /
  `UI.sv(x, y)` (theme, fonts and icons are already scaled).
* English, concise UI source texts wrapped in `tr()` / `I18n.t()` (§6e). Empty states via `UI.empty_state`. Destructive actions via `UI.confirm`.
  Feedback via `App.toast`. Keyboard: Cmd on macOS (`UI.cmd_pressed(e)`); shortcuts with exact modifiers (`UI.is_cmd_key`).
* Windows: `embed_subwindows=false` → dialogs/popups are native windows; create them through `UI.*`.
* Performance: the app runs in **low-processor mode** (redraw only on change). Anything continuously
  animated must call `App.set_continuous("key", true)` while visible/active and `false` afterwards.
  Lists with many entries: `ItemList`/`Tree` for a few thousand rows (they lay out ALL rows again on every row change);
  the library (100,000+ entries) uses `LibGrid` (library/lib_grid.gd, only visible rows exist) + lazy thumbnails; never build
  thousands of Control nodes. Debounce search inputs and saves. Pause processing when hidden. More in §4b.

## 4b. Speed: shared rules (December 2026)

* **Redraw.** `App.set_continuous(key, on, true)` = *ambient*, decoration only (flicker, water, weather, video up to 30 fps):
  while nothing else moves the app draws 30 pictures per second. One key without `ambient` lifts that for the whole app, so
  use a separate key for camera glides and the like. Input in any window gives the full rate by itself; a tween or glide that
  starts without input, and loops that build something over frames, call `App.keep_smooth(seconds)`. Godot switches `_process`
  on when a node becomes ready: call `set_process(false)` in `_ready()`, not only in `_init()`.
  Two values of Settings → "Graphics & performance" sit on top (only `GfxSettings` writes them; 0 = the rules above):
  `App.frame_cap` is the most pictures a second the app draws at all and takes the place of "the full rate";
  `App.ambient_slow` (15) is the rate while EVERY active key is ambient and was set with the fourth argument
  `slow_ok = true` (flicker and water of a map; weather and videos do not pass it and keep 30). `Engine.max_fps` is
  still written in `core/app.gd` only. `App.is_calm()` is unchanged.
* **Player display.** `PlayWindow` renders the map only in frames in which it can have changed, and draws its own window only
  when its stage changed (`PlayPictureGate`; play/README, "When the player display is drawn"). Code that changes the map without
  one of the signals in `PlayWindow._watch` / `Play._wire_window` calls `PlayWindow.world_changed()`, a new layer of the stage
  that animates processes while it does or calls `stage_changed()` (else the display follows up to 250 ms late, the map up to a
  second while the GM works alone). A tool that moves something on the map over several frames answers
  `Play.is_picture_moving()` (narrower than `is_interaction_busy()`: a tool that only waits for a click moves nothing). What
  only the GM sees or does must not reach either. `Play.tv_changed` is the display's
  status; the players' camera tells `Play.tv_view_changed`. Clouds and fog: `FxLowPass` (half resolution); `WeatherFx.frozen` =
  standing still.
  The map picture has its own resolution (`PlayRenderScale`, chosen per display, default: the panel's own pixels): everything
  outside `PlayWindow` works in logical pixels (`Play.tv_zoom()`, `tv_view_rect()`, `PlayWindow.get_zoom()` / `view_rect()`);
  only `PlayWindow.cam` and `player_viewport()` are in picture pixels. Never write to that camera or viewport from outside.
  Running log of the performance work: `docs/PLAN-performance.md`.
* **Map.** Many items at once: `MapView.add_items / update_items / move_items(kind, items)` (documents by reference; `move_items`
  only after position, rotation, scale or mirroring). Sight is kept per source: walls and doors change only through
  `MapVision.set_walls()` / `update_walls()`. Sight of several sources runs on worker threads (performance package 4,
  `map/README.md` §6a): the real sight is still complete when `flush_updates()` returns (only a door lets the sources it
  reaches follow from the background, and only with the picture of the very place they stand at); only a look ahead of
  a drag may lag, and then shows a true picture of an earlier place of that gesture — when in doubt, hide rather than
  show. Segment
  lists that were handed out are never changed in place (jobs read them): replace the list. A wall changed in place
  patches only its own pieces (`MapWalls`, §5a). A view hidden for 3 minutes shrinks its viewport: use `view.size` and
  `view.get_view_rect()`, never the size of `get_map_viewport()` or the camera's own rect.
* **Editors.** `MapEditorView.doc_rev` for caches over the document, `notify_moved()` for pure moves. `EdHistory` keeps 200 steps
  and about 128 MB (at least 5 steps); large pictures go in as `EdFogShot`, single values with `add_value()`.
* **Dragging.** What is dragged takes the newest position of the pointer in EVERY frame; its place is never spaced out. Only
  what follows from the place may wait or come less often: sight (a look ahead — `MapView.hold_sight` / `look_ahead` in the
  editors, `drag_token` in Play; nothing is explored and nobody is told before the release, switch `MapView.live_drag_vision`),
  dear rebuilds (then one frame follows, `MapEditorView.move_outline()`), link feedback (parents collected once per drag,
  `MapLinkDrop.parents_for`). The shared move of the editors: `editor/README.md`, "Moving items"; `EdMoveFollow`.
  Whoever holds the sight must let go on EVERY way out of its gesture, also when the release of the mouse never arrives
  (the next press ends the gesture); the rotate / scale handle of the select tool follows the same rule.
* **Pictures.** `Library.request_texture(id, cb, max_side, high_priority)`: pass `max_side` when the original pixels are not needed
  (take the original size from the item's meta, not from the texture); high priority only for a visible map.
  `request_thumbnail`: newest frame first, within a frame in the order of the calls, so ask for visible rows first. Behind the
  start screen: `StartMap.map_side(screen)`, the same in every place (one decode). Files: `RichImage.texture_async(path, small)`.
* **Wiki.** What an entry shows must report its change through a signal in `wiki/wiki_stamp.gd` or a revision
  (`WikiStamp.touch()` where there is none), else the page stays old. Settings that only remember a place: `WikiStamp.PLACES`.
  A cache per card or row holds everything its picture depends on, also of a Library item with the same id.
* **Packages.** Open with `DmcPack.open_pack()` (pictures stay in the ZIP), read and import through `PkgProgress.inspect() / run()`
  (`PkgJob` = small steps); `LibBusy` = modal progress window. Many deleted files go to the trash in one worker task.
* **Character sheets.** A widget that shows notes or `sheet.text.*` overrides `wants()`; a view kind that overrides `hook()` calls
  `catch_up()` first; what decides the rows of `SheetAddPanel` belongs into `_row_inputs()`.
* **Start.** `ViewWarmup.raise(view_id)` puts the code of a view first. The start screen is rebuilt once at the end of the frame
  after a change: code and tests wait one frame.
* **Work for a quiet moment.** `ViewWarmup.when_idle(job)` runs one job per quarter second, each a long frame (a hidden
  view built ahead: 45 to 145 ms). It waits for a second without key, click, wheel, drag or gesture **and** for
  `App.is_calm()` (no `keep_smooth` phase, no key of `App.set_continuous` that is not ambient). Anything that moves by
  itself must therefore say so through `App.keep_smooth()` or `set_continuous`, as it already must for the frame rate;
  work of your own that costs a long frame and can wait asks `App.is_calm()` too (performance package 5; the editors'
  autosave does, with a limit of three seconds). The other side of the rule: **a key that is not ambient must end when
  the movement ends.** One that stays on while nothing changes on screen (the start screen's tile under a resting
  pointer did) keeps the app at full rate and starves these jobs; `tests/warmup_calm_test.gd` F holds that case. The
  jobs keep decoration (ambient keys) waiting for one long turn each: they run about a second after the last input,
  also while lights flicker. What stays out is movement.
* **After an `await`** a node may be freed. Godot refuses a freed object for a typed parameter and the coroutine ends there: check
  `is_instance_valid()` before the call, or leave the parameter untyped and check inside.

## 5. Rendering contract (map engine, relevant for map/, editor/, asset_editor/, play/)

* A map is rendered by `MapView` (map/) inside its own `SubViewport` with its own `World2D`.
  The player window (play/) is a native `Window` with `world_2d = map_view.get_world_2d()` and its own
  `Camera2D`, so both windows show the same live scene without duplicating nodes.
* Canvas visibility layers (CanvasItem.visibility_layer / Viewport.canvas_cull_mask):
  **layer 1** = shown to everyone, **layer 2** = GM only (walls, light/sound gizmos, hidden tokens,
  GM layer objects, GM fog tint), **layer 3** = players only (opaque fog). GM viewport mask = 1|2,
  player window mask = 1|4 (bit values). GM-only must be set on a subtree root (children of a culled
  parent are culled too).
  Wave 11: bit 8 = `MapView.LAYER_TOOL` (tool gizmos under `view.tool_overlay`); the GM view's mask is `GM_VIEW_MASK` = 1|2|8,
  a loupe uses `LOUPE_MASK` = 1|2 (§6l).
* Fog of war has 3 states: unexplored (opaque), explored (dimmed), visible (clear). Persistent explored
  mask lives in a never-cleared SubViewport at reduced resolution and is saved as PNG per scene.
* Max 15 lights affect one CanvasItem → large map images are sliced into ≤2048 px chunk sprites.
* GPU max texture 16384; images above ~8192 px get downscaled/sliced on import.

## 6. Verification (mandatory before you report)

```
tools/check.sh <your-folder>/ <view_id>[,<view_id>]   # compile check + headless smoke of your views
tools/godot.sh -s res://tools/test.gd -- res://tests/<module>_test.gd   # your logic tests
```

```
tools/log_check.sh [--export | --export-fresh]          # startup log free of warnings / errors (exit 1 otherwise)
tools/build_check.sh [<app>]                            # 0 fresh / 1 missing / 2 stale build (lists changed files)
tools/export.sh [dmg]                                   # Mac export under the global lock (DMC_EXPORT_OUT=<path>)
tools/export_windows.sh [x64|arm64]                     # Windows ZIP files and (with NSIS) installers
DMC_OS=Windows godot --path .                           # keys and words of Windows on a Mac (pictures, tests)
```

* `tools/godot.sh` serialises Godot runs between parallel agents and uses an isolated temp workspace.
  Never call `godot` directly, never run it without `--headless`, never touch `~/Documents/Table Imp`.
* Other agents work in parallel in other folders: compile errors **outside** your folder are not yours —
  ignore them, do not fix them. Stubs of other modules return empty data; code defensively against that.
* A `-s` script compiles before autoloads exist → write tests as `extends Node` scripts with
  `func run() -> void` (see tools/test.gd) and print lines starting with `TEST FAIL:` on failure, and
  set `var failures := 0` counter accordingly.
* Since Godot 4.8: **`_get_minimum_size()` must not change anything** (no `visible = …` to measure a hidden control, it measures
  the same while hidden): every change asks for a new measurement, without end, until the message queue is full and the app
  crashes. And **Image rounds** colours to bytes (up to 4.7 it cut off): a number stored in a mask is written as
  `(n + 0.25) / 255.0` (`ZoneOps.color_of`), which is right in both.
* GDScript pitfalls (4.7): `:=` cannot infer from Variant-returning calls (`JSON.parse_string`,
  `Dictionary.get`, `Geometry2D.segment_intersects_segment`, `load`) — declare the type or use `=`;
  lambdas capturing locals cannot reassign them (use a Dictionary/Array holder); `Array[Dictionary]`
  typed returns need typed arrays built with `var out: Array[Dictionary] = []`; headless mode has a dummy
  renderer (`get_image()` returns null/empty — guard it); `class_name` globals need `tools/godot.sh --import`
  once after adding a file (check.sh does it).
* Write real, working features — no TODO placeholders, no fake data presented as real. If something is
  impossible (e.g. an external service has no API), implement the honest fallback described in the
  research and say so in the UI.

## 6b. Visual verification (allowed and expected for UI work)

`tools/shot.sh <view_id> <out.png> [frames] [json-args] [res://tests/<driver>.gd]` opens the real app in a
window for a few seconds (locked, isolated temp workspace), optionally runs a driver script
(`extends Node`, `func run() -> void`, may `await`; seed data via Campaigns/Library/Notes, navigate, call
view methods, emit button presses) and saves a screenshot. Read the PNG with the Read tool and judge it
like a designer: alignment, clipping, overflow, split offsets, empty space, contrast, HiDPI sizes
(the screen is Retina: UI.scale = 2). Write screenshots to /tmp/dmc-shots-<module>/ . Iterate until it
looks right. Keep runs few and short (they pop up on the user's screen). Native dialogs/popups are
separate OS windows and do not appear in the screenshot — to inspect a dialog's content, temporarily
add the content control to the view in your driver.

## 6c. State after build wave 1 (all modules below exist, compile and pass their tests)

* map/README.md — map engine API (MapView, MapFog, MapVision, MapComposite, tokens, lights, sounds).
  Deviation from §5: use `view.get_map_world()` / `view.attach_player_viewport(window)` — NOT `get_world_2d()`.
* library/README.md — Library autoload, AssetBrowser (embeddable palette with drag data), AssetPicker, importers, starter content.
  Own folders of the user: `Library.folders` (`LibFolders`), query key `folder`.
* market/README.md — sources, adapters, package index format, Downloads.
* docs/reports/wave1-*.md — each module's report with exact public signatures and known gaps.
* Foundation additions: `UI.*` dialogs now parent to the owner's window (nested dialogs work);
  `MarkdownEditor.load_text(text)` (fresh document, clears undo); settings are isolated per DMC_WORKSPACE.

## 6d. Video maps (animated battle maps)

Library kind **"video"** (category "map_video"): see `video/video_tools.gd` (VideoTools: `is_video`,
`ffmpeg_path`, `convert`, `poster`) and `video/video_playback.gd` (VideoPlayback node → texture).
A `Model.map_image().asset_id` may reference an image OR a video item; MapView plays videos looped.
Everything that lists/picks map backgrounds must accept `{"kind": ["image", "video"]}`.
While a video is visible and playing, continuous redraw is required (`App.set_continuous`).

## 6e. Wave 3 foundation: i18n, first run, folding animation, note folders

**i18n (binding).** English is the source language; read the header of `core/i18n.gd`.
* Every user-visible string: `tr("English text")` in Nodes, `I18n.t("English text")` in static funcs /
  RefCounted / consts used later. Format after translating: `tr("%d entries") % n`.
* Each module owns `res://<module>/i18n_de.gd` (`extends RefCounted`, `const DATA := {"English": "Deutsch", …}`),
  loaded automatically (module list: `I18n.MODULES`). Keys are the exact English strings.
* Consts holding labels (dictionaries/arrays of display names) keep ENGLISH strings and are translated at
  the point of display (`I18n.t(LABELS[k])`) — a `const` cannot call tr().
* Never translate user data, file/folder names written to disk, ids, kinds, categories, preset keys.
  Content generated into the workspace (starter assets, templates, default names) is created in the
  language active at creation time via I18n.t() and must be FOUND by stable ids/keys, never by name.
* Godot auto-translates Control texts too: for controls showing user data (names, paths, note titles) in
  hot spots where a clash is plausible set `auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED`.
* Check: `python3 tools/i18n_scan.py <folder> [<folder>…]` lists (a) tr()/I18n.t() keys missing in the
  folder's i18n_de.gd, (b) string literals that still look German. Both lists must be empty
  (false positives of (b) can be whitelisted with a trailing `# i18n-ok` comment on the line).
* Language switch = `App.set_language(code)` → main scene is rebuilt; build-time tr() calls are fine.
  Autoloads that cache translated strings must rebuild them on `App.language_changed`.

**First run.** `App.configured` is false until the user confirmed a workspace folder (welcome screen in
app/main.gd). While false, `App.workspace` is a throw-away placeholder: do not generate content
there. `DMC_FIRST_RUN=1` forces this state for screenshots. With `DMC_WORKSPACE` set (tests) it is true.

**App start.** One window all the time: `project.godot` opens it frameless and see-through, so only the app icon is seen;
`StartWindow` (app/start_window.gd) turns it into the normal window once the first view is complete
(`is_first_picture_ready()`, at most 1 s) and fades the shell in. Runs with `-s` and headless runs get the normal window at once.
Heavy work belongs off the main thread: `Store.spawn` / `WorkerThreadPool` for files, pictures and layouts, shaders for effects.

**Files from the Finder.** A picture field takes files too: `AssetPicker.drop_on(field, filter, cb)` beside its
`AssetPicker.pick(…)` (imports the file, `cb.call(item)`), anything else `FileDrop.on(control, take)`. The control under
the pointer decides, then the shown view (`handle_files_dropped`), then the Library. Dialogs listen by themselves.

**Folding.** Anything that expands/collapses must animate: `UI.fold(title, content, expanded)` (section
with chevron header), `UI.collapsible(content, expanded, vertical)` → `Collapsible` (`.expanded = bool`),
`UI.slide(control, show, extent_px, axis)` for docks sized by custom_minimum_size, `AppSidePane` for a side panel that
folds to a narrow bar and slides out over the content while the pointer is on it. No bare
`visible = not visible` for panels/sections/side panes. Tweens need no `set_continuous`.

**Note folders.** Real sub-directories of a notes root: `Notes.list_folders(cid)`, `create_folder`,
`rename_folder`, `delete_folder(cid, folder, delete_notes)`, `move_note(id, folder)`,
`notes_in_folder(cid, folder)`, `create_note(cid, title, {folder = "A/B"})`; entries carry `folder`;
signal `folders_changed(cid)`. `Notes.type_label(type)` gives the translated type label.

**Image categories** added: `terrain`, `path`, `pattern`, `roof` (see core/models.gd).

## 6f. Wave 5 contracts (binding for all wave-5 agents)

**New module `enemies/`** (i18n module "enemies"; wave 9: no sidebar view any more; since the bestiary merge (December 2026)
the bestiary is the compendium's Monster area (`CompEnemies`, `CompEnemyUi`), random encounters + encounter tables are
Generators → Encounters; the id `enemies` survives only as a retired id in `Views.ROUTES`, see §6j):
the DM's bestiary — library creatures (kind "creature") + compendium monsters in one place, custom enemy
editor, and the RANDOM ENCOUNTER generator. Public API other modules call (documented in enemies/README.md):
`EncounterGen` (static, headless-safe) and `EncounterDialog.open(owner: Node, opts: Dictionary, on_done: Callable)`
— opts {campaign_id, scene_id, party_level, party_size}; on_done receives `Array[Dictionary]` of
`Model.encounter_entry()` dictionaries ready to append to a scene's encounter.

**Object interactions / action menu.** Clicking a token or object on the map (Play view, and in the map editor
via context menu) opens a small action menu. The map engine (map/) owns the logic, the views only render it:
* `MapView.get_actions(kind: String, id: String) -> Array[Dictionary]` — each `{id, label (English source,
  translate at display), icon, checked (bool, optional), group (optional), danger (bool, optional)}`.
  kinds: "token", "object", "light", "sound", "wall" (doors), "region", "note".
* `MapView.run_action(kind, id, action_id, args := {}) -> bool`; signal `object_state_changed(kind, id)`.
* Runtime switch state (light on/off, flame extinguished, sound playing, particles, door open/locked, token
  rotation/hidden…) is part of the scene's play state: `MapView.get_runtime_state() -> Dictionary` /
  `set_runtime_state(d)` (play/ persists it in the scene state file). The editor's values are the defaults.
* Composites declare switchable parts: `Model.composite().switches = [{id, label, icon, default_on}]` and a
  component may name the switch it belongs to: `component.switch = "<switch id>"` ("" = always on).
  The runtime generates actions "Turn <label> on/off" per switch (torch → "Flame"; extinguish = switch off,
  light + particles + sound of that switch stop). The asset editor (asset_editor/) edits these fields.
* Token rotation: `Model.token().rotation` (degrees) is rendered by MapToken (art rotates, name/bars stay
  upright); editor + play offer rotate handles / Shift+mouse wheel / action menu "Rotate 90°".

**Audio (play/).** `PlayAudio` becomes a mixer: music channel (crossfade playlist) + ANY number of
simultaneous ambience layers + soundboard one-shots/loops on demand + map emitters bus. Godot audio buses
(created in code: Master ← Music, Ambience, Effects, Map) with per-bus volume/mute. Scene documents keep
`playlist` (music) and gain `ambience: [{asset_id, volume, enabled}]` and `soundboard: [asset ids]`
(Model.fill keeps old scenes valid).

**Cross-module edits in wave 5:** core/models.gd may be edited ADDITIVELY by the map, audio and enemies
agents (re-read the file right before every edit; small, separate edits; never reformat). Nobody else edits
files outside their ownership list.

## 6g. Wave 6 (terrain airbrush, AutoCAD box selection, new market sources)

**Terrain brush = airbrush.** `map/terrain_airbrush.gd` (`TerrainAirbrush`, from
`MapTerrain.airbrush(slot)`) deposits paint mainly over *time*: holding or dragging slowly builds up, a quick swipe is
faint, Intensity (default 30 %) sets the rate, 100 % paints at once. Dab = `1 − smoothstep(1 − softness, 1, d/r)`.
fps-, event-rate- and spacing-independent; float32 tiles during a stroke (no 8-bit stall), written back once per
frame. Splat format unchanged (RGB8, two planes). One stroke (incl. hold time) = one undo step; ESC / ⌘Z / tool switch
discard byte-exactly; hiding the editor mid-stroke commits. `editor/terrain_ticker.gd` drives `tick(dt)` only while the
button is held. Blending: "Organic" (height blend; Dungeondraft textures' alpha = height) or "Smooth" (linear). Scripts
and tests: `tool.simulate_stroke(points, seconds, fps)`; frameless `paint_stroke()` keeps instant semantics; a
frameless scripted drag is a 0-s swipe, so tests that drag synchronously set intensity 1.0.
Shortcuts use `EdBrushTool.bracket_dir(e)` (keycode OR typed char, so German Mac ⌥5/⌥6/⌥8/⌥9 work) — also for
the editor's "[ ]" selection reorder.

**Selection semantics (editor select tool).** Drag left → right = **Window** (blue, solid): only items completely
inside. Right → left = **Crossing** (green, dashed): everything touched. Real shapes (`map/map_hit.gd` `MapHit`:
polylines/bands, polygons, rotated boxes, circles; light/sound/note = their icon, not their radius), queried through
`editor/ed_select_box.gd` (`EdSelectBox`, uniform grid, cached + warmed for big maps). Live preview while dragging
(the old selection is hidden during a replacing drag); release commits exactly the previewed set; ESC cancels.
Modifiers: ⇧ add · ⌘ toggle · ⇧⌘ remove · ⌥ include locked. Hidden layers / switched-off overlays are never boxed;
a press on an unselected floor area (region, shape, path, water, roof, map image) starts a box, a click selects it.
Box drags do not expand groups. Play view has no rubber band (its rectangle is the fog tool).

**New market sources** (built in, `MarketSources.defaults()`):
* `fa-gallery` (type `piwigo`): Forgotten Adventures Live Gallery via Piwigo's public guest API; album tree, search,
  multi-select, direct download of the public files into the library (one collection per album, FA licence +
  attribution per item, one-time licence confirmation). Panel `market/gallery.gd`.
* `fa-mapmaking` (type `fa_shop`): FA mapmaking packs via the public WooCommerce Store API + the site's
  `downloadGroups` (versions → update detection). Pack files live on **Patreon → browser hand-off only**; free packs
  additionally offer their named files from the Live Gallery directly.
* `tabletop-audio`: listing works in-app; since 2026-12-09 the file host blocks all non-browser clients (Cloudflare
  WAF *block*, HTTP 403) → browser hand-off to the site's share page (`index.html?<ids>`, the user clicks "Save"),
  Downloads-folder watcher imports with provenance; at most one honest probe per host per week, only on a user
  download, so in-app downloads resume automatically if the owner allows the app again.

**Honest-download rules (binding for all network code).** Identify as `Http.USER_AGENT` ("TableImp/0.1 (desktop
app)"); never fake a browser UA, never forge Referer/Origin/cookies, never solve or bypass Cloudflare/bot challenges,
never reuse browser cookies (cf_clearance …), never log in with or store Patreon/website credentials, never fetch
Patreon `/file` URLs (robots.txt) or presigned URLs, never circumvent paywalls/patron gating. Respect robots.txt and
terms; request only on user action, cache, ~1 req/s per host, no crawling; never bundle or mirror third-party assets
(FA licence forbids redistribution and embedding). Where a site refuses apps, use the browser hand-off and say why in
the UI. `tests/integrate_w6_test.gd` scans market/, core/, library/ for forged headers.

## 6h. Wave 7 (map properties, levels, dice, session log, generators, calendar, remote, notes sync)

**New modules** (each has a README with the full API; i18n catalogs `<module>/i18n_de.gd`, all in `I18n.MODULES`):

| Module | Entry points |
|---|---|
| `dice/` | `DiceEngine` (static, seedable: `parse`, `roll(formula, opts)`, `validate`, `stats` exact, `breakdown`; NdM, d%, dF, kh/kl/dh/dl, `!`, r/ro, min/max, adv/dis, `vs`/`DC`/`SG`, labels, SRD 5.2 crit = dice rolled twice). `DiceHub.get_hub()` (process-wide history, signals `rolled`, `tv_requested`, `history_changed`). `DiceTray` = global drawer overlay (⌘⇧D; `app/main.gd` `const OVERLAYS`), `DiceTray.roll(formula, {visibility: "gm"|"public", label, who})`, `handle_meta(meta)`. `DiceText.linkify(bb, action, who)` turns stat blocks into roll links (enemies, compendium, Play stat block via `PlayPanel.link_dice`). `DiceTvOverlay` lives in `PlayWindow.dice`. Setting `dice_visibility`. |
| `journal/` | Autoload **`SessionLog`**: `start/stop`, `add(kind, text, data)`, `log_event(kind, args, data)` (no-op when nothing is live), `entries`, `generate_summary`, `save_summary_note`, `previously_on`, `export_markdown(cid, sid, include_gm)`. Logs dice rolls (`DiceHub.rolled`) and calendar time/rests (`CampaignCalendar.bus().time_advanced`) by itself — never wire those twice. File `campaigns/<cid>/sessions/<sid>/log.json`; summary note type `session`, folder `Sessions`, tag `session-log` (not copied by "Duplicate session"). UI: `SessionLogPanel` (Play dock tab, session page), `SessionSummaryEditor`. |
| `gen/` | Sidebar view `generators` (`{tab}`), `GenEngine.generate(kind, opts, seed, keep)` for npc/tavern/rumour/hook/treasure/shop/table, `GenTables` (workspace `gen/tables/*.json`, nested `[[2d6]]`, `[[table:X]]`, `[[gen:…]]`, `[[encounter:…]]`), `GenQuickPopup` (Play dock tab); `GenHistory`, `GenLists`, `GenKit`, `GenPacks` (6u). Data `assets/data/generators/*.json` is bilingual and own content; SRD 5.2.1 values (prices, magic items) carry attribution in every result. |
| `calendar/` | `CampaignCalendar` (static; `campaigns/<cid>/calendar.json`): configurable calendars (generic templates only, no setting names), `now/advance/short_rest/long_rest/travel/set_now`, events + reminders, session stamps, deterministic weather (`weather_state`, `fx_state`), light model (`light_state`, `map_environment`). `bus()` signals `changed`, `time_advanced`, `reminder`. UI: `CalendarPanel` (campaign page card), `CalendarWidget` (Play top bar), `WeatherFx` (TV, `PlayWindow.weather`). |
| `remote/` | Autoload **`Remote`** (off by default): HTTP + WebSocket server for the GM tablet remote and player phones; `RemoteApi` (role-separated snapshots and commands), `RemoteQr` (own QR encoder), `RemotePanel` (Play → TV tab), web app in `remote/web/` (shipped through the export `include_filter`). |

**Play integration** (`play/`): `Play.journal` (`PlayJournal`: scene/map/level/door/combat/defeat/hp/handout/encounter/weather → session log; GM-only where players must not know), `Play.sky` (`PlaySky`: time of day per outdoor level, TV weather, weather-sound offers), dock tabs `log` + `gen` + `weather` (`PlayWeatherPanel` around `Play.weather`), top bar `CalendarWidget` + dice button, initiative rolls through `DiceEngine`.

**Map properties** (editor dock tab "Map", `EdMapPanel`; maths in `map/map_props.gd` `MapProps`, all static on doc-like dicts):
* `map_image`: `background` (bool, the map picture), `fit` `free|grid|image|stretch`, `stretch [x,y]`, `ppc` (picture px per cell, 0 = unknown), `grid_origin [x,y]` (a measured picture grid crossing, mod ppc). Library `meta.grid_guess` ⇒ `MapProps.item_ppc()` = 0 (an estimate is only a start value, the UI says "estimated – calibrate").
* `grid`: `tv_visible` (false ⇒ GM-only canvas layer), `line_width` (map px, 0 = auto). Calibration: box over N×M cells or two clicks K cells apart (grid tool G, live preview, arrows/⌘arrows).
* `environment.daylight` (bool): "Time of day follows the campaign calendar" (Map tab → General; since the map-editor rebuild: Map settings window); Play applies it only on levels with `outdoor == true`, the map's own darkness stays the minimum.
* **TV scale chain** (`play/play_tv_scale.gd` `PlayTvScale`): grid px → Play camera zoom "Physical 1:1" (`PlayCalibration.profile_zoom`) → player window px (`Play.physical_px_width()`) → mm via calibrated ppi. grid px cancels out, so 1 cell = 25.4 mm (or the calibrated size) on every map; uncalibrated TVs are shown in warning colour ("assumes a 43″ TV").
* **Map sounds**: `map.map_sounds = [Model.map_sound_entry()]` `{id, asset_id, enabled, volume, loop, fade_in, fade_out, random, interval_min, interval_max}`, per level. Play: `AudioMapSound` on the Map bus, start/stop with the map (crossfade; the same asset keeps playing), mixer group "MAP SOUNDS (BACKGROUND)"; live state `state.json audio.map_sounds` + per level `audio.map_sounds_levels`.

**Levels (floors)** (`map/map_levels.gd` `MapLevels`): `doc.levels = [{id, name, elevation, outdoor, data}]` bottom → top, `doc.active_level`. **The top-level keys of a map doc are always the ACTIVE level** (`MapLevels.LEVEL_KEYS`: images, objects, walls, lights, sounds, tokens, regions, …, grid, environment, map_sounds, stairs); inactive levels keep theirs in `levels[i].data`. Shared: name, size, fog settings (wave 9: layers and groups are PER LEVEL, `doc.frames` is shared — §6j). Old maps migrate to one level `"main"` (`MapLevels.migrate`, called by `MapView.set_map`). Stairs `{id, kind stairs|ladder|trapdoor|portal, pos, size, target_level, target_pos, link}` as linked pairs. Per-level files `MapLevels.level_file(path, id)` (level `main` keeps the plain path). `MapView.set_level/level_changed/move_token_to_level`; Play: `PlayLevels` (follow party / manual, GM peek freezes the TV), state.json `map.level`, `map.levels`, `map.level_env`. Exports (UVTT, image, Foundry) write the shown level.

**Notes sync targets** (`sync/`): Cloud folder / Obsidian (presets found by `CloudFolders.detect()`: iCloud, Obsidian vaults, Dropbox, Google Drive, OneDrive, Box, Nextcloud, Syncthing), **WebDAV** (own HTTP/1.1 client, TLS verified, `If-Match` ETags, soft delete into `.trash/`, plain http only for home-network hosts), **GitHub repository** (contents API, `sha` guard, PAT in the keychain), Notion, Joplin. Apple Notes and Google Keep are retired (`NotesSync.RETIRED`; old targets are switched off once with a notice and only offer "Remove"). **Inbox**: files dropped into `Inbox/` (or `<Campaign>/Inbox/`) on the go become notes of type `inbox`, counted on the Notes sidebar entry (`main.set_nav_badge`). Secrets (tokens, passwords, remote tokens) only through `SyncSecrets` (macOS keychain; isolated test runs use a settings backend); never in `sync_targets.json`, never printed.

**Inline HTML policy (Notion R3).** Notion's Markdown v2 returns `<b> <i> <u> <s> <code> <mark> <span> <br>` and container tags. `NotionMd.from_notion` converts them to clean Markdown (idempotent, code untouched; tags that cannot be paired stay literal and escaped), a one-time migration repaired existing notes (backup in `notes/.backup/<date>/`), and "Clean up formatting …" in the notes menus does the same per note. Defensive rendering: `Markdown.to_bbcode` and the rich editor render paired inline tags as formatting and always emit balanced BBCode; snippets use `Markdown.plain_inline`. Write `<u>`/`<mark>`/`<sup>`/`<sub>` only where Markdown has no syntax.

**Remote server security model** (`remote/`): off by default (no socket, no timer). When on: binds the Mac's private LAN IPv4 only (never 0.0.0.0), Host header must be that address:port, `localhost` on loopback, or this Mac's own Bonjour name (DNS-rebinding guard, also on WebSocket upgrades); same-origin `Origin`; CSP `default-src 'none'` + self, `X-Frame-Options: DENY`, `no-store`, honest `Server: TableImp/…`. Access only with 128-bit tokens (GM / party / per character) from QR codes, kept in the keychain store (`SyncSecrets` account `remote:tokens`), passed in the URL fragment, constant-time compared, revocable ("Lock out GM remotes / player devices"). Limits: connections per address, token-bucket rate limit charged per frame, request/frame size caps, pre-auth allowance, brute-force block. **Role separation** in `RemoteApi`: players get only what the TV shows (handout, public turn order, banner — and only while the player display is open and not blacked out) plus their own character; GM-only data (hidden combatants, enemy HP, regions, fog, GM log entries, map) never enters a player snapshot; GM commands are refused for player tokens; party links reach only the running campaign's characters.

**Cross-module edits in wave 7** were marked in code with the module key (`# dice (wave 7)`, `playint`, `levels`, `levels-fix`, `mapprops`, `remote`, `integrate (wave 7)`); keep those blocks when editing. `tests/integrate_w7_test.gd` checks the wiring (editor daylight → Play, calendar → light per level, dice/remote/phone rolls → session log, remote role separation, summary note not duplicated, export filter, catalogs).

## 6i. Wave 8 (closing the known gaps)

Every known gap of wave 7 (docs/reports/wave7-integrate.md) was assigned to a gap module (`mapgap`, `playgap`, `dicegap`,
`calgap`, `journalgap`, `gengap`, `notesgap`, `remotegap`, `foundation`), reviewed twice and fixed (`*-fix`); the
integrate pass closed the remaining cross-module requests. Status table: docs/reports/wave8-integrate.md.
`tests/integrate_w8_test.gd` checks the wiring.

**Startup log.** The "Unicode parsing error … Unexpected NUL character" came from `char(0)` in library.gd (constant-folded
at compile time; a Godot String cannot hold U+0000) and, at runtime, from `X509Certificate.save_to_string()` (WebDAV
certificate fingerprint). Both are gone; `tests/foundation8_test.gd` forbids NUL builders and `save_to_string()` in
certificate code and fails on a NUL line in its own log. **Never keep a lambda in a `static var`** (Godot 4.7.2 aborts at
process exit, rc 134 — playgap-fix #1); hooks live on autoloads as bound methods.

**Map / library** (`map/`, `library/`, `editor/`):
* Background rotation at any angle (`set_bg("rotation", deg)`; fits other than "free" only at right angles, the UI says
  why); "Grid crossing" field + pick tool (`map_image.grid_origin`); hex calibration by clicks / box; "Image px / cell"
  is a text field whose hint is the EFFECTIVE value with its source (never a misleading 0).
* `LibGridDetect` (worker thread, `meta.grid_px/grid_origin/grid_confidence/grid_source/grid_note/grid_detect_v`):
  confident → known ("detected"), medium → "please check", else "estimated"; floor patterns (`stagger`, `tiles`), hex
  lattices (`hex_h`/`hex_v`, offered as "Use hex grid", never applied automatically). `MapProps.grid_status(item)` is the
  one place to ask; `item_ppc()` counts only known values. A picture wrapped into a map (`CampaignOps.create_map_from_asset`,
  Play's picture maps) uses a known size with its crossing, an estimate only with the grid hidden.
* Library copy / rename / delete handle per-level sidecars (`Library.map_sidecar_files`); the ghost of the level below
  shows terrain, caves and composites.

**Play** (`play/`): `Play.reload_map_live()` — an editor save of the running map reloads it in place (three-way merge
`merge_library_edits`, runtime state wins unless the editor changed that thing; deleted levels / tokens handled; never
during a drag). `PlayTvLevel`: during a GM peek a second MapView renders the party's level for the TV (no freeze).
Every TV overlay (dice, weather, PlayFx, handouts, banner) lies under blackout / Ready / calibration and stops animating
there. `PlaySaves`: save links roll for the template's tokens with real bonuses (`SaveBonus`), one log entry per save plus
the shared damage roll, "Apply damage" once. "End session …" (`Play.end_session`), `Play.stop()` only pauses the log.
`PlaySky` owns the calendar's live signals (heard weather re-checked on level / weather / reload), optional
`WeatherFx` on the GM map (setting `play_weather_gm`). Grid note "estimated / please check" for picture maps (status bar).

**Dice** (`dice/`): `SaveBonus` / `SaveTargets` / `SavePicker` (character saves incl. SRD 5.2 class features, conditions,
Exhaustion N), `crit_text()` words cs/cf crits from the face (tray, TV, session log), exact averages for divisions
incl. exploding dice (budgeted, 40 ms deadline), check-DC links.

**Calendar** (`calendar/`): `CalendarSun` (`calendar.json.sun`: climate / latitude / table per month, solar-noon
offset, equation of time, twilight, polar day/night) → `light_state()` → Play darkness on outdoor levels; read APIs never
create a calendar file (`peek_state`, `read_state`); 24-hour days on purpose.

**Journal** (`journal/`): `JournalHp` threshold events (bloodied, critical, down, death, back on their feet, recovered;
per campaign and side, `campaigns/<cid>/journal.json`) — the journal watches Play itself, never call `hp_event` from
Play. Lifecycle `start / pause(reason) / resume / end`; same game night resumes silently.

**People / generators** (`people/`, `gen/`): `NpcStore` (`<workspace>/people/npcs/<id>.json`; since the wiki merge an NPC is a wiki page,
two-sided note link via frontmatter `dmc_npc`; the notes editor shows a banner "This note belongs to the NPC …" with
"Open NPC"). "Save as NPC" / "Add to scene" create entities. Character sheet: `save_proficiencies`, Exhaustion level
(`"Exhaustion N"` in `conditions`), death saves (`death_saves {success, fail}`, shared with the phones, cleared by
healing). German magic item names are this app's own wording (`assets/data/generators/srd_magic_items.json` `de`); `GenLoot` /
"Roll loot" after an encounter; everything rolled is kept (`GenHistory`, `gen/history.json`).

**Notes sync state**: `cache/sync/<target>/state.json` plus `journal.jsonl` (entries of a run that is going on or was cut off) –
read both with `SyncEngine.read_state(dir)`. An empty or unreadable note file is left alone on both sides.

**Notes sync** (`sync/`): typed `<sup>`/`<sub>` literals survive Notion (word joiner marker); Notion person mentions are
resolved (`@Name`, or the lossless `[@Name](notion-user:<id>)` — treat `notion-user:` links as non-openable); case-only
folder renames on case-insensitive WebDAV / cloud folders; GitHub target = git database API, one commit per run,
`.gitkeep` for empty folders, files up to 50 MB; WebDAV Basic + Digest, optional trusted certificate per target
(`tls_cert`). Keychain service is now **"Table Imp"** (`SyncSecrets.SERVICE`; values under the old name "Table Imp
notes sync" move on first read).

**Remote** (`remote/`) — additions to the §6h security model: setting **"Phones also without the player display"**
(`remote_phones_without_tv`, off by default; blackout, Ready and calibration screens still hide everything, role
separation unchanged); TV content follows the TV's level during a peek; the page is ONE document (CSS/JS inline, allowed
by sha256 in the CSP), boot data / strings / images over the WebSocket; accept thread (hot polling while pairing);
challenge / HMAC proof pairing (the code never travels); pre-auth floods get 429 from an upgrade bucket (4/s, burst
12) and do not block, wrong codes still do; player commands `temp_hp` / `death_save`; plain HTTP (TLS is impossible for
private IPs / `.local` names) is explained in the TV tab; a LAN start waits for the `.local` name. Burst limit: Godot's
`TCPServer` has a fixed listen backlog (8, ≈ 8–12 queued on macOS) that 4.7.2 cannot raise, so more connects than that
inside one OS scheduling pause of the accept thread are reset by the kernel (not by the server's limits); diagnostic
`RemoteServer.max_pause_us` / `pauses_over_1ms` (wave8-remoteburst).

**Tools**: `tools/log_check.sh`, `tools/build_check.sh`, `tools/startup_probe.gd`; `tools/export.sh` takes the global
lock; `tools/shot.gd` switches low-processor mode off after a driver (idle views draw for the shot).

## 6j. Wave 9 (pictures in notes, layer frame, Enemies tab)

Five feature modules (`notesimg`, `syncimg`, `layersedit`, `layersplay`, `enemiestab`), each reviewed and fixed (`*-fix`),
then integrated. Status table: docs/reports/wave9-integrate.md; `tests/integrate_w9_test.gd` checks the wiring.
German glossary of this wave (binding): Ebene = layer, Geschoss = level/floor, Unterebene = sub-layer, Anhang =
attachment, Reittier = mount, Requisite = prop, Gliederung = outliner, Gegner = enemy, Bestiarium = bestiary.

**Pictures in notes** (`core/notes.gd`, `ui/richtext/`, `ui/markdown*.gd`, `notes/`; API in docs/reports/wave9-notesimg*.md):
* **Attachment store:** one folder per notes root — campaign notes `<ws>/campaigns/<cid>/notes/attachments/`, global notes
  `<ws>/notes/attachments/` (`Notes.attachments_dir(note)` / `attachments_dir_for(cid)`; chosen from the note FILE's
  location; not a note folder — `list_folders` hides it). Names `<slug>-<sha256 first 10>.<ext>`, identical content stored
  once per root; PNG/JPEG/WebP/GIF/SVG/BMP/TGA by content; > 100 MB refused, > 20 MB or > 8192 px asks "Shrink to 4096 px".
  `Notes.add_attachment(note, path|Image|bytes, name)`, `import_attachment(note, bytes, name)` (sync-safe), `attachment_refs`,
  `parse_image_refs` (pure), `resolve_attachment`, `relocate_attachments`, `unused_attachments` / `trash_attachments`.
* **Links:** standard Markdown, RELATIVE to the note file, percent-encoded (`![Caption|300](../attachments/x-1a2b3c4d5e.png)`);
  Obsidian embeds `![[x.png|300]]` are read, shown and written back as they were. Moves / folder renames / moves between
  roots re-point links (pictures are copied into the new root); copied note bodies (duplicate session / campaign) are
  adopted (`create_note(…, {from_path})`). Nothing is rewritten on open. Deleting a note never deletes pictures; cleanup
  ("Clean up unused pictures …") is a conservative, user-confirmed scan on a worker.
* **Insert:** toolbar picture button (file dialog / library = copy into attachments), Finder drag & drop (views forward
  `handle_files_dropped` → `MarkdownEditor.drop_files`; notes view, campaign page note editors), ⌘V (clipboard image →
  PNG, copied Finder files). A `MarkdownEditor` can insert pictures only after `set_note(note)` (scene note, session
  summary, notes view do it). Decoding: `RichImage` on WorkerThreadPool with an LRU texture cache; `Markdown.to_bbcode`
  default "auto" never decodes on the main thread (placeholder texture filled in place).
* **Show on TV:** right-click a picture → `NoteImages.show_on_tv` → library item kind `handout` (tag "Note picture", once
  per file) → `Play.show_handout` (TV, queue, blackout / Ready rules, phones unchanged). Note-text handouts: Play renders
  pictures relative to the note's folder (`base_dir`); phones get them too (`RemoteApi.handout_view` → `images`,
  `{{dmc-img:N}}` lines, `/api/media/note_img/N` serves only pictures of the handout on the TV, WebP on a worker).

**Picture sync** (`sync/sync_attach.gd` `SyncAttach`, every target; API in docs/reports/wave9-syncimg*.md): notes are compared
in their REMOTE form (links rewritten through a per-target index `cache/sync/<target>/attachments.json` {remote ref →
local file, SHA-256, size/mtime, revision}); a second run transfers 0 bytes; diff3 merges pictures on both sides; deleting
a note never deletes remote pictures; only picture files move; problems ("too large") never block the text and are retried
when the file / limit changes (or daily). Per target:

| Target | Remote form |
|---|---|
| Cloud folder / Obsidian | `attachments/` (global) and `<Campaign>/attachments/`, links relative to the remote note; vault pictures elsewhere (relative links, `![[name]]`, Obsidian shortest path) are imported and their vault links kept; in-place edits both ways, both-sides change keeps the vault version as a sibling file |
| WebDAV | same layout; binary PUT with `If-None-Match: *` / `If-Match`, ETags from the existing PROPFIND |
| GitHub | pictures as git blobs in the same ONE commit per run (≤ 50 MB, blob SHA = revision) |
| Joplin | resources (`POST /resources` multipart), `![](:/id)`, `<img src=":/id" width>` kept per note |
| Notion | `POST /file_uploads` (+ multi-part > 20 MB) + image blocks via the blocks API; pre-signed URLs normalised to stable `notion-file:<id>/<name>` refs (shown locally as "Picture from Notion – it arrives with the next sync" while a download is pending); uploads reused per SHA-256 (`notion_uploads.json`); pictures inside tables / list items stay a lossless `dmc-image:` stand-in; workspace file limit respected |

Migration: targets synced before wave 9 have no index → first run sends each note's missing pictures once and repairs
foreign picture links (vault paths, Joplin `:/id`, Notion signed links) without conflicts.

**Layer frame** (`map/map_layers.gd` `MapLayers`, `map/map_attach.gd` `MapAttach`, `map/map_outliner*.gd`; map/README §39–40):
* FIXED stack, top → bottom: Pointers, Fog, Rulers, Text, Notes, Attachments, Characters, Mounts, Props,
  Drawings, Maps (`Model.MAP_FRAMES`, labels `MAP_FRAME_LABELS`). MapView builds one band node per fixed layer (+ the
  `overhead` band above Characters / Attachments for Prop sub-layers with `overhead = true`: roofs, tree tops). Walls, lights,
  sounds, regions, stairs stay GM gizmos above the frame. `band_node(band)`, `frame_node(frame)`, `get_layer_node(id)`.
* The old free editor layers are **sub-layers** (`Model.sublayer()`: id, name, frame, visible, locked, gm_only, opacity,
  overhead) inside Maps / Props / Drawings / Text, **per level** (`layers`, `groups` ∈ `MapLevels.LEVEL_KEYS`; `doc.frames`
  = per-fixed-layer visible / locked / opacity, shared). Groups `doc.groups` {id, name, visible, locked, collapsed}.
* **Migration** (`MapLayers.migrate`, from `MapLevels.migrate`, i.e. every loader — editor, Play, TV level view;
  idempotent, lossless; fixtures in the OLD format in layersedit(_fix)_test and integrate_w9_test): a shared list is copied
  into every level; first layer / `ground` → Maps, `above` and custom layers above it → Props + overhead, everything else
  → Props; opacity 1; labels / drawings move to plain or flag-matching text / drawing sub-layers (`text`, `text-<old>` …);
  labels of old overhead layers get `above_roofs`; all other items keep their layer ids.
* **Attachments / mounts:** `attached_to`, `attach_kind` (attach | ride), offset + rotation on tokens, map objects and
  runtime items; children follow moves / rotation / stairs (`MapLevels.move_token_family`), a mount carries its rider and
  the rider's torch; deleting a parent detaches; a hidden / GM-only / hidden-layer parent hides its children from the TV.
  (wave 10 linking: these are the LEGACY rules of links without `attach_inherit`; new links follow their constraint set, §6k.)
* **Outliner:** `MapOutliner` + `MapOutlinerSource` (animated collapsible fixed layers with counts, sub-layer / group /
  item rows, eye / lock / GM / opacity, rename, drag & drop, search). Editor: `EdOutlinerSource` (replaces the layers tab
  and the outline list). Play: `PlayOutlinerPanel` (strip button / key O, setting `play_outliner_open`). The selection
  scroll is deferred by row KEY (a rebuild in the same frame frees TreeItems).

**Play scene items** (`play/play_items.gd` `PlayItems` = `Play.items`; play/README "Wave 9"): pictures dropped during play
(pane library, Finder; wave 10: through the layer wheel, §6k) land on the chosen layer (Map, Prop, Mount, Character, Attachment, Note; size per
layer, grid snap) and are saved IN THE SCENE: `state.json "items": {version 1, list: [map_object + frame + level],
frames_gm, frames_locked, layer_gm}` — the map file is never written. An image dropped on Characters becomes a real token
(`scene_item: true`). Eye in Play = "do the players see it" for this scene only (`MapView.set_frames_gm`); lock, attach /
ride, undo (⌘Z), per level, live reload kept, items on deleted levels dropped. Old state files load unchanged.

**Enemies tab** (wave 9; `gen/gen_encounters.gd` `GenEncounters`): the bestiary was a tab of the people view until December
2026; now it is the compendium's Monster area (bestiary merge) and the people view is gone (wiki merge). Generators gained
the tab "Encounters" (random encounter + encounter tables, "Save as note"). The sidebar entry "Enemies" is gone.
**Retired ids** (`Views.ROUTES`, "route" true): "enemies", "notes", "people". `app/main.gd` forwards them through
`Views.resolve(id, Views.legacy_args(id, args))` before a view is made, so no view is ever made for them and `last_view` never
keeps one. `resolve()` never returns a retired id:
  - `enemies` {generator, …} / {tables, table_id} → `generators {section: "encounter" | "tables", …}`; any other → `compendium
    {type: "monster", ref | item_id | creature_id | entry_id | compendium_id | group_id | new_enemy | search}` (a saved
    `last_view` "enemies" with the old tab index 1 / 2 → Generators, once).
  - `notes` {note_id} → `wiki {page_id}`.
  - `people` {character_id} / {npc_id} → `wiki {page_id}` (page made when missing: `PlayerWindow.character_page`,
    `NpcStore.ensure_page`); {player_id} / {tab: "players"} → `dashboard {tab: "players"[, player_id]}`; {tab: "party",
    campaign_id} → the campaign's party page (`WikiMerge.party_page` / `make_party`); {tab: "enemies", …} or an enemy id →
    compendium monsters; anything else → `wiki` ({campaign_id}).
  New code navigates to the real targets (`wiki {character_id | npc_id}` — the wiki makes a missing page —, `dashboard
  {tab: "players"}`, `compendium {type: "monster", ref}`), never to a retired id.

## 6k. Wave 10 (asset + layer system)

Step 1 "assets" (docs/reports/wave10-assets.md, review fixes wave10-assets-fix.md); step 2 "interact"
(docs/reports/wave10-interact.md, summary at the end of this section; review fixes wave10-interact-fix.md); step 3 "linking"
(docs/reports/wave10-linking.md, summary at the end of this section; review fixes wave10-linking-fix.md); integration
(docs/reports/wave10-integrate.md: status table D1–D19, the CHANGED SHORTCUTS table at the end of this section).
* **AssetDefinition = the library item.** Its six picture categories are the fixed layers map → prop → mount →
  character → attachment → note (`LibDefaults.FRAMES`); the functional library `category` (object, token, map_image,
  texture …) is unchanged (D18). `item.defaults` (additive) holds frame, visible, locked, rotation, scale_mode
  auto|dpi|cols|rows, dpi, cols, rows, label_mode none|filename|custom, custom_label; a missing key = derived
  (`LibDefaults.of`: map pictures → Maps + locked, tokens / portraits → Characters, objects → Props).
* **One size resolver, LIVE (D3):** `LibDefaults.ppc_for(item)` (explicit mode, else meta.ppc, else the picture's grid,
  else 256) — `MapAssets.ppc` uses it, so editor and Play agree; changing it resizes every copy. Map pictures placed as
  objects before wave 10 were drawn with 256 px per cell: `LibDefaults.migrate_instance` (MapLayers migration +
  `PlayItems.load_state`) keeps EVERY such copy's size on the map once (`size_v`; assets-fix: scale-1 copies too). Map
  images placed from the library on the Maps layer (editor) are sized by the same resolver and follow it live
  (`map_image.asset_ppc`, `LibDefaults.follow_image`, applied by MapView); calibrated / grid- or stretch-fitted pictures,
  the first picture of a map and old maps keep their own size.
* **Copied at placement:** visible / locked / rotation / label / layer via `LibDefaults.apply_to` in every path (Play
  drops, editor tools, wheel / preview drops). "Edit defaults" (`LibDefaultsPanel`) asks whether to update the copies in
  the current scene (Play) / map (editor).
* **File names (D6):** "WxH" (1x1 allowed) and "<n>dpi" (1–4 digits): `LibDefaults.name_size / meta_for_layer`; on the
  Map layer WxH = the map grid, elsewhere the footprint (same px per cell). Small WxH (≤ 8 cells, not a big picture) =
  a piece, not a map.
* **Drops (D5, D7, D1):** `LibDrop` + `LayerWheel` (ui/, radial chooser) on every picture drop onto Play / the editor;
  ⇧ = remembered layer (Finder drops read ⇧ from the system via osascript, the app is not key during an OS drag); images
  on Characters ask Token / Picture. Folders and multi-file Finder drops → `LibImportPanel` (preview, per-file layer,
  shared defaults, exclude); the library's own import uses it too. Import results carry `path_ids` and `request_id`.
  assets-fix: the preview imports exactly what it lists and keeps ticked (`opts.only`; other importable files are listed
  "Library only", files past the cap only with "Also import …"); folders are walked once on a worker
  (`LibDrop.collect_async`); one drop / one import = one undo step (`PlayItems.begin_batch/end_batch`, one editor
  transaction); pending placements are kept per `request_id`.
* **Instances** gained `label`, `gm_note` (objects, map images, tokens), `flip_h/v` + `gm_only` + `name` on map images,
  `flip_h/v` on tokens. Canvas labels (`MapItemLabel`) are children of the item node: a hidden item's label never reaches
  the TV. Layer changes afterwards: editor `EdAssets.to_layer` (inspector "Fixed layer", outliner "To layer …"), Play
  `PlayItems.to_layer / to_token / to_item` — conversions picture ↔ token and map image → object, one undo step.

**Step 2 "interact"** (map/README §41, play/README "Wave 10 (interact)"):
* **D2 per-scene overrides:** `PlayItems.map_over` {map item id: {kind object|image, level, field: value}} — layer, lock,
  visibility, replaced picture, aligned transform of map-file objects / map images for THIS scene (state.json
  `items.map_over`; Play's old `object_gm` migrates in and is no longer written). Applied to the live copy only; the map
  file is never written (hash-tested); re-applied after a live reload; base values = the migrated library map.
* **Align image:** `MapAlign` + `MapAlignGesture` (map/; the gesture was deleted after wave 11); editor select tool `begin_align` (context menu / image tool),
  Play `PlayTools.begin_align` + align bar (menus / outliner). Square grids only (hex / none: refused with the reason).
  **Replaced in wave 11** by the 3-step "Align map …" (§6l); its two-crossings solve lives on as the SIZE step's quick fit.
* **Replace image (D16):** `LibReplace` (library/) — the dialog asks every time: keep the footprint or the scale factor;
  editor `MapEditorView.replace_image / replace_image_with`, Play `PlayItems.replace_asset` (scene items, tokens, map items).
* **Handles (D4):** uniform scale, a corner dragged past the centre flips (single: flip in place; several: mirrored around
  the frame centre — `EdOps.mirror_item`, `PlayItemTools.pose_after_scale`). Play has the editor's full set (four corners,
  rotate, multi-selection frame, token corner handles = size; interact-fix: the editor's select / token tool too,
  `EdTokenSize`, preview `MapToken.show_pose` mirrors only the art). One undo step per gesture; Play's undo covers token
  size / flip / rotation / picture / lock through `checkpoint(token_fields)`.
* **Arrows (D17):** Play = exactly one cell (`MapGeo.step_cell`, hex: neighbour), locks respected; editor unchanged.
* **Locked (D9, D10):** no left-drag panning in Play; double-click and ⌘click select locked items in both views (Play: opens
  the item's menu with Unlock). Editor: ⌥click (no drag) = one part of a group (was ⌘click); ⌥ in a box still includes
  locked items.
* **Hidden (D12):** `MapView.GM_HIDDEN_ALPHA`; hidden items dimmed for the GM in both views, Play also dims hidden fixed
  layers and GM-only sub-layers (`MapView.dim_gm_layers`); TV pixel test `tests/interact_pixel_shot.gd`.

**Step 3 "linking"** (map/README §42, play/README "Wave 10 (linking)", editor/README "Linking"):
* **Constraints (D13)** `MapAttach`: child field `attach_inherit` ⊆ `INHERIT` = position, rotation, scale, flip, visible,
  lock, delete, copy; a MISSING key = LEGACY (position + rotation + visible, delete detaches, copy leaves the child) — never
  a `Model` default (`Model.fill` would stamp it). New links: `KIND_DEFAULTS` attach = everything, ride = position +
  rotation + visible; tokens are never deleted with a parent. `attach_ref` = parent / child scale (object `scale`, token
  `size`) and flip at link time (re-taken when the child moves by itself): a parent resized by k scales the offset (and
  the child with "scale"), a flipped parent mirrors the offset (and flips the child with "flip", relative rotation −r).
  `delete_plan`, `copy_set`, `locked_by_parent` (MapView `is_locked_by_parent`), `link_error` (self | cycle | depth →
  `link_error_text`, no more "itself" for depth), `sanitize` (rings / self-links in saved maps — MapLayers migration — and
  scene states — `PlayItems.load_state` — are cut). UI: Play popover chips "Takes from …" + outliner check rows, editor
  inspector section "Attachment & squad" + right-click rows; one undo step each.
* **Squads (D14)** `squad` = the squad's name on tokens, objects, scene items (Model default ""); `squad_expand`,
  `move_roots` (no double moves of children), `free_squad_name`, `remap_links` (copies: links among copies kept, a copied
  squad becomes a new squad). Moving one member moves all (drags, arrow keys; locked members stay; Play checks walls for
  tokens when enabled); outliner rows carry `squad` (label + flag button = select the squad).
* **Duplicate / clipboard (spec 5)**: Play `PlayItems.duplicate_entries` (tokens fresh: full HP, no conditions,
  `play_added` = undoable; PCs / party marker refused with a reason), copies land one cell further on the grid; ⌥drag
  (D11) duplicates in both views (one undo step; the Play ⌥click ping is gone — ping tool / long press; editor ⌥click
  without drag = single group part). `MapClipboard` (map/) is shared by editor and Play (⌘C / ⌘X / ⌘V, exact modifiers;
  system clipboard gets a text marker so a newer copy elsewhere wins; a picture on the system clipboard is imported
  through the layer wheel, ⌘⇧V = remembered layer); layout kept + scaled by the grid ratio, links + squads remapped.
* **Drop rule (D15)** `MapLinkDrop.plan(view, kind, d, pos)`: an attached child put down away from its parent detaches;
  a character onto a mount rides it, an attachment onto a character is attached (tokens and pictures, both views, also on
  library / Finder drops); live outline + "Release: …" text while dragging; part of the move's undo step.

**Linking review fixes** (docs/reports/wave10-linking-fix.md, `tests/linkingfix_test.gd`, TV pixel test
`tests/linkingfix_pixel_shot.gd`):
* **D12 copies:** a copy never shows on the TV what the original hid through its layers — copy sides mark entries
  (`MapView.layer_gm_parts` → `MapClipboard.mark_gm`: `clip_gm` = GM-only sub-layer, `clip_band_gm` = fixed layer hidden
  for the scene), paste sides set `gm_only` (tokens `hidden`) when the copy loses that layer (`MapClipboard.apply_gm`; Play
  also checks a same-id GM-only sub-layer of its map). Play duplicates of map-file items follow the same path.
* **Undo:** Play squad moves and drags that end in ride / attach / detach are ONE step for every member
  (`PlayItems.begin_batch(token_fields)`; checkpoints inside a batch add their token fields to it). A plain Play token
  move stays outside the undo stack (pre-existing design) and no longer clears redo.
* **Refusals:** `MapLinkDrop.plan` action `"refused"` (`refused = {…, error}`), warning outline + text while dragging,
  toast on the drop (both views). Ride offsets now scale / mirror with the mount as documented above.
* **Editor:** arrow keys move squads; "Duplicate group" makes a new squad; the token tool drags through the shared move
  (squads, drop rule, lock by parent, ⌥drag duplicates). Clipboard pictures are encoded on a worker (`MapClipboard.
  save_png_async`, MapTasks). Play's pointer-row text names the ping tool (P) / long press.

**Integration** (docs/reports/wave10-integrate.md; `tests/integrate_w10_test.gd` = the cross-step wiring through the real
entry points — Finder folder → preview → placed with defaults + file-name sizes, file → wheel → Token / Picture, edit
defaults → copies, D2 overrides + align + replace with the map file hash unchanged, flip by handle reaching a "flip" child,
locked / hidden by asset defaults, ⌥drag, editor → Play clipboard, cascade delete, squad + attachment moves, auto-attach
through the wheel; TV pixel test `tests/integrate_w10_pixel_shot.gd`; tour `tests/integrate_w10_tour.gd`):
* **Model in one place.** Library asset = `item.defaults` {frame, visible, locked, rotation, scale_mode auto | dpi | cols |
  rows, dpi, cols, rows, label_mode none | filename | custom, custom_label} (missing key = derived, `LibDefaults.of`).
  Instance = map object / map image / token / scene item with id, asset_id, frame (+ sub-layer `layer`), pos, scale (map
  images: their own fit / stretch), rotation, flip_h / flip_v, gm_only (tokens `hidden`), locked, label, gm_note,
  attached_to + attach_kind + attach_inherit + attach_ref, squad. Deleting an instance never touches the asset.
* **Size resolver** `LibDefaults.ppc_for` (live, D3) ← explicit mode ← `meta.ppc` (file name "WxH" / "<n>dpi", D6) ← the
  picture's grid ← 256. **Copied** at placement: visible, locked, rotation, label, layer (`LibDefaults.apply_to`).
* **Drops:** `LibDrop` → `LayerWheel` (one file / library drag; ⇧ = remembered layer; macOS Finder ⇧ read through
  `osascript` NSEvent.modifierFlags, falls back to "no ⇧" = the wheel opens) or `LibImportPanel` (folder / several files).
  The wheel's name pill sits above the focused button; for the BOTTOM button it hangs below (pointer up) so it never
  covers the × in the middle (integrate).
* **Play-only state** lives in state.json `items` {list, frames_gm, frames_locked, layer_gm, map_over, grid_over (wave 11
  fitplay: the scene's grid switches "Show grid" / "Grid on TV", missing key = the map's own value)}; the map file is
  never written in Play.
* **Play view lifetime (tests / drivers):** the live MapView belongs to Play and is lent to the play view
  (`Play.claim_view`). Code that frees a play view while a scene runs must park the view first with
  `Play.claim_view(null)` (the main shell does this before a rebuild), otherwise the MapView is freed with it.

**CHANGED SHORTCUTS (wave 10)**

| Where | Input | Before wave 10 | Now |
|---|---|---|---|
| Editor select / token / trace tool | ⌘click | one part of a group | selects a LOCKED item (also the whole group) — D10 |
| Editor select tool | double-click | (nothing special) | selects a LOCKED item — D10 |
| Editor select tool | ⌥click (no drag) | selects a locked item | one part of a group — D10 |
| Editor select / token tool | ⌥drag on an item | moved one group part | DUPLICATES (one undo step) — D11 |
| Editor | ⌘C / ⌘X | also fired with extra modifiers | exact modifiers only (⌘⌥C is not copy) |
| Editor / Play | ⌘⇧V | — | pastes a clipboard picture onto the remembered layer |
| Play | ⌥click | ping | nothing (ping = ping tool P or a long press) — D11 |
| Play | ⌥drag on a picture / token | — | DUPLICATES (one undo step; Esc removes the copy) — D11 |
| Play | double-click / ⌘click | — | selects a LOCKED item and opens its menu (Unlock) — D10 |
| Play | left-drag on empty / locked | (could pan) | never pans (right-drag, middle button, Space+drag, trackpad) — D9 |
| Play | arrow keys | step | exactly one cell (hex: the neighbour hex); squads move together — D17 |
| Play | ⌘D / ⌘C / ⌘X / ⌘V | ⌘D = pictures | ⌘D also the selected token; ⌘C / ⌘X / ⌘V copy / cut / paste at the pointer |
| Play / editor drops | ⌥ while dropping | layer list | gone; the layer wheel opens on every drop, ⇧ skips it — D5 |

## 6l. Wave 11: map alignment ("Align map …", isometric grids)

Steps (reports `docs/reports/wave11-<key>.md` + `-fix.md`): **fitcore** (record + maths, map/), **fitsession** (session,
loupe, bar, host glue, map/), **fitlibrary** (library + campaign + picture scenes), **fiteditor** (map editor), **fitplay**
(Play, TV freeze, grid switches, remote), **iso** (isometric grid complete for play), integration
(docs/reports/wave11-integrate.md: status table M1–M12). Cross-step wiring: `tests/integrate_w11_test.gd`; windowed TV pixel
test of picture scenes (hex + iso): `tests/integrate_w11_pixel_shot.gd`. Module docs: map/README §43–45, library/README
"Map alignment in the library", editor/README "Wave 11", play/README "Wave 11".

**The alignment record (M1) — owner = the library PICTURE item, `item.meta.align`** (`MapFit`, map/map_fit.gd):

| Key | Meaning |
|---|---|
| `version` | 1 (`MapFit.VERSION`) |
| `grid_type` | `square` \| `hex_h` (hex rows, pointy top) \| `hex_v` (hex columns, flat top) \| `iso` (2:1 diamonds) — the picture's OWN lattice |
| `offset_x`, `offset_y` | ORIGINAL picture px (the `meta.w × meta.h` space, independent of any downscaled texture) of the lattice ANCHOR = the picture point that lands on a map grid's `offset`: square = a line crossing, iso = a diamond vertex, hex = the hex lattice anchor (hex (0, 0)'s centre lies `MapProps.hex_center0(type)` from it). Stored canonical (`MapFit.canonical_offset`: inside one period, half-shifted hex / iso generator folded in) |
| `scale_x`, `scale_y` | the picture's scale along ITS OWN x / y axis on a reference grid of `MapFit.REF_PX` = 100 map px per cell ⇒ picture px per cell = 100 / scale (`MapFit.ppc(rec)`). Cell units = MapGeo's: square side, hex centre distance, iso diamond WIDTH (a true-isometric picture has scale_y ≈ 0.866 · scale_x; the map's iso lattice stays 2:1 — the picture's ratio is absorbed by Refine) |
| `aspect_lock` | the session's coupling of X / Y (persisted; Refine sets it false) |
| `source`, `updated` | `user` \| `import` (UVTT `pixels_per_grid`), unix time |

* **Independent of any scene:** on a map with G px per cell the picture's factor is G / ppc per axis
  (`MapFit.factor_for(rec, G, quarter)`, `axis_k` swaps / rescales the axes at 90° / 270°, `scene_type_for` swaps hex rows ↔
  columns at odd quarter turns). `MapFit.place` puts a record's lattice onto a map lattice; `record_from_image` is the inverse.
* **A MISSING record = legacy** (`MapFit.record(item)` derives one from `meta.grid_px / grid_origin / grid_type` / the
  detector's hex note, never stored by reading). Every write (`MapFit.store / save`, `LibAlignUpdate.change / save_held`)
  keeps the legacy keys in sync — `meta.grid_px` = ppc.x, `grid_origin`, `grid_source` = "user" (import: "file"),
  `grid_type` — so every older reader (`MapProps.grid_status`, `item_ppc`, `LibDefaults.ppc_for`, wrapped scenes, the detail
  row) keeps working. Grid detection never overwrites a record and now writes a reliable `meta.grid_type`.
* **Exception to "Model in one place" (§6k):** the record lives in `meta` (where the picture's grid data always lived),
  not in `item.defaults`; it is the picture's intrinsic grid, not a placement default. Library writes have NO undo — the UI
  says so wherever they happen.
* **A finished map keeps its own alignment in its map file** (M1): the background image's `pos / scale / stretch / rotation /
  flip`, `ppc`, optional `ppc_y` (missing = uniform), `grid_origin` (= the record's anchor) and the level's `grid` (type,
  px, offset) — reused by every scene of that map. New maps / scenes from the picture adopt the record
  (`MapFit.wrap_doc(doc, item, img, {visible})`: grid type, px = ppc.x, offset through the anchor, stretch [1, ppc.x / ppc.y],
  doc height scaled) in every path: library "New map from image", campaign "map from picture", Play picture scenes
  (`Play.picture_doc`), editor "Create from image" and a new editor background (`EdMapPanel.set_background`: empty map → wrap,
  else `place`). Grid types are per level; a session works against the ACTIVE level's grid.
* **Live (D3) vs copied:** asset-following map images (`asset_ppc` > 0, extra Maps-layer pictures) follow a record's size
  AND offset live (`LibDefaults.follow_image` per axis about the record node nearest the middle, re-snapped; optional stamp
  `asset_align_o` = the record offset they follow; missing = legacy, not followed for offset-only changes). Map backgrounds
  and other own-sized pictures never follow — they are updated only through the M6 question or the editor's "Apply the
  picture's alignment". Objects / scene items stay uniform (M12).

**Session** (`MapFitSession` + `MapFitHost` + `MapFitBar` + `MapLoupe`, map/; hosts `LibAlignDialog`, `EdFit`, `PlayFit`):
1. OFFSET — the crosshair starts on the lattice node nearest the centre of the VISIBLE part of the picture; a left drag moves
   the picture under it (double-click moves the crosshair). 2. SIZE — the scene cell at the crosshair is highlighted
   (square / hex / diamond); a radial drag (or a trackpad pinch) scales about the picture point under the crosshair with
   aspect lock on by default; quick fit "Two crossings" (cols × rows; square + iso, hex refused with the reason) incl. "Free
   rotation" (editor + Play; the library dialog greys it out because a free angle has no record). 3. REFINE — a handle on the
   scene node near the pointer (≥ 2 cells from the anchor) pulls the picture point under it: X and Y in the PICTURE's axes,
   aspect lock off; disabled for objects / scene items with the reason (uniform only, D4).
* ⌘ / Ctrl = fine (gain 0.2) read from every event's modifiers; toggling it mid-drag re-anchors (no jump). Arrows nudge 1
  screen px (⇧ 10). ⌘Z = one step back (the session's own history; a step's start goes back to the previous step); ⇧⌘Z /
  ⌘Y swallowed; Esc = cancel (everything back; inside Two crossings it only leaves that mode); Enter = next / Done; Space +
  left drag pans. A grid type change in the bar restarts at OFFSET (⌘Z / Back restore the old grid, `grid_restored`).
  Result: `{pose (fit "free" when changed), record, aspect_lock, changed}`. The whole session = ONE undo step in the editor
  (held `EdHistory` transaction) and in Play (one `PlayItems` checkpoint).
* **Loupe** (`MapLoupe`): SubViewport on the map's World2D with `MapView.LOUPE_MASK` (no tool layer), zoom 2× / 3× / 4×
  (default 3, chips + ⌥ + wheel, remembered in the setting `map_fit_loupe_zoom`), renders only while shown, placed beside the
  focus (flips at the edges). No touch path (M9). **Helper grid**: `MapView.set_grid_helper` — GM-only, forced visible,
  screen-px hairline (thin inside the loupe), covers pictures past the map edge; the gizmo (crosshair, cell, handle) lives on
  `MapView.LAYER_TOOL` (8) under `tool_overlay`: GM view mask `GM_VIEW_MASK` = 1|2|8, TV `PLAYER_MASK` = 1|4, loupe 1|2.

**Entry points** — ONE "Align map …" entry everywhere (crosshair icon; the wave-10 "Align image" is gone, M3):

| Where | Entry | Scope / write |
|---|---|---|
| Library import preview | button in the size cell of Maps / video rows (`LibImportPanel.open_align`) | the row's record, stored on the picture at import (after the file-name sizing; a duplicate hash updates the existing item + asks M6) |
| Library | detail grid row ("Grid type …" + "Align map …"), context menu (pictures, videos, maps), Edit defaults → "Map grid" section | the picture's record (no undo) + the M6 question |
| Library "New map from image / video" | grid type choice + "Align …" BEFORE the map exists (`LibNewMapPanel`) | the new map adopts it; a new record is saved on the picture when the map is created |
| Library kind "map" | "Align map …" → `App.navigate("map_editor", {map_id, align: true})` → `MapEditorView.open_align` | the editor session on its background |
| Editor "Create from image", new editor background | banner "Align map …" (M4) | editor session |
| Library import banner, campaign scene "map from picture" | banner "Prepare map …" (§6p; its step 1 is this tool) | the picture + the questions |
| Map editor | canvas item menu, MAP menu (right-click on empty space / the LOCKED background), outliner item menu, inspector, image tool, Map tab background section (now Map settings › Map image) ("Align map …" + "Apply the picture's alignment"), grid tool cross-link | the MAP FILE, one undo step; opt-in "Also save on the picture" (default off, no undo) |
| Play | map item / scene item menus, MAP menu (the map picture under the pointer, locked included, else the level background), the grid note's dialog, ⌘click / double-click (D10) | ONLY THIS SCENE (M5): `items.map_over` override (pose + `ppc`, `ppc_y`, `grid_origin`; `null` = key removed), one Play undo step, the map file is never written; opt-in "Also save on the picture" (no undo) |

* **Before starting** (M8) editor and Play warn when the level has walls / tokens / regions on the picture or explored fog
  ("they do not move with the picture"; continue with "Start aligning"). An OWN lock is lifted inside the session and
  restored; layer / group / sub-layer / parent locks are refused with the reason. Editor: a picture whose type differs
  from the map grid offers "Switch the map grid to …" (part of the undo step); Play refuses (it never writes the map grid).
* **M6 "Also update the N maps / scenes that use this picture?"** (`LibAlignUpdate`, asked after EVERY record change, queued
  one at a time via `Library.queue_align_question`): users = maps with a NON-following copy and picture scenes; the question
  lists contents (walls / tokens / fog warning) and says it cannot be undone. "Update": a level background's grid follows
  the picture (x factor kept, y by the aspect, type / px / offset from the record), other pictures `place`d, tokens on a cell
  snapped (file + saved states), explored fog resampled per level (`fog_t`) for the map and its scenes, picture scenes
  migrated by T = new wrap · old wrap⁻¹ (tokens, scene items, cameras, fog PNG + `fog_size`, pose override dropped). Picture
  scenes with play state are HELD on their old wrap before a record is saved (`state.json "picture_hold"`, missing key =
  follows live) until "Update"; a running user scene is saved → stopped → migrated → started. Play's "Also save on the
  picture" never offers its own map / scene (they show the alignment through the override).
* **M7 TV freeze (Play):** `Play.set_tv_hold("fit", on)` freezes the player window (also while it shows the TV-level view)
  for the session; the GM's own Freeze (`tv.freeze`, F) is untouched and stays exactly as it was. Bar, loupe, crosshair,
  cell, handles and helper grid are GM-only (pixel tests: fitsession / fitplay / integrate_w11 pixel shots).

**Play grid switches (M10):** state.json `items.grid_over {visible?, tv_visible?}` (missing key = the map's value; written
only when it differs) — map menu "Show grid ⇧G" / "Grid on TV" (check rows, undoable, scene-wide), ⇧G in Play;
`MapView.set_grid_override` on the live view and the TV-level view. Only the drawing changes: doc.grid, the map file, every
pose and every record stay. Editor ⇧G unchanged (`grid.visible`, undoable; swallowed inside a session). A picture scene
with an estimated / unknown grid shows its grid once aligned (same undo step) and loses its grid note.

**M11 grid tool (G):** pure grid settings only (type incl. Isometric, cell size, offset, colour, opacity, line width, show /
on the TV, units, snapping, rescale, reset — `tool_grid.grid_through` keeps an aligned lattice on reset); its picture
calibration (box / two clicks / crossing pick) is removed in favour of "Align map …" (cross-link section "Map picture").
`MapProps.calibrate*` maths stay in map/ (tests only). `MapAlign` (map/) survives only as maths helpers (`image_center`,
the reference of `MapFitSession.solve_two`); the wave-10 gesture `MapAlignGesture` was deleted after wave 11 (with interact_test §3).

**Isometric grids (M2, KEY iso; map/README §45).** Grid type `"iso"` is complete for play. The iso METRIC lives in one place,
MapGeo's GROUND plane (`to_ground` / `from_ground` / `ground_basis`, the identity for every other type): one cell = one 2:1
diamond, cell size `grid.px` = the diamond WIDTH (also the TV 1:1 length: a diamond is `cell_mm` wide on the glass); rulers
count diamond steps with the square rules (5e / 5-10-5 / Manhattan), "Straight line" = the floor distance; templates,
"Reveal here" and the phones' fog circle are floor shapes (a circle = a 2:1 ellipse); every radius in cells (vision,
darkvision, lights, sounds, fog brush) is a floor circle; snapping and token footprints use the square rules on the floor
(N × N diamonds; Play outlines the footprint while dragging); editor rectangles / ellipses (room, floor, building, roof,
water) follow the lattice (stored as polygons; roofs become flat). Doors are not snapped on iso (reason shown; a click door
of N cells is N floor cells); AoE templates are supported. No iso grid detection (said in the UI). Library thumbnails draw
the iso grid.

**Data model (all additive; a MISSING key = legacy, never a `Model` default):** library `meta.align`, `meta.grid_type`;
map_image `ppc_y`, `asset_ppc_y`, `asset_align_o`; `grid.type = "iso"`; state.json `items.grid_over`,
`items.map_over[id].ppc_y / grid_origin / stretch / asset_ppc_y / asset_align_o` (null = removed for the scene),
`picture_hold`; app setting `map_fit_loupe_zoom`. `core/models.gd` got comments only. Old maps, state.json files and library
indexes open unchanged (fixtures: fitcore J, fitlibrary O, fitplay I, fiteditor O, integrate_w11 F).

**CHANGED SHORTCUTS (wave 11)**

| Where | Input | Before wave 11 | Now |
|---|---|---|---|
| Play | ⇧G | (unbound) | "Show grid" for this scene (undoable); G stays the fog polygon tool — M10 |
| Play, iso maps | arrow keys | square steps of one cell width | a neighbouring diamond (← / → along the screen row, ↑ / ↓ an edge neighbour alternating so presses run straight) |
| Play | arrow keys on a multi-selection | each picture stepped on its own | the whole selection moves by the lead's step |
| Editor grid tool (G) | drag box / two clicks / crossing pick | picture calibration | gone — "Align map …" (M11) |
| Editor | right-click on the locked map picture | map menu | map menu with "Align map …" |
| Editor / Play / library dialog, while "Align map …" runs | arrows | move the selection (Play: one cell) | nudge the picture 1 screen px (⇧ 10) |
| ″ | ⌘Z | undo | one step back inside the session (the session is ONE undo step) |
| ″ | ⇧⌘Z / ⌘Y | redo | ignored |
| ″ | Esc | cancel tool / deselect | cancel the session (everything back) |
| ″ | Enter | (Play: close fog polygon) | next step / Done |
| ″ | ⌥ + wheel | (editor: tool option) | loupe zoom 2× / 3× / 4× |
| ″ | ⌘ held | (select locked / free) | fine moves (gain 0.2) |
| ″ | left drag | tool action | moves / scales / pulls the picture (Space + drag, right drag, trackpad pan the view) |
| ″ | pinch (SIZE step) | zoom | scales the picture (the wheel still zooms) |
| ″ | tool letters, ⌫, ⌘D / C / X / V, ⇧G, H, Space, right-click menu | their action | off (Play: B blackout and F Freeze still work) |
| Play / editor menus | "Align to grid …" / "Align image" (two crossings + cells bar, square only) | wave-10 tool | ONE "Align map …" (square, hex, iso); "Two crossings" lives in the SIZE step |

## 6m. Wave 12 (scenes built on map files, Play multi-select, notes tables, library separation, checkbox kit)

Steps (reports `docs/reports/wave12-<key>.md` + `-fix.md`; analysis `wave12-analysis.md`): **checkbox** (ui/, N9), **table**
(ui/richtext/, N10), **library** (library/ + campaign picker, N6 / N7), **multiselect** (play/, N8), **overlay** (map/ +
editor/ scene mode, N1 / N2 / N3 / N5), **scene** (Play composition, N4 keep, fork, scene page, M6 with overlays), integration
(docs/reports/wave12-integrate.md: status table N1–N10). Cross-step wiring: `tests/integrate_w12_test.gd`; TV pixel test of a
composed scene: `tests/scenecomp_pixel_shot.gd`. Module docs: map/README §46, editor/README "Wave 12", play/README "Wave 12",
library/README, ui/richtext/README. German glossary (binding): Szene = scene, Szeneneditor = scene editor, Kartendatei = map
file, Kartenbild = map picture, Karten = maps, Trupp = squad, Auswahl = selection, Tabelle / Zeile / Spalte = table / row /
column, Kästchen = checkbox, Abspalten = fork, Szenen-Änderungen = overlay.

| # | User decision | Where |
|---|---|---|
| N1 | a scene = a per-scene OVERLAY on its map file (the map file is never written by scene editing) + "Fork into its own map file …" | `MapOverlay` (map/), `EdScene` (editor/), `SceneMapOps` (campaign/) |
| N2 | later map-file edits flow through except fields the scene changed; orphaned scene changes dropped + listed once | `MapOverlay.apply / orphans`, banners in editor / scene page, Play toast |
| N3 | scene editor: everything on the EXISTING levels; no level add / delete / reorder, no map size / name (reason shown) | `EdScene.lock_reason / allow / lock_control / fit_button` |
| N4 | Play changes stay runtime; "Keep in this scene …" moves them into the overlay | `PlaySceneKeep` (play/) |
| N5 | a picture scene first gets ONE map file (or reuses one, N7), then the overlay | `EdScene.prepare` → `CampaignOps.map_for_asset` → `EdScene.adopt_map` |
| N6 | library rail "Maps" (files) vs "Map pictures" (pictures + video maps, chips), badges, cross-links | library/ |
| N7 | a picture already used by a map file asks "Use the existing map 'X'" (default) / "Create another map" | `LibMapReuse`, `CampaignOps.map_for_asset`, `AssetPicker.pick_map` |
| N8 | Play multi-select: ⇧click tokens + pictures, box drag, group menu, group moves | play/ (`Play.selected_tokens` …) |
| N9 | own checkbox / switch / radio visuals everywhere | `UI.check_icon / radio_icon / switch_icon / svg_texture`, `AppTheme._checks` |
| N10 | notes tables are a real formatted grid while editing; storage stays GFM | `RichBlock.TABLE`, `RichTable`, `RichDocument.table_*` |

**Scene overlay (N1 / N2; map/README §46).** Files in the scene folder (none = the map file unchanged — every scene before
wave 12): `map_overlay.json` {version, base_id, base_sig, `levels.<lid>` {add, change {key: {id: {field: value | null}}},
remove, order}, `sections.<lid>` (grid, environment, terrain, cave, the level entry), `shared` (fog settings, frames),
`rasters` {"terrain:<lid>" | "cave:<lid>": file}, `prep_fog`}, the scene's painted masks `map_terrain[.<lid>].png` /
`map_cave[.<lid>].png`, its initial fog `prep_fog[.<lid>].png`, and `map_overlays/<map id>/` (overlays of maps the scene
used before — PARKED, never applied to another map; they come back when the scene uses that map again). None of them is
a runtime file: "Reset scene" keeps them, `CampaignOps.duplicate_scene` copies them (the copy resolves rasters in its own
folder). `size`, the level list / order, `active_level`, `name` are never recorded (N3).

**Composition order** (one place: `MapOverlay.compose(base_raw, scene_dir, map_id)`; Play: `Play.scene_map_doc` /
`SceneMapOps.compose`; editor: `EdScene.prepare`):
1. the map FILE (`Library.load_doc`) → `MapOverlay.normalize` (Model.fill, MapProps.migrate, MapLevels.migrate incl. the
   MapLayers migration, a wrapped picture's grid) — the "base";
2. the overlay made for THAT map file (`overlay_dir(scene_dir, map_id)`; `park` moves another map's overlay aside) →
   `MapOverlay.apply` (untouched map fields follow the file, scene-changed fields win, new map items appear, order hints)
   → `repair_links` (links to gone items cut, missing sub-layers / groups fall back); changes the map file can no longer
   take are dropped and listed ONCE (editor banner, scene page banner via a tracked `MapTasks` worker, Play toast);
3. = the scene's PREPARED version: the scene editor edits it; Play keeps it as `_lib_doc` (the base of D2 "Back to the
   map's version" and of the live-reload merge);
4. Play's RUNTIME layer on top, unchanged: state.json (tokens, doors / lights, `items` {list, map_over, grid_over, layer_gm,
   frames_gm, frames_locked}), fog.png — a first start (new scene, reset, duplicate) seeds fog.png from the scene's
   `prep_fog`, else from the map file's own initial fog `<doc>.fog[.<lid>].png` (Play never read that before).
`Play.map_signature(item_id, doc, overlay_dir)` covers the overlay JSON + the scene's rasters; a scene-editor save
(`MapEditorView.scene_saved`) live-reloads the running scene (`Play.on_scene_overlay_saved`).

> History. Since the scene-editor rebuild (December 2026, `scene_editor/`, view id `scene_editor`; module doc
> scene_editor/README) the map editor has no scene mode: `App.navigate("map_editor", {scene_id})` opens the scene editor
> view (`SceneEditorView`, a subclass of `MapEditorView` that keeps the overlay saving and locks described below). The scene
> page's entry is "Set up scene"; a scene only changes the STATES of map items (SceneRules), and the map's tokens / free
> areas moved into the scenes' start setup (SceneMigration). The two paragraphs below describe the old shell.

**Scene editor (N3 / N5; editor/README "Wave 12").** Entry: scene page "Edit for this scene" (primary) →
`App.navigate("map_editor", {scene_id})` → `MapEditorView.open_scene`. In scene mode `map_id` is "" (every library write
path of the editor is a no-op); every save path (⌘S, autosave, hide, quit `save_sync`, freeing the view, workspace switch)
writes `MapOverlay.diff(base, edited)` — never `Library.save_doc` (hash-tested). The ONLY map-file write: id-less map items
get ids once (`MapOverlay.stamp_ids`, toast). Locked with the reason: add / duplicate / delete / reorder levels, map size
(Resize, Map size from image, Fit map to image, the grid's "Scale content", the first picture's size, picture wrapping), map
name; "Also save on the picture" is not offered while aligning. Top bar "Scene: X · on map: Y" + "Edit the map itself"
(warning when other scenes use it); outliner / inspector origin badges (map / ◆ new in scene / ◆ changed in scene), "Back
to the map's version", a "Removed in this scene" frame (restore at the map-order position), a scene card (counts, changed
sections, removed items). A scene moved to another session follows its folder (`EdScene.sync_dir`); a deleted scene closes
the scene editor (its folder is never re-created). A PICTURE scene (N5) first gets ONE map file through
`CampaignOps.map_for_asset` (N7 question), the scene and its state.json switch (`EdScene.adopt_map`, picture hold dropped),
then the scene editor opens; refused while that scene runs.

**Scene page (campaign/scene_detail.gd map tab).** "Map file: X · shared by N scenes · M scene changes"
(`SceneMapOps.summary_text`), "Edit for this scene", "Edit the map itself (affects N scenes)" (confirm when N > 1), "Fork
into its own map file …" (`SceneMapOps.ask_fork / fork`: the composed doc becomes a new library map with its own copies of
the scene's painted masks and initial fog; the overlay files leave the scene; the scene + state.json switch; a running
scene keeps its play state through `Play.adopt_map_file`). "Choose another map" parks the old map's overlay. Library map
detail: "Used by N scenes".

**Keep in this scene (N4; `PlaySceneKeep`).** Play scene menu "Keep in this scene …" and the map popover (only when there
is something to keep); ONE question (what moves, what stays, the effect). Moves: placed pictures (→ map objects; Maps / Props
onto a shown, unlocked, non-overhead sub-layer, else a new sub-layer "Kept from play"), tokens made from pictures (→ map
tokens), D2 `map_over` (→ the items' fields), sub-layer player switches (`layer_gm`), fixed-layer locks, the grid switches
(`grid_over` → every level's grid) and — integrate — squads and attachment links of MAP tokens formed in play (group menu
"Form a squad", attach / ride: `PlaySceneKeep.TOKEN_LINK_KEYS`; before the integration they were lost on Reset). Stays play
state: token positions / HP / conditions, doors, lights, explored fog, initiative, duplicated / PC tokens, fixed layers
hidden from the players (`frames_gm`). One Play undo step (⌘Z writes the overlay back and restores the play state;
refused — and the older Play steps dropped — when the overlay was edited since). An open scene editor of the scene is
saved first and reopened after (also for fork). A picture scene first gets its map file (N5). The map file is never
written.

**M6 with overlays.** `LibAlignUpdate` transforms every scene overlay of an updated map like the base (old file + overlay →
`update_map_doc` → diff against the new file, so only the scene's own changes stay); `users()` also finds maps whose picture
only an overlay uses; an open scene editor is saved and reopened.

**Library separation (N6 / N7; library/README).** Rail "Maps" `{kind: "map"}` (map FILES only) and "Map pictures"
`{map_picture: true}` (pictures + video maps; chips All | Pictures | Video maps); "Videos" unchanged. `Library.is_map_picture`
= image with category `map_image` OR `defaults.frame == "map"`, or any video — the category is never rewritten (D18). Tile
badges "Map file" / "Map picture" / "Video map" (also compact). `meta.image_assets` on map items (every level's background
picture id; MISSING = not indexed yet → re-indexed once on the loader worker, the map file is never written) →
`Library.maps_using(asset_id)`, `map_backgrounds(map_id)`; map detail "Background picture: X [Show]", picture detail "Used in
N maps [Open]". Every picture → map path asks the N7 question (`LibMapReuse`): library "New map from image / video", the scene
picker (`AssetPicker.pick_map`: chips "Maps" first | "Map pictures"), editor "Create from image", N5, Keep on a picture
scene. The editor palette tab is "Map pictures" (filter `map_picture`).

**Play multi-select (N8; play/README "Wave 12").** `Play.selected_tokens` (+ the primary `selected_token` for single-token
readers), `selection_set_changed`, `select_tokens / toggle_token_selected / set_selection / selection_entries /
in_multi_selection / clear_selection`; a selection mixes tokens and scene pictures (`PlayItems.selected`). ⇧click toggles
(no menu; the picture-menu bug is fixed); ⇧ on a token in a doorway selects the token, an EMPTY door (also under a scene
picture) keeps ⇧click = lock. A left drag on empty map space draws a box (⇧ adds, ⌘ includes locked items — D10; Esc
cancels). A click / right-click / long press on a member opens the group menu (`PlayActionMenu` kind "multi": "N selected",
HP ±1 / ±5, conditions, Form a squad (N) / Join / Leave, hide / show, lock / unlock, Add to initiative (n) skipping present
ones, Center the TV on the selection, To layer … (`group_to_layer` keeps refused map tokens selected), Duplicate, Copy,
Remove n … (one confirm)). Drags move the whole selection (ONE undo step, walls checked per token), arrows one cell
(D17, hex / iso neighbour), ⌥drag duplicates the set, H / ⌫ act on all, Esc clears. Rings on every selected token; handles
only for a single item. Outliner selection syncs both ways. HP / conditions of the group menu are not undo steps (as for one
token). Runtime only, nothing saved.

**Notes table block (N10; ui/richtext/README).** `RichBlock.TABLE` (cells row-major in `text`, separated by `CELL_SEP`
U+001F; `st` / `lk` = inline styles per character; `cols`, `aligns`): the grid is always drawn, cells render bold / italic /
strike / code / links / wiki links / `<br>` while typing, the caret moves through formatted cell text, inline autoformat
works in cells. Keys: Tab / ⇧Tab cells (Tab in the last cell adds a row), Enter next row (adds one at the end), ⇧Enter
`<br>`, ⌘Enter paragraph after, arrows across cells and out at the edges, ⌫ / Delete never eat structure, a typed `|` is
text. Cell rectangles (delete / cut / format / copy as GFM, TSV via `selected_text`); TSV or GFM paste fills cells and
grows the table. Context menu: insert / delete rows / columns, align (radio rows), "Edit as Markdown" (RAW block, restored
silently when the caret leaves), delete table. One undo step per action / typing burst. **Storage stays GFM:** an untouched
table is written from its source lines (byte-identical); an edited one is canonical (`RichTable.to_markdown`: outer pipes,
`\|` for every pipe in a cell, `<br>` for line breaks, alignment kept, "no colon" kept apart from "left"). One extent rule
(`RichMarkdown.ends_table`: blank line, a pipe-less line or another block start) and one cell splitter
(`RichTable.split_row`: `\|`, code spans) are shared by the editor, `Markdown.to_bbcode` and `MdHtml` (`<br>` in cells both
ways). Tables in quotes / list items stay RAW. Every host of `MarkdownEditor` (notes, journal, NPCs, character sheets,
campaign / scene detail, handouts) gets it.

**Checkbox kit (N9).** `UI.svg_texture(key, body, w, h)` rasterises SVG at exactly `UI.s(w) × UI.s(h)` device px (crisp at
every UI scale, cached); `UI.check_icon(state "on"|"off"|"mixed", disabled, size)`, `radio_icon`, `switch_icon`;
`AppTheme._checks` puts them on CheckBox (18 px box + radio), CheckButton (34 × 20 switch incl. mirrored), PopupMenu /
OptionButton lists (16 px FULL box — unchecked visible — and radio circle), Tree check cells (16 px + indeterminate);
checked = ACCENT fill + ON_ACCENT mark, unchecked = MUTED 1.5-px rim + dark fill (≥ 3:1 on every panel background),
disabled = 45 % alpha; OptionButton / Tree arrows are scaled Lucide chevrons. `UI.context_menu` rows take a 4th element
(`bool` or `{checked, radio, disabled}`) for real check / radio rows — never fake toggles with "check" / "square" icons.
Per-control icon overrides only for a deliberately different meaning: the green "done" circles of the session checklist,
player panel and HP settings, the notes eye icons.

**Data model (all additive; a MISSING key / file = legacy, never a `Model` default):** scene folder `map_overlay.json`,
`map_terrain*` / `map_cave*` / `prep_fog*` PNGs, `map_overlays/<id>/`; library `meta.image_assets` on map items; map items
may get ids once (`stamp_ids`). Notes stay plain GFM. No settings. Old maps, scenes (state.json), notes and library
indexes open unchanged (fixtures: overlay G, sceneedit L, scenecomp I, library12 E, table_test `OLD_NOTES`).

**CHANGED SHORTCUTS (wave 12)**

| Where | Input | Before wave 12 | Now |
|---|---|---|---|
| Play (select tool) | ⇧click on a token | selected only that token | adds / removes it, no menu — N8 |
| ″ | ⇧click on a token in a doorway | locked / unlocked the door | selects the token (an EMPTY door — also under a scene picture — still locks) |
| ″ | ⇧click on a picture | added it + opened its menu; cleared the token | adds / removes it, no menu, tokens stay (mixed selection) |
| ″ | click / right-click on a member of a multi-selection | single selection + its menu | keeps the selection, opens the group menu |
| ″ | left-drag on empty map space | nothing (D9) | box select (⇧ adds, ⌘ includes locked items) |
| ″ | Esc | pictures first, then the token | clears the whole selection at once (cancels a running box) |
| ″ | H / ⌫ / arrows / ⌘D / ⌘C / ⌘X / ⌥drag / drag | the pictures OR the token | the whole mixed selection (⌫ asks once; a drag / arrows = one undo step; ⌥drag on a PC member is refused, selection kept) |
| Play | ⌘Z / ⇧⌘Z | play steps | also undo / redo "Keep in this scene" |
| Notes / every Markdown editor, caret in a table | Tab / ⇧Tab | (table was Markdown text) | next / previous cell; Tab in the last cell adds a row — N10 |
| ″ | Enter | new line in the Markdown text | same column, next row (adds a row at the end) |
| ″ | ⇧Enter | new line | `<br>` line break in the cell |
| ″ | ⌘Enter | new line | paragraph after the table |
| ″ | ↑ / ↓ / ← / → | moved through the Markdown text | move through cells, out of the table at its edges |
| ″ | ⌫ at a cell start / Delete at a cell end | deleted pipes | nothing (the structure stays) |
| ″ | typed `\|` | started a new cell | a literal pipe (stored as `\|`) |
| ″ | right-click | Cut / Copy / Paste | + rows / columns / alignment / Edit as Markdown / Delete table |
| Notes toolbar | "Table" | inserted Markdown text | inserts a grid, first header cell selected |
| Map editor scene mode (history: gone since the scene editor; a scene no longer removes map items) | double-click on a "Removed in this scene" outliner row | — | restores the map item for this scene |
| Play, dock tab "Tokens" (after wave 12) | click / ⌘click / ⇧click / double-click / right-click on a row | nothing (only the crosshair selected) | selects only this token / adds or removes it / selects up to this row / also centers the map / token or group menu |

## 7. Report format

End with a short report: files created, public API other modules can use (signatures), what was
verified (commands + result), known gaps.

## 6n. Campaigns and marketplace rebuild

Plan and decisions: `docs/PLAN-campaigns-market.md`; reports: `docs/reports/campaign-c1.md`, `-c2.md`, `-c3.md`, `market-rebuild.md`.

* **Campaign page / session page** are tabbed (`CampaignDetailBase.add_tab`). Ask `CampaignSettings.module_on(cid, key)` before
  showing module UI; per-campaign settings: `CampaignSettings.section(cid, key, defaults)`.
* **Calendar:** change it with `CampaignCalendar.switch_calendar()`, not by writing `def`. Format dates only with the `CalendarDef`
  text functions: day counters and feast days have no "day month year". Calendar files: `CalendarFiles`.
* **World maps:** `atlas/` (`Atlas`, `AtlasCanvas`, `AtlasPanel` with its card: `AtlasTray` = lists, `AtlasPages` = map and veil); a scene
  stores `place_id`. Change the state, then `Atlas.save(cid, tag)`: every save is one undo step (same tag = same step, "-" = none);
  `Atlas.undo()` replaces the dictionaries (`bus().replaced`). Players: `Atlas.status(place)` known / rumour ("?") / unknown.
  `AtlasVeil` = mask over unexplored land, one shared texture for GM and player display. `Atlas.journey()` saves the result at once,
  `AtlasWalk` only shows the walk. `Play.move_atlas(section)` moves the section on the player display; the frame on the GM's map calls it.
  Regions and routes: `AtlasLand` (geometry, `find_way()` over joined routes, `plan()` = days of a way; use it instead of length / pace).
  Day by day: `AtlasTrip` (`set_out()`, `go()`, encounters from `EncounterTables`, weather from the calendar, past journeys). Pages:
  `AtlasLandPages`, drawing: `AtlasLandDraw` (players see regions and routes below the veil).
  Encounters on the road: `AtlasMeet` (prepared ones in atlas.json, generator with `assets/data/generators/travel.json`, friendly / neutral / hostile);
  dice only suggest, the GM decides (`AtlasTrip.decide()` / `set_encounter()` / `make_scene()`). Means of travel: `AtlasLand.MEANS`.
  In Play the same `AtlasPanel` lies over the battle map (`PlayWorldMap`, W; ⇧W = player display). Phones: `RemoteAtlas` sends only
  released maps (`map.phones`) and what is known; the veil is rendered INTO the picture, a bare map must never be served.
  Do not name a static function `reload()`: called from another script it is `GDScript.reload()` and empties all static vars.
* **Links in texts:** `links/`. `AppLinks`: links of the app in Markdown are `[Text](dmc:<kind>/<id>)` (character, npc, place
  `<cid>/<pid>`, scene, cmp = compendium entry, enemy = EnemyDB ref); notes stay `[[Title]]`. `search()`, `resolve()`, `card()`
  (hover), `show()` (window with "Go there"), `wire(rich_text_label)` for rendered Markdown. `LinkSlash.attach(field)` gives
  RichEditor, TextEdit / CodeEdit and LineEdit the "/" menu (every MarkdownEditor and the session log input have it; a LineEdit
  keeps plain names, `markdown_of()` gives the links). A plain click on such a link opens its window (⌥-click puts the caret).
  `NpcActions`: what an NPC does in a conversation (npc.actions), in the NPC window and the token menu in Play, always logged.
  The session log is a record, not a control: it never changes HP or money. `SessionLog` writes "X deals N damage to Y" itself
  when the character whose turn it is takes HP from an enemy.
* **World wiki (stage 1):** `wiki/`. `Wiki`: worlds (`<ws>/worlds/<id>.json`, campaign.world_id, `world_of(cid)` makes one), page
  kinds with fields (`KINDS`, own kinds in world.kinds) and typed relations (`RELATIONS`). A page is a general note in
  "<world folder>/<kind folder>" with frontmatter `dmc_world`, `dmc_kind`, field keys and relation lists of `[[Title]]`; only the
  naming side stores a relation, `reverse()` computes the other. Renaming a page rewrites the links of its world. What the players
  know: `<ws>/campaigns/<cid>/wiki.json` (`known/set_known`, unknown · rumour · known). `> [!gm]` callouts are only for the GM
  (`strip_gm()` for players; RichEditor tints them). `WikiPagePanel` holds the colours, labels and symbols of the knowledge states (its panel went with the notes view); `WikiMigrate` (stage 2,
  not wired) turns NPCs into pages.
* **Worlds above campaigns (December 2026):** every campaign plays in a world (`campaign.world_id`, made with the campaign,
  `Campaigns.create_campaign(name, world_id)`). The world holds currency and units (`CampaignSettings.WORLD_SECTIONS` →
  `Wiki.section`) and the calendar's months, weekdays, climate and sun (`world.calendar`; `CampaignCalendar.overlay_world`
  on load, `_share` after a save remaps the other campaigns, `adopt_world` when a campaign changes world). The date, events,
  weather and purses stay with the campaign. `Wiki.set_world` exchanges purses. Tree: World › Campaign › Session › Scene,
  `WorldDetailPanel` (overview, wiki, settings). `WikiMigrate.run()` at start (once per step, backup in `<ws>/backups/`).
  Wiki pages in lists: `Wiki.badge` (category or kind) and `Wiki.nest_rows` (places inside places, indented).
  **Maps belong to the world:** `worlds/atlas/<wid>.json` holds maps, places, regions and routes; `campaigns/<cid>/atlas.json`
  (version 2) party, trail, trip, journeys, encounters, travel and `own` = what this campaign's players know (per map veil,
  old_trails, phones, tv_names; per place revealed, rumour; per region/route shown – `Atlas.OWN_*`). `Atlas.state(cid)` puts
  both together, `save()` splits them (`_split` / `_compose`) and refreshes the other open campaigns of the world (`replaced`).
  An old campaign file (maps inside) moves its maps into the world when read (WikiMigrate step 2). Maps are edited on the map
  tab of a campaign or in the world window (6s); the world page lists them (`Atlas.world_maps`). A world with maps stays when its last campaign goes.
  **Places and NPCs are pages:** a map place has `page_id`; title = name, the page's "> [!gm]" section = description,
  `Wiki.known(cid)` = revealed / rumour (`Atlas._compose / _push_pages`, notes and wiki edits flow back via `_on_note /
  _on_wiki`). An NPC has `page_id`; `NpcStore` reads name, fields, place (lives_in), faction (member_of), sections, secret
  (GM section "**Secret:**") and tags through `WikiNpc`, the NPC file keeps `NpcStore.OWN`. Free text for place / faction
  makes the page. NPCs without a campaign: `Wiki.general_world()`. WikiMigrate step 3 makes the pages and the knowledge.
  Journeys: the calendar holds the arrival at once, `AtlasWalk.shown_time()` counts the clock up while the party walks.
  **Wiki view (stage 3):** sidebar entry "wiki" (`wiki/wiki_view.gd`, args `{world_id | page_id[, edit] | campaign_id | view}`):
  tree by kind (places nested by `parent_title`), back / forward, `WikiHome` (recently changed, open quests, recently discovered
  from `Wiki.known_when`), since the wiki merge (December 2026, docs/PLAN-wiki-merge.md) one `WikiPage` reads AND edits an
  entry by its template (tabs, profile box with pictures `WikiImages`, sections `WikiSections`, computed `WikiComputed`,
  "Mentioned in" / "Planned in" / "Appears in" from `WikiText.mentions`); the list is `WikiList` (its filter: `WikiFilter` = the
  choices in `prefs`, several per group, `WikiFilterPanel` = the chips; `prefs.view`: the tree, or `WikiBrowser` = folders to
  click through as icons, rows or columns, made from the tree's rows) in an `AppSidePane`, beside it `WikiGallery`,
  the print view `WikiPrint`, ⌘K `WikiQuick` everywhere. View switch "players of a campaign": unknown pages
  greyed, GM parts, unknown connections and notes hidden. New pages made by the GM use `Wiki.new_page` (world templates
  `world.templates`, built-in `Wiki.TEMPLATES`; NPC → `NpcStore.create`). Pages stay in the notes ("Open in wiki").
  **People in the wiki (wiki merge, December 2026):** the views "Notes" and "Players & characters" are gone. An NPC page
  embeds `people/npc_panel.gd`, a pc page `people/character_sheet.gd` (`WikiPage`; the wiki view hands the sheet the
  changes of its character through `sync()` and does not rebuild the page for them, the sheet's "Duplicate" is
  `Wiki.duplicate_entry` through `CharacterSheet.duplicate_override`); the party page's section "party" is the
  party table `wiki/wiki_party.gd` `WikiParty` (embedded by `WikiPage._party()`, replaces `people/party_panel.gd`). A "player/<id>"
  value (pc template field "Player") is a chip that opens `PlayerWindow`; a players source offers "+ New player" in
  `WikiSelect`. Players are global: the start screen's tab "Players" (`DashboardView`, args `{tab: "players"[, player_id]}`)
  and `PlayerWindow.open(owner, player_id)` (people/player_window.gd: campaigns, `player_panel.gd`). Monsters and own enemies
  live in the compendium (`compendium/comp_enemies.gd`, `comp_enemy_ui.gd`).
  **Views of the start screen (December 2026):** `StartViews` (app/start/start_views.gd) keeps view per tab (large, small,
  list, poster), order, pinned entries, groups by world and the place of the tiles (`half` | `strip` | `side`) in app
  settings; `StartRow` lays the tiles out ("line", "flow", "list"), `StartCard` is a tile (tilt towards the pointer:
  `start_tilt.gdshader` over a canvas group; it stops following once it rests under a resting pointer, so the start
  screen holds no full-rate key then and `App.is_calm()` is true), `StartLine` a row of the list. Settings → Start screen.
  **Wiki in Play (stage 4):** dock tab "wiki" (`PlayWikiPanel`: `scene_pages()` = scene place, the place around it, NPCs with
  tokens, pages the scene text / handouts name; open quests; search), floating cards over the map (`WikiCardHost` in the
  Play view, `WikiCard`: compact `WikiPage` with the running campaign, NPC actions, note to the log, "Show on the TV" =
  `WikiCard.handout_of()` without GM parts and held back sections + known), ⌘K (`WikiQuick`, in Play entries open as cards;
  the older `PlayWikiQuick` stays for the dock's search), "Wiki card" in the token menu. The map and scene editor have the
  same card layer and tab ("Wiki" in their Layout menu, without TV and log: `WikiCardHost.campaign_of`); elsewhere
  `WikiCard.show_page/show_link` fall back to the wiki view / link window. Automatic discovery `WikiDiscover` (watched from Play's `_ready`): scene at a place, handout shown,
  NPC action (`NpcActions.run`), NPC token seen (`MapView.token_seen_by_players`, checked every second by `PlayDiscoveryBar`
  while the TV is open) only PROPOSE; the GM answers Yes / No in `PlayDiscoveryBar`; "No" is not asked again during the scene.
  **Graph and phones (stage 5):** `WikiGraphData.build(wid, opts)` (nodes = pages, edges = typed relations + [[links]];
  filters kinds / rels / links / cid / center+radius; dragged positions in `world.graph`, saved with `Wiki.save_world(w, true)`
  = no "changed"), `WikiGraphView` (force layout, drag = fixed, pan, zoom, hover neighbours, rumours dashed),
  `WikiGraphPanel` (filter bar; `new(true)` = small, no bar). Used by the wiki view ("Graph" switch, `set_graph`), the reader
  ("Around it", 1–2 steps, setting `wiki_neighbours`) and Play cards (`WikiCardHost.open_graph`). Phones: switch per campaign
  `Wiki.phones_on / set_phones` (in `campaigns/<cid>/wiki.json` next to `known` / `when`; `set_known` keeps other keys);
  `RemoteWiki` builds the list (state `wiki`), a page (player command `wiki.page`, role passed by `Remote`) and its picture
  (`/api/media/wiki_pic/<id>`): rumours title + kind only; known pages without GM parts, without `HIDDEN_FIELDS`, quest status
  only open / done, connections and `⟦id|text⟧` links only to pages the campaign knows. app.js: tab "wiki" (`playerWiki`).
  The graph follows the design: a page is the design's choice mark (`AppDesign.icon("radio_off" / "radio_on")`) with its kind's
  symbol in `AppTheme.ACCENT`, ground = design "inset", lines / labels in the theme's text colours (no colours of its own).
* **Packages (stage 6):** `packages/` – `DmcPack` (.timp = zip: manifest.json + `<area>/<entry>.json` + `media/`; reading
  only `safe_path()`s, size / count limits, newer format refused), `PkgAreas` (areas monsters, npcs, characters, roll_tables,
  encounter_tables, travel: `items / export_entry / import_entry / existing`; dependencies via `Export.need`, pictures via
  `Export.asset` / `Import.asset` (Library.import_file, provenance in source), `lib:` refs remapped, actions / regions that
  point into this workspace stay behind), `Packages` (`build`, `inspect` → entries with `existing`, `install` (monsters first;
  existing = skip unless `copy`), `installed()` in `<ws>/packages/installed.json`), `PkgBuildDialog`, `PkgImportDialog`,
  `PkgPage` (Marketplace tab "My packages"). Provenance key `package` = {id, entry, title, version} (library: source.package).
  A dropped .timp opens the import preview (app/main.gd). "Export as package …" in the compendium's monsters (own enemies), NPC panel, character sheet,
  roll / encounter tables.
  **Stage 7 (`PkgWorld`):** areas world (settings, calendar, kinds, templates; needs its pages, NPCs, world_maps), pages (fields,
  relations, body with pictures as `dmcpkg:media/…`, page picture), world_maps (the world atlas file, ids renewed, place
  page_id → imported pages), maps (library map / composite docs, assets walked by `ASSET_KEYS`, painted masks, a rendered
  picture when foreign assets are used → `_use_render` when the recipient lacks them), campaign (sessions, scenes, handouts,
  encounters, music; starts planned, nothing shown, no knowledge; current date kept), notes, designs (own folders / colour
  scheme files + accent, never switched on), calendars (CalendarFiles). `PkgWorld.shareable()` decides by library licence
  (own / free = file, foreign = `ref/` by name, resolved by name + kind on import; the build dialog lists them, the GM may
  let single ones go). Import order `Packages.ORDER`; skipped entries still serve the others (`Packages._reuse`). World target
  "new" or an existing world (pages with the same title + kind are kept, others added).
  **Updates (stage 8):** `installed.json` rows keep `hash_pkg` (the entry in the package) and `hash_local` (fingerprint here
  right after the import, `PkgAreas.fingerprint` = export + file hashes, taken at the end of the import). `PkgUpdate.plan`:
  update / same / new / conflict / mine / copy_only (campaign, world maps) / gone / deleted; `apply` updates in place
  (`PkgAreas.update_entry`, ids stay), "both" = yours stays + `import_copy` ("… (version x)"), deleted ones only when ticked.
  `PkgImportDialog.open` turns into `PkgUpdateDialog` for an installed package in another version. Built packages
  (`built.json`): "Build a new version …" keeps the id, `next_version()`, manifest `changes` ("What's new").
* **Windows that fill a screen** (player display, control picture) are never `borderless`: macOS hides a borderless window covering its
  screen when the app loses the focus. They get their fullscreen mode before `show()`. Check: `tests/tv_focus_drive.gd` (needs two displays).
* **Player display menu:** `PlayTvMenu` (split button in Play) and `PlayCalibrationQuick` (10 × 10 cm test square, measured edge).
* **Units / money / house rules:** show distances of a campaign with `CampaignUnits.text() / feet()`, prices with
  `CampaignMoney.text()` (generators: `GenEngine.price() / gold()`), rest lengths with `CampaignRules.rest_minutes()`.
* **Marketplace:** one JSON file per source (`MarketSourceFile`), categories and biomes in `MarketRules`, repositories in
  `MarketRepo`, archive rules in `library/lib_unpack.gd` (`Library.import_paths` opts.unpack).
* **Colour schemes:** `AppTheme` colours are static vars set by `AppLooks.apply()` before the window is built. Never copy one into
  a `const` or a static var; read it when you draw.
* **Light and dark:** every design has both versions. Setting `look_mode` = `light | dark | system | ""` (as the design was made);
  `AppLooks.mode` is the version in use. The other half comes from the design file (`"light"` / `"dark"`: `colors`, `inks`; for the
  shipped ones `tools/designs/versions.py`), what is missing there is worked out from the design's hues (`AppLooks.turned`, `ROLES`).
  With `system` the app follows at once, also during a game (`system_changed` → `choose`): the shell is built anew,
  `Main.before_rebuild()` saves the open editors first and the same view opens again; Play and the player display go on. The
  display's own paper colours (`tv`) are the same in both.
* **No colour made for a dark ground:** a veil under text = `AppTheme.ground(amount)`, a thing's own colour as text, icon or line =
  `AppTheme.ink(color, lift)`, the area behind it = `AppTheme.wash(color, amount)`; never `BG.darkened()` / `ACCENT.lightened()`
  for these, never `UI.icon(name, size)` without a colour on a surface.
* **Designs:** `AppDesign` (ui/app_design.gd) puts the pictures of a design folder (`assets/designs/<id>/`, made by `tools/build_designs.py`
  from `tools/designs/*.py`; the user's own in `<ws>/themes/<name>/`, made by `DesignFolder`; format in `assets/designs/README.md`) into
  the theme. Accent colours (`AppLooks.ACCENTS`, setting "accents") recolour designs with `"tint": true`. Use the kit (`UI.panel / button / sep / card`) – such
  controls follow the design by themselves. Own boxes: `AppTheme.frame()` (tiles, rows), `cell()` (very small ones), `pill()`
  (badges), `outline()` (over pictures), `card()` (a big frame whose list goes to the rim), `bar()` (hit points); `sb()` stays
  plain. `UI.card()` puts the title on a plate (`DesignCard`), `AppDesign.trail(label)` draws a line behind a heading.
  **No part reaches out of its control.** The window frame has its own gutter around the view (app/main.gd), so nothing scrolls
  under it; views use `AppDesign.view_margin()` as outer margin. Map views get `AppDesign.calm_theme()`, no frame, no pattern.
  The player display draws the same parts at its own scale (`AppDesign.box(…, k)`, `paper_vars()` for handouts).
  Pictures of all views: `tests/design_shot.gd`, of the player display: `tests/design_tv_shot.gd`.
  Popups and tooltips have drawn corners: they need `display/window/per_pixel_transparency/allowed` (else black corners).
* **Live preview of assets:** `LibLivePreview` (library/) shows a composite with the real map engine: light, particles, switches, sounds
  (setting "library_preview_sound"; silent at first while a game runs). Give it an id with `show_asset()`; it stops when it leaves the tree.
* **Enlarged tooltips:** `LibHover` (library/) shows the picture of a thumbnail big next to the pointer, assets with light or particles
  alive (a quiet `LibLivePreview`). `AssetBrowser` has it built in; `LibHover.attach(control, func(at) -> id)` adds it to any control without
  a script of its own (ItemList, Tree, Button, TextureRect); the control needs a tooltip text. Sounds keep the plain tooltip.
* **Quick filters:** `LibFilterRow` above an `AssetBrowser` (campaign, collection, "with light / sound / walls" chips, reset). Used by the
  start lists of the map editor (`EdStart`) and asset editor (`AssetStartScreen`) and by the asset dock of the map editor.
  `Library.query()` keys for it: `has`, `ids`, `not_ids`. `AssetBrowser.recall(key)` remembers size, sort order and grid / list.

## 6o. Character sheets and the rules helper ("Regelhilfe")

Built December 2026 in 16 packages (design `design-v2.md`, sections 0–7). The old flat character dictionary stays; it gets
ONE new key `sheet` (structured data, `sheet.v` = `SheetDoc.VERSION`). Everything that read flat keys before still does.

**Two kinds of flat keys** (`SheetDoc`): *state keys* (`hp`, `hp_temp`, `conditions`, the OPTIONAL `death_saves` – absent
means "not dying", never put it in a factory –, `purses`, supplies, `notes`, `status`, pictures, `light`, `name` …) are written
by everyone as before. *Projection keys* (`abilities`, `level`, `class_name`, `subclass`, `species`, `background`, `ac`,
`hp_max`, `init_bonus`, `speed`, `passive_perception`, `spell_save_dc`, `darkvision`, `save_proficiencies`, `languages`) are
written ONLY by `SheetProject.write`; `sheet.proj` holds what it wrote last. A foreign change of a projection key is detected
against `sheet.proj` (also after a restart) and becomes an override, never silently overwritten. Other modules: never write
projection keys; read them freely.

**Layers** (a file may only reference classes of LOWER layers, `class_name` / `extends` / `preload`):

| Layer | Folders / classes |
|---|---|
| 1 | `rules/` (RuleSet, RuleSets, RulesSchema, adapters, RuleEffects, CharCalc, CharBuild, CharValidate, Multiclass) · `sheets/core/` (SheetFormula, SheetTemplate(s), RulesRefs, built-in templates) · `sheets/model/` (SheetDoc, SheetProject, SheetHistory) · `tools/rules/` + `official-packages/rules-dnd5e-2024.json` |
| 2 | `sheets/migrate/` (SheetMigrate, SheetMapper) · `sheets/session/` (SheetSession, SheetActions, SheetService, SheetSnapshot) + `sheets/ui/` bases and factories (SheetWidget, SheetView, SheetWidgets, SheetViews) · `sheets/packs/` + `packages/`, `market/` (sheet templates in packages, rules package manager, settings card) · `official-packages/rules-dnd5e-2014.json` |
| 3 | `sheets/print/` + `remote/` (print HTML, phone sheet) · `sheets/stats/`, `sheets/gear/` (widgets, add panel) · `sheets/rest/` + `campaign/campaign_rules.gd` (rest dialog, house rule `hp_max_level`, table setting `phone_sheet`) |
| 4 | `sheets/wizard/` (creation + level-up assistants) · `sheets/ui/` views (tabs, paper, toolbar, issues bar) + `people/` · `sheets/play/` (table, sidebar, SheetWindow) + `play/` |
| 5 | consumers: `dice/save_bonus.gd`, `people/people_util.gd`, `links/npc_actions.gd`; tests `sheet_integration_test`, `sheet_e2e_test`, `sheet_rules_smoke_test` |

The only runtime path lookups across the rule (`load()` guarded by `ResourceLoader.exists`, graceful fallback): the widget /
view factories of `sheets/ui/` load the widget and view scripts; `SheetSession` / `SheetService` call `SheetMigrate.ensure`;
`player_panel.gd` and the toolbar open `WizardCreate` / `WizardLevel`.

**Entry points for other modules**
* `SheetSession.open(id)` – the one live session of a character (migrates on first open, derives, debounced save with
  `sheet.rev + 1`, undo/redo, listens to Play, `Campaigns.changed`, workspace and language changes). Views use it.
* `SheetService` – headless: `derived(id)`, `apply(id, action, args)` (saves at once), `add_item_by_name(ch, name, qty)`,
  `peek(doc)` (a derive that never migrates or saves; cached by rev + live state), `resolver()` (template formulas).
* `SheetSnapshot.build(id, "compact" | "full" | "paper")` – template-neutral data for print and phones (`can_tick` from
  the running campaign's `phone_sheet`).
* `SheetPrint.write / open / save_as` – self-contained HTML for the system browser; "PDF" is the browser's save-as-PDF.
* `RemoteApi` – `sheet.get` and the tick commands (`sheet.slot`, `sheet.pact`, `sheet.resource`, `sheet.inspiration`,
  `sheet.hit_die`), all gated by `CampaignRules.phone_sheet` of the RUNNING campaign (default off); `sheet.hit_die` also needs
  `allow.hp`. No rests from phones.
* `SaveBonus.detail(ch, ab)` – for a character with a sheet whose rules package is installed (rules_state "ok") the number comes
  from `SheetService.peek`, so a Play save equals the sheet's save (items, feats, manual profs, overrides); it adds `sheet`,
  `other` (bonus besides modifier, proficiency, aura) and `situational` rows (shown, never added). The aura drops out while
  Incapacitated. `class_levels()` reads `sheet.levels`. Without a sheet, for free sheets and while the rules package is missing: the old path
  over the flat projection.
* `PeopleUtil.class_line` – a class text with digits ("Fighter 3 / Wizard 2", written by the projection) gets no extra level.
* `NpcActions.give_to` – items go onto the sheet (`SheetService.add_item_by_name`: rules item by English/German name or slug,
  else compendium, else a free item; "2 Torch" = 2); without a sheet, or when the sheet refuses an item, the old notes line.

**Rules packages** (Q1: never built in). `official-packages/rules-dnd5e-2024.json` (SRD 5.2.1) and `rules-dnd5e-2014.json`
(SRD 5.1), format `table-imp-rules` v1, generated by `tools/rules/build_rules.py` (python3 -I; `--edition`, `--check`,
`--index`), CC BY 4.0 attribution in the package, `THIRD_PARTY_NOTICES.md` and `official-packages/README.md`. Index type
`rules_data` (`MarketSourceFile.APP_ONLY`: never offered by the marketplace). `RuleSets` installs them into
`<workspace>/rules/<id>.json` (atomic; sha256 checked by `OfficialPacks.download`); the ids `dnd5e-2024` / `dnd5e-2014` are
refused for package origins. Without the package a character keeps its rules id, the helper is "unavailable" (install button
`SheetRulesOffer`), values come from `sheet.proj`, free sheets work fully. Rule data uses value specs (`@pb`, `@mod.cha`,
`{ref, mul, div, add, min, max}`), never formulas; templates use `SheetFormula` (hand-written parser). Nothing under `rules/`
or `sheets/` uses `Expression` or `str_to_var` (checked by `sheet_integration_test`).

**Migration** (`SheetMigrate.ensure`, lazy on first open, idempotent): per-character backup in
`<ws>/backups/sheets-v1/<id>.json` (restore from the issues bar), rule set from the campaign system or edition signals, names
mapped by `SheetMapper` (German / English / aliases), the flat level wins, `legacy_until` turns old choice points into info,
EVERY projection value is kept (numbers → import offset overrides that follow the rules, texts → pins released when the rules
value moves, saves through `profs_extra` / `profs_removed`, abilities as `abilities_final`). An empty old save list becomes the
computed one (the same list `SaveBonus` derived from the class). Blank characters are new characters (no overrides).

**Templates** (`table-imp-sheet` v1): built-ins `dnd5e-2024`, `dnd5e-2014`, `free` in `assets/data/sheets/`; installed ones in
`<ws>/sheets/<id>.json` (`SheetPacks`, package area `sheets`, marketplace category "sheet"). Closed widget whitelist; five
view kinds (tabs, paper, table, sidebar, compact); the view per place is a setting (`sheet_view_edit/play/print/remote`,
Settings → Character sheets). A character's own template travels with its package export; official rules ids never do.

**i18n:** modules `rules`, `sheets/core`, `sheets/model`, `sheets/migrate`, `sheets/session`, `sheets/packs`, `sheets/print`,
`sheets/ui`, `sheets/play`, `sheets/stats`, `sheets/gear`, `sheets/rest`, `sheets/wizard` (catalogs found recursively by
`tools/i18n_scan.py`). Rules names and texts are package data (`name: {en, de}`), never `tr()`. Exported apps exclude
`*/i18n_??.gd`: German reaches them only through the rebuilt `official-packages/language-de.timp`.

**Tests:** `tests/rules_*`, `tests/sheet_*`, `tests/remote_sheet_test.gd`, `tests/campaign_rules_sheet_test.gd`. Tests install
the REAL rules packages into their scratch workspace (`RuleSets.install_file("res://official-packages/rules-dnd5e-2024.json",
"official")`); `sheet_e2e_test` installs them from the repository's index (offline `OfficialPacks.fetch_override`).

## 6p. Prepare map

A library PICTURE can carry zones, walls, doors and windows (`MapPrep`, map/README §47); the window is
`LibPrepareDialog` (library/README "Prepare map"). Rules between the modules:

* Whoever builds a map document from a picture calls `MapPrep.add_to(doc, item, img)` once, after the picture's final
  pose: `Play.picture_doc`, `CampaignOps.create_map_from_asset`, `LibNewMapPanel.create`, `MapEditorView.create_map`;
  `EdMapPanel` (background of an empty map) uses `MapPrep.build_walls` and
  `mark_seen` inside its undo step.
* Finished maps never change silently: `LibPrepUpdate` asks. Started picture scenes are held on what they showed
  (`LibAlignUpdate.HOLD_KEYS` has "prep").
* `meta.prep` / `meta.prepared` are internal: foreign manifests cannot set them. Packages carry record and mask.
* Dialogs after a save go through `Library.queue_question`: one at a time.

## 6q. Graphics & performance settings

Settings → "Graphics & performance" (app/settings/settings_graphics_page.gd) shows what `GfxSettings`
(gfx/gfx_settings.gd, gfx/README.md) holds: profiles and single values, separately for the main view (the GM's map in
the map editor, the scene editor and Play) and for the player display. Rules between the modules:

* One settings entry `graphics`; a missing value is what the code did before the page existed. The profile of a view
  is derived from its values, never stored. Values with an older home (`play_render_scale`, `play_weather_economy`,
  the `*_qb_anim` keys) stay there and are written through their owner, so every place shows the same.
* Read with `GfxSettings.value(view, id)`, write with `set_value` / `set_profile`, listen to `GfxSettings.bus().changed`.
* `GfxSettings.apply()` is the only place that pushes these values into objects. Whoever creates a map view that is
  the GM's map calls `GfxSettings.adopt(view, role)`; the player window is handed over with `adopt_window`; the owner
  of a quick bar's Animation button calls `follow_animations` (with plain methods of the owner: the list is static, see "Never keep a lambda in a `static var`" under "Startup log"). Other map views keep the code's own values.
* A new effect hooks into `GfxSettings._apply_view` / `_apply_window` / `_apply_app`; the page is built from
  `GfxSettings.DEFS` and needs no change.

## 6r. Settings window

`App.navigate("settings", {"tab": page})` opens `SettingsWindow` (app/settings/settings_window.gd), a real, non-exclusive window
under the tree root; the open view of the app stays as it is. Content: `app/views/settings_view.gd` (groups, pages, search,
picture at the head), one file per page in `app/settings/` (`SettingsPage`), building blocks in `SettingsKit`, pictures in
`SettingsArt` (made from `assets/textures`, no files of their own).

* Page keys: `general appearance start · tv play weather devices · rules sheets notes extensions · storage graphics about
  developer`. The earlier names `table`, `content` and `accounts` still open their pages.
* Only the colours of a design, never its drawn parts: everything is built inside `AppDesign.plainly(build)`; the view has a theme of
  its own. A panel that fills itself later wraps that, too (`ExtPage`, `SyncPanel.plain`).
* The window may stay open beside Play: rows made with `live_*` read their value again when the page is seen, a setting
  changes or the window gets the focus.
* A row = title, one short sentence, control; longer explanations stand behind its "?". Rows are found by the search through their
  meta "find".
* What the GM changes during a game stays in Play; the page "Running the game" holds habits for every session. World
  settings have a window of their own (6s).
* The shell is built anew after a change of design or language: `SettingsWindow.after_rebuild()` builds the window on the same page.

## 6s. World window, regions and the wiki, soft edges

**World window.** `App.navigate("world", {"tab": "settings", "world_id": …, "group": page})` or `WorldWindow.open()` (world/world_window.gd).
It shares its frame with the settings window: `PlainWindow` (a real window that remembers its size and is built anew with the
shell) and `SettingsFrame` (list of pages, search, messages), both in `app/settings/`. `WorldSettings` adds the title picture and
the world switcher; the pages are in `world/world_pages.gd` (`WorldPages.Page`, a page is filled when it is seen). Pages in `WIDE`
(maps, templates) use the whole room and fold the title picture. Everything that belongs to a world is set here; the World view
only shows it.

**A world as a key.** `Atlas.world_key(wid)` ("world:<wid>") works wherever `Atlas` and `CampaignCalendar` take a campaign id, and
holds the world's part only (no party, veil or trips). `Atlas.is_world(cid)` tells them apart. `AtlasPanel` hides what needs a campaign.

**Regions are pages.** A region has `page_id` like a place: drawing one makes its wiki page, renaming works both ways, a new wiki page
of the template Region waits in the list "In the wiki, on no map". `AtlasHome` finds the smallest region around each place and
region and writes it to the page's "Lies in" (`settle`, with every save of the map). What the map wrote last is kept in the world
file under `lies`: a value the user set differs from it and stays. Deleting asks what happens to the page; undo brings back both.

**Maps inside maps.** `AtlasNest` (atlas/atlas_nest.gd): a place or region can have maps of its own (`submap_id` + `level_name`, further
levels in `levels`); ask `maps_of/detail/owner/path`, never `submap_id` alone. One wiki page can stand on several maps (a town on the
world map and on the map of its region): `siblings` share name, text, knowledge (`Atlas._share`) and their maps, and "Lies in" follows
the map furthest down. While drawing use `AtlasCanvas.nested()`. `AtlasNestBar` shows the way, the levels and the question when the GM zooms
into something with a map (`map_look.dive`: ask, auto, off).

**Towns.** The map of a place (not of a region) is a town map (`AtlasTown.is_town_map`), its regions are districts. The kind of a place is
the field "category" of its page (`AtlasTown.KINDS`: symbol, usual hours, what it sells), wealth and safety of a district stand in
`WorldLocal`, its ruler is the relation "rules". Goods are the wares list "stock" of the page at usual prices; `AtlasShop.cost()` gives the
price here, `sell()` moves money and ware. Opening hours are plain text, always ask `AtlasTown.hours_at/hours_text`.

**Walking in a town.** `AtlasStroll`: the party ("") or a group (`split/join`, each with its own time) walks in minutes; `go/wait` return a
suggested encounter from the safety of the districts passed. `door/enter/leave` lead through gates and harbours.

**Players in a town.** `RemoteTown` holds what phones may see and do on released maps and checks every command again. Markers:
`AtlasMarks`. A wish to buy (`AtlasOrders`) waits for the GM (`App.ask`); only then `AtlasShop.sell` runs.

**State and notices.** `AtlasNews`: a town can be under siege, celebrate … (per campaign). The state works through `CampaignMoney.prices`,
`AtlasTown.hours_at`, `AtlasStroll.plan` and `WorldMood.here`, so nothing else has to know about it. Notices are private until `public`;
`secret` never leaves the GM's side.

**Building a town.** `AtlasPlan.make(opts)` draws a plan from a seed (SVG, districts, streets, gates, free spots); the map keeps the options in
`plan`, so its houses can be found again. The same seed must keep giving the same town: change the order of its random numbers only with care.
`AtlasBuild` puts it on the map, suggests places and people (data: `assets/data/generators/town.json`) and keeps templates in
`town_templates/`. `AtlasFind` is the search (question words, word stems, kinds, goods).

**When a map opens.** `AtlasNest.under()` reads the world's `map_look`: `dive_at` (zoom from which a place opens, 1 = the whole map) and
`dive_fill` (part of the view a region has to cover).

**Languages of the peoples.** `WorldTongues` (data: `assets/data/generators/tongues.json`): the page "People & culture" of a people, else
`languages.species` of the world, else the usual. `follow()` fills the field of a page when its people changes and leaves what was changed
by hand; `StepChoices.defaults()` does the same for a new character. Species whose rules fix the languages (2014) keep those.

**Valuables in the wiki.** `goods[].page` (world) and `things[].page` (purse) name an item page; `WorldEntries` keeps name and worth of the
goods in step both ways. Loot finds the page by its link or by name (`item_page`).

**Soft edges.** `UI.scroll()` fades at an edge while there is more behind it; `SoftEdge.on(scroll)` for scroll areas made by hand,
`SoftEdge.wrap(tree)` for controls that scroll by themselves. It is a mask by `clip_children`, which cannot be nested: only the outer
area fades, and nothing inside may use `clip_children` (round pictures: `SoftEdge.round_off()`).

**Tight designs.** `"tight": true` in a design.json narrows margins and gaps (`AppDesign.room(px)`); the Minimal design uses it.

**Settings of a world.** `WorldPrefs` (world/world_prefs.gd) holds them in the world file, one section per topic with its DEFAULTS;
ask `WorldPrefs.sec/of/world_for`, never the file. The pages are in `world/world_more_pages.gd`. What uses them:
- `map_look`: `AtlasCanvas.look()`; `AtlasPins.arrange` decides per zoom which places are a pin with a name, a pin, a dot or hidden
  (`WorldPrefs.rank`: own choice, population, symbol). The selected or pointed-at place always has its name.
- `travel`: distances in km / mi (the map keeps its scale) and the pace; a campaign's own pace wins.
- `players`: state of new places, names of unknown NPCs (`npc_name`, `fighter_name`), what the phones offer.
- `compendium` (`sources`, `banned`): `Compendium` marks the rows the world in use leaves out (`_off`). `search/count/type_counts`
  skip them; `{"all": true}` for anything that must resolve what already exists (sheets, pictures, "Everything installed").
- `languages`, `names`, `tables`: rules and sheets, name generator, loot and encounters without a table of their own.
- `start`: copied once into a new campaign.
- `guard`: `WorldPrefs.refuse(wid)` before every change to maps, regions, places, world pages. Play state, sync and package updates
  are not blocked. Archived worlds are only left out of the start page.

**Units of length.** `CampaignUnits`: `base` ("" = as in the source, "ft", "m"), an own unit, and one of MODES for map / sheet × GM /
players. All output goes through `text()` or `CompUnits.convert_*`, so a new place that shows a length must use them too.

**Other measures.** `campaign/measures.gd` does the same for weight and volume (world section "measures"); lengths and distances convert
through it into texts too. `WorldPrefs.travel` holds own steps of distance (`steps()`, the longest that fits is used). The page
"Measures" sets all of them at one go (`WorldOps.set_measures`). Rules always count with the exact values.

**What applies in one part of a world.** `WorldLocal` (section "local") keeps climate, currency, price level, goods and mood per wiki
page of a region or town. A page that says nothing inherits from what it lies in, then from the world; `here(cid)` is where the party
stands. New local settings: a key in `EMPTY`, a row in `edit()`, then `WorldLocal.value(cid, key, fallback)`.
- *Climate:* `CampaignCalendar.moved()` writes `zones` [{t, climate}] into the campaign's calendar when the party moves, so past
  weather never changes. Everything that needs the climate asks `climate_at(cid, t)`.
- *Money:* `CampaignMoney.currencies()` = the coins of the world plus "foreign" ones; all coins of a purse have ids of their own, so
  one purse holds several currencies. `local()`, `prices()` and `factor()` serve shops and loot. Valuables stand in the purse under
  `THINGS`; code that walks over a purse must go by the coins, not by the keys.
- *Mood:* `WorldMood.Bar` in `AtlasPanel` suggests; only the GM applies.

**Festivals, eras, clock.** `WorldFeasts` (section "feasts") puts festivals into `CampaignCalendar.events_on_day` as copies with
`feast`; they are no events of the campaign and are edited through the world. Reminders come only when the party is where the festival
is held. `sky` and the colour of moons change `light_state`. Eras, the text for the years before them, the clock and the names for
times of day are part of the calendar definition (`eras`, `before`, `clock`, `watches`): pass the definition to `time_text(t, def)`;
stored dates and date fields keep the running year. The chronicle has no data of its own: wiki pages "event" by `year`.

**Their wiki entries.** `WorldEntries` (world/world_entries.gd) makes the page of a festival (template "festival", `feast.page`) and of an
era (`def.eras[].page`) when it is stored and keeps both sides alike: `write_*` towards the wiki, `page_changed()` (from `Wiki`) and
`read_all()` (files changed outside) back. An entry the GM deleted is not made again by itself. A definition that goes to
`set_definition` from an editor passes `write_eras` first. Currencies get a page only on request (section "entries"). The wiki sections
"feast" (on a festival) and "festivals" (on places, regions, deities) read the calendar.

**Gods and factions** are wiki pages. The deity of a character is `doc.deity` (a name); its wiki page follows (`WorldGods.follow`).
`WorldFactions` holds own steps and the standing per campaign (`campaign.standing`); the field "reputation" of the page is only the
start. Always read it with `standing(cid, page)` and name it with `label(wid, key)`.

**Taking settings along.** `WorldReuse.PARTS` lists which sections belong to which page of the window; it drives world templates
(`world_templates/*.json`), taking over from another world and "Reset this page". A new section needs an entry there, and in `remap()`
if it names wiki pages (package import).

**Quitting.** `App._release_statics()` empties static variables that hold objects, Callables or script RefCounteds before the engine
tears down GDScript. A lambda still kept in a static then aborts the process ("recursive_mutex lock failed").

**Status bar.** `StatusBar` (`ui/status_bar.gd`) is the last row of Play (`PlayStatus`), the map, scene and asset editor: state · hint
or message · values. A view makes it with its values (`setup(view, items)`), binds it to its workspace (`EdWorkspace.bind_status`: the
two entries in the "Layout" menu) and only tells it what is new: `set_state`, `set_job`, `set_hint`, `put(id, text)`. What is shown and
in which order belongs to the GM (setting `status_<view>`); a new value needs a `rank` (the highest goes first when it gets narrow) and
`off` when it is not shown at first. `App.toast` goes into the bar in sight; errors, texts of several lines, what has no room and
messages during a dialog are cards above it. What lies over the views (the dice tray) follows its height with `StatusBar.follow`.

## 6t. Dragging, undo, keys, introduction (31 December 2026)

**What is dragged.** Sources build their dictionary with `DragData` (`links/drag_data.gd`), `WikiDrop`, `EnemyDB` or the library and show
it with `DragCard.put(control, name, icon)` instead of `set_drag_preview`; targets read it with the readers of `DragData`, never with
their own keys. In `_can_drop_data` a target says what a drop would do – or why it does nothing – with `DragCard.say`. A whole area
(panel, list, tab strip) takes drops through `DropVeil.over(area, {takes, plan})`: a sheet that lies over it only while something fitting
is on its way, so its buttons need no code of their own. Both work with *plans* `{ok, text, run}`: nothing changes before `run`.
In Play `PlayDrop` is the one place that knows what content does with a figure or a place; the map (`PlayMapDrop`), the rows of "Tokens"
and the fight tab only ask it. What a drop puts on the running map belongs to the scene's saved state (`PlayPins`), never to the map file.
Tabs open a side that is folded, and other tabs, when the pointer waits on them with something in hand (`EdDockDrag`).

**Taking back.** A small change that is easily made by mistake gets no question but `App.offer(text, tr("Undo"), fn)`: a message with a
button. On the running map `PlayHistory` (`Play.history`) watches the state and makes the steps by itself; a new thing that is
saved in the scene's state is part of it without a word, one that lives elsewhere needs an entry there. Sound, weather, calendar and the
player display have switches of their own and are left out on purpose.

**The player display** is controlled in one place, `PlayTvButton` with its menu, in Play and in the scene editor. The dock tab "Display"
(`tv`) holds the picture and all settings of it. A panel that was merged into another one is named in `merged` of
`EdWorkspace.setup`: saved arrangements follow.

**Keys.** Code is written with the *standard* key of an action. `KeyMap.read(view, event)` turns the key that was pressed into it, so a
`match e.keycode` stays as it is; actions without a standard key arrive as meta `action`. A view with keys of its own carries the meta
`keys_view`. Tooltips, menus, hints and toasts are written with standard keys too: `KeyMap.fit` puts in the user's keys centrally
(double replacing would be wrong, so never `KeyMap.text` in a tooltip). Labels that show a key call `KeyMap.text(id)` and follow the
setting `keys`. A new key: a row in `KeyMap.ACTIONS` (or a tool with a key in one of `TOOL_TABLES`), German title, done: settings page,
warning about double use and the list in the introduction read the same table. A control whose text names a key that cannot be changed
carries the meta `own_keys`.

**Introduction.** A new view or a new feature that does not explain itself gets a page in `intro/` (see intro/README).

## 6u. Enemies, movement of figures, breaks, generators (31 December 2026)

**One bestiary for every place.** `EnemyFinder` (enemies/) is the only list of enemy types: scene editor (tool "Enemies", wide panel), Play (panel
"Enemies"), "Set type …", stat blocks of NPCs, loot tables; the Compendium shows its Monster area with the same views (`CompMonsterViews`). What
a click or a drag places is an `EnemyPick`, shown by `EnemyPickCard`. Where several figures stand is decided by `FigureSpots` (map/) for the preview
(`FigureGhosts`) and for the drop itself, so what is seen while dragging is what comes.

**Pictures of creatures.** Always ask `EnemyArt`: own token or portrait → picture of the entry → the picture style's one for the kind of creature → letters.

**Movement** of hit points and conditions follows `HpMotion` (map/), a record {from, to, at} read against the clock – never a Tween per bar: lists are
rebuilt while a bar moves. Everything the GM sees and everything the players' display shows is a switch of its own; new effects need both.

**Pause screen.** `PausePics` (choice), `PlayPause` (picture and sound of the running pause), `PausePainter` (drawing, also in previews). Pictures come from the
area `breaks` of the picture styles or from the Library.

**Generators.** Four static stores with a hub each: `GenHistory` (everything rolled), `GenLists` (what is drawn from; `draw` instead of reading the
JSON), `GenKit` (own generators), `GenPacks` (list packages, read only). Rule: as long as the GM changed nothing, a seed gives the result it always
gave. Results made elsewhere (loot, encounters, tables) go through `GenHistory.add` too. Texts for the GM alone are marked `gm` on the
field; whatever leaves for the players (copy, page) has to leave them out. Details: gen/README.

**Long lists** are drawn, not built: `DrawnList` (ui/) takes rows with their height and four functions (paint, part, tip, drag).

## 6v. Systems: macOS and Windows (January 2027)

* **One place:** `core/platform.gd`. Ask `Platform.windows()` / `mac_keys()` for what the interface says (`DMC_OS=Windows` shows it on a
  Mac) and `OS.get_name()` before anything that runs a program of the system.
* **Texts** are written for the Mac: `⌘ ⌥ ⇧ ⌫` and "Finder". `I18n.catalog` turns them into "Ctrl+Z", "Strg+Z", "Explorer" for every
  text that goes through `tr()`; tooltips, menus and messages put together in the code are fitted by `KeyMap`. A text that names a Mac
  program needs a second one for Windows (`Platform.windows()`). Say "this computer", never "this Mac".
* **Keys:** `KeyMap.HABITS` = other standard keys off the Mac (Ctrl+Y). What AltGr types arrives as Ctrl+Alt and is never a shortcut
  (`UI.altgr`, `KeyMap.typed`); test redo with `UI.is_redo_key`. In texts Ctrl + arrow, Backspace, Del go by words (`RichEditor._key`).
* **Wheel:** a touchpad sends small parts of a click. Zoom with `UI.wheel_factor`, turn in steps with `UI.wheel_steps`, and ask
  `UI.wheel_pan` first (setting "Wheel and swiping move the map").
* **Paths** always have "/". Everything the system hands over goes through `Platform.home()`, `env_dir()`, `paths()`, `local_path()`;
  "is this a file here?" = `Platform.is_local()`. Names of new folders: `Platform.tidy_name()` (Windows keeps CON, NUL, COM1 …).
* **PowerShell** (`Platform.powershell`) for what Windows offers to scripts only: encrypting secrets (`SyncSecrets`, backend "login"),
  pictures and files on the clipboard (`NoteImages`). Blocking, half a second: never on the main thread. No double quotes in a script.
* **Updates** (`AppUpdate`): on Windows the app renames its own running files as its last step and starts again.
* **Checks:** the workflow `.github/workflows/windows.yml` builds both versions and runs `tools/windows/check.gd` on computers with x64 and
  ARM processors: system functions, a picture of every view, first start, installer. Start it by hand or push the branch `windows`.
