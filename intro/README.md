# intro/ — the introduction to every view

A window with a few pages per view: a moving picture at the left, title, two sentences and the keys at the right.
"?" opens it in every view, also the entry "Introduction" in the sidebar, the "?" on the start screen and the button at
the end of Play's tool strip. The first time a view is seen it opens by itself (switch in the window and in Settings →
General).

| File | What |
|---|---|
| `intro.gd` | `Intro`: open, toggle, close, spotlight, "by itself" (`offer(view)` from the shell, settings `intro_auto`, `intro_seen`) |
| `intro_pages.gd` | `IntroPages`: all pages as data, per view of the app (`""` = everywhere), search |
| `intro_window.gd` | `IntroWindow`: the window over the app; the last page of a view with keys is the list of all of them |
| `intro_stage.gd` | `IntroStage`: the moving pictures, drawn in code from the colours of the design |
| `intro_spot.gd` | `IntroSpot`: "Show me" – the app goes dark except for the place, a card beside it |

## A new page

1. An entry in `IntroPages.PAGES[view]`: `{id, title, text, scene, spot, keys}`. Two or three short sentences: what it is
   for and how it is done, no list of features. German in `i18n_de.gd` (the scanner does not see these constants,
   `intro_test` does).
2. `scene`: a method `_name(t)` of `IntroStage` (several pages may share one). It draws the moment `t` in stage units
   (480 × 300) with the small brushes at the top (`_card`, `_bar`, `_ico`, `_tok`, `_map`, `_cur` …). It has no state: the
   same `t` always gives the same picture. A length other than 6 s stands in `LOOPS`. No pictures as files: so a scene
   fits every design, light and dark, every language and every size.
3. `spot`: where "Show me" points, see the head of `intro_spot.gd` (`panel:`, `tool:`, `var:`, `class:`, `text:`, `tip:`,
   `name:`; several with "|"). Without one there is no "Show me"; a place that is not there right now hides the button.
4. `keys`: ids of `KeyMap` actions. Never write a key into the text: it may have been changed (⌘K, ⌥ and "/" are the
   exceptions, `KeyMap.fit` replaces them where they can be changed).

A new view: its id in `VIEWS`, pages, and `keys_view` as meta if it has keys (`ui/key_map.gd`).

It never opens by itself without a window (headless), with `DMC_WORKSPACE` (tests, pictures) or while a dialog, the setup
or a quick search is open.

Tests: `tests/intro_test.gd` (pages complete, pictures draw, every place is found, window, keys, spotlight). Pictures:
`tests/round_shot.gd`, parts `stages`, `intro`, `introlight`.
