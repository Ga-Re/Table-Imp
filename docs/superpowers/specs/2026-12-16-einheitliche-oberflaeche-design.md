# Paket 2: Einheitliche Oberfläche (Design)

Stand 2026-12-16. Grundlage: die Prüfung aller Ansichten (Befunde F8, F14, F15–F18 der Inhalts-Prüfung; F8, F9, F14,
F18, F19 der Vorbereitungs-/Spielen-Prüfung; Screenshots unter
`scratchpad/audit_content/` und `…/audit_prep/`) und die zurückgestellten
Kleinigkeiten aus Paket 1 (`docs/superpowers/specs/2026-12-16-fehler-lesbarkeit-design.md`).

## Wozu

Table Imp soll sich in jeder Ansicht gleich bedienen lassen: Reiter sehen überall gleich aus und verhalten sich in
schmalen Fenstern gleich, jede Seite hat denselben Kopf, Seitenleisten springen nicht. Das ist die Grundlage dafür,
dass neue Funktionen (Paket 4) keine neuen Ungleichheiten mitbringen. Zwei automatische Prüfungen halten das fest,
damit es so bleibt.

## Ziele

### 1. Ein Reiter-Baustein für die ganze App

Ein neues gemeinsames Element (Arbeitsname `AppTabs`, in `ui/`), das alle Reiter der App ersetzt.

- **Aussehen (Entscheidung des Nutzers: „unterstrichen“):** Symbol + Text; der aktive Reiter in normaler Schrift mit
  Akzent-Linie darunter, inaktive in gedämpfter Schrift ohne Fläche; Hover leicht hinterlegt. Die Stilwerte kommen
  allein aus dem App-Theme (`ui/theme.gd`, Abschnitt „Tabs“) – keine Ansicht kopiert oder überschreibt sie mehr.
  **Entscheidung des Nutzers:** Designs mit eigenem Reiter-Bild (`ui/designs/<id>/tab.svg`, 14 von 16; über
  `ui/app_design.gd` auf `tab_selected` gelegt) behalten es für den aktiven Reiter – `AppTabs` muss diese Design-Bilder
  also genauso übernehmen wie heute TabBar/TabContainer. Einheitlich sind Aufbau, Verhalten und Schmal-Regel; Design-
  Pakete werden dafür nicht neu gebaut.
- **Regel für schmale Fenster (für alle gleich), in dieser Reihenfolge:**
  1. Alle Reiter mit Symbol und Text.
  2. Passt das nicht: inaktive Reiter nur mit Symbol (Text als Tooltip), der aktive behält seinen Text.
  3. Passt auch das nicht: die hinteren Reiter wandern in einen Knopf „Mehr ▾“ am Ende; der aktive Reiter ist immer
     sichtbar (liegt er im Menü, wird er vorne sichtbar gemacht).
  Nie Scroll-Pfeile, nie ein Reiter, der nicht erreichbar ist.
- **Zähler und Zustände einheitlich:** als kleines Abzeichen hinter dem Text („Downloads 3“, „Begegnung 2“), Zustand
  „fertig/fehlt“ als kleines Symbol statt „✓“ / „!“ / „(2)“ im Titel.
- **Merken:** Wo heute der zuletzt offene Reiter gemerkt wird (Kampagnen-Seiten `view.page_tabs`, Spielen
  `play_dock_tab`, Einstellungen, Generatoren), bleibt das so.
- **Umzustellen (alle heutigen Reiter):**
  | Stelle | heute |
  |---|---|
  | Kampagne, Session, Szene (`campaign/detail_base.gd`, `campaign/scene_detail.gd`) | TabContainer; Szene nur Text mit „✓“/„!“/„(2)“ |
  | Spielen-Seitenleiste (`play/play_view.gd`) | nur Symbole, Stil von Hand kopiert |
  | Karteneditor-Seitenleiste (`editor/map_editor_view.gd` `_build_dock`) | nur Text, Stil von Hand kopiert |
  | Einstellungen (`app/views/settings_view.gd`) | TabContainer mit eigener Schmal-Regel |
  | Generatoren (`gen/gen_view.gd`) | TabBar mit Symbolen |
  | Marktplatz (`market/market_view.gd`) | TabBar ohne Symbole oben rechts im Kopf |
  | Spieler & Charaktere (`people/people_view.gd`) | eigene Kästchen-Knöpfe |
  | Kompendium (`compendium/compendium_view.gd`) | Quellen als eigene Seite mit „Zurück zum Kompendium“ |
  | Sync-Dialog (`sync/sync_panel.gd`), Treffen auf der Weltkarte (`atlas/atlas_meet_panel.gd`) | TabContainer |
  | Muster-Vorschau der Designs (`ui/design_preview.gd`) | TabBar |
- **Nicht** umgestellt werden Auswahl-Chips, die filtern statt Seiten zu wechseln (Kompendium-Typen, Asset-Filter im
  Editor, Bibliotheks-Leiste).

### 2. Ein Kopfbereich für alle Ansichten

Der vorhandene Kopf (`UI.header`: Titel + Untertitel links, Aktionen rechts) wird überall genutzt und erweitert:

- **Aktionen rechts, „⋯“ erst wenn es eng wird (Entscheidung des Nutzers):** gilt für alle Ansichten mit Seitenkopf
  (auch Bibliothek, Spieler & Charaktere, Übersicht, Generatoren, Start-Seiten der Editoren). Alle Knöpfe bleiben
  sichtbar, solange Platz ist; erst wenn der Kopf nicht mehr passt, wandern sie von hinten nach vorne in ein „⋯“-Menü.
  Die Hauptaktion (Primary-Knopf) wandert zuletzt. Auswahlfelder im Kopf (z. B. „Notizen in“ bei Generatoren) wandern
  nicht, sondern schrumpfen. Der Untertitel kürzt sich wie heute zuerst.
- **Reiter stehen unter dem Kopf**, über die ganze Breite, nicht im Kopf (Marktplatz heute oben rechts).
- Umzustellen: Notizen, Wiki, Kampagnen-Seiten (Kampagne/Session/Szene) bekommen denselben Kopf; Marktplatz
  („Quellenangaben exportieren …“ ins „⋯“, Reiter darunter); Kompendium (Quellen werden Reiter „Quellen“ statt eigener
  Seite – wie im Marktplatz); Übersicht („Notizen synchronisieren“ nur, wenn ein Sync-Ziel eingerichtet ist).
- Spielen, Karteneditor und Asset-Editor behalten ihre Werkzeugleiste statt des Seitenkopfs.

### 3. Seitenleisten in Spielen und Karteneditor

- **Feste Breite**, die beim Reiterwechsel nicht springt (heute 340 ↔ 420 px in Spielen, 330 ↔ 390 px im Editor).
- **Ziehbar** an der Kante zur Karte; die Breite wird je Ansicht gemerkt (Einstellung) und beim nächsten Start
  wiederhergestellt; in kleinen Fenstern begrenzt, damit die Karte nutzbar bleibt.
- Die Reiter darin folgen der Regel aus Ziel 1 – in einer breiteren Seitenleiste erscheinen also von selbst mehr
  Texte. Das ersetzt die heutigen Sonderregeln (`_fit_tabs`, feste Breite 340/400 in `_apply_compact`).
- Das automatische Einklappen bei geöffneter Gliederung (Paket 1) bleibt erhalten.

### 4. Hinweise in Spielen

- **Eine Hinweiszeile** statt der heutigen Hinweis-Box mit bis zu drei Zeilen über der Karte: einzeilig, gut lesbar
  auf der dunklen Karte (Design-Farben, Kontrast geprüft), mit „×“ je Werkzeug-Hinweis einmal wegklickbar (gemerkt).
  Auswahl-Hinweise (Mehrfachauswahl, Platzieren, Ausrichten) bleiben, solange der Zustand andauert.
- **Wetter-Angebot** (passende Klänge zum Kalenderwetter, heute `_sync_weather_bar` in `play/play_view.gd`) erscheint
  nicht mehr als Leiste über der Karte – weder beim Szenenstart noch bei einem Wetterwechsel während der Szene
  (`Play.sky.offer`). Stattdessen ein Punkt am **Klang-Reiter**; der Inhalt der heutigen Leiste steht oben im
  Klang-Reiter, solange das Angebot gilt. Die Einstellung „Wetterklänge automatisch“ bleibt. *(Entscheidung des
  Umsetzenden nach der Design-Prüfung.)*
- **„?“ zeigt alle Tastenkürzel** von Spielen (Leertaste, B, F, W, O, H, ⇧G, ⌘K, ⌘⇧D u. a.) in einem kleinen Fenster;
  erreichbar über die Taste „?“ und einen Knopf in der Werkzeugleiste. Die Liste kommt aus derselben Stelle wie die
  Tastenbelegung, damit sie nicht veraltet.

### 5. Zwei automatische Prüfungen

- **Kleinstes Fenster:** jede Hauptansicht (`Views.LIST`) und jede Kampagnen-Seite (Kampagne/Session/Szene, jeder
  Reiter) passt in 1100 × 680 bei eingeklappter Seitenleiste – in allen eingebauten Designs, Deutsch und Englisch.
  Erweitert `tests/min_window_test.gd`; prüft zusätzlich, dass jede Reiterleiste die Regel aus Ziel 1 einhält (kein
  Reiter abgeschnitten oder unerreichbar).
- **Kontrast in allen Designs:** für jedes eingebaute Design (16 + „Hoher Kontrast“) werden die Farben der wichtigen
  Elemente gegen ihren tatsächlichen Hintergrund geprüft: Reiter (aktiv/inaktiv), Abzeichen und Chips, Zahlenfeld-Pfeile,
  Initiative-Zeile „am Zug“, TV-Initiative-Leiste, Hinweiszeile, TP-Text. Grenzwerte wie `AppLooks.check`:
  Text ≥ 4,5, gedämpfter Text und Symbole ≥ 3,0 (WCAG). Ein Design, das durchfällt, wird an der Farbe korrigiert,
  nicht die Grenze gesenkt.

### 6. Zurückgestellte Kleinigkeiten aus Paket 1

- Vier Doc-Kommentare an die richtige Funktion (`core/app.gd` toast, `campaign/encounter_math.gd` rate,
  `people/people_util.gd` hp_color, `ui/theme.gd` pill).
- „Ansicht der SL senden“ → genauer: „TV auf meine Ansicht zentrieren“ (deutsch und englisch angepasst).
- Ø-Stufe überall gleich (eine Nachkommastelle) und aus `CampaignOps.party_of`; die Gruppe unter „Spieler &
  Charaktere“ nutzt dieselbe Funktion statt eines eigenen Filters.
- Party-Reiter der Kampagne: „Charakter öffnen“ je Charakter.
- Zoom „ganze Karte“: beim Anheben des gespeicherten Zooms auch die Mitte so setzen, dass die Karte ganz im Bild ist.
- TP-Text: immer lesbar, auch wenn der Balken 50–65 % gefüllt ist (Schrift mit Kontur oder Farbe je Untergrund).
- Initiative-Zeile „am Zug“ auch bei dunklen Akzenten deutlich (zusätzlich Rahmen oder Markierung links).
- Links: „MAILTO:“ und andere Groß-/Kleinschreibung erkennen; eine einzige Link-Prüfung (`UI.is_safe_link`) für alle
  Stellen.
- Hinweise wechseln die Sprache mit, wenn die App-Sprache wechselt.
- Testlücken schließen: TV-Leistenbreite in echter Größe, Hinweistext der Index-Sicherung, Testordner aufräumen,
  Begrüßungs-Prüfung genauer.

## Nicht-Ziele

- Keine neuen Funktionen: keine Suche mit ⌘K über alles, kein Bestiarium, kein „Kampf beginnen“, keine TV-Vorschau,
  keine Trennung von Notizen und Wiki, kein schnellerer Weg zu Session-Notizen (alles Paket 4).
- Keine Leistungsarbeit (Paket 3).
- Kein Umbau der Werkzeug-Gruppen im Karteneditor (F18) und keine neue Anordnung der Übersicht für breite Fenster.
- Keine neuen Farben für Designs, außer wo die Kontrast-Prüfung eine Farbe als unlesbar meldet.

## Anti-Ziele

- Ein Reiter, der in irgendeiner Fenstergröße nicht mehr erreichbar ist.
- Die Karte in Spielen oder im Editor springt seitlich, wenn man Reiter wechselt.
- Ein bisher gemerkter Zustand (zuletzt offener Reiter, Seitenleiste ein/aus) geht verloren.
- Ein dunkles Design wird schlechter, während ein helles besser wird.
- Etwas ändert sich auf dem TV, ohne dass die Spielleitung es auslöst.

## Rahmen

- Tests nie im echten Arbeitsordner/Einstellungen (isolierter `DMC_WORKSPACE`).
- Sichtbare Änderungen per Screenshot in Pergament **und** einem dunklen Design, bei 1100 × 680 und 1440 × 900 prüfen.
- Neue Texte englisch im Code, deutsch in `<modul>/i18n_de.gd`; `tools/i18n_scan.py` meldet 0 fehlende;
  `core/i18n_keys.json` und das deutsche Sprachpaket neu bauen (`tools/build_languages.gd`).
- Keine App-Version bauen und nicht alle Tests laufen lassen, außer der Nutzer bittet darum; gezielte Tests ja.
- Commit/Push nur auf Bitte. **Entscheidung des Nutzers:** Paket 2 kommt ohne Commit zu Paket 1 auf den Branch
  `fehler-lesbarkeit`.
- In veröffentlichten Texten (Code-Kommentare, Tests, Commits) keine Vergleiche mit anderen Apps.

## Ansätze

- **A) Ein gemeinsamer Baustein** – neues Reiter-Element mit eingebauter Schmal-Regel, jede Ansicht stellt darauf um;
  der vorhandene Kopf wird überall genutzt. Mittlerer Aufwand, bleibt dauerhaft einheitlich. **Gewählt vom Nutzer.**
- B) Nur Stil angleichen – jede Ansicht behält ihre Reiter. Am günstigsten, aber Spieler & Charaktere und Kompendium
  bleiben Sonderfälle, neue Ansichten driften wieder auseinander. Verworfen.
- C) Gemeinsames Seitengerüst (Kopf + Reiter + Inhalt) für jede Ansicht. Am einheitlichsten, aber jede Ansicht wird
  umgebaut; größtes Risiko. Verworfen.
- Reiter-Aussehen: **unterstrichen gewählt vom Nutzer** (statt Kästchen oder Pillen).

## Dem Umsetzenden überlassen

- Innerer Aufbau von `AppTabs` (eigene Knöpfe oder TabBar darunter) und ob es Inhalte selbst umschaltet oder nur ein
  Signal sendet; Hauptsache, alle Stellen nutzen dasselbe Element und dieselbe Schmal-Regel.
- Mindest-/Höchstbreite der ziehbaren Seitenleisten und die Namen der Einstellungen.
- Aussehen des „Mehr ▾“-Knopfs und des Abzeichens, solange sie aus Theme-Werten kommen.
- Wie die Kontrast-Prüfung die tatsächlichen Farben ermittelt (aus Theme/Design-Werten oder aus gezeichneten Pixeln).
- Ob die Prüf-Skripte `tests/audit_*` dafür wiederverwendet werden.
