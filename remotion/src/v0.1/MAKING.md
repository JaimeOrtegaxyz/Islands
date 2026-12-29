# Making the 0.1 film

*Islands snaps your windows.* Made in April 2026 for the first public version. It explains the app to someone who has never seen it.

These notes were written in December 2026 from the source, the git history and the finished file. What isn't recorded there is marked as unknown.

## Idea

One simulated desktop on a white page, with a caption and the pressed keys below it. Every caption is something you would say aloud while showing it to a friend, and the joke arrives late: *"they stack into an island. Get it?"*

| Seconds in the finished film | What happens | Caption |
|---|---|---|
| 0.0–5.5 | The palm tree and the glass icon, the app's own welcome clip | |
| 5.9–8.3 | Title | Islands snaps your windows. |
| 8.8–11.8 | The desktop appears, a browser opens | Say you want to arrange your workspace. |
| 12.7–20.3 | Right ×3, left, down ×2, up ×4 | Push it where you want it. / Pull it down. / Or back up. |
| 21.3–28.9 | A second and a third window complete the layout | Bring in another. It tucks right in. / Build any layout in seconds. |
| 29.4–34.3 | Nothing moves. A breath before the second half | Pretty cool, right? / But wait. There is more! |
| 34.6–45.4 | Two more windows land on the left half, then Tab ×3 | If you snap windows to the same area… / they stack into an island. Get it? / Then press Tab to flip through them. |
| 47.9–50.3 | Closing title | Islands. Free for macOS. |

## How it is built

- **[`timeline.ts`](timeline.ts) is the film.** A list of beats says "at this frame, with this key, this window goes there". Windows, keys and sounds are all derived from that one list, so moving a beat moves everything with it. Captions and titles are plain lists in the same file.
- **[`IslandsDemo.tsx`](IslandsDemo.tsx)** works out from the beats where each window is and who is in front, including the stack and its rotation.
- **Windows** are flat blocks of colour with only a hint of content, one colour per app: browser teal, text editor blue, file manager amber, terminal lavender (`components/content`). The skeletons keep attention on position and size.
- **Keys** (`components/Keycaps.tsx`) appear in bursts: the two modifiers stay down while the arrow taps, as your hands really do it.
- **Canvas** is 2940×1260 at 30 fps. The desktop is 16:9 in the upper part, and the lower 220 pixels belong to captions and keys so they never cover it.
- **Type** is Quicksand, the app's own font.

## Sound

[`background_song.wav`](../../public/background_song.wav) is 45 seconds and the composition is cut to its exact length. Three effects sit on top: `spawn` when a window opens, `snap` when it moves, `flip` on Tab. Levels are at the top of `components/Audio.tsx`. The untouched versions of two of them are in `public/v0.1/audio-originals`.

Where the song, the sounds and the wallpaper came from is not recorded.

## The finished file

`bun run render:v0.1` gives the 45-second composition. The published [`docs/islands.mp4`](../../../docs/islands.mp4) has [`Resources/video-islands.mp4`](../../../Resources/video-islands.mp4) (5.5 s, with its own sound, also shown on the app's welcome screen) in front of it, which makes 50.6 s. That join was made outside this project and the tool isn't recorded. The README plays an identical copy hosted by GitHub.

## Worth knowing now

- It shows 0.1: windows in a stack peek out from behind each other. Since 0.2.0 an island has tabs or dashes and its windows share one frame.
- It was made with Remotion 4.0.250. The project moved to 4.0.525 later, for security. It still renders, but nobody has compared a new full render with the published file.
- Its render command writes the mp4 directly. In the 0.2 film that gave dull colours and late sound, so check both before publishing a new render of this one.
