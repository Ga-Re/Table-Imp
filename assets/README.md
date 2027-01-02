# Standard-Dateien · Standard files

[Deutsch](#deutsch) · [English](#english)

## Deutsch

Hier liegt alles, was Table Imp von Haus aus mitbringt: Texturen, Geräusche, Symbole, Designs, das App-Bild und die Tabellen.
**Austauschen:** Datei durch eine mit demselben Namen ersetzen. **Erweitern:** neue Datei in den passenden Ordner legen.
Danach Table Imp neu starten. Fertige Karten, Einstellungen und Pakete bleiben gültig.

| Ordner | Inhalt | Formate | Größe |
|---|---|---|---|
| `textures/terrain` | Böden zum Malen (Gras, Erde …) | PNG, WebP, JPG | 512 × 512, nahtlos kachelbar |
| `textures/pattern` | Fußböden (Dielen, Fliesen …) | PNG, WebP, JPG | 512 × 512, nahtlos |
| `textures/roof` | Dächer | PNG, WebP, JPG | 512 × 512, nahtlos |
| `textures/path` | Wege und Hecken, der Weg läuft nach rechts | PNG, WebP | 512 × 128, links und rechts nahtlos, Rand oben und unten durchsichtig |
| `textures/wall` | sichtbare Mauern, laufen nach rechts | PNG, WebP | 512 × 64, links und rechts nahtlos |
| `textures/other` | `blank`: die leere Fläche „Einfarbig“ | PNG, WebP, JPG | 512 × 512 |
| `textures/weather` | `clouds`: die Wolken des Wetters | PNG, WebP, JPG | 1024 × 1024, Graustufen, nahtlos |
| `objects/<Gruppe>` | Objekte für Karten: `<name>_1` bis `<name>_4`, dazu Zustände wie `_off` (Feuer aus) oder `_open` | WebP | etwa 190 px je Feld (`ppc` in `objects.json`), durchsichtig, von oben gesehen, ohne Schlagschatten |
| `effects` | `fire_0` … `fire_4`: das Feuer als Film mit 64 Bildern, von windstill bis Sturm. Linke Hälfte Hitze, rechte Hälfte Deckung | WebP | 2048 × 1920, Graustufen, je Hälfte 8 × 8 Bilder; Aufteilung nicht ändern |
| `art/basic` | der eingebaute Bildstil „Schlicht“: ein Themenbild, ein Platzhalter je Art, in `tokens/` ein Symbol je Kreaturentyp (muss in einen Kreis passen) | WebP | Platzhalter und Symbole 640 × 640, Themenbild 2048 × 878 |
| `play` | Vorlagen der schnellen Battlemaps (je Landschaft ein Bild mit vier Karten) | WebP | Namen und Aufteilung nicht ändern |
| `sounds/steps/<Boden>` | Schritte je Boden | OGG, WAV, MP3 | 0,1–0,6 s, mono, ein Schritt je Datei |
| `sounds/weather` | `wind`, `rain`, `hail` (Schleifen), `thunder0`, `thunder1` … | OGG, WAV, MP3 | Schleifen etwa 20 s, Ende geht nahtlos in den Anfang über; mehrere Varianten mit Zahl: `rain0`, `rain1` … |
| `sounds/ambience` | Umgebungsgeräusche (Schleifen), **von der App noch nicht benutzt** | OGG, WAV, MP3 | Ende geht in den Anfang über |
| `icons` | Symbole der Oberfläche | SVG | 24 × 24, weiß oder `currentColor` |
| `icons/richtext` | Symbole im Schreibfeld der Notizen | SVG | 24 × 24 |
| `designs/<Name>` | Aussehen der App: `design.json`, ein Bild je Teil, Schrift | JSON, SVG, PNG, TTF, OTF | siehe [designs/README.md](designs/README.md) |
| `app` | `icon.png` (App-Bild), `splash.png` (Startbild), `icon.icns` (Mac), `icon.ico` (Windows) | PNG | 1024 × 1024 / 640 × 640, Ecken durchsichtig |
| `data/generators` | Tabellen der Generatoren (Namen, Tavernen, Schätze …) | JSON | Texte als `["Englisch", "Deutsch"]` |
| `data/compendium` | angebotene Kompendium-Quellen, eine je Datei | JSON | |
| `data/sheets` | die drei mitgelieferten Charakterbogen-Vorlagen | JSON | |

### Austauschen

* Neue Bilder am besten als WebP speichern, so sind auch die mitgelieferten (nur das App-Bild muss PNG bleiben).
* Name gleich lassen, z. B. `textures/terrain/grass.webp`. Bei Texturen darf die Endung eine andere sein, dann aber die alte Datei
  löschen: Liegen zwei nebeneinander, gewinnt PNG, dann WebP, dann JPG. Texturen über 2048 px werden verkleinert.
* **Designs:** Ein `card.png` neben `card.svg` gewinnt. Oder die SVG-Datei selbst ändern.
* **App-Bild:** eigenes `icon.png` hineinlegen, dann `tools/godot.sh -s res://tools/make_icon.gd`. Das macht Startbild, Mac- und Windows-Symbol neu.

### Erweitern

* **Texturen:** Datei in `terrain`, `pattern`, `path`, `wall` oder `roof` legen; sie erscheint im Karteneditor. Der Name kommt aus dem
  Dateinamen. Wer mehr will, legt eine gleichnamige `.json` daneben, z. B. `moos.json` zu `moos.webp`:
  `{"de": "Moos", "en": "Moss", "tile_cells": 5, "ground": "grass"}`. `tile_cells` = so viele Felder breit ist eine Kachel,
  `path_width` = Breite von Wegen und Mauern in Feldern, `ground` = Boden für die Schritte (sonst rät die App ihn).
  Eine hinzugefügte Textur später nicht umbenennen: Karten, die sie benutzen, zeigen dann eine schlichte Fläche.
* **Objekte:** vier Bilder `<name>_1.webp` … `_4.webp` in eine Gruppe legen und in `objects/objects.json` eintragen; das Format steht oben in
  `library/lib_objects.gd`. Die App kopiert Objekte in den Arbeitsordner. Neue und getauschte kommen dort erst an, wenn
  `STARTER_VERSION` in `library/library.gd` um eins steigt; Name, Schlagwörter und Karten bleiben dabei, wie sie sind.
* **Bildstile** (Themenbilder, Kompendium, Wiki, Token) sind eigene Pakete aus dem Marktplatz, siehe [art/README.md](../art/README.md).
* **Schritte:** jede Datei im Ordner des Bodens ist eine Variante. Ordner: `stone earth grass leaves wood sand gravel snow water metal
  carpet mud` (fehlende einfach anlegen).
* **Wettergeräusche:** weitere Varianten mit Nummer: `thunder2.ogg`, `rain1.ogg`. Donner kommt zufällig.
* **Symbole:** eine neue SVG-Datei ist im Programm unter ihrem Dateinamen verfügbar.
* **Designs:** ein neuer Ordner mit `design.json` erscheint in Einstellungen → Design und kommt mit in die App.

### Gut zu wissen

* Fehlt eine Datei oder ist sie kaputt, läuft die App weiter: Texturen werden berechnet, Symbole zeigen ein neutrales Zeichen,
  Geräusche bleiben stumm, Designs nehmen das Standard-Design. In der Konsole steht, welche Datei es war.
* **Skripte lassen deine Änderungen in Ruhe.** In `generated.json` steht, was sie zuletzt geschrieben haben. Was anders aussieht, lassen
  sie stehen und nennen es; `--force` überschreibt es trotzdem.
* Dateien mit der Endung `.import` gehören Godot. Nicht bearbeiten; vor einem Commit einmal `tools/godot.sh --import` ausführen und
  sie mit einchecken.
* `tools/export.sh` packt alles in die App, von den Designs nur `standard` und selbst hinzugefügte. Die übrigen Designs gibt es als Paket in
  `official-packages/`. Nach einer Änderung daran das Paket neu bauen (siehe [README](../README.md)).
  `tools/pack_check.sh` prüft ohne App-Bau, ob alle Dateien mitkommen.
* **Lizenzen:** Nur Dateien nehmen, die weitergegeben werden dürfen, denn sie liegen in der App und im öffentlichen Repository.
  Herkunft, Urheber und Lizenz in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) eintragen. Wird eine genannte Datei ersetzt, den
  alten Eintrag anpassen. Zu einer Schrift gehört ihr Lizenztext in denselben Ordner.

## English

Everything Table Imp brings along is here: textures, sounds, icons, designs, the app picture and the tables.
**Swap:** replace a file with one of the same name. **Extend:** put a new file into the matching folder.
Then restart Table Imp. Existing maps, settings and packages stay valid.

| Folder | Content | Formats | Size |
|---|---|---|---|
| `textures/terrain` | grounds to paint (grass, dirt …) | PNG, WebP, JPG | 512 × 512, seamless |
| `textures/pattern` | floors (planks, tiles …) | PNG, WebP, JPG | 512 × 512, seamless |
| `textures/roof` | roofs | PNG, WebP, JPG | 512 × 512, seamless |
| `textures/path` | paths and hedges, running to the right | PNG, WebP | 512 × 128, seamless left and right, see-through at the top and bottom edge |
| `textures/wall` | visible walls, running to the right | PNG, WebP | 512 × 64, seamless left and right |
| `textures/other` | `blank`: the empty "Plain" surface | PNG, WebP, JPG | 512 × 512 |
| `textures/weather` | `clouds`: the clouds of the weather | PNG, WebP, JPG | 1024 × 1024, greyscale, seamless |
| `objects/<group>` | objects for maps: `<name>_1` to `<name>_4`, plus states such as `_off` (fire out) or `_open` | WebP | about 190 px per square (`ppc` in `objects.json`), see-through, seen from above, no cast shadow |
| `effects` | `fire_0` … `fire_4`: the fire as a film of 64 pictures, from calm to storm. Left half heat, right half cover | WebP | 2048 × 1920, greyscale, 8 × 8 pictures in each half; keep the layout |
| `art/basic` | the built-in picture style "Simple": one theme picture, one placeholder per kind | WebP | placeholders 640 × 640, theme picture 2048 × 878 |
| `play` | templates of the quick maps (one picture with four maps per landscape) | WebP | keep names and layout |
| `sounds/steps/<ground>` | steps for each ground | OGG, WAV, MP3 | 0.1–0.6 s, mono, one step per file |
| `sounds/weather` | `wind`, `rain`, `hail` (loops), `thunder0`, `thunder1` … | OGG, WAV, MP3 | loops about 20 s, the end runs into the start; variants carry a number: `rain0`, `rain1` … |
| `sounds/ambience` | background sounds (loops), **not used by the app yet** | OGG, WAV, MP3 | the end runs into the start |
| `icons` | icons of the interface | SVG | 24 × 24, white or `currentColor` |
| `icons/richtext` | icons in the text field of the notes | SVG | 24 × 24 |
| `designs/<name>` | the look of the app: `design.json`, one picture per part, font | JSON, SVG, PNG, TTF, OTF | see [designs/README.md](designs/README.md) (German) |
| `app` | `icon.png` (app picture), `splash.png` (start picture), `icon.icns` (Mac), `icon.ico` (Windows) | PNG | 1024 × 1024 / 640 × 640, corners see-through |
| `data/generators` | tables of the generators (names, taverns, treasure …) | JSON | texts as `["English", "German"]` |
| `data/compendium` | compendium sources on offer, one per file | JSON | |
| `data/sheets` | the three character sheet templates that come with the app | JSON | |

### Swap

* Best save new pictures as WebP, like the ones that ship (only the app picture has to stay PNG).
* Keep the name, for example `textures/terrain/grass.webp`. A texture may have another ending, but then delete the old file: if two
  are there, PNG wins, then WebP, then JPG. Textures above 2048 px are made smaller.
* **Designs:** a `card.png` beside `card.svg` wins. Or change the SVG file itself.
* **App picture:** put in your own `icon.png`, then run `tools/godot.sh -s res://tools/make_icon.gd`. It makes the start picture and the
  icons for Mac and Windows again.

### Extend

* **Textures:** put a file into `terrain`, `pattern`, `path`, `wall` or `roof`; it appears in the map editor. Its name comes from the
  file name. For more, put a `.json` of the same name beside it, for example `moss.json` for `moss.webp`:
  `{"en": "Moss", "de": "Moos", "tile_cells": 5, "ground": "grass"}`. `tile_cells` = how many squares wide one tile is,
  `path_width` = width of paths and walls in squares, `ground` = the ground for the steps (otherwise the app guesses it).
  Do not rename an added texture later: maps that use it then show a plain surface.
* **Objects:** put four pictures `<name>_1.webp` … `_4.webp` into a group and list them in `objects/objects.json`; the format is described at the top
  of `library/lib_objects.gd`. The app copies objects into the workspace. New and swapped ones arrive there only when
  `STARTER_VERSION` in `library/library.gd` goes up by one; names, tags and maps stay as they are.
* **Picture styles** (theme pictures, compendium, wiki, tokens) are packages of their own from the marketplace, see [art/README.md](../art/README.md).
* **Steps:** every file in the folder of a ground is a variant. Folders: `stone earth grass leaves wood sand gravel snow water metal
  carpet mud` (just create a missing one).
* **Weather sounds:** more variants carry a number: `thunder2.ogg`, `rain1.ogg`. Thunder is picked at random.
* **Icons:** a new SVG file can be used in the program under its file name.
* **Designs:** a new folder with a `design.json` appears in Settings → Design and goes into the app.

### Good to know

* If a file is missing or broken, the app goes on: textures are calculated, icons show a neutral sign, sounds stay silent, designs use
  the standard design. The console names the file.
* **Scripts leave your changes alone.** `generated.json` holds what they wrote last. Files that look different now stay, and the script
  names them; `--force` overwrites them anyway.
* Files ending in `.import` belong to Godot. Do not edit them; run `tools/godot.sh --import` once before a commit and commit them too.
* `tools/export.sh` packs everything into the app, but of the designs only `standard` and the ones you added. The other designs are
  packages in `official-packages/`. After changing one, build its package again (see the [README](../README.md)).
  `tools/pack_check.sh` checks without building the app that all files come along.
* **Licences:** only use files that may be passed on, because they are part of the app and of the public repository. Enter origin, author
  and licence in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md). If you replace a file named there, correct the old entry. A font
  needs its licence text in the same folder.
