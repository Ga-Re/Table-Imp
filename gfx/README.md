# gfx/ — graphics & performance settings

| File | What |
|---|---|
| `gfx_settings.gd` | `GfxSettings` (static, no autoload): every value of Settings → "Graphics & performance", the profiles, and the one place that pushes a value into the running app |
| `perf_meter.gd` | `PerfMeter` (pure): pictures a second and the time of one picture for something that is drawn only on change |
| `perf_overlay.gd` | `PerfOverlay` (Control): the performance display, a small box of numbers on a map view or on the player window |

The page itself is `_graphics()` in `app/views/settings_view.gd`; it is built from `GfxSettings.DEFS` and holds no value
of its own. German texts: `app/i18n_de.gd`. Tests: `tests/gfx_settings_test.gd` (model and page),
`tests/gfx_effects_test.gd` (what each value does); pictures of the page: `tests/gfx_settings_shot.gd`; measurements:
`tools/perf.sh res://tests/review_perf_quality.gd` (its header lists the parts).

## Views and values

Two views are set separately, a third block holds what cannot differ between them (one engine loop; in Play both
pictures show the same map world).

| Key | Choices | Start | Applied |
|---|---|---|---|
| `main.res` | 0 (automatic), 1, 0.75, 0.5 | 1 | `MapView.set_inner_scale()` on the editors' and Play's view (`MapInnerScale`, map/README.md) |
| `main.anim` | `full`, `half`, `off` | `full` | `off` = the three quick-bar keys; `half` = `App.ambient_slow` (15 instead of 30 pictures a second of decoration) |
| `main.moving` | 1 (off), 0.75, 0.5 | 1 | **withheld** (`WITHHELD`): measured, no gain; no row, reads 1 |
| `main.shadows` | 16, 8, 4 | 16 | `MapView.max_shadow_lights` + `refresh_culling()` on every adopted view |
| `main.meter` | switch | off | a `PerfOverlay` child `GfxMeter` on the editors' and Play's view |
| `tv.res` | as `main.res` | 0 | `Play.set_tv_render_choice()` (setting `play_render_scale`, per display) |
| `tv.anim` | `full`, `half` | `full` | `PlayWindow.picture.ambient_ms` (29 / 62 ms between two pictures of decoration) |
| `tv.moving` | 1 (off), 0.75, 0.5 | 1 | `PlayWindow.moving.share` (`PlayMotionScale`, play/README.md) |
| `tv.players_first` | switch | off | `MapView.players_shadows_first` on Play's live view |
| `tv.economy` | switch | off | `Play.weather.set_economy()` (setting `play_weather_economy`) |
| `tv.meter` | switch | off | `PlayWindow.set_meter()` |
| `app.fps` | 0 (as the screen), 60, 30 | 0 | `App.frame_cap` |
| `app.drag_sight` | switch | on | `MapView.live_drag_vision` |
| `app.drag_single` | `exact`, `smooth` | `exact` | `MapView.vision.ahead_from` 2 / 1; its row is shown only while `drag_sight` is on |

"main" is the GM's map in the map editor, the scene editor and Play; "tv" is the player display. `main.shadows`,
`main.anim = off` and the two `app.drag_*` values also reach the players' picture in Play, because both draw the same
nodes; the page says so and shows no second row.

## Rules

* **Storage.** One settings entry, `graphics = {main: {…}, tv: {…}, app: {…}}`. A missing entry is the start value, and
  the start values are what the code did before the page existed: nothing is migrated, and reading never writes.
  `tv.res`, `tv.economy` and "animations off" keep their old home and are read and written through their owner only
  (`Play`, `Play.weather`, the quick-bar keys `play_qb_anim` / `editor_qb_anim` / `scene_qb_anim`), so the display menu,
  the dock, the weather tab, the quick bars and the page always show the same.
* **Profiles are derived, never stored.** `profile(view)` is the first table of `TABLES` that equals the values in
  force, else `custom`. So a changed value, also one changed in the display menu or a quick bar, makes Custom by
  itself, and saved choices that match no profile read Custom. A quick bar with animations off (one or all) is Custom.
  No table lowers the resolution at rest below "Automatic". Untouched settings read "Maximum quality" for the main view
  (100 %, as before) and "Automatic" for the player display (as since performance package 1).
* **Reading.** `GfxSettings.value(view, id)` (or `flag` / `number` / `text`), always a value that may be stored.
  `anim_rate(view)` gives `full` / `half` also while animations are off. Listen to `GfxSettings.bus().changed` (no
  arguments: read again what you show); it also fires when an owner's key changed or another display was chosen.
* **Writing.** `set_value(view, id, v)` and `set_profile(view, p)` only. A profile is one write of `graphics` and one
  `changed`. Never write per frame: every write saves the settings file.
* **Applying.** `apply()` is the only place that pushes values into objects; it runs by itself whenever `graphics`
  is written. Owners hand over what they create:
  * `GfxSettings.adopt(view, role)` for a `MapView` that is the GM's map: `ROLE_EDITOR` (`MapEditorView`, also the scene
    editor), `ROLE_PLAY` (`Play._ensure_view`), `ROLE_LEVEL` (`PlayTvLevel.view`). Previews, dialogs and the asset
    editor are not handed over and keep the code's own values.
  * `GfxSettings.adopt_window(w)` for the player window, before it is shown (`Play._open_window`).
  * `GfxSettings.follow_animations(owner, key, is_on, set_on)` for the owner of a quick bar's Animation button.
    `is_on` and `set_on` must be plain methods of the owner (`PlayView.animations_on`, `MapEditorView.animations_on`),
    never a lambda: the list is static, and a lambda kept in a static aborted the process at its very end (exit code
    134 after every run that had built Play or an editor; the same rule as in `play/README.md`, "No Callable in a
    static var"). A lambda is refused with an error, and an entry goes when its owner leaves the tree.
  * `GfxSettings.start()` at app start (`app/main.gd`).
  A value is pushed only when it differs from what `GfxSettings` pushed last (meta `gfx_applied` on the view): a test or
  a measuring driver that sets `max_shadow_lights`, `ahead_from` … by hand keeps it until that very setting changes.
* **Resolution of the main view.** `Automatic` is the share of the window's pixels the panel under the main window
  really has (`PlayRenderScale.panel_ratio`, as for the player display): 1 on most screens, 0.5 on a normal screen
  beside a Retina screen on macOS. It is worked out again when the main window gets another size or density. The start
  value stays 100 %, so nothing changes for anybody who does not choose it. The display's own level view
  (`ROLE_LEVEL`) never gets the factor: it is drawn for the players alone.
* **Half rate.** The app has one rate. `main.anim = half` lets it idle at `HALF_FPS` (15) while only decoration runs
  that said it may (`App.set_continuous(…, slow_ok)`: flicker and water of a map; not weather, not a video), and only
  while no player display is open or that one is at half rate too. `tv.anim = half` paces the players' map picture
  alone (`HALF_MS`), whatever the app draws; a video in the picture keeps the usual pace. Input, a drag and every
  movement run at the full rate as before. Known cost, named in the row's sentence: while the app idles at 15, the
  engine waits up to 67 ms for its next turn, so the first picture of a movement comes up to 67 ms after the one
  before (33 ms at the full rate; measured, once per start of a movement). Removing it needs decoration that is
  paced by its own clock instead of the engine's frame limit (`MapView` steps its flicker in every turn): not built.
* **The display's rate has a row only while animations run** (`shown(TV, "anim")` reads `play_qb_anim`): the player
  display takes "animations on" from Play, so with them off there is nothing whose rate could change.
* **Frame rate limit.** `App.frame_cap` takes the place of "as the screen" in App's rules; decoration runs at the lower
  one of limit and ambient rate. A limit at or above the screen's own rate is not offered (`choices`).
* **Performance display.** `PerfOverlay` never processes, counts pictures where they are drawn anyway, changes its text
  at most twice a second and only while pictures come, and does not count the one picture its own new text needs once
  the app has gone quiet: with it on, a still app still draws nothing. It shows the rate WHILE pictures are drawn, the
  usual and the longest time of one, and "At rest" with the times of the last run when nothing is drawn. Pictures
  that come one by one (further apart than a fifth of a second, like the safety-net picture of the player display)
  measure nothing and leave it at rest: a text that followed every single picture would ask for pictures itself, and
  the two boxes kept each other drawing when that was tried (6 frames in 4 s of a still map instead of 0). The time of
  a picture is the gap between two pictures, the wait for the screen included; time on the graphics card alone is not
  available (`PerfMeter`). A gap is a time only while the app drew a frame in every turn of its main loop between the
  two pictures (`PerfMeter.frame(Engine.get_process_frames())`, told for every frame of the app): the single pictures
  that follow a movement 50 to 200 ms apart were booked as "longest 126 ms" after a pan whose longest frame took
  18.6 ms. A long frame is two turns in a row that are far apart, and is shown. Where the owner holds a picture back
  on purpose (`pace_usec`: the player display's decoration, 29 or 62 ms), a gap with frames of the app in between is a
  time only up to that pace plus one frame; the player window's odd picture while the GM pans his own map (80 to
  200 ms apart) is not. The line reads "At rest" unless a time was measured in the last quarter second, so single
  pictures never bring the rate of an earlier run back. On the player window also
  the players' map pictures among the window's, and the pixels of the map. Numbers and those few words only. On the
  player window it is a layer of the stage below pause screen, codes, blackout and calibration.
* **A new effect** goes into `_apply_view`, `_apply_window` or `_apply_app` and reads `value()`; the page needs no
  change. Its setter must do nothing when the value is unchanged (a change of an inner resolution costs a frame of
  about 34 ms). Whatever watches the map to change quality must not write settings and must not keep the app or the
  player display from resting.
* **A row that is not worth it** after measuring: add `"view.id"` to `WITHHELD`. The value then reads as its start
  value, has no row and drops out of the profiles; a profile that equals an earlier one is no longer listed.
* **A new value**: one entry in `DEFS` (and in every table of `TABLES` when it belongs to the profile), its sentence in
  `hint()`, the German texts in `app/i18n_de.gd`, then
  `LANG_KEYS_ONLY=1 tools/godot.sh -s res://tools/test.gd -- res://tools/build_languages.gd`.
* Not on the page, on purpose: the wait of a costly autosave (`MapEditorView.AUTOSAVE_CALM_SEC`: it acts only on maps
  whose save blocks, is bounded at 3 s, and "off" only brings a stutter back) and building views ahead (`ViewWarmup`:
  nothing a user can see or judge). Engine-room switches (`MapSightJobs`, `PlayPictureGate` times, `MapWalls.verify` …)
  stay code switches.
