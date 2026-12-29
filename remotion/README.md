# Islands videos

The films that present Islands, made in code with [Remotion](https://www.remotion.dev). Each version keeps its source, its artwork and a `MAKING.md` that explains how it was done, so the next one can start from what these taught us.

| Film | For | Finished file | Source | How it was made |
|---|---|---|---|---|
| **Islands snaps your windows** | 0.1, the launch | [`docs/islands.mp4`](../docs/islands.mp4) · 50.6 s · 2940×1260 · 30 fps | [`src/v0.1`](src/v0.1) | [MAKING.md](src/v0.1/MAKING.md) |
| **Some windows just belong together** | 0.2.0, islands with tabs | [`docs/islands-0.2.0.mp4`](../docs/islands-0.2.0.mp4) · 29.6 s · 1920×1080 · 60 fps | [`src/v0.2`](src/v0.2) | [MAKING.md](src/v0.2/MAKING.md) |

The first one explains: captions say what each key does. The second shows off: almost no words, and the app moves to the music.

## Commands

```bash
bun install
bun run dev           # Remotion Studio, both films
bun run check         # type-check
bun run render:v0.1   # out/islands-v0.1.mp4 (without the intro clip, see its MAKING.md)
bun run render:v0.2   # out/islands-0.2.0.mp4, about 4 minutes, needs ffmpeg
```

`out/` is not in git. The finished films live in `docs/`, which GitHub Pages serves, so `docs/islands.mp4` has a public address: don't move or rename it.

## Layout

```
src/Root.tsx      both compositions
src/fonts.ts      Quicksand, shared
src/v0.1/ v0.2/   one folder per film, nothing shared between them
public/           shared: the song, three sounds, Quicksand
public/v0.1/      wallpaper, untouched sound files
public/v0.2/      paintings, the dancer's ink pieces
```

## Making a third one

1. **Read both `MAKING.md` files.** The one for 0.2 has the longer list of things that went wrong.
2. **Decide the job first**: explain or show off. It settles length, words and pace.
3. **Start a new folder**, `src/v0.x` and `public/v0.x`, and copy what helps. Finished films stay as they were, so a shared component would only tie them together.
4. **Agree on the action with rough pictures, then on the pictures.** Redoing artwork is slow and moving a cue is not.
5. **Pick real references before generating any artwork**, and compare every picture with them side by side.
6. **Take the interface from the app**: sizes, colours, names and durations are in `Sources/StackMarkers.swift` and the settings window. Check that every feature in the script exists.
7. **Map the song before timing anything**: tempo, bar lines, where phrases start. Then place the cuts.
8. **Review small and quick** (960×540, 30 fps), and render in full only once the cut is approved.
9. **Check the finished file, not just the frames**: see "Rendering" in [the 0.2 notes](src/v0.2/MAKING.md#rendering).
10. **Write its `MAKING.md`** and add a row to the table above.
