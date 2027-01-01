# assets/sounds: sound files that ship with the app

- `steps/<ground>/` step sounds. `<ground>` = a key of `GroundKinds.BUILTIN` (`map/ground_kinds.gd`): stone, earth, grass,
  leaves, wood, sand, gravel, snow, water, metal, carpet, mud. EVERY `.ogg` / `.wav` / `.mp3` in the folder is a variant of
  that ground; nothing has to be listed anywhere. Short (0.1 to 0.6 s), one step per file, mono, about -20 dB RMS at the
  loudest place, peaks below -2 dB. Every ground has 6 to 9 of them. A ground
  without sounds is silent; on a snow cover without sounds the ground below is heard. File names are remembered when the GM switches a sound off, so do not rename them.
- `weather/` sounds of the map weather (`weather/weather_audio.gd`; the names count, see its head): wind0, rain0, hail0 … are loops of
  about 20 s that run on without end (the end runs into the start, about -16 to -19 LUFS), thunder0 … thunder5 single thunders. More
  variants carry the next number; every thunder takes another one, a loop picks one when it starts.
- `ambience/` loops (the end runs into the start), stereo. The pause screen plays birds_and_water, night_rain and outside; the
  others are not used yet.
- `breaks/` quiet loops under the pause pictures (`play/pause_pics.gd`, SOUNDS): fire, water, waves, cave, night. Worked out by
  `tools/build_break_sounds.py`; a recording with the same name can take the place of any of them. About -24 LUFS.

The app takes a new or swapped file at its next start; a missing or broken one stays silent. Before a commit: `tools/godot.sh --import`
once (the export does it by itself) and commit the `.import` files too. Origin and licence of every file:
`THIRD_PARTY_NOTICES.md`.
