class_name WikiPagePanel
extends RefCounted
## What the players of a campaign know about a wiki page: the colours, labels and symbols of the three states
## (unknown · rumour · known), used by the wiki list, the page, the graph and the cards. The panel this class once was
## (the wiki part of the notes editor) went with the notes view (wiki merge, December 2026).

const STATE_COLORS := {"unknown": Color("#7d8590"), "rumour": Color("#d4a44c"), "known": Color("#5cb85c")}
const STATE_LABELS := {"unknown": "Unknown##wiki", "rumour": "Rumour", "known": "Known##wiki"}
const STATE_ICONS := {"unknown": "eye-off", "rumour": "message-square", "known": "eye"}
