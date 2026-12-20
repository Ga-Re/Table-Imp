# conditions/ — status conditions: catalog, own conditions, pictures on tokens

Every status condition the app knows (Prone, Poisoned … and the user's own ones such as Burning or Blessed), the
picture each one may show on a token, and who sees it. Every chip list, menu, label, phone whitelist and rules call
site reads the catalog through the static `Conditions`; the data lives in the autoload `ConditionStore`.

| File | What |
|---|---|
| `conditions.gd` | `Conditions` (static): `all`, `menu_keys`, `chip_keys`, `def`, `label`, `short`, `is_known`, `rules_keys`, `world_of_campaign`; merged tables cached per world |
| `condition_store.gd` | Autoload `ConditionStore`: storage, `set_def` / `add_custom` / `remove_custom` / `reset_def`, `set_active_world` / `restore_play_world`, signal `changed(world_id)` |
| `ui/conditions_panel.gd` | `ConditionsPanel`: the manager (target global or a world, list, detail, live preview). It lives in the Compendium (type "Conditions", `embedded` below an entry's rules text, see `compendium/comp_conditions.gd`); the world page and Play's condition menus open it as a dialog. The Library no longer shows it |
| `ui/condition_preview.gd` | `ConditionPreview`: sample token on a light and a dark square with the condition applied |
| `ui/anim_thumb.gd` | `AnimThumb`: a picture thumbnail that plays animated pictures |
| `ui/blend_dialog.gd` | `BlendDialog`: "Remove background …" for any library picture (saved with `Library.set_blend`) |
| `i18n_de.gd` | German strings |

## Catalog
- **Rule conditions** are the stable English keys of `Model.CONDITIONS`. "Exhaustion" is level 1; "Exhaustion N" or
  "Exhaustion:N" is level N, and every level shares the definition of "Exhaustion" (`Conditions.base_key`).
- **Own conditions** use the key `custom:<id>` (fits the phones' 40-character limit). A custom key never equals a
  built-in key, so the rules automation ignores it unless it counts as built-ins (see `implies`).
- A definition is `{key, name, builtin, scope, art: {asset_id, placement, scale, opacity}, badge: {asset_id, scale,
  opacity, use_picture}, picture: {asset_id}, players, implies, hidden, removed}`. A condition has three pictures,
  each optional:
  - `art`: the EFFECT on the token: `over` (over the token) or `under` (aura behind it).
  - `badge`: the SYMBOL at the token's edge, with a picture, size and opacity of its own, next to the effect.
    Without a picture of its own it shows the Compendium picture when `use_picture` is set
    (`Conditions.badge_asset(def)`). Both are set in the Compendium entry ("Effect on tokens", `ConditionsPanel`:
    preview left, cards "Effect" / "Symbol at the edge" / "Visibility" right).
  - `picture`: the Compendium picture (entry, list thumbnail, hover cards, "Show on TV"). On a token only as the
    symbol, and only with `badge.use_picture`. `Conditions.picture_of(key, world)` reads it; the entry's pictures at
    the top set it (`CompArtBar`), as for every Compendium entry.
  - Before the symbol had its own slot it was the effect placed `badge`. A stored `art` with that placement reads as
    the symbol (`Conditions.split_badge`, `art_as_badge` on the def); the next change of the effect or the symbol
    writes both slots out whole (`ConditionStore._settled`).
  - `players`: whether the condition's PICTURE shows on the TV. By default every condition except Invisible and
    Charmed. A condition without an effect and without a symbol keeps the short-label pill, which only the GM sees.
  - `hidden`: not offered in menus; tokens that carry it keep it and can switch it off.
  - `removed`: a deleted own condition. It is kept as a tombstone so tokens that still carry it show its name.
- Labels: rule conditions are translated; own conditions show the user's name and are never translated. A key the
  catalog does not know (an own condition of another world, for example) reads "Unknown condition" (German
  "Unbekannter Zustand"; the source key is `Unknown condition##status`, because the scene editor uses the same English
  text for a trigger condition).

## Storage
- Global: `<workspace>/conditions/conditions.json`, shaped `{version: 1, defs: {key: patch}, custom: [{key, name, …}]}`.
- World: `world.settings.conditions`, same shape, inside the world's json. Reading never makes a world or a section.
  Only a real change writes one.
- A patch holds only what the user changed: `art` fields, `players`, `hidden`, and for own conditions also `name` and
  `implies`. Old data without these keys loads unchanged.

## World override
- `world_id` arguments: `""` means `Conditions.active_world`, `"-"` means global only, anything else is that world.
- Play sets `active_world` to the running campaign's world, and the scene and map editors set it to theirs while
  they are shown (`ConditionStore.set_active_world`); hiding or closing them calls `ConditionStore.restore_play_world()`
  (Play's world while Play runs, else none). With nothing open it is `""`, which means global only.
- A world overrides global definitions field by field, can hide global ones and can add its own conditions. "Reset to
  global" drops the world's patch for one key.
- Code that labels a character's conditions outside Play passes the character's world, for example
  `RemoteApi.condition_world(character_id)` (phones) or the party table's campaign world. Without the world, a
  world's own condition reads "Unknown condition".
- Chips and labels that show a condition name are created with auto-translate off: the text is already translated,
  and an own name stays exactly as typed.

## On tokens (map/, see `map/README.md` §7a)
- A condition shows its picture over the token, as an aura under it or as a badge at the edge (badge size and place:
  `MapToken.badge_rect`, which the manager's preview uses too). `players: false` keeps it off the TV. The Compendium
  picture never shows on a token.
- A condition without a token picture, an own condition the active world hides or deleted, and a condition whose
  pictures do not load show the GM-only short-label pill instead, one per key.
- Pictures may be animated (GIF / APNG / WebP, or made from a video) and may have a blend ("Remove background …"),
  baked into the pixels by the Library. The Play quick bar's animation switch shows frame 0.
- "Concentration" is a flag of the initiative combatant, not a list entry there; a character sheet's "Concentration"
  chip mirrors that flag (`PlayInitiative.take_concentration`).

## Counts as (`implies`)
An own condition may list built-in keys it counts as for the rules automation ("Frozen" counts as Restrained).
`Conditions.rules_keys(conds, world)` expands them at the rules call sites (saving throws, flanking, Incapacitated
checks), and an own condition without `implies` is inert. Only built-in keys are allowed in `implies`.

## Compendium pictures from a folder
The Compendium's "Assign pictures from a folder" (`CompArtBulk`) matches condition names too (rule conditions by their
English or translated name, own conditions by theirs) and sets the Compendium picture (`picture`), never a picture on
tokens.

## Packages (area `conditions`, `packages/pkg_conditions.gd`)
- **Entries:** one entry per condition that has something set. Ids are `<scope>/<key>`, where scope `-` is global and
  anything else is a world id. The data is `{key, builtin, name (own ones), patch}`, holding only what differs from
  the defaults. A picture travels as its original file, with its blend in the manifest's media info. A rule condition's
  title in the file is its key, and the importer shows it in its own language.
- **Import target:** the import dialog asks for the target, global or one world (`opts.conditions_target`). "Already
  there" is judged for that target: an own condition counts as there when its key is live globally or in the target
  world. A key that lives only in another world is new for this target.
- **Copies:** an own condition keeps its key, so tokens and scenes that carry it keep working. When the target has
  that key already and the user picks "Make a copy", the condition gets a new key. Map tokens, scene tokens, scene
  records and characters imported in the same run are rewritten to that new key (`PkgConditions.remap_keys`).
- **Rule conditions** are never "already there": their patch is applied to the target. "Keep both" in a package
  update counts as "keep" for them, because a rule condition exists only once.
- **Updates** go to the target the package was installed into, read from the install record's condition rows
  (`PkgConditions.target_of_rows`).
- **World packages** carry the world's conditions in `settings.conditions`, with picture ids remapped. Into an
  existing world, only the own conditions and changes the world lacks come along, and only their pictures are
  imported.
- A pure condition set never makes a world, neither in the import preview nor when it is installed.

### Known limits (left as they are)
- **A world's override of a global own condition:** it is exported as an own condition of that world, carrying the
  merged values. On import, `existing` then finds the global key. A later update of that package writes the
  world-merged values into the global own condition and not into the world. This is rare; fixing it needs a rule for
  ids per scope.
- **One install record per package:** importing the same package into a second target (another world, or global
  after a world) points the install record at the last target. Updates then follow that last target.
- **Same key in a world and globally:** importing an own condition into a world while the same key lives globally
  defaults to "already there". "Make a copy" then makes a world entry with the SAME key, which shadows the global one
  in that world. A second copy gets a new key.
