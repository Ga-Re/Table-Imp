# calendar/ — campaign calendar, weather, time of day (wave 7, F6)

In-game date and time per campaign, configurable calendars, events/reminders, session stamps, a persistent weather
generator and the time-of-day light model, plus the TV weather overlay. Everything is plain GDScript, headless-safe.

## Files

| File | Class | What |
|---|---|---|
| `calendar_def.gd` | `CalendarDef` | Date math on a calendar definition (months, weekdays, leap rule, moons), templates, text formats |
| `calendar_weather.gd` | `CalendarWeather` | Climates × seasons, Markov weather as a pure function of (seed, 4-h step), temperature, mappings to TV effects / sound tags / light dimming |
| `campaign_calendar.gd` | `CampaignCalendar` | Per-campaign state (`campaigns/<cid>/calendar.json`), time API, events, session stamps, weather, light |
| `calendar_sun.gd` | `CalendarSun` | Sun model (wave 8): sunrise / sunset / twilight / sun altitude from latitude + solar declination (any month and year length, polar day / night, white nights) or a hand-made table per month; solar-noon offset, equation of time, axial tilt, solstice day |
| `calendar_bus.gd` | `CalendarBus` | Signals + cache (a Node under the root, found through Engine meta) |
| `calendar_play_link.gd` | `CalendarPlayLink` | Live weather sounds in Play on level / day ↔ night changes through PlaySky's public API (wave 8, calgap-fix; steps aside once play/ wires the live signals itself) |
| `weather_fx.gd` | `WeatherFx` | Full-rect TV overlay (one procedural shader): rain, snow, fog, cloud shadows, wind gusts, lightning |
| `calendar_widget.gd` | `CalendarWidget` | Compact top-bar control: weather + temperature, time + date, +10 min / +1 h, menu (rests, travel, +1 day, set date, new weather, open calendar) |
| `calendar_panel.gd` | `CalendarPanel` | Full calendar (month view, day details, weather & climate, calendar setup); `CalendarPanel.card(cid)` is the card on the campaign page; weeks longer than 21 days wrap over several grid rows (`CalendarPanel.row_columns(cols)`, headers wrap the same way, a hint says so) |
| `calendar_ui.gd` | `CalendarUi` | Date fields, dialogs (set date, travel, event), moon icons |

## Time

One integer: minutes since year 1, month 1, day 1, 00:00 (24 h × 60 min). `CalendarDef.split(def, t)` →
`{year, month, day, day_of_year, weekday, hour, minute}`; `CalendarDef.to_minute(def, y, m, d, h, min)`.

## Public API (other modules)

```gdscript
CampaignCalendar.bus() -> CalendarBus            # signals: changed(cid), time_advanced(cid, from, to, reason), reminder(cid, event),
    # wave 8 live re-evaluation (emitted after `changed`, only when the value of the CURRENT minute changed):
    #   weather_changed(cid, before: {state, enabled, intensity, label, icon}, now: {…})
    #   phase_changed(cid, before: "dawn"|"day"|"dusk"|"night", now)
    #   ambience_changed(cid, tags: Array)            # library sound tags that fit now (weather, day ↔ night)
# Reading never creates calendar.json (wave 8): displays get the real calendar or a VIRTUAL one (first spring day
# 08:00, weather seed from the campaign id = exactly what the file will contain once the first change writes it).
CampaignCalendar.peek_state(cid) -> Dictionary    # the real calendar (cached / on disk) or {} — never creates anything
CampaignCalendar.read_state(cid) -> Dictionary    # real or virtual state for reading; never written
CampaignCalendar.get_state(cid) -> Dictionary     # for CHANGING (call save() after mutating); writes the file on first use
CampaignCalendar.has_calendar(cid) -> bool        # a real calendar exists
CampaignCalendar.reload_from_disk()               # drop the cache. NOTE: `CampaignCalendar.reload()` called from other
                                                  # scripts resolves to GDScript.reload() of the class, not to the static func
CampaignCalendar.live_snapshot(cid) -> Dictionary # {weather: {state, enabled, intensity, label, icon}, phase, sounds}
CampaignCalendar.weather_reaches(map_doc) -> bool # weather heard/seen: no map, or ACTIVE level outdoor + time of day
CampaignCalendar.now(cid) -> int
CampaignCalendar.now_text(cid) -> String          # "Friday, 14 March 1000, 19:40" (localised format)
CampaignCalendar.stamp(cid) -> Dictionary         # {minute, text, date, time, day, day_text, weather, temp, phase}
CampaignCalendar.advance(cid, minutes, reason := "advance") -> Array   # passed reminder events
CampaignCalendar.short_rest(cid) / long_rest(cid) / travel(cid, minutes) -> Array
CampaignCalendar.set_now(cid, t, reason := "set", restart = null)
    # restart true = t is day 1 of the campaign, false = keep the start, null = move the start only while is_fresh()
CampaignCalendar.is_fresh(cid) -> bool            # now == start (nothing advanced yet)
CampaignCalendar.campaign_day(cid, t = null) -> int   # < 1 before the start — show campaign_day_text() in UIs
CampaignCalendar.campaign_day_text(cid, t = null) -> String   # "Day 3 of the campaign" / "Before the campaign"
CampaignCalendar.set_definition(cid, def, month_map = [], anchor = {})   # keeps Y/M/D/time of now, start, events, session stamps, weather overrides
    # month_map: per old month its new 1-based month, 0 = removed (its dates → day 1 of the next month / last day of the
    # previous one); [] = inferred from the names when months were only removed/added (infer_month_map), else by number.
    # removal_map(count, i) / insertion_map(count, i) / compose_month_maps(a, b, cur_n, new_n)
    # anchor = definition_anchor(cid): setup edit session; every call remaps from the anchor's dates while nothing else
    # changed the calendar (revision(cid)), so shrinking + restoring a month gives clamped dates back.
CampaignCalendar.remap_minute(old_def, new_def, t, month_map = []) -> int
CampaignCalendar.mark_session(cid, sid, "start"|"end", t = null)  # also automatic on session status running/done
CampaignCalendar.weather_state(cid, t = null) -> Dictionary
    # {state, intensity, temp, wind, step, season, climate, enabled, label, icon, temp_text, wind_text,
    #  fx: [rain|snow|fog|lightning|wind|clouds], sounds: [library tags],
    #  override: step key of the GM override driving the weather ("" = generated), forced: GM state still unchanged}
CampaignCalendar.fx_state(cid) -> Dictionary      # {rain, snow, fog, embers, clouds, wind: 0..1, lightning: bool} (PlayFx-compatible keys)
CampaignCalendar.fx_ids(cid) -> Array
CampaignCalendar.ambience_tags(cid) -> Array      # e.g. ["storm", "thunder", "rain", "wind"]; night-aware
CampaignCalendar.suggest_ambience(cid, limit := 12) -> Array[Dictionary]   # library sound items matching the tags
CampaignCalendar.light_state(cid, t = null) -> Dictionary
    # {phase: dawn|day|dusk|night, ambient: Color, intensity, darkness, daylight (smooth over the sun's altitude),
    #  sunrise, sunset (minutes of day, -1 in polar day / night), noon, polar "" | "day" | "night", altitude, moon_illumination}
CampaignCalendar.sun_times(cid, abs_day) -> Dictionary
    # {sunrise, sunset, noon, day_length (h), polar, dawn, dusk (first / last light, -1 = none), twilight (min),
    #  white_night, mode, latitude, declination}
CampaignCalendar.sun_settings(cid) -> Dictionary  # calendar.json `sun` (CalendarSun.defaults(): mode climate|latitude|table,
    # latitude, noon_offset, equation_of_time, twilight, tilt, solstice_day, table [{sunrise, sunset, polar, twilight?,
    # twilight_from?, twilight_to?} | null per month] — see "Sun model")
CampaignCalendar.set_sun(cid, patch: Dictionary)  # sanitised, saved, signals; leaving mode "climate" copies the
                                                  # climate latitude (arctic 68°, …) unless the patch sets one
CampaignCalendar.sun_text(sun_day) -> String      # "Sunrise 05:12 · Sunset 21:40" / midnight sun / polar night
CampaignCalendar.sun_detail_text(sun_day) -> String   # day length, first / last light, white night
CampaignCalendar.year_sun_extremes(cid, year) -> Dictionary   # longest / shortest day, polar day / night counts (memoised)
CampaignCalendar.moon_events_on_day(cid, abs_day) -> Array    # new / full moons of ALL moons [{moon, name, event 0|4}]
# Damaged calendar.json (wave 8, calgap-fix): read once and remembered until the file changes on disk. The foundation
# keeps a copy (Store.corrupt_backup); the first change then starts a new file (`recovered_from` = backup name). Without
# a copy, changes stay in memory and the file is never touched. Panel + widget say which case applies.
CampaignCalendar.file_problem(cid) -> Dictionary  # {} | {state: "damaged", backup, safe} | {state: "recovered", backup}
CampaignCalendar.dismiss_file_problem(cid)        # hide the "started anew" note
CampaignCalendar.retry_load(cid) -> bool          # read the file again (e.g. repaired by hand)
CalendarWidget.file_problem_text(cid) -> String   # the note text ("" = none)
CalendarWidget.tv_state(cid) -> String            # while its scene runs: "on" (weather drawn on the TV) | "indoors" | "off" | ""
CampaignCalendar.MAP_FLAG == "daylight"           # map["environment"]["daylight"] = true → map follows the light model
CampaignCalendar.uses_daylight(map_doc) -> bool
CampaignCalendar.map_environment(env, cid, t = null) -> Dictionary   # env copy with ambient/darkness applied
CampaignCalendar.set_weather(cid, state, intensity, hold := 240) / reroll_weather(cid) / clear_weather_override(cid)
    # hold (wave 8): minutes the GM weather holds (CalendarWeather.HOLDS = 240, 1440, -1 = until the GM changes it)
    # a GM override holds >= 4 h (CalendarWeather.HOLD_MIN) from the moment it was set, keeps its type (snow stays
    # snow) while the chain stays in it, then evolves; clear_weather_override removes every override that drives now.
    # An override applies from its `start` minute: the minutes before it in the same 4-h step keep the generated weather
    # (CalendarWeather.chain_at(ctx, t)).
CampaignCalendar.active_weather_override(cid, t = null) -> Dictionary   # {step, state, intensity, start, forced} or {}
CampaignCalendar.events_on_day(cid, abs_day) / add_event / update_event / delete_event

var fx := WeatherFx.new(); window.add_child(fx); fx.set_anchors_preset(Control.PRESET_FULL_RECT); fx.follow(cid)
var w := CalendarWidget.new(); top_bar.add_child(w); w.set_campaign(cid)   # signal open_requested(cid)
```

## Content

Templates are generic or own: Gregorian-like (real month/weekday names, proleptic, moon aligned to the real lunation),
"Twelve months + festival week" and "Thirteen moons of 28 days" with invented generic names. No setting material.

## Sun model (wave 8, calgap)

Default: mode "climate" — the climate's latitude (temperate 50°, arctic 68°, desert 30°, tropical 12°, coastal / mountain
46°). Solar declination = tilt · cos(2π (year fraction − solstice fraction)), with the year fraction taken from the
calendar's own year length (so 400-day years or 10 months work); the solstice is `solstice_day` or, automatically, the
middle of the summer months minus the seasonal lag `CalendarSun.SEASON_LAG` (25.5/365 of a year: Gregorian → 21 June).
`sample()` uses the exact year fraction of the minute, so declination and equation of time never step at midnight; the
light colour blends dawn ↔ dusk over ±60 min around solar noon / midnight (`CalendarSun.dusk_weight`). Sunrise / sunset at −0.833° altitude; daylight is a ramp over
the sun's altitude (civil twilight: −6°, or the `twilight` minutes at the equinox), so dawn/day/dusk/night are smooth and
polar day, polar night (with or without noon twilight) and white nights come out by themselves. Solar noon = 12:00 +
`noon_offset` (− the Earth equation of time when `equation_of_time`). Table mode: one row per month (sunrise, sunset or
midnight sun / polar night), interpolated minute by minute between month middles (also across New Year); polar rows hold
their whole month and enter the interpolation with a "virtual" day length (polar night: window − 2·twilight, i.e. < 0;
midnight sun: 1440 + 2·twilight − dim window, i.e. > 1440), so the light never jumps next to them. Two neighbouring
polar rows with different curves (night ↔ midnight sun, other windows) meet over one whole day around their shared
midnight (`CalendarSun.POLAR_BLEND` = 0.5 day on each side; every day summary stays polar). Optional row keys:
`twilight` (minutes of that month's twilight ramp, used while the twilight setting is 0 = natural) and
`twilight_from`/`twilight_to` (polar night: first / last light around noon; midnight sun: the dim hours around
midnight). "Fill from latitude" writes all of them, so a filled table gives the latitude's light (also the noon twilight
of a polar night); months without a row get exactly that filled row. Year scans and month points are memoised
(`CalendarSun` memo, `summer_peak` per calendar); the panel computes the year preview only while "Sun & daylight" is open. Days always have 24 h (CalendarDef.MIN_PER_DAY; other modules count minutes with it).

## Live weather for Play (wave 8)

Do not decide "is the weather heard / shown" once at scene start. Re-evaluate on:
* `CampaignCalendar.bus().weather_changed` / `ambience_changed` (weather or day ↔ night sound tags changed),
* `MapView.level_changed` (the party went indoors / outdoors),
using `CampaignCalendar.weather_reaches(map_doc)` (no map → true; else the active level is outdoor and follows the time
of day) and `CampaignCalendar.ambience_tags(cid)` / `suggest_ambience(cid)`. `phase_changed` is the cue for night sounds or
a TV light change; `changed` still fires on every calendar change.

Until play/ does this itself, `CalendarPlayLink` (calendar_play_link.gd, child "PlayLink" of the bus,
`bus().play_link()`) does it through PlaySky's public API: day ↔ night sound changes (ambience_changed without a weather
change) → automatic swap / offer; level switch (or the Play "Time of day" switch) → weather sounds stop where the weather
is not heard (automatic) or "Stop old weather sounds" is offered (manual), and come back / are offered outdoors. A GM
peek (PlayLevels.sounds_held) changes nothing. The link steps aside as soon as a PlaySky method is connected to
`ambience_changed` or `phase_changed` (`play_handles_live()`).
