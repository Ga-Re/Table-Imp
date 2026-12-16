# LegendKeeper als Sync-Ziel – Entwurf

Stand 2026-12-16. Entscheidungen des Nutzers sind mit „(Nutzer)“ markiert; alles andere ist ein Vorschlag von Claude
(„(Claude)“) und darf beim Planen begründet geändert werden.

## Absicht

LegendKeeper (Web-App für Welten-Wikis mit Karten) soll ein vollwertiges Gegenstück zu Table Imp werden: Notizen, Wiki-
Seiten und Weltkarten werden in einem LegendKeeper-Projekt gepflegt und gelesen, ohne doppelte Arbeit. Es ist ein
weiteres Sync-Ziel neben Cloud-Ordner, WebDAV, GitHub, Notion und Joplin (`sync/notes_sync.gd`, `PROVIDERS`).

Der Katalog für Hive Workshop (Icons/Sounds) ist zurückgestellt (Nutzer) und nicht Teil dieses Entwurfs.

## Ziele

1. **Zweiwege-Abgleich** der Notizen wie bei Notion und dem Cloud-Ordner, inkl. Konfliktdialog, Papierkorb und
   automatischem Abgleich (Nutzer).
2. **Umfang wie bei den anderen Zielen** (Nutzer): derselbe Aufbau (`SyncLayout`: Inbox, Notes, NPCs, Sessions/S03 …,
   eigene Notiz-Ordner darunter) und dieselbe Eingrenzung (alles / Kampagne / Schlagwort). In LegendKeeper wird jeder
   Ordner eine Seite, die Notizen darunter ihre Unterseiten.
   **Neu für ALLE Sync-Ziele** (Nutzer): ein Ziel, das auf eine Kampagne eingegrenzt ist, nimmt auch das Wiki der Welt
   dieser Kampagne mit (Notizen mit `dmc_world` = Welt der Kampagne, `Wiki.is_page`), bei LegendKeeper zusätzlich ihre
   Weltkarten. Bisher fehlte das Welt-Wiki (`NotesSync._scoped_locals` prüft nur `campaign`). Ziele mit
   Schlagwort-Eingrenzung bleiben wie heute.
3. **Wiki-Felder und Beziehungen als LegendKeeper-Felder** (Nutzer): die Felder einer Wiki-Seitenart (`Wiki.KINDS`,
   z. B. Beruf, Haltung, Zustand) und ihre Beziehungen (`Wiki.RELATIONS`, z. B. „Lebt in“) erscheinen in LegendKeeper in
   der Feldleiste der Seite; Beziehungen sind echte Verweise auf die andere Seite. Änderungen dort kommen zurück.
4. **GM-Kästen `> [!gm]` werden geheime Blöcke** (`secret`) (Nutzer); zurück werden sie wieder `> [!gm]`.
5. **Bilder werden hochgeladen** in die Projekt-Bilder (Nutzer); in LegendKeeper eingefügte Bilder kommen in den
   `attachments/`-Ordner der Notiz (wie bei Notion über `SyncAttach`).
6. **Vorhandene Seiten werden alle übernommen** (Nutzer): Verschachtelung → Ordner; was nicht in den Aufbau passt,
   landet im Eingang (Inbox), wie beim Cloud-Ordner.
7. **Alle Reiter einer Seite sind in der Notiz sichtbar** (Nutzer, ersetzt die frühere Wahl „nur erster Text-Reiter“):
   der erste Text-Reiter ist der Notiztext, jeder weitere Reiter erscheint darunter als Abschnitt mit seinem Namen als
   Überschrift. So sieht man in Table Imp, was die Seite noch enthält, und kann es dort löschen.
8. **Weltkarten gleich mit** (Nutzer): Kartenbild + Orte als Pins, jeder Pin verweist auf seine Ortsseite. Regionen und
   Routen nicht (Nutzer).
9. **Neue Pins aus LegendKeeper werden Orte** (Nutzer): zeigt der Pin auf eine Seite, wird diese seine Ortsseite, sonst
   entsteht eine neue Ortsseite im Wiki. Verschobene, umbenannte oder gelöschte Pins ändern den Ort ebenso.
10. **Spielerwissen spielt in LegendKeeper keine Rolle** (Nutzer): alle Pins sichtbar, unabhängig von
    unbekannt/Gerücht/bekannt.
11. **Neue Seiten in Welt-Ordnern werden Wiki-Seiten** (Nutzer): eine Seite, die in LegendKeeper unter dem Ordner einer
    Art einer Welt liegt (z. B. „Eldoria/NPCs“), wird in Table Imp eine Wiki-Seite dieser Welt und Art (`dmc_world`,
    `dmc_kind`), mit dem Steckbrief, soweit vorhanden. Gilt auch für fremde Seiten beim ersten Verbinden.

## Nicht-Ziele

- Regionen, Routen, Reisewerte, Begegnungen, Schleier, Gruppenposition auf der Karte.
- Zeitleisten, Boards, Kalender, Vorlagen, Mitglieder/Rechte von LegendKeeper.
- Kampf-/Spielkarten (`map/`), nur Weltkarten (`Atlas`).
- Hive Workshop.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es „läuft“)

- Inhalt in LegendKeeper geht verloren: ein Block, den Table Imp nicht versteht (Einbettung, Meter, Layout, Infobox,
  Karten-Block …) oder ein weiterer Reiter wird beim Zurückschreiben gelöscht.
- GM-Inhalt wird für Spieler sichtbar (ein `> [!gm]` landet als normaler Text).
- Felder oder Beziehungen einer Wiki-Seite verschwinden beim Rundlauf, oder Table-Imp-Kennungen (`dmc_*`) gehen verloren,
  sodass eine Notiz beim nächsten Lauf doppelt entsteht.
- Ein Abgleich verbraucht so viele Anfragen, dass das Tageslimit von LegendKeeper erreicht wird.
- Der Schlüssel landet in einer Datei im Workspace oder im Repository.

## Rahmen: die LegendKeeper-Schnittstelle (recherchiert 2026-12-16)

Quellen: https://www.legendkeeper.com/developers/ (Guide, Quickstart, Style, SDK) und
https://www.legendkeeper.com/api/v3/openapi.json. Die wichtigsten Punkte:

- REST, Basis `https://www.legendkeeper.com/api/v3/projects/{projectId}/…`, `Authorization: Bearer <key>`.
- Schlüssel **je Projekt**, angelegt unter Projekteinstellungen → Developers → API Keys; nur bei **bezahltem Abo** des
  Projektbesitzers (sonst `402 PAID_PLAN_REQUIRED`, Testphase zählt nicht). Rollen `MEMBER` / `ADMIN`.
- **Seiten** = Resources (`id`, `name`, `parentId`, `tags`, `aliases`, `iconGlyph`, `iconColor`, `updatedAt`,
  `documents: [{id, name, type}]`, `properties`). Liste: `GET /resources?parentId=…&cursor=…&limit≤100`, gelöschte
  werden nie gelistet, kein `updatedSince`. Anlegen mit eigener `id` möglich (`^[a-z](?:[0-9a-z]{7}|[0-9a-z]{23})$`).
  Verschieben über `POST /resources/{id}/move`. Löschen ist weich (`DELETE …?cascade=true`, Admin kann wiederherstellen).
- **Reiter** = Documents (`type`: blank | page | board | map | time). Inhalt eines Text-Reiters:
  `GET/PUT …/docs/{docId}/blocks` mit `version` (auch ETag) und `if-match` → `412 VERSION_MISMATCH`.
- **Bausteine statt Markdown**: paragraph, heading(1–6), quote, code, rule, bulletList/orderedList/listItem,
  taskList/taskItem, table/tableRow/tableCell, callout(tone), expand, layout, image(url = Asset-URL), embed, keyValue,
  infobox, meter, resourceCollection, resourceLink, map, secret, textField, `unsupported` (nur lesbar, bleibt nur
  erhalten, wenn er beim Schreiben mit seiner `id` wieder mitgeschickt wird). Text-Läufe mit bold/italic/underline/
  strike/code/link/sub/sup/color/highlight; `mention: {resourceId, documentId?, text?}`; `break`.
- **Felder der Seite** (Feldleiste): `…/resources/{id}/properties`, Arten u. a. `keyValue` (Zeilen `{id, key, content|text}`,
  `content` darf Mentions enthalten), `resourceLink`, `textField`, `image`; `isHidden` = nur Admins.
- **Karten**: Reiter `type: map`, Bild über `PATCH …/docs/{docId}` mit `{mapImage: {assetId}}`; Pins = Features
  (`…/docs/{docId}/features`): `type: pin`, `name`, `pos: [lat, lng]` (Pixel → `[-y/2^z, x/2^z]`,
  `z = ceil(log2(max(w,h)/256))`), `uri: lk://resources/<id>`, `iconGlyph`, `iconColor`, `updatedAt`.
- **Bilder**: `POST /assets/uploads` (contentType jpeg/png/gif/webp, contentLength, contentHash) → `PUT` an die signierte
  URL → `POST /assets/images` → Asset mit `url`.
- **Grenzen**: 120 Schreib-/300 Anfragen pro Minute, 3.000 Schreib-/6.000 Anfragen pro Stunde, 60.000 pro Tag je
  Schlüssel; 12.000 pro Stunde je Projekt; `429` mit `Retry-After`, Header `X-RateLimit-*`. Anfragekörper ≤ 1 MB.
  Kein Webhook, kein Änderungs-Feed.
- **Nicht dokumentiert** (beim Bau als Erstes ausprobieren, siehe Risiken): ob ein Schreiben der Bausteine das
  `updatedAt` der Seite ändert; Größengrenze `DOCUMENT_TOO_LARGE`; Höchstgröße eines Bildes; ob `PUT` ohne `if-match`
  ohne Prüfung schreibt.

## Lösungswege

- **A) Eigener Anschluss in Table Imp nach dem Muster des Notion-Anschlusses** – gewählt (Nutzer). Ein neuer
  `SyncProvider`, ein Umwandler Markdown ↔ Bausteine und ein Karten-Abgleich als zweiter Schritt desselben Laufs. Läuft
  ohne Zusatzprogramme und nutzt Engine, Konfliktdialog, Papierkorb, Bilder-Abgleich und Schlüssel-Ablage.
- B) Das offizielle TypeScript-SDK über ein Hilfsprogramm – verworfen: bräuchte Node.js beim Nutzer oder in der App.
- C) Über Export-/Import-Dateien (JSON / .LK) – verworfen: kein laufender Abgleich, passt nicht zu „beide Richtungen“.

## Entwurf

### 1. Sync-Ziel und Einrichtung

- Neuer Eintrag in `NotesSync.PROVIDERS`: `{"id": "legendkeeper", "title": "LegendKeeper", "icon": …}` mit Text und
  `FOLDER_INFO` („Ordner werden verschachtelte Seiten …“), deutsch in `sync/i18n_de.gd` (Claude).
- Formular im `SyncTargetDialog`: Projekt-Link oder Projekt-ID (die App zieht die ID aus dem Link), API-Schlüssel,
  Schalter „Weltkarten mitnehmen“ (an), Anleitung in drei Schritten wie bei Notion (Abo nötig, Schlüssel mit Rolle
  **Admin** anlegen, Link einfügen) (Claude).
- Schlüssel über `SyncSecrets` wie bei Notion/GitHub, nie in Dateien des Workspace (Anti-Ziel).
- `check()`: Projekt lesen, Rolle prüfen; verständliche Meldungen für 401, 402 (Abo), 403 (falsches Projekt / keine
  Admin-Rolle) (Claude). **Admin ist Pflicht** (Claude), weil versteckte Felder (Table-Imp-Kennungen, siehe 3),
  Seiten auf oberster Ebene und das Wiederherstellen Admin brauchen.
- Weltkarten werden nur mitgenommen, wenn das Ziel „alles“ oder eine Kampagne umfasst (dann die Karten ihrer Welt);
  ein Ziel mit Schlagwort-Eingrenzung nimmt keine Karten mit (Claude).

### 2. Seiten und Ordner

- Der entfernte Pfad aus `SyncLayout` wird zur Seitenhierarchie: jeder Pfadteil ist eine Seite, die Notiz die unterste.
  Ordner-Seiten legt der Anschluss selbst an und merkt sie sich in seinem Zustand (`<state dir>`) als Ordner (Claude).
- Eine LegendKeeper-Seite kann zugleich Inhalt und Unterseiten haben. Hat eine Seite Unterseiten **und** Text, ist sie
  beides: ein Ordner und eine Notiz gleichen Namens darin bzw. daneben – genaue Abbildung entscheidet der Bau, Hauptsache
  kein Inhalt geht verloren (Claude).
- Seiten ohne Text-Reiter (nur Karte/Board/Zeitleiste) werden keine Notizen, dienen aber als Ordner, wenn sie Unterseiten
  haben (Claude). Die Karten-Seiten des Karten-Abgleichs (siehe 6) werden nie als Notizen übernommen.
- Erster Text-Reiter = der erste Reiter vom Typ `page`; gibt es keinen, ein `blank`-Reiter (wird beim ersten Schreiben
  zu `page`). Er ist der Notiztext. Eine neue Seite bekommt genau einen Reiter „Main“.
- **Weitere Reiter als Abschnitte** (Nutzer): jeder weitere Reiter wird am Ende der Notiz ein Abschnitt mit einer
  markierten Überschrift (Name des Reiters; die Markierung trägt die Reiter-ID, damit er sich von gewöhnlichen
  Überschriften unterscheidet – Syntax entscheidet der Bau). Darunter (Claude):
  - Text-Reiter: ihr Inhalt, in beide Richtungen wie der Notiztext;
  - Karte, Board, Zeitleiste: ein Platzhalter („Karte in LegendKeeper – hier nicht bearbeitbar“), der Inhalt bleibt
    unberührt.
  - Überschrift umbenennen → Reiter umbenennen; ganzen Abschnitt löschen → Reiter weich löschen (wiederherstellbar).
  - Ein neuer Abschnitt mit gewöhnlicher Überschrift bleibt Text des ersten Reiters; neue Reiter legt Table Imp nicht an.
- **Löschen** einer Notiz in Table Imp (Claude, folgt aus der Wahl oben – alles ist in der Notiz sichtbar): die Seite wird
  weich gelöscht (wiederherstellbar). Hat sie Unterseiten (in Table Imp: Notizen in ihrem Ordner), wird sie nicht
  gelöscht, sondern nur geleert (Text weg, weitere Reiter weg) und bleibt als Ordner stehen – nie `cascade=true`.
  Gelöscht in LegendKeeper → lokaler Papierkorb wie bei den anderen Zielen. Der Schutz der Engine gegen
  Massenlöschung gilt.
- Umbenennen/Verschieben über `PATCH name` bzw. `POST …/move` (Fähigkeiten `rename`, `note_folders`).

### 3. Kennungen und Felder (Frontmatter ↔ Feldleiste)

Der Anschluss meldet `frontmatter: true`: die entfernte Form ist die vollständige `.md` mit `dmc_*`-Frontmatter; der
Anschluss übersetzt sie beim Lesen und Schreiben in LegendKeeper-Daten (Claude):

| Table Imp | LegendKeeper |
|---|---|
| Titel | `name` der Seite |
| `tags` | `tags` der Seite |
| Felder der Wiki-Art (`Wiki.KINDS`) | sichtbares `keyValue`-Feld „Steckbrief“ in der Feldleiste; eine Zeile je Feld, Schlüssel = Feldname in der App-Sprache, Wert als Text (bei Auswahl-Feldern die Beschriftung) |
| Beziehungen (`Wiki.RELATIONS`, `lives_in: ["[[Grauenfels]]"]`) | Zeilen im selben Feld, Wert = Mentions auf die Zielseiten (unbekanntes Ziel: Text `[[Name]]`) |
| `dmc_id`, `dmc_type`, `dmc_world`, `dmc_kind`, `dmc_campaign` … und alle übrigen Frontmatter-Schlüssel | verstecktes (`isHidden`) `keyValue`-Feld „Table Imp“, eine Zeile je Schlüssel, Wert = JSON des Werts |

- Zuordnung Zeile ↔ Feld über die Zeilen-`id` im Zustand, nicht nur über den Schlüssel; benennt jemand eine Zeile in
  LegendKeeper um, bleibt sie dasselbe Feld. Neue Zeilen aus LegendKeeper, die keinem Feld entsprechen, bleiben dort und
  werden nicht gelöscht (Claude, Anti-Ziel).
- Rückweg: Auswahl-Beschriftungen werden in beiden Sprachen erkannt; unbekannter Wert bleibt als Text erhalten (Claude).
- Seiten ohne verstecktes Feld (fremde Seiten) bekommen eine neue `dmc_id`; sie wird beim nächsten Schreiben ins
  versteckte Feld eingetragen.
- **Wiki-Seiten erkennen** (Nutzer, Ziel 11): liegt eine neue Seite unter `<Welt-Ordner>/<Art-Ordner>/` (Ordnernamen
  der Arten in beiden Sprachen, auch eigene Arten der Welt), bekommt sie `dmc_world` und `dmc_kind`; ein vorhandenes
  Feld „Steckbrief“ wird gelesen. Liegt sie nur unter dem Welt-Ordner, ohne Art-Ordner, wird sie eine Wiki-Seite der Art
  „Sonstiges“/Notiz der Welt, je nachdem was `Wiki` dafür vorsieht (Bau). Dieser Schritt braucht die Wiki-Daten
  (Welten, Arten) als Schnappschuss, damit er wie `SyncLayout` im Lauf ohne Autoloads arbeiten kann (Claude).
- Ob die Resource-`id` aus der `dmc_id` abgeleitet wird (eigene IDs erlaubt), entscheidet der Bau (Claude).

### 4. Umwandler Markdown ↔ Bausteine

Eigene Datei nach dem Muster von `sync/notion_md.gd`, reine statische Funktionen, mit Fixtures testbar (Claude):

- Absätze, Überschriften 1–6, Fett/Kursiv/Durchgestrichen/Code/Links, Listen (verschachtelt), Aufgabenlisten, Zitate,
  Codeblöcke, Trennlinien, Tabellen, Bilder ↔ die entsprechenden Bausteine.
- `> [!gm]` ↔ `secret` (Nutzer). Andere Obsidian-Kästen `> [!note|tip|warning|danger …]` ↔ `callout` mit passendem
  `tone`; ein aufklappbarer Kasten `> [!x]-` ↔ `expand` (Claude).
- `[[Titel]]` und `[[Titel|Text]]` ↔ Mention auf die Seite dieser Notiz (Titel → Seiten-ID über den Sync-Zustand);
  Mention auf eine unbekannte Seite → `[[Name]]` (Claude).
- **Alles, was Markdown nicht ausdrücken kann** (embed, meter, layout, infobox, keyValue im Text, map, resourceLink,
  resourceCollection, textField, unsupported, Farben/Hervorhebungen/Ausrichtung …) wird beim Lesen ein Platzhalter mit der
  Block-`id` (z. B. ein HTML-Kommentar `<!-- lk:block b21 -->`); der Original-Baustein liegt im Zustand des Ziels und wird
  beim Schreiben an derselben Stelle mit derselben `id` zurückgegeben. Löscht der Nutzer den Platzhalter, ist der Block
  gelöscht (Claude, Anti-Ziel „Inhalt geht verloren“).
- Block-`id`s bekannter Bausteine werden so weit wie möglich erhalten (unveränderte Blöcke behalten ihre ID).
- Ein Formwechsel des Umwandlers geht über `form_version()` / `repair_form()` wie bei Notion.
- Zu große Seiten (`DOCUMENT_TOO_LARGE`, Körper > 1 MB) werden übersprungen, nie beschädigt, mit Hinweis (wie Notion).

### 5. Bilder

- `attachment_caps()` wie bei Notion (Art `id`), Referenz in der entfernten Form: die Asset-URL bzw. `lk-asset:<id>`.
- Hochladen: PNG/JPEG/GIF/WebP direkt; SVG/BMP/TGA werden vorher in PNG umgewandelt (Claude). Ablage in einem
  Bilder-Ordner „Table Imp“ der Projekt-Bilder (Claude).
- Neue Bilder aus LegendKeeper werden heruntergeladen wie bei Notion.

### 6. Weltkarten und Pins

Läuft als zweiter Schritt im selben Abgleich, nach den Notizen (die Pins brauchen die Seiten-IDs der Ortsseiten).

- Je Weltkarte (`Atlas.world_maps(wid)`) eine Seite im Ordner „Maps“ der Welt bzw. Kampagne (genauer Ort im Baum:
  Bau, Claude) mit genau einem Reiter `map`; das Kartenbild (`asset_id` aus der Bibliothek) wird hochgeladen und als
  `mapImage` gesetzt. Ein geändertes Bild wird neu hochgeladen.
- Jeder Ort (`places`) mit Ortsseite wird ein Pin: `name`, `pos` aus `pos[0..1]` × Bildgröße über die Formel oben,
  `uri: lk://resources/<Seite>`, Symbol (`ICONS` → Font-Awesome-Glyph, Tabelle im Code; unbekannt → Standard) und Farbe.
- Pins ohne Ortsseite (gibt es eigentlich nicht, jeder Ort ist eine Wiki-Seite) werden trotzdem übertragen.
- Zurück:
  - verschobener / umbenannter Pin → Ort ändert Position / Name (Name der Ortsseite folgt wie in der App üblich);
  - neuer Pin mit `uri` auf eine Seite, die eine Notiz ist → neuer Ort mit dieser Seite als Ortsseite; ist die Seite noch
    keine Ortsseite, bekommt sie die Wiki-Art „Ort“ (Claude);
  - neuer Pin ohne Verweis → neuer Ort + neue Ortsseite im Wiki der Welt; die Seite geht beim nächsten Lauf nach
    LegendKeeper und der Pin bekommt seinen Verweis (Claude);
  - gelöschter Pin → Ort verschwindet von der Karte, die Ortsseite bleibt (Claude).
  - Unterkarten (`submap_id`) werden nicht abgebildet (Claude).
- Abgleich je Pin über eine Basis im Zustand (Position, Name, Symbol, Farbe, Seite) wie bei Notizen: nur eine Seite
  geändert → übernehmen; beide geändert → **Table Imp gewinnt**, das Spielprotokoll/die Sync-Meldung nennt es (Claude).
- Änderungen an Orten gehen über die `Atlas`-Schicht (speichert, Undo, andere Kampagnen der Welt werden aufgefrischt).
- Spielerwissen wird ignoriert, alle Pins sichtbar (Nutzer).

### 7. Änderungen erkennen und Grenzen einhalten

- Liste aller Seiten (seitenweise, 100 je Anfrage) mit `updatedAt` als günstiger Vorfilter (`r_mtime`/`r_checked` der
  Engine). Inhalt nur lesen, wenn sich `updatedAt` geändert hat oder die Notiz zur Prüfung dran ist.
- **Risiko:** ob Text-Änderungen das `updatedAt` der Seite verschieben, ist nicht dokumentiert. **Erster Bauschritt**
  (Nutzer stellt ein Test-Projekt im bezahlten Abo mit Admin-Schlüssel bereit): ein kleines Prüfskript klärt die offenen
  Punkte (`updatedAt` bei Text-/Feld-/Reiteränderungen, `DOCUMENT_TOO_LARGE`-Grenze, Bildgröße, `PUT` ohne `if-match`,
  Verhalten neuer Reiter); Ergebnisse kommen in `docs/research/` und in den nachgebauten Server. Schlüssel nur aus einer
  Umgebungsvariable, nie in einer Datei des Repositorys. Falls `updatedAt` nicht reicht: zusätzlich `updatedAt` der Reiter oder die `version` der Bausteine je Lauf
  für einen begrenzten, rollierenden Teil der Notizen prüfen (Budget je Lauf), damit ein Lauf nie das Stundenlimit sprengt.
- Ein gemeinsamer Takt für alle Anfragen hält die Minutenlimits ein; `429` → `Retry-After` abwarten; die
  `X-RateLimit-*`-Header bremsen vorausschauend. Der erste Abgleich eines großen Workspace darf dauern; der Fortschritt ist
  sichtbar, ein abgebrochener Lauf setzt beim nächsten Mal fort (Engine-Zustand) (Claude).
- `POST` mit `Idempotency-Key`, damit ein wiederholter Versuch nach Netzfehler keine Seite doppelt anlegt (Claude).
- Schreiben der Bausteine immer mit `if-match`; `412` → neu lesen und durch die normale Konflikt-Logik (Claude).

### 8. Tests

- Reine Funktionen (Umwandler, Frontmatter ↔ Felder, Pin-Koordinaten, Antworten parsen) mit Fixtures.
- Ein nachgebauter LegendKeeper-Server für Integrations-Tests nach dem Muster von
  `tests/fixtures/notesync_webdav_server.py` (Seiten, Reiter, Bausteine mit Versionen, Felder, Features, Assets, 429).
- Früh: das Prüfskript gegen das Test-Projekt des Nutzers (siehe 7). Den vollständigen echten Test macht der Nutzer
  am Ende. App bauen und volle Testsuite nur auf
  ausdrückliche Bitte.

## Dem Bau überlassen

Dateinamen und Aufteilung, genaue Platzhalter-Syntax, Ort der Karten-Seiten im Baum, Ableitung der Resource-IDs,
Icon-Tabelle, Wortlaut der Texte, wie die Hinweiszeile für weitere Reiter gezeigt wird, Reihenfolge der Bauschritte.
