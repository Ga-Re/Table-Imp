# Paket 2: Einheitliche Oberfläche – Umsetzungsplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reiter, Seitenköpfe und Seitenleisten verhalten sich in allen Ansichten gleich; Spielen hat eine ruhige Hinweiszeile und eine Tastenkürzel-Übersicht; zwei automatische Prüfungen (kleinstes Fenster, Kontrast) halten das in allen Designs fest; die zurückgestellten Kleinigkeiten aus Paket 1 sind erledigt.

**Architecture:** Drei neue Bausteine in `ui/`: `AppTabs` (Reiterleiste mit Schmal-Regel und „Mehr ▾“, intern eine `TabBar`, damit Theme und Design-Reiterbilder unverändert greifen), `AppTabPages` (AppTabs + umschaltbare Seiten, Ersatz für `TabContainer`) und `AppHeader` (der Seitenkopf aus `UI.header`, schiebt Knöpfe bei Platzmangel in „⋯“). Dazu `DockResizer` (ziehbare, gemerkte Breite der Seitenleisten in Spielen und Karteneditor). Alle heutigen Reiter- und Kopf-Stellen werden darauf umgestellt; Regeltests prüfen das über alle Designs.

**Tech Stack:** Godot 4.7.2, GDScript; Tests `tools/godot.sh -s res://tools/test.gd -- res://tests/<name>_test.gd`; Screenshots `tools/shot.sh` mit Treiber (`extends "res://tests/atlas_land_shot.gd"`).

**Spec:** `docs/superpowers/specs/2026-12-16-einheitliche-oberflaeche-design.md`

## Global Constraints

- Tests nie im echten Arbeitsordner oder in den echten Einstellungen: immer über `tools/godot.sh` / `tools/shot.sh` mit isoliertem `DMC_WORKSPACE`.
- Jede sichtbare Änderung per Screenshot prüfen: Pergament (`"look":"parchment"`) **und** Zwergisch (`"look":"dwarf"`), bei 1100 × 680 und 1440 × 900, Sprache Deutsch.
- Reiter-Aussehen „unterstrichen“ aus dem App-Theme (`ui/theme.gd`, Abschnitt „Tabs“); Designs mit eigenem Reiterbild (`ui/designs/<id>/tab.svg`, über `ui/app_design.gd` auf `tab_selected` gelegt) behalten es. Keine Ansicht kopiert oder überschreibt Reiter-Stileboxen.
- Schmal-Regel (überall gleich): 1. alle Reiter mit Symbol + Text → 2. inaktive nur Symbol (Text als Tooltip), aktiver mit Text → 3. hintere Reiter in „Mehr ▾“, aktiver immer sichtbar. Nie Scroll-Pfeile, nie ein unerreichbarer Reiter.
- Kopf-Regel: alle Knöpfe sichtbar, solange Platz ist; erst bei Platzmangel wandern sie von hinten nach vorne ins „⋯“, der Primary-Knopf zuletzt; Auswahlfelder wandern nicht, sie schrumpfen; der Untertitel kürzt sich zuerst.
- Kontrast-Grenzen wie `AppLooks.check`: Text ≥ 4,5; gedämpfter Text und Symbole ≥ 3,0. Fällt ein Design durch, wird die Farbe korrigiert, nie die Grenze gesenkt.
- Texte englisch im Code, deutsch in `<modul>/i18n_de.gd`; `python3 tools/i18n_scan.py <modul>` meldet 0 fehlende; am Ende `tools/build_languages.gd` (über den Test-Runner) für `core/i18n_keys.json` und das deutsche Sprachpaket.
- Ein Fix darf kein dunkles Design verschlechtern, während er ein helles verbessert. Nichts ändert sich auf dem TV, ohne dass die Spielleitung es auslöst.
- Gemerkte Zustände bleiben: `view.page_tabs` (Kampagnen-Seiten), `play_dock_tab`, `play_dock_hidden`, `play_outliner_open`, zuletzt offener Reiter in Einstellungen und Generatoren.
- Keine App-Version bauen, nicht alle Tests laufen lassen (nur gezielte); `tools/check.sh "" all` ist erlaubt.
- **Kein Commit und kein Push** (Entscheidung des Nutzers: Paket 2 kommt ungespeichert zu Paket 1 auf den Branch `fehler-lesbarkeit`). Jeder „Commit“-Schritt heißt: Änderungen fertig, Test grün, im Abschlussbericht aufführen.
- In Code-Kommentaren, Tests und Texten keine Vergleiche mit anderen Apps.
- Godot-Prozesse, die man nicht selbst gestartet hat, nie beenden.

## Review Focus

1. **Reiter, die ein Kampagnen-Modul ausblendet** (Spielen: Initiative/Handouts/Klang/Protokoll/Generatoren aus): ausgeblendete Reiter erscheinen weder in der Leiste noch in „Mehr ▾“; war der aktive Reiter betroffen, wird der erste sichtbare aktiv → Test in Aufgabe 1 (AppTabs) und Aufgabe 5 (Spielen).
2. **Sprachwechsel bei offenen Reitern** (Englisch → Deutsch, längere Texte): Titel wechseln mit, die Schmal-Regel rechnet neu, nichts wird abgeschnitten → Test in Aufgabe 1.
3. **Oberflächengröße 115 % im kleinsten Fenster**: Kopf- und Reiter-Regel halten auch dann → Fall in Aufgabe 8.
4. **Gemerkte Seitenleisten-Breite aus großem Fenster, Start im kleinen** (1800 gespeichert, 1100 geöffnet): Breite wird begrenzt, die Karte behält ihren Platz, die gespeicherte Breite selbst bleibt für das große Fenster → Test in Aufgabe 5.
5. **Knopf im „⋯“, der deaktiviert ist oder seinen Text ändert**: der Menüeintrag zeigt immer den aktuellen Text und Zustand und löst genau `pressed` des Knopfs aus → Test in Aufgabe 4.

---

### Task 1: Baustein `AppTabs` und `AppTabPages`

**Files:**
- Create: `ui/app_tabs.gd`, `ui/app_tab_pages.gd`
- Modify: `ui/i18n_de.gd` („More“ → „Mehr“)
- Test: `tests/app_tabs_test.gd`

**Interfaces:**
- Produces: `class_name AppTabs extends HBoxContainer` – enthält eine `TabBar` (`var bar: TabBar`, `clip_tabs = false`, `focus_mode = FOCUS_NONE`, Hand-Cursor) und einen `MenuButton` „Mehr ▾“ (`var more: MenuButton`, nur sichtbar, wenn Reiter darin liegen).
  - `signal tab_selected(key: String)` (nur bei Wahl durch den Nutzer oder `select(key, true)`)
  - `func add_tab(key: String, title: String, icon_name: String, tooltip: String = "") -> void`
  - `func select(key: String, notify: bool = false) -> void`
  - `func current_key() -> String`
  - `func keys() -> PackedStringArray`
  - `func set_title(key: String, title: String) -> void`
  - `func set_badge(key: String, text: String = "", kind: String = "count") -> void` – `kind`: `"count"` (Zahl), `"ok"` (Haken), `"warn"` (Warnsymbol), `"dot"` (Punkt); `text == ""` und `kind == "count"` = kein Abzeichen. Das Abzeichen bleibt auch in Stufe 2 und 3 sichtbar (empfohlen: über `TabBar.set_tab_button_icon`, als kleines Bild aus Theme-Farben).
  - `func badge(key: String) -> Dictionary` – `{"text": String, "kind": String}`
  - `func set_tab_hidden(key: String, hidden: bool) -> void` / `func is_tab_hidden(key: String) -> bool`
  - `func fit_level() -> int` – 0 = alle mit Text, 1 = nur aktiver mit Text, 2 = „Mehr ▾“ in Gebrauch
  - `func overflow_keys() -> PackedStringArray`
  - `func refit() -> void` – läuft bei `resized`, nach `add_tab`/`set_title`/`select`/`set_tab_hidden` und bei `App.language_changed`
- Produces: `class_name AppTabPages extends VBoxContainer` – `var tabs: AppTabs` oben, darunter die Seiten (nur die aktive sichtbar).
  - `signal page_changed(key: String)`
  - `func add_page(key: String, title: String, icon_name: String, content: Control, tooltip: String = "") -> void`
  - `func select(key: String) -> void` (sendet `page_changed`, wenn sich die Seite ändert)
  - `func current_key() -> String`, `func page(key: String) -> Control`, `func keys() -> PackedStringArray`
  - `func set_page_hidden(key: String, hidden: bool) -> void`, `func is_page_hidden(key: String) -> bool`

- [ ] **Step 1: Write the failing test** `tests/app_tabs_test.gd` (Fenster-Root, Größe über `custom_minimum_size`/`size` eines Containers setzen):
  - 5 Reiter (`"a"…"e"`, Titel „Übersicht“, „Sessions“, „Szenen“, „Notizen“, „Einstellungen“, Symbole aus `ui/icon_data.gd`): bei Breite 900 → `fit_level() == 0`, alle Titel sichtbar.
  - Breite so, dass nur Symbole + aktiver Titel passen → `fit_level() == 1`, `bar.get_tab_title(i) == ""` für inaktive, Tooltip = Titel; aktiver Titel nicht leer.
  - Breite 140 → `fit_level() == 2`, `overflow_keys()` nicht leer, `current_key()` nicht in `overflow_keys()`, `tabs.get_combined_minimum_size().x <= tabs.size.x + 0.5`.
  - `select("e")` bei Breite 140 → `"e"` sichtbar in der Leiste (nicht im Menü).
  - „Mehr ▾“-Menü: Eintrag wählen → `tab_selected` mit dem richtigen Schlüssel.
  - `set_tab_hidden("a", true)` während `"a"` aktiv → `current_key()` ist der erste sichtbare; `"a"` weder in Leiste noch in `overflow_keys()` (Review Focus 1).
  - `set_badge("c", "2")` → `badge("c") == {"text": "2", "kind": "count"}`; in Stufe 1 bleibt das Abzeichen am Symbol (z. B. `bar.get_tab_button_icon(idx) != null`).
  - `set_title` auf längere deutsche Texte + `App.language_changed.emit()` → Stufe neu berechnet, Mindestbreite ≤ Breite (Review Focus 2).
  - Design: nach `AppLooks.apply("dwarf")` ist `bar.get_theme_stylebox("tab_selected")` dieselbe Stilebox wie `ThemeDB`/App-Theme für `TabBar` (Design-Bild bleibt); in `"standard"` eine `StyleBoxFlat` mit `border_width_bottom > 0`.
  - `AppTabPages`: `add_page` ×3, `select("b")` → nur Seite b sichtbar, `page_changed("b")` genau einmal; erneutes `select("b")` sendet nichts.
- [ ] **Step 2: Run it:** `tools/godot.sh -s res://tools/test.gd -- res://tests/app_tabs_test.gd` → Erwartet: Fehler, `AppTabs` unbekannt.
- [ ] **Step 3: Implement** `ui/app_tabs.gd` und `ui/app_tab_pages.gd` nach den Interfaces. Stufen von 0 aufwärts probieren, bis `bar`-Mindestbreite (+ „Mehr“) in `size.x` passt; Stufe 2 nimmt Reiter von hinten heraus (`bar.set_tab_hidden`), nie den aktiven. Keine Stilebox-Overrides.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`, keine `TEST FAIL`/`SCRIPT ERROR`. Danach `tools/check.sh "" all` → `CHECK OK`.
- [ ] **Step 5: „Commit“** – kein Commit; im Bericht aufführen.

### Task 2: Planungsseiten und Dialoge auf `AppTabPages`

**Files:**
- Modify: `campaign/detail_base.gd` (`tab_page`, `add_tab`, `add_fill_tab`, `tabs_done`, `show_tab`; `_fit_tabs` entfällt), `campaign/scene_detail.gd` (Titel ohne „✓“/„!“/„(2)“ → `set_badge`), `campaign/campaign_detail.gd`, `campaign/session_detail.gd`, `campaign/world_detail.gd` (nur falls sie `_tabs` direkt nutzen)
- Modify: `app/views/settings_view.gd` (TabContainer + eigene Schmal-Regel → `AppTabPages`), `sync/sync_panel.gd`, `atlas/atlas_meet_panel.gd`, `ui/design_preview.gd` (Muster: `AppTabs` statt `TabBar`)
- Test: `tests/tab_sites_test.gd`

**Interfaces:**
- Consumes: `AppTabPages`, `AppTabs.set_badge` (Task 1).
- Produces: `DetailBase._tabs: AppTabPages`; Schlüssel der Szene-Reiter: `"overview"`, `"map"`, `"handouts"`, `"encounter"`, `"audio"`, `"notes"` (Reihenfolge wie `TAB_TITLES`).

- [ ] **Step 1: Write the failing test** `tests/tab_sites_test.gd` (Seed `res://tests/campaign_shot_seed.gd` `seed_all`, `main.tscn` laden, wie `tests/min_window_test.gd`):
  - Kampagne, Session, Szene öffnen: die Seite enthält ein `AppTabPages`, kein `TabContainer`.
  - Szene mit fehlender Karte → `badge("map").kind == "warn"`; mit Karte → `"ok"`; 2 Handouts → `badge("handouts") == {"text": "2", "kind": "count"}`; kein Titel enthält „✓“, „!“ oder „(“.
  - `view.page_tabs` merkt den Reiter: Szene auf `"encounter"`, andere Szene öffnen → wieder `"encounter"`.
  - Einstellungen, Sync-Dialog (`SyncPanel.open`), Weltkarten-Treffen: je ein `AppTabPages`, gemerkter Reiter der Einstellungen bleibt nach erneutem Öffnen.
- [ ] **Step 2: Run it** → Erwartet: FAIL (TabContainer gefunden).
- [ ] **Step 3: Implement** – Stellen umstellen; Zustands-Zeichen der Szene als Abzeichen; die bisherigen Schmal-Sonderregeln (`DetailBase._fit_tabs`, Settings-Titel-Ausblendung) ersatzlos entfernen.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`. Dazu die Paket-1-Tests `min_window_test`, `encounter_party_test`, `calgap_fix_test` einzeln → grün. `tools/check.sh "" all` → `CHECK OK`.
- [ ] **Step 5: Screenshots** Kampagne/Session/Szene/Einstellungen in Pergament und Zwergisch, 1100 und 1440 (Treiber `tests/audit_prep_a.gd`, `tests/audit_content_b.gd`).
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 3: Generatoren, Marktplatz, Spieler & Charaktere, Kompendium auf `AppTabs`

**Files:**
- Modify: `gen/gen_view.gd` (`TabBar` → `AppTabs`, Schlüssel aus `TABS`)
- Modify: `market/market_view.gd` (`TabBar` aus dem Kopf → unter den Kopf; Schlüssel `"browse"`, `"downloads"`, `"sources"`, `"packages"`; Symbole `store`, `download`, `database`, `package`; „Downloads (%d)“ → Titel „Downloads“ + `set_badge("downloads", str(n))`)
- Modify: `people/people_view.gd` (Kästchen-Knöpfe in `_build` → `AppTabs`, Schlüssel aus `TABS`)
- Modify: `compendium/compendium_view.gd` (`_sources_btn` und „Zurück zum Kompendium“ entfallen; `AppTabs` mit `"browse"` (Symbol `book-open`, „Compendium“) und `"sources"` (`database`, „Sources“); `_mode` folgt dem Reiter; Navigation `{tab = "sources"}` wählt den Reiter)
- Modify: die zugehörigen `i18n_de.gd`
- Test: `tests/tab_sites_test.gd` (erweitern)

**Interfaces:**
- Consumes: `AppTabs` (Task 1).
- Produces: `MarketView._tabs: AppTabs`, `CompendiumView._tabs: AppTabs`, `PeopleView._tabs: AppTabs`, `GenView._tabs: AppTabs`.

- [ ] **Step 1: Extend the test**:
  - Generatoren, Marktplatz, Spieler & Charaktere, Kompendium: je genau ein `AppTabs`, kein `TabBar` außerhalb eines `AppTabs`, keine `ButtonGroup`-Reiter in `people_view`.
  - Marktplatz: `AppTabs` ist **nicht** Kind des Kopf-`HBoxContainer`, sondern steht darunter; bei 1 laufendem Download `badge("downloads").text == "1"`, ohne Downloads kein Abzeichen.
  - Kompendium: `App.navigate("compendium", {"tab": "sources"})` → `current_key() == "sources"`, Quellen-Bereich sichtbar; kein Knopf mit Text „Back to compendium“/„Zurück zum Kompendium“ im Baum.
  - Zuletzt offener Generator-Reiter bleibt gemerkt.
- [ ] **Step 2: Run it** → Erwartet: FAIL.
- [ ] **Step 3: Implement** wie unter Files.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`; Paket-1-Tests `min_window_test`, `foundation2_test` (Download-Zähler-Text ggf. auf das Abzeichen anpassen – Ruling im Ledger) einzeln grün; `python3 tools/i18n_scan.py market gen people compendium` → 0 fehlende.
- [ ] **Step 5: Screenshots** der vier Ansichten (Treiber `tests/audit_content_a.gd`, `tests/audit_content_b.gd`), Pergament + Zwergisch, 1100 + 1440.
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 4: Baustein `AppHeader` und einheitliche Köpfe

**Files:**
- Create: `ui/app_header.gd`
- Modify: `ui/ui.gd` (`UI.header` gibt `AppHeader` zurück; neu `UI.header_with`)
- Modify: `notes/notes_view.gd`, `wiki/wiki_view.gd`, `campaign/campaign_detail.gd`, `campaign/session_detail.gd`, `campaign/world_detail.gd`, `campaign/scene_detail.gd` (Kopf über `UI.header`/`UI.header_with`)
- Modify: `market/market_view.gd` („Export credits …“ bleibt Knopf, wandert nach Regel), `app/views/dashboard_view.gd` („Sync notes“ nur sichtbar, wenn mindestens ein Sync-Ziel eingerichtet ist; Quelle: dieselbe Abfrage, die `sync/sync_panel.gd` für die Zielliste nutzt)
- Test: `tests/app_header_test.gd`

**Interfaces:**
- Produces: `class_name AppHeader extends HBoxContainer`
  - `static func make(titles: Control, actions: Array) -> AppHeader`
  - `func refit() -> void` (bei `resized`, `App.language_changed`)
  - `func overflowed() -> Array` – die Knöpfe, die gerade im „⋯“ liegen
  - `var overflow_menu: MenuButton` (Symbol `ellipsis`, Tooltip „More actions“, nur sichtbar, wenn `overflowed()` nicht leer)
  - Wandern dürfen nur `Button` mit Text, die kein `MenuButton`/`OptionButton` sind; reine Symbol-Knöpfe und Auswahlfelder bleiben. Reihenfolge: von hinten nach vorne, `theme_type_variation == "Primary"` zuletzt. Menüeintrag = aktueller Text, Symbol, `disabled` des Knopfs; Wahl ruft `button.pressed.emit()`.
- Produces: `static func header_with(titles: Control, actions: Array) -> AppHeader` in `ui/ui.gd`; `UI.header(title, actions, subtitle) -> AppHeader` (Signatur sonst unverändert).

- [ ] **Step 1: Write the failing test** `tests/app_header_test.gd`:
  - Kopf mit Titel + Untertitel und Knöpfen „Import“, „New“ (Primary), Symbol-Knopf: bei Breite 900 `overflowed().is_empty()`, `overflow_menu.visible == false`.
  - Breite schrittweise verringern: zuerst kürzt sich der Untertitel (Text gleich, Tooltip gesetzt), dann wandert „Import“, „New“ erst zuletzt; Symbol-Knopf bleibt; `get_combined_minimum_size().x <= size.x + 0.5`.
  - Knopf im Menü auf `disabled = true` setzen / Text ändern → Menüeintrag zeigt das beim nächsten Öffnen; Wahl eines aktiven Eintrags löst `pressed` genau einmal aus (Review Focus 5).
  - Notizen, Wiki, Kampagne, Session, Szene (über `main.tscn` + Seed): der Kopf ist ein `AppHeader`.
  - Übersicht ohne Sync-Ziel: kein sichtbarer Knopf „Sync notes“; mit einem Ziel im isolierten Arbeitsordner: sichtbar.
- [ ] **Step 2: Run it** → Erwartet: FAIL (`AppHeader` unbekannt).
- [ ] **Step 3: Implement** `ui/app_header.gd`, `UI.header`/`UI.header_with`, dann die Ansichten umstellen. Eigene „⋯“-Knöpfe der Ansichten (Notizen, Wiki, Kampagnen) bleiben als Symbol-Knöpfe stehen.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`; `min_window_test` einzeln grün; `tools/check.sh "" all` → `CHECK OK`.
- [ ] **Step 5: Screenshots** Notizen, Wiki, Kampagne, Marktplatz, Übersicht, Pergament + Zwergisch, 1100 + 1440.
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 5: Seitenleisten in Spielen und Karteneditor (feste, ziehbare Breite)

**Files:**
- Create: `ui/dock_resizer.gd`
- Modify: `play/play_view.gd` (`_dock: TabContainer` → `AppTabPages`; `_fit_tabs`, `_on_tab_changed`-Titelregel und die 340/400-Umschaltung in `_apply_compact` entfallen; `_line(true)` vor der Seitenleiste wird der `DockResizer`; `_apply_modules` nutzt `set_page_hidden`; `play_dock_tab` merkt künftig den Schlüssel, alter Zahlenwert wird einmal auf den Schlüssel übertragen)
- Modify: `editor/map_editor_view.gd` (`_build_dock` → `AppTabPages`, Schlüssel = bisherige Knotennamen `tool`, `inspector`, `layers`, `assets`, `map`; Symbole `wrench`, `sliders-horizontal`, `layers`, `package`, `map`; Stilebox-Kopie entfällt; `show_dock_tab(name)` wählt per Schlüssel; Breiten-Sprung 330/390 entfällt)
- Modify: Inhalte, die breiter als die Mindestbreite sind (TV-Reiter `play/play_panel_tv.gd`, Assets-Reiter im Editor): umbrechen/schrumpfen statt die Leiste zu verbreitern
- Test: `tests/dock_test.gd`

**Interfaces:**
- Consumes: `AppTabPages` (Task 1).
- Produces: `class_name DockResizer extends Control` (Griff, zeichnet die bisherige Trennlinie, Cursor `CURSOR_HSIZE`)
  - `static func width_for(setting_key: String, default_w: float, window_w: float, min_w: float = 300.0, max_frac: float = 0.45) -> float` – unskalierte Breite: gespeicherter Wert (oder `default_w`), begrenzt auf `[min_w, maxf(min_w, max_frac * window_w)]`
  - `func setup(target: Control, setting_key: String, default_w: float) -> DockResizer` – setzt `target.custom_minimum_size.x = UI.s(width_for(...))` bei Start und bei Fenstergröße; Ziehen ändert die Breite live, Loslassen speichert den unskalierten Wert mit `App.set_setting`; die Begrenzung verändert den gespeicherten Wert nicht.
  - Einstellungen: `"play_dock_w"` (Standard 400), `"editor_dock_w"` (Standard 360).

- [ ] **Step 1: Write the failing test** `tests/dock_test.gd`:
  - `DockResizer.width_for("x", 400, 1800) == 400`; gespeichert 700 → bei Fensterbreite 1100 `== 495` (0,45 × 1100), bei 1800 `== 700`; gespeichert 120 → `300` (Review Focus 4).
  - Spielen (Szene aus Seed starten, Fenster 1440 × 900): Seitenleiste ist `AppTabPages`; durch alle sichtbaren Reiter schalten → Breite der Seitenleiste bleibt auf ±1 px gleich (kein Sprung, auch TV-Reiter).
  - Ziehen simulieren (Maus-Events auf den Griff, 80 px nach links) → Breite +80, nach Loslassen `App.get_setting("play_dock_w")` entsprechend; Spielen neu aufbauen → dieselbe Breite.
  - Kampagnen-Modul „combat“ aus → Reiter `"initiative"` ausgeblendet und nicht in „Mehr ▾“; war er aktiv, ist `"scene"` aktiv (Review Focus 1).
  - Alter gespeicherter Wert `play_dock_tab = 3` → nach Aufbau `current_key() == "sound"`.
  - Breite 520 → `tabs.fit_level() == 0` oder `1` (mehr Text als bei 300); Breite 300 → kein Reiter unerreichbar.
  - Karteneditor (Karte aus Seed): `AppTabPages` mit den fünf Schlüsseln; Wechsel `inspector` ↔ `assets` → Breite gleich; `show_dock_tab("layers")` wählt `"layers"`.
  - Gliederung öffnen/schließen im schmalen Fenster: Paket-1-Verhalten bleibt (Seitenleiste kommt zurück).
- [ ] **Step 2: Run it** → Erwartet: FAIL (`DockResizer` unbekannt).
- [ ] **Step 3: Implement** wie unter Files.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`; Paket-1-Spielen-Prüfung über `t7check.sh` (Treiber `tests/play_layout_shot.gd` + Spielen-Tests) und `play_workspace_switch_test`, `readability_test` einzeln grün; `tools/check.sh "" all` → `CHECK OK`.
- [ ] **Step 5: Screenshots** Spielen (jeder Reiter) und Karteneditor (jeder Reiter), Pergament + Zwergisch, 1100 + 1440; Karte springt nicht.
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 6: Spielen – eine Hinweiszeile, Wetter-Angebot im Klang-Reiter, Tastenkürzel-Übersicht

**Files:**
- Create: `play/play_shortcuts.gd`
- Modify: `play/play_view.gd` (`_hint`: einzeilig, `TEXT_OVERRUN_TRIM_ELLIPSIS`, voller Text als Tooltip, Hintergrund/Schrift aus Design-Farben über `AppTheme.readable_on`; „×“ für Werkzeug-Hinweise; `_weather_bar` und `_sync_weather_bar` entfallen; `_unhandled_key_input`: „?“ öffnet die Übersicht; Werkzeugleisten-Knopf `circle-help`)
- Modify: `play/play_panel_sound.gd` (oben der bisherige Inhalt der Wetterleiste, solange `Play.sky.current_offer` nicht leer ist)
- Modify: `play/i18n_de.gd`
- Test: `tests/play_hints_test.gd`

**Interfaces:**
- Consumes: `AppTabs.set_badge` (Task 1), Play-Seitenleiste als `AppTabPages` (Task 5).
- Produces: `class_name PlayShortcuts extends RefCounted`
  - `const GENERAL: Array` – `[[Tastentext, englischer Beschreibungs-Schlüssel], …]` mindestens für: Space (nächster Zug), B (Blackout), F (Einfrieren), W (Weltkarte), ⇧W (Weltkarte aufs TV), O (Gliederung), H (vor Spielern verbergen), ⇧G (Raster), ⌘K (Wiki-Suche), ⌘⇧D (Würfel), ⌘Z / ⌘⇧Z (Rückgängig/Wiederholen), ⌘D (Duplizieren), Esc, ?
  - `static func rows() -> Array` – `GENERAL` + je Werkzeug aus `PlayTools`-Definitionen (Tastentext = Index 2, Name = `PlayTools.tool_label(id)`)
  - `static func open(owner: Control) -> Window` – kleines Fenster mit zwei Spalten, schließt mit Esc
- Produces: Einstellung `"play_hints_off"` (Array der Werkzeug-IDs, deren Hinweis weggeklickt ist); `PlayView.hint_dismissed(tool_id: String) -> bool`.

- [ ] **Step 1: Write the failing test** `tests/play_hints_test.gd`:
  - Werkzeug „select“ aktiv → Hinweis sichtbar, `_hint.autowrap_mode == AUTOWRAP_OFF`, eine Zeile (`get_line_count() == 1`), Tooltip = voller Text; „×“ → Hinweis weg, `"select"` in `App.get_setting("play_hints_off")`; Werkzeug wechseln und zurück → bleibt weg. Mehrfachauswahl-Hinweis erscheint trotzdem (Zustands-Hinweise sind nicht wegklickbar).
  - `AppLooks.contrast(Hinweis-Schrift, Hinweis-Hintergrund) >= 4.5` in Standard, Pergament, Zwergisch.
  - Wetter-Angebot setzen (`Play.sky` mit Test-Angebot, Signal `offer`) → kein Knoten über der Karte sichtbar (kein `_weather_bar`), `badge("sound").kind == "dot"`, der Klang-Reiter zeigt „Apply all“; `Play.sky.dismiss_offer()` → Abzeichen weg. Auch ein zweites Angebot während der laufenden Szene erzeugt nichts über der Karte.
  - `PlayShortcuts.rows()` enthält jeden Tastentext aus `GENERAL` und jedes Werkzeug aus `PlayTools`; Taste „?“ (`unicode == 63`) im Spielen → ein `Window` mit diesen Zeilen ist offen; Esc schließt es.
- [ ] **Step 2: Run it** → Erwartet: FAIL.
- [ ] **Step 3: Implement** wie unter Files. Die Einstellung „Wetterklänge automatisch“ bleibt unverändert im Klang-Reiter.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`; vorhandene Spielen-Tests zu Wetter/Klang (`grep -l "sky" tests/*_test.gd`) einzeln grün; `python3 tools/i18n_scan.py play` → 0 fehlende.
- [ ] **Step 5: Screenshots** Spielen mit Hinweis, mit Wetter-Punkt und mit offener Übersicht, Pergament + Zwergisch, 1100 + 1440.
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 7: Kontrast-Prüfung für alle Designs

**Files:**
- Create: `tests/contrast_designs_test.gd`
- Modify: nach Befund die Farben in `ui/theme.gd`, `ui/app_design.gd` bzw. `tools/designs/<id>.py` + `python3 tools/build_designs.py` (dann geänderte Design-Pakete neu bauen und im Index anpassen wie in Paket 1 bei Pergament: Version erhöhen, Prüfsumme/Größe in `official-packages/index.json`)

**Interfaces:**
- Consumes: `AppLooks.BUILTIN`, `AppLooks.apply`, `AppLooks.contrast`, `AppDesign._contrast_on(part, state, color)`, `AppTheme.readable_on` (Paket 1), `AppTabs` (Task 1), Hinweiszeile (Task 6).

- [ ] **Step 1: Write the test** `tests/contrast_designs_test.gd` – für jede installierte eingebaute Design-ID aus `AppLooks.BUILTIN` (inkl. `"contrast"`) nach `AppLooks.apply(id)`:
  - Reiter aktiv: Schrift (`font_selected_color` von `TabBar`) gegen den aktiven Reiter-Grund ≥ 4,5 (Design-Bild: `AppDesign._contrast_on("tab", "", farbe)`, sonst Füllfarbe der `StyleBoxFlat`); inaktiv: `font_unselected_color` gegen den Leisten-Grund ≥ 3,0.
  - Abzeichen der Reiter (alle vier Arten) gegen ihren Grund ≥ 4,5.
  - Chips (`UI.chip`, gedrückt und nicht gedrückt): Schrift gegen Grund ≥ 4,5.
  - Zahlenfeld-Pfeile gegen Eingabe-Grund ≥ 3,0; Initiative-Zeile „am Zug“ und TV-Initiative-Leiste ≥ 4,5 (Funktionen aus Paket 1); Hinweiszeile ≥ 4,5; TP-Text gegen Balken-Füllung **und** leeren Balken ≥ 4,5 (Task 9 liefert die Funktion – bis dahin diesen Punkt mit `if PeopleUtil.has_method("hp_text_colors")` überspringen und in Task 9 scharf schalten).
  - Jede Meldung nennt Design, Element und Wert.
- [ ] **Step 2: Run it** → Erwartet: Liste der durchfallenden Designs (oder `TEST DONE: ok`, dann im Ledger festhalten, dass alle bestehen).
- [ ] **Step 3: Fix** jede gemeldete Stelle an der Farbe (Design-Datei oder Theme), nie an der Grenze; dunkle Designs nicht verschlechtern.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`; `readability_test` einzeln grün; geänderte Design-Pakete: Prüfsummen im Index stimmen (`shasum -a 256` gegen `official-packages/index.json`).
- [ ] **Step 5: Screenshots** der korrigierten Designs (Muster-Vorschau `DesignPreview` oder Treiber `tests/look_tour_shot.gd`).
- [ ] **Step 6: „Commit“** – kein Commit.

### Task 8: Regel-Prüfung kleinstes Fenster für alle Designs

**Files:**
- Modify: `tests/min_window_test.gd` (Ansichten + Kampagnen-Seiten in allen Designs; Reiter-/Kopf-Regel; 115 %)
- Create: `tests/one_tab_style_test.gd` (Quelltext-Prüfung)
- Modify: nach Befund die betroffenen Ansichten

**Interfaces:**
- Consumes: `AppTabs`, `AppHeader`, `Views.LIST`.

- [ ] **Step 1: Extend the tests**:
  - `min_window_test.gd` `_views`: für jede Design-ID aus `AppLooks.BUILTIN` (Deutsch) und für `"standard"` (Englisch): jede Ansicht aus `Views.LIST` passt in `AREA` (1043 × 680); zusätzlich jede Kampagnen-Seite (Kampagne, Session, Szene) mit **jedem** Reiter einmal gewählt.
  - In jedem sichtbaren `AppTabs`: `get_combined_minimum_size().x <= size.x + 0.5`, aktiver Reiter nicht in `overflow_keys()`; in jedem sichtbaren `AppHeader`: `get_combined_minimum_size().x <= size.x + 0.5`.
  - Dasselbe für Kampagne/Session/Szene bei `UI.scale = 1.15` in Standard und Pergament (Review Focus 3).
  - `one_tab_style_test.gd`: kein `TabContainer.new()` oder `TabBar.new()` in `*.gd` außerhalb von `ui/app_tabs.gd`, `ui/app_tab_pages.gd` und `tests/`; keine Zuweisung `add_theme_stylebox_override("tab_` außerhalb von `ui/`.
- [ ] **Step 2: Run them** (`tools/godot.sh … min_window_test.gd`, dann `… one_tab_style_test.gd`, je einzeln) → Erwartet: Befunde oder `TEST DONE: ok`.
- [ ] **Step 3: Fix** jede gemeldete Ansicht (schrumpfen/umbrechen, keine festen Breiten).
- [ ] **Step 4: Run them again** → beide `TEST DONE: ok` ohne `TEST FAIL`.
- [ ] **Step 5: „Commit“** – kein Commit.

### Task 9: Zurückgestellte Kleinigkeiten aus Paket 1

**Files:**
- Modify: `core/app.gd` (Toast-Kommentar; `notice` nimmt `text: Variant` = `String` oder `Callable` → `String`), `app/main.gd` (Hinweise bei `App.language_changed` neu beschriften), `core/campaigns.gd` und `library/library.gd` (Hinweistexte als `Callable`)
- Modify: `campaign/encounter_math.gd` (Kommentar über `rate`), `people/people_util.gd` (Kommentar `hp_color`; neu `avg_level_text`, `hp_text_colors`), `ui/theme.gd` (Kommentar `pill`)
- Modify: `play/play_view.gd` + `play/i18n_de.gd` („Send GM center“ → „Center the TV on my view“ / „TV auf meine Ansicht zentrieren“; alten Schlüssel entfernen)
- Modify: `campaign/campaign_detail.gd` (Party-Zeile mit `avg_level_text`; je Charakter Knopf „Open character“ → `App.navigate("people", {"character_id": id})`), `campaign/scene_detail.gd` (XP-Budget-Zeile mit `avg_level_text`), `people/party_panel.gd` (Gruppe über `CampaignOps.party_of`, Ø-Stufe über `avg_level_text`)
- Modify: `play/play.gd` `apply_gm_view` (wird der Zoom auf „ganze Karte“ angehoben, Mitte = Kartenmitte)
- Modify: HP-Balken-Zeichnung (Stelle, die `PeopleUtil.hp_text_color` nutzt) → Schrift + Kontur aus `hp_text_colors`
- Modify: `play/play_panel_initiative.gd` (Zeile „am Zug“: zusätzlich Markierung links, `border_width_left` ≥ 3 in Akzent-/Kontrastfarbe)
- Modify: `ui/ui.gd` (`is_safe_link`: Schema ohne Groß-/Kleinschreibung), `library/library.gd` (`open_url` ruft `UI.open_link`, keine eigene Prüfung)
- Modify: Tests `tests/index_guard_test.gd` (Hinweistext prüfen), `tests/wording_test.gd` (Begrüßung: genau ein Text „Willkommen, Spielleitung!“ an beiden Stellen), `tests/readability_test.gd` (TV-Leistenbreite mit echter Fenstergröße 1920 × 1080 über `PlayWindow.init_box_width` und gemessener Schrift), Test-Arbeitsordner der Paket-1-Tests am Ende löschen (nur den isolierten Ordner, den der Test selbst anlegt)
- Test: `tests/p2_minors_test.gd`

**Interfaces:**
- Produces: `static func avg_level_text(levels: Array) -> String` in `PeopleUtil` – Mittelwert, eine Nachkommastelle über `num_text(snappedf(avg, 0.1))`; leer → `"–"`.
- Produces: `static func hp_text_colors(track: Color, fill: Color) -> Array` in `PeopleUtil` – `[schrift, kontur]`, so dass `max(contrast(schrift, x), contrast(kontur, x)) >= 4.5` für `x` in `[track, fill]`.
- Produces: `App.notice(id: String, text: Variant, action_text: Variant = "", action: Callable = Callable())` – `Callable`-Texte werden bei jeder Anzeige neu ausgewertet.

- [ ] **Step 1: Write the failing test** `tests/p2_minors_test.gd`:
  - `PeopleUtil.avg_level_text([3, 4, 4])` == `"3,7"` (de) bzw. `"3.7"` (en); `[4, 4]` → `"4"`; `[]` → `"–"`.
  - Kampagnen-Party-Reiter, Szene-XP-Budget und `party_panel` zeigen für dieselbe Gruppe dieselbe Ø-Stufe; ausgeschiedene Charaktere zählen nirgends.
  - Party-Reiter: je aktivem Charakter ein Knopf „Open character“; Klick → `App.navigate` mit `"people"` und der Charakter-ID.
  - `apply_gm_view` mit gespeichertem Zoom 0,01 und Mitte in der Kartenecke → danach liegt `get_map_rect()` ganz im sichtbaren Bereich.
  - `hp_text_colors` erfüllt die Bedingung für Pergament- und Zwergisch-Balkenfarben bei 10 %, 55 %, 90 % Füllung.
  - Initiative „am Zug“: Stilebox hat `border_width_left >= 3`, Randfarbe gegen Zeilengrund ≥ 3,0 in Standard mit Akzent `#1c1407`.
  - `UI.is_safe_link("MAILTO:a@b.de")`, `("HTTPS://x.org")` → true; `("JavaScript:alert(1)")`, `("FILE:///etc")` → false; `Library.open_url("javascript:x")` → false.
  - `App.notice("t", func() -> String: return tr("Continue without it"))` → Hinweis-Text deutsch; `I18n.setup("en")` + `App.language_changed.emit()` → Hinweis-Text englisch.
  - `play/i18n_de.gd` enthält „Center the TV on my view“, nicht mehr „Send GM center“.
- [ ] **Step 2: Run it** → Erwartet: FAIL.
- [ ] **Step 3: Implement** wie unter Files; die vier Kommentare über die richtige Funktion setzen; in `contrast_designs_test.gd` die TP-Prüfung scharf schalten.
- [ ] **Step 4: Run it again** → `TEST DONE: ok`; einzeln grün: `index_guard_test`, `wording_test`, `readability_test`, `encounter_party_test` (Erwartung ggf. auf `avg_level_text` anpassen – Ruling), `safe_link_test`, `contrast_designs_test`.
- [ ] **Step 5: „Commit“** – kein Commit.

### Task 10: Abschluss-Prüfungen

- [ ] **Step 1:** `python3 tools/i18n_scan.py <modul>` für `ui play campaign market gen people compendium notes wiki app sync atlas core library` → jeweils 0 fehlende.
- [ ] **Step 2:** `tools/godot.sh -s res://tools/test.gd -- res://tools/build_languages.gd` → `core/i18n_keys.json` und `official-packages/language-de.timp` neu; danach `language_packs_test` einzeln grün; Prüfsummen aller Einträge in `official-packages/index.json` stimmen.
- [ ] **Step 3:** `tools/check.sh "" all` → `CHECK OK`, `SMOKE DONE`.
- [ ] **Step 4:** Alle Tests dieses Plans und die Paket-1-Tests einzeln (Skript `each.sh`): `app_tabs`, `tab_sites`, `app_header`, `dock`, `play_hints`, `contrast_designs`, `min_window`, `one_tab_style`, `p2_minors`, `readability`, `index_guard`, `safe_link`, `play_workspace_switch`, `asset_list`, `encounter_party`, `wording`, `calgap_fix`, `foundation2`, `language_packs` → alle `TEST DONE: ok` ohne `TEST FAIL`/`SCRIPT ERROR`. Den vollständigen Testlauf nicht starten.
- [ ] **Step 5:** Abschluss-Screenshots aller Ansichten in Pergament, Zwergisch und Hoher Kontrast bei 1100 × 680 und 1440 × 900 (Treiber `tests/audit_content_*.gd`, `tests/audit_prep_*.gd`); keine `SCRIPT ERROR` in den Ausgaben.
- [ ] **Step 6:** Bericht: Rulings, zurückgestellte Kleinigkeiten, geänderte Design-Pakete; kein Commit.
