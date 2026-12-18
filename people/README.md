# people/ — characters, NPCs, players, party table, token pictures

| File | What |
|---|---|
| `people_view.gd` | The People view (tabs: players, characters, party, NPCs, enemies = the bestiary from `enemies/`) |
| `party_panel.gd` | "Party": who plays whom, and the party table (AC, HP, passive perception, darkvision, speed, spell save DC, languages, conditions) |
| `character_sheet.gd` | The character sheet window (sheet widgets live in `sheets/`) |
| `npc_panel.gd` / `npc_picker.gd` / `npc_store.gd` | NPC detail panel, picker, and `NpcStore` (NPC documents) |
| `player_panel.gd` | Players |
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
  "Crop from portrait …" while there is no token picture; the bestiary's Artwork menu has "Crop token from portrait …".
  "Remove background …" (`BlendDialog`) is next to the NPC token well and in the bestiary's Artwork menu.

## Conditions in the party table

The party table labels each character's conditions with the world of the shown campaign (with "all characters": the
world of the character's own campaign; `"-"` = global only), so a world's own condition reads by its name even when
no scene of that world runs. See `conditions/README.md`.
