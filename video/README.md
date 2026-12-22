# video/ — animated video maps

Godot plays only Ogg Theora, and Homebrew's ffmpeg has no Theora encoder (`ffmpeg -encoders`: only
`mjpeg`, `libmp3lame`, native `vorbis` are relevant here). So every video (mp4, m4v, mov, webm, mkv,
avi, ogv) is converted ONCE on import with the user's ffmpeg into the app's own format, and the app
plays it itself. No ffmpeg is needed at playback time.

## Format (.dmcv)

Concatenated JPEG frames (constant fps) + `u64` frame-offset index + JSON meta + 28 byte footer
(`"DMCVIDEO"`), see the header of `video_tools.gd`. The file starts with a plain JPEG (= poster).
Audio, if any, is a sidecar `<name>.mp3` (libmp3lame) or `<name>.ogg` in the same folder.

## API

```gdscript
VideoTools.is_video(path) -> bool                    # by extension
VideoTools.is_playable(path) -> bool                 # .dmcv
VideoTools.ffmpeg_path() -> String                   # setting "ffmpeg_path", /opt/homebrew/bin, /usr/local/bin, /opt/local/bin, PATH; "" = missing
VideoTools.has_ffmpeg() / install_hint() / refresh()
VideoTools.probe(src) -> {ok, error, w, h, fps, duration, has_audio}            # BLOCKING
VideoTools.convert(src, dest_dir, opts = {}, progress = Callable()) -> {ok, error, file, meta, cancelled}   # BLOCKING: worker thread
    # opts: max_width (2560), max_fps (30), quality 0..1 (0.8), audio (true), cancel: Callable -> bool
    # progress(fraction) is called from the worker thread; missing ffmpeg -> German error (ERR_NO_FFMPEG)
VideoTools.cancel(src)                               # thread-safe; convert returns cancelled = true, temp files removed
VideoTools.convert_anim(src, dest, opts = {}, progress = Callable()) -> {ok, error, cancelled, file, alpha_lost, meta}   # BLOCKING
    # an ANIMATED PICTURE (token / effect), not a video map: ffmpeg -> raw RGBA frames (temp file in
    # cache/video_tmp, never in the library; stdout carries the progress) -> the app's canonical animated WebP
    # (AnimWebP, lossy + lossless alpha) at `dest`.
    # opts: max_side (512), max_fps (24; long clips down to 8), max_frames (240), quality (0.88), cancel, tmp_dir
VideoTools.anim_tmp_dir() / clean_anim_tmp(dir = "", max_age_sec = 900) -> int   # Library removes stale raw files at start
    # VP8 / VP9 with alpha (ffprobe tag alpha_mode=1): "-c:v libvpx[-vp9]" BEFORE -i, else the native decoder drops
    # the alpha; without those decoders: alpha_lost = true (the importer warns and preselects blend "screen")
    # meta: {frames, w, h, duration, loops: 0, fps, has_alpha}
VideoTools.has_decoder(name) -> bool                 # like has_encoder, from `ffmpeg -decoders`
VideoTools.alpha_decoder(probe) / anim_size(w, h) / anim_fps(src_fps, duration)
# probe() / parse_ffprobe_json() / parse_ffmpeg_info() also return codec and alpha
VideoTools.read_info(playable) -> {ok, error, frames, fps, duration, frame_w, frame_h, w, h, offsets, meta, audio_path}
VideoTools.poster(playable) -> Image                 # first frame; VideoTools.frame(playable, i)
VideoTools.companion_files(playable) -> PackedStringArray   # container + audio sidecar (delete / move)

var pb := VideoPlayback.new(); add_child(pb)
pb.open(playable) -> bool; pb.get_texture() -> Texture2D (stable object); pb.play() / pause() / stop() / seek(s) / close()
pb.loop = true; pb.muted = true; pb.volume; pb.audio_bus; pb.manage_redraw (standalone previews)
pb.get_frame() / get_frame_count() / get_fps() / get_duration() / get_position() / get_loop_count()
pb.get_video_size() (stored frames) / get_display_size() (original video) / has_audio() / get_stats()
signals: frame_changed(index), finished
```

Playback: two decoder threads keep 4 decoded frames (RGBA8 + mipmaps) ahead of the playhead; the
main thread only uploads the due frame (`ImageTexture.update`; ask `has_mipmaps()` of the playback, the texture itself
always says no). The playhead follows the wall
clock: late frames are skipped, never slowed down; looping is seamless; memory is bounded
(4 frames + texture). In low-processor mode the owner must call `App.set_continuous` while the
video is visible (MapView does; `manage_redraw = true` lets the node do it itself).

## Measured (MacBook, Apple Silicon, windowed, 60 Hz; worst-case source: mandelbrot + temporal noise)

| stored frames | disk | decode / frame / thread | upload (main thread) | app fps | skipped |
|---|---|---|---|---|---|
| 1920x1080 q0.8 | 5-13 MB/s | 9-13 ms | 0.4 ms | 60 | 0 |
| 2560x1440 q0.8 (default) | 11-23 MB/s | 16-20 ms | 0.55 ms | 60 | 0 |
| 2560x1440 q0.6 | 6-12 MB/s | 14 ms | 0.65 ms | 60 | 0 |
| 3840x2160 q0.8 | 50 MB/s | 40-44 ms | 1.3 ms | 60 | 0-1 |

RGBA conversion + mipmaps on the decoder threads cost ~+15 % decode time but cut the main-thread
upload from 2.5-13 ms (RGB8) to < 1.3 ms. Conversion speed: 2-3x realtime for 4K sources.
Real battle-map loops compress far better than the noise source (roughly a third of the size).
Defaults therefore: longest side 2560 px, 30 fps, quality 0.8 — 4K has no decode headroom and
costs 3 GB per minute. Reproduce with `tests/video_bench.gd`.

## Worker tasks (wave 5)

`VideoPlayback` never hands fire-and-forget lambdas to the `WorkerThreadPool` (an un-waited lambda task made
the engine crash on quit and kept its captures alive, review-perf P3/P4). The audio sidecar is decoded by the
static `_load_audio_task` with bound arguments; every task id is tracked and joined (finished ones
opportunistically, the player's own task when it is freed). `VideoPlayback.pending_tasks() -> int` (tests).
