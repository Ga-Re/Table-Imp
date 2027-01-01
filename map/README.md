# map/ — map engine

Rendering + simulation core for the map editor (`editor/`), the asset editor (`asset_editor/`) and
live play incl. the player TV window (`play/`). Everything here is plain GDScript, built in code.

| File | Class | Purpose |
|---|---|---|
| `map_view.gd` | `MapView` (Control) | the view: SubViewport + World2D, camera, document rendering, updates, hit-testing, vision/fog, tokens, doors, sound, state |
| `map_camera.gd` | `MapCamera` (Camera2D) | camera of a map viewport (GM view + every player viewport) |
| `map_inner_scale.gd` | `MapInnerScale` (static) | inner resolution of a view's own picture: fewer pixels, the same geometry |
| `map_geo.gd` | `MapGeo` (static) | pure geometry: wall segments, visibility polygon, snapping, cells, measurement |
| `map_vision.gd` | `MapVision` | cached party vision (LOS ∩ light/darkvision when darkness applies); several sources at once on worker threads (§6a) |
| `map_sight_jobs.gd` | `MapSightJobs` | the job queue behind `MapVision`: per sight source one job in flight plus the newest waiting request (§6a) |
| `map_walls.gd` | `MapWalls` | the blocking segments of the walls kept per wall: a wall changed in place works only its own pieces out again (§5a) |
| `map_wall_gizmos.gd` | `MapWallGizmos` (Node2D) | the GM's wall gizmo layer, one canvas item per wall (§5a) |
| `map_fog.gd` | `MapFog` (Node2D) | 3-state fog: explored + visible masks, composite shader, manual tools, PNG save/restore |
| `map_light.gd` | `MapLight` (Node2D) | PointLight2D with generated bright/dim/cone textures + animations |
| `map_sound.gd` / `map_audio.gd` | `MapSound`, `MapAudio` | positional emitter; runtime audio buses, global volume/mute |
| `map_token.gd` | `MapToken` | token node |
| `map_object.gd` / `map_image.gd` / `map_drawing.gd` | `MapObject`, `MapImage`, `MapDrawing` | placed assets, chunked background images, drawings |
| `map_composite.gd` | `MapComposite` | runtime of a `Model.composite()` (standalone preview or placed object) |
| `map_grid.gd` | `MapGrid` | shader grid overlay (square / hex_h / hex_v) |
| `map_assets.gd` | `MapAssets` (static) | asset resolver in front of `Library` (+ in-memory overrides for tools/tests) |
| `map_draw_node.gd` | `MapDrawNode` | Node2D with a `draw_fn(node)` callable (handy for tool gizmos) |
| `map_decor.gd` | `MapDecor` (Node2D) | base node of drawn content (wave 3): `setup`, `get_bounds`, `get_outline`, `contains` |
| `map_path.gd` / `map_shape.gd` / `map_water.gd` / `map_roof.gd` / `map_label.gd` / `map_trace.gd` | `MapPath`, `MapShape`, `MapWater`, `MapRoof`, `MapLabel`, `MapTrace` | nodes of the kinds `path shape water roof label trace` |
| `map_route.gd` | `MapRoute` | walking routes of figures around walls, closed doors, prepared rock and enemies; group formations; speed mark (`split`); is a way still open (`check`). Cached walk grid, built on a worker. API in the file head; `MapPath` is the drawn road, not this |
| `map_weather.gd` | `MapWeather` | map weather of a view (`MapView.weather`, null until `set_weather_on(true)`; only Play): places `WeatherLayer` in the bands, `LAYER_WEATHER` (16) = the GM's half. See `weather/README.md` |
| `map_path_mesh.gd` | `MapPathMesh` (static) | curve smoothing, strip mesh with round joints, arc-length helpers |
| `map_mask_layer.gd` | `MapMaskLayer` (Node2D) | chunked CPU-painted image layer with dirty-region upload, PNG io |
| `map_terrain.gd` / `map_cave.gd` | `MapTerrain`, `MapCave` | terrain splat map (6 slots + base), cave mask with organic rim |
| `terrain_airbrush.gd` | `TerrainAirbrush` | gradual (time-based) terrain brush stroke on float tiles (§20) |
| `map_contour.gd` / `map_raster.gd` | `MapContour`, `MapRaster` (static) | marching squares + simplification → walls; polygon rasteriser, brushes |
| `map_textures.gd` | `MapTextures` (static) | textures of the app (`assets/textures`, generated ones as fallback) + library texture resolver |
| `map_items.gd` | `MapItems` (static) | uniform data access for the new kinds: create / find / hit / bounds / move / rotate / scale / clone |
| `map_build.gd` / `map_prefab.gd` | `MapBuild`, `MapPrefab` (static) | building, scatter, curved wall generators; prefab capture / stamp / storage |
| `i18n_de.gd` | — | German translations of the module |
| `demo/map_demo.gd` | — | runnable demo scene script + `build_doc()` sample document |

## 1. Quick start

```gdscript
var view := MapView.new()
view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
view.size_flags_vertical = Control.SIZE_EXPAND_FILL
add_child(view)
view.set_map(doc)                    # Model.map() dictionary, used BY REFERENCE, Model.fill()ed
```

The view auto-fits the map the first time (`set_map(doc, true)` keeps the current camera).
The document stays the single source of truth: **mutate the dictionary, then notify the view**.

```gdscript
doc["walls"].append(w);  view.add_item("wall", w.id)       # == update_item
view.add_items("object", new_dicts)      # many new ones, already in the doc: no search, each layer sorted once
view.move_items("object", dicts)         # only position / rotation / scale / mirroring changed (group drag, nudge)
w["points"][1] = [x, y]; view.update_item("wall", w.id)    # cheap, safe to call on every mouse move
doc["walls"].erase(w);   view.remove_item("wall", w.id)    # (update_item of an erased id also removes)
view.rebuild()                                              # after bulk changes / undo of many things
```

Kinds (`MapView.KINDS`): `image object wall light sound token region drawing note`.
Non-item parts: `update_grid()`, `update_environment()`, `update_fog_settings()`, `update_size()`,
`update_layers()` (after ANY change to `doc.layers`: order, visible, locked, gm_only, add/remove).
Expensive consequences (wall segments, vision, fog, sound volumes, light culling, gizmos) are
coalesced and run once per frame; `flush_updates()` forces them (tests, or before reading results).
The GM gizmos are four draw layers (regions, walls + doors + sound blockers, light / sound / stair marks, notes).
`D_GIZMOS` draws all four again; a change that touches one of them asks only for it (`D_GIZMO_WALLS` = EVERY wall
again: walls added or removed, a rebuild; `D_GIZMO_MARKS` after a light or sound change) — on a big map all walls
cost about 9 ms and the marks 5 to 8 ms, in every frame of a drag. The wall layer is one canvas item per wall
(`MapWallGizmos`, §5a): a wall changed in place or a door that opens draws only itself again.

## 2. Scene structure and layers

`MapView` owns a `SubViewport` (`get_map_viewport()`) with its own `World2D` (`get_map_world()`).
Draw order inside the world, bottom → top:

1. outside color, map background (`environment.background`), `CanvasModulate` (ambient/darkness)
2. document layers in `doc.layers` order; inside each layer: images → objects (sorted by `z`) → drawings.
   The grid overlay sits directly above the first (ground) layer.
3. tokens (big below small, PCs on top), map lights, wall occluders, sounds
4. fog (players: opaque, GM: tint)
5. GM gizmos: regions, walls + door badges, light / sound / note badges
6. `view.overlay` — tool gizmos

Visibility layers (`CanvasItem.visibility_layer`, ARCHITECTURE §5): `MapView.LAYER_ALL = 1`,
`LAYER_GM = 2`, `LAYER_PLAYER = 4`; viewport masks `GM_MASK = 3`, `PLAYER_MASK = 5`.
GM-only things: layers with `gm_only`, objects/drawings with `gm_only`, hidden tokens, tokens the
party cannot currently see, HP bars / conditions, names of non-PC tokens, all gizmos, the overlay.
Lights of GM-only objects/layers and `gm_only` lights are switched off (light would leak to players).

Everything annotation-like uses `MapView.unshaded_material()` so darkness does not dim it — use it
for your overlay nodes too.

## 3. Camera and input

Built-in navigation: wheel = smooth zoom to cursor, middle drag / right drag / space + left drag =
pan, trackpad two-finger pan, pinch (magnify) or Cmd/Ctrl + two-finger = zoom.

```gdscript
view.zoom_at(screen_pos, factor, animate := true)   view.set_zoom(z, animate := false)
view.set_view(center, zoom, animate := false)       view.center_on(map_pos, animate := true)
view.fit(animate := true)                           view.fit_rect(rect, animate := true, margin := -1)
view.pan_by(screen_delta)
view.get_zoom() -> float      view.get_px_size() -> float (map px per screen px)
view.get_center() -> Vector2  view.get_view_rect() -> Rect2 (visible map rect)
view.screen_to_map(p) / view.map_to_screen(p)       # p = MapView-local control coordinates
view.get_mouse_map_pos() -> Vector2                 view.is_panning() -> bool
view.zoom_min() -> float; view.zoom_max (8.0); view.smooth_zoom; view.right_drag_pan
signal view_changed
```

### How an editor tool hooks input

```gdscript
view.map_input.connect(_on_map_input)     # signal map_input(event: InputEvent, map_pos: Vector2)

func _on_map_input(e: InputEvent, map_pos: Vector2) -> void:
    if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
        var p := view.snap(map_pos, "", true)          # grid + wall-vertex snapping
        var hit := view.pick_first(map_pos, ["token", "object"])
    elif e is InputEventMouseMotion: ...
    elif e is InputEventKey: ...                        # keys arrive while the view has focus
```

`map_input` carries every event the view did not consume for navigation: left button, mouse motion
(not while panning), keys (map_pos = last mouse position), and a right **click** (press + release
without dragging — for context menus; set `right_drag_pan = false` to get raw right-button events).
The view grabs focus on mouse press. Put gizmos into `view.overlay` (map space, GM only):

```gdscript
var g := MapDrawNode.new()
g.material = MapView.unshaded_material()
g.draw_fn = func(ci: MapDrawNode) -> void: ci.draw_rect(sel_rect, Color.WHITE, false, 2.0 * view.get_px_size())
view.overlay.add_child(g)                  # g.queue_redraw() on change / on view.view_changed
```

## 4. Hit-testing, snapping, measuring

```gdscript
view.pick(map_pos, kinds := [], opts := {}) -> Array[Dictionary]   # topmost first: [{kind, id}]
view.pick_first(map_pos, kinds := [], opts := {}) -> Dictionary    # {} if nothing; the same walk as pick(), left at the first hit
view.pick_rect(rect, kinds := [], opts := {}) -> Array[Dictionary] # marquee
view.token_at(map_pos) -> String        view.door_at(map_pos) -> String (wall id of a door badge)
view.item_bounds(kind, id) -> Rect2     view.item_outline(kind, id) -> PackedVector2Array
view.get_item_node(kind, id) -> Node2D  view.find_item(kind, id) -> Dictionary (the doc entry)
```

* pick kinds: `door note light sound token wall drawing object image region` (empty = all, in that
  priority). Wall hits also carry `vertex` (index of the vertex under the cursor or -1).
* opts: `tolerance` (screen px, default 8), `include_locked` (false: locked tokens/objects/images and
  items on locked layers are skipped — note `Model.map_image()` is locked by default),
  `include_hidden` (false: items on hidden layers are skipped).
* `pick_rect`: notes/lights/sounds/tokens by position, walls if any vertex is inside, drawings/
  objects/images if enclosed or their center is inside, regions if enclosed.

```gdscript
view.snap(map_pos, mode := "", to_vertices := false, exclude_wall := "", vertex_radius := 10.0) -> Vector2
view.snap_center(map_pos, size_cells := 1.0) -> Vector2          # tokens / objects footprint
view.measure(a, b, rule := "chebyshev") -> {cells, units, unit, text}
view.measure_path(points, rule := "chebyshev") -> {cells, units, unit, text}
```

Snap modes: `none | full | half | quarter` (`""` = `doc.grid.snap`); hex grids: full = hex centers,
half = + corners, quarter = + edge midpoints. Measure rules: `chebyshev` (5e: diagonal = 1 cell),
`alternating` (5-10-5), `manhattan`, `euclidean`; hex grids count hex steps; gridless = euclidean.
`MapGeo` offers the same statically (`snap_point`, `snap_center`, `snap_to_vertices`, `cell_of`,
`cell_center`, `measure`, `measure_path`, `hex_distance`, `format_distance`, polygon helpers).

## 5. Walls, doors, lighting

* Walls are GM gizmo lines colored by preset (`Model.WALL_PRESETS`), one-way walls show ticks on the
  blocked side, doors a badge (orange closed, green open, red locked, purple ring = secret).
* Light occluders (`LightOccluder2D`) are built for walls with `light >= SENSE_NORMAL` that are not
  open doors; windows / invisible / terrain walls let light pass. Objects with `blocks_light` cast a
  shadow from their bounding box; composite `occluder` components too.
* `MapGeo.wall_segments(walls, channel, grid_px)` → `[{a, b, level, dir, threshold, wall, index}]`;
  `view.wall_segments(channel)` returns the cached ones (`sight | light | sound | move`).
  `view.has_line_of_sight(a, b)`, `view.is_move_blocked(a, b)`.

```gdscript
view.set_door_state(wall_id, Model.DOOR_OPEN)      view.get_door_state(wall_id) -> int
view.toggle_door(wall_id, force := false) -> int   # closed <-> open; locked only with force
signal door_changed(id: String, state: int)        view.set_light_enabled(light_id, on)
```

* Environment: `CanvasModulate = ambient.lerp(near black, darkness)`; lights are additive
  `PointLight2D`s with generated radial textures (bright plateau → dim falloff, optional cone).
  Animations `torch flicker pulse candle magic lightning` are noise driven; the view requests
  continuous redraw (`App.set_continuous`) only while animated lights/objects are on screen and the
  view (or a player viewport) is shown. It is an ambient key (`App.AMBIENT_FPS`); camera glides use a key of their own
  with the full rate, and so does a video with more frames than that. Animated tokens / condition pictures alone need no
  key: their clock runs in `_process`, a changed picture asks for its own redraw.
* Particles outside every camera, or of a hidden view, rest (`MapObject.on_screen`, `_freeze_particles()` is the one
  place that decides it; `MapComposite.get_reach()` is the generous size of what can show).
* A view hidden for `REST_AFTER` seconds shrinks its viewport and gets the size back when it is shown again. Use
  `view.size`, never the viewport size, for what the view shows.
* **Inner resolution** (`view.set_inner_scale(f, exact)`, `inner_scale()`, `render_size()`; Settings → "Graphics &
  performance" → Main view → Resolution, set by `GfxSettings` for the editors' and Play's view only). Below 1 the
  view's own viewport gets `size × f` pixels, its `size_2d_override` stays the control's size (stretched) and the
  picture is enlarged again (`MapInnerScale.fit`, the one place). The camera reads the viewport's visible rect, which
  is the control's size, so `screen_to_map`, `map_to_screen`, `get_view_rect`, `get_px_size`, picking, snapping, gizmo
  sizes and every tool are unchanged and exact at every factor; panels and menus are not part of the picture. Marks
  that are drawn into the map (walls, light rings, selection frames, names) get softer with it. Player viewports,
  exports and previews have their own viewports and never see the factor. Nothing in `map/`, `editor/` or `weather/`
  may read the viewport's pixel size for geometry (none does). At 1 every property is as it was. A new factor creates
  the render target anew (about one frame), so it is set by a setting, never per frame. Test:
  `tests/gfx_effects_test.gd` (A).
* Performance: lights outside every camera are disabled; at most `view.max_shadow_lights` (16)
  lights cast shadows. While the budget holds every shadow light the players' cameras see, those come first, nearest
  to those cameras' centers, and the GM's own part gets what is left: a move of the GM's camera then never gives or
  takes a shadow on the players' picture. Where the players see more than the budget holds (a display that shows the
  whole map), the nearest to any camera's center get it, so the part the GM works in keeps its shadows; what that
  changes for the players is told (`players_light_changed`). `view.players_shadows_first = true` puts the players
  first there as well (their picture then never depends on the GM's camera; the GM's own part may be left without
  shadows). Big images are sliced into ≤ 2048 px chunks.

## 5a. A wall changed in place (performance package 4)

`update_item("wall", id)` / `move_items("wall", …)` of a wall that already exists (a point dragged, a sense, the
direction, `closed`, a door's points) no longer rebuilds every wall in all four channels:

* `MapWalls` (`view._wallc`) keeps the segments per wall. `_patch_walls()` works only the changed walls out again and
  joins the lists anew — the SAME lists as `MapGeo.wall_segments()` over all walls, in the same order
  (`tests/wall_patch_test.gd` compares all four channels, sight, blocked moves and what a listener hears against a twin
  view that rebuilds everything, after every one of 110 random changes, with and without darkness).
* It does not trust the ids it is told alone: every wall is compared with the copy taken when its segments were made
  (`MapWalls.verify`), so a wall somebody changed without `update_item` is found as the full rebuild found it.
* What is no simple change answers `{}` and rebuilds everything as before: a wall added, removed or moved in the list, a
  wall that became a door or stopped being one. `remove_item`, paths with a wall preset, the cave and `rebuild()` ask
  for the full rebuild (`D_WALLS`) directly.
* Sight: `MapVision.update_walls(sight, light, area)` with the box around the old and the new points — only sources
  whose line of sight reaches it are worked out again, IN THE SAME FLUSH (not in the background: after a wall edit sight
  is exact at once, as it was). That also holds when a door changes in the same flush or before the sight is worked
  out (`view._exact_vision`): the door alone would let its sources wait for the background, the wall's sources must
  not wait with them. During a look ahead (a wall dragged in the scene editor) those sources are worked out in that
  look, never shown with the wall where it was.
* `walls_rev` rises when a blocking piece changed (routes: `MapRoute`, `PlayWalk`), not for a wall that only got another
  name. A door STATE never raised it (routes follow `door_changed`).
* **Never change a segment list or a segment dictionary that was handed out** (`view.wall_segments()`, `vision.
  sight_segments`): replace the list. Sight jobs on worker threads read the lists they were given; `MapWalls` and
  `MapView._joined()` always make new arrays.
* Gizmos: `MapWallGizmos` (`view._walls_draw`): `refresh(ids)` draws these walls again (and the door badges when a door
  is among them), `refresh_blockers()` the sound blockers of placed composites, `refresh_all()` everything. Counters
  `walls_drawn / blockers_drawn / badges_drawn` for tests.
* `view.wall_patch = false` is the old behaviour (every wall change = full rebuild): the reference of the tests.

Measured on the stress map (300 walls of 10 points; `tests/review_perf_p4.gd`, `tests/review_perf_drag.gd` line
"1 wall"): see `docs/PLAN-performance.md`, package 4.

## 6. Vision and fog of war

Vision sources = tokens of kind `pc` / `marker` with `vision.enabled`, not hidden.
Per source: visibility polygon by angular sweep against `sight` segments (open doors and windows are
transparent, one-way via `dir`, LIMITED/terrain blocks at the second crossing, PROXIMITY/DISTANCE
by `threshold` cells), clipped to `vision.range` (0 = unlimited).
If `environment.darkness > 0` and `global_light == false`: visible = LOS ∩ (light areas ∪ darkvision
circle ∪ 0.75 cell around the token); light areas respect walls on the `light` channel and cones.
Results are cached per source and recomputed only when a source moves or walls/doors/lights change. The line of sight
(the sweep over the walls) has its own cache: a moved light only cuts it with the lit areas again. Whatever changes walls
must go through `MapVision.set_walls()` or `update_walls()`, which drop it.

Fog states: unexplored (opaque `fog.unexplored`), explored (dimmed by `fog.explored_alpha`, slightly
desaturated), visible (clear), soft edges. Players get the opaque version, the GM a tint
(`fog.gm_alpha`). Modes (`fog.mode`): `vision` (party vision only), `manual` (GM reveals only — works
without any vision source, for physical minis), `both`. Manually revealed areas are always clear.

### 6a. Sight off the frame (performance package 4)

One line of sight on a wall-heavy map costs about 7 ms; six figures moved together cost 41 to 49 ms in every frame
of the drag. Since package 4:

* **The real sight** (`compute(…)` outside a drag: the end of a move, a figure moved by a rule, a door after its job)
  is worked out before the call returns, as always. From `parallel_from` (2) sources that need a new line of sight on,
  they are worked out side by side on `WorkerThreadPool` and joined in the same call (the main thread takes its
  share and never waits for a job no thread has begun). Same pure functions, same order of the pictures: polygons,
  `new_indices()`, explored fog and `vision_changed` are exactly those of the frame-only code.
* **A look ahead** (`compute(…, ahead = true)`: `hold_sight` + `look_ahead()` in the editors, `drag_token` in Play)
  with at least `ahead_from` (2) moved sources hands them to `MapSightJobs`: per source at most ONE job in flight plus
  the newest waiting request. `poll_background()` takes results over — in the look itself (`MapView._update_vision`),
  and once per frame in `MapView._watch_vision` for the frames in which nobody looks (the pointer rests): during a
  hold that asks for one look at the end of the frame, so a frame never pays two looks. One moved source is worked
  out in the frame as before (a job would only add a frame of delay).
* **How many at once.** Of the look-ahead jobs at most `MapSightJobs.at_once` are on the pool at the same time (a
  quarter of the processors, 1 to 4: two on a machine with 10); the other sources wait for their turn, a source that
  just got a result goes to the back, and a request that still waits is replaced by the newer one for its source.
  Six jobs in every frame kept six threads busy all the time and took the main and render thread's cores as soon as
  a job lasted longer than a frame (a warm or busy machine, darkness with many lights). With six moved figures each
  gets a new picture every third frame; two or three get one every frame or two. Doors (`defer`) and the real sight
  are not limited. `at_once = 0` switches the limit off.
* **Darkness with carried lights.** A light that moves changes what every source near it sees. In such a look ahead
  the sources that stand still go to the background together with the moved ones; their job gets the line of sight
  they already have and works out its lit parts only. Every light polygon is made ONCE for all jobs of one
  `compute()` (`MapVision.Lit`, behind locks: the first job that needs a light makes it, a job that needs it
  meanwhile takes other lights first and then waits for that thread). With fewer than `ahead_from` moved sources
  everything stays in the frame as before.
* **What a source may show meanwhile in a look ahead**: only a complete, true picture of a place it stood at in this
  gesture, with the walls, range, darkvision, bounds, darkness and SET of lights of now (`ctx` in its cache entry).
  When one of those changed — a lamp switched off, daylight, a wall — the source is worked out in that very call.
  `ahead_lag = false` is the strict variant: a result is only shown when it is for the place that is wanted now (then
  nothing arrives during a fast, continuous motion; kept as a switch).
* **What the real sight may keep**: nothing but its own picture. A source waits for the background only when a door
  changed under it AND the picture it holds was worked out for exactly the place, range and lights asked for now
  (`was` in its cache entry, set by `update_walls()`). A source that holds the picture of another place — the lagging
  look ahead of a gesture that ends in this call, a drop whose own trigger switches a door — is worked out in the
  call; otherwise that picture would be shown as its sight, told (`vision_changed`) and burnt into the explored fog.
* **A gesture that is taken back** (Esc, a refused move): the real sight finds every source at the place and with the
  lights of before the gesture and takes the pictures the last real sight held (`_real`) instead of working them out
  again behind the jobs the gesture left on the pool. They count as new for the explored fog, like the pictures the
  frame-only code works out there. Any change of walls, doors or ground empties that store. `vision.keep_real =
  false` works them out again (the twin of the tests).
* **Walls and doors**: `set_walls()` / `update_walls()` raise the vision's `_epoch` and drop EVERY job; a result of an
  older epoch is never taken over. A closing door cuts its shadow out of the shown pictures in the same call
  (`close_door`), also during a hold (the view does not hold that back). Too dark is allowed, too much visible never.
* **Jobs read only what they were given**: a deep copy of their source and lights, and segment lists that are copied
  once per epoch and made read-only (`_job_inputs`). The work is `MapVision.job_work` (static, pure).
* `clear()` (another map, another level, `rebuild()`) and leaving the tree drop all jobs; the view waits at most for the
  rest of jobs a thread has already begun.
* A pool task nobody needs any more (a dropped job, a job the main thread did first) must still be waited for once:
  `MapSightJobs.reap()` does that for those that are through — at every `compute()`, `finish_all()`, `poll()` and
  `clear()`, so they do not pile up while figures are only moved. Such a job holds neither inputs nor result
  (`MapSightJobs.spent`).
* Switches: `view.sight_jobs = false` (look aheads in the frame), `vision.parallel_from = 0` (real sight in a row),
  `vision.keep_real = false` = the frame-only code, the twin of `tests/sight_jobs_test.gd`. Tests hold results back with `vision.jobs().hold = true`
  and let them go in any order with `release(slot)`. Counters: `vision.jobs_taken / jobs_dropped`,
  `MapSightJobs.started / delivered / replaced / dropped`.
* `vision.busy()` is true while a job is in flight (the players' picture gate of Play keeps the picture live then).

```gdscript
view.set_fog_enabled(on)            view.set_fog_mode("manual" | "vision" | "both")
view.fog_reveal_polygon(poly)       view.fog_hide_polygon(poly)
view.fog_reveal_rect(rect)          view.fog_hide_rect(rect)
view.fog_brush(a, b, radius_px, reveal := true)     # one stroke segment (a == b: dab)
view.fog_reveal_region(region_id, reveal := true)   # also sets region.revealed
view.fog_reveal_all()               view.fog_reset()
view.fog_save(png_path) -> bool     view.fog_load(png_path) -> bool      # explored mask per scene
view.is_position_visible_to_players(map_pos) -> bool
view.get_visible_polygons() -> Array[PackedVector2Array]
signal vision_changed
view.fog  (MapFog): is_revealed(pos), revealed_fraction(), is_pending(), signal flushed,
                    get_explored_image(), set_explored_image(img), mask_size()
```

The explored mask lives in a never-cleared SubViewport at 1/4 map resolution (max 4096 px), R =
explored by vision, G = manual reveal. Stamps are rendered on the next frame: before `fog_save()`
right after a change, `if view.fog.is_pending(): await view.fog.flushed`. `fog_save` returns false in
headless mode (no renderer). After `set_map()` call `fog_load()` to restore a scene's progress.

## 7. Tokens

```gdscript
view.add_token(token_dict)          view.remove_token(id)        view.update_token(id)
view.move_token(id, map_pos, animate := false)                   # doc + node + vision + sound
view.flush_walls()                 # like flush_updates(), but only when walls or doors changed (way finding: no sight recompute)
view.step_token(id, map_pos)        # only the drawn figure moves on (PlayWalk between two move_token calls): no document, no signals
view.begin_token_drag(id) -> bool   # false if missing / locked
view.drag_token(id, map_pos, snap_to_grid := true) -> Vector2    # visual only, returns snapped pos
view.end_token_drag(id, commit := true, check_walls := false) -> bool
view.hold_sight(on)                 # an editor moves items and writes the document at every step: sight waits …
view.look_ahead() -> bool           # … until the host asks: a look ahead (nothing explored, nobody told, live_drag_vision)
view.sight_waits() / is_sight_held()   # hold_sight(false) works the real sight out once; rebuild() ends a hold
view.get_token_node(id) -> MapToken   view.token_ids() -> PackedStringArray
signal token_moved(id: String, from: Vector2, to: Vector2)
view.show_token_names / show_token_hp / show_token_conditions    # set before set_map / update
```

Tokens render as library image or colored disc with initials, disposition ring, name pill (PC names
are public, other names GM-only), GM-only HP bar + condition pills, optional carried light.
`hidden` tokens are GM-only and ghosted; with fog on, non-PC tokens outside the players' visible
area are moved to the GM layer automatically (`MapToken.player_visible`).

### 7a. Token art, animated pictures, condition pictures

```gdscript
view.refresh_token_visuals(id)      # look-only refresh: conditions, HP, art, name, colour, disposition (no vision work)
view.vision_updates                 # number of vision recomputes of this view (diagnostics, tests)
MapToken.VISUAL_KEYS                # keys whose change alone takes the light path in update_token()
token_node.refresh_conditions(force := false)   token_node.is_cropped()   token_node.frame_color()
token_node.art_texture()   token_node.art_frame()   token_node.condition_nodes()   token_node.pill_keys()
```

* **Light refresh:** `update_token(id)` compares the token's non-visual keys with its last full setup
  (`MapToken.layout_sig`); when only `VISUAL_KEYS` changed (same dictionary, same cell size) the node refreshes its
  look only — no light, sound, vision or token-visibility recompute. Everything else takes the full path as before.
* **Animated art:** an `asset_id` that `MapAssets.is_animated()` shows its still at once, then the frames of
  `Library.request_anim(id, 384)` (held by the token so the Library never evicts them). MapView animates tokens like
  composites: collected in `_collect_emitters()` (and again when frames arrive later: signal `MapToken.anim_changed`),
  the clock runs (`_update_culling` → `_process`) while an animated token is on a GM or player camera, `_process`
  calls `MapToken.advance(t)`, which swaps a texture only when a frame index changes. Animations off (quick bar): every
  animated token and condition picture shows frame 0.
* **Round portrait crop:** `art_crop {x, y, zoom}` (optional token key, see `TokenArt`) draws the picture as a disc
  (`CropDialog.draw_round`, child `Crop`) with a ring + facing notch in the disposition colour drawn ABOVE it (child
  `Ring`; no / unknown disposition = neutral yellow). The crop stays upright (the notch shows the facing); `flip_h /
  flip_v` mirror it. Static and animated pictures both work.
* **Condition pictures:** for every condition in `token.conditions` whose `Conditions.def(key).art.asset_id` exists
  (`MapAssets.condition_def`, static — the GM view, editors and the TV's own level view read the same catalogue): a
  Sprite2D child — `under` in `CondUnder` (`show_behind_parent`, centred, size × diameter), `over` in `CondOver`,
  `badge` in `CondBadges` (row at the lower right edge; size and place from `MapToken.badge_rect(diameter, scale)`,
  the one source the condition panel's preview uses too; lit like the token — the party's unshaded, a monster's dark in
  darkness — GM-only badges unshaded; at most `MAX_BADGES` = 4, players' badges first, then "+n": one label for
  everyone when the counts agree, else a GM-only and a players-only one). Opacity from the definition;
  `visibility_layer` 1 when `players`, else 2 (a hidden / unseen token keeps all of them off the TV through its own
  layer). Conditions without a picture keep the GM-only pill (one per key), labelled `Conditions.short()`; so do own
  conditions the world hides or deleted, and conditions whose picture does not load (file gone / damaged) — until the
  picture changes (`Library.item_changed`).
* **Movement:** `HpMotion` (map/hp_motion.gd) holds the rules and switches (one for the GM, one for the players' display, each): the bar glides to its
  new value and the lost part stays bright for a moment; `MapTokenFx` (one per token, made at the first such moment) shows the flash, the rising
  number and conditions that pop up or vanish. Everything follows from the time something began; nothing is redrawn when it is over.
  Fight tab, turn strip and sheet use the same ledger (`HpMotion.glide(id, …)`), the phones the same rules in `remote/web`.
  A new map or a scene that is opened shows the state at once: only changes move.
* **Several at once:** `FigureSpots.around()` gives each figure the free place nearest to the pointer, large ones on as many cells as they need.
* **Live:** `ConditionStore.changed` re-reads every token's conditions; `Library.item_changed` reloads tokens whose art
  or condition picture is that item (blend changes, frames). Neither recomputes vision.

## 8. Positional sound

`Model.sound()` emitters loop a Library stream. Volume = `volume` × eased falloff to the nearest
listener × wall occlusion (each blocking `sound` wall: ×0.4 and routed through a low-pass bus).
Listeners = `pc` / `marker` tokens, or an explicit position:

```gdscript
view.set_listener(map_pos)   view.clear_listener()   view.get_listeners() -> PackedVector2Array
view.trigger_sound(sound_id, on)        # trigger mode "manual"
view.audio_active = false               # silence everything (e.g. while editing)
MapAudio.set_volume(0..1)  MapAudio.set_muted(on)  MapAudio.get_volume()  MapAudio.is_muted()
MapSound.gain_for(sound_dict, pos, radius_px, listeners, sound_segments) -> {gain, muffled}  # pure
```

Buses `Ambience` (→ Master) and `AmbienceMuffled` (→ Ambience, low-pass) are created at runtime.
Nothing is played in headless mode.

## 9. Player window (second viewport)

```gdscript
var win := Window.new()                       # or any Viewport / SubViewport
add_child(win)
var cam: MapCamera = view.attach_player_viewport(win)   # shares the World2D, cull mask 1|4
cam.fit_rect(view.get_map_rect())             # or cam.set_view(center_map_px, zoom)
...
view.detach_player_viewport(win)
```

`attach_player_viewport` sets `world_2d`, `canvas_cull_mask = MapView.PLAYER_MASK` and adds a
current `MapCamera` (`set_view`, `fit_rect`, `zoom_for_rect`, `get_view_rect`, `screen_to_map`,
`map_to_screen`, `get_center`, `get_zoom_factor`, signal `moved`). Player cameras take part in
light culling automatically. For a 1:1 physical grid on a TV use
`cam.set_view(center, screen_px_per_inch / doc.grid.px)`. `view.set_player_preview(true)` shows the
player rendering inside the GM view. **Note:** the map world is `view.get_map_world()` —
`get_world_2d()` is a native CanvasItem method and returns the app window's world.

For a display that renders only when its picture can have changed (play/README, "When the player display is drawn"):
`view.players_animation()` says what is animated in front of the players' cameras alone (`PLAYERS_STILL`, `PLAYERS_AMBIENT`
= decoration, `PLAYERS_FAST` = a video above 30 frames per second), as fresh as the culling; `players_light_changed` tells
when a light in their part was switched by the culling or got or lost its shadow; `token_look_changed` tells when tokens
were only redrawn where they stand (hit points, conditions, name, art, a condition picture), which none of the other
signals does.

## 10. Runtime state

```gdscript
var st := view.export_state()   # {version, tokens: [...], doors: {id: state}, lights: {id: enabled},
                                #  sounds: {id: enabled}, regions: {id: revealed}, fog: {enabled, mode}}
view.import_state(st)           # applies to the current doc + scene (token list replaced)
```

JSON-safe. The explored fog mask is separate (`fog_save` / `fog_load`).

## 11. Composite assets

```gdscript
var c := MapComposite.new()
c.standalone = true             # animates itself and requests continuous redraw while visible
add_child(c)
c.setup(composite_doc, 128.0)   # px per cell; call again (or c.rebuild()) after editing the doc
c.set_listener(global_pos)      # optional: preview sound components; c.clear_listener()
c.component_node(component_id) -> Node2D      c.get_bounds() -> Rect2 (footprint, local px)
c.lights / c.sounds / c.particles / c.occluders;  c.enable_lights / enable_sounds / enable_particles
c.flames: Array[MapFlame]     # preset "fire": a computed film (flame.gdshader) or one candle flame (flame_single.gdshader); moves only through advance()
c.set_air(wind, view, transform)   # wind over the map (direction × strength, 0 … 1.7) and MapFlame.VIEWS; flames, smoke and sparks follow it
MapComposite.make_particles(particles_dict, cell_px) -> CPUParticles2D   # smoke (SMOKE: intensity reach drift …) sparks magic dust drip fog
```

Lighting in a standalone preview needs a `CanvasModulate` (dark) in the same canvas to be visible.
Placed on a map, `MapObject` instantiates the composite and the view drives animation, culling,
vision and sound for its components.

## 12. In-memory assets (tools, tests, demo)

`MapAssets.register_texture(id, tex)`, `register_composite(id, doc)`, `register_audio(id, stream)`,
`register_anim(id, frames: AnimFrames)`, `unregister(id)` — ids resolve before the Library. `MapAssets.kind(id)`,
`exists(id)`, `image_size(id)`, `ppc(id)`, `composite_doc(id)`, `request_texture(id, target, method, mipmaps)`,
`is_animated(id)`, `request_anim(id, max_side, target, method) -> AnimFrames` (in memory: returned at once; else
`target.<method>(frames_or_null, id)` later), `condition_def(key)`, `condition_short(key)`.

## 12b. Video-Karten (animated map backgrounds)

A `Model.map_image()` whose `asset_id` is a library item of kind **"video"** (converted by
`VideoTools`, see `video/README.md`) is an animated background. Nothing else changes for callers:
`item_bounds` / `item_outline` / `pick*` / `update_item` / `remove_item` treat it like an image.

* Drawn at `item.meta.w x meta.h` (size of the ORIGINAL video) times `map_image.scale`; the stored
  frames may be smaller (capped at 2560 px on import) and are stretched.
* One `VideoPlayback` per MapImage; all chunk sprites (<= 2048 map px each, 15-lights rule) show
  region rects of its ONE texture, so lighting, shadows and fog work exactly as for images. The GM
  view and attached player viewports share the world, so one playback serves both.
* Looped, muted by default. Optional map_image fields: `"video_audio": true` plays the video's audio
  track on the Ambience bus (`MapAudio.BUS`), `"video_volume": 0..1` (default 1). `view.audio_active
  = false` silences it like positional sounds.
* Plays only while the map is shown somewhere (visible GM view or an attached player viewport), its
  layer is visible and it is on screen in at least one of them (or its audio is wanted); otherwise
  paused, nothing is decoded. `view.video_paused = true` pauses all videos (global "pause animation").
  Continuous redraw (`App.set_continuous`) is requested only while a video is on screen and playing.
* A missing / unconverted file shows the "Video fehlt" placeholder at the meta size.

```gdscript
view.video_paused: bool                      # pause all video backgrounds
view.is_video_playing() -> bool              # a video is on screen and playing
(view.get_item_node("image", id) as MapImage).is_video() / get_video() -> VideoPlayback / wants_audio()
MapAssets.is_video(id) / video_path(id) / register_video(id, playable_path, {w, h})   # in-memory, tests
```

Tests: `tests/video_map_test.gd`; windowed check:
`tools/shot.sh dashboard /tmp/dmc-shots-video/map_c.png 20 '{}' res://tests/video_map_shot.gd`.

## 13. Demo and tests

* `map/demo/map_demo.gd` — add the script to a Control (or run `tests/map_shot.gd`):
  arrows move the active PC, Tab switches, T toggles the nearest door, F fog, R reset, L darkness,
  P player preview, H fit; drag tokens, click door badges.
* `tools/godot.sh -s res://tools/test.gd -- res://tests/map_test.gd res://tests/map_view_test.gd`
* windowed screenshot: `godot --path . -s res://tests/map_shot.gd -- /abs/out.png [gm|player|explored]`

## 14. Simplifications (by design)

* One-way walls block *light* in both directions; LIMITED/PROXIMITY/DISTANCE only apply to sight
  (and LIMITED to sound counting); for light, levels ≥ NORMAL block and LIMITED passes.
* Token visibility for players is tested at the token center.
* Explored areas show the live scene dimmed (no frozen snapshot).
* Darkness is shared by GM and players (one world); gizmos stay readable because they are unshaded.

---

# Wave 3 — drawn map content (contract for editor/)

Gap analysis and tool matrix: `docs/reports/wave3-editor-plan.md`. Everything below works with an
empty library (built-in procedural textures) and renders in the player window and in exports,
because it lives in the same World2D. German texts: `map/i18n_de.gd`.

## 15. Data model (core/models.gd)

`Model.map()` got new members; `Model.fill(doc, Model.map())` adds them to old maps.

| doc key | factory | kind (MapView / MapItems) | node |
|---|---|---|---|
| `paths: []` | `Model.path(asset_id = "")` | `path` | `MapPath` |
| `shapes: []` | `Model.pattern_shape(asset_id = "", kind = "rect")` | `shape` | `MapShape` |
| `waters: []` | `Model.water_shape(kind = "polygon", preset = "water")` | `water` | `MapWater` |
| `roofs: []` | `Model.roof(asset_id = "", kind = "rect")` | `roof` | `MapRoof` |
| `labels: []` | `Model.text_label(text = "")` | `label` | `MapLabel` |
| `traces: []` | `Model.trace_image(asset_id = "")` | `trace` | `MapTrace` |
| `terrain: {}` | `Model.terrain()`, slots: `Model.terrain_slot(builtin = "grass", asset_id = "")` | — (`view.terrain`) | `MapTerrain` |
| `cave: {}` | `Model.cave()` | — (`view.cave`) | `MapCave` |
| workspace `prefabs/<id>.json` | `Model.prefab(name = "")` | — | — |

Constants: `Model.TERRAIN_SLOTS` (6), `Model.WATER_PRESETS` (`water sea swamp lava acid ice` →
`{label, shallow, deep, foam, flow, glow}`; labels are English → `I18n.t()`).

All fields with defaults and units are documented inline in the factories — read them. Summary:

* **Common**: `id`, `layer` (layer id), `z` (int; order inside the layer), `locked`, `gm_only`,
  `group` (items created together share it), `points` (`[[x, y]]` map px), `opacity`, `tint`.
* **Texture source** (`path`, `pattern_shape`, `roof`, `terrain_slot`): `asset_id` (library image) wins;
  if empty or missing the built-in key `builtin` is used. `tile_cells` / `width` 0 = take
  `item.meta.tile_cells` / `item.meta.path_width_cells`, else the built-in default.
* **path**: `points` = control points (curve passes through them), `closed`, `smooth` 0..1, `width`
  (cells), `tile_scale`, `fade_edges` (0..0.5), `fade_start` / `fade_end` (cells), `wall_preset`
  (`""` = decorative, else a `Model.WALL_PRESETS` key: the centre line blocks like that wall).
* **pattern_shape**: `kind` `rect | ellipse` (2 points = opposite corners, + `rotation`) or `polygon`
  (≥ 3 points, `smooth` rounds it); `tile_cells`, `tex_rotation`, `tex_scale`, `tex_offset` (cells),
  `outline_width` (cells, 0 = none), `outline_color`. Textures are anchored in map space, so
  neighbouring shapes with the same settings join seamlessly.
* **water_shape**: `kind` `rect | ellipse | polygon | stroke` (stroke = brush polyline + `width` cells),
  `smooth`, colours `shallow` / `deep` / `foam`, `shore` and `depth` (cells), `animated`, `speed`,
  `wave_scale`, `glow` (lava stays bright in darkness). `preset` is informational — to switch a
  preset copy the colours + `speed` + `glow` from `Model.WATER_PRESETS[key]`.
* **roof**: `kind` `rect | polygon`, `style` `gable | hip | flat` (gable / hip need rect), `ridge`
  `auto | h | v`, `shade`, `shadow` (cells), outline, `hidden` (GM toggle), `auto_hide`.
* **text_label**: `text` (multi-line), `pos` (anchor), `font` `sans | serif | mono`, `font_size`
  (cells), `color`, `outline` (fraction of the size), `outline_color`, `rotation`, `align`.
* **trace_image**: `asset_id`, `pos` (top-left), `scale`, `rotation`, `opacity`, `visible`, `above`.
* **terrain**: `enabled`, `texel` (splat texels per cell, default 8), `file` (PNG), `blend`
  (0 soft … 1 noise-broken edges), `base` (slot dict), `slots` (≤ 6 slot dicts).
* **cave**: `enabled`, `texel` (4), `file`, `solid` (everything not carved is rock), `floor` / `rock`
  (slot dicts), `rim`, `edge`, `edge_color`, `shade`, `roughness`, `walls` (derive walls),
  `wall_preset`.

## 16. MapView integration

```gdscript
MapView.KINDS / ARRAYS            # unchanged (wave 1 kinds)
MapView.DECOR_KINDS               # ["path", "shape", "water", "roof", "label", "trace"]
MapView.ALL_KINDS / ALL_ARRAYS    # both; ALL_ARRAYS[kind] = document array name
```

The existing item API accepts the new kinds: `find_item`, `add_item`, `update_item`,
`update_items`, `remove_item`, `get_item_node(kind, id) -> Node2D` (a `MapDecor`), `pick`,
`pick_first`, `pick_rect`, `item_bounds`, `item_outline`. `update_item` is cheap: meshes / masks
are rebuilt only when geometry-relevant fields changed (tint, opacity, visibility, z do not
rebuild), so it can be called on every mouse move while dragging.

```gdscript
signal item_bounds_changed(kind: String, id: String)   # late geometry (texture arrived, trace image loaded)
signal roof_changed(id: String, hidden: bool)          # player visibility of a roof changed
signal derived_walls_changed

var terrain: MapTerrain            # always present; is_configured() only if doc.terrain.enabled
var cave: MapCave
var water_animated := true         # false = static water (quality option)
var gm_roof_alpha := 1.0           # GM sees through visible roofs (players keep an opaque copy)

func decor_ids(kind: String) -> PackedStringArray
func update_terrain() -> void      # after changing doc.terrain (enabled, base, slots, blend, texel)
func update_cave() -> void         # after changing doc.cave
func terrain_save(path: String, async_save := false) -> bool   # writes PNG, sets doc.terrain.file
func cave_save(path: String, async_save := false) -> bool      # writes PNG, sets doc.cave.file
func refresh_cave_walls() -> void
func derived_walls() -> Array[Dictionary]     # Model.wall() dicts, ids "path:<id>" / "cave:<n>"
func set_roof_hidden(id: String, hidden: bool) -> void
func toggle_roof(id: String) -> bool
func is_roof_hidden(id: String) -> bool       # GM toggle OR auto-hide OR gm-only
func set_all_roofs_hidden(hidden: bool) -> void
func roof_at(map_pos: Vector2) -> String
func is_water_animating() -> bool
```

`pick()` details: decor kinds are hit by their real outline (paths: distance to the curve ≤ half
width + tolerance). `"trace"` is only picked when named explicitly in `kinds` (never by `[]`).
Terrain and cave are not pickable items (they are painted layers).

**Draw order** (bottom → top): background → trace images with `above = false` → per layer:
images → (first layer only) terrain, cave → flat items sorted by `z`, then water < shape < path →
objects → roofs → drawings → labels → grid → trace images with `above = true` → tokens → lights →
fog → gizmos / tool overlay. Changing `layer` or `z` + `update_item` re-sorts.

**Visibility**: everything is on layer 1 (everyone) and lit by lights / darkness (labels and trace
images are unshaded). `gm_only` items and GM-only layers → layer 2. Trace images → always layer 2.
Roofs hidden for players → ghost on layer 2 only. Fog covers everything.

**Saving** (editor duty): the splat / mask pixels are not in the JSON. On map save call
`view.terrain_save(path)` / `view.cave_save(path)` (only when `view.terrain.touched` /
`view.cave.touched`) with a path inside the workspace next to the map document, e.g.
`<doc path without .json>.terrain.png` / `.cave.png`, BEFORE writing the JSON (they set
`doc.*.file`). `set_map()` loads the files automatically (async when windowed). For undo of brush
strokes snapshot `layer.get_image()` before the stroke and restore with `layer.set_image(img)`
(a 200x200-cell terrain is a 1600x3200 RGB8 image ≈ 15 MB — keep few snapshots, or crop them
yourself via `layer.planes`).

**Runtime state**: `export_state()` / `import_state()` carry `roofs: {id: hidden}`.

**Exports**: add `view.derived_walls()` to the wall list (UVTT `line_of_sight`, Foundry walls).
Before grabbing an image wait until `MapTextures.is_pending()` is false (or set
`MapTextures.synchronous = true`).

## 17. MapItems — uniform access for select / move / delete (static, pure data)

Works on the dictionaries only; after changing one call `view.update_item(kind, id)`.

```gdscript
const KINDS, ARRAYS, LABELS, PLURALS, ICONS      # per kind; LABELS / PLURALS English → I18n.t()
const POINT_KINDS := ["path", "shape", "water", "roof"]
static func is_kind(kind: String) -> bool
static func create(kind: String) -> Dictionary                    # Model factory of the kind
static func list(doc: Dictionary, kind: String) -> Array          # the document array (created if missing)
static func find(doc: Dictionary, kind: String, id: String) -> Dictionary
static func add(doc: Dictionary, kind: String, item: Dictionary) -> void
static func remove(doc: Dictionary, kind: String, id: String) -> Dictionary
static func points(item: Dictionary) -> PackedVector2Array
static func set_points(item: Dictionary, pts: PackedVector2Array) -> void
static func is_box(kind: String, item: Dictionary) -> bool        # rect / ellipse: 2 corners + rotation
static func box(item: Dictionary) -> Rect2                        # unrotated
static func curve(kind: String, item: Dictionary) -> PackedVector2Array   # smoothed centre line (path / stroke)
static func width_px(kind: String, item: Dictionary, cell_px: float) -> float
static func polygon(kind: String, item: Dictionary, cell_px := 100.0) -> PackedVector2Array
static func polygons(kind: String, item: Dictionary, cell_px := 100.0) -> Array[PackedVector2Array]
static func bounds(kind: String, item: Dictionary, cell_px := 100.0) -> Rect2
static func anchor(kind: String, item: Dictionary) -> Vector2
static func hit(kind: String, item: Dictionary, map_pos: Vector2, cell_px := 100.0, tolerance := 0.0) -> bool
static func translate(kind: String, item: Dictionary, delta: Vector2) -> void
static func rotate(kind: String, item: Dictionary, pivot: Vector2, degrees: float) -> void
static func scale(kind: String, item: Dictionary, pivot: Vector2, factor: float, scale_sizes := false) -> void
static func clone(kind: String, item: Dictionary, offset := Vector2.ZERO) -> Dictionary   # new id
static func to_polygon(kind: String, item: Dictionary, cell_px := 100.0) -> void   # bake rect / ellipse for point editing
static func insert_point(kind: String, item: Dictionary, map_pos: Vector2) -> int
static func point_at(item: Dictionary, map_pos: Vector2, radius: float) -> int
```

Typical tool code:

```gdscript
var p := Model.path()                      # or MapItems.create("path")
p["builtin"] = "cobble_road"               # or p["asset_id"] = library id (category "path")
p["points"] = Store.points_arr(pts)
MapItems.add(doc, "path", p); view.add_item("path", p["id"])
# drag: MapItems.translate("path", p, delta); view.update_item("path", p["id"])
# delete: MapItems.remove(doc, "path", id); view.remove_item("path", id)
```

## 18. Textures — MapTextures

**Files.** The built-in textures are pictures: `assets/textures/<category>/<key>.png`. A swapped file counts at the next start;
a missing or broken one is replaced by the generated picture (`generate(key)`, exactly what `tools/build_textures.gd` wrote).
Any other `.png` / `.webp` / `.jpg` in such a folder is a further texture, key `<category>/<file name>` (stored in `builtin`
like the others), offered in the editor at once. Optional `<file name>.json`: `{"en": "Moss", "de": "Moos", "tile_cells": 5,
"path_width": 1, "ground": "grass"}`. Larger pictures are read at 2048 px. All entries: `MapTextures.defs()`; pixels:
`MapTextures.image(key)`.

```gdscript
const BUILTIN                      # key -> {label, category, tile_cells | path_width, …}
static func keys(category := "") -> PackedStringArray   # terrain | pattern | path | wall | roof
static func has_builtin(key: String) -> bool
static func label(key: String) -> String               # English → I18n.t()
static func color(key: String) -> Color                # average colour (swatches)
static func builtin(key: String) -> Texture2D          # seamless, mipmapped; pixels arrive async
static func preview(key: String, size := 64) -> Image  # synchronous small thumbnail for palettes
static func is_pending() -> bool
static func request(src: Dictionary, target: Object, method: StringName) -> void   # target.method(texture, asset_id)
static func has_source(src: Dictionary) -> bool
static func tile_cells(src: Dictionary, fallback := 4.0) -> float
static func path_width(src: Dictionary, fallback := 1.0) -> float
static func noise_texture() -> Texture2D
static func generate(key: String) -> Image             # pure, deterministic
static var synchronous := false                        # generate on first use on the main thread (tests, export)
```

Built-in keys — terrain: `grass dirt stone sand snow mud cave_floor rock`; pattern: `stone_tiles
wood_planks cobblestone bricks marble`; path: `dirt_road cobble_road gravel_path hedge`; wall:
`stone_wall wood_wall dark_wall`; roof: `roof_shingles roof_slate roof_thatch roof_wood`.
Library images are resolved through `MapAssets` (so `MapAssets.register_texture(id, tex)` works for
tools / tests). Palette for a tool = library items of the category + `MapTextures.keys(category)`.
Path textures: U runs along the path, V across (alpha at the V borders = soft edge).

## 19. Paths — MapPathMesh (static geometry)

```gdscript
static func dedupe(pts, closed := false, eps := 0.01) -> PackedVector2Array
static func smooth(points, closed := false, amount := 0.5, max_seg := 24.0) -> PackedVector2Array  # Catmull-Rom through all points
static func length(curve, closed := false) -> float
static func sample(curve, dist: float, closed := false) -> Vector2
static func nearest(curve, p: Vector2, closed := false) -> Dictionary   # {pos, dist, segment, offset}
static func build(curve, closed: bool, width: float, opts := {}) -> Dictionary
    # opts: tile_len, fade_edges, fade_start, fade_end, max_extent
    # -> {pieces: [{vertices, uvs, colors, indices, bounds}], length, sections, outline, curve}
static func to_mesh(piece: Dictionary) -> ArrayMesh
```

`MapPath` node: `get_curve()`, `get_width_px()`, `contains(map_pos, tolerance)`, `piece_count()`.
Preview while drawing: put the unfinished path into the document only on commit; for a live
preview use a temporary `MapPath.new()` in `view.overlay` with `setup(dict, view.get_cell_px())`.

## 20. Terrain — MapTerrain (`view.terrain`, extends MapMaskLayer)

Enable: `doc.terrain.enabled = true; view.update_terrain()`. Slots are 1-based (`0` = base).
All positions in map px, radii in cells.

```gdscript
func slot_count() -> int
func paint(map_pos: Vector2, slot: int, radius_cells: float, softness := 0.6, strength := 1.0) -> void
func paint_stroke(a: Vector2, b: Vector2, slot: int, radius_cells: float, softness := 0.6, strength := 1.0, include_start := false) -> void
func fill_slot(slot: int) -> void                     # whole map
func fill_polygon(points: PackedVector2Array, slot: int, feather_cells := 0.25) -> void
func flood_fill(map_pos: Vector2, slot: int, barrier := Callable()) -> int
    # fills the connected area with the same dominant slot; barrier(a, b) -> bool stops spreading
    # (e.g. view.is_move_blocked)
func weights_at(map_pos: Vector2) -> PackedFloat32Array   # [base, slot1 … slot6], sum 1
func dominant_at(map_pos: Vector2) -> int
func apply_settings() -> void                         # normally via view.update_terrain()
func airbrush(slot: int) -> TerrainAirbrush            # gradual brush (wave 6), see below
static func is_height_alpha(img: Image) -> bool       # alpha channel = height map?
```

**Gradual brush (wave 6, `TerrainAirbrush`, map/terrain_airbrush.gd).** Time-based airbrush:

```gdscript
var ab := view.terrain.airbrush(slot)     # 0 = back to the base
ab.radius_px = 2.0 * cell_px; ab.softness = 0.7; ab.intensity = 0.3
ab.before_dab = func(p: Vector2, r: float) -> void: undo.cover_segment(p, p, r)   # optional
ab.begin(p)            # press (a click alone leaves a trace; 100 % = full dab)
ab.move_to(p)          # per mouse move (paints nothing yet)
ab.tick(delta)         # per frame while held: dabs along the new path + build-up over time
ab.finish()            # writes back, frees the float tiles (call BEFORE committing undo)
ab.abort()             # throw away (restore the planes from the undo snapshot)
```
Deposit law (exponent e, coverage = 1 − exp(−e)), time-dominant: while held the brush
deposits `K_TIME · −ln(1 − I)` per second (K_TIME = 2 → holding 1 s at 30 % ≈ 51 %), spread along the
path covered in that time, so a fast swipe is faint and a slow drag strong; each pass adds a small
`K_PASS · −ln(1 − I)` (K_PASS = 0.35 → a 0.1 s swipe over 16 cells at 30 % ≈ 12 %, the same path in
2 s ≈ 29 %, in 4 s ≈ 44 %; wave 6 fix: K_PASS was 3 = ~65 % per flick); independent of fps, mouse
event rate and dab spacing (dabs at multiples of `max(0.75 texel, 0.1 · diameter)` with the leftover
distance carried over; per-dab alpha quantised to 48 levels with error diffusion). Dab shape
`1 − smoothstep(1 − softness, 1, d / r)`. During a stroke the touched 128-texel tiles are RGBAF float images
(no 8-bit stall); changed sub-rects are written back to the RGBA8 planes once per frame. Save format
(RGB8, planes stacked) is unchanged, old splats load as before. Statics: `rate_of(I)`, `pass_of(I)`,
`hold_coverage(I, s)`, `pass_coverage(I)`,
`pass_time_exponent(I, s, length_px, radius_px, soft)`, `stroke_coverage(I, s, length_px, radius_px, soft)`.

**Blending** (`doc.terrain.blend`): `0` = smooth (true linear cross-fade of the splat weights);
`> 0` = organic height blending: per slot a height (texture alpha when `is_height_alpha` detected a
Dungeondraft height map in the library image — once per image on a worker —, else brightness relative to
the texture average mixed with noise) lifts the weight by `0.8 · blend · (H − 0.5)`; within
`mix(0.5, 0.12, blend)` of the tallest the slots blend, below they vanish (low weights show as patches
filling the low parts first). The editor stores the last organic value in `doc.terrain.blend_organic`.

Instant API (scripts, fills): a stroke = `paint(first)` on press, then `paint_stroke(prev, cur, …)` per mouse motion. Painting
is immediate on the CPU image; only dirty 128-texel chunks are uploaded once per frame (signal
`changed`). Slot textures / tints / `blend` can be changed at any time without repainting
(`view.update_terrain()`); removing a slot does not shift painted weights — clear it first with
`fill_polygon` / repaint, or keep the slot order stable.

## 21. Cave — MapCave (`view.cave`, extends MapMaskLayer)

Enable: `doc.cave.enabled = true; view.update_cave()`.

```gdscript
signal contours_ready(loops: Array)
func dig(map_pos: Vector2, radius_cells: float, softness := 0.35, carve := true) -> void
func dig_stroke(a: Vector2, b: Vector2, radius_cells: float, softness := 0.35) -> void
func fill_stroke(a: Vector2, b: Vector2, radius_cells: float, softness := 0.35) -> void
func dig_polygon(points: PackedVector2Array, carve := true) -> void
func reset() -> void
func is_open(map_pos: Vector2) -> bool
func is_blank() -> bool
func contours(simplify_cells := 0.08) -> Array[PackedVector2Array]           # synchronous
func build_walls(preset := "solid", group := "cave", simplify_cells := 0.08) -> Array[Dictionary]   # Model.wall() dicts, not added
func request_contours(simplify_cells := 0.08) -> void                         # worker thread → contours_ready
```

With `doc.cave.walls = true` MapView traces the contour 0.25 s after the last change on a worker
thread and uses the result as runtime walls (`view.derived_walls()`, ids `cave:<n>`): vision,
light, sound and movement are blocked by the rock immediately, nothing is written to `doc.walls`.
"Bake to walls" = `doc.walls.append_array(view.cave.build_walls())`, set `doc.cave.walls = false`,
`view.update_cave()`, `view.update_item("wall", id)` for each.

Generic contour API — `MapContour` (static): `trace(data: PackedByteArray, w, h, threshold := 128)`,
`trace_image(img, threshold := 0.5, max_dim := 0)`, `simplify(pts, eps, closed := true)`,
`simplify_all(loops, eps, min_points := 3)`, `area(loop)`,
`to_walls(loops, scale, offset := Vector2.ZERO, preset := "solid", group := "", id_prefix := "")`.

`MapMaskLayer` (base of both): `is_configured()`, `touched`, `signal changed`, `stamp`, `stroke`,
`fill_all`, `fill_polygons`, `blend_images`, `value_at`, `get_image()`, `set_image(img)`,
`save_png(path)`, `save_png_async(path, done)`, `load_png(path)`, `load_png_async(path, done)`,
`flush()`, `static resolve_path(file)`, `static relative_path(path)`.

## 22. Water, roofs, labels, trace images

* **Water**: rasterised once per geometry change into a ≤ 384 px coverage mask; the shader adds
  shore wobble, foam, depth gradient and ripples. Animation uses shader TIME; MapView requests
  continuous redraw (`App.set_continuous`) only while an animated water item is inside a viewport
  and `view.water_animated` is true. `MapWater.build_mask(dict, cell_px)` is public for tests.
  Brush tool: one `water_shape("stroke")` per stroke, append points while dragging + `update_item`.
* **Roofs**: `hidden` is the GM toggle (`view.toggle_roof(id)`); `auto_hide` hides a roof for the
  players while a non-hidden `pc` / `marker` token centre is inside its outline. The GM sees
  hidden roofs as a ghost (`MapRoof.GHOST_ALPHA`), and with `view.gm_roof_alpha < 1` also sees
  through visible ones. `MapRoof.faces(dict)` returns the shaded faces (tests / previews).
* **Labels**: `MapLabel.font_for(name) -> Font`, `MapLabel.local_rect(dict, cell)`,
  `MapLabel.corners(dict, cell)`. `sans` = app font, `serif` / `mono` = system fonts (Palatino / Menlo with fallbacks).
* **Trace images**: GM layer only, unshaded, `signal loaded` on the node; picked only with
  `kinds = ["trace"]`.

## 23. Building, scatter, curved walls — MapBuild (static, pure)

```gdscript
static func building(points: PackedVector2Array, opts := {}) -> Array[Dictionary]
    # points: 2 corners (kind rect / ellipse) or polygon corners. opts: kind ("rect"), rotation,
    # floor (dict merged into Model.pattern_shape(), or false), wall (dict merged into Model.path(),
    # or false), wall_preset ("solid"; "" = none), floor_layer ("ground"), wall_layer ("objects")
    # -> [{kind: "shape" | "path" | "wall", data}] sharing one `group`
static func scatter(center: Vector2, radius_cells: float, asset_ids: Array, cell_px: float, opts := {}) -> Array[Dictionary]
    # -> Model.map_object() dicts. opts: count, density (0.6 / cell²), spacing (0.5 cells), avoid
    # (PackedVector2Array), rotation_min / max, scale_min / max, flip, tints, layer, z, gm_only, seed
static func curve_wall(points: PackedVector2Array, closed := false, smooth := 0.6, preset := "solid", max_seg := 40.0) -> Dictionary
```

```gdscript
for e in MapBuild.building(PackedVector2Array([a, b]), {"floor": {"builtin": "wood_planks"}}):
    (doc[MapView.ALL_ARRAYS[e.kind]] as Array).append(e.data)
    view.add_item(e.kind, e.data.id)
```

Doors: cut them into the generated `Model.wall()` with the existing door tool; the visible wall
path is continuous (a gap in the wall art = split the path, see `MapItems.insert_point`).

## 24. Prefabs — MapPrefab (static)

Stored as `<workspace>/prefabs/<id>.json`. A prefab can contain every kind of `ALL_KINDS`
(items with `points` or `pos`).

```gdscript
static func capture(doc: Dictionary, items: Array, name: String, cell_px: float) -> Dictionary   # items = [{kind, id}]
static func item_count(prefab: Dictionary) -> int
static func instantiate(prefab: Dictionary, pos: Vector2, cell_px: float, opts := {}) -> Array[Dictionary]
    # -> [{kind, data}] with fresh ids / group ids, rescaled to the target grid; opts: rotation
static func save(prefab: Dictionary) -> String        # returns id
static func load_prefab(id: String) -> Dictionary
static func delete(id: String) -> void
static func list() -> Array[Dictionary]               # [{id, name, count, size: Vector2 (cells)}]
```

Terrain / cave paint is not captured (painted layers are per map).

## 25. Tests and visual check (wave 3)

* `tools/godot.sh -s res://tools/test.gd -- res://tests/map_decor_test.gd`
* `DMC_MAP_SHOT=gm|player|dark|zoom|zoom2|cave|roofs tools/shot.sh dashboard /tmp/dmc-shots-mapengine/gm.png 30 '{}' res://tests/map_shot_decor.gd`
  — sample map with every new element (`build_doc()` + `paint(view)` are reusable static funcs).

## 26. Known gaps (wave 3)

* **Map levels** are not implemented (needs campaign/ + play/, see the editor plan §4).
* ~~Building tool: no subtract / merge; doors do not cut the wall art~~ — done in wave 5 (§30, §31).
* No autotile "material" borders (use terrain brush or pattern shape + outline).
* Terrain: 6 slots + base per map; removing a slot does not remap painted weights.
* Path / water stroke ends are not clipped to the map rectangle.
* Roof auto-hide tests token centres only; a roof hides as a whole (no per-room reveal).

---

# Wave 5 — interactions, switches, rotation, doors, room merge, audio bus, fog fixes

Binding contract: docs/ARCHITECTURE.md §6f. Everything below is engine side; views (play/, editor/,
asset_editor/) render menus / handles on top of it. Tests: `tests/map_wave5_test.gd` (headless),
`tests/map_fog_pixel_shot.gd` (windowed pixel test, see §34), `tests/map_w5_shot.gd` (visual).

## 27. Object interactions / action menu (MapView)

```gdscript
signal object_state_changed(kind: String, id: String)      # after every successful run_action / rotation
signal action_requested(kind: String, id: String, action_id: String, args: Dictionary)  # `ui` actions (note "open")
signal token_rotated(id: String, degrees: float)

func get_actions(kind: String, id: String) -> Array[Dictionary]
func run_action(kind: String, id: String, action_id: String, args: Dictionary = {}) -> bool
func get_runtime_state() -> Dictionary          # = export_state()
func set_runtime_state(st: Dictionary) -> void  # = import_state(st)
```
* kinds: `token`, `object`, `light`, `sound`, `wall` (doors; `door` is accepted as alias), `region`, `note`.
* Entry: `{id, label, text, icon, group, checked?, danger?, switch?, ui?}` — `label` = English source
  (for composite switches "Turn Flame off" with the user's switch label filled in), **`text` = ready
  translated text: show this**, `icon` = `UI.icon` name, `group` = section (`rotate`, `state`,
  `visibility`, `secret`, `note`), `checked` only on toggles, `ui = true` → the view must handle it
  (run_action only emits `action_requested`). The list is state-dependent: call get_actions again
  after `object_state_changed`.

| kind | action ids (args) |
|---|---|
| token | `rotate_cw`, `rotate_ccw`, `rotate_reset`, `rotate` {deg (relative, default 90)}, `set_rotation` {deg, animate}, `light_on` / `light_off` (carried light, only if the token has one), `hide` / `show` |
| object | `switch_on:<switch id>` / `switch_off:<switch id>` per composite switch (implicit torch switch: texts "Extinguish" / "Relight"), `hide` / `show` (gm_only) |
| light | `on` / `off`, `flicker_on` / `flicker_off` (only for animated lights; light stays on, `anim_off`) |
| sound | manual trigger: `play` / `stop`; proximity: `on` / `off`; `play_once` (one shot of the asset, needs `audio_active`) |
| wall (door) | closed: `open`, `lock`; open: `close`; locked: `unlock`; secret door: `reveal` (turns it into a normal door) — non-door walls have no actions |
| region | `reveal` / `hide` (fog_reveal_region) |
| note | `open` (`ui`: the view opens the note) |

Everything applies at once in the GM view and every attached player viewport (lights, vision,
fog, sound occlusion). The runtime state lives in the document dictionaries (`object.switches`,
`light.enabled`, `light.anim_off`, `sound.enabled`, `wall.door_state`, `wall.door`, `token.rotation`,
`token.hidden`, `token.light.enabled`, `region.revealed`) — the editor's values are the defaults.

`export_state()` / `get_runtime_state()` (version 2):
`{version, tokens: [token dicts], doors: {wall id: state}, door_types: {wall id: door}, lights: {id: enabled},
light_anim_off: {id: bool}, sounds: {id: enabled}, sounds_playing: {id: true}, regions: {id: revealed},
roofs: {id: hidden}, switches: {object id: {switch id: bool}}, fog: {enabled, mode}}`. Keys missing
in an older state keep the document values (old play states stay valid).

## 28. Composite switches

* Data: `Model.composite().switches = [Model.composite_switch(label)]` → `{id, label, icon, default_on}`;
  `Model.component().switch = "<switch id>"` ("" = always on); placed object: `Model.map_object().switches
  = {switch id: bool}` (runtime; missing = `default_on`).
* **Implicit switch:** a composite WITHOUT declared switches that has light / particles / sound parts
  gets one switch `{id "light", label "Light", implicit: true}` covering exactly those parts — every
  existing torch / candle / brazier / campfire offers "Extinguish" / "Relight" without re-authoring.
* Off = the switch's lights, particles, sounds and sprites stop (vision + light occlusion update).
* API: `MapView.set_object_switch(id, switch_id, on) -> bool`, `MapView.get_object_switch(id, switch_id) -> bool`;
  `MapComposite.switch_defs_of(doc) -> Array[Dictionary]` (static; `{id, label, icon, default_on, implicit}`),
  `MapComposite.component_switch(doc, component) -> String`, instance `switch_defs()`, `has_switch(id)`,
  `get_switch(id)`, `set_switch(id, on)`, `apply_switches(states)`, `switch_states()`;
  `MapComposite.IMPLICIT_SWITCH = "light"`, `SWITCHABLE_TYPES = ["light", "particles", "sound"]`.
  `MapObject.switch_defs()`, `MapObject.apply_switches()` (reads data.switches).
* Composite edited in the asset editor: MapView listens to `Library.item_changed` and calls
  `reload_asset(asset_id) -> int` (objects, images, tokens using that asset are rebuilt, lights /
  sounds / culling invalidated). Callable directly too.

## 29. Token rotation

* `Model.token().rotation` = facing in degrees (0 = up, clockwise, stored normalised 0..360).
* MapToken rotates the art (and a carried cone light) around the token centre; name, HP bar and
  condition badges stay upright. A small facing notch marks the direction on art-less discs.
* `MapView.set_token_rotation(id: String, degrees: float, animate: bool = false) -> void` (absolute),
  `MapView.rotate_token(id: String, delta_degrees: float, animate: bool = true) -> void` (relative,
  positive = clockwise). Both emit `token_rotated` + `object_state_changed("token", id)`; saved in the
  token dict (editor: map document; play: runtime state). `MapToken.get_rotation_deg()`,
  `MapToken.show_rotation(deg)` (visual only, for rotate-handle drags; call update_item / set_token_rotation at the end).

## 30. Doors aligned to the grid, doors cut into walls

```gdscript
MapGeo.snap_door(a: Vector2, b: Vector2, grid: Dictionary, min_cells: int = 1) -> Dictionary  # {a, b, cells}
MapBuild.insert_door_into_wall(doc: Dictionary, wall_id: String, a: Vector2, b: Vector2, opts := {}) -> Dictionary  # edit
MapGeo.segments_overlap(a, b, c, d, tol := 1.0, min_overlap := 1.0) -> bool
MapGeo.project_on_segment(p, a, b) -> Dictionary   # {t, dist}
MapBuild.cut_polyline(pts, closed, a, b, tol := 2.0) -> Array[PackedVector2Array]
```
* snap_door (square grid): direction snapped to the nearest of 8 directions, length = whole cells
  (>= min_cells), endpoints on grid vertices → the door covers whole cell edges (centre on a cell edge
  midpoint for odd lengths). Hex: endpoints on hex corners. Gridless: unchanged.
* insert_door_into_wall cuts **every** non-door wall that runs along a-b (two rooms sharing an edge
  both have a wall there — cutting only one kept the line of sight closed: editor finding 1, root
  cause was the single-wall cut) plus the straight wall art (paths with smooth 0) on that line;
  closed walls are opened at the gap. `wall_id` ("" = any) must be among the cut walls. opts:
  `preset` ("door" | "secret"), `door_state`, `tolerance` (px, 2). Returns `{}` if nothing lies on that
  line or a door is already there; otherwise an edit with `door` = the new door wall.

## 31. Rooms merge (MapBuild, pure data)

```gdscript
MapBuild.rooms(doc, cell_px := 100.0) -> Array[Dictionary]   # {group, outline, shape, paths, walls, doors}
MapBuild.rooms_touching(doc, polygon, cell_px := 100.0) -> Array[String]
MapBuild.add_room(doc, points: PackedVector2Array, cell_px := 100.0, opts := {}) -> Dictionary   # edit
MapBuild.merge_rooms(doc, groups: Array, cell_px := 100.0, opts := {}) -> Dictionary            # edit
MapBuild.subtract(doc, group: String, polygon: PackedVector2Array, cell_px := 100.0, opts := {}) -> Dictionary  # edit
MapBuild.union_all(polys: Array[PackedVector2Array]) -> Array[PackedVector2Array]
MapBuild.clean_polygon(poly, eps := 0.01) -> PackedVector2Array
MapBuild.apply_edit(doc, edit) -> Array[Dictionary]    # [{kind, id}] → view.update_item(kind, id)
```
* A room = items sharing a `group` (building() output: floor shape + wall art path + vision wall).
* `add_room` = the room tool: builds a room from `points` (building() opts: floor, wall_preset, …;
  `merge: false` disables merging) and merges it with every room it overlaps or touches. The merged
  room takes the style of the room being drawn (opts.template of merge_rooms; default: first room).
* merge: floors united (Geometry2D.merge_polygons; holes dropped), interior walls + wall art removed,
  doors that still lie on the new outline are cut into the new wall (same id and state), interior doors removed.
* subtract: Geometry2D.clip_polygons; several pieces become several rooms; nothing left removes the room.
* Edit format: `{remove: [{kind, id}], add: [{kind, data}], door?, rooms: [group ids]}`; replacements
  keep the id. Nothing touches the document until apply_edit(); snapshot the affected arrays
  (walls, paths, shapes) before applying for undo. view.update_item(kind, id) also removes erased items.

## 32. Audio bus

`MapAudio.output_bus() -> StringName` = `"Map"` if `AudioServer.get_bus_index("Map") >= 0`, else `"Master"`.
All emitters (positional sounds, composite sounds, `play_once`, video map audio) play on it; sounds
through walls use `"MapMuffled"` (low-pass, sends to Map). `MapAudio.ensure_buses()` creates Map
(send Master) / MapMuffled only when the mixer has not created them yet. Volume / mute belong to the
mixer strip of the Map bus.

## 33. Fog, performance and lifetime fixes (wave 5)

* `MapFog.clear()` — called by `MapView.set_map()`: masks, CPU manual grid and vision polygons of
  the previous map are dropped (no carry-over to a same-size map, no stale vision burnt into the next
  scene). `set_explored_image()` no longer re-stamps old vision; the next vision update stamps all.
* `MapView.fog_load(path, saved_size := Vector2.ZERO) -> bool` — saved_size = map size at save time
  (store `view.get_map_size()` next to fog.png); without it the size is derived from the PNG
  (`MapFog.saved_map_size(img, saved_size)`). Anchored top-left: an enlarged map keeps its new area unexplored.
* `MapView.fog_save(path, async_save := false, done := Callable()) -> bool` — async: PNG encode on a
  worker, `done(ok)` on the main thread (autosave; save synchronously on stop / quit).
* Token light of a token the players cannot see is not rendered for the players (no glow in explored
  areas); tokens under a roof the players still see are hidden (and their light too); in darkness
  every vision source gets a neutral shadow-casting darkvision light (radius max(darkvision, self
  radius)) and party token discs are unshaded (never black).
* Perf: `MapCamera` disables internal processing (no 60 fps idle after visiting a map view);
  `MapGeo.visibility_polygon` sorted-sector sweep + early exit + collinear merge (2,700 sight segments:
  77 → 7 ms per source); MapVision caches a fan triangulation per polygon and only re-stamps sources
  that changed; `MapTasks.spawn(callable, description) -> int` / `reap()` / `join_all()` track every
  worker task (joined at quit: no leaked images, no SIGSEGV on quit); MapAssets no longer re-generates mip maps.

## 34. Tests (wave 5)

* `tools/godot.sh -s res://tools/test.gd -- res://tests/map_wave5_test.gd` — tasks, camera idle, fog
  between maps, saved size, vision stamps, token light / roofs, darkvision, switches + actions, composite
  reload, runtime state, rotation, geometry, doors + rooms, audio bus.
* `tools/shot.sh dashboard /tmp/dmc-shots-w5-map/pixel.png 5 '{}' res://tests/map_fog_pixel_shot.gd`
  — samples a real player viewport (cull mask 1|4) for both fog blockers + findings 4, 5, 7 + async
  fog save; results in `/tmp/dmc-shots-w5-map/pixel.txt`.
* `tools/shot.sh dashboard /tmp/dmc-shots-w5-map/features.png 20 '{}' res://tests/map_w5_shot.gd` —
  merged rooms + snapped door in the shared wall, rotated tokens, burning / extinguished torch;
  translated action texts in `/tmp/dmc-shots-w5-map/actions_<locale>.txt`.
* `tests/map_perf_bench.gd` — visibility polygon / triangulation benchmark on 2,700 sight segments.

## 35. Sound blockers of placed composites (follow-up "sound blocker")

Composite component type `"sound_blocker"` (payload `{points: [[x, y] cells], closed}`, edited in the asset
editor) creates no node. MapView turns every visible sound blocker of every placed composite into a sound-only
wall (move / sight / light = none, sound = normal), transformed by the object's pos / rotation / scale / flip.
These walls are merged into `wall_segments("sound")`, so map sounds — the object's own (fireplace fire) and all
others — are muffled for listeners behind them (`MapSound.gain_for`, same as walls).

```gdscript
const SUPPORTS_SOUND_BLOCKERS := true                       # probed by AssetDoc.map_supports_sound_blockers()
func object_sound_walls(object_id: String = "") -> Array[Dictionary]   # ids "obj:<object id>:<component id>"
static func MapComposite.sound_blocker_shapes(doc: Dictionary, cell_px: float) -> Array[Dictionary]  # [{id, points (local px), closed}]
```

* Not part of `derived_walls()` (they are not vision walls and are not exported to UVTT).
* Objects hidden from the players (`gm_only`, GM-only layer) contribute none, like their lights; switches never
  turn a blocker off; hidden components (`visible = false`) are skipped.
* Updated per object on `update_item` / `remove_item("object")`, `reload_asset`, `update_layers`, `rebuild`
  (own dirty flag `D_SOUND_WALLS`: only the sound segments are re-merged, vision is not recomputed). Objects without
  blockers cost one component scan per update. Bench: 1,500 objects (750 fireplaces) recomputed in ~7 ms.
* GM gizmo: dashed purple lines when the "walls" and "sounds" gizmos are both on.
* Test: `tests/soundblocker_test.gd`.

## 36. Map properties (wave 7, KEY mapprops)

Data model (all additive, `Model.fill` / `MapProps.migrate(doc)` keep older maps valid; MapView.set_map migrates):
* `doc.grid.tv_visible: bool = true` — false → `MapGrid` is drawn on the GM canvas layer only (player window culls it).
* `doc.grid.line_width: float = 0` — line width in map px, 0 = automatic.
* `doc.images[i].background: bool` — the map's background image (the one the "Map" tab edits). Old maps: none
  flagged → `MapProps.background_index()` takes the first image on the first layer.
* `doc.images[i].fit: "free"|"grid"|"image"|"stretch"` — free; grid follows image (grid.px = ppc × scale, grid offset
  = picture corner); image follows grid (scale = grid.px / ppc, corner snapped to a grid line); stretch to map.
* `doc.images[i].stretch: [x, y] = [1, 1]` — non-uniform factor on top of `scale` (only "stretch" sets it). MapImage
  applies `scale × stretch`.
* `doc.images[i].ppc: float = 0` — px per grid cell of the picture file (0 = unknown → library `meta.grid_px`, else
  `meta.w / meta.cols`; `MapProps.item_ppc(item)`, `MapProps.image_ppc(img, item)`). Calibration fills it.
* `doc.map_sounds: [Model.map_sound_entry()]` — `{id, asset_id, enabled, volume 0..1, loop, fade_in s, fade_out s,
  random, interval_min s, interval_max s}`; played by Play (PlayAudio, Map bus), never by MapView.
* Level-friendly: background / grid / map_sounds are plain keys of one map document. A multi-level layer (F3) can hold
  the same keys per level and hand a level-merged dictionary to `MapProps.*` (all functions take a doc-like dict).

`MapProps` (map/map_props.gd, static, headless-safe): `migrate(doc)`, `background_index(doc) -> int`, `background(doc)
-> Dictionary`, `item_ppc(item) -> float`, `image_ppc(img, item := {}) -> float`, `quarter(deg) -> int`,
`factor(img) -> Vector2`, `shown_size(img, natural)`, `rotated_bounds(pos, size, deg) -> Rect2`,
`pos_for_offset(offset, size, deg)`, `offset_of(img, natural)`, `bounds_size(img, natural)`,
`fit(doc, img, natural, mode, ppc) -> {image: {pos, scale, stretch, rotation, fit}, grid: {px?, offset?}}` (pure),
`map_size_for(img, natural) -> Vector2`, `calibrate_box(rect, cols, rows) -> {px, offset}`,
`calibrate_span(a, b, cells) -> {px, offset}`, `grid_lines(rect, px, offset, max_lines := 400) -> {x, y}`.

**Review fixes (wave 7, KEY mapprops-fix)** — supersede the corresponding lines above:
* `doc.images[i].grid_origin: [x, y] = [0, 0]` — a grid line crossing of the picture in its own px (mod ppc), stored
  by calibration. "grid" sets the grid offset through this crossing; "image" moves the picture so this crossing lies on
  a grid crossing; the grid tool's reset uses it too (before, all three assumed the picture's grid starts at px 0).
* `background_index` returns -1 when no image is flagged and none lies on the first layer (overlays are never the
  background; set_background then adds a new one).
* `item_ppc` ignores the importer's guess (`meta.grid_guess`); `item_ppc_estimate(item)` / `is_grid_guess(item)`
  expose it as a start value (editor: estimate + warning + "estimated" in the info line; Play wrap: px = estimate,
  grid hidden).
* New: `map_axis_factor(img) -> Vector2` (factor along map axes, swapped at 90/270°), `ppc_from_map_px(img, px, axis
  := -1) -> float`, `image_xform(img) -> Transform2D` (picture px → map px, = the MapImage node transform),
  `grid_origin(img, ppc := 0) -> Vector2`, `origin_for(img, map_point, ppc) -> Vector2`, `origin_on_map(img, ppc := 0)
  -> Vector2`. `calibrate_box` / `calibrate_span` also return `axis` (measured map axis: 0 x, 1 y, -1 both) and
  `point` (a measured crossing in map px).

## 37. Multi-level maps (wave 7, KEY levels, F3)

Data (`core/models.gd`: `Model.map().levels / active_level / stairs`, `Model.map_level(name)`, `Model.stair(kind)`;
pure helpers in `map/map_levels.gd`, class `MapLevels`):
* `doc.levels` = `[{id, name, elevation (grid units), outdoor (time of day / weather apply), data}]`, order bottom → top.
  `MapLevels.migrate(doc)` (called by `MapView.set_map`) turns every old map into ONE level with id `"main"`.
* The **top-level keys of the document are always the ACTIVE level** (`MapLevels.LEVEL_KEYS`: images, objects, walls,
  lights, sounds, tokens, regions, drawings, notes, paths, shapes, waters, roofs, labels, traces, terrain, cave,
  map_sounds, grid, environment, stairs). Inactive levels keep the same keys in `levels[i].data` (`data` of the active
  level is `{}`). Everything that reads a map document works on the active level unchanged (tools, MapItems, UVTT /
  Foundry / image export, play). Shared by all levels: name, size, fog SETTINGS, layer definitions.
* `MapLevels.switch(doc, id)` swaps by reference; `data_of(doc, id)` (active: a dict of the top-level arrays),
  `add(doc, name, {index, elevation, outdoor, from})`, `duplicate_level(doc, id)` (fresh ids), `remove(doc, id)`
  (never the last; stairs leading there go), `rename`, `move(doc, id, delta)`, `below / above / direction`,
  `snapshot / restore` (undo of structure edits), `token_level`, `all_tokens`, `move_token`, `transfer(doc, entries,
  to_level, move)` (copy = fresh ids + remapped groups), `level_file(path, level_id)` ("main" keeps `path`, others
  `<base>.<id>.<ext>`), `level_name / level_label`.
* **Stairs** (`kind "stair"`, array `stairs`, in `MapView.ALL_KINDS / ALL_ARRAYS`; GM gizmo, no node): `{id, name, kind
  (stairs|ladder|trapdoor|portal), pos, size (cells; trigger circle = size / 2), target_level, target_pos, link}`.
  `MapLevels.add_stair_pair(doc, level_a, pos_a, level_b, pos_b, kind, size)` links both ways; the arrival point is
  the partner's position (`stair_target(doc, stair) -> {level, pos, stair}`), `target_pos` if the partner is gone.

MapView:
```gdscript
signal level_changed(level_id)            signal token_level_changed(token_id, from_level, to_level)
signal token_on_stairs(token_id, stair_id)   # a token was put down on stairs (move_token / drag end)
func get_level() -> String                func set_level(level_id) -> bool          # keeps the camera
func adopt_level(prev_level)              # the doc's active level was changed outside (snapshot undo)
func update_levels()                      # after edits of doc.levels (names, order)
func stairs_under(pos) -> PackedStringArray
func use_stairs(token_id, stair_id) -> bool
func move_token_to_level(token_id, level_id, pos := Vector2.INF) -> bool
func level_fog_revealed(level_id, pos) -> bool        func level_fog_images() -> Dictionary
func level_painted_image(level_id, key) -> Image      func mark_level_painted_saved(level_id, key)
func copy_level_cache(from, to) / drop_level_cache(id)
var show_level_below / level_below_on_top; set_level_below_alpha(a); ghost_level()   # editor aid (MapLevelGhost)
var last_level_switch_ms
```
* Only the shown level exists as nodes: vision, fog, lights, sounds, walls and tokens of other levels never render
  or leak. Leaving a level keeps its explored fog (`MapFog.snapshot()`: read-back + queued / in-flight stamps + CPU
  manual grid) and unsaved terrain / cave paint in memory; coming back restores them (`MapFog.restore`). Switching
  = rebuild of one level (headless bench: 400 walls + 60 lights ≈ 3 ms; textures come from the MapAssets cache).
* Actions: token on a stair → `level:<stair id>` ("Go up to %s" / "Go down to %s", group `state`); stair →
  `show_level` (`ui`, `action_requested` with `{level, pos}`).
* State: `export_state()` adds `level`, `levels: {id: state_of_data()}`, `level_env: {id: environment}` for multi-level
  maps; `import_state()` shows the saved level first (a state without `level` → level "main"). Static
  `state_of_data(data)` / `apply_state_to_data(data, st)`.
* Fog files: `fog_save(path)` writes one file per level (`level_file`; the shown level + levels visited this session),
  `fog_load(path)` loads the shown level's file and remembers `path` for later switches.
* `MapLevelGhost` (map/map_level_ghost.gd): the level below rendered once into its own SubViewport (≤ 2048 px),
  GM layer, unshaded, under or over the shown content. Images (no videos), floors, paths, water, image objects, walls.
* Tests: `tests/levels_test.gd`, windowed pixel test `tests/levels_fog_pixel_shot.gd` (21 checks), shots
  `tests/levels_shot.gd`.

## 38. Wave 8 (KEY mapgap): free rotation, picture-space calibration, hex calibration, ghost

* Background rotation is free (any angle, `map_image.rotation` in degrees, same `MapImage` node transform in editor,
  Play and TV). `MapProps.is_right_angle(deg)`, `norm_deg(deg)`, `fit_possible(img, mode)`: "grid" / "image" /
  "stretch" only at 0/90/180/270° (an axis-aligned map grid cannot follow a tilted picture); `fit()` keeps the angle
  and returns "free" otherwise; `map_axis_factor` uses the mean factor at other angles.
* `MapProps.calibrate(img, gtype, mode, a, b, cols, rows, cells) -> {px, offset, axis, point, ppc, origin,
  picture_axes}` — the single entry point for box / two-click calibration on any grid type and rotation. Squares on
  a picture at a non-right angle: the clicks are transformed into picture px (`image_xform().affine_inverse()`) and
  measured along the picture's own axes (stretch included). Hex: `calibrate_hex_span(a, b, cells, gtype)` (two hex
  CENTRES on a straight hex line, any of the six directions), `calibrate_hex_box(rect, cols, rows, gtype)` (box tight
  around N × M hexes, first row/column unshifted), `hex_block`, `hex_center0`, `hex_outlines(rect, px, offset, gtype)`
  (preview), `grid_period(px, type)`, `wrap_offset(p, px, type)`.
* `MapProps.picture_grid_segments(img, natural, ppc, origin)` — the picture's own (tilted) grid as map segments.
* Library grid status: `MapProps.grid_status(item) -> {state: file|detected|check|estimated|unknown, px, origin,
  confidence}`, `item_grid_origin(item)`, `grid_source_label(state)`, `image_ppc_info(img, item) -> {px, state}`
  (state "own" = calibrated / typed on this map), `image_origin(img, item)`. `item_ppc()` counts "file" and
  "detected" (confidence ≥ `LibGridDetect.HIGH`) as known.
* mapgap-fix: `grid_status().note` ("tiles" | "small" | "stagger" | "hex_h" | "hex_v" | "axis" | "") +
  `grid_note_text(note)` (r2: the "stagger" text is neutral and mentions hex maps), `item_hex_type(item) -> "hex_h" |
  "hex_v" | ""` (then px = hex size, origin = lattice offset); a box calibration
  on a non-uniformly stretched picture (also at right angles, e.g. "Stretch to map") is measured per picture axis
  (`picture_axes` true); `MapProps.align_wrapped_grid(doc, item) -> bool`: a map that is only an untouched, non-
  background picture at the corner with the grid at its cell size and offset 0 (what `Play.map_doc_for` builds for a
  scene whose map is an image / video) gets its grid through the picture's detected / declared crossing. Called by
  `MapView.set_map`, so editor, Play and the TV draw the grid on the picture's lines. wave 11 fitplay-fix:
  `MapView.wrap_item` (Dictionary, default {}) = the item the doc was wrapped from when that is not the live library
  item (Play sets `Play.shown_picture_item()`: a picture scene held on an older alignment); set_map uses it when its id
  is the picture's asset id.
* `MapLevelGhost.plan(data, layers) -> [[z, kind, dict]]`; the ghost now also draws painted terrain, caves (the
  level's unsaved mask from MapView's level cache, else its PNG on a worker) and composites (built without lights,
  sounds, particles). `build(level, data, size, layers, painted := {})`.

## 39. Wave 9 (KEY layersedit): fixed layer frame, sub-layers per level, opacity, groups, attachments, outliner

**Fixed layer frame** (`Model.MAP_FRAMES`, bottom → top): `map, drawing, prop, mount, character,
attachment, note, text, ruler, fog, pointer`; labels `Model.MAP_FRAME_LABELS` (`MapLayers.label(f)`), icons
`MapLayers.icon(f)`. Render bands (`MapLayers.BANDS`) add `overhead` between `attachment` and `note`.

World order (MapView): outer · background · ghost (under) · CanvasModulate · traces (below) · **Band_map** (map
sub-layers, terrain + cave in the first map sub-layer, `Free_map`, grid on top) · **Band_drawing** · **Band_prop** ·
traces (above) · ghost (on top) · **Band_mount** · **Band_character** · **Band_attachment** · **Band_overhead** (prop
sub-layers with `overhead`: roofs, tree tops) · `TokensGmTop` (tokens the players cannot see — hidden, out of sight,
under a visible roof — drawn above roofs for the GM only, so the GM keeps seeing them as before) · **Band_note** (map
pins, GM only) · **Band_text** · lights / occluders / sound emitters (no drawing) · **Band_ruler** · **Band_fog** (MapFog)
· **Band_pointer** · GM gizmos (walls, doors, regions, light / sound / stair badges) · overlay.
Every band has a `Free_<band>` node: objects with their own `frame`, runtime scene items, and tool overlays
(`frame_node("ruler")`, `frame_node("pointer")`). Visibility layers are unchanged (GM-only = layer 2 on the subtree).

Kind → fixed layer: image / object / path / shape / water / roof → their sub-layer's frame (map | prop; overhead band
when flagged) · drawing → drawing sub-layer · label → text sub-layer · note → note · token → `token.frame`
(`character` default | `mount` | `attachment`) · object with `object.frame` ∈ `mount | character | attachment | note`
→ that layer · runtime item → `item.frame` · walls / lights / sounds / regions / stairs → GM gizmos above the frame ·
traces unchanged. `MapLayers.item_frame(kind, item, layers)`.

**Sub-layers** = `doc.layers` **per level** (`MapLevels.LEVEL_KEYS` now has `layers` and `groups`): `Model.sublayer(id,
name, frame, opts)` → `{id, name, frame (map|prop|drawing|text), visible, locked, gm_only, opacity, overhead}`.
New maps: ground (map), objects (prop), above (prop, overhead), gm (prop, GM only), drawings (drawing), text (text).
Fixed-layer switches (shared by all levels): `doc.frames = {frame: {visible, locked, opacity}}` (toggles only for
`MapLayers.FRAME_TOGGLES`, opacity only for `FRAME_OPACITY` — never fog / rulers / pointers).
**Opacity** = `modulate.a` of the sub-layer node / band node (the same nodes the TV renders).

**Migration** (`MapLayers.migrate(doc)`, called by `MapLevels.migrate`, idempotent): a list without frames → first
layer / `ground` = map, `above` and custom layers above it = prop + overhead, the rest = prop; labels → a text
sub-layer, drawings → a drawing sub-layer (one per distinct visible/locked/gm_only of their old layer — a label on
the GM layer stays GM-only); every other item keeps its layer id. Old multi-level maps: the shared list is copied
into every level first. New levels copy the structure of their source level; `MapLevels.transfer` creates a missing
sub-layer / group entry on the target level. `SHARED_KEYS` = name, size, frames, fog.

**Groups** (`doc.groups`, per level): `Model.map_group(name)` `{id, name, visible, locked, collapsed}`; members keep
the id in their existing `group` field (⌘G, building tool, prefabs); an id without entry = unnamed group. Hidden group
→ member nodes hidden + never picked; locked group → picked only with `include_locked`. `MapLayers.groups_of /
find_group / ensure_group / group_name / group_members / hidden_groups / locked_groups`.

**MapLayers** (static): `migrate`, `infer_frames`, `layers_of`, `find_layer`, `layer_frame`, `layer_band`,
`sublayers(layers, frame)`, `can_hold(layer, kind)`, `layer_for_kind(layers, kind, preferred)`, `item_frame`,
`add_sublayer`, `move_sublayer(layers, id, dir)` (within its band), `place_sublayer(layers, id, target, above)`,
`frame_settings / set_frame_setting / frame_visible / frame_locked / frame_opacity`, group helpers, `rank_map(layers)`.

**MapView additions**
```gdscript
func update_layers()                         # also after doc.frames / doc.groups changes
func band_node(band: String) -> Node2D       # render order checks
func frame_node(frame: String) -> Node2D     # host for frame-level content: "ruler" / "pointer" tool overlays …
# runtime scene items (Play): Model.map_object()-like dicts + `frame` (map|prop|mount|character|attachment|note),
# used BY REFERENCE; kind "runtime" works with find_item / update_item / remove_item / get_item_node / item_bounds /
# item_outline / pick (kinds ["runtime"] or all)
func set_runtime_items(items: Array) -> void
func get_runtime_items() -> Array
func find_runtime_item(id) -> Dictionary
func add_runtime_item(d: Dictionary) -> void
func remove_runtime_item(id: String) -> void
func runtime_ids() -> PackedStringArray
# attachments (tokens, objects, runtime items of the shown level)
func attach_item(kind, id, parent_kind, parent_id, attach_kind := MapAttach.ATTACH) -> bool   # RIDE = mount
func detach_item(kind, id) -> bool
```
update_item of a parent moves its children (doc + nodes), of a child stores its new offset; `move_token`,
`set_token_rotation` and token drags (visual follow, committed on drop) carry children; `remove_item` of a parent
detaches its children in place. Picking walks the bands top → bottom and honours fixed-layer eye / lock.

**MapAttach** (map/map_attach.gd, static, pure): fields `attached_to`, `attach_kind` (attach | ride), `attach_offset`
(px, parent-local), `attach_rotation` (deg) on tokens / objects / runtime items. `attach(items, child, parent, kind)`,
`mount(items, rider, mount)` (mount → frame "mount"), `detach`, `follow(items, pid)` (recursive, writes poses),
`follow_poses(items, pid, pose)` (no writes), `refresh_offset`, `on_deleted(items, id)` (detach + keep in place),
`children_of`, `descendants`, `riders`, `mount_of`, `would_cycle`, `world_pose`, `offset_for`.

**MapOutliner** (map/map_outliner.gd, reusable control) + **MapOutlinerSource** (map/map_outliner_source.gd, the data
adapter: `tree()`, `selected_keys`, `select_items`, `focus_item`, `click`, `activate`, `rename`, `toggle`,
`set_opacity`, `options` / `set_option`, `strip_actions`, `context_menu`, `can_drop` / `drop`, `matches`; signals
`changed`, `selection_changed`). Node format: see the header of map_outliner_source.gd. The outliner shows one section
per fixed layer (top → bottom, counts), nested sub-layer / group / item rows, eye / lock / GM buttons, a strip for the
focused layer row (opacity slider, options, actions), search (name + kind, unfolds matches), animated folding, drag
and drop (`-1` above / `0` on / `1` below), in-place rename. Public: `set_source`, `rebuild`, `set_filter`,
`row(key)`, `set_collapsed(key, on)`, `focus_key`, `press_toggle`, `rename_key`, `select_entries`, `opacity_slider()`,
`is_folding()`, `tree`. The editor feeds it with `EdOutlinerSource` (editor/ed_outliner_source.gd).

Tests: `tests/layersedit_test.gd` (headless), windowed pixel test `tests/layersedit_pixel_shot.gd`, shots
`tests/layersedit_shot.gd`.

## 40. Wave 9 review fixes (KEY layersedit-fix)

* **Attachments inherit the player visibility of their parents.** `_update_token_visibility` → `_update_attach_visibility`:
  an item attached (directly or further up) to a hidden token / GM-only object is GM only and its lights are off
  (`MapObject.attach_state` 2); attached to a token out of the players' sight → GM only, lights not rendered for the TV
  (state 1, like the token's own carried light). Attached tokens go to the GM-only token root. pc / marker tokens never
  inherit hiding. `_tok_gm_top` is GM only as a whole and has one sub-root per token frame (`TOKEN_ORDER`), so the fixed
  layer's eye + opacity reach the tokens the players cannot see.
* **Labels under a closed roof** are GM only (`MapLabel.under_roof`, same roof rule as tokens). `text_label.above_roofs`
  (inspector "Readable on top of roofs") keeps text written on a roof readable; the migration sets it for labels of old
  overhead layers.
* **Migration**: a migrated level always gets a plain (visible, unlocked, for everyone) text + drawing sub-layer;
  `MapLayers.layer_for_kind` prefers plain sub-layers (`MapLayers.is_plain(l)`) when no fitting preferred one is given.
* **Scene reload**: `import_state` and `set_runtime_items` put every attached item at its parent (`MapAttach.roots`,
  `MapAttach.follow_all(items)`), also on the levels that are not shown.
* **Stairs**: `MapLevels.move_token_family(doc, token_id, to_level, pos, runtime) -> {token, tokens, objects, runtime,
  detached}` moves a token with all its attachments (a mount carries its rider, the rider its torch), keeping the offsets;
  a token that leaves its parent is detached. `MapLevels.move_token` and `MapView.move_token_to_level` use it.
  Runtime items may carry `level` (a level id; "" = shown on every level): only the shown level's ones are rendered.
  `MapLevels.transfer` moves attachments along, remaps copies, detaches what is left behind; `duplicate_level` keeps
  attachments inside the copy.
* **Ghost**: sub-layer major order (`MapLayers.rank_map` unscaled).
* **Flag-only layer edits**: `MapView.update_layer_flags() -> bool` updates sub-layer / band nodes and group members'
  `visible` only (falls back to `update_layers()` on structure / band / GM-only changes). `get_layer_node(id)`.
* Tests: `tests/layersedit_fix_test.gd`, windowed `tests/layersedit_fix_pixel_shot.gd`, shots `tests/layersedit_fix_shot.gd`.

## 41. Wave 10 (interact)
* **GM dimming (D12):** `MapView.GM_HIDDEN_ALPHA` (0.5). Hidden single items are semi-transparent for the GM everywhere
  (MapObject: gm_only or a hidden parent; MapImage / MapDrawing / MapLabel: gm_only; hidden tokens as before) — their nodes
  are on visibility layer 2, the TV never draws them. `MapView.dim_gm_layers` (Play's live view): fixed layers hidden for
  the scene (`set_frames_gm`) and GM-only sub-layers are dimmed too; tokens on such a layer get `MapToken.layer_dim`.
* `MapGeo.step_cell(pos, dir, grid)`: one arrow-key step (square: one cell, offset kept; hex: the neighbouring hex).
* `MapAlign` (static): `supported(grid)`, `why_not(grid)`, `crossing(p, grid)`, `solve(center, rot, scale, a, b, cols,
  rows, grid, free_rotation)`, `apply_object(d, …)`, `apply_image(d, size, …)`, `image_center(d, size)` — fit a picture's
  own grid onto the map grid (instance pos / scale / rotation only; square grids). The wave-10 gesture `MapAlignGesture` was deleted after wave 11,
  and every "Align image" UI is gone since wave 11: "Align map …" (§44) replaced them, its "Two crossings" quick
  fit (`MapFitSession.solve_two`) reproduces this solve.
* Tests: `tests/interact_test.gd`, windowed `tests/interact_pixel_shot.gd`, shots `tests/interact_shot.gd`.

## 42. Wave 10 (linking)
* **Constraints (D13)** in `MapAttach`: `INHERIT`, `INHERIT_LABELS`, `LEGACY`, `KIND_DEFAULTS`, `LINK_KEYS`;
  `inherit_of(item)`, `inherits(item, what)`, `is_legacy(item)`, `defaults_for(kind)`, `set_inherit(item, keys, parent)`;
  `pose()` now also returns `scale` (object scale / token size) and `fh` / `fv`; `world_pose` / `follow` propagate scale and
  flip through `attach_ref` (offsets scale and mirror); `delete_plan(items, ids)`, `copy_set(items, ids)`,
  `locked_by_parent(items, item)`, `link_error(items, child, parent)` + `link_error_text(err, name)`, `sanitize(items)`
  (called by `MapLayers` migration), `remap_links(copies, id_map, new_squad)`, `is_token`, `scale_of`.
* **Squads (D14)**: `squad_of`, `squad_members`, `squads`, `free_squad_name`, `squad_expand`, `move_roots`.
* **MapView**: `attach_pool()`, `is_locked_by_parent(d)` (token drags refuse it), visibility inheritance only for children
  with "visible".
* **`MapLinkDrop`** (D15): `plan(view, kind, d, pos, exclude) -> {action keep | detach | ride | attach, parent, target}`,
  `target_at`, `on_parent`, `frame_of`, `entry_of`, `plan_text`, `draw(ci, view, plan, px)`.
  Performance package 4: a search leaves out the objects that do not name the wanted fixed layer in their own `frame`
  field before asking for their layer (`quick_skip`; an object stands on mount / character / attachment / note only
  through that field) — the lookup of the sub-layer of each of 4 000 objects was the whole cost. No spatial index: the
  answers come from the same loop in the same order. `MapLinkDrop.whole_map = true` is the old search, kept as the
  reference of `tests/link_search_test.gd` (28 000 questions over grids, after insert / move / delete / undo, hidden
  and locked layers, levels). Should a rule ever ask for a sub-layer's fixed layer, `quick_skip` answers false there.
  Performance package 2: for the live feedback of a drag collect `parents_for(view, kind, d)` ONCE when the drag begins
  and pass it as the last argument `among` of `plan` / `target_at` (0.02 ms instead of 6 ms per step on a map with
  4 000 objects; same answers, `tests/drag_follow_test.gd` part E). A drop asks `parents_for` anew, once per fixed layer
  of the dragged items (the whole map as it is at the drop, not the list of the drag), and hands it to `plan` for each
  item — 34 figures put down together cost about 7 ms instead of a quarter of a second. Play's drop (`after_token_drop`)
  still calls `plan` without it.
* **`MapClipboard`**: `put(entries, source, cell_px)`, `has_items()`, `entries(kinds)`, `anchor`, `place(list, at,
  target_cell)`, `renew_ids`, `os_image()`, `image_to_object(img, center, cell_px)`, `source()`, `cell_px()`, `clear()`.
* **Outliner**: item nodes may carry `squad` (label suffix + flag button → `source.toggle(node, "squad")`).
* Tests: `tests/linking_test.gd`, shots `tests/linking_shot.gd`.
* **linking-fix** (docs/reports/wave10-linking-fix.md): `world_pose` scales / mirrors the OFFSET of every link with an
  `attach_ref` (riders stay on the saddle); "scale" / "flip" decide only the child's own size / mirroring (legacy links
  unchanged). `MapLinkDrop.plan` reports refusals: action `"refused"` (or `"detach"` + `refused`) with
  `refused = {kind, id, link, error}`; `plan_entry(plan)`, `text_color(plan)`, dashed warning outline. `MapView.
  layer_gm_parts(kind, d) -> {sub, band}` (GM-only sub-layer / fixed layer hidden for the scene). `MapClipboard.put(…,
  origin)`, `origin()`, `mark_gm(entry, parts)` (copy side: `clip_gm` / `clip_band_gm`), `apply_gm(kind, item, lost_layer,
  lost_band)` (paste side: `gm_only` / token `hidden`), `save_png_async(img, done(path))` (MapTasks worker). Tests
  `tests/linkingfix_test.gd`, TV pixel test `tests/linkingfix_pixel_shot.gd`, shots `tests/linkingfix_shot.gd`.

## 43. Wave 11 (fitcore): map alignment model + maths (step 1 of the "Align map …" tool)
* **Record** (owner = the library PICTURE item, `item.meta.align`, `MapFit`): `{version 1, grid_type square | hex_h | hex_v |
  iso, offset_x, offset_y, scale_x, scale_y, aspect_lock, source user | import, updated}`.
  * `offset_x/y` = ORIGINAL picture px (meta.w × meta.h space) of the lattice ANCHOR = the point that lands on a map grid's
    `offset` (square: a line crossing; iso: a diamond vertex; hex: the hex lattice anchor, hex (0, 0)'s centre lies
    `MapProps.hex_center0(type)` cells from it). Stored canonical (`MapFit.canonical_offset`: one period, the half-shifted
    hex / iso generator folded in), so equal lattices have equal offsets.
  * `scale_x/y` = the picture's scale along ITS x / y axis on a reference grid of `MapFit.REF_PX` = 100 map px per cell,
    i.e. picture px per cell = 100 / scale (`MapFit.ppc(rec)`). On a map of G px per cell the factor is G / ppc per axis
    (`factor_for(rec, G, quarter)`). Cell = MapGeo cell units: square side, hex centre distance, iso diamond WIDTH (a
    true-isometric picture has scale_y ≈ 0.866 · scale_x; the map's iso lattice stays 2:1).
  * A MISSING record = legacy: `MapFit.record(item)` derives one from meta.grid_px / grid_origin / grid_type / the detector's
    hex note (`state` = the grid_status state; never stored by reading). `store(item, rec)` / `save(item_id, rec)` (library
    write, NO undo) keep `meta.grid_px` (= ppc.x), `grid_origin`, `grid_source` ("user", import: "file") and `grid_type`
    in sync, drop the detector's unsure markers and put an explicit size mode of a map picture back to "auto". The grid
    detection never touches an aligned picture (`Library._wants_grid_detection`, `apply_grid_detection`); detection now
    writes a reliable `meta.grid_type` (hex note / confident square). `LibDetail.set_user_grid(it, px)` rescales a record
    (aspect + offset kept) or drops it (0).
* **Maths** (`MapFit`, static): `make(type, ppc: Vector2, offset: Vector2, aspect_lock, source)`, `normalized(rec)`,
  `with_values(rec, ppc, offset)`, `ppc / aspect / offset / type_of(rec)`, `node0(type)`, `canonical_offset(o, ppc, type)`,
  `offset_distance(a, b, ppc, type)`, `axis_k(type, quarter)` (iso at 90° / 270°: (½, 2)), `scene_type_for(type, quarter)`
  (hex rows ↔ columns at odd quarter turns), `factor_for`, `record_node(rec, local)`; on map_image dictionaries:
  `xform(img, natural)` (= the MapImage node transform, flips included), `set_factor(img, f)` (scale = f.x, stretch = [1,
  f.y / f.x]), `scale_about(img, natural, pivot_local, f)`, `place(img, natural, rec, grid, near_map = INF)`,
  `record_from_image(img, natural, grid, base)`, `supported / why_not(grid, rec, img)` (`WHY_*` English constants),
  `wrap_doc(doc, item, img, {visible})` — used by `Play.map_doc_for`, `CampaignOps.create_map_from_asset`,
  `LibraryView._map_from_image`, `EdMapPanel.set_background` (empty map; a non-empty map / a replaced background is put on
  the lattice with `place`). A picture WITHOUT a stored record keeps every path's legacy behaviour.
* **Per-axis map pictures**: instance keys `ppc_y` / `asset_ppc_y` are OPTIONAL (missing = uniform; never Model defaults).
  `MapProps.image_ppc_y(img, item)`; `MapProps.fit(doc, img, natural, mode, ppc, ppc_y = 0)` keeps the per-axis cells for
  "grid" / "image" (stretch [1, ppc / ppc_y]; flips included in the snap); `LibDefaults.follow_image(d, grid = {})` per
  axis, an aligned picture scaled about its record node nearest the middle and re-snapped onto `grid` (MapView / the level
  ghost pass it); `LibDefaults.aspect_for(item)`, `auto_ppc` reads the record first. `EdOps.image_center` /
  `set_image_center` are stretch-aware. Objects and scene items stay uniform (M12).
  * fitcore-fix: `MapProps.fit` ("image" / "grid") fits a lattice NODE (anchor + `MapFit.node0(picture type)` · ppc, the
    picture type = `scene_type_for(map type, quarter)`), not the hex anchor — hex pictures stay on the lattice at 90° /
    180° / 270° and mirrored ("image": `MapGeo.lattice_node`; "grid": offset = node − node0(map type) · px).
  * fitcore-fix: optional instance key `asset_align_o` = [x, y] the record offset an asset-following picture follows
    (`LibDefaults.stamp_align(d, item)`, written at Maps-layer placement, by follow_image and by Replace image). An
    OFFSET-only record change re-snaps such a picture onto the lattice (`follow_image`); a MISSING stamp = legacy (old maps
    open unchanged; offset-only changes are not followed for them until the next size follow stamps them).
  * fitcore-fix: `LibReplace.apply_image` carries the shown y / x cell ratio of an asset-following picture over to the
    NEW asset's aspect (stretch y; footprint mode keeps the longer side of the shown footprint), drops a stale `ppc_y`
    with `ppc = 0` and stamps the new record offset. Play's `MAP_OVER_KEYS.image` gains `stretch`, `asset_ppc_y`,
    `asset_align_o` (Replace image in Play carries them as scene overrides; the map file is never written).
* **Iso grid** (`grid.type = "iso"`): `MapGeo.ISO_H`, `iso_ab(pos, grid)`, `iso_from_ab(ab, grid)`, `cell_of` / `cell_center`
  (diamond (i, j) = a ∈ [i, i+1), b ∈ [j, j+1)), `measure` counts diamond steps; `MapGeo.lattice_node(pos, grid)` (square
  crossing / iso vertex / hex centre) and `cell_polygon(cell, grid)` for every type; `MapProps.grid_period("iso")` = (w,
  w/2); `MapProps.item_grid_type(item)`, `item_hex_type` reads an explicit type first; `MapGrid` shader type 3 (unknown
  types draw squares, `MapGrid.type_index`). Snapping / arrows / tokens / doors on iso are step 6.
* **Tool layer + helper grid** (`MapView`): `LAYER_TOOL` (8), `GM_VIEW_MASK` (the GM view: 1|2|8|16), `LOUPE_MASK` (1|2);
  `tool_overlay` (child of `overlay` on LAYER_TOOL: never on the TV, never in a loupe viewport). `set_grid_helper(on, {in_loupe,
  color, width_px, grid, cover})`, `is_grid_helper_on()`, `get_grid_helper()`, `refresh_grid_helper(cover)`: a forced-visible,
  unshaded, hairline (screen px, `MapGrid.setup_helper`) GM-only grid over the map AND every picture past its edge; while it
  is on the map grid stays on the TV (players-only layer) and is not drawn twice for the GM. `set_player_preview` /
  `is_player_preview` use the new masks.
* **Play grid override** (`MapView`): `set_grid_override({visible?, tv_visible?})`, `get_grid_override()`, `effective_grid()`,
  `get_grid_node()` — the drawing only; doc.grid, alignments and snapping are untouched (step 5 stores it per scene and
  gives the TV-level view the same override).
* Tests: `tests/fitcore_test.gd`, windowed `tests/fitcore_pixel_shot.gd`.

## 44. Wave 11 (fitsession): the 3-step "Align map …" session, loupe, step bar, host glue (step 2)

Host-independent pieces the editor, Play and the library dialog (steps 3–5) build on. All of it is GM-only.
* **`MapFitSession`** (`map/map_fit_session.gd`, RefCounted, MapAlignGesture shape). Pose = a map_image dictionary
  (pos = top-left, scale, stretch, rotation, flips), `natural` = unscaled picture px (= original px, so the record is in
  meta.w × meta.h space). `begin(target, pose, natural, grid, {uniform_only, uniform_reason, natural_is_picture,
  view_rect, px, loupe_zoom, apply_pose})`; `step` OFFSET → SIZE → REFINE; `next / back / go_to / step_back / done /
  cancel`; `result() -> {pose, record, aspect_lock, changed}` (record = `MapFit.make(type, ppc, anchor …)` relative to
  the scene grid, anchored at the crosshair node; {} for a free angle or a non-picture). Input: `input(e, map_pos)`
  (left button, motion, pinch in SIZE, ⌥+wheel = loupe zoom, keys) or `press / motion / release(p, mods, double)`,
  `magnify(factor, mods)`, `nudge(dir, big)`, `key(e)`. mods = {cmd, shift, alt} read from the EVENT (`mods_of`).
  * OFFSET: crosshair = lattice node nearest the visible centre of the picture; drag moves the picture (gain 1, ⌘ 0.2;
    toggling ⌘ mid-drag re-anchors — no jump); double-click moves the crosshair to another node.
  * SIZE: scene cell at the crosshair highlighted (square: right/below the crossing, iso: the diamond below its top
    vertex, hex: the hex around the centre); radial drag = uniform about `anchor_local` (lever ≥ ½ cell), aspect lock
    off = per map axis (swapped to picture axes at 90° / 270°); pinch scales; arrows grow / shrink by 1 screen px.
    Quick fit **Two crossings** (`set_two_mode`, `two_cols/rows/free`, static `solve_two`): the wave-10 MapAlign
    similarity moved here and generalised to iso (cols × rows = diamond widths × heights); hex refused
    (`WHY_TWO_HEX`); free rotation keeps the exact angle (then Refine and the record are unavailable — WHY_ROTATED).
  * REFINE: handle = the scene lattice node nearest the pointer, ≥ `MIN_HANDLE_CELLS` (2) from the anchor; a drag PULLS
    the picture point under it (the loupe stays on the handle) and scales X / Y separately in the picture's axes
    (aspect_lock → false); `refine_pair(local, map)` does the same for scripts. Disabled for `uniform_only` targets
    (objects / scene items, M12) with `WHY_UNIFORM`. `object_pose / apply_object_pose` convert a centre-positioned
    uniform object.
  * History: every gesture (drags, coalesced nudges / pinches, quick fits, step changes) is one entry; ⌘Z = `step_back`
    (at a step's start = the previous step), Back = drop the step's changes, Esc = cancel (in Two crossings: leave it;
    during a drag: the drag), Enter = next / done. The HOST makes the one undo step of the whole session.
  * `draw(ci, px_logical, color)` — crosshair / cell / handle / two-crossing marks for the TOOL layer.
* **`MapLoupe`** (`map/map_loupe.gd`, Control): SubViewport on `view.get_map_world()` with `MapView.LOUPE_MASK` (no
  tool layer), own MapCamera at view zoom × k (2 / 3 / 4; setting `map_fit_loupe_zoom`, default 3:
  `remembered_zoom / remember_zoom / clamp_zoom`), round clip + ring (shader), crisp crosshair + "k×" pill; renders
  only while shown (`UPDATE_DISABLED` hidden, fades). `static place(anchor, size, host_rect, gap)`: right / above,
  flipped left / below at the edges, clamped. No touch placement (M9).
* **`MapFitBar`** (`map/map_fit_bar.gd`, PanelContainer, signals only): chips "1 Offset · 2 Size · 3 Refine", Back /
  Next / Done / Cancel, hint, grid type (Squares / Hex rows / Hex columns / Isometric; editable only if the host gives
  `on_grid_type`), Aspect lock (SIZE), Loupe 2× 3× 4×, Show grid, Two crossings (+ animated row: cells × cells, Free
  rotation), host check boxes `set_options([{id, label, value, tooltip}])` → `option_toggled`. `sync(session)`,
  `fit_width(w)`, `show_bar(on)` / `fade_out_and_free()`. Rows wrap: fits the minimum window in EN / DE.
* **`MapFitHost`** (`map/map_fit_host.gd`): `MapFitHost.open(view, session, ui_parent, opts)` wires everything to a
  MapView — gizmo on `view.tool_overlay`, helper grid (`set_grid_helper`, pink hairline, covers the picture), loupe
  beside its focus (kept below the bar), bar at the top; INPUT FIRST through `view.gui_input` (the signal runs before
  MapView's own handling; accepted events never reach the host's tools); `handle_key(e)` for hosts whose keys arrive
  elsewhere. opts: `apply_pose` (default: writes the view's map image `target.id` in place), `options`, `on_option`,
  `on_grid_type`, `grid_type_reason`, `show_grid_type`, `color`, `helper_color`, `embedded` (no Back / Next / Done / Cancel
  in the bar: the window around it drives the session), `extra` (a control added to the bar). Signal `finished(ok, result)`;
  `stop()` removes every GM part.
* Tests: `tests/fitsession_test.gd` (291 checks), windowed TV pixel test `tests/fitsession_pixel_shot.gd`, screenshot
  driver `tests/fitsession_shot.gd`, test host `tests/fitsession_host.gd` (generated square / hex / iso sample pictures).
* **Review fixes (fitsession-fix, `tests/fitsessionfix_test.gd`):**
  * `set_grid(grid)` (a grid-type change) starts again at OFFSET: crosshair on the nearest node of the new grid, pivot =
    the picture point under it (a SIZE / REFINE pivot of the old lattice is no node of the new one). The same grid again
    is no change. It is one history entry; when ⌘Z / Back restore an older grid the session emits
    **`grid_restored(grid)`** — `MapFitHost` then calls `opts.on_grid_type(old type)` (a `set_grid` call from inside that
    handler only adopts the grid) and the chooser follows `session.scene_type()` on every change. Hosts that call
    `set_grid` themselves must listen to `grid_restored`. The chooser's tooltip outside OFFSET says the change starts
    again at step 1.
  * Esc during a drag restores the PRESS state (pose and aspect lock), also after a ⌘ toggle re-anchored the drag, and
    drops the drag's history entry.
  * Nudge / pinch merging ends at every other history entry (step changes, quick fits, crosshair moves, aspect lock /
    Two crossings toggles); a pinch more than `PINCH_GAP_MS` (350 ms) after the last one is a new entry.
  * ⌘⇧Z / ⌘Y are consumed and ignored inside a session (no redo mid-session; the session stays ONE undo step).
  * Space + left drag is left to MapView (it pans), unless a session drag is already running.
  * A changed pose is `fit: "free"` (live preview and `result().pose`); Cancel / an unchanged session keep the original
    fit; a pose without a `fit` key (objects) gets none.
  * Refine hint per grid type (crossing / hex centre / diamond corner). Bar: host options are direct children of row 3
    (centred like "Show grid"); the bar's check boxes draw a visible unchecked box (`MapFitBar.box_icon`, bar only).

## 45. Wave 11 (KEY iso): the isometric grid complete for play (step 6)

Grid type `"iso"` = a 2:1 diamond lattice (`MapGeo.ISO_H` = ½; cell px `grid.px` = the diamond WIDTH; `grid.offset` = a
diamond vertex; diamond (i, j) = lattice coordinates a ∈ [i, i+1), b ∈ [j, j+1), `MapGeo.iso_ab` / `iso_from_ab`).

**The iso metric (one place: the GROUND plane).** An iso map shows a square floor in projection. `MapGeo.to_ground(p,
grid)` / `from_ground(g, grid)` map between map px and that floor (a square grid of `grid.px` px per cell, node (0, 0) at
`grid.offset`; ground x = a · px, ground y = b · px). For every other grid type both are the IDENTITY, so square / hex
maths never change. Definitions:
* one cell = one diamond; its edge is one cell side on the floor, its width (`grid.px`) is the cell SIZE (cell size
  field, token art width, TV 1:1);
* rulers (`measure` / `measure_path`) count diamond steps along the lattice with the square rules — 5e Chebyshev (default),
  5-10-5, Manhattan; "Straight line" (`euclidean`) = `ground_dist / px` (one diamond width across = √2 cells);
* areas are drawn on the floor: `ground_circle(center, radius_px, grid)` (a 2:1 ellipse), Play / editor templates
  (circle, cone, cube / line) are built in ground px and projected back (`from_ground_poly`), save targets use ground
  distances; `Play.reveal_cells(pos, n)` ("Reveal here (3 cells)", the phones' fog circle) reveals a floor circle;
* snapping: `snap_point` = the square rules on the ground (full = diamond vertices, half = + edge midpoints and centres,
  quarter = quarter diamonds); `snap_center(pos, grid, size)` = odd sizes in diamond centres, even sizes on vertices,
  sizes < 1 in quarter-diamond centres; the footprint is the N × N diamond block (`footprint_cells`, `footprint_polygon`;
  Play outlines it while a token is dragged on iso maps — the round token art does not show it);
* arrow keys (`step_cell`, D17): the diamonds whose centres share a screen row are a row — ← / → = the next diamond in the
  row (one width), ↑ / ↓ = the EDGE neighbour in the row above / below, alternating left / right by row parity so presses
  run straight; a diagonal dir = the edge neighbour in that direction. Every press is one 5e cell; every diamond is
  reachable;
* editor: rectangle / ellipse ROOMS are drawn on the floor (`tool_room.room_outline`: a rectangle follows the lattice);
  grid tool info "N diamonds wide × M high" and an iso note; the map's grid offset is wrapped with the type's period
  (`MapProps.wrap_offset`, also fixes hex maps on resize / "move picture to the corner").

**Not on iso (with the reason shown):** doors are NOT snapped (`MapGeo.WHY_ISO_DOORS`; `snap_door` / `EdDoors.snap` leave
the ends, the door tool shows the reason in its options + hint, "Align to grid" of a door is disabled with the reason;
the door's length label is in floor cells). Iso grids are never DETECTED automatically (`LibGridDetect` knows
square / hex): choose "Isometric" and align (the new-map panel and the grid tool say so).

**Radii are floor radii (iso-fix).** `MapGeo.ground_basis(grid)` = the linear part of `from_ground` (identity off iso; on
iso a → (½, ¼), b → (−½, ¼)). Every radius given in cells is a GROUND radius, on iso the floor circle = a 2:1 ellipse with
half axes r·√½ and r·√½·½ (helpers `basis_circle`, `basis_sector` (cones: the screen direction taken on the floor),
`basis_reach`, `ground_angle`, `ground_capsule`):
* vision: `MapVision.set_ground(basis)` (MapView sets it) clips range, darkvision, the token's own circle and every light
  area to the floor ellipse / cone;
* lights: `MapLight.set_ground(basis)` — the PointLight2D's GLOBAL basis becomes basis · rotation · |parent scale|, so the
  rendered light (circle or cone texture) is the floor shape under any parent rotation / flip (it follows transform
  changes); the radius gizmos (MapView, editor light tool) are drawn as the same ellipse;
* sounds: `MapSound.ground` → `gain_for(…, basis)` uses floor distances; the radius ring is the ellipse;
* the fog brush (`MapView.fog_brush`, Play + editor) dabs a floor capsule, its pointer ring is the ellipse.
`MapView.update_grid()` re-applies the basis when the type switches to / from iso. Square / hex: the identity, nothing
changes (tested).

**Vertex positions (iso-fix).** `cell_of` treats a coordinate within `LINE_EPS` (0.0005 cells) of a grid line as ON the
line (the cell after it, like an exact value): float noise of snapped vertex positions (even-sized tokens) no longer
flips the cell — iso ↓ / ↑ steps keep their row parity (no sideways drift) and vertex-to-vertex measures are exact (iso
and square).

**Editor boxes on iso (iso-fix).** The rectangle / ellipse shapes of the floor, building, roof and water tools follow the
lattice like the room tool (`EdShapeTool.iso_box / box_outline`): drawn on the floor and stored as POLYGON items (a roof
becomes a flat roof — gable / hip need a screen rectangle; the roof tool says so; "Roof over the selection" is the floor
box around the selected outlines). Door openings on iso: a click door of N cells is N FLOOR cells along the wall
(`EdDoors.opening_on_wall`, `cells` is a floor length); the door tool's "Snap to the grid" and Whole / Half cells are
disabled with the reason.

**Elsewhere:** `LibMapThumb` draws the iso lattice (both diagonal families; hex is still not drawn in thumbnails);
`PlayTvScale.for_map` adds `iso`, the text says "1 cell (diamond width) = … mm" — the chain is unchanged (diamond width
= cell_mm on the glass); the phones' map snapshot carries `iso` and the fog-circle preview is the floor ellipse.
Tests: `tests/iso_test.gd`, shots / pixel checks `tests/iso_shot.gd`.

## 46. Wave 12 (KEY overlay): a scene builds on a map FILE — `MapOverlay` (map/map_overlay.gd)

User decisions N1 (overlay part), N2, N3. A scene picks a map file and changes it only for itself; the map file is
never written by the scene (hash-tested in tests/sceneedit_test.gd). One map file serves several scenes ("camp before
the raid", "camp after the raid").

**Storage** `<scene_dir>/map_overlay.json` (not a runtime file: "Reset scene" keeps it, duplicating a scene copies it):

| Key | Meaning |
|---|---|
| `version` | 1 |
| `base_id`, `base_sig` | the map file's library id and its MD5 at the last overlay save (information) |
| `levels.<lid>` | `add {key: [items]}`, `change {key: {id: {field: value \| null}}}` (null = key removed), `remove {key: [ids]}`, `order {key: [ids]}` (only when the scene's order differs from map order + own items) — key = any per-level array (walls, lights, objects, images, tokens, regions, drawings, notes, paths, shapes, waters, roofs, labels, traces, stairs, map_sounds, layers, groups) |
| `sections.<lid>` | field patches of the level's `grid`, `environment`, `terrain`, `cave` and of the level entry (`level`: name, elevation, outdoor …) |
| `shared` | field patches of document-wide dictionaries (`fog` settings, `frames`) |
| `rasters` | `{"terrain:<lid>" \| "cave:<lid>": "<file in the scene folder>"}` — the scene's own painted masks (`map_terrain[.<lid>].png`), resolved relative to the scene folder (a duplicated scene uses its own copy); a missing file = the map's mask |
| `prep_fog` | `"prep_fog.png"` when the scene has its own initial fog (`prep_fog[.<lid>].png`, MapLevels.level_file) |

A MISSING file = the scene shows the map file unchanged (every scene before wave 12). An overlay that changes nothing is
not written (an old file is removed). Never recorded (N3): `size`, the level list / order, `active_level`, `name`,
`version`.

**API** (static, pure; only `normalize` asks the Library for a wrapped picture's grid like MapView.set_map does):

```gdscript
MapOverlay.normalize(doc) -> Dictionary                 # in place: Model.fill, MapProps.migrate, MapLevels.migrate, wrapped grid
MapOverlay.stamp_ids(doc) -> int                        # id-less items get ids (the caller saves the map file ONCE)
MapOverlay.compose(base_raw, scene_dir, map_id) -> {doc, base, overlay, orphans, dir}   # what a scene shows (scene editor, Play) — ALWAYS pass map_id (overlay-fix)
MapOverlay.overlay_dir(scene_dir, map_id) -> String     # folder of map_id's overlay + rasters + prep fog ("" = none)
MapOverlay.park(scene_dir, map_id) -> {parked, restored} # another map's overlay → map_overlays/<its id>/, map_id's back
MapOverlay.base_of(scene_dir) / park_dir(scene_dir, map_id) / is_overlay_file(name)
MapOverlay.apply(base, ov, {scene_dir}) -> Dictionary   # NEW doc; base untouched; links repaired
MapOverlay.diff(base, edited, {scene_dir, base_id, base_sig, prep_fog}) -> Dictionary
MapOverlay.orphans(base, ov) -> Array[Dictionary]       # [{level, key, kind, id, what: "change" | "level"}]
MapOverlay.origin(index, level, key, item) -> String    # "map" | "scene" | "changed"; index = MapOverlay.index(base)
MapOverlay.removed(base, edited) -> Array[Dictionary]   # [{level, key, kind, id, item, index}]
MapOverlay.restore_index(base_arr, cur_arr, id) -> int  # where a removed map item goes back
MapOverlay.load_file(scene_dir) / save_file(scene_dir, ov) / path(scene_dir) / is_empty(ov) / counts(ov) / same(a, b)
MapOverlay.repair_links(level_data) -> int              # cut links to gone items + rings, sub-layer fallback, missing groups
MapOverlay.kind_of(key) / key_of(kind) / dict_patch(b, e) / same_content(a, b) / file_sig(path)
```

**Rules (N2).** `apply(base, diff(base, edited)) == edited` on every level (the active level does not matter: switching
it is no change). A map item the scene did not touch follows the map file; a field the scene changed wins over a later
map change; new map items appear in the scene (an order hint keeps the scene's order, new map items keep their slot).
Changes of map items / levels the map file no longer has are dropped — `orphans()` lists them; the editor shows them
ONCE in its banner and rewrites the overlay without them. Removing an item that is gone anyway is not listed. After
applying, `repair_links` detaches scene items whose parent is gone (and cuts rings, `MapAttach.sanitize`), moves items of
a missing sub-layer to their kind's default (`MapLayers.layer_for_kind`) and clears missing group references.

**Switched map (overlay-fix).** An overlay is only ever applied to the map file it was made for (`base_id`). When a
scene's map is switched, `compose(…, map_id)` ignores the other map's overlay; the scene editor (and whoever
writes an overlay) first calls `park(scene_dir, map_id)`: the old map's `map_overlay.json`, its `map_terrain*/map_cave*`
rasters and `prep_fog*` files move to `map_overlays/<old map id>/` (the same names, so rasters resolve there) and a
parked overlay of `map_id` comes back. Play's own files (`state.json`, `fog*.png`) never move. Play's prep fog seeding
must read from `compose(...).dir` / `overlay_dir` (not blindly from the scene folder). A legacy overlay without
`base_id` is trusted.

**Id stability.** Old maps may hold items without an id (pictures before wave 7: `MapProps.migrate` fills image keys
but not the id; map sounds got a NEW random id on every load). `stamp_ids` gives them ids once; the scene editor
saves the map file then (its only map file write) with a toast. (SceneMigration also writes map files once per
workspace, with a backup: it moves their tokens / free areas into the scenes, scene_editor/README.)

Tests: tests/overlay_test.gd (pure), tests/sceneedit_test.gd (scene overlay saving). Editor side: editor/README "Wave 12" (history: the
map editor's old scene mode) and scene_editor/README (the scene editor that replaced it).

## 47. Prepare map: zones and walls on a library picture

The window is in library/ (README "Prepare map"); the data and the maths are here, static and headless-safe.

* **`MapPrep`** (`map_prep.gd`) — what is stored on a picture: the record `docs/<id>.json` and the zone mask
  `docs/<id>.zones.png` (RGB8, R = kind, G = 255 where unsure, long side ≤ 1024), counts in `meta.prep`, `meta.prepared = 1`.
  Points are ORIGINAL picture px. Kinds: Not set, Outside, Interior, Rock, Covered, Breakthrough (`KINDS`).
  * `save(id, record, mask, align_rec, ground)` writes once, with one `item_changed`; `clear(id)`; `load_record` / `load_mask`.
  * `add_to(doc, item, img)` puts the walls into a map made from the picture. Call it AFTER the picture has its final
    pose, once, in every place that builds a map from a picture. Not in `MapFit.wrap_doc` (returns early without a
    record) and not in `MapView.set_map` (finished maps would get them again).
  * Wall ids come from the record and never change: door states are saved by wall id.
  * A wall made here carries `"prep": "<picture id>:<fingerprint>"`. While it fits, nobody edited the wall and a later
    revision may replace it.
  * The map picture remembers in `prep_seen` which record walls it already got (`mark_seen` / `seen`), so a wall deleted in the
    map is not offered again. Whoever adds walls with `build_walls` calls `mark_seen`.
  * A changed generated wall keeps in `from` the borders it was made from; `regenerate` makes no second wall there.
  * `damaged(id)` = "" | "walls" | "zones" | "all"; a readable half stays usable, an unreadable file is set aside as
    `.corrupt-…` before the next save. `has_files(item)`: any prepared data, also on pictures that are no map (copy, delete).
  * Drafts (`save_draft` / `load_draft` / `drop_draft`) are in `library/prep_drafts/`; nothing else reads them.
  * Zones and passages are only stored: maps get the walls, a passage is the gap in them.
* **`ZoneOps`** (`zone_ops.gd`) — mask maths in TEXELS: paint, areas, wand, `walls_from_zones`, `regenerate` (keeps
  hand-made walls and all openings).
* **`ZoneMaskLayer`** (`zone_mask_layer.gd`) — draws the mask (tint, borders, hatching where unsure, selection).
  `set_tints(colors)`: other colours than the zones' (index = number in the mask, up to 127).
  Put it in with `MapView.add_below_gizmos(node)`: under walls and door badges. `on_map(color)`: a design colour readable on maps.
* **`ZoneSuggest`** (`zone_suggest.gd`, with `ZoneSeg` and `ZoneKinds`) — the suggestion: `run(img)` on a worker, `to_mask()`.
  No network. It gives "none" when it finds nothing usable, and never suggests Breakthrough.
* Tests: `tests/map_prep_test.gd`, `tests/zone_ops_test.gd`, `tests/zone_suggest_test.gd`; screenshots
  `tests/zone_mask_shot.gd`.

## 48. Grounds: what figures walk on, and how it sounds

* **`GroundKinds`** (`ground_kinds.gd`) — the grounds: 12 built-in keys + own ones per workspace (`library/grounds.json`):
  `all`, `get_ground`, `create`, `change`, `remove`, `reset`; `rev` goes up with every change. Step sounds: files in
  `assets/sounds/steps/<key>/` (see `assets/sounds/README.md`) and Library sounds; `sounds_of(key)` gives refs for
  `load_sound(ref, cb)`. `texture_ground(item)` → `{key, guess}` for Library textures (`meta.ground`, else guessed from name,
  tags and own folder with `LibFolderSuggest`), `set_texture_ground`, `of_source({asset_id, builtin})`.
* **On a picture** (`MapPrep`): `load_ground(id)` = `{base, table, mask}`, saved with `save(…, ground)` (null = leave as it
  is, `{}` = none). Mask `docs/<id>.ground.png`: as the zone mask, so `ZoneOps` works on it; R = number in `table`
  (`GroundKinds.number_in(table, key)`, 1 … 127), 0 = `base`, G = 255 = only a guess, does not count. Independent of the
  zones: only grounds → `has_record()` and `has_ground()`, but not `has_prep()` (no badge, no filter).
* **`GroundMap`** (`ground_map.gd`) — `at(view, map_pos)` → key or "": topmost visible road / floor shape / water, object
  with a ground set by hand, cave floor, terrain, prepared picture; last `doc.environment.ground`. `weather_ground` = hook
  for snow cover. `picture_at(view, pos)` = the picture to prepare when nothing is known there. Masks and hand-set grounds are
  cached until the entry is saved: `MapPrep.forget(id)` (every `Library.save_item`) calls `GroundMap.forget(id)`.
* **Packages:** own grounds named by a map, a level, a texture or a prepared picture travel in the manifest (`grounds`:
  table rows with name, symbol, colour; no sounds); only those that are needed and do not exist yet are made (`GroundKinds.adopt`).
* **`PlaySteps`** (`play/play_steps.gd`) plays them while figures walk.
* **Where it is set:** the step "Ground" of "Prepare map", Library detail pane, "Grounds & footsteps" (library/README, "Ground"); ground of a
  map or level: map settings → Size & levels (`EdMapPanel.set_ground`, one undo step).
* Tests: `tests/ground_test.gd`, `tests/ground_ui_test.gd`.

## Comparing a scene with its map file fast — `MapOverlay.native_first` (performance package 5, December 2026)

`MapOverlay.diff()` and `origin()` compare every item of the shown document with the map file's item, field by field
(`dict_patch` / `same`). For a scene on a 4000-object map that was 50 ms per call, and the scene editor asks on every save
(`SeSceneState.current()`: 55 ms) and for every list of changed items (`changed_items()`: 44 ms).

* **The rule.** Two items that Godot's own `==` calls equal (deep, exact about the kind of every value: 1 is not 1.0, an
  array is not a packed array) are also the same for `same()` and give an empty `dict_patch()`. `tests/overlay_fast_test.gd`
  (A) holds that for random values and nesting. So `dict_patch()` and `origin()` ask `==` first and only compare field by
  field when it says "not equal". Almost every item of a scene is untouched, so almost every item ends there.
* **Nothing else changed.** Whatever `==` cannot decide (a figure added in this session has whole numbers where the file
  has decimals; lists that only differ in kind) falls through to the comparison that was there before. The result, and
  the bytes of the saved `map_overlay.json`, are the same (`tests/scene_save_paths_test.gd` compares the files of both
  ways after every save).
* **The reference stays.** `MapOverlay.native_first = false` switches the shortcut off: the plain comparison as before
  the package. Tests run long random sequences in both ways (edits, removals, groups, levels, undo back to "unchanged",
  redo) and compare `diff()`, `origin()` of every item, `removed()` and, through a real `SceneEditorView`, `current()`,
  `changed_items()`, `changed_states()` and `removed_items()`. Never set it to false in the app.
* **Measured** on the stress scene (20 calls each, three rounds, both ways in turns in one run): `current()` 54 to 57 ms
  → 8.2 to 8.9 ms, `MapOverlay.diff` 51 to 53 → 5.4 to 5.8 ms, `changed_items()` 43 to 46 → 3.8 to 4.1 ms, the scene
  editor's autosave on the main thread 55 → 10.5 ms. What is left of `current()`: the walk over all items (5.5 ms) and
  the MD5 of the map file (2.3 ms; not cached on purpose: it is how a map file changed outside is noticed).
* Driver: `tools/perf.sh res://tests/review_perf_save_load.gd 300 P5_PARTS=state`.
