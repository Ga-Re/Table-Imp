class_name CalendarBus
extends Node
## Signals + in-memory cache of the calendar engine (CampaignCalendar.bus()). A node under the root (found through
## Engine meta), not static vars: Godot may unload a class_name script that has no instances, which would reset
## static state; a node is also freed cleanly with the tree on exit.

## Any calendar data of the campaign changed (time, events, settings, weather override).
signal changed(campaign_id: String)
## The in-game time moved. reason: "advance" | "short_rest" | "long_rest" | "travel" | "set".
signal time_advanced(campaign_id: String, from_minute: int, to_minute: int, reason: String)
## A reminder event was passed while advancing time (event dict, `at` = abs minute of the occurrence).
signal reminder(campaign_id: String, event: Dictionary)
## calgap (wave 8) — live re-evaluation for Play & co., emitted after `changed` when the CURRENT minute's value differs
## from before the change (time advanced, weather set / rerolled / cleared, weather or climate option, calendar edit):
## The weather state or its on/off switch changed. before / now: {state, enabled, intensity, label, icon}.
signal weather_changed(campaign_id: String, before: Dictionary, now: Dictionary)
## The time-of-day phase changed ("dawn" | "day" | "dusk" | "night").
signal phase_changed(campaign_id: String, before: String, now: String)
## The library sound tags that fit the weather now changed (weather or day ↔ night), e.g. ["night", "crickets", "owl"].
signal ambience_changed(campaign_id: String, tags: Array)

var cache: Dictionary = {}           # cid -> calendar state
var status: Dictionary = {}          # session id -> last seen status (automatic session stamps)
## cid -> revision of the cached state (bumped by every save; in memory only). A setup edit anchor
## (CampaignCalendar.definition_anchor) is valid only while the revision is the one it last wrote.
var revs: Dictionary = {}
var rev_counter := 0
## cid -> virtual state of a campaign without a calendar file (CampaignCalendar.read_state; never written).
var virtual: Dictionary = {}
## cid -> last live snapshot (CampaignCalendar.live_snapshot) for weather_changed / phase_changed / ambience_changed.
var snap: Dictionary = {}
## Memo of year-long sun scans (CampaignCalendar.year_sun_extremes), key = settings + calendar + year.
var sun_memo: Dictionary = {}
## calgap-fix C4: cid -> {backup (path of the copy of the damaged file, "" = none), safe (bool: the content is kept
## elsewhere or there was none), mtime} of a calendar.json that cannot be read — remembered so it is not re-read
## (and re-warned) on every call until the file changes on disk.
var broken: Dictionary = {}


## calgap-fix C3: the live link to Play (CalendarPlayLink, child node "PlayLink"), or null.
func play_link() -> CalendarPlayLink:
	return get_node_or_null("PlayLink") as CalendarPlayLink


func bump(cid: String) -> void:
	rev_counter += 1
	revs[cid] = rev_counter


func on_campaigns_changed(kind: String, id: String) -> void:
	CampaignCalendar._on_campaigns_changed(kind, id)


func on_workspace_changed() -> void:
	cache.clear()
	status.clear()
	revs.clear()
	virtual.clear()
	snap.clear()
	sun_memo.clear()
	broken.clear()
	CampaignCalendar._snapshot_sessions()


## calgap-fix C7: a virtual state carries month / weekday names in the language it was built in; after a language
## switch it is rebuilt, so a calendar created later gets the names of the language active at creation (§6e).
func on_language_changed() -> void:
	for cid: Variant in virtual.keys():
		snap.erase(cid)
	virtual.clear()
