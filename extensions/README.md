# extensions/ — signed extensions (`.timp`)

Optional functions that are not part of the app, such as the 3D dice. Only the author of Table Imp builds and signs them; there is
no sandbox and no third-party code. Without an extension every dock is empty and the app works as it always did.

- `ext_file.gd` (`ExtFile`) reads and checks the file: zip with `manifest.json`, `manifest.sig` (RSA, SHA-256) and `module.pck`
  (its hash is in the manifest). `ext_key.gd` holds the public key.
- `extensions.gd` (`Extensions`) install, remove, switch on / off, start. Checked at install **and before every start**. Lives in
  `App.settings_dir()/extensions/<id>`: per computer, never in the workspace. Code cannot be replaced while the app runs, so an
  update works after a restart. `running.json` exists while extensions run; found at the start = crash → all stay off, with a notice.
- **Per world:** `Extensions.set_on_in(world, id, on)`; `extensions_off` (ids) in the world document, everything is on by default and it
  is not part of world packages. Off for the computer beats the world. The world of the running scene counts, else the current world;
  `_follow_world` stops and starts what differs. World → Settings → Extensions.
- `ext_docks.gd` (`ExtDocks`) the fixed places an extension can join; each documents the methods the app calls. One object per dock.
- `ext_api.gd` (`ExtApi`) all an extension gets: dock, settings, events, data folder, language.
- `ext_settings.gd` (`ExtSettings`) settings described in the manifest; the app stores them and builds the controls.
- `game_events.gd` (`GameEvents.bus().happened(name, data, players)`) what happens in the game; `players` = may the players know.
  Connected only while an extension runs.
- `ext_shelf.gd` (`ExtShelf`) the packages to choose from, one `.timp` each in `App.settings_dir()/extension-packages`, installed or
  not. Removing an extension keeps its package.
- `ext_catalog.gd` (`ExtCatalog`) what the marketplace offers: `index.json` of the repository `Table-Imp-Extensions`, read at most
  once an hour, last copy kept for offline use. A download is checked against the index (hash, id, version) and goes through
  `ExtShelf.add()`, so the signature decides. Not a workspace source: extensions belong to the computer.
- `ext_market.gd` (`ExtMarket`) marketplace category "Extensions": cards with state and install / update / settings.
- `ext_page.gd` Settings → Extensions: tiles to choose from, below them the chosen package with its own settings.

A new dock: add the name to `ExtDocks.NAMES`, document its methods there, and make the app work with the dock empty.
`ExtFile.API` goes up when an existing dock or `ExtApi` changes so that old extensions no longer fit.

The pack is loaded with `replace_files = false` and must hold only `modules/<id>/` and its imported media: with its own project
settings or class list the app would lose its classes.
Static variables must not hold open work at exit (`Extensions._quit`): freed after the script language, it crashes the app.
