# Designs

Ein Design ist ein Ordner: `design.json` (Farben, Schrift, Maße) und ein Bild je Teil (`card.svg`, `button.svg` …).

* **Eingebaut:** `python3 tools/build_designs.py` erzeugt die Ordner aus `tools/designs/<name>.py`. Von Hand geänderte oder dazugelegte
  Dateien lässt es stehen (`generated.json`; `--force` überschreibt). In der App ist nur `standard`, die anderen sind Pakete
  (`export_presets.cfg`). Ein neuer Ordner mit `design.json` wird von selbst angeboten und kommt mit in die App. Die `.svg.import` mit `importer="keep"` gehören dazu: ohne sie fehlen die Bilder im Export.
* **Eigene:** `<Arbeitsordner>/themes/<name>/`. Einstellungen → Design → „Eigene Designs“ legt eine Vorlage an, fügt ZIP- oder
  JSON-Dateien hinzu und packt ein Design zum Weitergeben (`ui/design_folder.gd`).
* Die Anleitung für Benutzer ist [guide_de.txt](guide_de.txt) / [guide_en.txt](guide_en.txt) und liegt in jeder Vorlage. **Was sich
  am Format ändert, dort nachtragen.**

| Feld | Bedeutung |
|---|---|
| `dmc_theme: 1`, `name`, `author` | Kopf (`name` als Text oder `{"en": …, "de": …}`) |
| `colors` | Farben der App (`bg surface surface2 surface3 border text muted faint accent accent_dim on_accent danger success warning info`); schwer lesbare Kombinationen werden abgelehnt |
| `inks` | Farben der Zeichnungen: `line`, `line_hi`, `dark`, `fill`, `fill_hi`, `title` (Überschriften) |
| `palette` | `{"#a2abb1": "line", …}`: Diese Farben in den SVG-Dateien stehen für Namen; `+` heller, `-` / `--` dunkler (`accent-`) |
| `tint` | `true`: folgt der Akzentfarbe aus den Einstellungen (`AppLooks.tinted()`; die Helligkeit bleibt, damit alles lesbar bleibt) |
| `light` oder `dark` | die andere Fassung: `{"colors": {…}, "inks": {…}}`; bei den eingebauten von Hand abgestimmt (`tools/designs/versions.py`). Was fehlt, leitet `AppLooks.turned()` aus den Farbtönen ab |
| `tv` | Handouts und Warteschirm: `paper paper_border ink ink_accent backdrop` |
| `heading` | `fonts` (installierte Schriften, die erste vorhandene zählt), `file` (Schrift im Ordner), `uppercase`, `small` (auch für kleine Überschriften) |
| `radius` | Eckenradius der schlichten Kästen daneben |
| `design` | statt `parts`: Teile eines eingebauten Designs benutzen (`standard`, `dwarf`, `elf`, `arcane`, `gnome`, `none`) |
| `parts` | die Teile, siehe unten |

Ein Teil: `{"image": "card.svg", "size": [B, H], "slice": [l, o, r, u], "pad": […], "out": […], "tile": false, "states": {…}}`

* Ein `card.png` (auch `.webp`, `.jpg`) neben der `card.svg` gewinnt; Zustände als `button.hover.png`.
* In einer einzelnen `.json` (Marktplatz) steht die Zeichnung als `"svg": "<path fill=\"{fill}\" …/>"` direkt im Teil.
* `slice`: feste Ränder (9 Felder), `pad`: Innenabstand, `out`: so weit ragt das Teil über das Element hinaus (negativ = kleiner).
  Nichts hinausragen lassen: Nachbarn stehen eng, und Scroll-Bereiche schneiden ab, was übersteht.
* `card`, `card.light`: `line` = Abstand der Rahmenlinie vom Rand (darauf sitzt das Titelschild), `edge` = Breite des gezeichneten Rands.
* `window`: Rahmen um die Ansicht. `pad` = seine Breite; weiter innen darf nichts gezeichnet sein, sonst läuft der Inhalt hinein.
  `window_mid` (für die obere Kante gezeichnet) steht in der Mitte jeder Seite.
* `states`: andere Farben je Zustand, z. B. `{"hover": {"line": "line_hi"}, "disabled": {"line": ["line", 0.3]}}`.

Teile: `card card.light plate tile cell outline inset popup badge sidebar window window_mid button primary danger input nav tool chip tab
progress progress_fill slider slider_fill knob scroll_v scroll_h grabber grabber_h check_off check_on check_mixed radio_off radio_on arrow
sep sep_gem trail backdrop`. `tile` = kleine Kästen, `cell` = dasselbe ohne Eckschmuck (Kalendertage), `outline` = nur die Linie (über
Bildern), `badge` = Etiketten, `trail` = Linie hinter Überschriften.

Stufen („Verzierung“): `full`, `light` (`card.light`, keine Titelschilder und kein Fensterrahmen; immer im Karteneditor, Asset-Editor
und Spielmodus), `off`.
