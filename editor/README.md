# Map editor (`editor/`)

`MapEditorView` (`map_editor_view.gd`, view id `map_editor`) builds MAP FILES: library items of kind `map`
(`Model.map()` documents). It hosts a `MapView` (engine, `map/`) and around it:

```
top bar      All maps · name · undo/redo · View ▾ · Player view · Map settings … · Scenes with this map (N) ▾ ·
             + New scene with this map · Layout ▾ · save · Export ▾ · ⋯
rail (left)  EdRail — labelled tool rail, five sections + Select, footer "Set up a scene …"
canvas       MapView · level bar · hint for maps that still hold tokens / areas · quick bar (bottom centre)
dock (right) Properties · Layers · Assets   (AppTabPages, width setting "editor_dock_w")
status bar   save state or background job · tool hint or message · selection · size · cell · pixel · zoom (`StatusBar`)
```

All changes go through ONE `EdHistory` (undo / redo, `UndoRedo` freed with the history), all tools derive from
`EdTool`. Since the scene-editor package (P1–P8) the map editor has **no scene mode** any more: tokens, free areas
(regions), fog, music and triggers are set up per scene in the scene editor (`scene_editor/`, view `scene_editor`,
`SceneEditorView extends MapEditorView`, see below).

```
App.navigate("map_editor", {map_id})      open that map; also {level} (show it) and {section} (map settings there, e.g. "size")
App.navigate("map_editor", {new = true})  create a map and open it
App.navigate("map_editor")                start screen (recent maps) or the map that is open
App.navigate("map_editor", {scene_id})    redirected to the scene editor (scenes always open there)
```

## Rail (EdRail) and shortcuts

Every tool key can be changed (Settings → Keys, `KeyMap`, docs/ARCHITECTURE.md §6t): code and tooltips name the standard
key, the rail asks `tool_key_text(id)`. The last page of the introduction ("?") lists the keys in force.

`EdRail` (`ed_rail.gd`) is the labelled rail of the map editor and the scene editor: Select on top, then the sections of
`MapEditorView.TOOL_GROUPS` (accordion in the map editor: only the section of the active tool is open, a section head
activates its last tool; the scene editor shows a flat rail). Each row is icon + short label (`TOOLS[i].label`) + key hint.
When the canvas would get less than `RAIL_CANVAS_MIN` (480 px) the rail folds to an icon strip (`set_compact`,
`sync_rail_layout(width)`). At a short window the footer's text folds away and a text-only footer hides
(`footer_fold_level()`); rows that still do not fit scroll with a visible scrollbar.

| Section | Tool | Key | What it does |
|---|---|---|---|
| – | Select | V | select, move, rotate, scale (a corner past the centre mirrors), marquee; click selects a whole group, ⌥click a single part; double-click / ⌘click select locked items; "Align map …" mode (`begin_align`, `EdFit`) |
| Terrain | Brush (terrain brush) | Y | paint up to 6 texture slots; paint / flood fill / erase; time-based airbrush (see Wave 6); `[ ]` size, `⇧[ ]` / `{ }` intensity, ⌥ + wheel size, ⇧ + wheel intensity; `0`–`6` slot, ⌥click picks the texture under the cursor; one stroke = one undo step; blending Organic / Smooth |
| Terrain | Water | U | brush strokes, rectangles, ellipses, polygons; presets, shore, depth, animation |
| Terrain | Cave (cave brush) | C | carve / fill (⌥ inverts); walls follow the contour; "Bake to walls" |
| Terrain | Path | A | click points or drag freehand; smoothed textured path (road, hedge, fence, wall art); optional blocking; "Create wall along path" |
| Build | Building | B | drag a room / click a polygon: floor + wall art + vision wall as one group; mode "Door / window" cuts openings |
| Build | Room | R | rectangular wall rooms (merge / carve with ⌥) |
| Build | Floor | E | rectangle / ellipse / polygon floor shapes with texture, rotation, rounding, outline |
| Build | Wall | W | vision / light / sound walls |
| Build | Door | D | doors and windows in walls (grid snapping, see Wave 5) |
| Build | Roof | H | gable / hip / flat roofs; "Roof over the selection" |
| Build | Stairs | – | stairs between levels (wave 7) |
| Furnish | Object | O | place library objects and composites |
| Furnish | Scatter | X | scatter a set of assets with density, spacing, jitter, scale range; ⌥drag removes |
| Furnish | Prefabs | Q | save the selection as a prefab, stamp it; `R` rotates by 90°, ⌥wheel by 15° |
| Lighting & vision | Light L · Sound source S | | lights and sound sources of the map |
| Annotate | Text J · Draw P · Note pin K · Measure M | | text labels that belong to the map, GM drawings, note pins, rulers |

Off the rail, still loaded and reachable through `set_tool(id)` (no letter key; the retired letters T N F I Z G choose
nothing): `image`, `grid`, `trace` (their settings are in the Map settings window; "Fine-tune on the map" starts the
grid tool, "Edit on the map" the trace tool) and `token`, `region`, `fog` (they belong to the scene editor). Choosing the
grid tool, or changing the grid's look / ticking "Show grid", turns a hidden view grid (quick bar) back on
(`reveal_view_grid()`).

Common to all drawing tools:

- **Snapping** to the grid (quick bar "Snap", ⇧S); hold **⇧** while dragging to bypass it.
- **Esc** cancels the gesture, **Enter / double click / right click** finishes a path or polygon,
  **⌫** and **⌘Z** take back the last point while drawing.
- **⌘click** selects an existing item of the tool; the options then edit it, handles reshape it
  (double click the outline inserts a point, ⌥click / right click deletes one).
- **`[` / `]`** and **⌥wheel** change the brush size of the brush tools.
- Live preview is the real renderer: the item under construction lives in the document inside an
  open history transaction, so one gesture is exactly one undo step.
- A click on a texture in the **Assets ▸ Textures** tab goes to the active tool. Every tool
  remembers its last texture (`EdTexturePalette.remember / recall`).

Global: ⌘Z / ⇧⌘Z undo / redo · ⌘S save · ⌘C / ⌘V / ⌘D copy / paste / duplicate · ⌘G / ⇧⌘G group / ungroup ·
⌘A select all · `[` `]` z-order (select tool) · arrows nudge · ⌫ delete · + / − zoom · ⇧1 fit · ⇧0 100 % ·
⇧G view grid · ⇧S snap · ⇧P player view · ⇧PgUp / ⇧PgDn level above / below.

## Editor workspace

The map and scene editors start in **Studio** with pinned tools on the left and a tab group on the right.
The Layout menu also offers **Adaptive docks** (hover drawers), **Asset workspace** (library below the map)
and **Free workspace** (floating panels inside the editor). Each editor remembers each preset independently.
Choose a panel by name in the Layout menu to bring it back.

Click the pencil next to **Layout** to edit the interface. Click the checkmark to finish. New workspaces start
with editing off. Both editors remember their own edit mode. When editing is off, the move grips disappear.
You can still select tabs, resize panels and floating windows, collapse or pin docks, and maximize a tab.
Turn editing on to move tabs, reposition toolbars or use **Reset this layout**.

* Drag a tab onto a header to reorder it. The centre of the docking cross groups tabs. Its arrows split
  the target horizontally or vertically. Repeat on either child to nest splits. Drag a divider to resize.
* Drop on the canvas to float a panel or on an outer edge to dock it. A floating panel moves by its grip
  and resizes from its lower right corner. Right-click a tab or grip for placement and visibility options.
* The arrow collapses a whole side into an icon strip. Hover over an icon to open the drawer over the canvas.
  Pin it to reserve space again. Double-click a tab to maximize it. Escape restores it. F2 toggles the docks.
* Select previews the first visible hit before a click. Image objects use a translucent silhouette
  (`hover.gdshader`) on the GM overlay. Figures and other foreground items use their map outlines.

Two panels more wait in the Layout menu and are not part of an arrangement until they are shown: **Wiki**
(`PlayWikiPanel` with `place_of = wiki_place`) and **Generators** (`EdGenPanel`), registered in
`_build_shared_panels()`; the scene editor adds **Scene** and **Handouts**. `wiki_place()` says what they are about:
`{scene, cid, wid, scenes}` – the current world and the scenes with this map here, the open scene in the scene editor.
Wiki pages open as cards over the map (`WikiCardHost` in `map_host`), without the TV and the session log.

### The workspace in every view with a canvas

Play and the asset editor use the same `EdWorkspace` (`ed_workspace.gd`, loaded by path). What a view adds:

* `register(key, title, icon, content, opts)`, options: `extra` (hidden until shown), `join` (the panel it becomes a tab
  of the first time), `strip` (the edges where it is a slim bar without a header, a normal panel elsewhere), `home` +
  `places` (a place of its own over the canvas, the turn strip in Play), `form` (told what it is: `"strip:<edge>"`,
  `"panel"`, `""`), `wide`, `tip`.
* `setup(center, setting, width, opts)`, options: `plans` (four arrangements of its own:
  `{mode: {name, roots, strips, folded, sizes, windows}}`, a tree is an Array of tabs or `[axis, ratio, tree, tree]`),
  `first`, `order` (who gets the whole length of an edge), `min_center` (the side used longer ago folds itself before the
  canvas gets narrower; not saved), `over` (z index of drawers and windows), `occasion` + `busy` ("another arrangement
  during a fight", `set_busy(on)`).
* From outside: `reveal`, `hide_panel` (keeps its place), `has_panel`, `is_front`, `select`, `page`, `put(key, place)`,
  `place_of`, `set_page_hidden` (switched off by the view: module, world map), `replace_page`, `set_badge`; signals
  `layout_changed`, `page_changed`, `editing_changed`, `covered(rect)` (an open drawer lies there).
* Option bars that become a block at the side are built with `FlowGroups` (`ui/flow_groups.gd`).

`ed_dock_layout.gd` holds the split trees, strips and homes and validates saved settings. `ed_workspace.gd` builds an
`AppTabPages` for each group and reuses the panel contents across layout changes. The editor stores
layouts under `dock_setting() + "_layout_v1"` in app settings, outside the document and its undo history.

The map editor registers the following pages in `_build_dock()` and adds the tool rail separately.

* **Properties** (`props`): ONE scroll with the active tool's options on top (heading "Tool: …", foldable), the
  inspector of the selection (`EdInspector`, its own scroll disabled) below, and a pointer box "Map settings …" at the
  bottom. The former tab ids still work: `"tool"` scrolls to the top, `"inspector"` / `focus_inspector()` scroll so the
  inspector's TOP is in view (after the layout of a rebuilt inspector), `"map"` opens the Map settings window.
* **Layers** (`layers`): `EdLayers` — levels section + outliner (see Wave 9).
* **Assets** (`assets`): `AssetBrowser` with filter chips from `asset_tabs()` (built from `ASSET_TABS`). The map editor
  makes no tokens, so it has no "Tokens" chip and "All" leaves creatures out; token PICTURES stay reachable through
  "All". The scene editor (`allows_tokens()`) keeps every chip. Click = use the asset with the matching tool, drag =
  drop on the map.

## Map settings window (EdMapSettings)

`EdMapSettings` (`ed_map_settings.gd`) is a NON-modal, embedded `Window` (approved preview "MapSettings") with a
navigation on the left and `EdMapPanel` (`ed_map_panel.gd`, one scroll) on the right. Opened by the top bar button
"Map settings …", the map's context menu, the Properties pointer and `show_map_properties(section := "")`; Esc / Close
hide it, it hides with its editor; ⌘Z / ⇧⌘Z / ⌘S typed in it reach the editor. Every change is one undo step of the
editor and shows on the map at once.

| Key | Section (DE) | Content |
|---|---|---|
| `background` | Map image (Kartenbild) | picture / video map from the library, fit mode, "Align map …", "Use hex grid" |
| `grid` | Grid (Raster) | type, cell size, 1 cell =, offset, colour, opacity, line width, Show grid (the map's own), Show the grid on the TV, snapping, Reset grid, "Fine-tune on the map" |
| `trace` | Trace image (Pausbild) | GM-only drawing templates (add / edit / remove, never exported) |
| `size` | Size & levels (Größe & Ebenen) | map size, ground (for footsteps, per level), levels (alias `general`) |
| `tv` | TV | cell size on the player display |
| `sounds` | Background sounds (Hintergrundgeräusche) | sounds of the map in every scene on it |

`current_section()` is the highlighted section; scrolling updates it (a nav click on one of the short last sections
keeps its highlight at the end of the scroll). Public API of the panel: see "Wave 7: map properties" below.

## Scenes of the map (EdScenes)

`EdScenes` (`ed_scenes.gd`, `ed.scenes`): the top bar menu **"Scenes with this map (N) ▾"** lists the scenes that use
the open map (most recent first) and opens one in the scene editor; **"+ New scene with this map"** asks campaign /
session (or a new session) / title, creates the scene and opens it. The rail footer **"Set up a scene …"** does the
same (no scene → new, one → open it, several → the menu). A hint on the canvas appears while the map file itself still
holds tokens or free areas ("Create a scene from this map"; areas of rooms / buildings are map content); the migration
`scene_editor/scene_migration.gd` moves such tokens / free areas into scenes.

No scene mode: `{scene_id}` navigations and `open_scene()` go to the scene editor view (`SCENE_EDITOR_VIEW`). In the
map editor (`allows_tokens()` false) token pictures that arrive (library drops, the palette, files, the clipboard,
"To token") become PICTURES (objects on the Characters layer); creatures are refused with one toast
(`tell_tokens_refused`, "Figures belong to scenes …").

## Quick bar (ui/quick_bar.gd)

`QuickBar` starts at the bottom centre of the canvas with **Grid · Snap · Animation │ Select · Pan · Fit**.
With layout editing on, drag its grip to the left or right edge for a vertical strip, or to the top or bottom for a
horizontal strip. Click the grip to rotate. Escape cancels a drag. The Layout menu also offers these four
positions and an independent vertical layout for the level bar. Each preset remembers both choices.
Play keeps its bottom bar. Grid, Snap and Animation are view settings outside the document and undo history.

| Button | Effect | Setting | Key |
|---|---|---|---|
| Grid | `set_view_grid(on)`: off hides the grid in this editor (`MapView.set_grid_override`); the map's own "Show grid" (Map settings › Grid) is what Play and the TV follow | `editor_qb_grid` | ⇧G |
| Snap | `set_snap(on)` for every tool | `editor_qb_snap` | ⇧S |
| Animation | `set_animations(on)` → `MapView.set_animations_enabled`: light flicker, composite keyframes, water, videos and composite particles freeze | `editor_qb_anim` | – |
| Select / Pan | the select tool / pan mode (a left drag pans, tools get no presses; Esc, V or any tool ends it) | – | V |
| Fit | fit the map into the view | – | ⇧1 |

The scene editor uses the prefix `scene_qb_` (`quickbar_prefix()`). Bottom-centre banners (`LibActionBanner`) keep
clear of the bar (`RESERVE_META` on the host).

## Scene editor: how SceneEditorView extends MapEditorView

`SceneEditorView` (`scene_editor/scene_editor_view.gd`) is a subclass: it inherits the document, history, MapView,
EdScene overlay saving (`<scene_dir>/map_overlay.json`, the map file stays unchanged) and replaces the shell through
these overridable methods of `MapEditorView`:

| Method | Map editor | Scene editor |
|---|---|---|
| `scene_shell()` | false | true (edits scenes) |
| `allows_tokens()` | `scene_shell()` | true (places tokens; full Assets chips) |
| `_new_scene_state()` | `EdScene` | states-only subclass (`SeSceneState`) |
| `tool_defs()` / `tool_groups()` / `tool_script(id)` / `rail_top_tools()` | `TOOLS` / `TOOL_GROUPS` / `editor/tools/tool_<id>.gd` / `["select"]` | its own table and scripts (`scene_editor/tools/`) |
| `rail_accordion()` / `rail_footer()` | true / "Set up a scene …" | false / text-only "The map is fixed" |
| `quickbar_prefix()` | `editor_qb_` | `scene_qb_` |
| `dock_setting()` / `dock_default_width()` | `editor_dock_w` / `DOCK_W` | its own |
| `pickable_kinds(kinds)` | unchanged | structural map kinds left out |
| `_build_dock()` | registers Properties, Layers and Assets | registers `SePanel` as Properties and the scene asset library |
| `_build_start()` / `_build_editor()` / `_build_topbar()` / `_build_statusbar()` / `_build_quickbar()` / `_build_map_settings()` | the map editor's | scene-specific controls, no map settings window |
| `open(args)` / `open_scene(sid)` / `open_map(id)` | maps; `{scene_id}` redirects | scenes; never opens a map file |

`tests/mapeditor_shell_test.gd` (I) checks a subclass without top bar / status bar / quick bar / start screen.

## Architecture

| File | Role |
|---|---|
| `ed_tool.gd` | `EdTool` base: `on_press / on_move / on_release / on_right_click / on_key / on_wheel`, `cancel`, `cancel_gesture`, `undo_step`, `build_options`, `hint`, `draw`, `accept_asset`, `section_form` |
| `ed_shape_tool.gd` | `EdShapeTool`: shared gesture state machine (rect / ellipse / polygon / path / stroke) and node editing for path, floor, water, roof, building |
| `ed_brush_tool.gd` | `EdBrushTool`: brush size, `[ ]` (`bracket_dir(e)` / `is_brace(e)` also read the typed character), cursor, sliders (terrain, cave, scatter) |
| `terrain_ticker.gd` | `TerrainTicker`: per-frame clock (child of the editor, `process_priority` 1000, runs only while a terrain stroke is held) so the airbrush builds up while the mouse stands still |
| `ed_mask_undo.gd` | `EdMaskUndo`: tile-based (128 texel, PNG-compressed) undo of painted masks; only touched tiles are stored |
| `ed_texture_palette.gd` | `EdTexturePalette`: one `ItemList` with built-in + library textures, lazy thumbnails, last texture per tool |
| `ed_history.gd` | transactions over items (`touch`) and document sections (`touch_section`, incl. `terrain` / `cave`), merge keys, custom actions |
| `ed_move_follow.gd` | `EdMoveFollow` (`ed.follow`): what follows a step of the shared move and when — sight as a look ahead, dear steps, catching up (see "Moving items") |
| `ed_ops.gd` | geometry and kind helpers (`LAYER_KINDS`, `Z_KINDS`, `LOCK_KINDS`, `kind_label / kind_plural / kind_icon`, translate / rotate / scale) |
| `ed_form.gd`, `ed_forms.gd` | declarative forms with animated folds; forms for path, shape, water, roof, label, trace |
| `ed_inspector.gd`, `ed_layers.gd`, `ed_outline.gd` | inspector (single + multi edit), layers, outliner tree (one `Tree`, no control per item) |
| `ed_export.gd` | image / UVTT / Foundry export; `doc_with_derived(ed)` adds cave and blocking-path walls |
| `ed_rail.gd` | `EdRail`: the labelled tool rail (accordion / flat, icon strip, footer that folds at a short window) |
| `ed_map_settings.gd`, `ed_map_panel.gd` | `EdMapSettings` window (navigation + `EdMapPanel` sections) |
| `ed_scenes.gd` | `EdScenes`: scenes menu, new scene with this map, rail footer, the tokens / areas hint |
| `ed_scene.gd` | `EdScene`: the scene state (overlay compose / write) the scene editor inherits |
| `../ui/quick_bar.gd` | `QuickBar` (shared with the scene editor and Play) |
| `tools/tool_*.gd` | one class per tool |
| `i18n_de.gd` | German catalogue of the whole editor (keys = exact English source strings; `##context` suffixes where another module translates the same English word differently) |

Adding a tool: create `tools/tool_<id>.gd` (`extends EdTool` or one of the bases), add it to
`MapEditorView.TOOLS` (title, short rail label, key, icon) and to one `TOOL_GROUPS` entry (a tool in no section is
off the rail). Tools that take clicked
library assets themselves also go into `ASSET_TOOLS`.

Thumbnail callbacks must not be lambdas of a tool (tools are `RefCounted` and may be gone when the
thumbnail arrives): use `EdTexturePalette.icon_to.bind(node, tag)` / `icon_to_item.bind(list, i, id)`.

## Moving items (the shared move, performance package 2)

Every tool that drags items (select, object, token, light, sound, note, text, image, draw, region, trace, shapes, the
figure tools of the scene editor) calls `ed.begin_move(p, dup)` → `ed.update_move(p, mods)` once per frame →
`ed.end_move(commit)`. The rules:

* **The items follow in every step.** `update_move` writes `start + delta` into the document and the nodes
  (`_move_step` → `_apply_move` → `MapView.move_items` → `flush_updates`) inside ONE open history step; `end_move(true)`
  commits it (one undo step, plus the drop rule), `end_move(false)` rolls it back. Nothing spaces the place of the items
  out any more. Never add a time gate in front of `_move_step`.
* **What follows from the place may wait** (`EdMoveFollow`, `ed.follow`):
  * Sight. From the first real step to the end the view holds it (`MapView.hold_sight`); after each step
    `follow.look()` asks for a look ahead (`MapView.look_ahead`: shown, nothing explored, `vision_changed` not sent,
    switch `MapView.live_drag_vision` — off = sight waits for the release). A look dearer than `SIGHT_DEAR_MS` is
    followed by a pause of `SIGHT_PAUSE` times its cost — since performance package 4 that is the look of ONE moved
    figure (about 7 ms, worked out in the frame) or of a wall dragged next to figures; two and more moved figures are
    worked out on worker threads and a look costs 2 to 4 ms (`map/README.md` §6a), so nothing is paused.
    `follow.end()` lets go and works the real sight out once:
    a cancelled move explores nothing, a finished one only its end. Explored fog is never saved by the editors anyway
    (`EdOps.strip_explored`).
  * A step that alone costs more than `DEAR_MS` pauses the following steps for `PAUSE` times its cost. Meanwhile, and
    for more than `MOVE_LIVE_MAX` (300) moved items, the items wait (`move_outlined()`) and the overlay draws ONE frame
    at the newest position (`move_outline()`, the bounds of the MOVED items; it does not depend on `SEL_DRAW_MAX`).
    Waiting steps are caught up when the pointer rests (`catch_up_move`, a timer) and on release. Only the step is
    measured, not what the frame draws after it: a wall on the stress map (300 walls, about 9 ms a step) is NOT spaced
    out, it follows in every frame and those frames take about 24 ms (rebuilding walls locally is package 4).
  * Link feedback (`EdLinks.update_plan`) runs in every step: the possible parents are collected once per move
    (`MapLinkDrop.parents_for`, `EdLinks.reset_plan`). The drop (`apply_drop`) reads the possible parents from the
    whole map again, once per fixed layer of the dragged items, not once per item.
* **One exit, and no move is left behind.** A move ends through `end_move` or, when its document goes away (another
  map, closing, a level switch), `_drop_move`; both let go of the sight. Do not write `_move = {}`. A move whose
  release never arrived is finished where it stands (`end_move(true)`) by the next left press (`_on_map_input`) and by
  the next `begin_move`. The player view (⇧P) lets the release of a press from before it through for the same reason.
* **Rotate / scale handle of the select tool.** Same rule for sight: `_begin_transform` calls `follow.begin()`, each
  step `follow.hold()` … `follow.look()`, `end_transform` and `cancel` call `follow.end()`; a press ends a gesture that
  lost its release. Its steps keep `live_ready` / `_pace_live` with `EdMoveFollow.DEAR_MS` as the limit.
* `_live_next` / `live_ready` / `live_update` / `_pace_live` are otherwise for gestures whose own overlay follows the
  pointer in every frame (wall points, 3 ms rule). They do not reach the shared move.
* Test: `tests/drag_follow_test.gd`. Benchmark with a window: `tools/perf.sh res://tests/review_perf_drag.gd 420
  P2_WAIT=480 P2_MORE=1` (`P2_MORE` adds the release of all monsters, the handle with player characters and a light).

## Autosave and movement (performance package 5)

`_on_autosave` saves two seconds after the last change (`AUTOSAVE_SEC`), never inside a gesture, at the latest
`AUTOSAVE_MAX_SEC` after the first unsaved change. Since performance package 5 it also measures how long each autosave
blocked the window (`_autosave_ms`). When that was `AUTOSAVE_SLOW_MS` or more (a very large map: 33 ms, the frame with
it 33 to 57 ms) and something moves (`App.is_calm()` is false), `_autosave_waits()` puts it off by 0.3 s at a time, for
`AUTOSAVE_CALM_SEC` at the most, so the long frame does not fall into a pan or a zoom. It never waits past
`AUTOSAVE_MAX_SEC`, for the retry after a failed save, or while the view is hidden; `save_now()` called by anything
else, `save_sync()` and `close_map()` write at once. Numbers: library/README, "What a document save costs". Tests:
tests/autosave_calm_test.gd.

## Tests and screenshots

```
tools/check.sh "editor/" map_editor,scene_editor
tools/godot.sh -s res://tools/test.gd -- res://tests/mapeditor_shell_test.gd   # rail, dock, quick bar, map settings, scenes, subclass
tools/godot.sh -s res://tools/test.gd -- res://tests/editor_test.gd
tools/godot.sh -s res://tools/test.gd -- res://tests/editor_tools_test.gd
python3 tools/i18n_scan.py editor
DMC_ED_SHOT=terrain tools/shot.sh map_editor /tmp/dmc-shots-editortools/terrain.png 120 '{}' res://tests/editor_shot_tools.gd
```

Scenarios of `tests/editor_shot_tools.gd`: overview, terrain, path, floor, building, door, roof,
water, cave, scatter, prefab, text, trace, outline, inspector, group, drawing. Use at least 120
frames: built-in textures are generated asynchronously.

## i18n notes (wave 4)

* All editor texts are English source strings in `tr()` / `I18n.t()`; `MapEditorView` sets
  `auto_translate_mode = DISABLED` for its whole subtree, so every text must be translated explicitly
  (map data and already translated labels are never translated a second time).
* Label tables held in consts stay English and are translated at display: `MapEditorView.TOOLS` /
  `TOOL_GROUPS` (titles, via `I18n.t`), `ASSET_TABS`, `EdOps.SENSE_ITEMS` / `DIR_ITEMS` / `KIND_LABELS` /
  `KIND_PLURALS` (`EdOps.kind_label`, `kind_plural`, `kind_inline`, `count_label`, `tr_items`),
  `EdForms.ANIM_ITEMS` / `TRIGGER_ITEMS` / `TOKEN_KINDS` / `DISPOSITIONS` / `DRAW_KINDS` / `NOTE_ICONS`,
  `EdDialogs.ANCHOR_TIPS`, `tool_measure.RULES`.
* Dock tab ids for `show_dock_tab()` are `"props" | "layers" | "assets"`; the former ids `"tool"` / `"inspector"`
  scroll the Properties page, `"map"` opens the Map settings window (the visible titles are translated).
* A word with two German meanings gets a `##context` key: the map settings section is `"Trace image##section"`
  ("Pausbild", like the trace tool's "Trace image" in map/i18n_de.gd).
* Review driver: `DMC_ED_SHOT=tour tools/shot.sh map_editor <out.png> 20 '{}' res://tests/editor_shot_tools.gd`
  writes contact sheets of every tool dock, inspector, hint line and dialog to `$DMC_ED_SHOT_DIR`.

## Wave 5

| Feature | Where | How |
|---|---|---|
| Doors on the grid | `ed_doors.gd` (`EdDoors`), `tools/tool_door.gd` | openings snap (ends on grid vertices, with "Half cells" also on cell edge midpoints; width in whole / half cells); options "Snap to the grid" + Whole / Half cells, ⇧ or the global snap toggle = free; diamonds + "n cells · on the grid" label show the snap. A door is cut into EVERY wall on its line (`MapBuild.insert_door_into_wall`) — doors between two rooms open both. "Align to grid" for existing doors / windows (door tool, inspector, action menu): `MapEditorView.align_door_to_grid(id)`, the wall pieces next to the door follow. |
| Rooms merge | `ed_rooms.gd` (`EdRooms`), `tools/tool_room.gd`, `tools/tool_building.gd` | a room / building drawn over or against another one merges with it (interior walls + interior doors go, doors on the outline stay with id + state, regions / floors united); ⌥ while drawing carves (several pieces → several rooms, a carve inside → pillar wall ring). Live preview: merged / carved outline in accent, disappearing walls dashed red, carved area red. One gesture = one undo step (`MapEditorView.apply_edit(action, edit)`). Option "Merge with touching rooms / buildings". |
| Token rotation | `ed_token_rotate.gd` (`EdTokenRotate`), select + token tool | round handle on a stalk in the facing direction (15° steps, ⇧ free, live through `MapToken.show_rotation`, one undo step), ⇧ + wheel 15°, R / ⇧R 90° (R only turns when tokens are selected, else it is the room tool), inspector "Facing" slider + "Rotate 90° left / right". API: `rotate_tokens(entries, delta, animate, merge_key)`, `set_token_rotation(entries, deg, animate, merge_key)`. |
| Linking (wave 10) | `ed_links.gd` (`EdLinks`, `ed.links`), select tool, inspector, outliner | ⌥drag duplicates the selection (D11, one undo step; ⌥click without drag = single group part); moving a squad member moves its squad (D14; `begin_move` adds `links.squad_followers`, `MapAttach.move_roots` avoids double moves); the drop rule (D15, `MapLinkDrop`): character onto a mount = ride, attachment onto a character = attach, away from the parent = detach — live outline + hint while dragging, part of the move's undo step. Inspector section "Attachment & squad" (constraint chips D13, squad name / select / leave / dissolve), multi-selection "Form a squad", right-click + outliner rows. Duplicate / copy take "copy" children along, delete takes "delete" children (tokens are only detached). ⌘C / ⌘X / ⌘V use the shared `MapClipboard` (exact modifiers; Play's copies paste here as objects / tokens; a clipboard picture goes through the layer wheel, ⌘⇧V = remembered layer); "Paste here" also on locked items. API: `set_inherit`, `toggle_inherit`, `make_squad`, `set_squad`, `dissolve`, `rename`, `select_squad`, `squad_followers`, `update_plan`, `apply_drop`, `context_entries`, `inspector_section`; `MapEditorView.duplicate_selection(offset)`, `paste(at, shift)`, `paste_image`, `begin_move(p, dup)`. linking-fix: arrow keys move squads (same step); "Duplicate group" makes a new squad of the copies (`_remap_copies`); the token tool drags through `begin_move / update_move / end_move` (squads, drop rule, lock by parent, ⌥drag duplicates, hint "⌥drag duplicates"); refused auto-attaches show a warning outline + text and toast on release; copies of items on a GM-only sub-layer stay GM-only when they land on another layer. |
| Token size handles | `ed_token_size.gd` (`EdTokenSize`), select + token tool | wave 10 interact-fix (D4, as in Play): the single selected, unlocked token has four corner handles; dragging one changes the size in half cells (⇧ or snapping off: 0.05), past the centre flips the art (`flip_h` / `flip_v`; name and bars stay readable, live through `MapToken.show_pose`), label "1.5 cells ⇄", one undo step ("Resize token"), ESC cancels. Hidden when the token is drawn smaller than ~24 screen px (a press must still move it). |
| Action menu | `map_editor_view.gd` | right click on an item: title "<name> · start state", the engine actions (`MapView.get_actions`) as undoable START-state edits (torch extinguished, door open / locked, light off, token turned / hidden, sound off, region revealed at the start), then Edit …, Align to grid (doors), Duplicate, Copy, z-order, Lock, Group, Prefab, Delete. `context_entries(map_pos) -> Array[Dictionary]`, `map_actions(kind, id)`, `run_map_action(kind, id, action_id, args := {}) -> bool`. |
| Top bar | `map_editor_view.gd` | `fit_topbar(avail) -> float`: labels become icons, the name field narrows, then the new-scene button and the map settings move into the "⋯" menu — fits the minimum window. Layers tab scrolls. |
| Outline | `ed_outline.gd` | folding a section animates its rows (`animate_fold(item, opening)`, `is_folding()`). |

Tests: `tests/editor_w5_test.gd`; screenshots: `DMC_ED_SHOT=merge|subtract|bmerge|door|rotate|menu|min tools/shot.sh map_editor /tmp/dmc-shots-w5-editor/<s>.png 40 '{}' res://tests/editor_w5_shot.gd`.

## Wave 6: terrain brush

`tools/tool_terrain.gd` paints through `TerrainAirbrush` (map/terrain_airbrush.gd):
press → `TerrainAirbrush.begin`, mouse motion → `move_to`, every frame (`TerrainTicker`) → `tick(delta)`,
release → `finish()` then `EdMaskUndo.commit` (one undo step per stroke, held time included); ESC / ⌘Z →
`abort()` + `EdMaskUndo.abort()` (byte-identical). Tool properties: `size` (radius in cells, default 2),
`intensity` (0.01–1, default 0.3), `softness` (0–1, default 0.7), remembered in the setting
`editor_terrain_brush`. Scripted: `paint_stroke(points, slot)` keeps the old instant semantics (strength
100 %); `simulate_stroke(points, duration_s, fps := 60) -> bool` drives a real airbrush stroke (one point =
holding still); `set_intensity(v)`, `step_intensity(dir, coarse := 0.1)`, `set_smooth_blending(on)`.

```
tools/godot.sh -s res://tools/test.gd -- res://tests/terrain_brush_test.gd
DMC_TERRAIN_SHOT=organic|smooth DMC_TERRAIN_ZOOM=0.75 tools/shot.sh map_editor /tmp/dmc-shots-w6-terrain/x.png 90 '{}' res://tests/terrain_shot.gd
```


## Wave 7: map properties (KEY mapprops)

> Since the scene-editor package (P1) the panel is the content of the Map settings window (above), not a dock tab;
> sections `background, grid, trace, size (alias general), tv, sounds`, all shown in one scroll.

`EdMapPanel` (editor/ed_map_panel.gd), opened with `MapEditorView.show_map_properties(section := "")`. Every change is
one undo step (rapid slider / spin edits merge). Public: `set_background(asset_id) -> String`, `set_bg(path, value)`
(offset/scale/rotation/opacity/locked/ppc/video_audio), `set_fit(mode) -> bool`, `size_from_background() -> bool`,
`remove_background()`, `import_background(path)`, `set_grid(path, value)`, ~~`start_calibration("box"|"span")`~~
(removed in wave 11, M11), `tv_info() -> Dictionary`, `add_sound(asset_id) -> String`,
`set_sound(id, path, value)`, `move_sound(id, delta)`, `remove_sound(id)`, `toggle_preview(id)`, `stop_preview()`,
`handle_files_dropped(files) -> bool`; statics `natural_size(ed, img)`, `refit(ed, img, mode := "")`, `follow_grid(ed)`.
Drag & drop: library images/videos onto the background section, library sounds onto the map sounds section, Finder
files over the tab. Grid tool (G): ~~calibration box over N×M cells or two clicks K cells apart~~ (wave 11: replaced by
"Align map …"), arrows move the grid (⇧ 10 px, ⌥ ¼ px), ⌘+arrows change the cell size, `reset_grid()`. The dock tabs use 8 px
padding and `clip_tabs = false` so all tabs stay visible in German.

## Wave 7: levels / floors (KEY levels, F3)

`EdLevels` (editor/ed_levels.gd, `MapEditorView.levels`): the editor edits the ACTIVE level of the map (MapLevels).
* **Level bar** top right on the map (menu: levels top → bottom, add above / below, duplicate, manage; ↑ ↓ switch;
  ⇧PgUp / ⇧PgDn). **Layers tab → "Levels (floors)"**: rows (click = show, double click = rename), add above / below,
  duplicate, move up / down, rename, delete (confirmation when it has content), elevation, "Open to the sky",
  "Show the level below dimmed" (opacity, on top; settings `editor_level_below*`), "Selection to level" Copy / Move.
  The inspector shows the same transfer row and a stair form (name, kind, size, leads to, "Go to the other end").
* **Stairs tool** (palette group "Map", no letter left): click places a linked pair (same spot on the target level,
  or two-step: first click here, the target level opens, second click = arrival; Esc returns); drag moves a stair.
* Undo: structure edits are one step each (whole-map `MapLevels.snapshot`); item edits remember their level
  (`EdHistory.level_switcher`): undoing a change of another level shows that level first. Map resize with an anchor
  shifts every level (`EdOps.shift_level_data`).
* Files: painted terrain / cave per level `<doc>.terrain.<level id>.png` (level "main" keeps `<doc>.terrain.png`),
  initial fog `<doc>.fog.<level id>.png`; unsaved paint of hidden levels is kept in the MapView and written on save;
  copied maps / duplicated levels get their own files on the next save.
* German: layers are now "Schicht / Schichten" (key `Layer##map`), "Ebene" = level (glossary).

## Wave 8 (KEY mapgap)

* Map tab → Background: "Image px / cell" is a text field showing the EFFECTIVE value as its hint ("70 px") with the
  source next to it (from the file / detected / detected – please check / estimated – calibrate / calibrated /
  entered); typing a different value stores `bg.ppc`, the reset button removes it. Rotation: numeric field (any
  angle, 0.1°) + chips 0/90/180/270 (`set_bg("rotation", deg)`: right → right keeps the offset, else turns around
  the centre; leaving a right angle switches the fit to free). Fit chips are disabled with an explaining tooltip at
  other angles (`EdMapPanel.fit_refusal(bg)`; `set_fit` refuses with a toast). "Grid crossing" row:
  `set_bg("grid_origin", [x, y])` (picture px) + crosshair button = grid tool mode "origin".
* Detection: `set_background` / showing an older picture asks `Library.request_grid_detection`; "detecting the grid …"
  in the info line; `apply_detection(asset_id, auto_grid := {}) -> bool` applies the result as its own undo step
  "Use the detected grid" when the grid set by set_background was not touched meanwhile.
* Grid tool: modes "box", "span", "origin" (`pick_origin(p) -> bool`), `measure(mode, a, b)`, `apply_box(a, b)`;
  hex grids calibrate by hex centres / a tight box with a live hex preview; a tilted picture shows its own grid as
  preview.
* Select tool: an unlocked picture turned by the round handle (15° snapping, ⇧ free, one undo step) leaves a
  grid-aligning fit (→ free).
* Removing a layer also moves the items of hidden levels (one undo step, section "levels").
* ⌘D duplicates only without ⇧/⌥ (`UI.is_duplicate_key`), so ⌘⇧D reaches the dice tray.

## Wave 8 review fixes (KEY mapgap-fix)

* "Image px / cell": typing the shown value of an ESTIMATE or a "please check" detection confirms it (stored as
  `bg.ppc`, one undo step; the fits work afterwards); typing the shown KNOWN value (file / detected) stays a no-op.
  `set_bg("ppc", v)` copies the picture's detected / declared grid crossing into `bg.grid_origin` in the same undo
  step when the picture has no own crossing yet (so the field, "Reset grid" and the fits keep 30/40 instead of 0/0);
  setting it back to 0 drops a crossing that only mirrored the item's one.
* Map tab info line / toasts name the detector's reason for an unsure result (`MapProps.grid_note_text`: floor tiles,
  very small cells, a floor pattern).
* r2: a hex grid recognised in the background picture → button "Use hex grid" (`EdMapPanel.use_hex_grid() -> bool`,
  one undo step: grid type / px / offset + the picture's own ppc and lattice offset; only for an unrotated picture
  with a uniform scale, `EdMapPanel.hex_possible(img)`); the toast names the hex size instead of a size guess.
* Grid tool box on a stretched picture: measured along the picture axes; the live label reads
  "143.5 px per cell · picture 140 px" when the map cell and the picture cell differ.

## Wave 9 (KEY layersedit): outliner + fixed layer frame

* The "Layers" tab (`EdLayers`) = levels section (open for multi-level maps) + the **outliner** (`MapOutliner` fed by
  `EdOutlinerSource`): sections per fixed layer, sub-layers, groups and items; click selects + centers, double click
  renames, drag rows (z order, sub-layer, group, fixed layer of tokens / objects), eye / lock / GM-only, opacity and
  "Above characters (overhead)" in the strip of the focused row, search. Replaces the old layer list and `EdOutline`
  (removed; `EdOutlinerSource.item_title()` replaces `EdOutline.item_title()`).
* Operations (all undoable, `EdLayers`): `set_current`, `toggle`, `set_layer_flag`, `set_layer_opacity`,
  `add_layer(name, frame)`, `rename_layer`, `move_layer` (within the band), `remove_layer` (content → neighbour
  sub-layer of the same fixed layer), `frame_toggle`, `set_frame_opacity`, `group_items(entries, name)`,
  `rename_group`, `toggle_group`, `duplicate_group`, `ungroup`, `delete_group`, `group_entries`, `rename_item`,
  `set_item_frame`, `attach_items(entries, parent_kind, parent_id, kind)`, `detach_items`, `plan_drop` /
  `apply_drop`. History sections `layers`, `groups`, `frames` (per level for layers / groups).
* `MapEditorView.layer_for(kind)` / `fix_layer(item, kind)`: new items go to the active sub-layer when it fits the
  kind (labels need a text sub-layer, drawings a drawing sub-layer), else the kind's default. `layer_items(kinds)`
  lists only fitting sub-layers ("Fixed layer › name"). `move_selection_to_layer` keeps items whose kind does not fit
  (toast). `is_locked` also honours locked groups and fixed layers; `remove_items` detaches attachments of deleted
  parents in the same undo step; the box selection skips hidden groups / fixed layers.

## Wave 11 (KEY fiteditor): "Align map …" in the editor (user decisions M3, M4, M8, M11)

The wave-10 "Align image" gesture (two crossings + a cell count) is REPLACED by the 3-step alignment tool of wave 11
(`MapFitSession` + `MapFitHost`, map/README §44: offset · size · refine, loupe 2× / 3× / 4×, step bar, helper grid). "Two
crossings" lives on as the quick fit of the SIZE step, with its "Free rotation". ONE menu entry "Align map …"
everywhere: right-click menu of a map image / map object, the MAP menu (right-click on empty space or on the LOCKED map
picture — it aligns the picture under the pointer, else the level's background), outliner item menu, inspector actions
(images and objects), image tool, Map tab background section, grid tool (cross-link), library maps
(`MapEditorView.open_align(map_id)`, `App.navigate("map_editor", {map_id, align: true})`). Enabled on square, hex and
iso grids; a gridless map only when the picture's grid type is known (the tool then switches the map grid).

* **`EdFit`** (`editor/ed_fit.gd`, `MapEditorView.fit`): the editor host. `begin(kind, id) -> bool` (refuse with a toast /
  ask / start), `start(kind, id, {switch_grid}) -> bool` (no question), `preflight(kind, id) -> {error, warn, mismatch}`,
  `lock_reason(kind, it) -> String`, `picture_record(kind, it) -> Dictionary`, `content_on(kind, id) -> Dictionary`,
  static `warn_text(w)`, `type_label(t)`, `running()`, `cancel()`, `done()`, `step_back()`, `handle_key(e) -> bool`,
  `confirm_question() -> bool`, `apply_picture_alignment() -> bool`; vars `session`, `host`, `target`, `save_on_picture`,
  `question`, `question_switch`, `last_result`; signals `started`, `ended(ok)`.
* **One undo step** ("Align map"): the session runs in ONE editor transaction (live preview writes the item in place),
  Done commits, Esc / Cancel / a tool, level or map switch / hiding the editor roll back. The transaction is HELD
  (`EdHistory.hold(on_interrupt) / release() / is_held() / finish_held()`): another edit meanwhile (inspector, outliner,
  ⌘D, drops — the code paths that would JOIN an open transaction call `finish_held()`) first ends the session as Done.
  fiteditor-fix: `EdHistory.commit()` / `rollback()` called by anyone but the owner (who `release()`s first) on a held
  transaction finish the session (Done) instead of closing it half-way, and `EdLevels.level_edit` (Layers tab → Levels,
  map resize on several levels, copy / move to level, stairs) calls `finish_held()` first — the session ends on ITS level
  with its own lock back and its stamps written, inside its one "Align map" step.
* **Locks:** the item's OWN lock is lifted inside the session's undo step and restored at the end; a locked sub-layer,
  fixed layer, group or a parent lock (attachment) is refused with the reason (`EdFit.WHY_*`).
* **Before the start** (one question, `EdFit.question`): M8 — the ACTIVE level already has walls / tokens / regions on
  the picture or explored fog (they do not move with it; the GM can continue); a picture whose library record / detected
  hex lattice needs another map grid type offers "Switch the map grid to <type>" (on by default, required on a gridless
  map; part of the session's undo step). The bar's grid type chooser switches the ACTIVE level's map grid as well (⌘Z /
  Back put it back). Per-level grids: always the active level's.
* **Done** (map images): the pose; the picture's own cells `ppc` / `ppc_y` (only when it differs) and `grid_origin` (the
  record's lattice anchor) are stamped, so a finished map keeps its alignment in its own file (M1); the old "grid" /
  "image" fit stays when it reproduces the aligned pose exactly (later grid edits keep the alignment), else "free"; an
  asset-sized copy becomes own-sized (`asset_ppc` 0, `asset_ppc_y` / `asset_align_o` removed). Map objects: uniform only
  (Refine disabled with the reason, M12 / D4). A free angle (Two crossings) has no record and stamps nothing.
* **"Also save on the picture"** (bar option, map images of library pictures, DEFAULT OFF — the editor edits the map
  file; the library picture is shared by every map and scene): after the commit the record is written onto the library
  picture through `LibAlignUpdate.save_held` (a library write without undo: the option's tooltip and the toast say so; NOT
  `hist.add_custom` — it would split the session into two undo steps, and the M6 update of other maps / scenes cannot be
  undone anyway), then the M6 question about the OTHER maps / scenes that use the picture (this map is left out).
* **"Apply the picture's alignment"** (Map tab, background section): the level's grid follows the background picture's
  STORED record (type / cell / offset; x factor kept, y follows the record's aspect — `LibAlignUpdate.grid_follows_picture`,
  the rule of the M6 "Update"), stamps as above, one undo step.
* **M4:** a new map from a picture (`create_map(…, image_item)`, start screen, Finder drop) and a new background
  (`EdMapPanel.set_background`) offer "Align map …" in a banner over the map (`MapEditorView.offer_align(image_id)`,
  `LibActionBanner`). fiteditor-fix (M1): `create_map(…, image_item)` adopts the picture's alignment record through
  `MapFit.wrap_doc` (grid type, per-axis cells, offset, the picture's stamps) like the library / campaign / Play paths; a
  picture without a record keeps the legacy path (meta.grid_px / cols).
* **Grid tool "Reset grid"** (fiteditor-fix): the grid goes through the background picture's OWN lattice —
  `tool_grid.grid_through(gtype, img, natural, ppc, ppc_y) -> {px, offset}` (static; the maths of `MapProps.fit(…, "grid")`
  on the picture's actual pose: per-axis cells, `MapFit.axis_k` for iso, the hex lattice node at its quarter turn, flips).
  "Image follows grid" resets the picture to its native size with its per-axis stretch.
* **Image tool "Grid from image"** without a known cell size starts "Align map …" on the picture (toast says so; the
  grid tool has no picture calibration any more).
* **M11 merge:** the grid tool (G) and the Map tab's "Grid" section keep the pure grid settings (type incl. Isometric,
  cell size, units, offset, colour, opacity, line width, show / on the TV, snapping, rescale, reset, arrow fine tuning);
  the picture calibration (box over N × M cells, two clicks K cells apart, "pick a grid crossing", their live previews,
  `apply_box / apply_span / apply_calibration / pick_origin / measure / preview_result / start_calibration /
  sync_calibration`) is removed. The picture's "Grid crossing" numbers stay editable; `MapProps.calibrate*` maths stay in
  map/ (Play may still use them).
* **TV / loupe safety:** the select tool hides its selection outline and handles while aligning (they would show k×
  thick in the loupe); the gizmo is on the tool layer, the helper grid on the GM layer (map/README §43–44).
* **Map menu:** `MapEditorView.align_target_at(map_pos) -> String`, `align_possible(kind, id) -> bool`,
  `align_background() -> bool`, `offer_align(image_id := "")`.

**CHANGED SHORTCUTS (wave 11, map editor)**

| Input | Before | Now |
|---|---|---|
| Arrow keys while aligning | moved the selection | nudge the picture / cell / handle 1 screen px (⇧ = 10) |
| ⌘Z while aligning | undid the last editor step | one step back inside the session (the session = ONE undo step) |
| ⇧⌘Z / ⌘Y while aligning | redo | ignored |
| Esc / Enter while aligning | cancel gesture / focus the inspector | cancel the alignment (everything back) / next step, Done on the last |
| ⌥ + wheel while aligning | — | loupe zoom 2× / 3× / 4× |
| Left drag while aligning | select / move / box | moves / scales / pulls the picture (Space + drag still pans) |
| ⌘ / Ctrl held while dragging | (select: toggle) | fine (gain 0.2), toggling mid-drag re-anchors |
| Other keys while aligning (tool letters, ⌫, ⌘D, ⇧G …) | their actions | swallowed (the bar's “Show grid” switches the helper grid) |
| Right click while aligning | context menu | nothing |
| Grid tool (G): drag a box / two clicks / pick a crossing | calibrated the grid on the picture | gone — “Align map …” |
| Right click on the locked map picture | map menu | map menu WITH “Align map …” |


## Wave 11 (KEY iso): isometric grids in the editor

* Grid type option "Isometric" (Map tab + grid tool); the grid tool shows "N diamonds wide × M high" and, while the type
  is Isometric, an animated note with the iso metric (cell size = diamond width, also on the TV; tokens / rulers /
  templates / arrows on diamonds; doors not snapped; never detected automatically → "Align map …").
* Snapping of every tool goes through `MapGeo.snap_point` (iso: diamond vertices / edge midpoints / centres); tokens by
  size through `snap_center`.
* Room tool: rectangle / ellipse rooms are drawn on the floor (`tool_room.room_outline(a, b)`: a rectangle follows the
  diamond lattice, its size label is in floor cells). Measure tool templates (circle, cone, line) lie on the floor.
* Doors: NOT snapped on iso (`MapEditorView.doors_snap_to_grid()` false; door tool note + hint, "Align to grid" disabled
  with `MapGeo.WHY_ISO_DOORS` in the door tool, the inspector and the right-click menu "Align to grid (not on isometric
  grids)"); the door length label is in floor cells. iso-fix: a click door of N cells is N FLOOR cells along the wall;
  "Snap to the grid" and Whole / Half cells are disabled with the reason.
* iso-fix: rectangles / ellipses of the floor, building, roof and water tools are drawn on the floor like rooms
  (`EdShapeTool.iso_box(shape)` / `box_outline(shape, a, b)`), stored as polygons; roofs become flat (note in the roof
  tool); light / sound radii and the fog brush are floor circles (ellipses).
* Moving the map / "move the picture to the corner" wraps the grid offset with the grid type's period
  (`MapProps.wrap_offset`; this also fixes hex maps, whose rows were wrapped mod the cell size before).

## Wave 12 (KEY overlay): the scene editor (scene mode, user decisions N1, N2, N3, N5)

> History. Since the scene-editor package (P3) the map editor has no scene mode: `{scene_id}` opens the scene editor
> view (`SceneEditorView`), which inherits the plumbing described here (EdScene, overlay saving, locks, origin badges)
> and replaces the shell. Names below that mention the map editor's top bar / Map tab refer to the old shell.

`App.navigate("map_editor", {scene_id})` (`MapEditorView.open_scene(sid) -> bool`) opens a SCENE's version of its map
file: the editor shows `MapOverlay.compose(map file, scene folder)` (map/README §46) and every save path — `save_now`
(⌘S, autosave, hiding the view), `save_sync` (quit), freeing the view, a workspace switch — writes ONLY
`<scene_dir>/map_overlay.json` (`EdScene.write()`); the map file stays byte-identical (hash test). The tools edit the
composed document, so undo / redo are the normal ones (one step per action). In scene mode `MapEditorView.map_id` is ""
— every library write of the editor is a no-op there.

* **`EdScene`** (`editor/ed_scene.gd`, `MapEditorView.scene`): `active()`, `scene_id()`, `title()`, `base_name()`,
  `caption()` ("Scene: X · on map: Y"), `prepare(sid, on_ready) -> {doc, base, overlay, orphans, scene, dir, map_id} |
  {error} | {pending}`, `enter(p)`, `clear()`, `write() -> bool`, `current() -> Dictionary` (overlay of the doc now),
  `painted_base(key)`, `fog_path()`, `fog_source()`, `ensure_fog_copy()`, `lock_reason(what) -> String`,
  `allow(what) -> bool` (toast when locked), `origin(kind, id, level := "") -> "map" | "scene" | "changed"`,
  `base_item(kind, id, level := "")`, `removed_items(level := "")`, `changed_items(level := "")`, `changed_sections()`,
  `restore(kind, id, level := "") -> bool`, `restore_section(key) -> bool`, `edit_base()`, `edit_base_label()`,
  `origin_row(kind, id) -> Control`, `summary_card() -> Control`; static `scenes_using(map_id)`, `adopt_map(sc, old_id,
  new_id)`, `scene_map_buttons(owner, scene, before) -> Control` (the scene page's map tab buttons), `badge`,
  `origin_color`. Vars `scene`, `dir`, `base_id`, `base` (normalized map file content, never shown), `idx`, `overlay`,
  `orphans`.
* **MapEditorView additions:** `open_scene(sid) -> bool`, `fog_file() -> String` (scene: the scene's prep fog),
  `edited_map_id() -> String` (scene: its map file), signals `scene_opened(scene_id)`, `scene_saved(scene_id)`.
* **Files in the scene folder:** painted masks are copied on the FIRST stroke (`painted_path_base` → `map_terrain.png`,
  `map_cave.png`, other levels `map_<key>.<lid>.png`; an unpainted save copies nothing), the editor's initial fog →
  `prep_fog[.<lid>].png` (the first write copies the map file's fog of every level first — copy on write); the scene
  opens with its own prep fog, else the map file's.
* **Locks (N3)** with the reason (tooltip / toast / a note in the Levels section): add / duplicate / delete / reorder
  levels (`EdLevels`, level bar menu greyed out), the map size ("Resize …", "Map size from image", Map properties,
  wrapping a picture into an empty map, the first picture's size) and the map name. Renaming a level, elevation /
  outdoor, items on every level, grid, environment, terrain, cave, fog settings, layers stay editable.
* **Library writes gated:** "Also save on the picture" is not offered while aligning in a scene (it would ask to update
  the map FILE through M6); the start screen's map operations are only reachable after leaving scene mode.
* **Origin (badges):** outliner rows of scene-added / changed map items carry "◆ new in scene" / "◆ changed in scene"
  (green / blue icon, tooltip; menu "Back to the map's version"); a frame "Removed in this scene" lists the map items the
  scene removed on the shown level (double click, the row button or its menu bring them back at their place). Inspector:
  origin badge + "Back to the map's version" for one item; without a selection a scene card (caption, counts, changed
  sections with "Back to the map's version" for grid / environment, every removed map item with a restore button,
  "Edit the map itself (affects N scenes)").
* **Top bar:** the map name field is replaced by the caption; "Edit the map itself" (with a warning when other scenes use
  the map) switches to the map file (the scene's changes are saved first and stay in the scene). The bar collapses its
  text at the minimum window like the other entries.
* **Orphans (N2):** changes of items / levels the map file no longer has are listed ONCE in the editor banner and the
  overlay is rewritten without them at once.
* **Id stamping:** missing item ids of the map file are stamped once when a scene opens (the only map file write; toast).
* **N5 picture scenes:** a scene whose map is a picture / video first gets ONE map file (`CampaignOps.map_for_asset` —
  the N7 question "Use the existing map" / "Create another map" when a map already wraps the picture), the scene switches
  to it (`EdScene.adopt_map`: scene.json + its saved state.json follow, a picture hold is dropped), then the scene editor
  opens; refused while that scene runs in Play.

* **overlay-fix:** "Fit map to image" (image tool + inspector, `EdScene.fit_button`), the grid's "Scale content when
  the cell size changes" (`set_cell_px(…, true)` refused, checkbox greyed) and the image tool's first picture never change
  the map size in a scene (`EdScene.lock_control(control, what)` greys a control with the reason). The scene folder is
  followed live (`EdScene.sync_dir() -> bool`, used by write / painted_base / fog_path / ensure_fog_copy): a scene moved
  to another session while open is saved into its new folder (scene raster paths in the document are relocated); a
  scene deleted while open (Campaigns.changed or found at save time) is left — start screen + toast, its folder is
  never re-created. A switched map: `prepare` parks the other map's overlay (`MapOverlay.park`, toast) and composes with
  the map id, so another map's changes never show; they come back when the scene uses that map again.

Tests: tests/sceneedit_test.gd (A–O, E2), tests/overlay_test.gd (A–L).
