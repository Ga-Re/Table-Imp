# weather – map weather

Rain, snow, mist, sun and storm on the map itself: wet outside, dry inside. Ported from the user's tech demo. The core knows no
map view, calendar or scene. Connected: map view (`map/map_weather.gd`) and Play (`play/play_weather.gd`). Operated in the dock
tab "Weather". API: head of each script.

| File | Job |
|---|---|
| `weather_kinds.gd` | kinds, presets, slider ranges, mapping from / to the calendar (static) |
| `weather_start.gd` | weather a scene begins with: `scene.json` "weather", checked and in words (static) |
| `weather_climate.gd`, `weather_clock.gd` | state and time: one clock per Play feeds all layers; save |
| `weather_mask.gd` | zones of "Prepare map" → open sky, openings, snow, heights, puddles (static, worker) |
| `weather_layer.gd` + `layer_*.gd`, `shaders/` | drawing, one per MapView |
| `weather_windows.gd` + `layer_rooms.gd` | sun and daylight through windows and open doors (static / its map in the layer) |
| `assets/textures/weather/clouds.png` | cloud texture (`tools/gen_weather_clouds.gd`; missing: an even grey) |
| `weather_audio.gd` | loops and thunder; files in `assets/sounds/weather` |

Lengths inside are weather px (60 per cell); positions in the API of the layer and the masks are level px, those of
`climate.sources`, `clock.strike_points` and `trigger()` weather px (level px / `layer.unit`).

## In the app

* **`MapWeather`** (`MapView.weather`, null until `set_weather_on(true)`; only Play does that): places the layer in the bands, follows map
  size, fog, light, culling. The GM's half draws on `MapView.LAYER_WEATHER` (16), so loupe, exports, editor and phones stay dry.
* **`PlayWeather`** (`Play.weather`): the only place that decides. One clock for all views, masks of every level on a worker, saving
  (`state.json` "weather"), prints, frames, economy. The head of the script has the rules.
* **Start of a scene** (`WeatherStart`): counts at the first start, after "Reset scene" and on another map; otherwise `state.json` goes on.
  Without the key: automatic as before. Set in the scene editor, tool "Weather": kind, values, mist at places (`mists`), shut openings (`closed`).
* **Triggers** call `change(kind, way, here)`: at once, slowly (20 s) or as a front; `here` false goes through the calendar.
* **Without a map** there is no layer: `WeatherKinds.screen_fx(kind, power)` gives the old screen effects of `Play.fx`.
* **Snow cover** leaves the picture readable: rock edges, trees, paths and buildings show through, open water stays free until it is
  frozen. `snow_depth` 0 … 1 (default 0.4); 1 = everything on the ground is covered. The last of it lies in patches, and prints look blue
  only in a closed cover.
* **Painted roofs** (covered, `masks.covered`) stay dry and bare, but take the tint, mist and blowing snow of the open sky like the ground beside them.
* **Puddles** lie on even ground only, off water, shores and tree tops. `layer.water()` = what is drawn: heat and sand take it away early.
* **Lamps** (`layer_lamps.gd`): brightness up to 4 times the full light is told apart, so lamps that overlap keep their colour on snow.
* **Name of the weather**: `WeatherKinds.shown_kind()` for map, calendar and header alike (a storm in the cold is a blizzard).
* **Prints** are made only by what the players see at that moment: not while the TV is frozen or covered.

* **Light in rooms**: a wall "window" or an open door with the sky on one side and shelter on the other lets light in. `MapWeather` looks for them
  after new masks and after `MapView` changed its walls or doors; the light moves with `clock.hour`, stops at walls that block light and at
  the edge of the shelter, and is dimmed by clouds. Windows facing away from the sun give plain daylight. `window_light` 0 … 1 (default 0.8).
  Rooms need zones; without them nothing is "inside".
* Clouds show only as shadows on the ground: `cloud_opacity` (panel "Visible clouds") is 0 unless the GM raises it. Saved as `clouds.seen`; the old
  `clouds.opacity` 0.1 was the automatic value and reads as 0.
* **Sound**: 25 % under a roof, silent on a level the weather does not reach; it changes within a second. Thunder after distance / 343 m/s.

## Dock tab "Weather" (`play/play_panel_weather.gd`, `PlayWeatherPanel`)

Everything goes through `Play.weather`, never directly to the clock or a layer.
* A kind = `follow_kind(kind)` (changes the calendar through `CampaignCalendar.set_kind`) or, with "Only this scene", `play_kind(kind)`.
* `decided`: false until the GM chooses a source; until then an existing scene keeps the old screen effect. `owns()` = map weather replaces it.
* `hour` is the clock time (by hand or from the calendar); `clock.hour` is the hour of the sun, derived from the calendar's sunrise and sunset.
  Brightness belongs to `PlaySky` alone; it reads `light_minute()` on levels that follow the time of day.
* Rules, two switches, off at first (`rule_on` / `set_rule` with "sight" or "ground", `rule_rows()`): the shorter sight is real
  (`MapView.sight_scale`), difficult ground is only a hint in the tab and in the text of the walk tool (`is_hard_way`).
* `PlayWeatherMarks` (`play/play_weather_marks.gd`, `PlayTools.marks`): openings and mists as pills on the GM's map while the tab is open.
  Click = open / close an opening, right click = its kind; drag = move a mist, click = its style or remove (`mists`, `change_mist`, `remove_mist`).
* `PlayWeatherPanel.device_rows()` = the settings of the device; Settings → Weather & sound shows the same values. Without a map the tab offers the old screen effects.
* `by_hand()` / `auto_all()`: the row "By hand: …". Calendar weather switched off: the tab says so and offers to switch it on.
* `slow_changed(true)` (5 s below 27 pictures a second, weather runs at 30): dot on the tab and a hint that offers economy; never switched by itself.
* Real mouse and pictures: `tests/play_weather_panel_shot.gd`.

## Cost

Extra ms per frame on an M5 for the GM window (2880 × 1700) and both windows (+ TV 6880 × 1782), while other programs were running:
median of 3 runs / best round. Target: 4 and 7.

| fog of war off | GM window | both |
|---|---|---|
| rain | 3.7 / 2.8 | 7.2 / 5.1 |
| snow | 2.8 / 2.0 | 8.2 / 6.6 |
| blizzard | 4.6 / 2.5 | 10.2 / 7.4 |
| blizzard on snow cover | 4.8 / 2.9 | 12.4 / 8.4 |

**In the real Play view** (`tests/play_weather_shot.gd`, `"s":"perf"`: fog of war, 10 torches, darkness 0.6, GM map 1178 × 1053, TV
2940 × 1782; whole picture, median of 4 rounds, noisy because other programs were running):

| GM map + TV | without weather | rain | snow | mist | blizzard | blizzard on snow |
|---|---|---|---|---|---|---|
| normal | 19.1 | 22.3 | 23.0 | 22.2 | 27.0 | 30.5 |
| economy | - | 13.9 | 13.4 | 12.4 | 14.2 | 14.4 |

Economy = the TV's map in 65 % of its width and height (`PlayWindow.set_render_scale`) and at most 20 pictures a second, only while
weather moves; coarser light and fewer particles alone did not help. Blizzards miss the target of 7 ms without it.

## Checks

`tests/weather_mask_test.gd`, `weather_windows_test.gd`, `weather_climate_test.gd`, `weather_layer_test.gd`; in Play `play_weather_test.gd`, `scene_weather_test.gd` (start weather, triggers, copies, packages) and, with pictures, `play_weather_shot.gd` and `play_weather_rooms_shot.gd` (openings, light in rooms, mist, sound, rules); pictures, pixel checks and times: `tests/weather_shot.gd`.
