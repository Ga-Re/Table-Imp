# Kampf beginnen – Entwurf (Paket 4, Funktion 1)

Stand 2026-12-16. Entscheidungen des Nutzers sind markiert; alles andere ist ein Vorschlag von Claude („Claude“).

## Absicht

Am Tisch soll ein Kampf ohne Klick-Arbeit beginnen: die Gruppe und die beteiligten Gegner in die Initiative, die
Zahlen der Spieler eintippen, Runde 1. Heute sind das mindestens drei Knöpfe („Gruppe“, „Begegnung“, „Start“) und für
frei gestellte Gegner je ein Kontextmenü. Der Spielfluss soll nicht stocken.

## Ziele

1. **Ein Fenster „Kampf beginnen“** (Nutzer: Weg A). Geöffnet über:
   - den Hauptknopf im Reiter „Initiative“: außerhalb eines Kampfes heißt er „Kampf beginnen“ (ersetzt „Start“);
     während des Kampfes bleibt er „Nächster Zug“ (Claude),
   - die Taste **I** in Spielen (frei; „Initiative“ heißt auf Deutsch und Englisch gleich) (Claude),
   - den Knopf im leeren Zustand der Initiative-Liste (Claude).
   Ohne laufende Szene ist der Knopf aus; während eines Kampfes tut I nichts (Claude).
2. **Gruppe:** jeder aktive Charakter der Kampagne eine Zeile mit Haken (an) und Zahlenfeld. Die Spieler würfeln
   selbst, der SL tippt die Zahl (Nutzer: „Schnelleingabe“). Leeres Feld = die App würfelt W20 + Initiative-Bonus des
   Bogens. Tab springt von Feld zu Feld, Enter startet überall im Fenster, Esc bricht ab. Das erste Feld hat den Fokus.
3. **Gegner** (Nutzer: „Was die Gruppe sieht“):
   - Sind Figuren ausgewählt: genau die ausgewählten Gegner und NSC.
   - Sonst: jeder Gegner auf der gezeigten Ebene, den die Spieler gerade sehen (nicht versteckt, nicht im Nebel). Ohne
     Sicht-Nebel auf der Karte: jeder nicht versteckte Gegner der Ebene.
   - „Gegner“ = Art „Monster“ oder Haltung „feindlich“.
   - Diese stehen mit Haken (an) in der Liste, mit ihrem Bonus („+2“).
   - Darunter, zugeklappt und ohne Haken: **„Weitere auf der Karte“** – versteckte oder nicht gesehene Gegner und
     nicht-feindliche NSC der Ebene. So lässt sich ein Hinterhalt mit einem Haken dazunehmen (Claude). Ein versteckter
     Gegner bleibt auf der TV-Liste verborgen, wie heute.
   - Szene ohne Karte: die Gegner der Szenen-Begegnung, mit Haken (Claude).
4. **Was schon in der Liste steht** (Claude): Kämpfer, die schon in der Initiative stehen (z. B. von Hand
   hinzugefügt), erscheinen in ihrer Gruppe mit Haken und behalten ihren Wert. Tote aus einem früheren Kampf werden
   nicht angeboten und beim Start entfernt.
5. **Beim Start („Los“):**
   - Zeilen ohne Haken verlassen die Initiative-Liste, Tote früherer Kämpfe auch.
   - Gegner würfeln W20 + Bonus (aus der Kreatur oder dem Kompendium-Eintrag, sonst +0); die bestehende Einstellung
     „Gleiche Gegner würfeln gemeinsam“ gilt.
   - Jeder Kämpfer ist mit seiner Figur verknüpft (Gegner, und Charaktere mit ihrer Figur auf irgendeiner Ebene).
   - Sortieren, Runde 1, erster Zug. Das Spielprotokoll hält den Kampfbeginn wie heute fest.
   - Die Seitenleiste zeigt den Reiter „Initiative“ (Claude).
6. **Nebenbei** (Claude): „Zur Initiative hinzufügen“ im Kontextmenü einer Figur würfelt künftig ebenfalls mit dem Bonus
   der Kreatur (heute W20 ohne Bonus) – dieselbe Hilfsfunktion.

## Nicht-Ziele

- Keine automatische Aufdeckung versteckter Gegner beim Start.
- Keine Änderung an „Gruppe“, „Begegnung“, „Von Hand“, „Zufall“ im Reiter: sie bleiben für Sonderfälle.
- Keine Spieler-Eingabe über die Handys.
- Die Funktionen 2–6 aus Paket 4 entfallen vorerst (Nutzer).

## Anti-Ziele

- Ein Gegner, den die Spieler nicht sehen können, kommt ungefragt in den Kampf und steht sichtbar auf der TV-Liste.
- Ein eingetippter Wert eines Spielers wird überschrieben oder neu gewürfelt.
- Abbrechen verändert die Initiative-Liste.
- Das Fenster passt bei 1100 × 680 oder in einem Design nicht (Prüfungen aus Paket 2).

## Ansätze

- **A – Fenster mit Gruppe und Gegnern (gewählt):** schnell per Tastatur, Kontrolle per Haken. Kosten: ein Fenster mehr.
- B – Fenster nur für die Gruppe: kürzer, aber falsch erkannte Gegner stehen erst einmal drin (auch auf dem TV).
- C – Ohne Fenster in der Seitenleiste: kein Fenster, aber schmal und abhängig vom offenen Reiter.

## Dem Umsetzer überlassen

Aufbau des Fensters innerhalb der App-Bausteine (UI.dialog, Kopf/Reiter-Regeln aus Paket 2), Texte auf Deutsch und
Englisch, die Tests (Auswahlregeln mit Auswahl / Nebel / versteckt / Ebenen / ohne Karte, Eingabe und Würfeln, Abbrechen,
alte Kämpfer, Passform bei 1100 × 680 in allen Designs).
