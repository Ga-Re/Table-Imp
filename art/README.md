# art – picture styles

Packages with pictures in one drawing style for the places where the app would show none: theme pictures of campaigns, compendium,
wiki, tokens and handouts, start screen and empty pages. What the user assigned always comes first, then the picture of the chosen
style, then its placeholder for that kind of thing.

| File | |
|---|---|
| `art_packs.gd` | `ArtPacks`: installed styles, ids `art:<style>/<area>/<file>`, choice per app / world / area, installing, the offer |
| `art_look.gd` | `ArtLook`: rows to choose a style (settings and world settings), description for picture AIs, installing with messages |
| `art_page.gd` | `ArtPage`: Settings → Picture styles |
| `art_market.gd` | `ArtMarket`: Marketplace → Picture styles |

**Where a style lies:** `<app settings>/art/<id>/`, in tests `<workspace>/art`. The built-in one, `basic`, is `assets/art/basic`: one theme
picture and quiet symbols (one per kind of thing, one per creature type), no download. Folder layout and `style.json`: head of `art_packs.gd`.

**Choosing:** the first start asks (`app/start/start_setup.gd`, screen "style") and downloads the style. Settings → Picture styles sets the
style of the app and, if wanted, another one per area. A world can differ (world settings, page Appearance). The first style installed is
used at once when none was chosen.

**Placeholders** are shown in the compendium, the wiki and wherever there is room. Tokens, the players' screen and small tiles show only real pictures.
An enemy without a picture shows the symbol of its creature type (`basic/tokens/`, `symbol_of()`) in the enemies panel (whatever the style) and, with
the built-in style, in the compendium; on the map it keeps its initials, because the light of the map makes the quiet greys black.
Rules entries never get one.

**References:** `references/` of a style holds finished pictures that show it best (captions: `references` in `style.json`). The guide for picture AIs shows them
and opens the folder, so that people can give them to an AI; the marketplace card shows them small, a click large. For a style that is not installed they come
one by one from the offer (`previews` in the index).

**Offer:** `art/index.json` in the repository Table-Imp-Extensions. A download is checked against the size and SHA-256 listed there. Styles are pictures and
texts only (`ArtPacks.KEEP`); the package reader refuses every other file and every path outside the folder.

**In code:** `ArtPacks.show(area, key, type, world)` gives an id with the placeholder as the last resort, `find()` only a real picture,
`of_row()` the picture of a compendium entry. Show the id like a Library id (`Library.request_thumbnail`, `Library.file_path`). `ArtPacks.hub().changed`
tells that pictures may be others now. Ids of a style are never written into exported packages.

**Breaks:** `breaks/` holds pictures for the pause screen (`play/pause_pics.gd`), in four groups (rest, victory, indoors, on the way). `style.json` → `breaks` says for a picture its
group, what flies through the air and which sound fits. `tokens/` also holds one picture per kind of creature (`EnemyArt.COLORS`): it stands wherever an enemy without a picture
of its own is shown.
