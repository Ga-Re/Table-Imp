# market/ — Marktplatz, Quellen-Adapter, Download-Manager

| Datei | Inhalt |
|---|---|
| `downloads.gd` | Autoload `Downloads`: persistente, fortsetzbare Warteschlange (`<workspace>/market/downloads.json`) |
| `dl_engine.gd` `MarketDlEngine` | Zustandsmaschine für EINEN Download (blockierend, läuft im Worker-Thread; testbar über Fake-Transport) |
| `dl_proto.gd` `MarketDlProto` | reine HTTP-Helfer: URL, Redirect, Range / Content-Range, Retry-After, Backoff, Dateinamen |
| `dl_transport.gd` `MarketHttpTransport` | blockierender HTTPClient-Transport (TLS, Timeouts) |
| `sources.gd` `MarketSources` | Quellen laden / speichern (eine Datei je Quelle), eingebaute Standardquellen, API-Schlüssel (App-Einstellungen) |
| `source_file.gd` `MarketSourceFile` | Dateiformat einer Quelle ↔ Deskriptor, feste Einträge → Pakete |
| `rules.gd` `MarketRules` | Kategorien, Inhaltsarten, Biome, `defaults` / `rules` |
| `repo.gd` `MarketRepo` | GitHub-Repository voller Quellen-Dateien |
| `sources_page.gd`, `unpack_dialog.gd` | Tab „Quellen“, Frage „Was liegt in welchem Ordner?“ |
| `adapters.gd` `MarketAdapters` | Parser je Adaptertyp → normalisierte Pakete (ohne IO) |
| `json_path.gd` `MarketPath` | JSON-Pfad- und Vorlagen-Engine für `json_map` |
| `pkg.gd` `MarketPkg` | normalisiertes Paket-Schema, Lizenz-/Preis-/Provenienz-Helfer |
| `listing.gd` `MarketListing` | Abruf über `Http` mit Platten-Cache (TTL + bedingtes GET), robots.txt für HTML-Seiten |
| `thumbs.gd` `MarketThumbs` | Vorschaubild-Lader (Platten-Cache, max. 8 parallel, 4 je Website); SVG aus dem Netz nur nach `svg_check()` (wohlgeformt, Größe begrenzt), alle Pool-Tasks werden eingesammelt |
| `audio_preview.gd` `MarketAudioPreview` | Audio-Vorschau (MP3 wird in eine temporäre Datei gestreamt) |
| `folder_watch.gd` `MarketFolderWatch` | Ordner-Überwachung für Browser-Downloads (reine Zustandslogik) |
| `credits.gd` `MarketCredits` | „Quellenangaben exportieren“ (Markdown) |
| `piwigo.gd` `MarketPiwigo` | Piwigo-Galerien (FA Live Gallery): Gast-API-URLs, Alben/Bilder/Tags parsen, Kategorie/ppc/Footprint, Album-Pakete (Welle 6) |
| `fa_shop.gd` `MarketFaShop` | Forgotten-Adventures-Shop: Store-API-Produkte + `downloadGroups` (Versionen), Patreon-Dateien (Welle 6) |
| `gallery.gd` `MarketGallery` | Galerie-Bereich der Ansicht: Albumbaum, ItemList-Raster (virtualisiert), Suche, Mehrfachauswahl, Download (Welle 6) |
| `../extensions/ext_market.gd` `ExtMarket` | Kategorie „Erweiterungen“: eigener Bereich wie eine Galerie, keine Quelle (`extensions/README.md`) |
| `../art/art_market.gd` `ArtMarket`, `../gen/list_market.gd` `ListMarket` | Kategorien „Bildstile“ und „Generator-Listen“, ebenso aus dem Repository der App (`MarketView.PANELS`) |
| `market_view.gd`, `market_card.gd`, `source_dialog.gd`, `downloads_panel.gd` | Ansicht `market` |

## Normalisiertes Paket (`MarketPkg.make`)

```
{id: "<source_id>:<native_id>", source_id, source_name, title, author, description,
 thumbnail_url, preview_urls[], page_url,
 download_urls: [{url, filename, size, sha256, mime, requires_login, label, name, description, type}],
 alternatives, download_via_browser,
 license: {spdx, name, url, attribution_text},
 tags[], content_types[map|token|object|tileset|sound|music|light|pack],
 price: {amount, currency} | null, size, version, updated, installed_version,
 audio_preview_url, detail_url, requires_login}
```

### Mehrere Dateien je Paket (Welle 5)

* Jede Datei trägt ihren echten Dateinamen (`filename`), einen Anzeigenamen der Quelle (`label`, `name` =
  label oder Dateiname), Größe, Typ (`type`: `image|audio|video|archive|pack|vtt|document|other`,
  `MarketPkg.file_type_of`) und eine kurze Beschreibung (`description`), soweit die Quelle sie liefert.
* `alternatives: true` (Paket) = die Dateien sind derselbe Inhalt in anderen Formaten/Größen; ohne Flag
  gelten Dateien mit gleichem Grundnamen (`icons.svg.zip` / `icons.png.zip`) als Alternativen. Davon wird
  nur die erste vorausgewählt (`MarketPkg.default_selection(pkg, installed)`), bereits installierte nicht.
* Detailansicht: Dateiliste mit Kontrollkästchen, „Alle“ / „Keine“ / je Dateityp / „Nicht installiert“,
  Live-Status je Datei, „Die restlichen N Datei(en) holen“, wenn ein Teil installiert ist.
* `Downloads.enqueue_package` legt je Datei einen eigenen, benannten Auftrag an (`group` = Paket-ID).
  Der Download-Tab zeigt sie als ein aufklappbares Paket mit Gesamtfortschritt und Gruppenaktionen;
  jede Datei behält Pause / Fortsetzen / Wiederholen. Bilder/Audio/Videos/Archive eines Pakets mit mehreren
  Dateien landen in einer eigenen Bibliothekssammlung (Name = Pakettitel, wiederverwendet beim Nachladen),
  einfache Mediendateien behalten ihren Dateinamen (bzw. den Namen der Quelle). Dokumente (PDF …) bleiben
  im Download-Ordner.
* `<workspace>/market/installed.json`: je Paket `items: {file_key: {filename, url, size, date, version}}`
  und `collection`; `Downloads.installed_files(id)`, `missing_files(pkg)`, `is_file_installed(id, file)`.
* Nur http(s)-Dateien sind direkte Downloads (ein lokaler Test-Index löst relative Links zu lokalen Pfaden auf).

### Nur-Browser-Downloads (`download_via_browser`)

Manche Hosts lassen nur Browser zu (Cloudflare-Bot-/Hotlink-Schutz, z. B. Tabletop Audio: HTTP 403 mit
HTML). Das wird **nicht** umgangen (kein falscher User-Agent / Referer). Stattdessen:
* Quellen-Flag `"download_via_browser": true` (Tabletop Audio ab Werk) – und automatisch für JEDE Quelle,
  wenn ein Download mit 401/403 + HTML oder einer Cloudflare-Challenge (429/503 + `cf-mitigated`)
  beantwortet wird (`MarketDlProto.is_browser_only`).
* Der Auftrag geht in den Zustand `browser`: die Datei-Adresse wird im Standardbrowser geöffnet, der
  Download-Ordner (+ Eingangsordner) wird beobachtet; sobald die erwartete Datei (auch „name (1).mp3“)
  fertig ist, wird sie wie ein App-Download importiert (Provenienz, Lizenz, installiert).
* Download-Tab: „Wartet auf den Browser-Download …“ mit „erneut öffnen“ und „abbrechen“; die Detailansicht
  erklärt es in einem Hinweis, die Hörprobe wird zu „Im Browser anhören“.

`price == null` heißt „unbekannt“, `amount == 0` „Kostenlos“. Pakete ohne direkt ladbare
`download_urls` (oder mit `requires_login`) werden nur im Browser geöffnet; die
Ordner-Überwachung bietet danach den Import mit Zuordnung an.

## Quellen: eine Datei je Quelle

Jede Quelle ist eine JSON-Datei in `<workspace>/market/sources/<id>.json` (`MarketSourceFile`). Sie darf von Hand
angelegt, bearbeitet und weitergegeben werden (Tab „Quellen“: hinzufügen, ablegen per Drag & Drop, Ordner öffnen).
Beispiele: `examples/source.example.json`, `examples/entry.example.json`.

| Feld | Bedeutung |
|---|---|
| `name`, `link`, `description`, `author`, `image` | Kopf der Quelle |
| `license` | Text (`"CC BY 4.0"`) oder `{name, spdx, url, attribution_text}`; gilt, wenn ein Eintrag keine eigene nennt |
| `api_key` (true/false), `api_key_link`, `api_key_header` | braucht die Quelle einen Schlüssel? Der Schlüssel selbst steht NIE in der Datei |
| `login_required`, `free`, `gallery` | nur im Browser ladbar · kostenlos ohne Preisangabe · eigener Katalog unter „Galerien“ |
| `fetch` | optional: Live-Abruf `{type, url, …}` mit den Feldern des Typs (siehe unten) |
| `defaults` | `{type, biome, tags}` für alles, was nichts Eigenes angibt |
| `rules` | `[{if, in, type, biome, tags, unpack, hide}]`: `if` = Wörter oder regulärer Ausdruck (ohne Groß/Klein), gesucht in Titel, Schlagwörtern und Beschreibung (`in`: `title`, `tags`); die erste passende Angabe je Feld zählt |
| `unpack` | `[{files, as, grid_px, tags}]`: was in welchem Ordner eines Archivs liegt (`library/lib_unpack.gd`) |
| `entries` | feste Einträge `[{title, type, biome, image, images, link, download, license, price, tags, author, version, unpack}]`; `download` = Adresse, `{url, label, size, sha256, login_required}` oder Liste davon; relative Adressen gelten ab der Datei |

* **`type`** (Kategorie): `map` · `texture` / `tileset` · `object` · `token` · Designs: `handout`, `frame`, `room`, `theme` ·
  `sound`, `music` · `light`, `pack`. Übliche Wörter auf Englisch und Deutsch gehen auch (`MarketRules.TYPE_WORDS`).
* **`biome`**: `forest plains mountain desert snow swamp water cave dungeon city interior castle volcano planar` oder ihr Name;
  ohne Angabe errät die App es aus Titel und Schlagwörtern.
* **`as`**: `map texture terrain pattern path roof object token portrait handout frame prefab music ambience sfx auto skip`.
  `files`: `*` steht für beliebig viele Zeichen (auch `/`); ohne `/` zählt nur der Dateiname; die erste passende Regel gilt.
* `<workspace>/market/sources.json` enthält nur noch den Zustand der App: Reihenfolge, ausgeschaltete Quellen, GitHub-Repositorys.
  Die Liste älterer Versionen wird einmal aufgeteilt und bleibt als `sources-v1.json` liegen. Nicht lesbare Dateien werden
  im Tab „Quellen“ genannt und nie gelöscht.

### GitHub-Repository als Quelle (`MarketRepo`)

Adresse `besitzer/repo` oder `https://github.com/besitzer/repo/tree/zweig/ordner`. Alle `.json`-Dateien darin (höchstens 300,
je 1 MB) werden gelesen: Quellen-Dateien werden Quellen, einzelne Einträge (oder Listen von Einträgen) landen gesammelt in
einer Quelle mit dem Namen des Repositorys. Eine Abfrage an die GitHub-API, danach nur geänderte Dateien; „Aktualisieren“ von
Hand, sonst einmal am Tag beim Öffnen des Marktplatzes. Kopien: `market/sources/<repo id>/`, schreibgeschützt.
Sicherheit: nur Web-Adressen, keine zusätzlichen Header, die Kennung trägt immer das Repository (keine Datei kann eine andere
Quelle samt gespeichertem API-Schlüssel ersetzen).

### Entpacken

ZIP, 7z und RAR (4 und 5) werden gelesen (`library/lib_archive.gd`); 7z und RAR packt ein Programm des Systems aus (bsdtar,
sonst ein installiertes 7-Zip). Passwortgeschützte Archive und – ohne 7-Zip – mehrteilige RAR-Dateien nennt die App als Fehler.

Nach dem Download gelten: Antwort des Nutzers → `unpack` des Eintrags → einer Regel → der Quelle. Passt keine Regel, fragt
die App (Zustand `review`, `MarketUnpackDialog`, `Downloads.finish_review`); die Antwort kann in der Quellen-Datei gemerkt werden.
Pakete mit `dmc_package.json` und reine Dungeondraft-/VTT-Archive kommen ohne Frage aus. Farbschemata (`theme`, `.json`)
installiert `AppLooks.install` (`examples/theme.example.json`).

API-Schlüssel liegen im macOS-Schlüsselbund, ohne Schlüsselbund in den App-Einstellungen (`user://settings.json` → `market_keys`; dort steht sonst nur, für welche Quellen es einen Schlüssel gibt).

## Felder des Live-Abrufs (`fetch`)

Im Folgenden heißen die Felder wie in der App; in der Datei stehen sie unter `fetch`, Kopf-Felder wie oben beschrieben.

### Gemeinsame Felder

| Feld | Bedeutung |
|---|---|
| `id`, `name` | eindeutige Kennung, Anzeigename |
| `type` | `dmc_index` · `rss` · `json_map` · `github_releases` · `html_opengraph` · `manual` |
| `url` | Adresse (Bedeutung je Typ) |
| `enabled` | in „Alle Quellen“ einbeziehen |
| `description`, `homepage` | Hinweistext über dem Raster, Webseite |
| `content_types` | Standard-Inhaltsarten, wenn ein Paket keine nennt |
| `author`, `license {name, spdx, url, attribution_text}` | Standardwerte je Paket; `attribution_text` darf `{title}`, `{author}`, `{page_url}` enthalten |
| `free` | Pakete ohne Preisangabe gelten als kostenlos |
| `requires_login` | Downloads nur im Browser (Anmeldung / Kauf) |
| `ttl` | Cache-Dauer der Liste in Sekunden (Standard: RSS 1 h, sonst 6 h, HTML-Seiten 7 Tage) |
| `needs_key`, `key_header`, `key_help_url` | API-Schlüssel nötig; optionaler Header, z. B. `Authorization: Token {key}` |
| `headers` | zusätzliche Request-Header (`["Accept: application/json"]`) |

### `dmc_index` — Table-Imp-Paketindex

Statische JSON-Datei (z. B. auf GitHub Pages), siehe `examples/dmc_index.example.json`.

```json
{"dmc_index": 1, "name": "…", "homepage": "…", "updated": "ISO 8601", "next": "page2.json",
 "packages": [{
   "id": "…", "title": "…", "author": "…", "description": "…", "version": "1.2.0", "updated": "…",
   "thumbnail_url": "…", "preview_urls": ["…"], "page_url": "…",
   "license": {"spdx": "CC0-1.0", "name": "…", "url": "…", "attribution": "…"},
   "tags": [], "content_types": ["map"], "price": {"amount": 0, "currency": "EUR"},
   "downloads": [{"url": "…", "filename": "…", "size": 123, "sha256": "…",
                  "format": "zip|dungeondraft_pack|file", "label": "…", "requires_login": false}],
   "manifest": "https://…/package.json"}]}
```

* `dmc_index` ist die Formatversion (aktuell `1`; höhere Versionen werden abgelehnt).
* Pflicht je Paket: `title` (oder `id`). Alles andere ist optional. Ohne `price` gilt ein Paket als kostenlos.
* Relative Adressen (`thumbnail_url`, `downloads[].url`, `next`, `manifest`) werden relativ zur Index-Adresse aufgelöst.
* `next` verweist auf die nächste Seite des Index („Mehr laden“).
* `sha256` wird nach dem Download geprüft; bei Abweichung wird die Datei verworfen.
* `manifest` (optional) zeigt auf ein einzelnes Paket-Objekt mit denselben Feldern; es wird beim Öffnen der Detailansicht nachgeladen (aktuellste Version / Beschreibung).
* `license` darf auch ein einfacher Text sein (`"license": "CC BY 4.0"`).
* Zum Ausprobieren kann `url` auch ein lokaler Pfad sein (`/Users/…/index.json` oder `file://…`).

### `rss` — RSS 2.0 / Atom

`url` = Feed. Titel, Link, Beschreibung, Datum, Autor, Kategorien (→ Schlagwörter), Vorschaubild
(`media:thumbnail`, `media:content`, erstes `<img>` der Beschreibung, Bild-`enclosure`). Andere
`enclosure`-Anhänge werden Downloads (Audio zusätzlich Vorschau).
`dialect: "itch"` liest `imageurl`, `price`, `currency`, `plainTitle`; Downloads gibt es bei
itch.io nur über die Shop-Seite (`requires_login`), Details kommen aus `<seite>/data.json`; die Dateiliste
(Namen, Größen, Mindestpreis) wird aus der öffentlichen Shop-Seite gelesen (robots.txt erlaubt sie,
`MarketAdapters.parse_itch_uploads`) und als „nur im Browser“ angezeigt.
`page_param` (z. B. `paged`) schaltet Blättern ein, `per_page` = erwartete Einträge je Seite.

### `json_map` — deklaratives Mapping für JSON-APIs

```json
{"id": "tabletop-audio", "type": "json_map", "url": "https://tabletopaudio.com/tta_data",
 "paging": {"type": "none"},
 "map": {"items_path": "tracks", "id": "key", "title": "track_title", "description": "flavor_text",
         "thumbnail": "small_image|large_image", "download_url": "link", "audio_preview": "link",
         "tags": ["track_genre", "tags"], "content_types": "track_type",
         "content_type_map": {"music": "music", "ambience": "sound"}}}
```

* `url` ist eine Vorlage mit `{query}`, `{page}`, `{offset}`, `{per_page}`, `{key}` (Werte werden URL-kodiert).
  `search_url` (optional) wird statt `url` benutzt, sobald ein Suchbegriff eingegeben ist;
  `default_query` gilt bei leerem Suchfeld. Enthält die Vorlage `{query}`, sucht die App serverseitig.
* `files` (mehrere benannte Dateien je Eintrag): `{"path": "assets", "url": "href", "name": "title",
  "size": "bytes", "description": "…", "filename": "…", "sha256": "…", "type": "…"}` (Angaben relativ zu
  jedem Element; zeigt `path` auf ein Objekt aus URLs, werden dessen Schlüssel die Namen) oder eine Liste
  fester Angaben relativ zum Eintrag: `[{"name": "=Original", "url": "image.url"}, …]`.
  `files_alternative: true` markiert sie als Alternativen (Freesound: HQ-MP3/OGG, Pixabay: 1280/640 px).
  Eine `description` mit Platzhaltern (`"{imageinfo[0].width} × {imageinfo[0].height} px"`, Wikimedia Commons:
  „Originaldatei“ mit Pixelmaß und MIME-Typ) wird nur angezeigt, wenn alle Werte vorhanden sind
  (`MarketPath.render_complete`).
* `paging`: `{"type": "none"}` · `{"type": "page", "start": 1, "per_page": 24}` · `{"type": "offset", "per_page": 30}`.
* `map`-Felder: `items_path`, `sort_by`, `id`, `title`, `title_strip_prefix`, `author`, `description`,
  `thumbnail`, `previews`, `page_url`, `version`, `updated`, `tags`, `size`, `content_types`,
  `content_type_map` (Stichwort → Inhaltsart), `price`, `price_minor_unit` (Zahl oder Pfad; 499 + 2 → 4,99),
  `currency`, `license_name`, `license_url`, `license_spdx`, `attribution`, `download_url`,
  `download_filename`, `download_size`, `download_sha256`, `download_label`, `audio_preview`.
* Feldangaben (`MarketPath`):
  * `a.b.c` verschachtelte Schlüssel, `a[0].b` / `a.0.b` Listenindex (negativ = von hinten)
  * `a.*.name` alle Elemente einer Liste (oder Werte eines Objekts) → Liste
  * `a|b.c` Alternativen: der erste nicht leere Wert
  * `"=fester Text"` Konstante
  * `"https://x/{id}/datei.zip"` Vorlage; `{name}` ist ein Pfad im Eintrag
  * eine Liste von Angaben (`["categories.*.name", "tags.*.name"]`) wird zusammengeführt (Listenfelder) bzw. liefert den ersten Treffer (Textfelder)
* Vorlagen im Dialog „Quelle hinzufügen“: WooCommerce Store API, WordPress-Beiträge, Tabletop Audio,
  Wikimedia Commons, Freesound, Pixabay.

### `github_releases`

`url` = `besitzer/projekt` oder eine GitHub-Adresse. Jedes Release ist ein Paket, `assets[]` sind
die Downloads (Name = Asset-`label`, sonst Dateiname), `digest: "sha256:…"` wird zur Prüfsumme. Ohne angehängte Dateien wird das
Quelltext-Zip angeboten. Optionaler Token (API-Schlüssel) hebt das Limit von 60 Abfragen/Stunde.

### `html_opengraph`

`urls` (Liste) und/oder `url`: jede Seite wird über `og:title`, `og:image`, `og:description` zu
einer Karte; direkte Links auf `.zip`, `.dungeondraft_pack`, Audio-/Video-Dateien werden Downloads, Textlinks
auf Bilder/PDFs ebenfalls (verlinkte Vorschaubilder nicht); der Linktext wird zum Dateinamen, `title` zur Beschreibung;
Lizenz aus `rel="license"` bzw. dem OpenGameArt-Markup. Vor dem Abruf einer HTML-Seite wird die
`robots.txt` des Hosts geprüft.

### `manual`

Lesezeichen-Karte, die `url` im Browser öffnet. Optional `downloads: [{url, filename, label, description, size, sha256, type}]`
für statische, frei ladbare Dateien (z. B. das game-icons.net-Archiv), `alternatives: true` für Formatvarianten.
Im Dialog: eine Datei pro Zeile als `Adresse`, `Name | Adresse` oder `Name | Adresse | Beschreibung`
(`MarketSourceDialog.parse_download_lines` / `format_download_lines`).

## Etikette

* ehrlicher User-Agent (`TableImp/x.y`), höchstens 1 Listen-Abfrage pro Sekunde und Host
* Listen-Cache auf Platte (`<workspace>/cache/market/listings`) mit TTL und `If-None-Match` / `If-Modified-Since`;
  bei Netzfehlern wird der gespeicherte Stand gezeigt
* nur dokumentierte Feeds / APIs; keine automatisierten Anmeldungen, Cookies, Käufe oder Paywall-Downloads —
  dafür gibt es „Im Browser öffnen“ + Ordner-Überwachung
* nichts wird gespiegelt; Lizenz und Namensnennung werden je Bibliothekseintrag gespeichert und lassen sich
  über „Quellenangaben exportieren“ als Markdown ausgeben

## Download-Manager (`Downloads`)

Zustände: `queued → downloading → verifying → (importing) → done`, außerdem `paused`, `failed`, `canceled`.
Max. 3 gleichzeitig, 2 je Host. Teil-Datei `<ziel>.part` + `<ziel>.part.json` (URL, ETag, Last-Modified, Größe);
Fortsetzen mit `Range` + `If-Range`, Antwort 200 statt 206 → Neustart von vorn; Weiterleitungen werden von Hand
verfolgt (nie https → http; fremde Hosts bekommen keine Zusatz-Header); 408/425/429/5xx → erneuter Versuch mit
exponentiellem Backoff bzw. `Retry-After`; SHA-256 wird gestreamt geprüft. Nach einem Neustart laufen wartende und
unterbrochene Downloads weiter, angehaltene bleiben angehalten.


## Welle 6

### Tabletop Audio (Browser-Übergabe über die Seite)
* Paket-ID = Zahlenpräfix des Datei-Links (`map.id: "link"`, `id_regex: "(\\d+)_"`); `legacy_id` (alter `key`)
  → `Downloads.migrate_legacy_ids(pkgs)` übernimmt alte installed-Einträge nur, wenn die Datei passt.
* Quellenfelder `browser_page_url` (Vorlage, `{nums}` = Zahlenpräfixe mit `&`), `browser_hint`, `browser_note`,
  `contact_email`: der Browser öffnet die offizielle Teilen-Seite (mehrere Tracks = EIN Tab), dort „Save“;
  der Ordner-Watcher übernimmt die Datei. „Warum?“-Fold + vorbereitete Mail an den Betreiber (`mailto:`).
* Sonde: eine markierte Quelle (`download_via_browser`) ist browser-only, außer der Host hat die App innerhalb
  von `BROWSER_HOST_DAYS` zugelassen. Höchstens EINE Anfrage je Host und Woche, nur beim Start eines Downloads
  (der Download selbst ist die Sonde); `browser_probes` in `downloads.json`. Patreon wird nie angefragt
  (`NEVER_PROBE_HOSTS`, Quellen-Flag `no_probe`).

### Mehrfachauswahl im Raster
⌘/Strg-Klick schaltet Karten um, Umschalt-Klick wählt einen Bereich; „Herunterladen (n)“ →
`Downloads.enqueue_packages(pkgs)`: Einzeldatei-Pakete teilen sich eine Gruppe (`batch:…`, keine
Paket-Sammlung), browser-only Quellen mit Seitenvorlage öffnen eine Seite für alle.

### Piwigo-Quellen (`type: "piwigo"`, FA Live Gallery)
Deskriptor: `url` (Galerie), `root_albums`, `per_page`, `album_rules [{root | path_prefix, category, ppc, tile_cells}]`,
`license_confirm`, `license_notice`. Im Raster eine Karte, die den Galerie-Bereich öffnet. Nur Gast-Methoden
(`categories.getList/getImages`, `images.search`, `tags.getList/getImages`); Cache: Alben/Tags 7 Tage, Bilder 24 h,
Suche 1 h; Vorschaubilder nur die statischen `square`-Derivate. Bild-Paket `<sid>:<image id>`, Datei-Schlüssel
`pwg:<id>`, `import: {category, meta: {ppc, footprint, tile_cells}, tags}`, `alias_package`. Download der Auswahl:
`MarketPiwigo.album_package(source, "album:<id>", name, images)` → eine Gruppe, Sammlung „Forgotten Adventures – <Album>“.

### FA-Karten-Pakete (`type: "fa_shop"`)
`url` = Store-API-Vorlage, `groups_url` = Seite mit `const downloadGroups` (Versionen/Datum), `gallery_url`.
Jede Datei ist ein Patreon-Link: `browser`, `name_unknown`, `match_tokens`, `expect_exts`, `key` (ohne Version),
`version`, `requires_login` für Unterstützer-Dateien. Kostenlose Pakete bekommen beim Öffnen der Details die
Einzeldateien des gleichnamigen Live-Gallery-Tags als direkte Dateien (`direct: true`, `mixed_files`).

### Neue Datei-/Paketfelder
Datei: `key`, `version`, `browser`, `direct`, `optional` (nicht vorausgewählt), `name_unknown`, `match_tokens`,
`expect_exts`, `import`, `alias_package`, `provenance`. Paket: `group_always`, `collection_title`, `no_probe`,
`patron_only`, `mixed_files`, `links [{label, url}]`, `license_confirm`, `license_notice`, `open_source`, `legacy_id`.

### Downloads – neue API
`enqueue_packages(pkgs, auto_import) -> PackedStringArray`, `probe_state(host) -> "ok"|"blocked"|"due"`,
`set_probe(host, ok|null)`, `probe_record(host)`, `file_needs_browser(pkg, file)`, `file_update(pkg_id, file) -> String`,
`updated_files(pkg)`, `installed_file_keys(source_id)`, `migrate_legacy_ids(pkgs)`, `assign_browser_file(job_id, path)`,
`ambiguous_files()`, `pending_opens()`, `static browser_target(job)`, `static unknown_score(name, tokens)`,
`static pick_unknown_job(name, mtime, jobs)`, `static norm_name(text)`; Signale `browser_file_ambiguous(path, job_ids)`,
`browser_host_allowed(host)`; Variablen `probe_enabled`, `open_spacing_ms`.
MarketPkg: `selectable_files`, `file_via_browser`, `url_id`, `browser_page_for`, `render_browser_page`.
