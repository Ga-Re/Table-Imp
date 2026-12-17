# Rules data generator

Builds the official rules packages for the character sheet's rules helper (format `table-imp-rules`,
`format_version` 1, design section 3):

| Edition | Package | Edition module | Overlay |
|---|---|---|---|
| 5E 2024 (SRD 5.2.1) | `official-packages/rules-dnd5e-2024.json` | `ed2024.py` | `curated-2024.json` |
| 5E 2014 (SRD 5.1) | `official-packages/rules-dnd5e-2014.json` | `ed2014.py` | `curated-2014.json` |

The packages are not part of the app: they are official packages (index type `rules_data`) that the app installs into
`<workspace>/rules/<id>.json`.

## Commands

Run from anywhere with an isolated interpreter (`-I`; the scripts load their siblings by path):

```sh
python3 -I tools/rules/build_rules.py --edition 2024           # build, validate, write the package
python3 -I tools/rules/build_rules.py --edition 2024 --check   # build + validate only, write nothing
python3 -I tools/rules/build_rules.py --edition 2024 --fetch   # refetch the 5e-bits inputs first, then build
python3 -I tools/rules/build_rules.py --index                  # size + sha256 into official-packages/index.json
python3 -I tools/rules/rules_check.py official-packages/rules-dnd5e-2024.json   # validate a file
```

- The output is canonical JSON (sorted keys, compact separators, UTF-8, trailing newline). A second run gives the same
  bytes; an unchanged file is not rewritten.
- Before writing, the result is validated with `rules_check.py`, a Python port of the app's `RulesSchema`: limits, the
  effect op whitelist, bonus/situational targets, `when` gates, the closed value-spec grammar with the pre-derive
  namespace (`@pb`, `@level`, `@mod.<a>`, `@score.<a>`, `@class.<c>`, `@class_col.<c>.<col>`, `@caster_level`, `@plus`)
  and every internal reference. The edition's `MIN_COUNTS` guard against an input change that empties a table. On any
  error nothing is written. The GDScript `RulesSchema` stays the authority inside the app.
- `--index` updates (or creates from the edition's `INDEX_ENTRY`) the `rules_data` entry of every existing package and
  leaves every other entry of `official-packages/index.json` untouched.
- Warnings (missing German names or headings, inputs that differ from the curated sets) are printed but do not stop
  the build. A clean build prints none.

## Adding an edition

An edition module `ed<edition>.py` provides:

- `OUT_FILE` – file name in `official-packages/`;
- `FETCH` – `[(url, file name)]` of its inputs (only `https://raw.githubusercontent.com/5e-bits/…` is accepted);
- `INDEX_ENTRY` – the `official-packages/index.json` entry without `size` / `sha256`;
- `MIN_COUNTS` (optional) – smallest table sizes of a correct build;
- `build(ctx) -> dict` – the package without `format`, `format_version`, `official` (the framework adds them).

`ctx` gives `ctx.curated` (the overlay `curated-<edition>.json`), `ctx.src(name)` (a file of `src/<edition>/`),
`ctx.german()` (index over `official-packages/compendium-de-srd521-source.json`), `ctx.warn(msg)` and `ctx.fw`, the
framework module with shared helpers (`slugify`, `norm`, `name`, `cost_cp`, `weight_lb`, `first_sentence`,
`level_headings`, `heading_section`, `plain_section`).

## Inputs of 5E 2024

- `src/2024/5e-SRD-*.json` – copies of the 5e-bits 5e-database SRD 5.2.1 files (`src/2024/en/` of
  https://github.com/5e-bits/5e-database): Classes, Levels, Features, Subclasses, Equipment, Spells, Magic-Items,
  Traits as data sources; Species, Subspecies, Backgrounds, Feats, Proficiencies and Weapon-Mastery-Properties as
  cross-checks of the curated sets.
- `official-packages/compendium-de-srd521-source.json` (read-only) – German names, the spell index (level, school,
  classes, ritual, concentration, save – 339 spells), item cost and weight, magic item attunement, category, rarity and
  variants, and the `### Stufe N: <Name>` feature headings that give every feature its German name.
- `curated-2024.json` – the hand-curated overlay: core tables, effects of features/species/feats/magic items (value
  specs only, no formula strings), choice points, prerequisites, spell swap modes, starting equipment options, German
  names missing elsewhere, aliases and the documented data fixes (`fixes`).

## Licences

The 5e-bits project is MIT-licensed; only its SRD content is used, not its code. All content is from the System
Reference Document 5.2.1 by Wizards of the Coast LLC, licensed under CC BY 4.0; the German names come from the German
SRD 5.2.1 package (Bugbear Lamp, CC BY 4.0). The packages carry the attribution (`attribution`, `license`,
`license_url`); see also `THIRD_PARTY_NOTICES.md` and `official-packages/README.md`. No product identity is used in
titles: they read "5E 2024 (SRD 5.2.1)" / "5E 2014 (SRD 5.1)".
