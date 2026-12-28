# World area (`world/`)

The world above its campaigns (December 2026). Sidebar: **World** (subtitle: the current world), **Campaign**
(the current campaign), **Wiki** (the wiki of the current world).

| File | What it does |
|---|---|
| `world_context.gd` | `WorldContext`: the current world and campaign (settings `current_world`, `current_campaigns` {world: campaign}). Opening, selecting or playing a campaign makes it current; every world remembers its own. `bus().changed`. |
| `world_ops.gd` | `WorldOps`: numbers line, title picture (`world.cover` = {kind map/own, map_id, asset_id}), sync targets of a world, what a campaign row shows, *Play*, first steps, new campaign. |
| `world_view.gd` | View `world`: title picture with name (click = world switcher), numbers, sync chip, “Change title picture …”, ⋯ (rename, delete). Tabs Overview / World maps / Settings. `open({world_id, tab, group})`. |
| `world_overview.gd` | First steps (while the world is new), Continue where you were, campaigns of the world (current one marked, *Play* only there, “+ New campaign” only here), description, wiki (search, kinds, recently edited), NPCs. |
| `world_settings.gd` | Sub-navigation: General (name, title picture, description) · Time & measures (calendar, currency, units of length) · Content (compendium of the world, wiki page kinds, templates) · Extensions (which installed ones run in this world) · Sharing & sync (sync targets, package origin, newer version, save as package). Saved at once. |
| `list_popup.gd` | `ListPopup`: switcher popup (world and campaign) with a search field from 6 entries on. |

The campaign view shows only the current campaign (tree: its sessions and scenes); its header has
“Campaign in <world>”, the name as campaign switcher, a sync note and *Play*. A `world_id` sent to the
campaign view opens the world view. The new-campaign wizard can take group, house rules and start date
over from another campaign of the world (`copy_from`, `copy`).

Tests: `tests/world_view_test.gd`; pictures: `tests/world_shot.gd`.
