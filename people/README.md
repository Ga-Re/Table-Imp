# people/ — characters, NPCs, players, token pictures

There is no people view any more (wiki merge, December 2026): characters and NPCs are wiki pages (`wiki/wiki_page.gd`
embeds the sheet and the NPC form), the party table is the party page's `wiki/wiki_party.gd` (`WikiParty`), players are
the start screen's tab "Players" with `PlayerWindow`, the bestiary is the compendium's Monster area. Old links
(`App.navigate("people", …)`) are forwarded by `Views.resolve` (see `app/views.gd`).

| File | What |
|---|---|
| `character_sheet.gd` | The character sheet host on a pc page (sheet widgets live in `sheets/`) |
| `npc_panel.gd` / `npc_picker.gd` / `npc_store.gd` | NPC form (on an NPC page), picker, and `NpcStore` (NPC documents; `ensure_page(id)` = the NPC's page, made when missing) |
| `player_panel.gd` | The player form (name, contact, colour, notes, characters, delete) |
| `player_window.gd` | `PlayerWindow`: the window of one player (campaigns + the player form); `open(owner, player_id)`, `character_page(id)` |
| `people_util.gd` | `PeopleUtil`: shared helpers (condition labels incl. exhaustion levels, chips, units) |
| `token_art.gd` | `TokenArt`: the picture a placed token shows, resolved from its source (see below) |
| `i18n_de.gd` | German strings |

## Portraits and token pictures (`TokenArt`)

Characters, NPCs and enemy types have a `portrait_asset`, an optional `token_asset` and an optional `token_crop`
`{x, y, zoom}` (x / y = centre of the circle in 0..1 picture coordinates, zoom ≥ 1; the crop dialog is
`ui/crop_dialog.gd` `CropDialog`). Enemy types keep them in their library document, compendium monsters in
`enemies/overlay.json` (`EnemyDB.set_field`).

The rule for every token made from a source: the token picture if set; else the portrait shown as a round crop
(`asset_id` = the portrait, `art_crop` = the source's `token_crop` or `TokenArt.DEFAULT_CROP`); else nothing (the
initials disc). An NPC without pictures takes its stat block type's art.

Optional token keys (never written with a default value):

| Key | Meaning |
|---|---|
| `asset_id` | the picture (for a crop: the portrait id, so packages and dangling checks work unchanged) |
| `art_crop` | present = draw a round crop of `asset_id` (`MapToken`, `CropDialog.draw_round`) with a ring in the disposition colour |
| `art_own` | the picture was chosen by hand: re-resolving leaves it alone; "Use the type's picture" clears it |
| `art_src` | the picture `TokenArt.apply` set; a different picture is the figure's own |

- Every token factory calls `TokenArt.apply(t, TokenArt.of_*(source))` (Play, the scene editor's figures, "Set type",
  the map editor's token templates). Hand-picked pictures go through `TokenArt.set_own` (scene editor "Picture",
  map editor "Image" / "Replace image", Play "Replace image", which is one undo step together with crop and `art_own`).
- Tokens without `art_own` follow their source live (`TokenArt.hub().source_changed`) and when a scene is opened or
  Play loads it (`TokenArt.resolve_token`).
- No data loss: re-resolving replaces only an empty picture or the one TokenArt set (`asset_id == art_src`). Any other
  picture (an old hand-picked one, one a package import remapped) gets `art_own` (`TokenArt.claim_own`) and stays.
  Tokens made before `art_src` existed follow only when their picture is one of their source's pictures now.
- Package imports settle `art_src` after remapping (`PkgWorld.settle_token_art`): a token keeps following only when
  its source here gives exactly that picture; otherwise the shipped picture becomes its own.
- UI: the NPC panel and the character sheet's identity block show the resolved token under the portrait, with
  "Crop from portrait …" while there is no token picture; the compendium's picture bar of a monster has the token crop.
  "Remove background …" (`BlendDialog`) is next to the NPC token well and on the compendium's portrait and token wells.

## Conditions in the party table

The party table (`WikiParty`) labels each character's conditions with the world of its campaign, so a world's own
condition reads by its name even when no scene of that world runs. See `conditions/README.md`.
