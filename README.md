# Table Imp

A desktop tool for Game Masters who run **in-person** tabletop games with a TV or monitor lying on the table.
Prepare worlds, campaigns, sessions and scenes, draw battle maps with walls, doors, lights and sounds, and show them to
your players on the TV with fog of war – while you keep the full picture on your laptop.

Made with Godot 4.8 (GDScript) for macOS and Windows. The interface is built in English; German and further languages are
language packages (Settings → General → More languages). Table Imp is an unofficial, 5E-compatible tool and is not affiliated with Wizards of the Coast.

![A wiki page with its info box and the pages around it](docs/screenshots/wiki-page.png)

## Features

| Area | What it does |
|---|---|
| Worlds & campaigns | A world holds its wiki, world maps, NPCs, calendar, currency and units; several campaigns can play in one world. Campaign → session → scene planning, handouts, encounters, a session log and an end-of-session summary. |
| Wiki | One place for places, NPCs, player characters, quests, factions, items, notes and your own kinds of pages – with templates, typed connections, folders and smart folders, several list views, filters, pictures, sections only for the GM and a relationship graph. Typing `/` in a text links anything. What the players of each campaign know is kept per campaign. |
| Play | Runs a scene: GM view plus a player display on the TV (fog of war, vision, lights, initiative, audio mixer, weather and time of day), panels you arrange yourself, a status bar, undo, a pause screen with a clock, floating wiki cards, ⌘K search, and questions when the players might have discovered something. |
| World maps | Travel maps with places, regions and routes, a veil over the unknown, journeys day by day and travel encounters. |
| Map editor | Battle maps with rooms, walls, doors, terrain, caves, paths, lights and sounds, several levels per map, square / hex / isometric grids; Universal VTT import and export. |
| Library | Your images, maps, video maps, sounds, tokens and creatures; imports folders, archives, Dungeondraft packs and Universal VTT maps. |
| Players & characters | Your group with full character sheets, NPCs with portraits, stat blocks and actions. |
| Compendium | Monsters, spells, items, conditions and rules with pictures, plus your own entries and enemies. |
| Generators | NPCs, names, taverns, rumours, treasure, shops, your own roll tables and random encounters, with a history. Every list behind them can be seen, changed and extended; build generators of your own or load more lists from the marketplace. |
| Sync | Wiki pages and notes as Markdown in a cloud folder or Obsidian vault, WebDAV, a GitHub repository, Notion, LegendKeeper or Joplin. |
| Phones | Player phones and a GM tablet over the local network (QR code, no account): character sheet, handouts, initiative, dice, world maps and "What we know". |
| Packages | Share monsters, NPCs, characters, tables, worlds, adventures, designs and calendars as `.timp` files – with licences, credits and updates – and publish them in a GitHub repository of your own (Settings → Developer; switch on *Show developer settings* in Settings → About & updates first). |
| Extensions | Signed packages from *Marketplace → Extensions*, for example 3D dice with real physics or LED light that follows the map. |
| Picture styles | Pictures in one drawing style for campaigns, compendium, wiki and tokens wherever you have none of your own; mixed per area and world. |
| Designs & icons | The standard design is built in; thirteen more designs (among them Parchment, Starship, Druid's grove, Infernal, Nautical, Celestial, Crypt, Minimal and Cyberpunk) and icon sets come as packages from this repository, each with a preview. Make your own design from a template. |
| Updates | The app looks for new versions on GitHub, shows what changed, and installs them itself. |

| | |
|---|---|
| ![The relationship graph of a world](docs/screenshots/wiki-graph.png) | ![Wiki cards and discovery questions in Play](docs/screenshots/play-wiki-cards.png) |
| ![A world map in a campaign](docs/screenshots/world-map.png) | ![“What we know” on a player's phone](docs/screenshots/phone-what-we-know.png) |

## Getting started

Download the latest version from [Releases](https://github.com/Ga-Re/Table-Imp/releases). Later versions install themselves
(Settings → About & updates).

### Mac

You need macOS 13 or later on a Mac with an Apple chip, macOS 11 or later on an Intel Mac.

1. Open `Table-Imp.dmg` and drag the app into *Applications*.
2. The app is not notarized by Apple. On the first start macOS may refuse to open it: right-click the app → *Open*, or
   allow it in *System Settings → Privacy & Security*.

### Windows

You need Windows 10 or 11 (64 bit) and a graphics card with Direct3D 12 or Vulkan.

| Your computer | Installer | Without installing |
|---|---|---|
| Intel or AMD processor | `Table-Imp-Windows-x64-Setup.exe` | `Table-Imp-Windows-x64.zip` |
| ARM processor (Snapdragon) | `Table-Imp-Windows-ARM64-Setup.exe` | `Table-Imp-Windows-ARM64.zip` |

1. The installer needs no administrator rights and adds the app to the start menu. From the ZIP file first take everything out
   (right-click → *Extract All*), then start `Table Imp.exe`.
2. The app is not signed. Windows may say that it protected your PC: choose *More info* → *Run anyway*.
3. Windows asks once whether the app may use the network. Allow it for private networks if phones or lights are to connect.

On the first start the app asks for your language, a design and where your **workspace folder** should be (default: the folder
*Table Imp* in your documents).

To run it from source instead, install [Godot 4.8](https://godotengine.org) and open this folder, or:

```sh
/Applications/Godot.app/Contents/MacOS/Godot --path /path/to/Table-Imp
```

## Where your data lives

* **Workspace folder** (chosen on first start, changeable in Settings): everything you create, as ordinary files –
  worlds and campaigns (JSON), notes and wiki pages (Markdown with YAML frontmatter), maps and library files (images, audio,
  video). `cache/` inside it can be deleted at any time.
* **App settings** (language, window, last view): `~/Library/Application Support/TableImp/settings.json`
  (Windows: `%APPDATA%\TableImp`, Linux: `~/.local/share/TableImp`).
* **Language, design and icon packages** you install: next to the app settings (`languages/`, `designs/`, `icons/`), so
  they apply to every workspace.
* **Passwords and tokens** of sync targets, the GitHub token, keys of marketplace sources and the codes of phones: the macOS keychain (service
  "Table Imp"), on Windows encrypted for your account in the app settings, never in the workspace.
* **Backup:** copy the workspace folder or use *Settings → Storage & backup*. Files that cannot be read are never overwritten
  silently; a copy named `<file>.corrupt-<date>` is kept next to them.

## Video maps and ffmpeg (optional)

Animated battle maps (MP4, WebM, MOV …) are converted once on import with **ffmpeg**, which is not part of Table Imp.
Install it with Homebrew (`brew install ffmpeg`), on Windows with `winget install Gyan.FFmpeg`, or choose the program in *Settings → Storage & backup*. Everything else works
without it.

## Building the app

1. In Godot: *Editor → Manage Export Templates → Download and Install* (templates for 4.8).
2. `tools/export.sh` builds `build/Table Imp.app`, `tools/export.sh dmg` a `.dmg` (universal binary, ad-hoc signed).
   Or use *Project → Export… → macOS* in the editor.

3. `tools/export_windows.sh` builds the Windows versions on a Mac or Linux computer: ZIP files, and installers when NSIS is
   there (`brew install makensis`). The workflow *Windows* on GitHub builds them too and checks them on real Windows computers.

The app icon is `assets/app/icon.png`. For a new picture run `tools/godot.sh -s res://tools/make_icon.gd -- <picture>`; it writes
the window icon, the boot splash, the macOS `icon.icns` and the Windows `icon.ico`.

## Own textures, sounds, icons …

All standard files are in [`assets/`](assets/README.md): replace a file to swap it, add one to extend the app. The guide there
(German and English) needs no programming knowledge.

## For developers

* `docs/ARCHITECTURE.md` – module layout, data model, UI and performance rules. Every module has a `README.md` with its
  public API.
* Checks run headless in an isolated temporary workspace:
  ```sh
  tools/check.sh                       # compile every script
  tools/check.sh "notes/" notes        # compile a folder + smoke-test a view
  python3 tools/i18n_scan.py wiki      # missing German translations of a module
  tools/shot.sh settings /tmp/settings.png  # screenshot of a view
  ```
* `tools/pack_check.sh` exports only the data pack to a temporary folder and checks that every standard file can be read from it.
* `official-packages/` holds the packages the app offers itself (languages, designs, icon sets) and their `index.json`.
  They are made from the sources with `tools/godot.sh -s res://tools/test.gd -- res://tools/build_languages.gd`
  (languages and `core/i18n_keys.json`) and, after `python3 tools/build_designs.py`, `python3 tools/fetch_fonts.py` and
  `python3 tools/fetch_phosphor.py`, with the windowed run `tools/shot.sh dashboard /tmp/x.png 5 '{}' res://tools/build_app_packs.gd`
  (designs with their pictures, icon sets). `DMC_PACKS_OUT=<folder>` writes to another folder, to compare first. The scripts leave
  files that were changed by hand alone (`--force` overwrites them).
* Translations: *Settings → General → More languages → Add a language → Save translation template* writes every text to
  translate; a filled template becomes a language package in the same menu.
* Contributions are welcome. Please keep user-visible strings in English and add the German translation to the module's
  `i18n_de.gd`.

## Licence

Table Imp is free software under the [GNU General Public License v3.0](LICENSE). Third-party material (Godot Engine,
Lucide and Phosphor icons, the heading fonts of the designs, sounds from the Nature Sounds Pack by Antoinemax (CC BY 4.0), SRD 5.2.1 item names)
is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
Rules content is loaded at runtime from the sources you enable and keeps its own licence. Assets from the marketplace
keep the licences of their creators; the origin is stored with every library entry.

Product names such as Obsidian belong to their owners and only name the feature that works with them; Table Imp is not
affiliated with them (see the notices).
