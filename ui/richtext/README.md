# ui/richtext — WYSIWYG editor for Markdown

| File | Class | Role |
|---|---|---|
| `rich_block.gd` | `RichBlock` | One immutable block: type (P, H, LI, QUOTE, CODE, HR, IMAGE, RAW, TABLE), text, per-character style bits (`st`) and link ids (`lk`), remembered Markdown source; TABLE: `cols`, `aligns`, `cell_starts / cell_range / cell_at / row_count` |
| `rich_table.gd` | `RichTable` | GFM pipe tables (wave 12): `parse`, `split_row` (honours `\|` and code spans — inside a code span only `\|` is an escape; also used by `Markdown` and `MdHtml`; a table ends at a blank line, a line without a pipe or another block's start: `RichMarkdown.ends_table`), `to_block`, `to_markdown`, `cell_md`, pure structural ops (`insert_row/col`, `delete_row/col`, `set_align`, `clear_range`, `splice`, `put_grid`, `sub_table`), `plain` (TSV), `parse_tsv` |
| `rich_markdown.gd` | `RichMarkdown` | Markdown parser + serializer (`parse`, `serialize`, `parse_inline`, `inline_md`, `compute_numbers`) |
| `rich_document.gd` | `RichDocument` | Blocks + link table + selection + undo; every editing operation (headless-testable) |
| `rich_editor.gd` | `RichEditor` | The Control: layout (TextParagraph per block, cached), drawing of visible blocks, caret overlay, mouse/keyboard/IME, scrolling, images |
| `rich_icons.gd` | `RichIcons` | Toolbar icons that are not interface icons (`assets/icons/richtext`) |

`MarkdownEditor` (ui/markdown_editor.gd) hosts a `RichEditor` as its default view and a CodeEdit + preview as the "Markdown" view.

## Round trip
* Each parsed block keeps its source lines. Unedited documents are returned byte-identically
  (`RichDocument.get_markdown()` returns the loaded string until the first edit); after an edit only the
  touched blocks are re-written in canonical Markdown. List items always get their prefix regenerated
  (indent unit of the document, `-`/`*`/`+` kept, ordered items renumbered), their text stays as written.
* Tables (wave 12, N10) are `TABLE` blocks: `text` = every cell row-major joined by `RichBlock.CELL_SEP` (U+001F), so
  the caret stays `Vector2i(block, offset)` and every offset lies in exactly one cell; cells carry inline formatting
  like paragraphs; `\n` in a cell = `<br>`. An untouched table is written from its source lines (byte-identical); an
  edited one is rewritten by `RichTable.to_markdown` (outer pipes, every pipe escaped as `\|`, `<br>`, delimiter row from
  the alignment). "Edit as Markdown" turns a table into a RAW block; when the caret leaves it, `restore_table` makes it
  a table again silently (no undo step, Markdown unchanged).
* Not modelled natively -> `RAW` block (monospace box labelled "Markdown", edited as plain text, written back
  verbatim): HTML blocks, footnote / link reference definitions, frontmatter, `$$` math, indented code,
  quotes containing lists/headings, extra paragraphs or code inside list items.
* Inline: bold, italic, strike, code, links, wiki-links; the common inline HTML formatting tags (b strong i em u ins s
  del strike code mark sup sub span, <br>) are rendered as formatting (wave 7; unedited text stays byte-identical,
  edited text writes ** * ~~ ` back and keeps <u>/<mark>/<sup>/<sub> as tags); other inline HTML, inline images,
  autolinks are kept as verbatim `RAW_SPAN` characters; footnote references / reference links stay literal text (never escaped).

## Keyboard
Arrows, Alt+arrows (word), Cmd+Left/Right (line), Cmd+Up/Down (document), Home/End, PageUp/Down, Shift = select,
Cmd+A/C/X/V, Cmd+Z / Shift+Cmd+Z, Cmd+B/I/E/K, Shift+Cmd+X (strike), Cmd+Alt+0..3 (paragraph, H1-H3),
Enter (split / continue list / leave list), Shift+Enter (line break), Cmd+Enter (paragraph below),
Tab / Shift+Tab (list level; tab character in code), Alt+Backspace (word), Cmd+Backspace (to line start).
In a table: Tab / Shift+Tab = next / previous cell (selects its text; Tab in the last cell appends a row), Enter = same
column in the next row (appends a row at the end), Shift+Enter = `<br>`, Cmd+Enter = paragraph after the table, arrows
move through the cells and out of the table at its edges, Home / End = the cell line, Backspace / Delete never remove a
cell border, a selection over several cells is a rectangle (Delete clears it, Cmd+B/I/E style it, Cmd+C copies it as a
table), pasted tab-separated cells (spreadsheets) or a Markdown table fill the cells and grow the table, other pasted
text goes into the cell (line breaks -> `<br>`). Right-click: insert row above / below, column left / right, delete
row(s) / column(s), align left / center / right, Edit as Markdown, Delete table — each one undo step.
Autoformat: `# ` `## ` `### `, `- ` `* ` `+ `, `1. `, `[] ` `[ ] ` `[x] `, `> `, ` ``` `, `---`,
`**bold**`, `*italic*`, `__bold__`, `_italic_`, `~~strike~~`, `` `code` ``, `[text](url)`, `[[Note]]`.

Tests: `tests/richtext_test.gd`, `tests/table_test.gd`; screenshots: `tests/richtext_shot.gd`, `tests/table_shot.gd`.
