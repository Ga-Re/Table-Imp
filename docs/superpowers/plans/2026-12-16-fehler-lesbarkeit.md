# Paket 1: Fehler und Lesbarkeit – Umsetzungsplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Table Imp ist in jedem Design lesbar, passt ins kleinste Fenster, und die im Rundgang gefundenen Fehler sind behoben.

**Architecture:** Gezielte Korrekturen an den gefundenen Stellen. Zwei kleine gemeinsame Bausteine kommen dazu: `AppTheme.readable_on(bg)` (lesbare Textfarbe auf beliebigem Grund) und `UI.open_link(url)` (öffnet nur erlaubte Adressarten), außerdem ein bleibender Hinweis mit Knopf (`App.notice`) für die Sicherungs-Wiederherstellung. Jede Aufgabe bekommt einen headless Test (`tools/test.gd`) und, wo sichtbar, Screenshots.

**Tech Stack:** Godot 4.7.2, GDScript; Tests `tools/godot.sh -s res://tools/test.gd -- res://tests/<name>_test.gd`; Screenshots `tools/shot.sh` mit Treiber (`extends "res://tests/atlas_land_shot.gd"`).

**Spec:** `docs/superpowers/specs/2026-12-16-fehler-lesbarkeit-design.md`

## Global Constraints

- Tests nie im echten Arbeitsordner oder in den echten Einstellungen: immer über `tools/godot.sh` / `tools/shot.sh` mit isoliertem `DMC_WORKSPACE`.
- Jede sichtbare Änderung per Screenshot prüfen: Pergament (`"look":"parchment"`) **und** Zwergisch (`"look":"dwarf"`), bei 1100 × 680 und 1440 × 900, Sprache Deutsch.
- Texte englisch im Code; deutsche Übersetzung in `<modul>/i18n_de.gd`; `python3 tools/i18n_scan.py <modul>` meldet 0 fehlende.
- Ein Fix darf kein dunkles Design verschlechtern, während er Pergament verbessert.
- Daten werden nie ohne Zutun des Nutzers ersetzt oder gelöscht.
- Keine App-Version bauen, nicht alle Tests laufen lassen (nur gezielte); `tools/check.sh "" all` ist erlaubt.
- **Kein Commit und kein Push** in diesem Plan: Der Nutzer committet auf Nachfrage. Jeder „Commit“-Schritt heißt hier: Änderungen sind fertig, Test grün, im Abschlussbericht aufführen.
- Godot-Prozesse, die man nicht selbst gestartet hat, nie beenden.

## Review Focus

1. **Eigene Akzentfarbe** (Standard-Design + Akzent „Gelb“ / sehr hell oder sehr dunkel): `readable_on` muss auf jedem Akzent lesbaren Text liefern → Test in Aufgabe 1 mit Akzenten `#ffcf40`, `#1c1407`, `#e58fb0`.
2. **Index kaputt, aber keine Sicherung vorhanden** (z. B. Sicherung schon gelöscht): Knopf darf nichts zerstören, Liste bleibt schreibgeschützt, Hinweis sagt, dass es keine Sicherung gibt → Test in Aufgabe 2.
3. **Sehr lange Namen in der TV-Initiative** (40 Zeichen): Kasten wächst, aber höchstens 40 % der TV-Breite, Rest mit „…“ → Test in Aufgabe 1 (Rechenfunktion).
4. **Englische Oberfläche und Oberflächengröße 115 %** im kleinsten Fenster: Mindestbreiten müssen auch dann passen → Test in Aufgabe 6 läuft für `de` und `en`; 115 % als zusätzlicher Fall für die Startseite.
5. **Link ohne Schema / mit Großbuchstaben** (`HTTPS://…`, `www.example.org`, `file:///etc`, `javascript:`): nur http(s), mailto, obsidian öffnen → Test in Aufgabe 3.

---

### Task 1: Lesbare Farben (Initiative, TV-Leiste, Editor-Reiter, Abzeichen, Icons, Zahlen, Kacheln)

**Files:**
- Modify: `ui/theme.gd` (neu `static func readable_on(bg: Color) -> Color`; SpinBox-Pfeile und Bibliotheks-Icons aus Designfarben)
- Modify: `play/play_panel_initiative.gd` (Zeile „am Zug“, ca. Z. 136)
- Modify: `play/play_window.gd` (`_pill` und Initiative-Zeichnung ca. Z. 700–720: Textfarbe, Breite)
- Modify: `editor/map_editor_view.gd` (ca. Z. 599: Reiter-Stile mit `get_theme_stylebox(st, "TabContainer")` wie `play/play_view.gd:206`)
- Modify: `market/market_card.gd` (Lizenz-/Preis-Abzeichen), Bibliotheks-Leiste (`library/library_view.gd` bzw. die Datei der linken Leiste), Party-Tabelle und HP-Balken in `people/` (Zahlenzellen), Session-Kacheln in `campaign/` („Auf einen Blick“, „Als Nächstes“)
- Test: `tests/readability_test.gd`

**Interfaces:**
- Produces: `AppTheme.readable_on(bg: Color) -> Color` – gibt `TEXT`, `ON_ACCENT`, `BG` oder Schwarz/Weiß zurück, je nachdem was auf `bg` den größten Kontrast hat (`AppLooks.contrast`).
- Produces: `PlayWindow.init_box_width(names: PackedStringArray, font: Font, size_px: int, tv_width: float) -> float` (static) – Breite der TV-Initiative: längster Name + Ränder, mindestens 380·k, höchstens 40 % von `tv_width`.

- [ ] **Step 1: Write the failing test** `tests/readability_test.gd`
  - Für jedes Design in `["standard", "parchment", "dwarf", "contrast", "scifi", "cyberpunk"]` nach `AppLooks.apply(id)`:
    - `AppLooks.contrast(AppTheme.readable_on(c), c) >= 4.5` für `c` in `[AppTheme.ACCENT, AppTheme.ACCENT.darkened(0.72), AppTheme.SURFACE2, AppTheme.BG, Color(0.04, 0.045, 0.06)]`.
    - Farben der Initiative-Zeile „am Zug“ (aus der Funktion, die `play_panel_initiative.gd` benutzt) haben Kontrast ≥ 4.5.
  - Standard mit Akzent `#ffcf40`, `#1c1407`, `#e58fb0` (über `AppLooks.set_accent("standard", …)` + `apply`): dieselbe Prüfung (Review Focus 1).
  - `PlayWindow.init_box_width(["Thalia Sturmkind"], font, 22, 1920.0)` ≥ gemessene Textbreite + Ränder; bei einem 40-Zeichen-Namen ≤ `0.4 * 1920`.
  - Zahlenzelle: der Font der Zahlenzellen (Party-Tabelle) liefert für „10“ und „IO“ unterschiedliche Glyphen-Breiten bzw. hat die OpenType-Features `lnum`/`tnum` gesetzt (`FontVariation.opentype_features`).
- [ ] **Step 2: Run it:** `tools/godot.sh -s res://tools/test.gd -- res://tests/readability_test.gd` → Erwartet: FAIL (`readable_on` fehlt).
- [ ] **Step 3: Implement** `AppTheme.readable_on`, dann die Stellen oben darauf umstellen. Initiative „am Zug“: Hintergrund Akzent-Ton, Text `readable_on(bg)`, Name fett. TV-Leiste: `_pill`-Text nie fest `#e7e9ee`, sondern `readable_on(pill_bg)`; Breite über `init_box_width`. Editor-Reiter: Stil vom App-Theme holen (Typname angeben). Zahlenzellen: `FontVariation` mit `opentype_features` `lnum` + `tnum` (Umsetzende entscheiden, ob als Theme-Variation „Numeric“ oder direkt). Pergament-Kacheln: Füllung `SURFACE`/`SURFACE2` statt grau-braun, Text `TEXT`.
- [ ] **Step 4: Run it again** → PASS. Danach `tools/check.sh "" all` → `CHECK OK`.
- [ ] **Step 5: Screenshots** mit `tests/audit_prep_b.gd` (Initiative, TV), `tests/audit_prep_c.gd` (Editor), `tests/audit_content_*.gd` (Marktplatz, Bibliothek, Party) in Pergament und Zwergisch, 1100 × 680 und 1440 × 900; mit den Audit-Bildern vergleichen (alle Texte lesbar, Zwergisch unverändert gut).
- [ ] **Step 6: „Commit“** – kein Commit (siehe Global Constraints); Änderungen im Bericht aufführen.

### Task 2: Abgeschnittene Index-Datei: schreibgeschützt + „Sicherung wiederherstellen“

**Files:**
- Modify: `core/store.gd` (neu `static func restore_backup(path: String) -> String`)
- Modify: `library/library.gd` (`_load_thread` ca. Z. 251: Sammlung mit `Store.read_failed` merken; `_save_now`/`flush`: diese Sammlung nicht schreiben; `local` nicht leer neu anlegen, wenn sie kaputt ist)
- Modify: `core/campaigns.gd` (Z. 37: `players.json` lesen; `_write_players` schreibt nicht, solange kaputt)
- Modify: `core/app.gd` (neu `signal notice_requested(id: String, text: String, action_text: String, action: Callable)` und `func notice(id: String, text: String, action_text: String = "", action: Callable = Callable()) -> void`; `func clear_notice(id: String) -> void`)
- Modify: `app/main.gd` (bleibende Hinweisleiste oben im Inhaltsbereich, eine Zeile pro Hinweis, Knopf + Schließen)
- Modify: `app/i18n_de.gd`, `library/i18n_de.gd`, `core/i18n_de.gd`
- Test: `tests/index_guard_test.gd`

**Interfaces:**
- Produces: `Store.restore_backup(path: String) -> String` – kopiert `Store.corrupt_backup(path)` oder, wenn keine, die neueste `<path>.corrupt-*`-Datei über `path`, wenn die Sicherung lesbares JSON ist; gibt `""` bei Erfolg, sonst einen englischen Fehlertext zurück ("No backup was found." / "The backup cannot be read either.").
- Produces: `Library.broken_collections() -> PackedStringArray`, `Campaigns.players_broken() -> bool`.
- Produces: `App.notice(...)` / `App.clear_notice(id)` (siehe oben); Hinweis-IDs `"broken:library:<col>"`, `"broken:players"`.

- [ ] **Step 1: Write the failing test** `tests/index_guard_test.gd`
  - Schreibe eine gültige Sammlung `local` mit 3 Einträgen, lade `Library`, überschreibe dann `collection.json` mit `{"items": [` (abgeschnitten), lade neu.
  - Erwartet: `Library.broken_collections()` enthält `"local"`; `Store.read_failed(path)` wahr; nach `Library.save_item(...)` + `Library.flush()` sind die Bytes von `collection.json` **unverändert**.
  - `Store.restore_backup(path) == ""`; danach neu laden → 3 Einträge, `broken_collections()` leer.
  - Gleiches für `people/players.json` mit `Campaigns`: 3 Spieler, abschneiden, `save_player` schreibt nicht; `restore_backup` → 3 Spieler.
  - Review Focus 2: kaputte Datei, alle `.corrupt-*` gelöscht → `restore_backup` gibt `"No backup was found."`, Datei unverändert, weiter schreibgeschützt.
  - `App.notice` wird mit ID `"broken:players"` ausgelöst (Signal abfangen).
- [ ] **Step 2: Run it** → FAIL.
- [ ] **Step 3: Implement.** Beim Laden kaputt erkannt → Liste schreibgeschützt merken + `App.notice(id, I18n.t("The library “%s” could not be read; it is not saved until you decide.") % name, I18n.t("Restore backup"), cb)` bzw. für Spieler `"The player list could not be read; it is not saved until you decide."`. Der Knopf ruft `Store.restore_backup`, lädt die Liste neu, entfernt den Hinweis; bei Fehler bleibt der Hinweis mit dem Fehlertext (übersetzt).
- [ ] **Step 4: Run it** → PASS; zusätzlich `library`, `foundation5`, `campaign` Tests → ok.
- [ ] **Step 5: Screenshot** der Hinweisleiste (Pergament + Zwergisch, 1100 × 680).
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 3: Links nur zu erlaubten Adressen

**Files:**
- Modify: `ui/ui.gd` (neu `static func is_safe_link(url: String) -> bool`, `static func open_link(url: String) -> bool`)
- Modify: `notes/notes_view.gd` (ca. Z. 2176), `compendium/compendium_view.gd` (ca. Z. 1317 und 1366)
- Modify: `ui/i18n_de.gd`
- Test: `tests/safe_link_test.gd`

**Interfaces:**
- Produces: `UI.is_safe_link(url) -> bool` – wahr nur für Schemata `http`, `https`, `mailto`, `obsidian` (Groß-/Kleinschreibung egal); `UI.open_link(url) -> bool` öffnet nur dann, sonst Toast "Only web and mail links can be opened." und `false`.

- [ ] **Step 1: Test:** wahr für `https://x.org`, `HTTPS://x.org`, `http://x`, `mailto:a@b.c`, `obsidian://open?vault=x`; falsch für `file:///etc/passwd`, `smb://srv/x`, `javascript:alert(1)`, `www.example.org`, `ftp://x`, `""`, `vscode://x`.
- [ ] **Step 2: Run** → FAIL. **Step 3:** implementieren und die drei `OS.shell_open` ersetzen. **Step 4:** PASS; `notes`, `compendium` Tests ok. **Step 5:** kein Commit.

### Task 4: Laufendes Spiel speichert beim Wechsel des Arbeitsordners

**Files:**
- Modify: `play/play.gd` (`_on_workspace_changed` ca. Z. 1347: vor dem Zurücksetzen `save_now()` inkl. Nebel)
- Test: `tests/play_workspace_switch_test.gd`

- [ ] **Step 1: Test:** Szene mit `PlaySeed.seed_all()` starten, einen Token verschieben, `App.workspace_changed.emit()` auslösen (ohne echten Ordnerwechsel), danach `state.json` der Szene lesen → Token steht an der neuen Position.
- [ ] **Step 2: Run** → FAIL. **Step 3:** `save_now()` (und den Nebel-Speicher, den `save_now` nutzt) vor dem Zurücksetzen aufrufen. **Step 4:** PASS; `play`, `play_wave5` ok. **Step 5:** kein Commit.

### Task 5: Asset-Editor zeigt beim neuen Asset keine alten Teile

**Files:**
- Modify: `asset_editor/asset_component_list.gd` (`set_session` Z. 83: Baum leeren bzw. `_sig` auf einen Wert setzen, der nie einer Signatur entspricht)
- Modify: Hinweistext „+ Komponente“ → so, wie der Knopf heißt („Add“ / „Hinzufügen“) (Datei per `grep -rn "Component" asset_editor/*.gd`)
- Test: `tests/asset_list_test.gd`

- [ ] **Step 1: Test:** Session mit 4 Teilen anzeigen, dann neue leere Session setzen und `refresh()` → `tree.get_root()` hat 0 Kinder (oder `null`).
- [ ] **Step 2: Run** → FAIL. **Step 3:** implementieren. **Step 4:** PASS; `asset_editor`, `asset_editor_w5` ok. **Step 5:** kein Commit.

### Task 6: Alles passt ins kleinste Fenster

**Files:**
- Modify: `app/main.gd` (`_build_welcome`: Karte in `ScrollContainer`; Reihenfolge Sprache → Arbeitsordner + „Loslegen“ → Design-Kacheln)
- Modify: `wiki/wiki_view.gd` (Z. 55–62: `_world_opt`/`_view_opt` mit `clip_text = true`, `fit_to_longest_item = false`, feste Höchstbreite)
- Modify: `library/library_view.gd` (Mindesthöhe der Schlagwort-Liste)
- Modify: `people/` (Charakter-Filter in ein Filter-Menü, Status-Spalte weg, Werte 6 Spalten oder 3 × 2)
- Modify: Kampagnen-Kalender in `campaign/` (Spalten schrumpfen), Begegnungs-Tabelle in `campaign/scene_detail.gd` (HG/EP ohne Querlauf), Notizen-Sortierung in `notes/notes_view.gd`, Sync-Ziele-Dialog (`sync/sync_panel.gd` oder Aufrufer in `notes/`: Größe nach Inhalt), Generatoren-Texte in `gen/` (umbrechen statt abschneiden)
- Create: `tests/min_window_test.gd` (aus `tests/audit_recheck_minsize.gd` übernehmen; danach `tests/audit_recheck_minsize.gd` löschen)

**Interfaces:**
- Consumes: nichts aus anderen Aufgaben.

- [ ] **Step 1: Test** `tests/min_window_test.gd`: für `de` und `en` (Review Focus 4) jede Hauptansicht aus `Views.LIST` bauen, `get_combined_minimum_size()` ≤ `Vector2(1043, 680)` (eingeklappte Seitenleiste); Startseite: Karte liegt in einem `ScrollContainer` und Ordnerfeld + „Loslegen“ stehen vor den Design-Kacheln (Kindreihenfolge); dasselbe mit `ui_scale` 1.15 für die Startseite.
- [ ] **Step 2: Run** → FAIL (Wiki, Bibliothek, Spieler, Startseite).
- [ ] **Step 3: Implement** die Stellen oben.
- [ ] **Step 4: Run** → PASS; `wiki`, `library`, `people`, `notes`, `campaign` Tests ok.
- [ ] **Step 5: Screenshots** aller geänderten Ansichten bei 1100 × 680 (Pergament + Zwergisch) und 1440 × 900; nichts abgeschnitten.
- [ ] **Step 6:** kein Commit.

### Task 7: Spielen – Zoom beim Start, Seitenleiste nach der Gliederung, TV-Knopf

**Files:**
- Modify: `play/play_view.gd` (`set_outliner_open` Z. 1791: merken, dass die Seitenleiste automatisch eingeklappt wurde, und beim Schließen wieder öffnen; Text der Seite ohne Karte an die sichtbare Leiste anpassen; Kopfleiste: TV-Knopf behält Beschriftung, erst „+10 Min.“/„+1 Std.“ und Rast-Icon wandern ins Kalendermenü)
- Modify: die Stelle, die beim Szenenstart die GM-Ansicht setzt (in `play/` bzw. `map/map_view.gd`; gespeicherte Ansicht nie kleiner als „ganze Karte“, nach der ersten endgültigen Größe neu einpassen)
- Create: `tests/play_layout_shot.gd` (Fenster-Treiber; schreibt Messwerte nach `C1_OUT/play_layout.txt`)

- [ ] **Step 1: Bestätigen** des Zoom-Fehlers: `tests/play_layout_shot.gd` startet eine Szene bei 1440 × 900 und 1800 × 1080 und schreibt den Zoom der GM-Karte im Verhältnis zu „ganze Karte“. Wenn der Fehler nicht auftritt, im Bericht vermerken und den Zoom-Teil überspringen.
- [ ] **Step 2:** Im selben Treiber prüfen: Gliederung öffnen und schließen bei 1100 × 680 → Seitenleiste wieder offen; TV öffnen bei 1100 × 680 → TV-Knopf hat Text. Ergebnisse als `PASS/FAIL`-Zeilen. Run → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** → alle Zeilen PASS; `play`, `playgap`, `play_wave5` Tests ok; Screenshots Pergament + Zwergisch.
- [ ] **Step 5:** kein Commit.

### Task 8: Begegnung und Gruppenzahlen

**Files:**
- Modify: `campaign/scene_detail.gd` (Begegnungs-Tabelle: HG aus der verknüpften Bibliotheks-Kreatur; Schwierigkeit „unbekannt“/„Unknown##difficulty“, wenn 0 EP gezählt wurden)
- Modify: `enemies/encounter_gen.gd` (`DIFFICULTY_LABELS` um `"unknown": "Unknown##difficulty"`; `difficulty_label`)
- Modify: die Stelle(n), die Anzahl Charaktere und Ø Stufe für Kampagne/Party/Übersicht/Begegnungsbudget zählen (per `grep -rn "Ø\|avg_level\|average level" campaign app/views` finden) – eine gemeinsame Funktion, ausgeschiedene Charaktere zählen nicht mit; Party-Reiter listet die Charaktere nur einmal
- Modify: `enemies/i18n_de.gd`, `campaign/i18n_de.gd`
- Test: `tests/encounter_party_test.gd`

**Interfaces:**
- Produces: `CampaignOps.party_of(cid: String) -> Array` (aktive Charaktere einer Kampagne, ohne ausgeschiedene) – falls schon eine gleichwertige Funktion existiert, diese benutzen und hier nennen.

- [ ] **Step 1: Test:** Kampagne mit 4 Charakteren, einer ausgeschieden → Übersicht, Party, Budget: alle 3 Charaktere und gleiche Ø Stufe. Begegnung mit einem Eintrag „Oger“, verknüpft mit einer Bibliotheks-Kreatur HG 2 → HG 2, EP > 0, Schwierigkeit nicht „unbekannt“. Begegnung nur mit Einträgen ohne HG → Schwierigkeit „unknown“.
- [ ] **Step 2: Run** → FAIL. **Step 3:** implementieren. **Step 4:** PASS; `campaign`, `campaign_c1`, `campaign_c3`, `enemies` Tests ok. **Step 5:** kein Commit.

### Task 9: Einheitliche deutsche Begriffe

**Files:**
- Modify: `app/i18n_de.gd`, `wiki/i18n_de.gd`, `remote/i18n_de.gd`, `play/i18n_de.gd`, `journal/i18n_de.gd`, `campaign/i18n_de.gd`, `editor/i18n_de.gd`, `market/i18n_de.gd` (und weitere, die `grep` findet)
- Test: `tests/wording_test.gd`

- [ ] **Step 1: Test:** Alle `*/i18n_de.gd`-Werte enthalten nicht „Spielerbildschirm“, nicht „Sitzungsprotokoll“, nicht „Theater of the Mind“, nicht „Recap“, nicht „SL-Mitte“, nicht „Paket(e)“; die Begrüßung lautet überall gleich (Übersicht und Kampagnen: „Willkommen zurück“ … bzw. eine gemeinsame Formulierung).
- [ ] **Step 2: Run** → FAIL. **Step 3:** Begriffe ersetzen: „Spieleranzeige“, „Session-Protokoll“, „Theater des Geistes“ → besser „Ohne Karte (Theater des Geistes)“, „Rückblick“, „Ansicht der SL senden“, Zählformen mit Singular/Plural. „Universal VTT“ bleibt (Dateiformat). **Step 4:** PASS; `python3 tools/i18n_scan.py` für alle geänderten Module → 0 fehlend. **Step 5:** kein Commit.

### Task 10: Abschlussprüfung

- [ ] `tools/check.sh "" all` → `CHECK OK` und `SMOKE DONE`.
- [ ] Gezielte Tests: `readability`, `index_guard`, `safe_link`, `play_workspace_switch`, `asset_list`, `min_window`, `encounter_party`, `wording` sowie `play`, `play_wave5`, `playgap`, `library`, `people`, `notes`, `wiki`, `campaign`, `campaign_c1`, `campaign_c3`, `enemies`, `asset_editor`, `app_looks`, `look_packs`, `foundation5` → alle `TEST DONE: ok`.
- [ ] Screenshot-Rundgang mit den Audit-Treibern (`tests/audit_prep_*`, `tests/audit_content_*`) in Pergament und Zwergisch, 1100 × 680 und 1440 × 900; jeden Audit-Befund aus Paket 1 abhaken.
- [ ] Prüf-Treiber aufräumen: `tests/audit_perf_*` löschen (gehören zu Paket 3, Messwerte liegen im Scratchpad); `tests/audit_prep_*` und `tests/audit_content_*` behalten als Screenshot-Treiber für Paket 2.
- [ ] Bericht an den Nutzer: was behoben ist (mit Bildern), was nicht reproduzierbar war, offene Punkte für Paket 2.
