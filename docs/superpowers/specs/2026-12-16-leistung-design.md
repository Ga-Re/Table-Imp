# Paket 3: Leistung (Design)

Stand 2026-12-16. Grundlage: die Leistungsprüfung der Rundgänge (Bericht „Table Imp performance audit“, Rohdaten unter
`scratchpad/audit_perf/`) und eine Startmessung der fertigen Mac-App
(Testbau nur zum Messen, `scratchpad/p3/export/`).

## Wozu

Table Imp soll am Tisch flüssig bleiben: keine Ruckler beim Türöffnen, kein Einfrieren beim Öffnen von Ansichten,
kein Speicher, der mit jeder Karte wächst. Neue Funktionen sind nicht Teil dieses Pakets.

## Messwerte vorher

| Was | Heute | Ziel |
|---|---|---|
| Marktplatz, Kosten pro gezeichnetem Bild | 37 ms (andere Ansichten 2–3 ms) | ≤ 5 ms |
| Marktplatz, erstes Öffnen | 400–450 ms eingefroren (bis zu 13 Neuaufbauten in einem Bild, Katalog-Lesen 43 ms im Hauptthread) | kein Bild > 100 ms |
| Tür öffnen/schließen, 2 730 Sicht-Segmente, 6 Sichtquellen | 52 ms Rechnung, 66 ms bis zum Bild | ≤ 16 ms im Hauptthread |
| Erstes Öffnen Spielen / Karteneditor / Kampagnen | 703 / 557 / 480 ms (Code wird erst dann übersetzt) | ≤ 150 ms, wenn die App ein paar Sekunden lief |
| Kartenbilder im Grafikspeicher | +64 MB je Karte, 884 MB nach 10 Karten, bleibt auch auf der Übersicht | Obergrenze 384 MB; beim Verlassen von Spielen/Editor freigegeben |
| Szenenstart/-stopp | +6 Objekte je Zyklus | 0 |
| App-Start (fertige App) | ca. 2,4 s bis zum ersten Bild; bis dahin nur der Standard-Startbildschirm der Engine | Table-Imp-Startbild nach ca. 0,5 s; Ladezeit selbst unverändert |

Startmessung der fertigen App (Testbau, leerer Arbeitsordner, eigener Home-Ordner): Engine bereit 0,6 s, Laden des
Codes der dauerhaft laufenden Teile bis 1,9 s (davon `core/app.gd` allein ~1 s), Übersicht 2,0 s. Erster Start nach
einem neuen Bau 9 s (Prüfung durch macOS, einmalig).

## Ziele

1. **Marktplatz flüssig**
   - Runde Ecken der Vorschaubilder werden einmal ins Bild eingebacken (beim Laden des Vorschaubilds, nicht im
     Hauptthread), `clip_children` an den Karten entfällt (`market/market_card.gd`).
   - Die Kartenliste wird höchstens einmal pro Bild neu aufgebaut (Merkzeichen + verzögerter Aufruf statt sofortigem
     `_refresh_grid()` an ~10 Stellen in `market/market_view.gd`); vorhandene Karten werden nach Paket-ID behalten,
     nicht nach Position.
   - Große Kataloge (z. B. 537 Pakete) werden im Hintergrund gelesen (`MarketAdapters.parse`).
2. **Türen ohne Hänger** (Entscheidung des Nutzers: „Beides“)
   - Ändert sich nur eine Tür, wird nur ihr Wandstück in der Segmentliste ersetzt statt alle Wände neu aufzubauen.
   - Neu berechnet werden nur Sichtquellen (Figuren, Gruppenmarker, Lichter), deren Reichweite die Tür erreicht; alle
     anderen behalten ihr Ergebnis (heute macht `_walls_rev` in `map/map_vision.gd` jede Quelle ungültig).
   - Was danach noch zu rechnen ist, läuft im Hintergrund auf mehreren Kernen; das neue Ergebnis erscheint ein bis zwei
     Bilder später. **Vom Nutzer akzeptiert:** beim **Öffnen** kann der Nebel der Tür kurz nachziehen.
   - **Schließen/Abschließen (Entscheidung des Nutzers: „sofort dunkel, dann genau“):** im selben Bild wird der Bereich
     hinter der Tür verdeckt (z. B. der Schatten der Tür aus den betroffenen Sichtpolygonen geschnitten oder die
     betroffenen Quellen bis zum Ergebnis ausgeblendet); Figuren/Gegner dahinter verschwinden sofort – auf SL-Karte,
     Spieleranzeige und Handys. Kurz darf zu viel dunkel sein, **nie zu viel sichtbar**. Die genaue Berechnung folgt im
     Hintergrund.
   - SL-Karte und Spieleranzeige zeigen immer denselben Stand (keine halbe Aktualisierung auf nur einem Bildschirm).
3. **Erstes Öffnen ohne Warten**
   - Nach dem ersten Bild lädt die App den Code von Spielen, Karteneditor, Kampagnen, Marktplatz und Notizen still im
     Hintergrund vor (`app/main.gd`, `_create_view` nutzt danach das vorgeladene Skript).
   - Öffnet der Nutzer eine Ansicht, bevor das Vorladen fertig ist, wartet er höchstens so lange wie heute.
   - Geht das Übersetzen nicht sicher im Hintergrund, lädt die App die Skripte in kleinen Stücken im Hauptthread – nur
     während der Nutzer nichts tut (keine Eingabe seit ~1 s) – *Entscheidung des Umsetzenden nach der Design-Prüfung*.
4. **Speicher der Kartenbilder**
   - Standard-Obergrenze `library_texture_budget_mb` 1024 → 384 (eine eigene Einstellung des Nutzers bleibt).
   - Freigegeben werden die Bilder der beendeten Szene (Spielen) und Bilder anderer Karten, die keine Ansicht mehr zeigt.
     **Entscheidung des Nutzers:** die gerade offene Karte des Karteneditors bleibt im Speicher, auch wenn man die
     Ansicht wechselt (Rückkehr ohne Warten).
   - Die 384-MB-Grenze ist weich (*Entscheidung des Umsetzenden nach der Design-Prüfung*): Bilder einer offenen Karte
     oder laufenden Szene werden nie verworfen, auch wenn diese Karte allein mehr braucht.
   - Das Leck von ~6 Objekten je Szenenstart/-stopp (`play/play.gd`) wird gefunden und geschlossen.
5. **Startbild**
   - Das vorläufige Table-Imp-Logo des Nutzers (Kobold mit W20 auf dem Spieltisch, Schriftzug „TABLE-IMP“; Vorlage
     2048 × 2048 WebP, gesichert unter `scratchpad/p3/logo_source.webp`) ist das Startbild: als PNG ins Projekt, zentriert
     auf dunklem Grund passend zum Logo-Rahmen, ersetzt den Standard-Startbildschirm der Engine (`project.godot`,
     `application/boot_splash/*`). **Entscheidung des Nutzers.** Die Ladezeit selbst bleibt (Entscheidung des Nutzers).
   - Das Logo ist ausdrücklich vorläufig: es liegt als eine Datei vor, damit ein späteres endgültiges Logo nur diese Datei
     ersetzt.
6. **Messungen als Tests**: zu jedem Ziel eine Zeit- bzw. Speichermessung, die bei Rückschritt fehlschlägt (Grenzen mit
   Spielraum, damit langsamere Rechner nicht rot werden).

## Nicht-Ziele

- Kein Umbau des Code-Ladens beim App-Start (Entscheidung des Nutzers: nur Startbild).
- Kein Strom sparen: flackernde Lichter bleiben bei 60 Bildern/s, der Bildschirm bleibt wach wie bisher
  (Entscheidung des Nutzers).
- Keine neuen Funktionen, keine Änderungen am Aussehen außer dem Startbild.

## Anti-Ziele

- Spieleranzeige und SL-Karte zeigen unterschiedlichen Nebel.
- Eine Figur sieht durch eine geschlossene Tür (auch nicht für ein Bild) – auf keinem Bildschirm, auch nicht auf den
  Handys der Spieler.
- Eine Karte lädt sichtbar neu, während sie offen ist (Speicherfreigabe nur für nicht offene Karten).
- Ein Marktplatz-Paket verschwindet oder taucht doppelt auf, weil Karten nach ID behalten werden.

## Rahmen

- Tests nie im echten Arbeitsordner/Einstellungen (isolierter `DMC_WORKSPACE`); Messungen der fertigen App nur im
  Testbau unter `scratchpad/` mit eigenem Home-Ordner.
- Keine App-Version bauen und nicht alle Tests laufen lassen, außer der Nutzer bittet darum; gezielte Tests ja.
  (Der Testbau zum Messen des Starts war ausdrücklich erlaubt.)
- Commit/Push nur auf Bitte; Paket 3 kommt wie Paket 1 und 2 ungespeichert auf `fehler-lesbarkeit`.
- Texte englisch im Code, deutsch in `<modul>/i18n_de.gd`.
- In veröffentlichten Texten keine Vergleiche mit anderen Apps.

## Ansätze

- **Türen:** (a) nur betroffene Quellen neu, (b) Sichtberechnung im Hintergrund, (c) beides. **Gewählt vom Nutzer: (c).**
  Schließen: „sofort dunkel, dann genau“ (gewählt) statt „Schließen immer sofort genau“.
- **Speicher Karteneditor:** aktuelle Editor-Karte behalten (gewählt) statt beim Verlassen alles freigeben.
- **App-Start:** Startbild + gezielt kürzen / nur Startbild / großer Umbau / weglassen. **Gewählt vom Nutzer: nur
  Startbild.**
- **Umfang:** mit oder ohne Strom sparen. **Gewählt vom Nutzer: ohne Strom sparen.**
- **Marktplatz-Ecken:** ins Vorschaubild backen (gewählt, mein Vorschlag: kostet nichts pro Bild) statt Shader je Karte.
- **Erstes Öffnen:** Hintergrund-Vorladen nach dem ersten Bild (gewählt) statt Vorladen beim Start (würde den Start
  verlängern).

## Dem Umsetzenden überlassen

- Wie „Reichweite erreicht die Tür“ geprüft wird (Rechteck der Reichweite, letztes Sichtpolygon o. Ä.), solange keine
  Quelle ausgelassen wird, deren Sicht sich ändert.
- Wie die Hintergrundrechnung synchronisiert wird (WorkerThreadPool, Ergebnis im Hauptthread übernehmen).
- Größe des Startbilds (Dateigröße klein halten; das Original hat 5,9 MB) und genaue Grundfarbe.
- Genaue Testgrenzen (mit Spielraum zu den Zielwerten oben).
