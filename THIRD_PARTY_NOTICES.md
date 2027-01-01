# Third-party notices

Table Imp is licensed under the GNU General Public License v3.0 (see `LICENSE`). It includes or builds on the following
third-party material, each under its own license.

## Godot Engine

The app is made with [Godot Engine](https://godotengine.org) (MIT License). Exported builds contain the engine.
Copyright (c) 2014-present Godot Engine contributors; (c) 2007-2014 Juan Linietsky, Ariel Manzur.

## Lucide icons

The interface icons (`assets/icons`) are from [Lucide](https://lucide.dev), ISC License – see `assets/icons/LICENSE.txt`.
Portions of Lucide are (c) Cole Bemis 2013-2022 as part of Feather (MIT).

## Phosphor icons

The icon packages `official-packages/icons-phosphor-*.timp` (made from `tools/icons/phosphor-*.json` by
`tools/fetch_phosphor.py`) contain icons of [Phosphor Icons](https://phosphoricons.com), MIT License,
Copyright (c) 2023 Phosphor Icons. The license text is inside each package.

## Fonts of the design packages

The design packages carry their heading fonts with the SIL Open Font License 1.1 text next to them
(`assets/designs/<design>/<family>-OFL.txt`; the originals are in `tools/designs/fonts/<family>/`): IM FELL English SC (Igino Marini), Rajdhani (Indian Type Foundry),
Almendra (Ana Sanfelippo), Pirata One (Rodrigo Fuenzalida, Nicolas Massi), Alegreya SC (Huerta Tipográfica), Cinzel (Natanael Gama), Metamorphous (James Grieshaber), Inter (Rasmus Andersson), Orbitron (Matt McInerney). They come from the Google Fonts repository.

## Nature Sounds Pack

The footsteps on grass and leaves (`assets/sounds/steps/grass/`, `assets/sounds/steps/leaves/`) and the ambience sounds in
`assets/sounds/ambience/` are from the [Nature Sounds Pack](https://opengameart.org/content/nature-sounds-pack) by
Antoinemax, licensed under the [Creative Commons Attribution 4.0 International License](https://creativecommons.org/licenses/by/4.0/).
Changes: trimmed, brought to an even loudness (the night rain is much louder than the original), made to loop without a
seam (ambience), converted to mono (steps) and to Ogg Vorbis.

## Generated sounds and pictures

The sounds of the pause screen in `assets/sounds/breaks/` are computed by `tools/build_break_sounds.py` (own work).

The sounds of the map weather in `assets/sounds/weather/` (wind, rain, hail, thunder) and the steps
on stone, earth, wood, sand, gravel, snow, water, metal, carpet and mud in `assets/sounds/steps/` were generated for Table Imp with
[Higgsfield](https://higgsfield.ai) (model Mirelo SFX 2.0), then trimmed and brought to an even
loudness; wind, rain and hail were made to loop.

The map objects in `assets/objects/`, the textures in `assets/textures/` and the theme picture and the symbols of the
creature types in `assets/art/basic/` were generated for Table Imp with Higgsfield, too, then cut out and made seamless where needed. The picture styles of the marketplace are not part of the app.

## System Reference Document 5.2.1

`assets/data/generators/srd_magic_items.json` contains magic item names, categories and rarities:

> This work includes material from the System Reference Document 5.2.1 ("SRD 5.2.1") by Wizards of the Coast LLC,
> available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0
> International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.

No other rules text ships with the app: the compendium loads rules content from open sources the user enables.
Table Imp is an unofficial, 5E-compatible tool and is not affiliated with Wizards of the Coast.

## Rules packages (character sheet rules helper)

The official rules packages in `official-packages/` are not part of the app; it installs them on request. Each carries
its attribution, licence and licence URL.

`official-packages/rules-dnd5e-2024.json` (5E 2024):

> This work includes material from the System Reference Document 5.2.1 ("SRD 5.2.1") by Wizards of the Coast LLC,
> available at https://www.dndbeyond.com/srd. The SRD 5.2.1 is licensed under the Creative Commons Attribution 4.0
> International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.

Its German names come from the German SRD 5.2.1 package (`official-packages/compendium-de-srd521-source.json`;
German version: Bugbear Lamp, https://bugbearlamp.com, based on the official German SRD 5.2.1, CC BY 4.0).

`official-packages/rules-dnd5e-2014.json` (5E 2014):

> This work includes material taken from the System Reference Document 5.1 ("SRD 5.1") by Wizards of the Coast LLC,
> available at https://dnd.wizards.com/resources/systems-reference-document. The SRD 5.1 is licensed under the Creative
> Commons Attribution 4.0 International License, available at https://creativecommons.org/licenses/by/4.0/legalcode.

The generator `tools/rules/build_rules.py` reads SRD data from copies of the
[5e-bits 5e-database](https://github.com/5e-bits/5e-database) project in `tools/rules/src/` (MIT License);
only its SRD content is used, not its code.

## Trademarks

Obsidian is a trademark of its owner. Table Imp only uses the name to label the sync target that works with it; the
symbol shown next to it is drawn for Table Imp and is not the Obsidian logo. Table Imp is not affiliated with,
endorsed or sponsored by Obsidian.

Other product and service names used in the app (for example as sync targets, file formats or marketplace sources)
belong to their owners and are used only to name the feature that works with them.

## Content from the marketplace

Assets, maps and sounds downloaded through the marketplace are subject to the licenses of their creators; the origin is
stored with every library entry. Packages (`.timp`) carry the license their author chose.
