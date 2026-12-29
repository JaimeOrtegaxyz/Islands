# Making the 0.2.0 film

*Some windows just belong together.* Made in December 2026 for the release that turned stacks into islands: tabs above the windows, a slim version with dashes, and a quick switcher.

## Idea

Showy, not explanatory, and constrained. The 0.1 film taught the keys, so this one only has to make you want it. There are five pieces of writing in 30 seconds: the opening line, the two style names, the app's name, and "0.2.0 · Free for macOS".

The interface is drawn as clean vectors, exactly as the app draws it. Everything inside the windows is a picture, each by a different "hand", so a glance is enough to know which window is in front. That contrast is the look of the film.

| Seconds | Picture |
|---|---|
| 0.0–2.8 | The line on warm white. The song fades in under it |
| 2.8–4.5 | Three windows become one island |
| 4.6–8.0 | Push in to the tabs, click to the terminal, click to the drawing |
| 9.1–11.5 | Drag a tab to reorder. The pointer fades where it stops |
| 11.5–16.4 | Pull back, the keys appear, four presses |
| 16.7–18.2 | Night falls while the camera returns to the tabs |
| 18.3–20.9 | "Tabs" becomes "Slim" in the same shot |
| 21.0–25.6 | The camera drops a little. Two switches with the switcher |
| 25.6–29.6 | Into the drawing, and the title |

## Files

| File | What it holds |
|---|---|
| [`timing.ts`](timing.ts) | Every cue, the music and the sounds. **To change the pace, change only this** |
| `Film.tsx` | The camera and the scene |
| `Interface.tsx` | Windows, tabs, dashes, switcher, pointer |
| `Stage.tsx` | Opening line, keys, closing title |
| `Shell.tsx`, `Sketchbook.tsx`, `Turntable.tsx` | What is inside each window |
| `Groove.tsx` | The dance |
| `Artwork.tsx`, `apps.ts` | Picture registration; names, colours, window size |
| [`prompts.json`](prompts.json) | The prompts behind the pictures that were used |

The frame is a single SVG, drawn from the frame number alone. Cues in `timing.ts` count from the first picture of the desktop, so the opening line can change length without moving anything after it.

## Pictures

Three rounds of artwork were made. The first was generic vector illustration and the second was tasteful retro posters; both were turned down as lifeless. What worked was going to **the owner's own collection of references** and asking for picks. Five were chosen, and each picture takes its material and line from one or two of them, never the composition, character or place.

| Picture | Made with |
|---|---|
| Desktop, day | A matte painting of a small beach from far away |
| Desktop, night | Painted again from the day picture, by the same "hand" |
| Sketchbook | Crayon with white paper showing. The large cabin is a separate piece, so it can travel |
| Drift FM | Thick wobbly ink, dot shading, one loud flat green |
| shoal (terminal) | No picture: text, one mint colour, a soft cursor. It replaced a drawn map that never looked right |

**The dancer.** A first loop of six generated drawings looked like a seizure: every frame redrew the whole character, so everything jumped. The final one is 13 ink pieces cut from a few drawings and posed by hand into 20 drawings for a two-beat sway at the song's 86 BPM. The shoes never move and the box never changes size.

**Upscaling.** The day desktop and the crayon drawing were enlarged 2.5× with Topaz (High Fidelity, on fal.ai), then corrected against the originals. It ruined the night painting: it hardened every stroke into a little outlined worm. An upscaler sharpens the marks that are there and can't paint. The night was painted again instead, with the part the camera gets close to as its own large picture (`night-close.webp`) laid over the wide one.

## Sound

The song is the same 45-second recording as the 0.1 film, from 15.367 s to its end, so the last phrase closes both films. It runs at 86 BPM with bars of 2.791 s. The film starts one bar before the phrase at 18.158 s: that bar plays under the opening line and the phrase lands on the first picture. An earlier cut entered between two beats and felt wrong at once.

The three sounds are also shared with the 0.1 film, and placed by their loudest moment rather than their first sample.

## What the reviews taught

- **Content belongs to its window.** Windows once rearranged their contents to suit the shot, so the dancer shrank as the camera moved in. A real screen doesn't do that. Only the camera moves or scales.
- **Arrive, hold, then act.** When the camera lands or something new appears, leave it still for 0.8 to 1.1 seconds before anything happens. Add time only there; the rhythm between repeated actions was fine.
- **Show the old before the new.** "Slim" alone came out of the blue. Name the tabs first, then change one into the other without moving the camera.
- **Prefer few and small camera moves.** A 13× close-up of the dashes felt wrong, and a small vertical move was enough.
- **A pointer that leaves is a promise.** If it isn't going anywhere, let it fade where it is.
- **Cut what needs explaining.** A padlock scene showed a feature nobody could name, and a window-moving scene repeated the first film. Both went.
- **Draw icons properly.** A hand-typed heart looked bad at once. Build half, mirror it, and look at every icon at 6×.
- **Centre by calculation**, not by eye: the colour swatches sat too low.
- **Start with a breath.** The film once opened mid-action. One line over a bar of music fixed it.
- **Change light everywhere at once.** For a moment the window was at night while the desktop was still in daylight.

## Rendering

`bun run render:v0.2` renders a `.mov` with uncompressed sound and a declared colour standard (BT.709), then FFmpeg makes the mp4. That detour matters. The first full render, straight to mp4, had two faults that no still image showed:

- no colour standard was declared, so players would have shown the green visibly duller
- the sound was 43 ms late

So check the finished file: compare a decoded frame with a still from `remotion still`, line up its sound with an approved preview, play it from start to finish, and look at the first frame, which feeds use as the thumbnail.

The render takes about 4 minutes on an Apple Silicon laptop and needs 10 GB of free disk to be comfortable.

## Who did what

The owner directed it, picking references and reviewing every cut. Codex designed, animated and generated the artwork. Claude wrote the briefs, checked each round and did the final render. The rounds went: action, looks, references, dance and terminal, camera, timing and details, night, opening.
