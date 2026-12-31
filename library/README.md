# library/ — Bibliothek

Index of everything reusable: images (objects, tokens, map images, textures), maps, sounds, light
presets, composite assets, creatures, handouts. Plain files in the workspace:

```
<workspace>/library/library.json                               {starter_version}
<workspace>/library/folders.json                               the user's own folders (LibFolders), guarded (.lastgood)
<workspace>/library/collections/<collection_id>/collection.json {id, name, description, source, created, items:[item,…]}
<workspace>/library/collections/<collection_id>/files/…         binary payloads (folder structure of the import is kept)
<workspace>/library/collections/<collection_id>/docs/<item_id>.json   map / composite / creature / light documents
<workspace>/cache/thumbs/<xx>/<hash>_<bucket>.webp              thumbnail cache (safe to delete)
```

Collections: `local` (own content), `starter` (procedural starter content, created once per
workspace), one per imported pack (`dd-…` for Dungeondraft packs, slug of the name for ZIP packages).

| File | What |
|---|---|
| `library.gd` | autoload `Library`: index, queries, payload access, caches, import jobs |
| `lib_import.gd` | `LibImport`: importers (image, audio, folder, zip, `.dungeondraft_pack`, Universal VTT), guessing helpers |
| `lib_folders.gd` | `LibFolders` (`Library.folders`): the user's own folders – tree, places of the items, operations with undo |
| `lib_folder_suggest.gd` | `LibFolderSuggest`: which folders a list of items could go into (pure, German + English word lists) |
| `lib_folder_tree.gd` | `LibFolderTree`: categories with the own folders as a tree (rail, pickers, dialogs) |
| `lib_folder_ops.gd` | `LibFolderOps`: folder dialogs, message with "Undo", steps for ⌘Z / ⇧⌘Z, import options of a folder |
| `lib_folder_button.gd` | `LibFolderButton`: folder drop-down for narrow lists |
| `lib_folder_suggest_panel.gd` | `LibFolderSuggestPanel`: window "Suggested folders" |
| `lib_folder_offer.gd` | `LibFolderOffer`: the quiet line above the grid (first offer, after an import) |
| `lib_starter.gd` | `LibStarter`: procedural starter content |
| `lib_objects.gd` | `LibObjects`: the standard map objects and the ready-made ones with fire |
| `lib_textures.gd` | `LibTextures`: seamless procedural textures (terrain, paths, patterns, roofs) for the starter content |
| `i18n_de.gd` | German translations of the module (English is the source language) |
| `asset_browser.gd` | `AssetBrowser`: embeddable thumbnail grid widget |
| `lib_grid.gd` | `LibGrid`: the virtual grid / list inside it (ItemList-like API, only visible rows exist) |
| `asset_picker.gd` | `AssetPicker.pick()`: modal chooser |
| `library_view.gd` | main view `library` |
| `lib_detail.gd`, `lib_previews.gd`, `tag_editor.gd`, `creature_editor.gd` | detail pane, light / map previews, tag chip editor, creature stat block dialog |
| `prep/`, `lib_prep_update.gd` | "Prepare map …": the window and its steps, the question for maps that use the picture (see "Prepare map") |
| `lib_grounds_panel.gd` | `LibGroundsPanel`: "Grounds & footsteps" (sounds, volume, colours, own grounds; see "Ground") |
| `lib_map_thumb.gd` | `LibMapThumb`: CPU raster thumbnail of drawn maps (no background image) |

## Library (autoload)

Items are `Model.library_item()` dictionaries. The dictionaries returned by the query functions are
the **live index entries**: read them freely; to change one, modify it and call `Library.save_item(item)`.

```gdscript
signal changed                      # set of items changed (batched, deferred)
signal item_changed(id: String)     # metadata or doc of one item changed
signal loaded                       # index ready after startup / workspace switch
signal import_progress(done: int, total: int, label: String)
signal import_finished(result: Dictionary)  # {imported, duplicates, errors, unsupported, item_ids, collections, primary_id, duplicate_ids}

func is_loaded() -> bool
func is_busy() -> bool              # loading or importing
func wait_idle() -> void            # coroutine: await Library.wait_idle()
func flush() -> void                # write pending indexes NOW (quitting). Normally never needed: changes save themselves after
                                    # 1.2 s, collections of 1,500+ items in the background (frame slices + a worker)

# --- query
func all_items() -> Array[Dictionary]
func item_count() -> int
func get_item(id: String) -> Dictionary                 # {} if unknown
func has_item(id: String) -> bool
func query(filter: Dictionary = {}) -> Array[Dictionary]
func query_ids(filter: Dictionary = {}) -> PackedStringArray     # cheapest for big lists (recent results are cached)
func count(filter: Dictionary = {}) -> int                       # kind / category / collection: no scan at all
func matches(id: String, filter: Dictionary) -> bool
func collections() -> Array[Dictionary]                 # [{id, name, count, source, description, created, builtin}]
func all_tags(kind: String = "") -> PackedStringArray
func tag_counts(filter: Dictionary = {}) -> Dictionary  # tag -> count within filter
func kind_counts() -> Dictionary
func describe(item: Dictionary) -> String               # "Token · 512 × 512 px"
```

Filter keys (all optional): `kind` (String | Array), `category` (String | Array), `tags` (Array, all
must match), `text` (case-insensitive, all words must occur in name / tags / category; for creatures also
creature type and environments), `collection`, `favorite` (bool), `untagged` (bool), `limit` (int), `sort`
(`"name"` default, natural order | `"newest"` | `"updated"` | `"kind"` | `"cr"` | `"xp"`), `any` (Array of
sub-filters, OR-combined, each merged with the other keys — e.g.
`{"any": [{"kind": "map"}, {"kind": "image", "category": "map_image"}]}`).

`folder` = an own folder (id or Array of ids, sub-folders included; `LibFolders.NONE` = items in no folder; `""` is ignored),
`folder_only: true` = without the sub-folders.

**Bestiary filter keys** (only creature items match as soon as one of them is given):

| Key | Value | Matches |
|---|---|---|
| `cr` | String / number / Array | exact challenge rating(s): `"1/4"`, `2`, `["1/2", "1"]` |
| `cr_min`, `cr_max` | String / number | CR range, inclusive (`"1/8"` … `30`) |
| `creature_type` | String / Array | case-insensitive; `"humanoid"` matches `"humanoid (goblinoid)"`, `"goblinoid"` too |
| `size` | String / Array | `"Tiny"` … `"Gargantuan"`, case-insensitive |
| `environment` | String / Array | item has ANY of the keys (`arctic coastal desert dungeon forest grassland hill mountain planar swamp underdark underwater urban`, same keys as `EnemyDB.ENVIRONMENTS`) |
| `xp_min`, `xp_max` | int | XP range |
| `has_token` | bool | a token image is set |
| `legendary` | bool | has legendary actions |

```gdscript
Library.query({"kind": "creature", "environment": ["forest", "hill"], "cr_min": "1/4", "cr_max": 3, "sort": "cr"})
static func Library.cr_value(cr) -> float          # "1/8" -> 0.125, "" -> -1.0
static func Library.cr_text(v: float) -> String    # 0.25 -> "1/4"
static func Library.creature_xp(doc) -> int        # doc.xp, else the 5e CR table (Library.CR_XP)
static func Library.creature_meta(meta, doc)        # what the index stores (see item.meta below)
```

Creature items keep their bestiary facts in `item.meta` (refreshed on every `save_doc` / `create_item`, and
for older index entries once while the index loads): `{cr, cr_value, xp, type, size, alignment, hp, ac,
environments: [keys], token_asset, portrait_asset, thumb_asset (token, else portrait), compendium_id,
legendary, creature_v}` — lists can show and filter a bestiary without loading the docs. The stat block
itself is the doc (`Model.creature()`: abilities, traits, actions, `legendary_intro`, `notes` …);
`LibCreatureEditor.statblock_markdown(doc) -> String` renders it as Markdown. The source link of a stat
block is `item.source.page_url` (+ `item.source.attribution` for book / page), edited in the creature
dialog and opened with `Library.open_url()`.

```gdscript
# --- mutate
func create_item(kind: String, name: String, opts: Dictionary = {}) -> Dictionary
        # opts: category, tags, collection, doc, meta, source, id.  Doc kinds get a default Model doc.
func save_item(item: Dictionary) -> void
func set_favorite(id: String, on: bool) -> void
func add_tags(ids: Array, tags: Array) -> void
func remove_tags(ids: Array, tags: Array) -> void
func delete_item(id: String) -> void
func delete_items(ids: Array) -> void
func duplicate_item(id: String) -> Dictionary
func create_collection(name: String, opts: Dictionary = {}) -> Dictionary   # opts: id, description, source
func rename_collection(id: String, name: String) -> void
func delete_collection(id: String) -> void
func collection_dir(id: String) -> String

# --- payloads
func file_path(id: String) -> String                    # absolute path of the binary payload, "" if none
func doc_path(id: String) -> String
func load_doc(id: String) -> Dictionary                 # Model.fill()ed map / composite / creature / light doc
func save_doc(id: String, doc: Dictionary) -> void      # also refreshes item.meta (size, grid, thumb_asset, …)
func get_texture(id: String) -> Texture2D               # sync, LRU cached (setting "library_texture_budget_mb", default 384); blend baked, animated: frame 0
func request_texture(id: String, cb: Callable) -> void  # worker decode, cb.call(Texture2D or null) on the main thread
func texture_scale(id: String) -> float                 # original px per texture px (> 1 if downscaled above 8192 px)
func texture_cache_bytes() -> int
func request_thumbnail(id: String, cb: Callable, size: int = 128) -> void   # any kind; buckets 128 / 256 / 512
func thumb_cache_path(id: String, size: int = 128) -> String
static func thumb_bucket(size: int) -> int
static func make_thumbnail_image(src: String, cache_path: String, bucket: int, direct: bool = false, blend: Dictionary = {}) -> Image
# --- blend and animated pictures (token art A1, anim/) – see "Animated pictures and blend" below
func blend_of(id: String) -> Dictionary                 # {} = normal
func set_blend(id: String, blend: Dictionary) -> void   # saves meta.blend, drops caches, emits item_changed
func is_animated(id: String) -> bool                    # meta.anim (older animated WebP / APNG items are sniffed once)
func request_anim(id: String, max_side: int, cb: Callable) -> AnimFrames   # cached -> returned; else null + cb(frames|null)
func anim_side_cap(id: String) -> int                   # token / effect 384, portrait 512
func is_anim_cached(id: String, max_side: int) -> bool
func anim_cache_bytes() -> int                          # part of texture_cache_bytes()
static func kind_label(kind: String) -> String          # translated: "map" -> "Karte"
static func category_label(category: String) -> String  # translated: "terrain" -> "Gelände"; unknown keys are returned as is
const KIND_LABELS / CATEGORY_LABELS                     # ENGLISH source labels (translate with the two functions above)
const TILE_CATEGORIES = ["texture", "terrain", "path", "pattern", "roof"]   # tileable surface art
func kind_icon(item: Dictionary) -> Texture2D           # placeholder tile
static func kind_icon_name(item: Dictionary) -> String
func get_audio(id: String) -> AudioStream               # ogg / mp3 / wav, cached
func request_audio(id: String, cb: Callable) -> void
func reveal(id: String) -> void                         # show in Finder
func open_url(url: String) -> bool                      # http(s) only (LibImport.is_web_url), else toast + false
func texture_has_mipmaps(id: String) -> bool            # cached texture has a mip chain (ImageTexture.has_mipmaps() lies on 4.7.2)
static func kind_color(item: Dictionary) -> Color       # kind signature colour (tiles, badges)

# --- drawn map thumbnails (docs/<id>.thumb.webp, item.meta.thumb_file / thumb_src / thumb_stamp)
func map_thumbnail_path(id: String) -> String           # "" if the map has none yet
func set_map_thumbnail(id: String, img: Image) -> bool  # exact thumbnail from the map editor; call AFTER save_doc()
func refresh_map_thumbnail(id: String) -> void          # re-render the approximation now (async)

# --- import
func import_file(path: String, opts: Dictionary = {}) -> Dictionary   # synchronous; returns the (map) item
func import_paths(paths: PackedStringArray, opts: Dictionary = {}) -> void   # background job + toasts
        # opts: collection, tags, category, kind, name, source, meta, silent
func last_import_result() -> Dictionary
```

Notes for renderers:

* Textures have mipmaps. Images whose longer side exceeds `Library.MAX_TEXTURE_PX` (8192) are
  downscaled in memory, the original stays on disk: draw size in original pixels =
  `texture.get_size() * Library.texture_scale(id)`.
* `item.meta`: images `{w, h, hash, size, ppc?, grid_px?, cols?, rows?, grid_guess?, colorable?, wall_end?, dd_path?,
  seamless?, tileable?, tile_cells?, path_width_cells?, dd_tileset?, roof_part?, roof_set?}` (tiling fields: see below),
  sounds `{duration, loop?}`, maps `{w, h, grid_px, thumb_asset, walls, lights, tokens, objects, sounds, thumb_file?, thumb_src?, thumb_stamp?}`,
  composites `{thumb_asset, components: {type: count}}`, creatures: see "Bestiary filter keys" above,
  lights `{color, bright, dim, anim}`.
* `item.source` (provenance): `{origin, imported, via?, author?, license?, attribution?, page_url?, source_id?, version?, pack_id?}`.
  Pass `opts.source` to `import_paths()` to record where a download came from.
* Importing the same content twice is detected by SHA-256; the existing item is reused.

### Image categories and tiling meta (map editor contract)

`Model.IMAGE_CATEGORIES`: `object`, `token`, `map_image`, `texture`, `terrain`, `path`, `pattern`, `roof`, `portal`,
`wall`, `light_texture`, `portrait`, `other`. The four surface categories carry tiling facts in `item.meta`:

| Category | Meaning | Meta |
|---|---|---|
| `terrain` | tileable ground (grass, dirt, water …) for a terrain brush | `tileable: "xy"`, `seamless: true`, `tile_cells`, `ppc` |
| `pattern` | tileable fill (tiles, planks, bricks) for rooms / shapes | `tileable: "xy"`, `seamless: true`, `tile_cells`, `ppc`, `colorable?`, `dd_tileset?` |
| `roof` | roof surface | `tileable: "xy"`, `tile_cells`, `ppc`, Dungeondraft packs: `roof_part` (file name, e.g. `tiles`, `ridge`), `roof_set` (folder) |
| `path` | strip drawn along a polyline (road, river, fence, wall trim); tiles along **x** only, the image height is the path width | `tileable: "x"`, `tile_cells`, `path_width_cells`, `ppc` |

* `meta.tile_cells` (float) — grid cells covered by ONE repetition of the image along x at its natural scale
  (terrain / pattern / roof are square: the tile covers `tile_cells × tile_cells`; a path tile is `tile_cells` long).
* `meta.path_width_cells` (float, paths only) — default width of the path in cells (= image height at natural scale).
  A path drawn with width `W` cells repeats every `tile_cells * W / path_width_cells` cells.
* `meta.ppc` (float) — image pixels per grid cell at natural scale: `w / tile_cells` (paths: `h / path_width_cells`).
* `meta.tileable` — `"xy"` or `"x"`; `meta.seamless: true` = edges match when repeated. Path strips may have transparent
  top / bottom edges (soft road shoulders, fence = only rails and posts), draw them with alpha blending.
* Items imported without these fields (plain files, ZIPs): fall back to `ppc = Model.ASSET_PPC`, `tile_cells = w / ppc`,
  `path_width_cells = h / ppc`.

### Importers

| Input | Result |
|---|---|
| png / jpg / jpeg / webp / svg / bmp / tga | image item; category guessed (token / map_image / object / texture / terrain / path / pattern / roof / portrait) from size, aspect, alpha, folder names and file name; grid from `30x40`, `140ppi`, `70px` in the name. Folder names (= tags) `terrain`, `paths` / `roads` / `rivers`, `patterns` / `materials` / `tilesets`, `roofs` (also German, see `LibImport.TILE_FOLDER_WORDS`; innermost folder wins) set the surface category; words in the file name (`TILE_NAME_WORDS`) only count for tile-shaped images (square power of two, paths: at least twice as long as high) |
| ogg / mp3 / wav | sound item; category ambience / music / sfx from name + duration |
| folder | recursive; sub-folder names become tags |
| .zip | path-traversal safe, size caps, nested folders → tags; optional `dmc_package.json` (`{id, name, description, author, license, attribution, page_url, version, tags: [], items: {"rel/path.png": {name, category, tags, kind}}}`) |
| .dungeondraft_pack | GDPC v1 parsed with FileAccess (never mounted); `textures/<folder>` → categories (`objects` → object, `portals` → portal, `walls` → wall, `lights` → light_texture, `terrain` → terrain, `paths` → path, `patterns` / `materials` / `tilesets` → pattern, `roofs` → roof, `caves` → texture; `LibImport.DD_FOLDERS`) with tiling meta at 256 px per cell (`tile_cells`, `path_width_cells`, `dd_tileset`, `roof_part`, `roof_set`); tags from `data/default.dungeondraft_tags` + sub-folders; wall end caps in `meta.wall_end`; packs with `allow_3rd_party_mapping_software_to_read=false` are refused |
| .dd2vtt / .uvtt / .df2vtt | image item (embedded image) + map item (`Model.map()`: size, grid px, walls, doors, lights, ambient darkness; `map_origin` honoured). Pure conversion: `LibImport.uvtt_to_map(data, name, image_asset_id)` |
| mp4 / m4v / mov / webm / mkv / avi / ogv (`VideoTools.is_video`) | item of kind `video`, category `map_video`: converted on the import worker thread with `VideoTools.convert(src, <collection>/files/…/<name>-video/, opts.video, progress)`; `file` = playable file, `meta` = `{w, h, duration, fps, frames, has_audio, original_name, grid_px?}` (+ grid from `32x18` in the name), thumbnail = `VideoTools.poster()` (film icon as fallback). Progress: `Library.video_progress(name, fraction)` + toasts; a failed conversion (e.g. ffmpeg missing) ends in a German error toast and no item. Also inside folders and zips. |
| gif, APNG (png with acTL), animated WebP | image item with `meta.anim` = `{file, frames, w, h, duration, loops, source}` from the header; the canonical animated WebP (`<file>.anim.webp`, or the file itself when it already is canonical) is written on the import worker (`AnimBuild.build_canonical`); synchronous imports (`import_file`, packages) get it from a Library worker right after. Category guess as for pictures (a round GIF can be a token). |
| a video imported "as animated picture" (`opts.video_as` / `per_path[path].video_as = "anim"`, or a `token` / `effect` / `portrait` category) | image item (category from the call, else `token` on the Characters layer, else `effect`) whose `file` IS the canonical animated WebP made by `VideoTools.convert_anim` (≤ 512 px, ≤ 240 frames, ≤ 24 fps); dedupe hash `<sha256>:anim`, so the same file as video map stays a separate item; ffmpeg without libvpx: VP8 / VP9 alpha is lost → warning + `meta.blend = {mode: "screen"}` |
| anything else | skipped with a clear message |

### Starter content (collection `starter`, stable ids)

Generated on the import worker thread, never while `App.configured` is false (first-run placeholder workspace;
`Library` reloads on `App.workspace_changed` and generates then). `Library.STARTER_VERSION` (3) is stored in
`library/library.json`; upgrades are **additive**: only the content of newer versions is generated, existing items
(found by id, never by name) are not touched and deleted items of older versions do not come back. Names and tags
are written in the language active at creation time.

Version 1: `starter-light-{fackel,kerze,laterne,lagerfeuer,magie,mondlicht}` · `starter-img-{fackel,lagerfeuer,kerze,fass,kiste}` ·
`starter-token-{held-blau,held-gruen,held-gold,held-violett,nsc-grau,nsc-braun,monster-rot,monster-dunkel}` ·
`starter-tex-{stein,holz}` · `starter-snd-{feuer,wind,tropfen}` ·
composites `starter-asset-{fackel,lagerfeuer,kerze}` (sprite + light + proximity sound + particles).

Version 2 (seamless textures from `LibTextures`, 512 px wide, tiling meta as described above):

* terrain (512², `tile_cells` 2): `starter-terrain-{grass,dirt,sand,stone,snow,water,wood,cobble,cave,lava}`
* path strips: `starter-path-{dirt-road,cobble-road,rope-bridge}` (512×256, width 1 cell, 2 cells long),
  `starter-path-river` (512×256, width 2, 4 long), `starter-path-{fence,stone-wall}` (512×128, width 0.5, 2 long);
  transparent edges except the stone wall
* patterns (512², `tile_cells` 2): `starter-pattern-{stone-tiles,planks,bricks,checker,hex}`
* roofs (512², `tile_cells` 2): `starter-roof-{clay,thatch}`

```gdscript
LibTextures.SPECS                                   # [{id, gen, name, category, tags, tile_cells, path_width_cells?}]
static func LibTextures.generate(key: String) -> Image          # spec.gen -> RGBA8 image (worker-thread safe), null if unknown
static func LibTextures.meta_for(spec: Dictionary, img: Image) -> Dictionary
```

Version 3 (`LibObjects`, pictures from `assets/objects`, listed in `objects.json`):

* objects `starter-obj-<id>-<1..4>[-<state>]`, four designs each, put into groups by `LibOrganizer.add_groups`
* ready-made objects with light, sound and flames `starter-asset-<id>-<1..4>` for everything in `LibObjects.FIRES`; the switch
  "Flame" puts the fire out, "Smoke" (campfire, candle, brazier, fireplace) lets it go on smoking
* open flames (`flames` in `objects.json`) burn as `MapFlame` on the picture with the state `off`; the burning picture is what the lists show
* objects and textures of versions 1 and 2 keep id, name and tags and get the new picture; ones deleted earlier come back once

### Map thumbnails

Maps with a background image show that image. Maps drawn from scratch get a rendered thumbnail:
`save_doc()` of a map queues (1.5 s debounce) `LibMapThumb.render()` on a worker — background colour, terrain
splat × average slot colours, cave, pattern shapes, water, paths, placed objects (their library thumbnails),
roofs, walls / doors, grid — written to `docs/<id>.thumb.webp`; lists update through `item_changed`. Maps
without such a file are rendered lazily the first time a thumbnail is requested. The map editor may hand over
an exact GPU render with `Library.set_map_thumbnail(id, image)` right after `save_doc()`; it cancels the pending
approximation of that save (`meta.thumb_src = "editor"`).

Duplicating a map copies its painted masks (`<doc>.terrain.png`, `.cave.png`, `.fog.png`) and thumbnail and
points the copy's `terrain.file` / `cave.file` at its own files; deleting a map trashes those files unless
another map document still references them.

### Safety rules of the importer / index

* SVG: `LibImport.svg_is_sane(bytes)` runs before the engine rasterizer (which crashes the process on SVG
  text cut inside a tag): size ≤ 8 MB, quote-aware tag scan, `<svg>` root closed, declared size ≤ 8192 px.
  Other modules decoding SVG bytes should call it too.
* Pack manifests (`dmc_package.json`) can never set internal meta keys (`LibImport.INTERNAL_META_KEYS`:
  `wall_end bundle poster audio_file hash shared_file thumb_file`); paths read from the index before a
  delete / read must stay inside the collection (`files/…`, `docs/…`).
* Links from packs / user data are opened only through `Library.open_url()` (http / https).

## AssetBrowser (embeddable palette)

Display modes: `view_mode = "grid"` (thumbnails, size slider 48 … 256) or `"list"` (one row per item with thumbnail,
name, kind, category and size — drawn on the same virtual `LibGrid`, so selection, drag & drop and lazy
thumbnails behave the same; columns are dropped from the right when the widget is narrow). The toolbar has a toggle
(`show_view_toggle`); the library view remembers the choice (setting `library_view_mode`).

Used last: `LibRecentStrip` shows the newest entries (`LibOrganizer.recent`) as small pictures above the grid, only what
fits the browser's filter and only while the list is long and nothing is searched.

Icon fit: the grid never uses icons larger than its own viewport. `icon_size` is the wish, `effective_icon_px()` what
is used (limited so that one icon plus a caption line fits the list width and height; re-fitted on resize; the slider's
maximum follows). Without this, short palettes (asset editor) and narrow docks showed only a clipped sliver of each
image at large sizes — "no images above a certain size".

Layout rules (visual QA): `icon_size < AssetBrowser.COMPACT_BELOW` (64) switches the grid to a dense
multi-column list (icon left, one caption line, `is_compact()`); grid columns are at least
`MIN_COLUMN` (112) wide so captions wrap at word boundaries; narrower than `NARROW_BELOW` (330) the
size slider is hidden. Name sorting folds umlauts (Ö sorts with O). Video items are listed whenever the
filter's `kind` includes `"video"` (e.g. `{"kind": ["image", "video"], "category": ["map_image", "map_video"]}`).

`class_name AssetBrowser extends VBoxContainer` — search (debounced), tag dropdown, sort, favorites,
size slider and a virtual `LibGrid` grid with lazily loaded thumbnails. Follows library changes
by itself and pauses while hidden.

```gdscript
var palette := AssetBrowser.new()
palette.filter = {"kind": ["image", "composite"], "category": ["object", ""]}   # Library.query() keys
palette.icon_size = 72.0
palette.item_selected.connect(func(item: Dictionary) -> void: preview(item))
palette.item_activated.connect(func(item: Dictionary) -> void: place(item))      # double click / Enter
side_panel.add_child(palette)
```

```gdscript
signal item_selected(item: Dictionary)
signal item_activated(item: Dictionary)
signal selection_changed(ids: PackedStringArray)
signal context_requested(item: Dictionary)      # right click
signal filter_changed                            # user changed search / tags / favorites / sort
signal view_mode_changed(mode: String)           # "grid" | "list"

var filter: Dictionary          # base filter (setter refreshes)
var multi_select: bool = false
var icon_size: float = 96.0     # logical px, 48 … 256 (wish; see effective_icon_px())
var view_mode: String = "grid"  # "grid" | "list"
var show_kind_badges: bool = true  # small kind badge (asset, light, sound, map, creature, video, handout) on grid tiles;
                                   # plain images have none ("Torch" image vs. light preset vs. composite)
var show_view_toggle: bool = true
var show_toolbar: bool = true
var show_tags: bool = true      # "Tags" dropdown
var show_import: bool = false   # "Importieren …" button
var import_opts: Dictionary     # passed to Library.import_paths() by the import button
var folder_mode: String = "button"  # own folders: drop-down below the toolbar while there are some | "off"
var list: LibGrid               # the grid

func set_folder(folder: String) -> void     func get_folder() -> String   # "" | folder id | LibFolders.NONE, on top of `filter`
func set_tags(tags: Array) -> void          func get_tags() -> Array
func set_text(text: String) -> void         func get_text() -> String
func set_favorites_only(on: bool) -> void
func effective_filter() -> Dictionary
func selected_ids() -> PackedStringArray    func selected_item() -> Dictionary
func select_id(id: String) -> bool          func clear_selection() -> void
func listed_ids() -> PackedStringArray      func visible_range() -> Vector2i
func refresh() -> void                      func import_dialog() -> void
func focus_search() -> void
func effective_icon_px() -> int             func max_fitting_icon_size() -> float
func is_compact() -> bool                  func kind_badge_at(idx: int) -> String   # "" = no badge
static func import_filters() -> PackedStringArray     # translated native file-dialog filters
static func list_cells(item: Dictionary) -> PackedStringArray   # [kind, category, size] texts of the list mode
```

**Drag & drop:** dragging from the grid produces
`{"type": "library_item", "id": String, "ids": Array, "kind": String, "category": String}`
(`ids` = whole multi-selection). A drop target implements:

```gdscript
func _can_drop_data(_pos: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.get("type") == "library_item"

func _drop_data(pos: Vector2, data: Variant) -> void:
	var item := Library.get_item(data["id"])
```

## AssetPicker

```gdscript
AssetPicker.pick(self, {"kind": "map"}, func(item: Dictionary) -> void: use(item), "Karte wählen")
```

Modal dialog around an `AssetBrowser` (search, tags, import button; double click or "Auswählen").
It attaches to the owner's window, so it can be opened from inside another dialog. The own folders stand as a tree on the left
while there are some for what is listed (`AssetPicker.with_folders(browser, w, h)`).

## Other reusable pieces

* `LibTagEditor` (Control): chips + autocomplete; `set_tags(tags)`, signals `tag_added(tag)`, `tag_removed(tag)`.
* `LibCreatureEditor.open(owner, creature_item_id, on_saved := Callable())`: stat block dialog (incl.
  environments, portrait, legendary intro, source link / book); `LibCreatureEditor.summary(doc) -> PackedStringArray`,
  `LibCreatureEditor.statblock_markdown(doc) -> String`, `LibCreatureEditor.ENVIRONMENTS` ([key, English label]).
* `LibMapThumb.prepare(Library, doc) -> Dictionary` (main thread) / `LibMapThumb.render(ctx) -> Image` (any thread).
* `LibPreviews.LightPreview` (`set_light(light_dict)`), `LibPreviews.MapPreview` (`set_doc(map_doc)`, `set_texture(tex)`).

## Library view

`App.navigate("library", {kind, text, item_id, folder})` — `kind`: `all | map | map_image | video | image | surface | token |
sound | light | composite | creature | handout` (`surface` = terrain, paths, patterns, roofs, textures). Rail entries that
span several categories (`surface`, `image`, `sound`) show a row of category chips above the grid (animated fold); wave 12:
`map_image` shows filter chips (`SUB_FILTERS`: Pictures | Video maps). Files dropped on the window are imported
(`handle_files_dropped`). A cross-link to an item hidden by the current rail entry switches to the item's own entry.

## Map files vs map pictures (wave 12, KEY library, decisions N6 / N7)

* **Rail:** "Maps" (`map`) = map FILES only (`{kind: "map"}`); "Map pictures" (`map_image`) = map pictures + video maps
  (`{map_picture: true}`), chips Pictures | Video maps; the "Videos" entry stays. Counts per entry as before.
* **One rule (D18):** `Library.is_map_picture(item)` = kind `video`, or kind `image` with category `map_image` OR a stored
  `defaults.frame == "map"`. The category is never rewritten. Query key `map_picture: bool` (Library.query / matches).
  `LibraryView.is_map_picture` and `LibDefaultsPanel` delegate to it.
* **Index:** map items carry `meta.image_assets` = the background picture ids of EVERY level (`Library.map_background_assets(doc)`,
  pure: the active level's top-level keys + `levels[i].data`, background = `MapProps.background_index`). Written by
  `_meta_from_doc` (create_item / save_doc / starter) and the UVTT importer. Additive key: a MISSING key = not indexed —
  index entries from before wave 12 are re-indexed once while the index loads (worker, doc read only, the map file is never
  written; a map whose doc is missing stays unstamped) and written back with the next flush.
  `Library.maps_using(asset_id) -> PackedStringArray` (map ids sorted by name, index scan, no doc reads),
  `Library.map_backgrounds(map_id) -> PackedStringArray`.
* **Badges** (`AssetBrowser.badge_of(item)` → `"map" | "map_picture" | <kind> | ""`, `badge_icon`, `badge_color`,
  `badge_label`): grid tiles get the badge on the thumbnail's own corner with a label pill ("Map file" / "Map picture" /
  "Video map", dropped on tiles too small for it); the compact list gets a small badge on the icon's lower right corner;
  list mode has the Kind column instead. `kind_badge_at(row)` returns the badge (tests).
* **Cross-links** (`LibDetail.cross_links(item) -> Control` or null): a map shows "Background picture: X [Show]" per
  background, a map picture "Used in N maps [Open]" (one map: selects it; several: a menu). Both emit `action_requested("select")`.
* **Reuse question (N7)** `LibMapReuse` (library/lib_map_reuse.gd): `LibMapReuse.ask(owner, asset_id, on_use(map_id),
  on_create())` — no map file uses the picture → `on_create` at once; else a dialog "Use the existing map 'X'" (default;
  several maps: a list) / "Create another map"; Cancel = neither (the callbacks run deferred, after the dialog closed).
  Panel API for tests: `setup(asset_id) -> bool`, `choice` (`USE` / `CREATE`), `set_choice`, `chosen_map_id()`, `resolve`.
  Used by the library "New map from image / video" (`LibraryView._map_from_image`: use = select that map) and
  `CampaignOps.map_for_asset(owner, asset, on_done(map_item, created), name := "")` (scene map picker).
* **Scene map picker:** `AssetPicker.pick_map(owner, cb, title)` = `pick(..., {chips: AssetPicker.MAP_CHIPS, chip})` — map
  files first (pictures first only while no map file exists), map pictures + video maps under the second chip.
  `AssetPicker.pick(owner, filter, cb, title, opts := {})` gained `opts.chips = [[English label, filter], …]`, `opts.chip`.
* The map editor's palette tab "Maps" is now "Map pictures" (it lists pictures, not map files).

## Grid detection (wave 8, KEY mapgap)

`LibGridDetect` (library/lib_grid_detect.gd, pure, thread-safe): `detect(img) -> {ok, px, origin: Vector2,
confidence 0..1, x, y}`, `detect_file(path, scale := 1.0)`, `level(conf) -> "known" | "check" | "estimated"`
(`HIGH` 0.6, `MEDIUM` 0.35), `VERSION` (cache marker). Projection profiles → high-pass → autocorrelation (coarse +
full resolution, sub-multiple check) → fold for the phase → least-squares line fit → confidence from
autocorrelation, line concentration, peak/noise and found lines; both axes must agree.
Library: map pictures / video posters are analysed on a worker after import, lazily when shown in the detail pane or
as a map background (`request_grid_detection(id, cb := Callable())`, `needs_grid_detection(id)`,
`is_detecting_grid(id)`, `grid_detection_pending()`, static `apply_grid_detection(item, res)`). item.meta:
`grid_px`, `grid_origin [x, y]`, `grid_confidence`, `grid_source` `"file"` (name / pack) | `"user"` (typed in the
detail pane or confirmed in "New map from image"; counts as file) | `"detected"` | `"estimated"`, `grid_detect_v`.
A declared or typed value is never overwritten. `LibDetail.grid_row(owner, id)`, `LibDetail.set_user_grid(item, px)`.

**v3 (KEY mapgap-fix): floors that only look like a grid.** After the profile analysis the found lines are checked in
the picture itself, cell row by cell row: joints that alternate from row to row (brick bonds, parquet, planks) →
`note "stagger"`, confidence below `MEDIUM` (estimated, never applied); a colour step at every line (floor tiles –
straight seams in both directions are geometrically a grid, no analysis can tell them from a drawn one) → `note
"tiles"`, at most "check"; cells below `MIN_CELL` are tested down to `SUB_MIN` (16 px) and reported with their true
size, `note "small"`, at most "check" (a 25 px grid was reported as 50 px). Result keys `note`, `structure {stagger,
across, within, present}`; item.meta `grid_note` (erased when a later result is clean or the user types a value);
`MapProps.grid_status(item).note`, `MapProps.grid_note_text(note)` (English sentence for the UI). `VERSION` 3 →
items analysed by v2 are re-detected lazily.

**v4 (review round 2, KEY mapgap-fix).** `VERSION` 4 (v3 results are re-detected lazily).
* Corridor pictures: when one axis has no free fit, it is fitted with the other axis' period (`_refit(…, fixed)`: 2
  lines, edge lines in a clipped window) → the real crossing. If nothing can be measured there the result is below
  `MEDIUM` with `note "axis"` (never a made-up crossing that gets applied).
* Floor patterns: also a RHYTHM in the line presence (`structure.per`, agreement at lag 2–4 minus lag 1, ≥
  `PERIODIC_MIN` 0.3: ⅓ / ¼ running bond) and seam-like lines present in ≤ `LAID_PRESENT_MAX` 0.7 of the slots
  (flagstones, parquet) → `note "stagger"`, below `MEDIUM`. Grids drawn over the floor are never seam-like, so a grid
  drawn only in part of the picture stays known.
* Hex grids: a staggered result is tested for a hex lattice (`_hex_check`: sign flip of the straight-edge bands every
  √3·p, then a template test of the slanted edges) → `note "hex_h"` (pointy-top rows) / `"hex_v"` (flat-top columns),
  `px` = hex size (MapGeo convention), `origin` = the MapGeo lattice offset, below `MEDIUM`. `apply_grid_detection`
  stores the hex size as the estimate (it replaces the importer's size guess). `MapProps.item_hex_type(item)`; the Map
  tab offers "Use hex grid" (`EdMapPanel.use_hex_grid()`).
* Cells up to `MAX_CELL` 640 px (was 400); above `LARGE_CELL` 400 a period is replaced by a sub-period ½ … ⅕ whose
  lines are found at ≥ 85 % of the predicted positions (a heavy line every 4th / 5th cell).
* `Library.grid_detection_problem(id) -> "" | "no_picture" | "unreadable"` (last request could not analyse
  anything, nothing cached). `LibDetail.grid_row(owner, id, detect := not headless)`: a LineEdit (`GridPx`; empty
  with the placeholder "unknown", never "0 px"), the source label (`GridSource`) follows the request's answer
  ("detecting …" only while it runs; no poster frame / unreadable file / no grid found say so). Enter on an estimate
  confirms it; an empty field = automatic again (`set_user_grid(item, 0)` also drops `grid_detect_v`). The video
  detail shows this row once (the old bare "0 px" spin box is gone).

## Map sidecars per level (wave 8)

`Library.map_sidecar_files(id, doc := null) -> PackedStringArray` (terrain / cave / fog of every level next to the doc
plus the masks the levels reference), static `map_mask_entries(doc) -> [{level, key, st}]`. `duplicate_item` copies
every level's files and rewrites each level's reference; `delete_items` trashes them unless another map still uses
them. mapgap-fix: the fog is copied only for the levels the map still has (no orphan fog of a deleted level); one
`delete_items` call checks the other maps ONCE, through a per-doc cache of the mask files each doc names (regex scan
of the doc text, no JSON parse; invalidated by `save_doc` and the file's mtime; filled on a worker after loading):
30 of 300 painted maps with 110 KB docs: 15 s → ~15 ms.


## Asset defaults, drops and the import preview (wave 10, KEY assets)

```gdscript
# LibDefaults (library/lib_defaults.gd, static)
const KEYS, COPIED, SIZE_KEYS, SCALE_MODES, LABEL_MODES, FRAMES, SCALE_LABELS, LABEL_LABELS, PIECE_MAX_CELLS, SIZE_V
static func raw(item) -> Dictionary; of(item) -> Dictionary; frame_for(item) -> String; clean(d) -> Dictionary
static func save(item_id, changes) -> PackedStringArray            # changed keys; Library.item_changed redraws copies
static func ppc_for(item) -> float; auto_ppc(item); legacy_ppc(item); size_known(item) -> bool
static func pixel_size(item) -> Vector2; natural_cells(item) -> Vector2; size_text(item) -> String
static func name_size(file_name) -> {cols?, rows?, dpi?}; ppc_from_cells(w, h, cols, rows); meta_for_layer(name, w, h, frame)
static func label_text(item, defaults := {}); apply_to(inst, item, kind) -> inst; push_to(inst, item, kind, keys) -> bool
static func migrate_instance(d) -> bool                              # assets-fix: every copy keeps its size on the map
static func image_scale(item, grid_px) -> float; follow_image(d) -> bool   # assets-fix: map images follow the asset (asset_ppc)
# LibDrop (library/lib_drop.gd, static): remembered_frame / remember_frame / remembered_char / remember_char(view_key),
#   layer_entries(frames), char_entries(), choose(owner, window_pos, view_key, {shift, ask_char, frames}, cb(frame, char_mode)) -> LayerWheel,
#   shift_state(from_finder, cb(bool)), collect_files(paths) -> {files, others, extra, folders, more},
#   collect_async(paths, cb(col)) (assets-fix: folders walked on a worker, single files answer at once),
#   is_picture_file, is_other_importable, other_label, has_pictures, has_images
# LibImportPanel (preview): setup(paths, {place, view_key, collected}), result() -> {paths, opts, rows, char_mode, place},
#   included(), import_set(), set_included(path, on), set_extra(on), set_frame(path, frame), row_info(path), scan_done(),
#   static open_dialog(owner, paths, opts, on_import)
# LibDefaultsPanel: setup(ids), changes(), set_field(key, value), apply() -> copied keys, static open_dialog(owner, ids, {scope, count, apply})
# LibDetail.defaults_row(owner, id) -> Control
```

Import options: `defaults` (all files), `per_path {path: {defaults}}` (a per-file layer also decides what "WxH" means and,
unless `category` is forced, the category), `exclude {path: true}`, `only {path: true}` (assets-fix: a top-level import —
files given directly and the files of given folders — takes exactly these files; the preview always sets it, so what it
lists and keeps ticked is what gets imported), `request_id` (echoed in `import_finished`). Results gain
`path_ids {source path: item id}` (duplicates map to the existing item; its defaults are not changed).

The preview (assets-fix) lists pictures with a layer and the other importable files of the drop (sounds, ZIP archives,
Dungeondraft packs, Universal VTT maps) without one ("Library only"; ticked by default in the library, unticked on a
canvas drop). Files past `LibDrop.FOLDER_MAX` are not listed: "Also import the N files that are not listed" (ticked by
default in the library so a big pack still imports completely, unticked on a canvas). The folder walk happens once, on a
worker (`collect_async`), and is passed in as `collected`.

Map images placed from the library onto the Maps layer (editor wheel / preview drops, image tool "From library …") are
sized by `ppc_for` like Play's pictures and remember it in `map_image.asset_ppc`; `MapView` calls `follow_image` whenever it
draws one, so a later size change of the asset resizes them live (middle kept). Calibrated (`ppc`), "grid" / "stretch"
fitted pictures, the first picture of a map and pictures of old maps (`asset_ppc` 0) keep their own size.

## Map alignment in the library (wave 11, KEY fitlibrary)

The record (`item.meta.align`, owner = the library PICTURE, map/README §43 `MapFit`) is made with the 3-step tool
(offset · size · refine) in the library and handed to every new map / picture scene.

* `LibAlignDialog` — the tool on its own MapView for ONE picture: `open(owner, {item_id | path, record?, grid_type?, note?},
  on_done(rec))` (never writes), `align_item(owner, id)` (saves on the item, no undo, then the M6 question),
  `open_map_editor(map_id)` (library items of kind "map": `App.navigate("map_editor", {map_id, align: true})` →
  `MapEditorView.open_align`). Shown through a temporary registered texture (videos: the poster frame; a not yet imported
  video file: one ffmpeg frame, else an honest message), downscaled to `MAX_TEXTURE_PX`; the record is converted back to
  ORIGINAL picture px.
* Entry points: import preview (map / video rows: crosshair button → `per_path[path].align`), detail grid row (type line + "Align map …"), context menu (map pictures, videos, maps),
  Edit defaults section "Map grid" (type, cell px X / Y, "Align …"; written on Save), "New map from image / video"
  (`LibNewMapPanel`: grid type + "Align …" before the map exists; banner "Align map …" afterwards), campaign scene
  "map from picture" (banner; only for a prepared picture whose cell size is still a guess). The banner after an import
  offers "Prepare map …" (its step 1 is this tool).
* Import: `LibImport._apply_import_align` stores `per_path[path].align` / an importer's `meta.align` AFTER the layer sizing
  (`MapFit.store` syncs grid_px / grid_origin / grid_source / grid_type, detection skipped). Existing duplicates get the
  record in `Library._apply_import_aligns` (result `align_changed [{id, old}]`; Library asks M6 itself for every import
  caller — library view, Play / editor drop previews). UVTT pictures get a
  record from `pixels_per_grid` (source "import"). Dungeondraft packs carry no map grids (nothing to prefill).
* `LibAlignUpdate` (M6): `save_and_ask`, `users(pic)` (maps with a non-following copy, picture scenes), `question_content`,
  `apply(pic, old_item, users)`: background → the level grid follows the picture (x factor kept), other pictures →
  `MapFit.place`; tokens on a cell snap to the new cell (map file + its scenes' saved state); picture scenes: saved
  state moved by the wrap transform (tokens, scene items, cameras, fog PNG + fog_size, pose override dropped); a running
  scene is saved, stopped, migrated and started again; a map open in the editor is saved first and reloaded after.
* **fitlibrary-fix — holds, one pipeline, one question at a time.**
  * Every library path that changes a record (Align dialog, detail cell-size field, Edit defaults "Map grid", New map,
    duplicate import) goes through `LibAlignUpdate.change(pic, mutate, saver)` / `save_held(pic, rec)` → then
    `after_change(owner, pic, old_item, on_done)` (asks about `pending_users`: maps when the record really changed, picture
    scenes that are HELD on an older wrap).
  * **Hold:** before the record changes, every picture scene with saved play state gets `state.json "picture_hold"`
    (`hold_of(old item)` = its wrap-relevant metadata `HOLD_KEYS`); `Play.scene_doc_for(map_id, hold)` wraps a held scene
    with it, so its explored fog / tokens stay on the same picture area (players never see unexplored parts). Missing key
    = follows the picture (legacy). Running scene: `Play.picture_hold` (+ Play's own catch-all in `reload_map_live`: a
    picture that would MOVE under a running scene is held on what it shows). "Update" migrates from the held wrap and drops
    the hold; "Not now" keeps it (offered again with the next alignment of the picture, also an unchanged Done).
  * **Map scenes:** "Update" resamples the explored fog of the map's scenes and the map's own editor fog per level with the
    background's transform (`update_map_doc → fog_t`), `fog_size` follows; a RUNNING user scene is saved and stopped before
    any file changes and started again after.
  * **Questions** open one after another (`Library.queue_align_question`; `on_done` after the question left the tree),
    the align dialog hides before it hands its record over. "Free rotation" is off in `LibAlignDialog` (a record keeps 90°
    steps; `FREE_ROTATION_WHY`).
* `LibReplace.apply_image(…, grid := {})` / `apply_record`: a new picture with a record is placed with it (M12).
* `LibActionBanner.show_on(host, text, action_text, action, seconds, icon)` — a toast with one action button.

### Isometric maps (wave 11, KEY iso)

* `LibMapThumb` draws the iso lattice (both diagonal line families, `MapGeo.iso_ab`) in map thumbnails; hex grids are
  still not drawn there.
* `LibGridDetect` has NO iso detection (by design: the user chose "no auto-detect needed"): an iso picture is aligned with
  the 3-step tool. The new-map panel says so when "Isometric" is chosen and the picture is not aligned yet.

## Prepare map (`prep/`, `lib_prep_update.gd`)

One window makes a map picture (or video map) ready for play: **1 Grid · 2 Ground**. The result
belongs to the PICTURE (`MapPrep`, map/README §47); every new map made from it gets it.

**Parked:** the steps "Zones" and "Walls & openings" (`LibPrepZones`, `LibPrepWalls`) are out of the window while they are being
redone. What pictures already have of them is kept, saved again unchanged and still used by maps and weather.
`LibPrepareDialog.with_parked_steps = true` puts them back between Grid and Ground (their tests do).

* `LibPrepareDialog.open_item(owner, id)` / `open_queue(owner, ids)` (one after the other, never two windows; "Skip this
  map"). Nothing is written before Done. The steps are `LibPrepStep` subclasses (`LibPrepGrid`, `LibPrepZones`,
  `LibPrepWalls`, `LibPrepGround`) on ONE `MapView` with ONE undo history. A picture counts as "prepared" once its grid or its ground is set.
  A half-drawn wall or polygon is finished when the step or tool changes and on Done. Quitting the app or changing the
  workspace with open work keeps a draft (`MapPrep.save_draft`); opening the picture again brings it back, still unsaved.
* `LibPrepMask` is the shared painting (Select, Brush, Polygon, Magic wand, Eraser) of Ground and the parked Zones. A step says which mask it
  paints (`mask()`, `layer()`, `last_number()`, `tint_of()`) and builds its own list (`_kind_list()`).
* **Ground** (`LibPrepGround`; what figures walk on, map/README §48): one ground for the whole picture (`dlg.ground_base`) and
  painted exceptions on a mask of their own (`dlg.ground_mask`, numbers in `dlg.ground_table`). A click with Select takes a
  painted area; where nothing is painted it takes the zone there, so a room gets its floor with two clicks. Nothing is
  suggested. `dlg.ground_state()` is null while the grounds are the ones the picture has (nothing changed, or all undone): Done
  then leaves them as they are, also unreadable ones. Twelve tints are too
  close to tell apart (also with red-green weakness), so symbol and name stand in the painted areas (icon only or nothing where
  there is no room) and "Here: …" at the lower left names what is under the pointer. `open_item(owner, id, 1)` opens this step.
* A draft whose painted pictures cannot be read back (`load_draft().lost`) shows what was saved there, and says so.
* The zone suggestion (`ZoneSuggest`) runs on this computer, on a worker, and never overwrites zones.
* `LibPrepUpdate`: after Done, maps and started picture scenes that use the picture are offered the walls in one question.
  Finished maps never change by themselves; maps with walls of their own, also only
  in a scene's overlay (`pending().scene_own`), are not ticked. Walls deleted in a map do not come back. A changed grid is asked first
  (M6). Both wait in the same queue (`Library.queue_question`).
* Entry points:
  * detail row "Map" above the grid row (`LibDetail.prepare_row`, with the state), context menu of one or several
    entries (only the map pictures among them),
  * banner after an import in the Library view (`library_view._after_import`): map pictures not prepared yet, one or
    many; not for Universal VTT files (`wants_prepare`). The window never opens by itself,
  * a scene's new map made from a picture (`SceneDetailPanel._map_created`): the banner prepares the picture, the
    questions then bring grid and walls into the new map. A grid hidden because its size was a guess is shown once the
    map took the alignment over (`show_aligned_grid`).
* State: `AssetBrowser.prep_state(it)` = "" | "check" (areas still unsure) | "ready", `prep_text(it)`. Tiles draw it as a
  second small badge (`prep_badge_rect`); `badge_of` is unchanged. The chip Map pictures → "Not prepared" lists what is
  left (`_todo_filter`: a `not_ids` filter, so new imports appear at once).
* Tests: `tests/lib_prepare_test.gd` (window), `tests/lib_prepare_entries_test.gd` (entry points), `tests/map_prep_test.gd`
  (data, maps, holds, question); screenshots `tests/lib_prepare_shot.gd`, `tests/lib_prepare_entries_shot.gd`.

### Ground (`lib_grounds_panel.gd`)

* `LibGroundsPanel.open_dialog(owner, key := "", closed := Callable())`: the switch, volume and "also visible NPCs and enemies" of
  the footsteps, and per ground colour, symbol, volume, steps per cell and sounds (built-in ones on / off, Library sounds, files from
  the Finder); own grounds with a name. Everything counts at once, there is no Cancel; "Back to the original" asks when sounds were
  added or switched off. Opened from the Library header, the step "Ground", the
  detail row, the map settings, the walk tool and Settings → Weather & sound.
* `LibGroundsPanel.choices(none_text, current)` = the entries for a ground menu; a deleted ground that is still set stays in the list.
* Detail pane (`LibDetail.ground_row(owner, id)`): textures show their guess as "Wood (guess)" until one is set; object pictures have
  none unless set by hand (a bridge). Several textures at once: "Ground for all textures".
* Tests: `tests/ground_ui_test.gd` (real input events; step, panel, texture row, map settings, walk tool), screenshots
  `tests/ground_shot.gd` (`GR_OUT`, `GR_SIZE=min|max`).

## Own folders (`lib_folders.gd`, `Library.folders`)

A view over all collections: no file moves, no collection file changes, items of read-only packs can be sorted too. An item lies
in one folder or in none. `folders.json`: `{version, folders: [{id, cat, parent, name, icon, color}], items: {folder id:
[item ids]}, kept: {key: folder id}}`.

* **Categories** (`CATS`) = the rail entries that hold items; `video` counts as `map_image`, the five surface categories share
  `surface`, portraits / walls / doors lie in `image`. `filter_of(cat)`, `cat_of(item)`, `cats_of_filter(filter)` (which trees a
  browser with this filter offers). An item that changes its category leaves its folder until it comes back.
* **Read:** `tree(cat, filter)` (flat, depth first: `depth, count, total`), `counts(cat, filter)` (`""` = in no folder),
  `children`, `branch`, `items_in`, `folder_of(item)`, `path_of`, `path_text`, `get_folder`, `find(cat, names)`.
* **Change:** `create(cat, name, parent, {icon, color}, ids)`, `rename`, `set_look`, `move_folder`, `delete` (contents move up, a
  sub-folder whose name is taken there joins that folder), `assign(ids, folder)` (`""` = out). Each returns ONE step `{id, moved,
  skipped, made, …}`, `{}` = nothing changed (`last_error`, translated, `""` = it was so already). `undo(step)` returns the step
  that does it again; a step of another workspace does nothing. `check_name`, `check_move` = the reason beforehand.
* **Suggest:** `suggest(cat, ids)` / `await suggest_async(…)` → `{cat, groups: [{key, name, icon, color, folder, ids, on}], rest}`
  changes nothing; the dialog edits the groups, `apply_suggestion(cat, groups)` is one step. `on = false` = a new folder for one
  single entry (listed last, not ticked); for a whole category the basic materials (`LibFolderSuggest.CORE`) are on even then. The
  answer does not depend on how many other entries are left. Every group of a category has a symbol of its own. After an import:
  `suggest_new(result.item_ids)` → `{cat: suggestion}`; setting `LibFolders.OFFER_KEY` (default on).
* **Signal** `Library.folders.changed` (deferred, batched). `Library.changed` does NOT fire for folder changes.
* **Hooks:** import option / `create_item` option `folder`; a copy lies beside its original; a deleted item is forgotten; the
  places of a deleted COLLECTION are kept by content hash and place in the pack (`_keys_of`), so the same pack – or a newer version,
  also beside the old one – falls into the same folders. Items of a collection that cannot be read keep their place in the file.
* **Damaged file:** read-only with a notice (restore / start without folders), like a collection. A file that is gone although
  `.lastgood` exists, or that holds no folder list, counts as damaged too; the backup is refreshed only after the shape was checked.
* **Left workspace:** the last files of an import that was running go into the folder in the file of the old workspace (`add_late`).
* **Packages (.timp):** optional manifest key `folders`: `{"media/…" | "monsters/<id>" | "maps/<id>": {cat, path, looks}}` – not
  in the entries, so sorting is no change of an entry; older versions skip the key. Only new items are put there. `folders: false`
  in `Packages.build` info / install options leaves it out.

### Folders in the interface

* **Rail** of the library view = `LibFolderTree` (`_kinds`): each category unfolds to its folders and "In no folder". Click = show
  (sub-folders included), drag entries / folders onto a row = move, onto the category or "In no folder" = out / to the top, right
  click = menu (`rail_menu`), F2 / Delete / ⌘⌫. Rows are rebuilt only when names or numbers change. Numbers follow the collection
  and the chip above the grid. The tree is as tall as its rows, but leaves room for the lists below it (`_fit_folders`, then it scrolls).
* **Remembered** per workspace: setting `library/place` {workspace: {rail, folder, open}} (not while the folders are unreadable); the
  width of the rail: `library/rail_width` (untouched: wider in a wide window).
* **Videos** share the folders of the map pictures; only those that hold videos are listed there.
* **Every change** goes through `LibFolderOps` (one undo step, message with "Undo"); ⌘Z / ⇧⌘Z work in the library view.
* **Files** (`LibFolderOps.import_opts(folder, chip, onto)` → opts `folder`, `folder_category`, `folder_onto`): dropped ONTO a folder,
  pictures go into it and get its category (a picture on "Stone" becomes a texture). While a folder is merely OPEN only pictures
  nothing else speaks for get it (`LibImport._gives_way`); a battle map, a token … is recognised as always and lies at the top of its
  own category. A layer chosen in the import preview (`per_path.chosen`) counts more; sounds and the content of archives keep their
  own category. An archive goes into a folder only when it is dropped onto the row itself.
* **Suggestion:** wand button, category menu, or the bar `LibFolderOffer` (a category with 12+ entries and no folder: once,
  setting `library/folder_hint_off`; after an import of the library view: `LibFolders.OFFER_KEY`). The bar counts
  what the dialog has ticked: a single new entry only for a folder that is there. After sorting the category is unfolded.
* **Choosing:** `AssetBrowser` (`folder_mode`), `AssetPicker` (tree at the left), `EdTexturePalette` (`set_folder`, remembered per kind
  of textures; the built-in textures lie in no folder). With several categories there is one "In no folder" row for all. A folder the list cannot fill any more is left by itself.

Tests: `tests/lib_folders_test.gd`, `tests/lib_folders_ui_test.gd` (real input events), pictures: `tests/lib_folders_shot.gd`.

## Archive (`lib_archive.gd`, `LibArchive`)

Ein Leser für ZIP, 7z und RAR: `LibArchive.open(path, App.cache_dir("import_tmp"))`, dann `get_files()`, `read_file()`, `sizes()`,
`close(true)`. Für 7z / RAR blockiert `open()` (Entpacken in einen Zwischenordner): auf einem Worker aufrufen oder vorher
`is_ready()` prüfen. Verknüpfungen in Archiven werden gelöscht, nie verfolgt.

## Animated pictures and blend (token art A1, `anim/`)

* An animated picture is `kind: "image"` (or `"handout"`) plus `meta.anim = {file, frames, w, h, duration, loops, source}`:
  every picker, filter, thumbnail and drop keeps working. `item.file` is the original (GIF / APNG / animated WebP, or
  the WebP made from a video); `meta.anim.file` is the app's canonical animated WebP: every frame full canvas, "do not
  blend", so frames decode independently and natively (`AnimWebP`). Packages ship `item.file`; the canonical file is
  rebuilt lazily (`Library._ensure_canonical`): one build per item at a time (`request_anim` calls during a build wait
  for it); a build that failed for the current original is not tried again this session; a file built for an item
  deleted meanwhile is removed (`_canon_orphan`). `.apng` files are accepted like `.png`; a PNG with a stray `acTL`
  but no animation frames loads as its default image.
* Thumbnail keys of pictures made from a video (`meta.hash = "<sha256>:anim"`) are hashed again, so the video map of
  the same file keeps its own thumbnail.
* Decoders: `AnimDecode` (GIF in GDScript, APNG rebuilt frame by frame, animated WebP frame wrapping), muxer
  `AnimWebP.Writer`, conversion and memory plan `AnimBuild`, runtime object `AnimFrames` (textures + delays,
  `frame_at(t)` loops forever). `LibImport.load_image` returns frame 0 of every animated format (so stills,
  thumbnails, remote media and RichImage paths work; animated WebP used to fail completely).
* `request_anim(id, max_side, cb)`: worker decode in up to 4 parts, the side capped per category (`ANIM_SIDE_CAPS`),
  at most 240 frames and about 48 MB per picture (`AnimBuild.plan`: frames thinned first while >= 8 fps remain, then
  smaller). Cache key `id|blend hash|side`; the bytes count in `library_texture_budget_mb` with the pictures (one LRU,
  `_evict_budget`); frames something still holds (the `AnimFrames` or one of its textures) are never dropped;
  `drop_unused_textures` sweeps them too.
* Blend per picture: `meta.blend = {mode: normal|screen|multiply|key, color, tolerance, softness}` (`ImageBlend`).
  BAKED into the pixels on workers (bake → `fix_alpha_edges` → mipmaps), so map, TV, thumbnails and UI agree.
  Thumbnail cache keys of a blended picture carry the blend hash (`_thumb_key`); textures, frames and thumbnails
  follow `set_blend`.
* Picture category `effect` (condition / spell art) next to `token` and `portrait`; Library rail entry "Effects".

## Conditions entry and "Remove background …" (token art B2, `conditions/ui/`)

* The Library holds pictures, sounds, assets and textures, no assignments: the condition manager moved to the
  Compendium (type "Conditions", see `compendium/README.md`). `App.navigate("library", {kind: "conditions"})` leads there.
* The item detail of a picture (`image` / `handout`) has **Remove background …** (`BlendDialog.library_button`): the
  blend editor of `conditions/ui/blend_dialog.gd` (Normal, Brighten, Multiply, Remove colour with eyedropper, tolerance,
  softness; preview baked with `ImageBlend` on a checkerboard and a dark and a light map tile; saved with
  `Library.set_blend`). Pictures over 2048 px cannot get a blend there (baking them would freeze the map on load).
* Packages: a picture's blend travels in the manifest's media info (`blend`) and is set on the NEW library item on
  import (an existing duplicate is left as it is); animated pictures go as their original file.

## What a document save costs, and why it stays on the main thread (performance package 5, December 2026)

Measured with `tools/perf.sh res://tests/review_perf_save_load.gd 300 P5_PARTS=save` (every part alone, three runs):

| | stress map (4000 objects, 1.8 MB) | ordinary map (200 objects, 100 KB) |
|---|---|---|
| copy of the document (`duplicate(true)`) | 6.1 to 7.1 ms (the second of three rounds in every run: 14.6 to 14.8 ms) | 0.6 to 1.0 ms |
| JSON text (`JSON.stringify`) | 23.7 to 26.3 ms | 1.5 ms |
| bytes (`to_utf8_buffer`) | 0.9 to 1.4 ms | 0.05 ms |
| disk (`Store.write_bytes`: temporary file, check, rename) | 0.5 ms | 0.3 ms |
| `Library.save_doc` whole | 25.4 to 26.9 ms | 1.8 to 1.9 ms |
| collection index (`Library.flush`) | 0.6 to 0.7 ms | 0.6 to 0.7 ms |
| map editor autosave, main thread | 31 to 36 ms | 3.6 to 7.3 ms |

* The disk is not the cost, the JSON text is. An autosave comes two seconds after the last edit and never while a mouse
  button is held. The frame that holds it is long on the very large map: 33 to 57 ms in the map editor (measured in
  the middle of a camera pan with no button held: 54 autosaves in six runs, 53 of them over 33 ms), 17 to 32 ms in
  the scene editor, 15 to 17 ms on an ordinary map. In the 180 frames after an autosave 0 to 1 frames were over 33 ms.
* **A costly autosave waits for a calm moment** (`MapEditorView._autosave_waits`, both editors). When the last
  autosave blocked the window for `AUTOSAVE_SLOW_MS` (8 ms) or more and something moves (`App.is_calm()` is false: a
  pan, a zoom, a glide, the pointer), the timer looks again every 0.3 s. Data first: at most `AUTOSAVE_CALM_SEC` (3 s),
  never past `AUTOSAVE_MAX_SEC` after the first unsaved change, never for the retry after a failed save, never while
  the editor is hidden, and Save, leaving the view, closing the map and quitting write at once as before. A map whose
  autosave is fast never waits. Measured (`old` = the wait switched off, in turns inside each run, three runs): with a
  pan of 3.5 s after the edit the autosave fell into the pan 18 of 18 times before and 0 of 18 after (pan frames over
  33 ms: 8 / 6 / 7 before, 2 / 0 / 0 after; it is written 4.2 to 4.3 s after the edit instead of 2.0 s). A pan longer
  than five seconds still gets the long frame, 5.2 s after the edit: the limit is kept on purpose.
  Tests: `tests/autosave_calm_test.gd`. Driver: `tools/perf.sh res://tests/review_perf_autosave_pan.gd 420 F2_PARTS=ed,se`.
* **Decision:** the document write stays synchronous. Moving the text and the write of a copy to a worker would take
  about 25 ms off one frame per autosave on a very large map and nothing noticeable on an ordinary one. It would make
  the file on disk lag behind `save_doc()` for every reader that opens the file by its path (`Library.doc_path`: the
  MD5 that notices outside edits, the scene migration, sync, packages, the thumbnail worker, Play's live reload), and
  each of them would need to wait for the newest write first. One forgotten wait can lose an edit; that risk is not
  worth one frame. Whoever builds it later: a revision per path so an older write never lands after a newer one
  (`_claim_save` does that for the index), the editor stays "unsaved" until the write it asked for is confirmed, quit
  and `load_doc` / `doc_path` wait, and the files must be byte for byte what `Store.write_json(path, doc, false)` writes.
* What did get cheaper is the **scene editor's** autosave (55 ms → 10.5 ms on that map): its cost was the comparison
  with the map file, not the write (map/README, "`MapOverlay.native_first`").
