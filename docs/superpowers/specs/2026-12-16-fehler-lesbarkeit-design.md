# Paket 1: Fehler und Lesbarkeit (Design)

Stand 2026-12-16. Grundlage: Rundgang durch alle Ansichten (4 Prüfungen, Screenshots unter
`scratchpad/audit_*`).

## Wozu

Table Imp soll am Tisch zuverlässig und in jedem Design gut lesbar sein, auch im kleinsten Fenster (1100 × 680) und im
hellen Design „Pergament“. Paket 1 behebt, was heute konkret stört; es ist die Grundlage für Paket 2 (einheitliche
Oberfläche), Paket 3 (Leistung) und neue Funktionen.

## Ziele

1. **Lesbarkeit in allen Designs** (Pergament, dunkle Designs, Hoher Kontrast):
   - Initiative-Zeile „am Zug“ (Spielen): Text in Kontrastfarbe zum Hintergrund (`play/play_panel_initiative.gd`).
   - Initiative-Leiste auf dem TV: Textfarbe aus dem Design statt fest `#e7e9ee`; Breite nach dem längsten Namen
     (`play/play_window.gd` `_pill`).
   - Reiter im Karteneditor und Szenen-Editor: Stil aus dem App-Theme (wie in `play_view.gd`), nicht Godot-Standard
     (`editor/map_editor_view.gd`).
   - Lizenz-Abzeichen im Marktplatz, Icons der Bibliotheks-Leiste, Pfeile an Zahlenfeldern, Text in HP-Balken: Farben aus
     dem Design, ausreichender Kontrast.
   - Zahlen in Tabellen (RK, passive Wahrnehmung u. a.): Ziffern, die nicht wie Buchstaben aussehen (keine „IO“ für 10).
   - Kacheln „Auf einen Blick“ / „Als Nächstes“ im Pergament-Design dürfen nicht wie deaktiviert wirken.
2. **Alles passt ins kleinste Fenster** (1100 × 680, Seitenleiste eingeklappt):
   - Startseite: Bildlauf; Ordner und „Loslegen“ vor den Design-Kacheln.
   - Wiki (Welt-/Ansichtsauswahl schrumpfen), Bibliothek (Höhe), Spieler & Charaktere (Filter, Spalten, Werte-Raster),
     Kampagnen-Kalender (Sonntag), Begegnungs-Tabelle (HG/EP), Notizen-Sortierung, Generatoren-Texte.
   - Sync-Ziele-Dialog in den Notizen: so groß wie sein Inhalt.
3. **Fehler**:
   - Asset-Editor: „Neues Asset“ zeigt nicht mehr die Teile des vorigen Assets (`asset_component_list.gd`).
   - Spielen: Karte startet in jeder Fenstergröße passend gezoomt (erst in der echten App bestätigen).
   - Spielen: die automatisch eingeklappte Seitenleiste kommt nach dem Schließen der Gliederung zurück; der Hinweis auf
     der Seite ohne Karte stimmt mit dem überein, was sichtbar ist.
   - Spielen: der TV-Knopf bleibt in schmalen Fenstern beschriftet; erst Zeit-Knöpfe weichen ins Kalendermenü.
   - Begegnung: HG aus der verknüpften Kreatur; „unbekannt“ statt „Niedrig“, wenn nichts zählbar ist; Gruppenzahlen
     (Anzahl, Ø Stufe) überall gleich (ausgeschiedene Charaktere zählen nicht mit).
   - Asset-Editor-Hinweis nennt den Knopf so, wie er heißt („Hinzufügen“).
   - Laufendes Spiel speichert beim Wechsel des Arbeitsordners (`play/play.gd` `_on_workspace_changed`).
   - Links in Notizen und Kompendium-Startseiten öffnen nur Web-Adressen (http/https, mailto, obsidian).
4. **Datensicherheit bei abgeschnittenen Index-Dateien** (Bibliothek `collection.json`, Spieler `players.json`):
   Die App erkennt die unlesbare Datei, speichert diese Liste dann nicht mehr (nichts wird überschrieben) und zeigt einen
   bleibenden Hinweis mit dem Knopf **„Sicherung wiederherstellen“**. Erst der Klick stellt die Sicherung
   (`….corrupt-<Datum>` bzw. die letzte lesbare Fassung) wieder her. **Entscheidung des Nutzers: er entscheidet selbst,
   nichts automatisch.**
5. **Deutsche Begriffe**: einheitlich „Spieleranzeige“ (nicht „Spielerbildschirm“), „Session-Protokoll“; englische Reste
   („Theater of the Mind“, „Recap“, „SL-Mitte senden“ u. Ä.) übersetzt; einheitliche Begrüßung; Zählformen ohne „(e)“.

## Nicht-Ziele

- Keine neue Reiter-Komponente und kein einheitlicher Kopfbereich (Paket 2).
- Keine Leistungsarbeit (Paket 3), keine neuen Funktionen.
- Kein Umbau der Seitenleisten in Spielen und Editor (feste/ziehbare Breite → Paket 2).

## Anti-Ziele

- Ein Fix, der ein dunkles Design verschlechtert, während er Pergament verbessert.
- Daten werden ohne Zutun des Nutzers ersetzt oder gelöscht.

## Rahmen

- Tests nie im echten Arbeitsordner/Einstellungen (isolierter `DMC_WORKSPACE`).
- Jede sichtbare Änderung per Screenshot in Pergament **und** einem dunklen Design, bei 1100 × 680 und 1440 × 900 prüfen.
- Neue Texte englisch im Code, deutsch in `<modul>/i18n_de.gd`.
- Keine App-Version bauen und nicht alle Tests laufen lassen, außer der Nutzer bittet darum; gezielte Tests ja.
- Commit/Push nur auf Bitte.

## Ansätze

- **Lesbarkeit:** (a) jede gefundene Stelle auf Design-Farben umstellen (gewählt) – gezielt, sofort wirksam;
  (b) zusätzlich eine automatische Kontrastprüfung aller Designs – gehört zu Paket 2.
- **Kleinstes Fenster:** schrumpfende/umbrechende Elemente je Ansicht (gewählt); ein allgemeines Layout-System → Paket 2.
- **Abgeschnittene Index-Datei:** A) nicht mehr speichern + Knopf „Sicherung wiederherstellen“ (**gewählt vom Nutzer**);
  B) automatisch wiederherstellen und melden (verworfen: kann ohne Zutun ältere Fassung zurückbringen).

## Dem Umsetzenden überlassen

- Genaue Farben (aus den Design-Werten: TEXT/ON_ACCENT/MUTED usw.), Mindestkontraste orientiert an `AppLooks.check`.
- Wie die Ziffern lesbar werden (Schrift-Feature für Lining-Ziffern oder andere Schrift für Zahlenzellen).
- Ob die Prüf-Skripte `tests/audit_*` als Regressionstests bleiben oder ersetzt werden.
