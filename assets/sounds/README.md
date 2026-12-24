# assets/sounds: sound files that ship with the app

- `steps/<ground>/` step sounds. `<ground>` = a key of `GroundKinds.BUILTIN` (`map/ground_kinds.gd`): stone, earth, grass,
  leaves, wood, sand, gravel, snow, water, metal, carpet, mud. EVERY `.ogg` / `.wav` / `.mp3` in the folder is a variant of
  that ground; nothing has to be listed anywhere. Short (0.1 to 0.6 s), one step per file, mono, about -20 dB RMS at the
  loudest place, peaks below -2 dB. While `snow` has no sounds, steps on a snow cover sound like the ground below. File names are remembered when the GM switches a sound off, so do not rename them.
- `weather/` wind, rain, hail (loops of 10 s) and thunder0, thunder1 of the map weather (`weather/weather_audio.gd`; the names count, see
  its head). More variants carry a number: thunder2, thunder3 …; every thunder takes another one. Made for the app, no other source.
- `ambience/` loops (the end runs into the start), stereo. NOT USED YET: no part of the app plays them, so swapping or adding a file
  changes nothing so far. Set `loop` on the stream when playing them.

The app takes a new or swapped file at its next start; a missing or broken one stays silent. Before a commit: `tools/godot.sh --import`
once (the export does it by itself) and commit the `.import` files too. Origin and licence of every file:
`THIRD_PARTY_NOTICES.md`.
