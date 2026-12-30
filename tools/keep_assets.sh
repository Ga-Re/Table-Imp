#!/bin/zsh
# Pictures, drawings and the fonts of the designs in assets/ are shipped as they are: every one gets the import setting "keep". Without it Godot would turn
# a new file into its own format and the app would not find the SVG or PNG. Runs by itself before every import and export
# (tools/godot.sh). More folders: add them to FOLDERS.
setopt null_glob extended_glob
ROOT="${0:A:h:h}"
FOLDERS=(icons textures objects effects designs app play art)
for dir in $FOLDERS; do
  for f in "$ROOT/assets/$dir"/**/*.(#i)(svg|png|webp|jpg|jpeg|ttf|otf); do
    [[ -f "$f.import" && "$(<"$f.import")" == *'importer="keep"'* ]] && continue
    print -r -- $'[remap]\n\nimporter="keep"' > "$f.import"
    echo "keep: ${f#$ROOT/}"
  done
done
